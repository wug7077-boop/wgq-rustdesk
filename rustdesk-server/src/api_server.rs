use crate::{
    auth::{
        hash_password, validate_password, validate_role, validate_username, verify_password,
        AuthService, VerifiedAuth,
    },
    config::{ManagedMarker, PortsSummary, RelayPolicyConfig, ServerConfig},
    database::Database,
    peer::PeerMap,
    rendezvous_server::{get_always_use_relay, set_always_use_relay},
    version,
};
use axum::{
    extract::{ConnectInfo, Extension, Path, Query},
    http::{header::AUTHORIZATION, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{delete, get, patch, post, put},
    Json, Router,
};
use hbb_common::{
    log,
    tokio::{
        self,
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpStream,
        sync::RwLock,
        time::{sleep, timeout, Duration},
    },
    ResultType,
};
use once_cell::sync::Lazy;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    fs,
    net::SocketAddr,
    path::{Path as FsPath, PathBuf},
    process::Command,
    sync::Arc,
    time::Instant,
};
use tower_http::cors::CorsLayer;

static LOG_REDACT_KEY_KV: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r#"(?i)(\b[A-Za-z0-9_]*(?:key|secret|token|password)\s*[:=]\s*)([^\s,;\"']{4,})"#)
        .unwrap()
});
static LOG_REDACT_BEARER: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)(bearer\s+)([A-Za-z0-9._-]+)").unwrap());
static LOG_REDACT_JSON_SECRET: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r#"(?i)("(?:access_token|jwt_secret|password|old_password|new_password|account_token|key)"\s*:\s*")([^"]*)(")"#,
    )
    .unwrap()
});
static LOG_REDACT_KEYFILE: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"id_ed25519(?:\.pub)?").unwrap());

pub fn redact_log_line(line: &str) -> String {
    let s = LOG_REDACT_KEY_KV.replace_all(line, "${1}[REDACTED]");
    let s = LOG_REDACT_BEARER.replace_all(&s, "${1}[REDACTED]");
    let s = LOG_REDACT_JSON_SECRET.replace_all(&s, "${1}[REDACTED]${3}");
    let s = LOG_REDACT_KEYFILE.replace_all(&s, "[REDACTED_KEY_FILE]");
    s.into_owned()
}

pub(crate) struct ApiState {
    pub db: Database,
    pub auth: AuthService,
    pub pm: PeerMap,
    pub config: Arc<RwLock<ServerConfig>>,
    pub config_path: PathBuf,
    pub work_dir: PathBuf,
    pub log_dir: PathBuf,
    pub public_key: String,
    pub started_at: Instant,
    pub allow_process_restart: bool,
}

#[derive(Debug)]
struct ApiError {
    status: StatusCode,
    message: String,
}

impl ApiError {
    fn new(status: StatusCode, msg: impl Into<String>) -> Self {
        Self {
            status,
            message: msg.into(),
        }
    }
    fn bad_request(msg: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, msg)
    }
    fn unauthorized(msg: impl Into<String>) -> Self {
        Self::new(StatusCode::UNAUTHORIZED, msg)
    }
    fn forbidden(msg: impl Into<String>) -> Self {
        Self::new(StatusCode::FORBIDDEN, msg)
    }
    fn not_found(msg: impl Into<String>) -> Self {
        Self::new(StatusCode::NOT_FOUND, msg)
    }
    fn internal(msg: impl Into<String>) -> Self {
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, msg)
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({ "error": self.message }))).into_response()
    }
}

pub(crate) fn build_router(state: Arc<ApiState>) -> Router {
    Router::new()
        .route("/api/health", get(health_handler))
        .route("/api/login-options", get(login_options_handler))
        .route("/api/login", post(login_handler))
        .route("/api/currentUser", post(current_user_handler))
        .route("/api/logout", post(logout_handler))
        .route("/api/user/password", post(change_own_password_handler))
        .route("/api/account/devices", get(account_devices_handler))
        .route(
            "/api/account/devices/:device_id",
            delete(delete_account_device_handler),
        )
        .route("/api/connect/verify", post(verify_connect_handler))
        .route("/api/sysinfo", post(sysinfo_handler))
        .route("/api/heartbeat", post(heartbeat_handler))
        // Compatibility stubs for existing Flutter models
        .route("/api/ab/personal", get(ab_personal_handler))
        .route("/api/ab/settings", get(ab_settings_handler))
        .route("/api/ab/shared/profiles", get(ab_shared_profiles_handler))
        .route("/api/ab", get(ab_legacy_get_handler).post(ab_legacy_post_handler))
        .route("/api/peers", get(peers_stub_handler))
        // Admin console routes (requires role == admin)
        .route("/api/admin/overview", get(admin_overview_handler))
        .route("/api/admin/config", get(admin_get_config_handler))
        .route("/api/admin/config/ports", put(admin_update_ports_handler))
        .route("/api/admin/config/relay", put(admin_update_relay_handler))
        .route(
            "/api/admin/users",
            get(admin_list_users_handler).post(admin_create_user_handler),
        )
        .route(
            "/api/admin/users/:id",
            patch(admin_update_user_handler).delete(admin_delete_user_handler),
        )
        .route(
            "/api/admin/users/:id/password",
            post(admin_reset_user_password_handler),
        )
        .route("/api/admin/devices", get(admin_list_devices_handler))
        .route(
            "/api/admin/devices/:device_id/kick",
            post(admin_kick_device_handler),
        )
        .route("/api/admin/service/restart", post(admin_restart_service_handler))
        .route("/api/admin/logs", get(admin_logs_handler))
        .layer(Extension(state))
        .layer(CorsLayer::permissive())
}

