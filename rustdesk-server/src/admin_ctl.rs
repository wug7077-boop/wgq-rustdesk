use crate::{
    auth::{hash_password, validate_role, validate_username},
    config::{ManagedMarker, PortsSummary, ServerConfig, DEFAULT_CONFIG_FILE},
    database::Database,
    version,
};
use hbb_common::{bail, tokio, ResultType};
use serde::{Deserialize, Serialize};
use std::{
    io::Read,
    path::{Path, PathBuf},
};

#[derive(Debug, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum AdminCtlRequest {
    Inspect,
    RegisterUser {
        username: String,
        password: String,
        #[serde(default)]
        role: Option<String>,
    },
    HealthPorts,
}

#[derive(Debug, Serialize)]
pub struct InspectResponse {
    pub ok: bool,
    pub managed: bool,
    pub version: String,
    pub installed_at: Option<String>,
    pub install_dir: Option<String>,
    pub work_dir: String,
    pub ports: PortsSummary,
    pub relay_policy: crate::config::RelayPolicyConfig,
    pub user_count: i64,
    pub has_admin: bool,
    pub device_count: i64,
}

pub fn run_cli(args: &[String]) -> i32 {
    let mut work_dir = PathBuf::from(".");
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--work-dir" | "-w" => {
                if i + 1 < args.len() {
                    work_dir = PathBuf::from(&args[i + 1]);
                    i += 2;
                    continue;
                } else {
                    println!(
                        "{}",
                        serde_json::json!({"ok": false, "error": "--work-dir requires a path"})
                    );
                    return 1;
                }
            }
            _ => i += 1,
        }
    }

    let mut input = String::new();
    if let Err(e) = std::io::stdin().read_to_string(&mut input) {
        println!(
            "{}",
            serde_json::json!({"ok": false, "error": format!("Failed to read stdin: {}", e)})
        );
        return 1;
    }
    let input = input.trim();
    if input.is_empty() {
        println!(
            "{}",
            serde_json::json!({"ok": false, "error": "Empty request on stdin"})
        );
        return 1;
    }

    let req: AdminCtlRequest = match serde_json::from_str(input) {
        Ok(r) => r,
        Err(e) => {
            println!(
                "{}",
                serde_json::json!({"ok": false, "error": format!("Invalid JSON request: {}", e)})
            );
            return 1;
        }
    };

    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(e) => {
            println!(
                "{}",
                serde_json::json!({"ok": false, "error": format!("Runtime error: {}", e)})
            );
            return 1;
        }
    };

    match rt.block_on(execute_request(&work_dir, req)) {
        Ok(v) => {
            println!("{}", v);
            0
        }
        Err(e) => {
            println!(
                "{}",
                serde_json::json!({"ok": false, "error": e.to_string()})
            );
            1
        }
    }
}

