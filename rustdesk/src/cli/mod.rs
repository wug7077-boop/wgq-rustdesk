pub mod remote;
pub mod skill;

use crate::ssh_deploy::{
    ssh_deploy_server, ssh_inspect_server, ssh_register_account, InitialPortsConfig, SshConfig,
};
use base::config::keys;
use hbb_common::config::LocalConfig;
use reqwest::{
    blocking::{Client as HttpClient, Response as HttpResponse},
    Method,
};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    io::{self, Read},
    process::{Command, Stdio},
    time::Duration,
};

const EXIT_OK: i32 = 0;
const EXIT_ERR: i32 = 1;
const EXIT_USAGE: i32 = 2;
const EXIT_AUTH: i32 = 3;
const EXIT_FORBIDDEN: i32 = 4;

struct CliError {
    code: i32,
    message: String,
}

impl CliError {
    fn err(msg: impl Into<String>) -> Self {
        Self {
            code: EXIT_ERR,
            message: msg.into(),
        }
    }
    fn usage(msg: impl Into<String>) -> Self {
        Self {
            code: EXIT_USAGE,
            message: msg.into(),
        }
    }
    fn auth(msg: impl Into<String>) -> Self {
        Self {
            code: EXIT_AUTH,
            message: msg.into(),
        }
    }
    fn forbidden(msg: impl Into<String>) -> Self {
        Self {
            code: EXIT_FORBIDDEN,
            message: msg.into(),
        }
    }
}

type CliResult<T> = Result<T, CliError>;

#[derive(Debug, Clone)]
struct SharedSession {
    api_url: String,
    token: String,
    username: String,
    is_admin: bool,
    device_id: String,
}

fn http_client() -> CliResult<HttpClient> {
    HttpClient::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| CliError::err(format!("Failed to build HTTP client: {e}")))
}

pub(crate) fn normalize_api_url(raw: &str) -> String {
    let mut trimmed = raw.trim().to_owned();
    if trimmed.is_empty() {
        return String::new();
    }
    while trimmed.ends_with('/') {
        trimmed.pop();
    }
    if !trimmed.starts_with("http://") && !trimmed.starts_with("https://") {
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            trimmed = format!("http://{trimmed}:21114");
        } else if trimmed.starts_with('[') {
            trimmed = format!("http://{trimmed}");
        } else {
            let colon_count = trimmed.matches(':').count();
            if colon_count > 1 {
                trimmed = format!("http://[{trimmed}]:21114");
            } else if colon_count == 1 {
                trimmed = format!("http://{trimmed}");
            } else {
                trimmed = format!("http://{trimmed}:21114");
            }
        }
    } else if let Ok(parsed) = url::Url::parse(&trimmed) {
        if parsed.port().is_none() && parsed.scheme() == "http" {
            if let Some(host) = parsed.host_str() {
                let host_fmt = if host.contains(':') && !host.starts_with('[') {
                    format!("[{host}]")
                } else {
                    host.to_owned()
                };
                trimmed = format!("http://{host_fmt}:21114");
            }
        }
    }
    trimmed
}

fn server_host_from_api_url(api_url: &str) -> String {
    let normalized = normalize_api_url(api_url);
    if let Ok(uri) = url::Url::parse(&normalized) {
        if let Some(host) = uri.host_str() {
            return if host.contains(':') && !host.starts_with('[') {
                format!("[{host}]")
            } else {
                host.to_owned()
            };
        }
    }
    String::new()
}

fn load_session() -> SharedSession {
    let opts = crate::ipc::get_options();
    let local_token = LocalConfig::get_option("access_token");
    let token = if !local_token.trim().is_empty() {
        local_token.trim().to_owned()
    } else {
        opts.get(keys::OPTION_ACCOUNT_TOKEN)
            .cloned()
            .unwrap_or_default()
            .trim()
            .to_owned()
    };

    let api_url = {
        let a = opts.get("api-server").cloned().unwrap_or_default();
        if !a.trim().is_empty() {
            normalize_api_url(&a)
        } else {
            let b = opts
                .get(keys::OPTION_ACCOUNT_SERVER)
                .cloned()
                .unwrap_or_default();
            normalize_api_url(&b)
        }
    };

    let username = {
        let u = LocalConfig::get_option("account_user");
        if !u.trim().is_empty() {
            u.trim().to_owned()
        } else {
            opts.get(keys::OPTION_ACCOUNT_USER)
                .cloned()
                .unwrap_or_default()
                .trim()
                .to_owned()
        }
    };

    let is_admin = LocalConfig::get_option("account_is_admin") == "Y"
        || opts
            .get(keys::OPTION_ACCOUNT_IS_ADMIN)
            .map(|v| v == "Y")
            .unwrap_or(false);

    let device_id = crate::ipc::get_id();

    SharedSession {
        api_url,
        token,
        username,
        is_admin,
        device_id,
    }
}

fn require_session() -> CliResult<SharedSession> {
    let s = load_session();
    if s.token.is_empty() || s.api_url.is_empty() {
        return Err(CliError::auth(
            "Not logged in. Run `rustdesk-cli login --server <host:port> --username <user> --password-stdin` first.",
        ));
    }
    Ok(s)
}

fn sync_session(
    api_url: &str,
    rdv_server: &str,
    relay_server: &str,
    internal_key: &str,
    access_token: &str,
    username: &str,
    is_admin: bool,
    user_payload: Option<&Value>,
) -> CliResult<()> {
    LocalConfig::set_option("access_token".to_owned(), access_token.to_owned());
    LocalConfig::set_option("account_user".to_owned(), username.to_owned());
    LocalConfig::set_option(
        "account_is_admin".to_owned(),
        if is_admin { "Y" } else { "N" }.to_owned(),
    );
    if let Some(u) = user_payload {
        let cached = json!({
            "name": u.get("name").and_then(|v| v.as_str()).unwrap_or(username),
            "email": u.get("email").and_then(|v| v.as_str()).unwrap_or(""),
            "note": u.get("note").and_then(|v| v.as_str()).unwrap_or(""),
            "status": u.get("status").and_then(|v| v.as_i64()).unwrap_or(1),
            "is_admin": is_admin,
        });
        LocalConfig::set_option("user_info".to_owned(), cached.to_string());
    }

    let mut options: HashMap<String, String> = crate::ipc::get_options();
    fn set_or_rm(map: &mut HashMap<String, String>, k: &str, v: &str) {
        if v.trim().is_empty() {
            map.remove(k);
        } else {
            map.insert(k.to_owned(), v.to_owned());
        }
    }
    set_or_rm(&mut options, "api-server", api_url);
    set_or_rm(&mut options, "custom-rendezvous-server", rdv_server);
    set_or_rm(&mut options, "relay-server", relay_server);
    if !internal_key.trim().is_empty() {
        options.insert("key".to_owned(), internal_key.to_owned());
    }
    set_or_rm(&mut options, keys::OPTION_ACCOUNT_TOKEN, access_token);
    set_or_rm(&mut options, keys::OPTION_ACCOUNT_USER, username);
    options.insert(
        keys::OPTION_ACCOUNT_IS_ADMIN.to_owned(),
        if is_admin { "Y" } else { "N" }.to_owned(),
    );
    set_or_rm(&mut options, keys::OPTION_ACCOUNT_SERVER, api_url);

    crate::ui_interface::try_set_options(options)
        .map_err(|e| CliError::err(format!("Failed to save shared client options: {e}")))?;
    Ok(())
}

fn clear_session() -> CliResult<()> {
    LocalConfig::set_option("access_token".to_owned(), String::new());
    LocalConfig::set_option("user_info".to_owned(), String::new());
    LocalConfig::set_option("account_user".to_owned(), String::new());
    LocalConfig::set_option("account_is_admin".to_owned(), String::new());
    let mut options = crate::ipc::get_options();
    options.remove("key");
    options.remove(keys::OPTION_ACCOUNT_TOKEN);
    options.remove(keys::OPTION_ACCOUNT_USER);
    options.remove(keys::OPTION_ACCOUNT_IS_ADMIN);
    crate::ui_interface::try_set_options(options)
        .map_err(|e| CliError::err(format!("Failed to clear shared client options: {e}")))?;
    Ok(())
}

fn decode_api_response(resp: HttpResponse) -> CliResult<Value> {
    let status = resp.status();
    let text = resp
        .text()
        .map_err(|e| CliError::err(format!("Failed reading server response: {e}")))?;
    let parsed: Value = serde_json::from_str(&text)
        .unwrap_or_else(|_| json!({ "error": text.trim() }));
    if !status.is_success() {
        let msg = parsed
            .get("error")
            .or_else(|| parsed.get("msg"))
            .and_then(|v| v.as_str())
            .filter(|s| !s.trim().is_empty())
            .map(|s| s.to_owned())
            .unwrap_or_else(|| format!("HTTP {}", status.as_u16()));
        return match status.as_u16() {
            401 => Err(CliError::auth(msg)),
            403 => Err(CliError::forbidden(msg)),
            _ => Err(CliError::err(msg)),
        };
    }
    Ok(parsed)
}