pub(crate) fn spawn_api_servers(state: Arc<ApiState>, ports: Vec<u16>) {
    for port in ports {
        let app = build_router(state.clone());
        tokio::spawn(async move {
            let addr_v6 = SocketAddr::from(([0u16; 8], port));
            match axum::Server::try_bind(&addr_v6) {
                Ok(server) => {
                    log::info!("API server listening on http://{}", addr_v6);
                    if let Err(e) = server
                        .serve(app.into_make_service_with_connect_info::<SocketAddr>())
                        .await
                    {
                        log::error!("API server on :{} exited with error: {}", port, e);
                    }
                    return;
                }
                Err(e) => {
                    log::debug!("IPv6 bind on API port {} failed ({}), trying IPv4", port, e);
                }
            }
            let addr_v4 = SocketAddr::from(([0, 0, 0, 0], port));
            match axum::Server::try_bind(&addr_v4) {
                Ok(server) => {
                    log::info!("API server listening on http://{}", addr_v4);
                    if let Err(e) = server
                        .serve(app.into_make_service_with_connect_info::<SocketAddr>())
                        .await
                    {
                        log::error!("API server on :{} exited with error: {}", port, e);
                    }
                }
                Err(e) => {
                    log::error!("Failed to bind API server on port {}: {}", port, e);
                }
            }
        });
    }
}

fn extract_bearer_token(headers: &HeaderMap) -> Option<String> {
    let val = headers.get(AUTHORIZATION)?.to_str().ok()?.trim();
    if val.len() >= 7 && val[..7].eq_ignore_ascii_case("bearer ") {
        let t = val[7..].trim();
        if !t.is_empty() {
            return Some(t.to_owned());
        }
    }
    None
}

fn client_ip(headers: &HeaderMap, conn_info: Option<&ConnectInfo<SocketAddr>>) -> String {
    if let Some(v) = headers
        .get("x-forwarded-for")
        .or_else(|| headers.get("x-real-ip"))
        .and_then(|v| v.to_str().ok())
    {
        if let Some(first) = v.split(',').next() {
            let trimmed = first.trim();
            if !trimmed.is_empty() {
                return trimmed.to_owned();
            }
        }
    }
    conn_info
        .map(|ConnectInfo(addr)| addr.ip().to_string())
        .unwrap_or_default()
}

async fn require_user(state: &ApiState, headers: &HeaderMap) -> Result<VerifiedAuth, ApiError> {
    let token = extract_bearer_token(headers)
        .ok_or_else(|| ApiError::unauthorized("Missing Authorization Bearer token"))?;
    state
        .auth
        .verify_token(&token)
        .await
        .map_err(|e| ApiError::unauthorized(e.to_string()))
}

async fn require_admin(state: &ApiState, headers: &HeaderMap) -> Result<VerifiedAuth, ApiError> {
    let auth = require_user(state, headers).await?;
    if auth.user.role != "admin" {
        return Err(ApiError::forbidden("Administrator privileges required"));
    }
    Ok(auth)
}

fn user_payload_json(username: &str, role: &str, status: i64) -> Value {
    json!({
        "name": username,
        "display_name": username,
        "avatar": "",
        "email": "",
        "note": "",
        "status": status,
        "is_admin": role == "admin",
        "info": {},
    })
}

async fn health_handler(Extension(state): Extension<Arc<ApiState>>) -> Json<Value> {
    let cfg = state.config.read().await.clone();
    Json(json!({
        "ok": true,
        "version": version::VERSION,
        "uptime_secs": state.started_at.elapsed().as_secs(),
        "ports": PortsSummary::from(&cfg.network),
        "relay_policy": cfg.relay_policy,
    }))
}