pub async fn execute_request(work_dir: &Path, req: AdminCtlRequest) -> ResultType<serde_json::Value> {
    match req {
        AdminCtlRequest::Inspect => {
            let marker = ManagedMarker::load(work_dir)?;
            let cfg_path = work_dir.join(DEFAULT_CONFIG_FILE);
            let cfg = ServerConfig::load_or_default(&cfg_path)?;
            let db_path = work_dir.join("db_v2.sqlite3");
            let (user_count, has_admin, device_count) = if db_path.exists() {
                let db = Database::new(&db_path.to_string_lossy()).await?;
                (
                    db.count_users().await?,
                    db.has_admin_user().await?,
                    db.count_devices().await?,
                )
            } else {
                (0, false, 0)
            };

            let resp = InspectResponse {
                ok: true,
                managed: marker.is_some(),
                version: marker
                    .as_ref()
                    .map(|m| m.version.clone())
                    .unwrap_or_else(|| version::VERSION.to_owned()),
                installed_at: marker.as_ref().map(|m| m.installed_at.clone()),
                install_dir: marker.as_ref().map(|m| m.install_dir.clone()),
                work_dir: work_dir.to_string_lossy().to_string(),
                ports: PortsSummary::from(&cfg.network),
                relay_policy: cfg.relay_policy,
                user_count,
                has_admin,
                device_count,
            };
            Ok(serde_json::to_value(resp)?)
        }
        AdminCtlRequest::RegisterUser {
            username,
            password,
            role,
        } => {
            let username = validate_username(&username)?;
            let password_hash = hash_password(&password)?;
            let db_path = work_dir.join("db_v2.sqlite3");
            let db = Database::new(&db_path.to_string_lossy()).await?;

            if db.get_user_by_username(&username).await?.is_some() {
                bail!("Username '{}' already exists", username);
            }

            let target_role = match role.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
                Some(r) => validate_role(r)?,
                None => {
                    if db.has_admin_user().await? {
                        "user"
                    } else {
                        "admin"
                    }
                }
            };

            let user = db.create_user(&username, &password_hash, target_role).await?;
            Ok(serde_json::json!({
                "ok": true,
                "user": {
                    "id": user.id,
                    "username": user.username,
                    "role": user.role,
                    "status": user.status,
                    "created_at": user.created_at,
                }
            }))
        }
        AdminCtlRequest::HealthPorts => {
            let cfg_path = work_dir.join(DEFAULT_CONFIG_FILE);
            let cfg = ServerConfig::load_or_default(&cfg_path)?;
            Ok(serde_json::json!({
                "ok": true,
                "ports": PortsSummary::from(&cfg.network),
            }))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Utc;
    use std::fs;

    #[tokio::main(flavor = "multi_thread")]
    #[test]
    async fn test_inspect_never_returns_keys() {
        let dir = std::env::temp_dir().join(format!("wgq_adm_test_{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        // Put dummy key files in work_dir to prove inspect never reads or leaks them
        fs::write(dir.join("id_ed25519"), "TOP_SECRET_PRIVATE_KEY_DATA").unwrap();
        fs::write(dir.join("id_ed25519.pub"), "TOP_SECRET_PUBLIC_KEY_DATA").unwrap();

        let marker = ManagedMarker {
            managed_by: "wgq-rustdesk-client".to_owned(),
            version: "1.1.16".to_owned(),
            installed_at: Utc::now().to_rfc3339(),
            install_dir: "/opt/rustdesk-server/bin".to_owned(),
            work_dir: dir.to_string_lossy().to_string(),
            ports_summary: Some(PortsSummary::from(&ServerConfig::default().network)),
        };
        marker.save_atomic(&dir).unwrap();

        let resp = execute_request(&dir, AdminCtlRequest::Inspect).await.unwrap();
        let raw = resp.to_string();
        assert_eq!(resp["ok"], true);
        assert_eq!(resp["managed"], true);
        assert!(!raw.contains("TOP_SECRET"));
        assert!(!raw.to_lowercase().contains("id_ed25519"));
        assert!(!raw.to_lowercase().contains("secret"));
        assert!(!raw.to_lowercase().contains("key"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[tokio::main(flavor = "multi_thread")]
    #[test]
    async fn test_register_first_user_defaults_to_admin() {
        let dir = std::env::temp_dir().join(format!("wgq_reg_test_{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();

        let res1 = execute_request(
            &dir,
            AdminCtlRequest::RegisterUser {
                username: "admin1".to_owned(),
                password: "password123".to_owned(),
                role: None,
            },
        )
        .await
        .unwrap();
        assert_eq!(res1["ok"], true);
        assert_eq!(res1["user"]["role"], "admin");

        let res2 = execute_request(
            &dir,
            AdminCtlRequest::RegisterUser {
                username: "alice".to_owned(),
                password: "password123".to_owned(),
                role: None,
            },
        )
        .await
        .unwrap();
        assert_eq!(res2["ok"], true);
        assert_eq!(res2["user"]["role"], "user");

        let _ = fs::remove_dir_all(&dir);
    }
}