fn api_request(
    session: &SharedSession,
    method: Method,
    path: &str,
    body: Option<Value>,
) -> CliResult<Value> {
    let client = http_client()?;
    let url = format!("{}{}", session.api_url.trim_end_matches('/'), path);
    let mut req = client
        .request(method, &url)
        .header("Content-Type", "application/json")
        .header("Authorization", format!("Bearer {}", session.token));
    if let Some(b) = body {
        req = req.json(&b);
    }
    let resp = req
        .send()
        .map_err(|e| CliError::err(format!("Request to {url} failed: {e}")))?;
    decode_api_response(resp)
}

fn read_secret_stdin() -> CliResult<String> {
    let mut buf = String::new();
    io::stdin()
        .read_to_string(&mut buf)
        .map_err(|e| CliError::err(format!("Failed to read password from stdin: {e}")))?;
    Ok(buf.trim_end_matches(&['\r', '\n'][..]).to_owned())
}

fn take_flag_value(args: &[String], idx: &mut usize, flag: &str) -> CliResult<String> {
    let cur = &args[*idx];
    if let Some(val) = cur.strip_prefix(&format!("{flag}=")) {
        *idx += 1;
        return Ok(val.to_owned());
    }
    if *idx + 1 >= args.len() {
        return Err(CliError::usage(format!("Flag {flag} requires a value")));
    }
    let val = args[*idx + 1].clone();
    *idx += 2;
    Ok(val)
}

fn parse_csv_ports(raw: &str) -> CliResult<Vec<u16>> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let mut out = Vec::new();
    for part in trimmed.split(|c: char| c == ',' || c == ';' || c.is_whitespace()) {
        let p = part.trim();
        if p.is_empty() {
            continue;
        }
        let port: u16 = p
            .parse()
            .map_err(|_| CliError::usage(format!("Invalid port: '{p}'")))?;
        if port == 0 {
            return Err(CliError::usage("Port 0 is invalid"));
        }
        out.push(port);
    }
    Ok(out)
}

fn parse_bool(raw: &str) -> CliResult<bool> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "true" | "1" | "yes" | "y" | "on" => Ok(true),
        "false" | "0" | "no" | "n" | "off" => Ok(false),
        _ => Err(CliError::usage(format!("Invalid boolean value: '{raw}'"))),
    }
}

fn resolve_target_device_id(session: &SharedSession, target: &str) -> CliResult<String> {
    let t = target.trim();
    if t.is_empty() {
        return Err(CliError::usage("Target device ID or hostname is required"));
    }
    let resp = api_request(session, Method::GET, "/api/account/devices", None)?;
    let list = resp
        .get("devices")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    // 1. Exact device_id match
    for d in &list {
        if d.get("device_id").and_then(|v| v.as_str()) == Some(t) {
            return Ok(t.to_owned());
        }
    }
    // 2. Hostname match (case-insensitive)
    let lower = t.to_ascii_lowercase();
    let matches: Vec<String> = list
        .iter()
        .filter(|d| {
            d.get("hostname")
                .and_then(|v| v.as_str())
                .map(|h| h.to_ascii_lowercase() == lower)
                .unwrap_or(false)
        })
        .filter_map(|d| {
            d.get("device_id")
                .and_then(|v| v.as_str())
                .map(|s| s.to_owned())
        })
        .collect();
    match matches.len() {
        1 => Ok(matches[0].clone()),
        0 => Err(CliError::err(format!(
            "Device '{}' not found under current account",
            t
        ))),
        _ => Err(CliError::usage(format!(
            "Hostname '{}' matches multiple devices ({}); specify exact device_id",
            t,
            matches.join(", ")
        ))),
    }
}

fn print_output(json_mode: bool, value: &Value, human: &str) {
    if json_mode {
        println!("{}", value);
    } else if !human.is_empty() {
        println!("{human}");
    } else {
        println!(
            "{}",
            serde_json::to_string_pretty(value).unwrap_or_else(|_| value.to_string())
        );
    }
}

fn print_help() {
    println!(
        r#"wgq-rustdesk CLI (aliases: rustdesk-cli | rustdesk cli)

USAGE:
  rustdesk-cli [--json] <command> [options]

COMMANDS:
  status | whoami                  Show shared login session status (no key returned)
  login                            Log in to account server and sync desktop session
  logout                           Log out and clear shared session
  password                         Change current account password
  devices [--online]               List devices under current account
  unbind <target>                  Unbind a device from current account
  connect <target> [--mode ...]    Launch desktop/file/terminal/port-forward GUI window
  exec <target> [opts] -- <cmd>    Execute command headlessly over encrypted terminal
  ls <target> [path] [--all]       List remote directory
  cp <src> <dst> [opts]            Upload/download file or directory (<target>:<path>)
  mkdir <target> <path>            Create remote directory
  rm <target> <path> [--recursive] Delete remote file or directory
  server inspect|deploy|register   SSH inspect/deploy/register Linux x86_64 server
  firewall <subcommand>            Cloud security group rules (Alibaba Cloud ECS)
  admin <subcommand>               Admin console operations (requires admin role)
  skill show|status|install|uninstall  Manage standard SKILL.md agent package

GLOBAL FLAGS:
  --json                           Emit machine-readable JSON on stdout
  -h, --help                       Show help
  -V, --version                    Print version

EXIT CODES:
  0 ok | 1 error | 2 usage | 3 auth/not logged in | 4 forbidden | exec remote rc"#
    );
}

pub fn run_cli(raw_args: Vec<String>) -> i32 {
    let mut json_mode = false;
    let mut args = Vec::new();
    let mut after_double_dash = false;
    for arg in raw_args {
        if after_double_dash {
            args.push(arg);
            continue;
        }
        if arg == "--" {
            after_double_dash = true;
            args.push(arg);
            continue;
        }
        if arg == "--json" {
            json_mode = true;
            continue;
        }
        args.push(arg);
    }

    if args.is_empty() || matches!(args[0].as_str(), "-h" | "--help" | "help") {
        print_help();
        return EXIT_OK;
    }
    if matches!(args[0].as_str(), "-V" | "--version" | "version") {
        let v = json!({ "ok": true, "version": crate::VERSION });
        print_output(json_mode, &v, crate::VERSION);
        return EXIT_OK;
    }

    let cmd = args[0].as_str();
    let rest = &args[1..];

    let res = match cmd {
        "status" | "whoami" => cmd_status(json_mode),
        "login" => cmd_login(rest, json_mode),
        "logout" => cmd_logout(json_mode),
        "password" => cmd_password(rest, json_mode),
        "devices" => cmd_devices(rest, json_mode),
        "unbind" => cmd_unbind(rest, json_mode),
        "connect" => cmd_connect(rest, json_mode),
        "exec" => cmd_exec(rest, json_mode),
        "ls" => cmd_ls(rest, json_mode),
        "cp" => cmd_cp(rest, json_mode),
        "mkdir" => cmd_mkdir(rest, json_mode),
        "rm" => cmd_rm(rest, json_mode),
        "server" => cmd_server(rest, json_mode),
        "firewall" => cmd_firewall(rest, json_mode),
        "admin" => cmd_admin(rest, json_mode),
        "skill" => cmd_skill(rest, json_mode),
        other => Err(CliError::usage(format!(
            "Unknown command '{other}'. Run `rustdesk-cli --help`."
        ))),
    };

    match res {
        Ok(code) => code,
        Err(e) => {
            if json_mode {
                println!(
                    "{}",
                    json!({
                        "ok": false,
                        "error": e.message,
                        "exit_code": e.code,
                    })
                );
            } else {
                eprintln!("Error: {}", e.message);
            }
            e.code
        }
    }
}

fn cmd_status(json_mode: bool) -> CliResult<i32> {
    let s = load_session();
    let logged_in = !s.token.is_empty() && !s.api_url.is_empty();
    let val = json!({
        "ok": true,
        "logged_in": logged_in,
        "username": if logged_in { s.username } else { String::new() },
        "is_admin": logged_in && s.is_admin,
        "server": s.api_url,
        "device_id": s.device_id,
    });
    let human = if logged_in {
        format!(
            "Logged in as {} (admin={}) on {}\nDevice ID: {}",
            val["username"].as_str().unwrap_or(""),
            val["is_admin"].as_bool().unwrap_or(false),
            val["server"].as_str().unwrap_or(""),
            val["device_id"].as_str().unwrap_or("")
        )
    } else {
        format!(
            "Not logged in\nDevice ID: {}",
            val["device_id"].as_str().unwrap_or("")
        )
    };
    print_output(json_mode, &val, &human);
    Ok(EXIT_OK)
}