async fn login_options_handler() -> Json<Vec<String>> {
    Json(Vec::new())
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct DeviceInfoInput {
    os: String,
    r#type: String,
    name: String,
}

#[derive(Debug, Deserialize)]
struct LoginReq {
    username: String,
    password: String,
    #[serde(default)]
    id: String,
    #[serde(default)]
    uuid: String,
    #[serde(default, rename = "deviceInfo")]
    device_info: Option<DeviceInfoInput>,
}

async fn login_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    conn_info: Option<ConnectInfo<SocketAddr>>,
    Json(req): Json<LoginReq>,
) -> Result<Json<Value>, ApiError> {
    let username = req.username.trim();
    if username.is_empty() || req.password.is_empty() {
        return Err(ApiError::bad_request("Username and password are required"));
    }
    let user = state
        .db
        .get_user_by_username(username)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .ok_or_else(|| ApiError::unauthorized("Invalid username or password"))?;

    if user.status != 1 {
        return Err(ApiError::forbidden("Account is disabled"));
    }
    if !verify_password(&req.password, &user.password_hash) {
        return Err(ApiError::unauthorized("Invalid username or password"));
    }

    let device_id = req.id.trim().to_owned();
    let device_uuid = req.uuid.trim().to_owned();
    let token = state
        .auth
        .issue_token(&user, &device_id, &device_uuid)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;

    let remote_ip = client_ip(&headers, conn_info.as_ref());
    if !device_id.is_empty() {
        let info = req.device_info.unwrap_or_default();
        state
            .db
            .bind_device(
                &device_id,
                &user.id,
                &device_uuid,
                &info.name,
                &info.os,
                "",
                "",
                &remote_ip,
            )
            .await
            .map_err(|e| ApiError::internal(e.to_string()))?;
        state
            .pm
            .set_peer_user(&device_id, Some(user.id.clone()))
            .await;
    }

    let cfg = state.config.read().await.clone();
    Ok(Json(json!({
        "type": "access_token",
        "access_token": token,
        "user": user_payload_json(&user.username, &user.role, user.status),
        "server_config": {
            "api_port": cfg.network.api_port,
            "extra_api_ports": cfg.network.extra_api_ports,
            "rendezvous_port": cfg.network.rendezvous_port,
            "nat_port": cfg.network.nat_port,
            "ws_port": cfg.network.ws_port,
            "extra_rendezvous_ports": cfg.network.extra_rendezvous_ports,
            "relay_port": cfg.network.relay_port,
            "relay_ws_port": cfg.network.relay_ws_port,
            "extra_relay_ports": cfg.network.extra_relay_ports,
            "key": state.public_key,
        }
    })))
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct CurrentUserReq {
    id: String,
    uuid: String,
}

async fn current_user_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    conn_info: Option<ConnectInfo<SocketAddr>>,
    body: Option<Json<CurrentUserReq>>,
) -> Result<Json<Value>, ApiError> {
    let auth = require_user(&state, &headers).await?;
    if let Some(Json(req)) = body {
        let device_id = req.id.trim();
        if !device_id.is_empty() {
            let ip = client_ip(&headers, conn_info.as_ref());
            let _ = state.db.touch_device_seen(device_id, &ip).await;
        }
    }
    Ok(Json(user_payload_json(
        &auth.user.username,
        &auth.user.role,
        auth.user.status,
    )))
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct LogoutReq {
    id: String,
    uuid: String,
}

async fn logout_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    body: Option<Json<LogoutReq>>,
) -> Result<Json<Value>, ApiError> {
    if let Some(token) = extract_bearer_token(&headers) {
        if let Ok(auth) = state.auth.verify_token(&token).await {
            let _ = state.db.revoke_session(&auth.claims.jti).await;
            let device_id = body
                .as_ref()
                .map(|Json(b)| b.id.trim().to_owned())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| auth.claims.device_id.clone());
            if !device_id.is_empty() {
                if let Ok(Some(binding)) = state.db.get_device_binding(&device_id).await {
                    if binding.user_id == auth.user.id {
                        let _ = state.db.unbind_device(&device_id).await;
                        state.pm.set_peer_user(&device_id, None).await;
                    }
                }
            }
        }
    }
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct ChangeOwnPasswordReq {
    old_password: String,
    new_password: String,
}

async fn change_own_password_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Json(req): Json<ChangeOwnPasswordReq>,
) -> Result<Json<Value>, ApiError> {
    let auth = require_user(&state, &headers).await?;
    if !verify_password(&req.old_password, &auth.user.password_hash) {
        return Err(ApiError::bad_request("Current password is incorrect"));
    }
    let hash = hash_password(&req.new_password).map_err(|e| ApiError::bad_request(e.to_string()))?;
    state
        .db
        .update_user_password(&auth.user.id, &hash)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    Ok(Json(json!({ "ok": true })))
}

async fn account_devices_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let auth = require_user(&state, &headers).await?;
    let devices = state
        .db
        .list_devices_by_user(&auth.user.id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    let online_ids = state.pm.list_online_ids().await;

    let items: Vec<Value> = devices
        .into_iter()
        .map(|d| {
            let online = online_ids.contains(&d.device_id);
            let is_self = d.device_id == auth.claims.device_id;
            json!({
                "device_id": d.device_id,
                "user_id": d.user_id,
                "username": d.username,
                "hostname": d.hostname,
                "os": d.os,
                "sys_username": d.sys_username,
                "client_version": d.client_version,
                "last_ip": d.last_ip,
                "last_seen_at": d.last_seen_at,
                "bound_at": d.bound_at,
                "online": online,
                "is_self": is_self,
            })
        })
        .collect();

    Ok(Json(json!({ "devices": items })))
}