fn cmd_login(args: &[String], json_mode: bool) -> CliResult<i32> {
    let mut server = String::new();
    let mut username = String::new();
    let mut password: Option<String> = None;
    let mut pass_stdin = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--server" => server = take_flag_value(args, &mut i, "--server")?,
            "--username" | "--user" => username = take_flag_value(args, &mut i, "--username")?,
            "--password" => password = Some(take_flag_value(args, &mut i, "--password")?),
            "--password-stdin" => {
                pass_stdin = true;
                i += 1;
            }
            s if s.starts_with("--server=") => server = take_flag_value(args, &mut i, "--server")?,
            s if s.starts_with("--username=") => {
                username = take_flag_value(args, &mut i, "--username")?
            }
            s if s.starts_with("--password=") => {
                password = Some(take_flag_value(args, &mut i, "--password")?)
            }
            other => return Err(CliError::usage(format!("Unknown login option: {other}"))),
        }
    }

    let api_url = normalize_api_url(&server);
    if api_url.is_empty() {
        return Err(CliError::usage("--server is required"));
    }
    if username.trim().is_empty() {
        return Err(CliError::usage("--username is required"));
    }
    let pw = if pass_stdin {
        read_secret_stdin()?
    } else if let Some(p) = password {
        p
    } else if let Ok(p) = std::env::var("RUSTDESK_PASSWORD") {
        p
    } else {
        return Err(CliError::usage(
            "Password required via --password-stdin, RUSTDESK_PASSWORD, or --password",
        ));
    };

    let device_id = crate::ipc::get_id();
    let uuid_str = crate::encode64(hbb_common::get_uuid());
    let hostname = hbb_common::whoami::fallible::hostname().unwrap_or_default();
    let payload = json!({
        "username": username.trim(),
        "password": pw,
        "id": device_id,
        "uuid": uuid_str,
        "autoLogin": true,
        "type": "account",
        "deviceInfo": {
            "name": hostname,
            "os": std::env::consts::OS,
            "type": "cli",
        }
    });

    let client = http_client()?;
    let url = format!("{api_url}/api/login");
    let resp = client
        .post(&url)
        .json(&payload)
        .send()
        .map_err(|e| CliError::err(format!("Login request failed: {e}")))?;
    let body = decode_api_response(resp)?;

    let token = body
        .get("access_token")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_owned();
    let user = body.get("user").cloned().unwrap_or_else(|| json!({}));
    if token.is_empty() {
        return Err(CliError::err("Server login response missing access_token"));
    }
    let logged_user = user
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or(username.trim())
        .to_owned();
    let is_admin = user
        .get("is_admin")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    let cfg = body.get("server_config").cloned().unwrap_or_else(|| json!({}));
    let ports = cfg
        .get("ports")
        .filter(|v| v.is_object())
        .unwrap_or(&cfg);
    let host = server_host_from_api_url(&api_url);
    let api_port = ports.get("api_port").and_then(|v| v.as_u64()).unwrap_or(21114);
    let rdv_port = ports
        .get("rendezvous_port")
        .and_then(|v| v.as_u64())
        .unwrap_or(21116);
    let relay_port = ports
        .get("relay_port")
        .and_then(|v| v.as_u64())
        .unwrap_or(21117);
    let scheme = url::Url::parse(&api_url)
        .map(|u| u.scheme().to_owned())
        .unwrap_or_else(|_| "http".to_owned());

    let final_api_url = format!("{scheme}://{host}:{api_port}");
    let rdv_server = format!("{host}:{rdv_port}");
    let relay_server = format!("{host}:{relay_port}");
    let internal_key = cfg.get("key").and_then(|v| v.as_str()).unwrap_or("");

    sync_session(
        &final_api_url,
        &rdv_server,
        &relay_server,
        internal_key,
        &token,
        &logged_user,
        is_admin,
        Some(&user),
    )?;

    // Strictly omit internal_key from CLI output.
    let out = json!({
        "ok": true,
        "username": logged_user,
        "is_admin": is_admin,
        "server": final_api_url,
        "rendezvous_server": rdv_server,
        "relay_server": relay_server,
        "device_id": device_id,
    });
    let human = format!(
        "Login succeeded: {} (admin={}) on {}",
        logged_user, is_admin, final_api_url
    );
    print_output(json_mode, &out, &human);
    Ok(EXIT_OK)
}

fn cmd_logout(json_mode: bool) -> CliResult<i32> {
    let s = load_session();
    if !s.token.is_empty() && !s.api_url.is_empty() {
        let device_id = crate::ipc::get_id();
        let uuid_str = crate::encode64(hbb_common::get_uuid());
        let _ = api_request(
            &s,
            Method::POST,
            "/api/logout",
            Some(json!({ "id": device_id, "uuid": uuid_str })),
        );
    }
    clear_session()?;
    let out = json!({ "ok": true, "logged_out": true });
    print_output(json_mode, &out, "Logged out and cleared shared session.");
    Ok(EXIT_OK)
}

fn cmd_password(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut old_pw: Option<String> = None;
    let mut new_pw: Option<String> = None;
    let mut old_stdin = false;
    let mut new_stdin = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--old-password" => old_pw = Some(take_flag_value(args, &mut i, "--old-password")?),
            "--new-password" => new_pw = Some(take_flag_value(args, &mut i, "--new-password")?),
            "--old-password-stdin" => {
                old_stdin = true;
                i += 1;
            }
            "--new-password-stdin" => {
                new_stdin = true;
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown password option: {other}"))),
        }
    }

    let old_val = if old_stdin {
        read_secret_stdin()?
    } else if let Some(v) = old_pw {
        v
    } else {
        std::env::var("RUSTDESK_OLD_PASSWORD").map_err(|_| {
            CliError::usage("Old password required via --old-password-stdin or RUSTDESK_OLD_PASSWORD")
        })?
    };
    let new_val = if new_stdin {
        read_secret_stdin()?
    } else if let Some(v) = new_pw {
        v
    } else {
        std::env::var("RUSTDESK_NEW_PASSWORD").map_err(|_| {
            CliError::usage("New password required via --new-password-stdin or RUSTDESK_NEW_PASSWORD")
        })?
    };

    let resp = api_request(
        &s,
        Method::POST,
        "/api/user/password",
        Some(json!({ "old_password": old_val, "new_password": new_val })),
    )?;
    print_output(json_mode, &resp, "Password updated successfully.");
    Ok(EXIT_OK)
}

fn cmd_devices(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let only_online = args.iter().any(|a| a == "--online");
    let resp = api_request(&s, Method::GET, "/api/account/devices", None)?;
    let mut devices = resp
        .get("devices")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    if only_online {
        devices.retain(|d| d.get("online").and_then(|v| v.as_bool()) == Some(true));
    }
    let out = json!({ "ok": true, "devices": devices });
    let human = if devices.is_empty() {
        "No devices found.".to_owned()
    } else {
        devices
            .iter()
            .map(|d| {
                let id = d.get("device_id").and_then(|v| v.as_str()).unwrap_or("-");
                let host = d.get("hostname").and_then(|v| v.as_str()).unwrap_or("-");
                let os = d.get("os").and_then(|v| v.as_str()).unwrap_or("-");
                let ip = d.get("last_ip").and_then(|v| v.as_str()).unwrap_or("-");
                let online = if d.get("online").and_then(|v| v.as_bool()) == Some(true) {
                    "online"
                } else {
                    "offline"
                };
                let self_tag = if d.get("is_self").and_then(|v| v.as_bool()) == Some(true) {
                    " [self]"
                } else {
                    ""
                };
                format!("{id}\t{online}\t{host}\t{os}\t{ip}{self_tag}")
            })
            .collect::<Vec<_>>()
            .join("\n")
    };
    print_output(json_mode, &out, &human);
    Ok(EXIT_OK)
}

fn cmd_unbind(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let target = args
        .first()
        .ok_or_else(|| CliError::usage("Usage: rustdesk-cli unbind <target>"))?;
    let dev_id = resolve_target_device_id(&s, target)?;
    let resp = api_request(
        &s,
        Method::DELETE,
        &format!("/api/account/devices/{}", url::form_urlencoded::byte_serialize(dev_id.as_bytes()).collect::<String>()),
        None,
    )?;
    print_output(
        json_mode,
        &resp,
        &format!("Unbound device {dev_id} from current account."),
    );
    Ok(EXIT_OK)
}

fn cmd_connect(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    if args.is_empty() {
        return Err(CliError::usage(
            "Usage: rustdesk-cli connect <target> [--mode desktop|file|terminal|port-forward] [--relay]",
        ));
    }
    let mut target = String::new();
    let mut mode = "desktop".to_owned();
    let mut relay = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--mode" => mode = take_flag_value(args, &mut i, "--mode")?,
            "--relay" => {
                relay = true;
                i += 1;
            }
            s if s.starts_with("--mode=") => mode = take_flag_value(args, &mut i, "--mode")?,
            pos if !pos.starts_with('-') && target.is_empty() => {
                target = pos.to_owned();
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown connect arg: {other}"))),
        }
    }
    let dev_id = resolve_target_device_id(&s, &target)?;
    let flag = match mode.as_str() {
        "desktop" => "--connect",
        "file" | "file-transfer" => "--file-transfer",
        "terminal" => "--terminal",
        "port-forward" => "--port-forward",
        other => {
            return Err(CliError::usage(format!(
                "Invalid --mode '{other}': expected desktop, file, terminal, or port-forward"
            )))
        }
    };
    let exe = std::env::current_exe()
        .map_err(|e| CliError::err(format!("Failed to locate client executable: {e}")))?;
    let mut cmd = Command::new(exe);
    cmd.arg(flag).arg(&dev_id);
    if relay {
        cmd.arg("--relay");
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let child = cmd
        .spawn()
        .map_err(|e| CliError::err(format!("Failed to launch GUI connection: {e}")))?;

    let out = json!({
        "ok": true,
        "device_id": dev_id,
        "mode": mode,
        "relay": relay,
        "pid": child.id(),
    });
    print_output(
        json_mode,
        &out,
        &format!("Launched {mode} session to {dev_id} (pid {})", child.id()),
    );
    Ok(EXIT_OK)
}

fn cmd_exec(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut target = String::new();
    let mut cwd: Option<String> = None;
    let mut timeout_secs: u64 = 60;
    let mut relay = false;
    let mut raw = false;
    let mut cmd_parts: Vec<String> = Vec::new();

    let mut i = 0;
    while i < args.len() {
        if args[i] == "--" {
            cmd_parts.extend(args[i + 1..].iter().cloned());
            break;
        }
        match args[i].as_str() {
            "--cwd" => cwd = Some(take_flag_value(args, &mut i, "--cwd")?),
            "--timeout" => {
                let v = take_flag_value(args, &mut i, "--timeout")?;
                timeout_secs = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --timeout: '{v}'")))?;
            }
            "--relay" => {
                relay = true;
                i += 1;
            }
            "--raw" => {
                raw = true;
                i += 1;
            }
            pos if target.is_empty() && !pos.starts_with('-') => {
                target = pos.to_owned();
                i += 1;
            }
            other => {
                cmd_parts.push(other.to_owned());
                i += 1;
            }
        }
    }

    if target.is_empty() || cmd_parts.is_empty() {
        return Err(CliError::usage(
            "Usage: rustdesk-cli exec <target> [--cwd <dir>] [--timeout <secs>] [--relay] [--raw] -- <command...>",
        ));
    }
    let command = if cmd_parts.len() == 1 {
        cmd_parts[0].clone()
    } else {
        cmd_parts.join(" ")
    };

    let dev_id = resolve_target_device_id(&s, &target)?;
    let res = remote::remote_exec(&dev_id, &command, cwd.as_deref(), timeout_secs, relay, raw)
        .map_err(|e| CliError::err(e.to_string()))?;

    let out = json!({
        "ok": res.exit_code == 0,
        "device_id": res.device_id,
        "exit_code": res.exit_code,
        "output": res.output,
    });
    if json_mode {
        println!("{out}");
    } else if !res.output.is_empty() {
        print!("{}", res.output);
        if !res.output.ends_with('\n') {
            println!();
        }
    }
    Ok(res.exit_code)
}

fn cmd_ls(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut target = String::new();
    let mut path = "/".to_owned();
    let mut path_set = false;
    let mut all = false;
    let mut timeout_secs: u64 = 30;
    let mut relay = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--all" | "-a" => {
                all = true;
                i += 1;
            }
            "--relay" => {
                relay = true;
                i += 1;
            }
            "--timeout" => {
                let v = take_flag_value(args, &mut i, "--timeout")?;
                timeout_secs = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --timeout: '{v}'")))?;
            }
            pos if !pos.starts_with('-') && target.is_empty() => {
                target = pos.to_owned();
                i += 1;
            }
            pos if !pos.starts_with('-') && !path_set => {
                path = pos.to_owned();
                path_set = true;
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown ls option: {other}"))),
        }
    }
    if target.is_empty() {
        return Err(CliError::usage(
            "Usage: rustdesk-cli ls <target> [path] [--all] [--timeout <secs>] [--relay]",
        ));
    }
    let dev_id = resolve_target_device_id(&s, &target)?;
    let resp = remote::remote_ls(&dev_id, &path, all, timeout_secs, relay)
        .map_err(|e| CliError::err(e.to_string()))?;
    let human = resp
        .get("entries")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .map(|e| {
                    format!(
                        "{}\t{}\t{}",
                        e.get("entry_type").and_then(|v| v.as_str()).unwrap_or("-"),
                        e.get("size").and_then(|v| v.as_u64()).unwrap_or(0),
                        e.get("name").and_then(|v| v.as_str()).unwrap_or("")
                    )
                })
                .collect::<Vec<_>>()
                .join("\n")
        })
        .unwrap_or_default();
    print_output(json_mode, &resp, &human);
    Ok(EXIT_OK)
}

fn cmd_cp(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut positionals = Vec::new();
    let mut overwrite = true;
    let mut hidden = false;
    let mut timeout_secs: u64 = 300;
    let mut relay = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--no-overwrite" => {
                overwrite = false;
                i += 1;
            }
            "--hidden" => {
                hidden = true;
                i += 1;
            }
            "--relay" => {
                relay = true;
                i += 1;
            }
            "--timeout" => {
                let v = take_flag_value(args, &mut i, "--timeout")?;
                timeout_secs = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --timeout: '{v}'")))?;
            }
            pos if !pos.starts_with('-') => {
                positionals.push(pos.to_owned());
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown cp option: {other}"))),
        }
    }
    if positionals.len() != 2 {
        return Err(CliError::usage(
            "Usage: rustdesk-cli cp <src> <dst> [--no-overwrite] [--hidden] [--timeout <secs>] [--relay]",
        ));
    }
    let resp = remote::remote_cp(
        &positionals[0],
        &positionals[1],
        overwrite,
        hidden,
        timeout_secs,
        relay,
        &|t| resolve_target_device_id(&s, t).map_err(|e| hbb_common::anyhow::anyhow!(e.message)),
    )
    .map_err(|e| CliError::err(e.to_string()))?;
    print_output(
        json_mode,
        &resp,
        &format!(
            "Transfer complete ({}): {} -> {}",
            resp["direction"].as_str().unwrap_or(""),
            resp["from"].as_str().unwrap_or(""),
            resp["to"].as_str().unwrap_or("")
        ),
    );
    Ok(EXIT_OK)
}

fn cmd_mkdir(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut pos = Vec::new();
    let mut timeout_secs: u64 = 30;
    let mut relay = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--relay" => {
                relay = true;
                i += 1;
            }
            "--timeout" => {
                let v = take_flag_value(args, &mut i, "--timeout")?;
                timeout_secs = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --timeout: '{v}'")))?;
            }
            p if !p.starts_with('-') => {
                pos.push(p.to_owned());
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown mkdir option: {other}"))),
        }
    }
    if pos.len() != 2 {
        return Err(CliError::usage("Usage: rustdesk-cli mkdir <target> <path>"));
    }
    let dev_id = resolve_target_device_id(&s, &pos[0])?;
    let resp = remote::remote_mkdir(&dev_id, &pos[1], timeout_secs, relay)
        .map_err(|e| CliError::err(e.to_string()))?;
    print_output(
        json_mode,
        &resp,
        &format!("Created directory {} on {}", pos[1], dev_id),
    );
    Ok(EXIT_OK)
}

fn cmd_rm(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let mut pos = Vec::new();
    let mut recursive = false;
    let mut timeout_secs: u64 = 60;
    let mut relay = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--recursive" | "-r" => {
                recursive = true;
                i += 1;
            }
            "--relay" => {
                relay = true;
                i += 1;
            }
            "--timeout" => {
                let v = take_flag_value(args, &mut i, "--timeout")?;
                timeout_secs = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --timeout: '{v}'")))?;
            }
            p if !p.starts_with('-') => {
                pos.push(p.to_owned());
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown rm option: {other}"))),
        }
    }
    if pos.len() != 2 {
        return Err(CliError::usage(
            "Usage: rustdesk-cli rm <target> <path> [--recursive]",
        ));
    }
    let dev_id = resolve_target_device_id(&s, &pos[0])?;
    let resp = remote::remote_rm(&dev_id, &pos[1], recursive, timeout_secs, relay)
        .map_err(|e| CliError::err(e.to_string()))?;
    print_output(
        json_mode,
        &resp,
        &format!("Removed {} on {}", pos[1], dev_id),
    );
    Ok(EXIT_OK)
}