async fn delete_account_device_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Path(device_id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    let auth = require_user(&state, &headers).await?;
    let binding = state
        .db
        .get_device_binding(&device_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .ok_or_else(|| ApiError::not_found("Device not found"))?;
    if binding.user_id != auth.user.id && auth.user.role != "admin" {
        return Err(ApiError::forbidden("Device does not belong to your account"));
    }
    state
        .db
        .mark_device_disconnect(&device_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    state
        .db
        .unbind_device(&device_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    state.pm.set_peer_user(&device_id, None).await;
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct VerifyConnectReq {
    peer_token: String,
    my_token: String,
    #[serde(default)]
    from_id: String,
    #[serde(default)]
    to_id: String,
}

async fn verify_connect_handler(
    Extension(state): Extension<Arc<ApiState>>,
    Json(req): Json<VerifyConnectReq>,
) -> Json<Value> {
    match state
        .auth
        .verify_peer_connect(&req.peer_token, &req.my_token, &req.from_id, &req.to_id)
        .await
    {
        Ok(verified) => Json(json!({
            "allowed": true,
            "username": verified.user.username,
        })),
        Err(e) => Json(json!({
            "allowed": false,
            "error": e.to_string(),
        })),
    }
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct SysinfoReq {
    id: String,
    uuid: String,
    hostname: String,
    os: String,
    username: String,
    version: String,
}

async fn sysinfo_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    conn_info: Option<ConnectInfo<SocketAddr>>,
    Json(req): Json<SysinfoReq>,
) -> Response {
    let device_id = req.id.trim();
    if device_id.is_empty() {
        return (StatusCode::BAD_REQUEST, "INVALID_ID").into_response();
    }
    let ip = client_ip(&headers, conn_info.as_ref());
    match state
        .db
        .update_device_sysinfo(
            device_id,
            req.uuid.trim(),
            req.hostname.trim(),
            req.os.trim(),
            req.username.trim(),
            req.version.trim(),
            &ip,
        )
        .await
    {
        Ok(true) => (StatusCode::OK, "SYSINFO_UPDATED").into_response(),
        Ok(false) => (StatusCode::OK, "ID_NOT_FOUND").into_response(),
        Err(e) => {
            log::warn!("sysinfo update failed for {}: {}", device_id, e);
            (StatusCode::INTERNAL_SERVER_ERROR, "ERROR").into_response()
        }
    }
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct HeartbeatReq {
    id: String,
    uuid: String,
    conns: Vec<i32>,
}

async fn heartbeat_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    conn_info: Option<ConnectInfo<SocketAddr>>,
    Json(req): Json<HeartbeatReq>,
) -> Json<Value> {
    let device_id = req.id.trim();
    if !device_id.is_empty() {
        let ip = client_ip(&headers, conn_info.as_ref());
        let _ = state.db.touch_device_seen(device_id, &ip).await;
        if let Ok(true) = state.db.take_device_disconnect_pending(device_id).await {
            return Json(json!({
                "disconnect": req.conns,
                "force_logout": true,
            }));
        }
    }
    Json(json!({}))
}

async fn ab_personal_handler() -> Json<Value> {
    Json(json!({ "guid": "", "data": [] }))
}

async fn ab_settings_handler() -> Json<Value> {
    Json(json!({}))
}

async fn ab_shared_profiles_handler() -> Json<Value> {
    Json(json!({ "data": [] }))
}

async fn ab_legacy_get_handler() -> Json<Value> {
    Json(json!({ "data": "" }))
}

async fn ab_legacy_post_handler() -> Json<Value> {
    Json(json!({}))
}

async fn peers_stub_handler() -> Json<Value> {
    Json(json!({ "total": 0, "data": [] }))
}

fn check_systemd_unit(unit: &str) -> String {
    match Command::new("systemctl").args(["is-active", unit]).output() {
        Ok(out) => {
            let s = String::from_utf8_lossy(&out.stdout).trim().to_owned();
            if s.is_empty() {
                "unknown".to_owned()
            } else {
                s
            }
        }
        Err(_) => "unknown".to_owned(),
    }
}

async fn probe_local_tcp(port: u16) -> bool {
    timeout(
        Duration::from_millis(500),
        TcpStream::connect(("127.0.0.1", port)),
    )
    .await
    .map(|r| r.is_ok())
    .unwrap_or(false)
}

async fn admin_overview_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let cfg = state.config.read().await.clone();
    let user_count = state
        .db
        .count_users()
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    let device_count = state
        .db
        .count_devices()
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    let online_ids = state.pm.list_online_ids().await;
    let marker = ManagedMarker::load(&state.work_dir).ok().flatten();

    let mut hbbs_status = check_systemd_unit("rustdesk-hbbs");
    if hbbs_status == "unknown" {
        hbbs_status = if probe_local_tcp(cfg.network.rendezvous_port).await {
            "active".to_owned()
        } else {
            "inactive".to_owned()
        };
    }
    let mut hbbr_status = check_systemd_unit("rustdesk-hbbr");
    if hbbr_status == "unknown" {
        hbbr_status = if probe_local_tcp(cfg.network.relay_port).await {
            "active".to_owned()
        } else {
            "inactive".to_owned()
        };
    }

    Ok(Json(json!({
        "version": version::VERSION,
        "uptime_secs": state.started_at.elapsed().as_secs(),
        "managed": marker.is_some(),
        "installed_at": marker.as_ref().map(|m| m.installed_at.clone()),
        "hbbs_status": hbbs_status,
        "hbbr_status": hbbr_status,
        "user_count": user_count,
        "device_count": device_count,
        "online_device_count": online_ids.len(),
        "ports": PortsSummary::from(&cfg.network),
        "relay_policy": cfg.relay_policy,
    })))
}

async fn admin_get_config_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
) -> Result<Json<ServerConfig>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let cfg = state.config.read().await.clone();
    Ok(Json(cfg))
}

#[derive(Debug, Deserialize)]
struct UpdatePortsReq {
    api_port: u16,
    #[serde(default)]
    extra_api_ports: Vec<u16>,
    rendezvous_port: u16,
    nat_port: u16,
    ws_port: u16,
    #[serde(default)]
    extra_rendezvous_ports: Vec<u16>,
    relay_port: u16,
    relay_ws_port: u16,
    #[serde(default)]
    extra_relay_ports: Vec<u16>,
}

async fn admin_update_ports_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Json(req): Json<UpdatePortsReq>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let current = state.config.read().await.clone();
    let mut next = current.clone();
    next.network.api_port = req.api_port;
    next.network.extra_api_ports = req.extra_api_ports;
    next.network.rendezvous_port = req.rendezvous_port;
    next.network.nat_port = req.nat_port;
    next.network.ws_port = req.ws_port;
    next.network.extra_rendezvous_ports = req.extra_rendezvous_ports;
    next.network.relay_port = req.relay_port;
    next.network.relay_ws_port = req.relay_ws_port;
    next.network.extra_relay_ports = req.extra_relay_ports;

    next.precheck_bind_ports(&current)
        .map_err(|e| ApiError::bad_request(e.to_string()))?;

    next.save_atomic(&state.config_path)
        .map_err(|e| ApiError::internal(format!("Failed to save config: {}", e)))?;

    if let Ok(Some(mut marker)) = ManagedMarker::load(&state.work_dir) {
        marker.ports_summary = Some(PortsSummary::from(&next.network));
        let _ = marker.save_atomic(&state.work_dir);
    }

    let hbbs_changed = current.network.api_port != next.network.api_port
        || current.network.extra_api_ports != next.network.extra_api_ports
        || current.network.rendezvous_port != next.network.rendezvous_port
        || current.network.nat_port != next.network.nat_port
        || current.network.ws_port != next.network.ws_port
        || current.network.extra_rendezvous_ports != next.network.extra_rendezvous_ports;
    let relay_changed = current.network.relay_port != next.network.relay_port
        || current.network.relay_ws_port != next.network.relay_ws_port
        || current.network.extra_relay_ports != next.network.extra_relay_ports;

    *state.config.write().await = next.clone();

    let restart_scheduled = (hbbs_changed || relay_changed) && state.allow_process_restart;
    if restart_scheduled {
        tokio::spawn(async move {
            sleep(Duration::from_millis(500)).await;
            if relay_changed {
                let _ = Command::new("systemctl")
                    .args(["restart", "rustdesk-hbbr"])
                    .status();
            }
            if hbbs_changed {
                let status = Command::new("systemctl")
                    .args(["restart", "rustdesk-hbbs"])
                    .status();
                if status.map(|s| !s.success()).unwrap_or(true) {
                    std::process::exit(0);
                }
            }
        });
    }

    Ok(Json(json!({
        "ok": true,
        "restart_scheduled": restart_scheduled,
        "hbbs_restarted": hbbs_changed && state.allow_process_restart,
        "hbbr_restarted": relay_changed && state.allow_process_restart,
        "ports": PortsSummary::from(&next.network),
    })))
}