fn parse_ssh_and_ports(
    args: &[String],
    allow_ports: bool,
    allow_account: bool,
) -> CliResult<(SshConfig, InitialPortsConfig, String, String, String)> {
    let mut ssh = SshConfig::default();
    let mut ports = InitialPortsConfig::default();
    let mut ssh_pw_stdin = false;
    let mut account_user = String::new();
    let mut account_role = String::new();
    let mut account_pw: Option<String> = None;
    let mut account_pw_stdin = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--host" => ssh.host = take_flag_value(args, &mut i, "--host")?,
            "--ssh-port" => {
                let v = take_flag_value(args, &mut i, "--ssh-port")?;
                ssh.port = v
                    .parse()
                    .map_err(|_| CliError::usage(format!("Invalid --ssh-port: '{v}'")))?;
            }
            "--user" | "--ssh-user" => ssh.username = take_flag_value(args, &mut i, "--user")?,
            "--auth" => ssh.auth_type = take_flag_value(args, &mut i, "--auth")?,
            "--ssh-password" => ssh.password = take_flag_value(args, &mut i, "--ssh-password")?,
            "--ssh-password-stdin" => {
                ssh_pw_stdin = true;
                i += 1;
            }
            "--key-path" => {
                ssh.private_key_path = take_flag_value(args, &mut i, "--key-path")?;
                ssh.auth_type = "key".to_owned();
            }
            "--passphrase" => ssh.passphrase = take_flag_value(args, &mut i, "--passphrase")?,
            "--api-port" if allow_ports => {
                ports.api_port = take_flag_value(args, &mut i, "--api-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --api-port"))?;
            }
            "--nat-port" if allow_ports => {
                ports.nat_port = take_flag_value(args, &mut i, "--nat-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --nat-port"))?;
            }
            "--rdv-port" if allow_ports => {
                ports.rendezvous_port = take_flag_value(args, &mut i, "--rdv-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --rdv-port"))?;
            }
            "--ws-port" if allow_ports => {
                ports.ws_port = take_flag_value(args, &mut i, "--ws-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --ws-port"))?;
            }
            "--relay-port" if allow_ports => {
                ports.relay_port = take_flag_value(args, &mut i, "--relay-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --relay-port"))?;
            }
            "--relay-ws-port" if allow_ports => {
                ports.relay_ws_port = take_flag_value(args, &mut i, "--relay-ws-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --relay-ws-port"))?;
            }
            "--extra-api-ports" if allow_ports => {
                ports.extra_api_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-api-ports")?)?;
            }
            "--extra-rdv-ports" if allow_ports => {
                ports.extra_rendezvous_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-rdv-ports")?)?;
            }
            "--extra-relay-ports" if allow_ports => {
                ports.extra_relay_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-relay-ports")?)?;
            }
            "--always-use-relay" if allow_ports => {
                ports.always_use_relay = true;
                i += 1;
            }
            "--account" if allow_account => {
                account_user = take_flag_value(args, &mut i, "--account")?;
            }
            "--role" if allow_account => {
                account_role = take_flag_value(args, &mut i, "--role")?;
            }
            "--account-password" if allow_account => {
                account_pw = Some(take_flag_value(args, &mut i, "--account-password")?);
            }
            "--account-password-stdin" if allow_account => {
                account_pw_stdin = true;
                i += 1;
            }
            other => return Err(CliError::usage(format!("Unknown server option: {other}"))),
        }
    }

    if ssh.auth_type == "password" {
        if ssh_pw_stdin {
            ssh.password = read_secret_stdin()?;
        } else if ssh.password.is_empty() {
            if let Ok(pw) = std::env::var("RUSTDESK_SSH_PASSWORD") {
                ssh.password = pw;
            }
        }
    } else if ssh.passphrase.is_empty() {
        if let Ok(pp) = std::env::var("RUSTDESK_SSH_PASSPHRASE") {
            ssh.passphrase = pp;
        }
    }

    let acct_pw = if allow_account {
        if account_pw_stdin {
            read_secret_stdin()?
        } else if let Some(p) = account_pw {
            p
        } else {
            std::env::var("RUSTDESK_REGISTER_PASSWORD").unwrap_or_default()
        }
    } else {
        String::new()
    };

    Ok((ssh, ports, account_user, acct_pw, account_role))
}

fn cmd_server(args: &[String], json_mode: bool) -> CliResult<i32> {
    let Some(sub) = args.first().map(|s| s.as_str()) else {
        return Err(CliError::usage(
            "Usage: rustdesk-cli server <inspect|deploy|register> [options]",
        ));
    };
    let rest = &args[1..];
    match sub {
        "inspect" => {
            let (ssh, _, _, _, _) = parse_ssh_and_ports(rest, false, false)?;
            let cfg_json =
                serde_json::to_string(&ssh).map_err(|e| CliError::err(e.to_string()))?;
            let raw = ssh_inspect_server(&cfg_json);
            let parsed: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if parsed.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    parsed
                        .get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Inspect failed"),
                ));
            }
            print_output(json_mode, &parsed, "");
            Ok(EXIT_OK)
        }
        "deploy" => {
            let (ssh, ports, _, _, _) = parse_ssh_and_ports(rest, true, false)?;
            let cfg_json =
                serde_json::to_string(&ssh).map_err(|e| CliError::err(e.to_string()))?;
            let ports_json =
                serde_json::to_string(&ports).map_err(|e| CliError::err(e.to_string()))?;
            let raw = ssh_deploy_server(&cfg_json, &ports_json);
            let parsed: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if parsed.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    parsed
                        .get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Deploy failed"),
                ));
            }
            print_output(json_mode, &parsed, "");
            Ok(EXIT_OK)
        }
        "register" => {
            let (ssh, _, acct_user, acct_pw, acct_role) = parse_ssh_and_ports(rest, false, true)?;
            if acct_user.trim().is_empty() || acct_pw.is_empty() {
                return Err(CliError::usage(
                    "register requires --account and password (--account-password-stdin or RUSTDESK_REGISTER_PASSWORD)",
                ));
            }
            let cfg_json =
                serde_json::to_string(&ssh).map_err(|e| CliError::err(e.to_string()))?;
            let raw = ssh_register_account(&cfg_json, &acct_user, &acct_pw, &acct_role);
            let parsed: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if parsed.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    parsed
                        .get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Register failed"),
                ));
            }
            print_output(json_mode, &parsed, "");
            Ok(EXIT_OK)
        }
        other => Err(CliError::usage(format!(
            "Unknown server subcommand '{other}': expected inspect, deploy, or register"
        ))),
    }
}

fn parse_firewall_args(
    args: &[String],
    allow_ports: bool,
    allow_sync_flags: bool,
) -> CliResult<(
    crate::cloud_firewall::FirewallCredentials,
    crate::cloud_firewall::FirewallPortsSpec,
    bool, // prune_stale
    bool, // dry_run
    bool, // from_server
    bool, // ports_given
)> {
    let mut creds = crate::cloud_firewall::FirewallCredentials {
        provider: "aliyun".to_owned(),
        ..Default::default()
    };
    let mut ports = crate::cloud_firewall::FirewallPortsSpec::default();
    let mut prune_stale = false;
    let mut dry_run = false;
    let mut from_server = false;
    let mut ports_given = false;
    let mut sk_stdin = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--provider" => creds.provider = take_flag_value(args, &mut i, "--provider")?,
            "--ak" | "--access-key-id" => {
                creds.access_key_id = take_flag_value(args, &mut i, "--ak")?
            }
            "--sk" | "--access-key-secret" => {
                creds.access_key_secret = take_flag_value(args, &mut i, "--sk")?
            }
            "--sk-stdin" => {
                sk_stdin = true;
                i += 1;
            }
            "--sts-token" | "--security-token" => {
                creds.security_token = take_flag_value(args, &mut i, "--sts-token")?
            }
            "--region" | "--region-id" => {
                creds.region_id = take_flag_value(args, &mut i, "--region")?
            }
            "--sg" | "--security-group-id" => {
                creds.security_group_id = take_flag_value(args, &mut i, "--sg")?
            }
            "--instance-id" => {
                creds.instance_id = take_flag_value(args, &mut i, "--instance-id")?
            }
            "--target-ip" | "--ip" => {
                creds.target_ip = take_flag_value(args, &mut i, "--target-ip")?
            }
            "--source-cidr" | "--cidr" => {
                creds.source_cidr = take_flag_value(args, &mut i, "--source-cidr")?
            }
            "--endpoint" => {
                creds.endpoint_override = take_flag_value(args, &mut i, "--endpoint")?
            }
            "--use-saved" => {
                creds.use_saved_profile = true;
                i += 1;
            }
            "--save-profile" => {
                creds.save_profile = true;
                i += 1;
            }
            "--prune" if allow_sync_flags => {
                prune_stale = true;
                i += 1;
            }
            "--dry-run" if allow_sync_flags => {
                dry_run = true;
                i += 1;
            }
            "--from-server" if allow_sync_flags => {
                from_server = true;
                i += 1;
            }
            "--api-port" if allow_ports => {
                ports.api_port = take_flag_value(args, &mut i, "--api-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --api-port"))?;
                ports_given = true;
            }
            "--nat-port" if allow_ports => {
                ports.nat_port = take_flag_value(args, &mut i, "--nat-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --nat-port"))?;
                ports_given = true;
            }
            "--rdv-port" if allow_ports => {
                ports.rendezvous_port = take_flag_value(args, &mut i, "--rdv-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --rdv-port"))?;
                ports_given = true;
            }
            "--ws-port" if allow_ports => {
                ports.ws_port = take_flag_value(args, &mut i, "--ws-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --ws-port"))?;
                ports_given = true;
            }
            "--relay-port" if allow_ports => {
                ports.relay_port = take_flag_value(args, &mut i, "--relay-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --relay-port"))?;
                ports_given = true;
            }
            "--relay-ws-port" if allow_ports => {
                ports.relay_ws_port = take_flag_value(args, &mut i, "--relay-ws-port")?
                    .parse()
                    .map_err(|_| CliError::usage("Invalid --relay-ws-port"))?;
                ports_given = true;
            }
            "--extra-api-ports" if allow_ports => {
                ports.extra_api_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-api-ports")?)?;
                ports_given = true;
            }
            "--extra-rdv-ports" if allow_ports => {
                ports.extra_rendezvous_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-rdv-ports")?)?;
                ports_given = true;
            }
            "--extra-relay-ports" if allow_ports => {
                ports.extra_relay_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--extra-relay-ports")?)?;
                ports_given = true;
            }
            "--custom-tcp-ports" if allow_ports => {
                ports.custom_tcp_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--custom-tcp-ports")?)?;
                ports_given = true;
            }
            "--custom-udp-ports" if allow_ports => {
                ports.custom_udp_ports =
                    parse_csv_ports(&take_flag_value(args, &mut i, "--custom-udp-ports")?)?;
                ports_given = true;
            }
            other => return Err(CliError::usage(format!("Unknown firewall option: {other}"))),
        }
    }

    if sk_stdin {
        creds.access_key_secret = read_secret_stdin()?;
    }
    if creds.provider.trim().eq_ignore_ascii_case("aliyun") {
        if creds.access_key_id.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_ACCESS_KEY_ID") {
                creds.access_key_id = v;
            }
        }
        if creds.access_key_secret.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_ACCESS_KEY_SECRET") {
                creds.access_key_secret = v;
            }
        }
        if creds.security_token.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_SECURITY_TOKEN") {
                creds.security_token = v;
            }
        }
        if creds.region_id.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_REGION_ID") {
                creds.region_id = v;
            }
        }
        if creds.security_group_id.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_SECURITY_GROUP_ID") {
                creds.security_group_id = v;
            }
        }
        if creds.source_cidr.trim().is_empty() {
            if let Ok(v) = std::env::var("ALIYUN_SOURCE_CIDR") {
                creds.source_cidr = v;
            }
        }
    }

    Ok((creds, ports, prune_stale, dry_run, from_server, ports_given))
}

fn cmd_firewall(args: &[String], json_mode: bool) -> CliResult<i32> {
    let Some(sub) = args.first().map(|s| s.as_str()) else {
        return Err(CliError::usage(
            "Usage: rustdesk-cli firewall <providers|profile|inspect|sync|revoke> [options]",
        ));
    };
    let rest = &args[1..];
    match sub {
        "providers" => {
            let raw = crate::cloud_firewall::list_providers_json();
            let val: Value = serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": true }));
            print_output(json_mode, &val, "");
            Ok(EXIT_OK)
        }
        "profile" => {
            let action = rest.first().map(|s| s.as_str()).unwrap_or("show");
            let p_rest = if rest.is_empty() { &[] } else { &rest[1..] };
            match action {
                "show" => {
                    let mut provider = "aliyun".to_owned();
                    let mut i = 0;
                    while i < p_rest.len() {
                        match p_rest[i].as_str() {
                            "--provider" => {
                                provider = take_flag_value(p_rest, &mut i, "--provider")?
                            }
                            other => {
                                return Err(CliError::usage(format!(
                                    "Unknown firewall profile show option: {other}"
                                )))
                            }
                        }
                    }
                    let raw = crate::cloud_firewall::get_profile_summary_json(&provider);
                    let val: Value = serde_json::from_str(&raw)
                        .unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
                    print_output(json_mode, &val, "");
                    Ok(EXIT_OK)
                }
                "save" => {
                    let (creds, _, _, _, _, _) = parse_firewall_args(p_rest, false, false)?;
                    let req = json!({
                        "provider": creds.provider,
                        "access_key_id": creds.access_key_id,
                        "access_key_secret": creds.access_key_secret,
                        "security_token": creds.security_token,
                        "region_id": creds.region_id,
                        "security_group_id": creds.security_group_id,
                        "instance_id": creds.instance_id,
                        "target_ip": creds.target_ip,
                        "source_cidr": creds.source_cidr,
                    });
                    let raw = crate::cloud_firewall::save_profile_json(&req.to_string());
                    let val: Value = serde_json::from_str(&raw)
                        .unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
                    if val.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                        return Err(CliError::err(
                            val.get("error")
                                .and_then(|v| v.as_str())
                                .unwrap_or("Failed to save profile"),
                        ));
                    }
                    print_output(json_mode, &val, "Saved cloud firewall profile (mode 0600).");
                    Ok(EXIT_OK)
                }
                "clear" => {
                    let mut provider = "aliyun".to_owned();
                    let mut i = 0;
                    while i < p_rest.len() {
                        match p_rest[i].as_str() {
                            "--provider" => {
                                provider = take_flag_value(p_rest, &mut i, "--provider")?
                            }
                            other => {
                                return Err(CliError::usage(format!(
                                    "Unknown firewall profile clear option: {other}"
                                )))
                            }
                        }
                    }
                    let raw = crate::cloud_firewall::clear_profile_json(&provider);
                    let val: Value = serde_json::from_str(&raw)
                        .unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
                    print_output(json_mode, &val, "Cleared saved cloud firewall profile.");
                    Ok(EXIT_OK)
                }
                other => Err(CliError::usage(format!(
                    "Unknown firewall profile subcommand '{other}': expected show, save, or clear"
                ))),
            }
        }
        "inspect" => {
            let (creds, _, _, _, _, _) = parse_firewall_args(rest, false, false)?;
            let cfg_json =
                serde_json::to_string(&creds).map_err(|e| CliError::err(e.to_string()))?;
            let raw = crate::cloud_firewall::inspect_firewall_json(&cfg_json);
            let val: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if val.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    val.get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Firewall inspect failed"),
                ));
            }
            print_output(json_mode, &val, "");
            Ok(EXIT_OK)
        }
        "sync" => {
            let (mut creds, mut ports, prune_stale, dry_run, from_server, _) =
                parse_firewall_args(rest, true, true)?;
            if from_server {
                let s = require_session()?;
                let cfg = api_request(&s, Method::GET, "/api/admin/config", None)?;
                let net = cfg.get("network").cloned().unwrap_or_else(|| json!({}));
                if let Some(p) = net.get("api_port").and_then(|v| v.as_u64()) {
                    ports.api_port = p as u16;
                }
                if let Some(p) = net.get("rendezvous_port").and_then(|v| v.as_u64()) {
                    ports.rendezvous_port = p as u16;
                }
                if let Some(p) = net.get("nat_port").and_then(|v| v.as_u64()) {
                    ports.nat_port = p as u16;
                }
                if let Some(p) = net.get("ws_port").and_then(|v| v.as_u64()) {
                    ports.ws_port = p as u16;
                }
                if let Some(p) = net.get("relay_port").and_then(|v| v.as_u64()) {
                    ports.relay_port = p as u16;
                }
                if let Some(p) = net.get("relay_ws_port").and_then(|v| v.as_u64()) {
                    ports.relay_ws_port = p as u16;
                }
                ports.extra_api_ports = serde_json::from_value(
                    net.get("extra_api_ports").cloned().unwrap_or_else(|| json!([])),
                )
                .unwrap_or_default();
                ports.extra_rendezvous_ports = serde_json::from_value(
                    net.get("extra_rendezvous_ports")
                        .cloned()
                        .unwrap_or_else(|| json!([])),
                )
                .unwrap_or_default();
                ports.extra_relay_ports = serde_json::from_value(
                    net.get("extra_relay_ports")
                        .cloned()
                        .unwrap_or_else(|| json!([])),
                )
                .unwrap_or_default();
                if creds.target_ip.trim().is_empty() && creds.security_group_id.trim().is_empty() {
                    creds.target_ip = server_host_from_api_url(&s.api_url)
                        .trim_matches(|c| c == '[' || c == ']')
                        .to_owned();
                }
            }
            let creds_json =
                serde_json::to_string(&creds).map_err(|e| CliError::err(e.to_string()))?;
            let ports_json =
                serde_json::to_string(&ports).map_err(|e| CliError::err(e.to_string()))?;
            let raw = crate::cloud_firewall::sync_firewall_json(
                &creds_json,
                &ports_json,
                prune_stale,
                dry_run,
            );
            let val: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if val.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    val.get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Firewall sync failed"),
                ));
            }
            print_output(json_mode, &val, "");
            Ok(EXIT_OK)
        }
        "revoke" => {
            let (creds, ports, _, dry_run, _, ports_given) =
                parse_firewall_args(rest, true, true)?;
            let creds_json =
                serde_json::to_string(&creds).map_err(|e| CliError::err(e.to_string()))?;
            let ports_json = if ports_given {
                serde_json::to_string(&ports).map_err(|e| CliError::err(e.to_string()))?
            } else {
                String::new()
            };
            let raw =
                crate::cloud_firewall::revoke_firewall_json(&creds_json, &ports_json, dry_run);
            let val: Value =
                serde_json::from_str(&raw).unwrap_or_else(|_| json!({ "ok": false, "error": raw }));
            if val.get("ok").and_then(|v| v.as_bool()) != Some(true) {
                return Err(CliError::err(
                    val.get("error")
                        .and_then(|v| v.as_str())
                        .unwrap_or("Firewall revoke failed"),
                ));
            }
            print_output(json_mode, &val, "");
            Ok(EXIT_OK)
        }
        other => Err(CliError::usage(format!(
            "Unknown firewall subcommand '{other}': expected providers, profile, inspect, sync, or revoke"
        ))),
    }
}