async fn send_hbbr_cmd(relay_port: u16, cmd: &str) -> ResultType<String> {
    let mut stream = timeout(
        Duration::from_millis(1000),
        TcpStream::connect(("127.0.0.1", relay_port)),
    )
    .await??;
    stream.write_all(cmd.as_bytes()).await?;
    let mut buf = [0u8; 1024];
    let n = timeout(Duration::from_millis(1000), stream.read(&mut buf))
        .await
        .ok()
        .and_then(|r| r.ok())
        .unwrap_or(0);
    Ok(String::from_utf8_lossy(&buf[..n]).to_string())
}

async fn admin_update_relay_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Json(policy): Json<RelayPolicyConfig>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let current = state.config.read().await.clone();
    let mut next = current.clone();
    next.relay_policy = policy.clone();
    next.validate()
        .map_err(|e| ApiError::bad_request(e.to_string()))?;
    next.save_atomic(&state.config_path)
        .map_err(|e| ApiError::internal(format!("Failed to save config: {}", e)))?;

    set_always_use_relay(policy.always_use_relay);
    *state.config.write().await = next.clone();

    let relay_port = current.network.relay_port;
    let cmds = [
        format!("sb {}", policy.single_bandwidth_mbps),
        format!("tb {}", policy.total_bandwidth_mbps),
        format!("ls {}", policy.limit_speed_mbps),
        format!("dt {}", policy.downgrade_threshold),
        format!("t {}", policy.downgrade_start_check_secs),
    ];
    let mut hot_reload_warnings = Vec::new();
    for cmd in &cmds {
        if let Err(e) = send_hbbr_cmd(relay_port, cmd).await {
            hot_reload_warnings.push(format!("'{}': {}", cmd, e));
        }
    }

    Ok(Json(json!({
        "ok": true,
        "always_use_relay": get_always_use_relay(),
        "relay_policy": next.relay_policy,
        "hot_reload_ok": hot_reload_warnings.is_empty(),
        "warnings": hot_reload_warnings,
    })))
}

async fn admin_list_users_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let users = state
        .db
        .list_users()
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    Ok(Json(json!({ "users": users })))
}