fn cmd_admin(args: &[String], json_mode: bool) -> CliResult<i32> {
    let s = require_session()?;
    let Some(sub) = args.first().map(|x| x.as_str()) else {
        return Err(CliError::usage(
            "Usage: rustdesk-cli admin <overview|config|ports|relay|users|devices|kick|restart|logs>",
        ));
    };
    let rest = &args[1..];
    match sub {
        "overview" => {
            let resp = api_request(&s, Method::GET, "/api/admin/overview", None)?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "config" => {
            let resp = api_request(&s, Method::GET, "/api/admin/config", None)?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "ports" => {
            let cur = api_request(&s, Method::GET, "/api/admin/config", None)?;
            let net = cur.get("network").cloned().unwrap_or_else(|| json!({}));
            let mut api_port = net.get("api_port").and_then(|v| v.as_u64()).unwrap_or(21114) as u16;
            let mut rdv_port = net
                .get("rendezvous_port")
                .and_then(|v| v.as_u64())
                .unwrap_or(21116) as u16;
            let mut nat_port = net.get("nat_port").and_then(|v| v.as_u64()).unwrap_or(21115) as u16;
            let mut ws_port = net.get("ws_port").and_then(|v| v.as_u64()).unwrap_or(21118) as u16;
            let mut relay_port =
                net.get("relay_port").and_then(|v| v.as_u64()).unwrap_or(21117) as u16;
            let mut relay_ws_port = net
                .get("relay_ws_port")
                .and_then(|v| v.as_u64())
                .unwrap_or(21119) as u16;
            let mut extra_api: Vec<u16> = serde_json::from_value(
                net.get("extra_api_ports").cloned().unwrap_or_else(|| json!([])),
            )
            .unwrap_or_default();
            let mut extra_rdv: Vec<u16> = serde_json::from_value(
                net.get("extra_rendezvous_ports")
                    .cloned()
                    .unwrap_or_else(|| json!([])),
            )
            .unwrap_or_default();
            let mut extra_relay: Vec<u16> = serde_json::from_value(
                net.get("extra_relay_ports")
                    .cloned()
                    .unwrap_or_else(|| json!([])),
            )
            .unwrap_or_default();

            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--api-port" => {
                        api_port = take_flag_value(rest, &mut i, "--api-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --api-port"))?;
                    }
                    "--rdv-port" => {
                        rdv_port = take_flag_value(rest, &mut i, "--rdv-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --rdv-port"))?;
                    }
                    "--nat-port" => {
                        nat_port = take_flag_value(rest, &mut i, "--nat-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --nat-port"))?;
                    }
                    "--ws-port" => {
                        ws_port = take_flag_value(rest, &mut i, "--ws-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --ws-port"))?;
                    }
                    "--relay-port" => {
                        relay_port = take_flag_value(rest, &mut i, "--relay-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --relay-port"))?;
                    }
                    "--relay-ws-port" => {
                        relay_ws_port = take_flag_value(rest, &mut i, "--relay-ws-port")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --relay-ws-port"))?;
                    }
                    "--extra-api-ports" => {
                        extra_api =
                            parse_csv_ports(&take_flag_value(rest, &mut i, "--extra-api-ports")?)?;
                    }
                    "--extra-rdv-ports" => {
                        extra_rdv =
                            parse_csv_ports(&take_flag_value(rest, &mut i, "--extra-rdv-ports")?)?;
                    }
                    "--extra-relay-ports" => {
                        extra_relay =
                            parse_csv_ports(&take_flag_value(rest, &mut i, "--extra-relay-ports")?)?;
                    }
                    other => return Err(CliError::usage(format!("Unknown admin ports flag: {other}"))),
                }
            }

            let resp = api_request(
                &s,
                Method::PUT,
                "/api/admin/config/ports",
                Some(json!({
                    "api_port": api_port,
                    "extra_api_ports": extra_api,
                    "rendezvous_port": rdv_port,
                    "nat_port": nat_port,
                    "ws_port": ws_port,
                    "extra_rendezvous_ports": extra_rdv,
                    "relay_port": relay_port,
                    "relay_ws_port": relay_ws_port,
                    "extra_relay_ports": extra_relay,
                })),
            )?;
            let host = server_host_from_api_url(&s.api_url);
            let scheme = url::Url::parse(&s.api_url)
                .map(|u| u.scheme().to_owned())
                .unwrap_or_else(|_| "http".to_owned());
            let new_api = format!("{scheme}://{host}:{api_port}");
            let new_rdv = format!("{host}:{rdv_port}");
            let new_relay = format!("{host}:{relay_port}");
            let _ = sync_session(
                &new_api,
                &new_rdv,
                &new_relay,
                "",
                &s.token,
                &s.username,
                s.is_admin,
                None,
            );
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "relay" => {
            let cur = api_request(&s, Method::GET, "/api/admin/config", None)?;
            let mut rp = cur.get("relay_policy").cloned().unwrap_or_else(|| json!({}));
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--always-use-relay" => {
                        let v = parse_bool(&take_flag_value(rest, &mut i, "--always-use-relay")?)?;
                        rp["always_use_relay"] = json!(v);
                    }
                    "--single-bw" => {
                        let v: f64 = take_flag_value(rest, &mut i, "--single-bw")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --single-bw"))?;
                        rp["single_bandwidth_mbps"] = json!(v);
                    }
                    "--total-bw" => {
                        let v: f64 = take_flag_value(rest, &mut i, "--total-bw")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --total-bw"))?;
                        rp["total_bandwidth_mbps"] = json!(v);
                    }
                    "--limit-speed" => {
                        let v: f64 = take_flag_value(rest, &mut i, "--limit-speed")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --limit-speed"))?;
                        rp["limit_speed_mbps"] = json!(v);
                    }
                    "--downgrade-threshold" => {
                        let v: f64 = take_flag_value(rest, &mut i, "--downgrade-threshold")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --downgrade-threshold"))?;
                        rp["downgrade_threshold"] = json!(v);
                    }
                    "--downgrade-secs" => {
                        let v: u64 = take_flag_value(rest, &mut i, "--downgrade-secs")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --downgrade-secs"))?;
                        rp["downgrade_start_check_secs"] = json!(v);
                    }
                    other => return Err(CliError::usage(format!("Unknown admin relay flag: {other}"))),
                }
            }
            let resp = api_request(&s, Method::PUT, "/api/admin/config/relay", Some(rp))?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "users" => cmd_admin_users(&s, rest, json_mode),
        "devices" => {
            let resp = api_request(&s, Method::GET, "/api/admin/devices", None)?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "kick" => {
            let dev_id = rest
                .first()
                .ok_or_else(|| CliError::usage("Usage: rustdesk-cli admin kick <device_id>"))?;
            let resp = api_request(
                &s,
                Method::POST,
                &format!(
                    "/api/admin/devices/{}/kick",
                    url::form_urlencoded::byte_serialize(dev_id.as_bytes()).collect::<String>()
                ),
                Some(json!({})),
            )?;
            print_output(json_mode, &resp, &format!("Kicked device {dev_id}."));
            Ok(EXIT_OK)
        }
        "restart" => {
            let target = rest.first().map(|x| x.as_str()).unwrap_or("all");
            let resp = api_request(
                &s,
                Method::POST,
                "/api/admin/service/restart",
                Some(json!({ "target": target })),
            )?;
            print_output(json_mode, &resp, &format!("Restart scheduled: {target}"));
            Ok(EXIT_OK)
        }
        "logs" => {
            let mut service = "hbbs".to_owned();
            let mut lines: usize = 200;
            let mut q = String::new();
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--service" => service = take_flag_value(rest, &mut i, "--service")?,
                    "--lines" => {
                        lines = take_flag_value(rest, &mut i, "--lines")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --lines"))?;
                    }
                    "--q" => q = take_flag_value(rest, &mut i, "--q")?,
                    other => return Err(CliError::usage(format!("Unknown admin logs flag: {other}"))),
                }
            }
            let mut query = format!("/api/admin/logs?service={service}&lines={lines}");
            if !q.trim().is_empty() {
                let enc: String = url::form_urlencoded::byte_serialize(q.trim().as_bytes()).collect();
                query.push_str(&format!("&q={enc}"));
            }
            let resp = api_request(&s, Method::GET, &query, None)?;
            let human = resp
                .get("lines")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str())
                        .collect::<Vec<_>>()
                        .join("\n")
                })
                .unwrap_or_default();
            print_output(json_mode, &resp, &human);
            Ok(EXIT_OK)
        }
        other => Err(CliError::usage(format!("Unknown admin subcommand: {other}"))),
    }
}