#[derive(Debug, Deserialize)]
struct AdminCreateUserReq {
    username: String,
    password: String,
    #[serde(default = "default_user_role")]
    role: String,
}

fn default_user_role() -> String {
    "user".to_owned()
}

async fn admin_create_user_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Json(req): Json<AdminCreateUserReq>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let username =
        validate_username(&req.username).map_err(|e| ApiError::bad_request(e.to_string()))?;
    let role = validate_role(&req.role).map_err(|e| ApiError::bad_request(e.to_string()))?;
    let hash =
        hash_password(&req.password).map_err(|e| ApiError::bad_request(e.to_string()))?;
    if state
        .db
        .get_user_by_username(&username)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .is_some()
    {
        return Err(ApiError::bad_request("Username already exists"));
    }
    let user = state
        .db
        .create_user(&username, &hash, role)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    Ok(Json(json!({
        "ok": true,
        "user": {
            "id": user.id,
            "username": user.username,
            "role": user.role,
            "status": user.status,
            "created_at": user.created_at,
        }
    })))
}

#[derive(Debug, Deserialize)]
struct AdminUpdateUserReq {
    #[serde(default)]
    role: Option<String>,
    #[serde(default)]
    status: Option<i64>,
}

async fn admin_update_user_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Path(user_id): Path<String>,
    Json(req): Json<AdminUpdateUserReq>,
) -> Result<Json<Value>, ApiError> {
    let admin = require_admin(&state, &headers).await?;
    let target = state
        .db
        .get_user_by_id(&user_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .ok_or_else(|| ApiError::not_found("User not found"))?;

    let role = if let Some(ref r) = req.role {
        Some(validate_role(r).map_err(|e| ApiError::bad_request(e.to_string()))?)
    } else {
        None
    };
    if let Some(s) = req.status {
        if s != 0 && s != 1 {
            return Err(ApiError::bad_request("status must be 0 or 1"));
        }
    }

    let demoting_or_disabling_admin = target.role == "admin"
        && target.status == 1
        && (role == Some("user") || req.status == Some(0));
    if demoting_or_disabling_admin {
        let active_admins = state
            .db
            .count_active_admins()
            .await
            .map_err(|e| ApiError::internal(e.to_string()))?;
        if active_admins <= 1 {
            return Err(ApiError::bad_request(
                "Cannot disable or demote the last active administrator",
            ));
        }
        if target.id == admin.user.id && req.status == Some(0) {
            return Err(ApiError::bad_request("Cannot disable your own account"));
        }
    }

    state
        .db
        .update_user_status_and_role(&user_id, role, req.status)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    if req.status == Some(0) {
        if let Ok(devices) = state.db.list_devices_by_user(&user_id).await {
            for d in devices {
                state.pm.set_peer_user(&d.device_id, None).await;
            }
        }
    }
    Ok(Json(json!({ "ok": true })))
}

async fn admin_delete_user_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Path(user_id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    let admin = require_admin(&state, &headers).await?;
    if admin.user.id == user_id {
        return Err(ApiError::bad_request("Cannot delete your own account"));
    }
    let target = state
        .db
        .get_user_by_id(&user_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .ok_or_else(|| ApiError::not_found("User not found"))?;
    if target.role == "admin" && target.status == 1 {
        let active_admins = state
            .db
            .count_active_admins()
            .await
            .map_err(|e| ApiError::internal(e.to_string()))?;
        if active_admins <= 1 {
            return Err(ApiError::bad_request(
                "Cannot delete the last active administrator",
            ));
        }
    }
    if let Ok(devices) = state.db.list_devices_by_user(&user_id).await {
        for d in devices {
            state.pm.set_peer_user(&d.device_id, None).await;
        }
    }
    state
        .db
        .delete_user(&user_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize)]
struct AdminResetPasswordReq {
    new_password: String,
}

async fn admin_reset_user_password_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Path(user_id): Path<String>,
    Json(req): Json<AdminResetPasswordReq>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let _target = state
        .db
        .get_user_by_id(&user_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?
        .ok_or_else(|| ApiError::not_found("User not found"))?;
    validate_password(&req.new_password).map_err(|e| ApiError::bad_request(e.to_string()))?;
    let hash =
        hash_password(&req.new_password).map_err(|e| ApiError::bad_request(e.to_string()))?;
    state
        .db
        .update_user_password(&user_id, &hash)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    state
        .db
        .revoke_sessions_by_user(&user_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    Ok(Json(json!({ "ok": true })))
}

async fn admin_list_devices_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let devices = state
        .db
        .list_all_devices()
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    let online_ids = state.pm.list_online_ids().await;
    let items: Vec<Value> = devices
        .into_iter()
        .map(|d| {
            let online = online_ids.contains(&d.device_id);
            json!({
                "device_id": d.device_id,
                "user_id": d.user_id,
                "username": d.username,
                "hostname": d.hostname,
                "os": d.os,
                "sys_username": d.sys_username,
                "client_version": d.client_version,
                "last_ip": d.last_ip,
                "last_seen_at": d.last_seen_at,
                "bound_at": d.bound_at,
                "online": online,
            })
        })
        .collect();
    Ok(Json(json!({ "devices": items })))
}

async fn admin_kick_device_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Path(device_id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    state
        .db
        .mark_device_disconnect(&device_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    state
        .db
        .unbind_device(&device_id)
        .await
        .map_err(|e| ApiError::internal(e.to_string()))?;
    state.pm.set_peer_user(&device_id, None).await;
    Ok(Json(json!({ "ok": true })))
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct RestartServiceReq {
    target: String,
}

async fn admin_restart_service_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Json(req): Json<RestartServiceReq>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let target = if req.target.trim().is_empty() {
        "all".to_owned()
    } else {
        req.target.trim().to_owned()
    };
    if !matches!(target.as_str(), "hbbs" | "hbbr" | "all") {
        return Err(ApiError::bad_request(
            "target must be 'hbbs', 'hbbr', or 'all'",
        ));
    }
    if state.allow_process_restart {
        let target_clone = target.clone();
        tokio::spawn(async move {
            sleep(Duration::from_millis(400)).await;
            if target_clone == "hbbr" || target_clone == "all" {
                let _ = Command::new("systemctl")
                    .args(["restart", "rustdesk-hbbr"])
                    .status();
            }
            if target_clone == "hbbs" || target_clone == "all" {
                let status = Command::new("systemctl")
                    .args(["restart", "rustdesk-hbbs"])
                    .status();
                if status.map(|s| !s.success()).unwrap_or(true) {
                    std::process::exit(0);
                }
            }
        });
    }
    Ok(Json(json!({ "ok": true, "target": target })))
}

#[derive(Debug, Deserialize, Default)]
#[serde(default)]
struct LogsQuery {
    service: String,
    lines: Option<usize>,
    q: Option<String>,
}

fn read_tail_lines(path: &FsPath, max_lines: usize) -> Vec<String> {
    let Ok(content) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let all: Vec<&str> = content.lines().collect();
    let start = all.len().saturating_sub(max_lines);
    all[start..].iter().map(|s| (*s).to_owned()).collect()
}

async fn admin_logs_handler(
    Extension(state): Extension<Arc<ApiState>>,
    headers: HeaderMap,
    Query(query): Query<LogsQuery>,
) -> Result<Json<Value>, ApiError> {
    let _admin = require_admin(&state, &headers).await?;
    let service = match query.service.trim() {
        "" | "hbbs" => "hbbs",
        "hbbr" => "hbbr",
        other => {
            return Err(ApiError::bad_request(format!(
                "Invalid service '{}': expected 'hbbs' or 'hbbr'",
                other
            )));
        }
    };
    let max_lines = query.lines.unwrap_or(200).clamp(1, 1000);
    let filter_q = query.q.unwrap_or_default().trim().to_lowercase();

    let mut candidate_dirs: Vec<PathBuf> = Vec::new();
    let mut push_unique = |dir: PathBuf| {
        if !candidate_dirs.contains(&dir) {
            candidate_dirs.push(dir);
        }
    };
    if let Ok(env_dir) = std::env::var("RUSTDESK_LOG_DIR") {
        let trimmed = env_dir.trim();
        if !trimmed.is_empty() {
            push_unique(PathBuf::from(trimmed));
        }
    }
    push_unique(state.log_dir.clone());
    push_unique(PathBuf::from("/var/log/rustdesk-server"));
    push_unique(state.work_dir.clone());

    let mut collected = Vec::new();
    let mut files_used = Vec::new();
    for suffix in ["log", "error"] {
        for dir in &candidate_dirs {
            let p = dir.join(format!("{service}.{suffix}"));
            if p.exists() {
                files_used.push(p.to_string_lossy().to_string());
                for line in read_tail_lines(&p, max_lines) {
                    let redacted = redact_log_line(&line);
                    if filter_q.is_empty() || redacted.to_lowercase().contains(&filter_q) {
                        collected.push(format!("[{suffix}] {redacted}"));
                    }
                }
                break;
            }
        }
    }

    if collected.len() > max_lines {
        collected = collected.split_off(collected.len() - max_lines);
    }

    Ok(Json(json!({
        "service": service,
        "files": files_used,
        "lines": collected,
    })))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::database::Database;

    async fn spawn_test_server() -> (String, PathBuf, PeerMap) {
        let dir = std::env::temp_dir().join(format!("wgq_api_test_{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let db_path = dir.join("db_v2.sqlite3");
        let db = Database::new(&db_path.to_string_lossy()).await.unwrap();
        let auth = AuthService::from_db(db.clone()).await.unwrap();
        let pm = PeerMap::new_in_dir(&dir).await.unwrap();
        let cfg_path = dir.join("server.toml");
        let cfg = ServerConfig::default();
        cfg.save_atomic(&cfg_path).unwrap();

        let state = Arc::new(ApiState {
            db: db.clone(),
            auth,
            pm: pm.clone(),
            config: Arc::new(RwLock::new(cfg)),
            config_path: cfg_path,
            work_dir: dir.clone(),
            log_dir: dir.clone(),
            public_key: "TEST_PUBLIC_KEY_INTERNAL".to_owned(),
            started_at: Instant::now(),
            allow_process_restart: false,
        });

        let app = build_router(state);
        let server = axum::Server::bind(&"127.0.0.1:0".parse().unwrap())
            .serve(app.into_make_service_with_connect_info::<SocketAddr>());
        let addr = server.local_addr();
        tokio::spawn(async move {
            let _ = server.await;
        });

        (format!("http://{}", addr), dir, pm)
    }

    #[test]
    fn test_log_redaction() {
        let raw = "2026-01-01 INFO Key: ABCDEFGHIJK123456== Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.abc.xyz {\"password\":\"hunter2\",\"access_token\":\"tok123\"} id_ed25519.pub";
        let out = redact_log_line(raw);
        assert!(!out.contains("ABCDEFGHIJK123456=="));
        assert!(!out.contains("eyJhbGciOiJIUzI1NiJ9"));
        assert!(!out.contains("hunter2"));
        assert!(!out.contains("tok123"));
        assert!(!out.contains("id_ed25519"));
        assert!(out.contains("[REDACTED]"));
    }

    #[tokio::main(flavor = "multi_thread")]
    #[test]
    async fn test_api_auth_isolation_admin_and_kick() {
        let (base_url, dir, _pm) = spawn_test_server().await;
        let db = Database::new(&dir.join("db_v2.sqlite3").to_string_lossy())
            .await
            .unwrap();
        db.create_user("admin", &hash_password("pass1234").unwrap(), "admin")
            .await
            .unwrap();
        db.create_user("alice", &hash_password("pass1234").unwrap(), "user")
            .await
            .unwrap();
        db.create_user("bob", &hash_password("pass1234").unwrap(), "user")
            .await
            .unwrap();

        let client = reqwest::Client::new();

        // /api/health never exposes keys
        let health: Value = client
            .get(format!("{}/api/health", base_url))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(health["ok"], true);
        assert!(!health.to_string().contains("TEST_PUBLIC_KEY_INTERNAL"));

        // Login Alice on devA and devB, Bob on devC, Admin on devAdmin
        let login_a: Value = client
            .post(format!("{}/api/login", base_url))
            .json(&json!({"username":"alice","password":"pass1234","id":"devA","uuid":"uA"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        let tok_a = login_a["access_token"].as_str().unwrap().to_owned();
        assert_eq!(login_a["user"]["is_admin"], false);
        assert_eq!(
            login_a["server_config"]["key"].as_str().unwrap(),
            "TEST_PUBLIC_KEY_INTERNAL"
        );

        let login_b: Value = client
            .post(format!("{}/api/login", base_url))
            .json(&json!({"username":"alice","password":"pass1234","id":"devB","uuid":"uB"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        let tok_b = login_b["access_token"].as_str().unwrap().to_owned();

        let login_c: Value = client
            .post(format!("{}/api/login", base_url))
            .json(&json!({"username":"bob","password":"pass1234","id":"devC","uuid":"uC"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        let tok_c = login_c["access_token"].as_str().unwrap().to_owned();

        let login_adm: Value = client
            .post(format!("{}/api/login", base_url))
            .json(&json!({"username":"admin","password":"pass1234","id":"devAdm","uuid":"uAdm"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        let tok_adm = login_adm["access_token"].as_str().unwrap().to_owned();
        assert_eq!(login_adm["user"]["is_admin"], true);

        // Same account A -> B allowed
        let v_ok: Value = client
            .post(format!("{}/api/connect/verify", base_url))
            .json(&json!({"peer_token": tok_a, "my_token": tok_b, "from_id": "devA", "to_id": "devB"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(v_ok["allowed"], true);

        // Cross account A -> C denied
        let v_cross: Value = client
            .post(format!("{}/api/connect/verify", base_url))
            .json(&json!({"peer_token": tok_a, "my_token": tok_c, "from_id": "devA", "to_id": "devC"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(v_cross["allowed"], false);

        // Empty token denied
        let v_empty: Value = client
            .post(format!("{}/api/connect/verify", base_url))
            .json(&json!({"peer_token": "", "my_token": tok_b, "from_id": "devA", "to_id": "devB"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(v_empty["allowed"], false);

        // Non-admin calling /api/admin/overview gets 403
        let non_adm_resp = client
            .get(format!("{}/api/admin/overview", base_url))
            .bearer_auth(&tok_a)
            .send()
            .await
            .unwrap();
        assert_eq!(non_adm_resp.status(), reqwest::StatusCode::FORBIDDEN);

        // Admin calling /api/admin/overview gets 200 without key
        let adm_resp = client
            .get(format!("{}/api/admin/overview", base_url))
            .bearer_auth(&tok_adm)
            .send()
            .await
            .unwrap();
        assert_eq!(adm_resp.status(), reqwest::StatusCode::OK);
        let adm_json: Value = adm_resp.json().await.unwrap();
        assert!(!adm_json.to_string().contains("TEST_PUBLIC_KEY_INTERNAL"));

        // Admin kicks devB -> connect verify immediately fails
        let kick_resp = client
            .post(format!("{}/api/admin/devices/devB/kick", base_url))
            .bearer_auth(&tok_adm)
            .send()
            .await
            .unwrap();
        assert_eq!(kick_resp.status(), reqwest::StatusCode::OK);

        let v_after_kick: Value = client
            .post(format!("{}/api/connect/verify", base_url))
            .json(&json!({"peer_token": tok_a, "my_token": tok_b, "from_id": "devA", "to_id": "devB"}))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(v_after_kick["allowed"], false);

        let _ = fs::remove_dir_all(&dir);
    }
}