fn cmd_admin_users(s: &SharedSession, args: &[String], json_mode: bool) -> CliResult<i32> {
    let sub = args.first().map(|x| x.as_str()).unwrap_or("list");
    let rest = if args.is_empty() { &[] } else { &args[1..] };
    match sub {
        "list" => {
            let resp = api_request(s, Method::GET, "/api/admin/users", None)?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "create" => {
            let mut username = String::new();
            let mut role = "user".to_owned();
            let mut pw: Option<String> = None;
            let mut pw_stdin = false;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--username" => username = take_flag_value(rest, &mut i, "--username")?,
                    "--role" => role = take_flag_value(rest, &mut i, "--role")?,
                    "--password" => pw = Some(take_flag_value(rest, &mut i, "--password")?),
                    "--password-stdin" => {
                        pw_stdin = true;
                        i += 1;
                    }
                    other => {
                        return Err(CliError::usage(format!(
                            "Unknown admin users create flag: {other}"
                        )))
                    }
                }
            }
            if username.trim().is_empty() {
                return Err(CliError::usage("--username is required"));
            }
            let password = if pw_stdin {
                read_secret_stdin()?
            } else if let Some(p) = pw {
                p
            } else {
                std::env::var("RUSTDESK_NEW_PASSWORD").map_err(|_| {
                    CliError::usage("Password required via --password-stdin or RUSTDESK_NEW_PASSWORD")
                })?
            };
            let resp = api_request(
                s,
                Method::POST,
                "/api/admin/users",
                Some(json!({ "username": username, "password": password, "role": role })),
            )?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "update" => {
            let id = rest.first().ok_or_else(|| {
                CliError::usage("Usage: rustdesk-cli admin users update <id> [--role r] [--status 0|1]")
            })?;
            let mut payload = json!({});
            let mut i = 1;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--role" => payload["role"] = json!(take_flag_value(rest, &mut i, "--role")?),
                    "--status" => {
                        let v: i64 = take_flag_value(rest, &mut i, "--status")?
                            .parse()
                            .map_err(|_| CliError::usage("Invalid --status (0 or 1)"))?;
                        payload["status"] = json!(v);
                    }
                    other => {
                        return Err(CliError::usage(format!(
                            "Unknown admin users update flag: {other}"
                        )))
                    }
                }
            }
            let resp = api_request(
                s,
                Method::PATCH,
                &format!("/api/admin/users/{id}"),
                Some(payload),
            )?;
            print_output(json_mode, &resp, "");
            Ok(EXIT_OK)
        }
        "reset-password" => {
            let id = rest.first().ok_or_else(|| {
                CliError::usage(
                    "Usage: rustdesk-cli admin users reset-password <id> [--new-password-stdin]",
                )
            })?;
            let mut pw: Option<String> = None;
            let mut pw_stdin = false;
            let mut i = 1;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--new-password" => pw = Some(take_flag_value(rest, &mut i, "--new-password")?),
                    "--new-password-stdin" | "--password-stdin" => {
                        pw_stdin = true;
                        i += 1;
                    }
                    other => {
                        return Err(CliError::usage(format!(
                            "Unknown reset-password flag: {other}"
                        )))
                    }
                }
            }
            let new_pw = if pw_stdin {
                read_secret_stdin()?
            } else if let Some(p) = pw {
                p
            } else {
                std::env::var("RUSTDESK_NEW_PASSWORD").map_err(|_| {
                    CliError::usage(
                        "New password required via --new-password-stdin or RUSTDESK_NEW_PASSWORD",
                    )
                })?
            };
            let resp = api_request(
                s,
                Method::POST,
                &format!("/api/admin/users/{id}/password"),
                Some(json!({ "new_password": new_pw })),
            )?;
            print_output(json_mode, &resp, "Password reset successfully.");
            Ok(EXIT_OK)
        }
        "delete" => {
            let id = rest
                .first()
                .ok_or_else(|| CliError::usage("Usage: rustdesk-cli admin users delete <id>"))?;
            let resp = api_request(s, Method::DELETE, &format!("/api/admin/users/{id}"), None)?;
            print_output(json_mode, &resp, &format!("Deleted user {id}."));
            Ok(EXIT_OK)
        }
        other => Err(CliError::usage(format!(
            "Unknown admin users subcommand: {other}"
        ))),
    }
}

fn cmd_skill(args: &[String], json_mode: bool) -> CliResult<i32> {
    let sub = args.first().map(|x| x.as_str()).unwrap_or("status");
    let rest = if args.is_empty() { &[] } else { &args[1..] };
    match sub {
        "show" => {
            let mut doc = "skill".to_owned();
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--doc" => doc = take_flag_value(rest, &mut i, "--doc")?,
                    other => return Err(CliError::usage(format!("Unknown skill show flag: {other}"))),
                }
            }
            let content = skill::get_skill_doc(&doc);
            if json_mode {
                println!(
                    "{}",
                    json!({ "ok": true, "doc": doc, "content": content })
                );
            } else {
                print!("{content}");
            }
            Ok(EXIT_OK)
        }
        "status" => {
            let info = skill::get_cli_integration_info();
            let human = format!(
                "CLI: {} (alias available: {})\nBundled Skill: {}\nTargets:\n{}",
                info["cli_command"].as_str().unwrap_or(""),
                info["alias_available"].as_bool().unwrap_or(false),
                info["bundled_skill_dir"].as_str().unwrap_or(""),
                info["targets"]
                    .as_array()
                    .map(|arr| arr
                        .iter()
                        .map(|t| format!(
                            "  - {} ({}): {} [{}]",
                            t["id"].as_str().unwrap_or(""),
                            t["label"].as_str().unwrap_or(""),
                            t["path"].as_str().unwrap_or(""),
                            if t["installed"].as_bool() == Some(true) {
                                "installed"
                            } else {
                                "not installed"
                            }
                        ))
                        .collect::<Vec<_>>()
                        .join("\n"))
                    .unwrap_or_default()
            );
            print_output(json_mode, &info, &human);
            Ok(EXIT_OK)
        }
        "install" => {
            let mut target = "all".to_owned();
            let mut dir = String::new();
            let mut force = true;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--target" => target = take_flag_value(rest, &mut i, "--target")?,
                    "--dir" => dir = take_flag_value(rest, &mut i, "--dir")?,
                    "--force" => {
                        force = true;
                        i += 1;
                    }
                    "--no-force" => {
                        force = false;
                        i += 1;
                    }
                    other => {
                        return Err(CliError::usage(format!(
                            "Unknown skill install flag: {other}"
                        )))
                    }
                }
            }
            let installed = skill::install_skill_with_force(&target, &dir, force)
                .map_err(|e| CliError::err(e.to_string()))?;
            let out = json!({ "ok": true, "installed": installed });
            print_output(
                json_mode,
                &out,
                &format!("Installed skill to:\n{}", installed.join("\n")),
            );
            Ok(EXIT_OK)
        }
        "uninstall" => {
            let mut target = String::new();
            let mut dir = String::new();
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--target" => target = take_flag_value(rest, &mut i, "--target")?,
                    "--dir" => dir = take_flag_value(rest, &mut i, "--dir")?,
                    other => {
                        return Err(CliError::usage(format!(
                            "Unknown skill uninstall flag: {other}"
                        )))
                    }
                }
            }
            if target.is_empty() && dir.is_empty() {
                return Err(CliError::usage(
                    "Specify --target <antigravity|claude|codex|openclaw|all> or --dir <path>",
                ));
            }
            let removed = skill::uninstall_skill(&target, &dir)
                .map_err(|e| CliError::err(e.to_string()))?;
            let out = json!({ "ok": true, "removed": removed });
            print_output(
                json_mode,
                &out,
                if removed.is_empty() {
                    "Nothing to remove."
                } else {
                    "Removed skill files."
                },
            );
            Ok(EXIT_OK)
        }
        other => Err(CliError::usage(format!(
            "Unknown skill subcommand '{other}': expected show, status, install, or uninstall"
        ))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_normalize_api_url() {
        assert_eq!(normalize_api_url("192.168.1.10"), "http://192.168.1.10:21114");
        assert_eq!(
            normalize_api_url("192.168.1.10:31114/"),
            "http://192.168.1.10:31114"
        );
        assert_eq!(
            normalize_api_url("https://rd.example.com"),
            "https://rd.example.com"
        );
        assert_eq!(normalize_api_url("::1"), "http://[::1]:21114");
        assert_eq!(normalize_api_url("[::1]:31114"), "http://[::1]:31114");
        assert_eq!(normalize_api_url(""), "");
    }

    #[test]
    fn test_extract_exec_output_ignores_split_echo() {
        let tok = "a1b2c3d4e5f60708";
        let echoed_cmd =
            format!("printf '__RD_BEG''IN_{tok}__\\n'; printf '%s' 'abc' | base64 -d | sh; printf '\\n__RD_E''ND_{tok}:%d__\\n' \"$__rd_rc\"\r\n");
        let real = format!(
            "{echoed_cmd}__RD_BEGIN_{tok}__\r\nline1\r\nline2\r\n__RD_END_{tok}:7__\r\n$ "
        );
        let (out, rc) = remote::extract_exec_output(&real, tok, true).expect("marker matched");
        assert_eq!(rc, 7);
        assert_eq!(out, "line1\nline2");
    }

    #[test]
    fn test_parse_cp_spec() {
        let up = remote::parse_cp_spec("/tmp/a.txt", "dev-box:/remote/dir/").unwrap();
        assert_eq!(
            up,
            remote::CpDirection::Upload {
                local_src: "/tmp/a.txt".to_owned(),
                target: "dev-box".to_owned(),
                remote_dst: "/remote/dir/a.txt".to_owned(),
            }
        );

        let down_dir = std::env::temp_dir();
        let down = remote::parse_cp_spec(
            "123456:/etc/hosts",
            &down_dir.to_string_lossy(),
        )
        .unwrap();
        assert_eq!(
            down,
            remote::CpDirection::Download {
                target: "123456".to_owned(),
                remote_src: "/etc/hosts".to_owned(),
                local_dst: down_dir.join("hosts").to_string_lossy().to_string(),
            }
        );

        assert!(remote::parse_cp_spec("./a", "./b").is_err());
        assert!(remote::parse_cp_spec("dev1:/a", "dev2:/b").is_err());
    }

    #[test]
    fn test_skill_install_and_uninstall_in_temp_dir() {
        let dir = std::env::temp_dir().join(format!("wgq_skill_test_{}", uuid::Uuid::new_v4()));
        let installed = skill::install_skill_to_dir(&dir, true).unwrap();
        assert!(installed.join("SKILL.md").is_file());
        assert!(installed.join("references/cli-reference.md").is_file());
        assert!(skill::install_skill_to_dir(&dir, false).is_err());
        let removed = skill::uninstall_skill_from_dir(&dir).unwrap();
        assert!(removed);
        assert!(!dir.exists());
    }

    #[test]
    fn test_cli_skill_doc_has_no_private_key_material() {
        let s = skill::get_skill_doc("skill");
        let r = skill::get_skill_doc("reference");
        assert!(s.contains("name: wgq-rustdesk"));
        assert!(r.contains("rustdesk-cli"));
        assert!(!s.contains("BEGIN PRIVATE KEY"));
        assert!(!r.contains("BEGIN PRIVATE KEY"));
    }
}
