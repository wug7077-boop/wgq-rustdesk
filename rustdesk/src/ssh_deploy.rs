use hbb_common::{anyhow::anyhow, bail, ResultType};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::HashSet,
    fs,
    path::{Path, PathBuf},
};

pub const REMOTE_INSTALL_DIR: &str = "/opt/rustdesk-server/bin";
pub const REMOTE_WORK_DIR: &str = "/var/lib/rustdesk-server";
pub const REMOTE_LOG_DIR: &str = "/var/log/rustdesk-server";
pub const REMOTE_MARKER_PATH: &str = "/var/lib/rustdesk-server/managed-by-client.json";
pub const REMOTE_CONFIG_PATH: &str = "/var/lib/rustdesk-server/server.toml";

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct SshConfig {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub auth_type: String,
    pub password: String,
    pub private_key_path: String,
    pub passphrase: String,
}

impl Default for SshConfig {
    fn default() -> Self {
        Self {
            host: String::new(),
            port: 22,
            username: "root".to_owned(),
            auth_type: "password".to_owned(),
            password: String::new(),
            private_key_path: String::new(),
            passphrase: String::new(),
        }
    }
}

impl SshConfig {
    pub fn normalized(&self) -> Self {
        let mut out = self.clone();
        let mut h = out.host.trim();
        if h.len() >= 7 && h[..7].eq_ignore_ascii_case("http://") {
            h = &h[7..];
        } else if h.len() >= 8 && h[..8].eq_ignore_ascii_case("https://") {
            h = &h[8..];
        }
        if let Some((before_slash, _)) = h.split_once('/') {
            h = before_slash;
        }
        out.host = h.trim().to_owned();
        out
    }

    pub fn validate(&self) -> ResultType<()> {
        if self.host.trim().is_empty() {
            bail!("SSH host is required");
        }
        if self.port == 0 {
            bail!("SSH port must be between 1 and 65535");
        }
        if self.username.trim().is_empty() {
            bail!("SSH username is required");
        }
        match self.auth_type.trim() {
            "password" => {
                if self.password.is_empty() {
                    bail!("SSH password is required");
                }
            }
            "key" => {
                let p = self.private_key_path.trim();
                if p.is_empty() {
                    bail!("SSH private key path is required");
                }
                if !Path::new(p).exists() {
                    bail!("SSH private key file does not exist: {}", p);
                }
            }
            other => bail!("Unsupported SSH auth_type '{}'", other),
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct InitialPortsConfig {
    pub api_port: u16,
    pub extra_api_ports: Vec<u16>,
    pub rendezvous_port: u16,
    pub nat_port: u16,
    pub ws_port: u16,
    pub extra_rendezvous_ports: Vec<u16>,
    pub relay_port: u16,
    pub relay_ws_port: u16,
    pub extra_relay_ports: Vec<u16>,
    pub always_use_relay: bool,
    pub relay_servers: Vec<String>,
    pub cutover_existing_docker: bool,
}

impl Default for InitialPortsConfig {
    fn default() -> Self {
        Self {
            api_port: 21114,
            extra_api_ports: Vec::new(),
            rendezvous_port: 21116,
            nat_port: 21115,
            ws_port: 21118,
            extra_rendezvous_ports: Vec::new(),
            relay_port: 21117,
            relay_ws_port: 21119,
            extra_relay_ports: Vec::new(),
            always_use_relay: false,
            relay_servers: Vec::new(),
            cutover_existing_docker: false,
        }
    }
}

impl InitialPortsConfig {
    pub fn validate(&self) -> ResultType<()> {
        let mut seen = HashSet::new();
        let mut all = vec![
            self.api_port,
            self.rendezvous_port,
            self.nat_port,
            self.ws_port,
            self.relay_port,
            self.relay_ws_port,
        ];
        all.extend(&self.extra_api_ports);
        all.extend(&self.extra_rendezvous_ports);
        all.extend(&self.extra_relay_ports);
        for p in all {
            if p == 0 {
                bail!("Port 0 is invalid");
            }
            if !seen.insert(p) {
                bail!("Duplicate port configured: {}", p);
            }
        }
        Ok(())
    }

    pub fn render_server_toml(&self) -> String {
        self.render_server_toml_with_host("")
    }

    pub fn render_server_toml_with_host(&self, public_host: &str) -> String {
        fn fmt_u16_list(v: &[u16]) -> String {
            let items: Vec<String> = v.iter().map(|p| p.to_string()).collect();
            format!("[{}]", items.join(", "))
        }
        fn fmt_str_list(v: &[String]) -> String {
            let items: Vec<String> = v
                .iter()
                .map(|s| serde_json::to_string(s).unwrap_or_else(|_| "\"\"".to_owned()))
                .collect();
            format!("[{}]", items.join(", "))
        }

        let relay_list: Vec<String> = if !self.relay_servers.is_empty() {
            self.relay_servers
                .iter()
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty())
                .collect()
        } else {
            let h = public_host.trim().trim_matches(|c| c == '[' || c == ']');
            let lower = h.to_ascii_lowercase();
            let is_loopback = h.is_empty()
                || lower == "localhost"
                || lower.starts_with("127.")
                || lower == "::1";
            if is_loopback {
                Vec::new()
            } else if h.contains(':') {
                vec![format!("[{}]:{}", h, self.relay_port)]
            } else {
                vec![format!("{}:{}", h, self.relay_port)]
            }
        };

        format!(
            "[network]\n\
             api_port = {}\n\
             extra_api_ports = {}\n\
             rendezvous_port = {}\n\
             nat_port = {}\n\
             ws_port = {}\n\
             extra_rendezvous_ports = {}\n\
             relay_port = {}\n\
             relay_ws_port = {}\n\
             extra_relay_ports = {}\n\
             relay_servers = {}\n\
             \n\
             [relay_policy]\n\
             always_use_relay = {}\n\
             single_bandwidth_mbps = 128.0\n\
             total_bandwidth_mbps = 1024.0\n\
             limit_speed_mbps = 32.0\n\
             downgrade_threshold = 0.66\n\
             downgrade_start_check_secs = 1800\n",
            self.api_port,
            fmt_u16_list(&self.extra_api_ports),
            self.rendezvous_port,
            self.nat_port,
            self.ws_port,
            fmt_u16_list(&self.extra_rendezvous_ports),
            self.relay_port,
            self.relay_ws_port,
            fmt_u16_list(&self.extra_relay_ports),
            fmt_str_list(&relay_list),
            self.always_use_relay,
        )
    }
}

/// Generates managed-by-client.json content. Never contains keys or tokens.
pub fn render_managed_marker_json(ports: &InitialPortsConfig) -> String {
    json!({
        "managed_by": "wgq-rustdesk-client",
        "version": crate::VERSION,
        "installed_at": chrono::Utc::now().to_rfc3339(),
        "install_dir": REMOTE_INSTALL_DIR,
        "work_dir": REMOTE_WORK_DIR,
        "ports_summary": {
            "api_port": ports.api_port,
            "extra_api_ports": ports.extra_api_ports,
            "rendezvous_port": ports.rendezvous_port,
            "nat_port": ports.nat_port,
            "ws_port": ports.ws_port,
            "extra_rendezvous_ports": ports.extra_rendezvous_ports,
            "relay_port": ports.relay_port,
            "relay_ws_port": ports.relay_ws_port,
            "extra_relay_ports": ports.extra_relay_ports,
        }
    })
    .to_string()
}

pub fn render_systemd_units() -> (String, String) {
    let hbbs = format!(
        "[Unit]\n\
         Description=RustDesk Signal & Account API Server\n\
         After=network.target\n\
         \n\
         [Service]\n\
         Type=simple\n\
         LimitNOFILE=1000000\n\
         ExecStart={install_dir}/hbbs --config-toml {cfg_path} -k -\n\
         WorkingDirectory={work_dir}\n\
         Restart=always\n\
         RestartSec=1\n\
         StandardOutput=append:{log_dir}/hbbs.log\n\
         StandardError=append:{log_dir}/hbbs.error\n\
         \n\
         [Install]\n\
         WantedBy=multi-user.target\n",
        install_dir = REMOTE_INSTALL_DIR,
        cfg_path = REMOTE_CONFIG_PATH,
        work_dir = REMOTE_WORK_DIR,
        log_dir = REMOTE_LOG_DIR,
    );

    let hbbr = format!(
        "[Unit]\n\
         Description=RustDesk Relay Server\n\
         After=network.target rustdesk-hbbs.service\n\
         \n\
         [Service]\n\
         Type=simple\n\
         LimitNOFILE=1000000\n\
         ExecStart={install_dir}/hbbr --config-toml {cfg_path} -k -\n\
         WorkingDirectory={work_dir}\n\
         Restart=always\n\
         RestartSec=1\n\
         StandardOutput=append:{log_dir}/hbbr.log\n\
         StandardError=append:{log_dir}/hbbr.error\n\
         \n\
         [Install]\n\
         WantedBy=multi-user.target\n",
        install_dir = REMOTE_INSTALL_DIR,
        cfg_path = REMOTE_CONFIG_PATH,
        work_dir = REMOTE_WORK_DIR,
        log_dir = REMOTE_LOG_DIR,
    );
    (hbbs, hbbr)
}

pub fn resolve_server_binaries() -> ResultType<(PathBuf, PathBuf)> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(env_dir) = std::env::var("WGQ_SERVER_BIN_DIR") {
        if !env_dir.trim().is_empty() {
            candidates.push(PathBuf::from(env_dir));
        }
    }
    candidates.push(PathBuf::from("/usr/share/rustdesk/server-bin"));
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("server-bin"));
            candidates.push(dir.join("../share/rustdesk/server-bin"));
        }
    }
    let manifest_dir = Path::new(env!("CARGO_MANIFEST_DIR"));
    candidates.push(manifest_dir.join("../rustdesk-server/target/release"));
    candidates.push(PathBuf::from("../rustdesk-server/target/release"));
    candidates.push(PathBuf::from("rustdesk-server/target/release"));

    for dir in &candidates {
        let hbbs = dir.join("hbbs");
        let hbbr = dir.join("hbbr");
        if hbbs.is_file() && hbbr.is_file() {
            return Ok((hbbs, hbbr));
        }
    }

    let searched: Vec<String> = candidates
        .iter()
        .map(|p| p.to_string_lossy().to_string())
        .collect();
    bail!(
        "Cannot locate server binaries (hbbs/hbbr). Searched: {}",
        searched.join(", ")
    );
}

#[cfg(target_os = "linux")]
mod linux_impl {
    use super::*;
    use std::io::Write;
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::process::CommandExt;
    use std::process::{Command, Stdio};

    pub(super) struct AskpassGuard {
        pub path: PathBuf,
    }

    impl AskpassGuard {
        pub fn create() -> ResultType<Self> {
            let path = std::env::temp_dir()
                .join(format!("wgq-askpass-{}.sh", uuid::Uuid::new_v4()));
            fs::write(&path, "#!/bin/sh\nprintf '%s\\n' \"$WGQ_SSH_SECRET\"\n")?;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o700))?;
            Ok(Self { path })
        }
    }

    impl Drop for AskpassGuard {
        fn drop(&mut self) {
            let _ = fs::remove_file(&self.path);
        }
    }

    struct TempStageDir {
        path: PathBuf,
    }

    impl TempStageDir {
        fn create() -> ResultType<Self> {
            let path =
                std::env::temp_dir().join(format!("wgq-ssh-stage-{}", uuid::Uuid::new_v4()));
            fs::create_dir_all(&path)?;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o700))?;
            Ok(Self { path })
        }
    }

    impl Drop for TempStageDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.path);
        }
    }

    fn apply_common_ssh_args(cmd: &mut Command, cfg: &SshConfig, is_scp: bool) {
        if is_scp {
            cmd.arg("-P").arg(cfg.port.to_string());
        } else {
            cmd.arg("-p").arg(cfg.port.to_string());
        }
        cmd.args([
            "-o",
            "StrictHostKeyChecking=accept-new",
            "-o",
            "ConnectTimeout=15",
            "-o",
            "ServerAliveInterval=10",
            "-o",
            "NumberOfPasswordPrompts=1",
        ]);
        if cfg.auth_type.trim() == "key" {
            cmd.arg("-i").arg(cfg.private_key_path.trim());
            cmd.args(["-o", "IdentitiesOnly=yes"]);
            if cfg.passphrase.is_empty() {
                cmd.args(["-o", "BatchMode=yes"]);
            }
        } else {
            cmd.args([
                "-o",
                "PubkeyAuthentication=no",
                "-o",
                "PreferredAuthentications=password,keyboard-interactive",
            ]);
        }
    }

    fn attach_askpass(cmd: &mut Command, cfg: &SshConfig) -> ResultType<Option<AskpassGuard>> {
        let secret = if cfg.auth_type.trim() == "key" {
            &cfg.passphrase
        } else {
            &cfg.password
        };
        if secret.is_empty() {
            return Ok(None);
        }
        let guard = AskpassGuard::create()?;
        cmd.env("SSH_ASKPASS", &guard.path)
            .env("SSH_ASKPASS_REQUIRE", "force")
            .env("DISPLAY", "dummy:0")
            .env("WGQ_SSH_SECRET", secret);
        unsafe {
            cmd.pre_exec(|| {
                let _ = nix::unistd::setsid();
                Ok(())
            });
        }
        Ok(Some(guard))
    }

    fn ssh_exec(
        cfg: &SshConfig,
        remote_cmd: &str,
        stdin_bytes: Option<&[u8]>,
    ) -> ResultType<(i32, String, String)> {
        let mut cmd = Command::new("ssh");
        apply_common_ssh_args(&mut cmd, cfg, false);
        let _guard = attach_askpass(&mut cmd, cfg)?;
        cmd.arg(format!("{}@{}", cfg.username.trim(), cfg.host.trim()));
        cmd.arg(remote_cmd);
        cmd.stdin(if stdin_bytes.is_some() {
            Stdio::piped()
        } else {
            Stdio::null()
        });
        cmd.stdout(Stdio::piped());
        cmd.stderr(Stdio::piped());

        let mut child = cmd
            .spawn()
            .map_err(|e| anyhow!("Failed to launch ssh: {}", e))?;
        if let Some(bytes) = stdin_bytes {
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(bytes)?;
            }
        }
        let output = child.wait_with_output()?;
        let code = output.status.code().unwrap_or(-1);
        let stdout = String::from_utf8_lossy(&output.stdout).to_string();
        let stderr = String::from_utf8_lossy(&output.stderr).to_string();
        Ok((code, stdout, stderr))
    }

    fn scp_upload(cfg: &SshConfig, local_files: &[&Path], remote_dir: &str) -> ResultType<()> {
        let mut cmd = Command::new("scp");
        apply_common_ssh_args(&mut cmd, cfg, true);
        let _guard = attach_askpass(&mut cmd, cfg)?;
        for f in local_files {
            cmd.arg(f);
        }
        cmd.arg(format!(
            "{}@{}:{}/",
            cfg.username.trim(),
            cfg.host.trim(),
            remote_dir
        ));
        cmd.stdin(Stdio::null());
        cmd.stdout(Stdio::piped());
        cmd.stderr(Stdio::piped());
        let out = cmd
            .output()
            .map_err(|e| anyhow!("Failed to launch scp: {}", e))?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            bail!("scp upload failed: {}", stderr.trim());
        }
        Ok(())
    }

    fn can_sudo_nopass(cfg: &SshConfig) -> ResultType<bool> {
        if cfg.username.trim() == "root" {
            return Ok(true);
        }
        let (code, _, _) = ssh_exec(cfg, "sudo -n true 2>/dev/null", None)?;
        Ok(code == 0)
    }

    fn run_privileged_script(cfg: &SshConfig, script: &str) -> ResultType<(i32, String, String)> {
        if cfg.username.trim() == "root" {
            return ssh_exec(cfg, "sh -s", Some(script.as_bytes()));
        }
        if can_sudo_nopass(cfg)? {
            return ssh_exec(cfg, "sudo -n sh -s", Some(script.as_bytes()));
        }
        if cfg.password.is_empty() {
            bail!(
                "Non-root SSH user '{}' requires passwordless sudo or a password",
                cfg.username
            );
        }
        // Upload script to 0700 mktemp file, then execute via sudo -S with password on stdin
        let (code, out, err) = ssh_exec(
            cfg,
            "f=$(mktemp /tmp/wgq-priv.XXXXXX) && chmod 700 \"$f\" && cat > \"$f\" && printf '%s' \"$f\"",
            Some(script.as_bytes()),
        )?;
        if code != 0 {
            bail!("Failed to stage remote script: {}", err.trim());
        }
        let remote_script = out.trim();
        let escaped = remote_script.replace('\'', "'\\''");
        let run_cmd = format!(
            "sudo -S -p '' sh -c 'trap \"rm -f \\\"$1\\\"\" EXIT; sh \"$1\"' _ '{}'",
            escaped
        );
        let sudo_stdin = format!("{}\n", cfg.password);
        ssh_exec(cfg, &run_cmd, Some(sudo_stdin.as_bytes()))
    }

    fn run_admin_ctl(cfg: &SshConfig, req_json: &str) -> ResultType<Value> {
        let ctl_cmd = format!(
            "{}/hbbs admin-ctl --work-dir {}",
            REMOTE_INSTALL_DIR, REMOTE_WORK_DIR
        );
        let (code, stdout, stderr) = if cfg.username.trim() == "root" {
            ssh_exec(cfg, &ctl_cmd, Some(req_json.as_bytes()))?
        } else if can_sudo_nopass(cfg)? {
            ssh_exec(cfg, &format!("sudo -n {}", ctl_cmd), Some(req_json.as_bytes()))?
        } else if !cfg.password.is_empty() {
            let (c1, out1, err1) = ssh_exec(
                cfg,
                "f=$(mktemp /tmp/wgq-ctl.XXXXXX) && chmod 600 \"$f\" && cat > \"$f\" && printf '%s' \"$f\"",
                Some(req_json.as_bytes()),
            )?;
            if c1 != 0 {
                bail!("Failed to stage admin-ctl input: {}", err1.trim());
            }
            let tmp_path = out1.trim().replace('\'', "'\\''");
            let cmd = format!(
                "sudo -S -p '' sh -c 'trap \"rm -f \\\"$1\\\"\" EXIT; {} < \"$1\"' _ '{}'",
                ctl_cmd, tmp_path
            );
            let sudo_stdin = format!("{}\n", cfg.password);
            ssh_exec(cfg, &cmd, Some(sudo_stdin.as_bytes()))?
        } else {
            bail!(
                "Non-root SSH user '{}' requires passwordless sudo or a password",
                cfg.username
            );
        };

        let last_line = stdout
            .lines()
            .rev()
            .find(|l| !l.trim().is_empty())
            .unwrap_or("");
        if let Ok(v) = serde_json::from_str::<Value>(last_line) {
            return Ok(v);
        }
        if code != 0 {
            bail!(
                "Remote admin-ctl failed (exit {}): {} {}",
                code,
                stderr.trim(),
                stdout.trim()
            );
        }
        bail!(
            "Invalid JSON from remote admin-ctl: {} {}",
            stdout.trim(),
            stderr.trim()
        );
    }

    pub(super) fn inspect_inner(cfg: &SshConfig) -> ResultType<Value> {
        cfg.validate()?;
        let probe_cmd = format!(
            "printf 'ARCH=%s\\n' \"$(uname -m)\"; \
             if command -v systemctl >/dev/null 2>&1 && systemctl list-units >/dev/null 2>&1; then echo SYSTEMD=1; else echo SYSTEMD=0; fi; \
             if [ -f '{marker}' ] || sudo -n test -f '{marker}' 2>/dev/null; then echo MARKER=1; else echo MARKER=0; fi; \
             printf 'HBBS_STATUS=%s\\n' \"$(systemctl is-active rustdesk-hbbs 2>/dev/null || echo inactive)\"; \
             printf 'HBBR_STATUS=%s\\n' \"$(systemctl is-active rustdesk-hbbr 2>/dev/null || echo inactive)\"; \
             if command -v docker >/dev/null 2>&1; then docker ps -a --format 'DOCKER={{{{.Names}}}}|{{{{.Status}}}}|{{{{.Image}}}}' 2>/dev/null | grep -E '^DOCKER=(hbbs|hbbr)\\|' || true; fi",
            marker = REMOTE_MARKER_PATH
        );
        let (code, stdout, stderr) = ssh_exec(cfg, &probe_cmd, None)?;
        if code != 0 {
            bail!("SSH connection or probe failed: {}", stderr.trim());
        }

        let mut arch = String::new();
        let mut has_systemd = false;
        let mut marker_exists = false;
        let mut hbbs_status = "inactive".to_owned();
        let mut hbbr_status = "inactive".to_owned();
        let mut docker_containers: Vec<Value> = Vec::new();

        for line in stdout.lines() {
            if let Some(v) = line.strip_prefix("ARCH=") {
                arch = v.trim().to_owned();
            } else if let Some(v) = line.strip_prefix("SYSTEMD=") {
                has_systemd = v.trim() == "1";
            } else if let Some(v) = line.strip_prefix("MARKER=") {
                marker_exists = v.trim() == "1";
            } else if let Some(v) = line.strip_prefix("HBBS_STATUS=") {
                hbbs_status = v.trim().to_owned();
            } else if let Some(v) = line.strip_prefix("HBBR_STATUS=") {
                hbbr_status = v.trim().to_owned();
            } else if let Some(v) = line.strip_prefix("DOCKER=") {
                let mut parts = v.splitn(3, '|');
                let name = parts.next().unwrap_or("").trim();
                let status = parts.next().unwrap_or("").trim();
                let image = parts.next().unwrap_or("").trim();
                if !name.is_empty() {
                    docker_containers.push(json!({
                        "name": name,
                        "status": status,
                        "image": image,
                    }));
                }
            }
        }

        // If non-root without passwordless sudo, double-check marker with sudo if needed
        if !marker_exists && cfg.username.trim() != "root" && !cfg.password.is_empty() {
            let check_script = format!(
                "if [ -f '{}' ]; then echo MARKER=1; else echo MARKER=0; fi\n",
                REMOTE_MARKER_PATH
            );
            if let Ok((0, out2, _)) = run_privileged_script(cfg, &check_script) {
                if out2.lines().any(|l| l.trim() == "MARKER=1") {
                    marker_exists = true;
                }
            }
        }

        let arch_supported = arch == "x86_64";
        let has_existing_docker = !docker_containers.is_empty();
        if !marker_exists {
            return Ok(json!({
                "ok": true,
                "already_deployed": false,
                "arch": arch,
                "arch_supported": arch_supported,
                "has_systemd": has_systemd,
                "has_existing_docker": has_existing_docker,
                "existing_docker_containers": docker_containers,
            }));
        }

        let inspect_json = run_admin_ctl(cfg, "{\"action\":\"inspect\"}")?;
        if inspect_json.get("ok").and_then(|v| v.as_bool()) != Some(true) {
            let err = inspect_json
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("Remote inspect failed");
            bail!("{}", err);
        }

        Ok(json!({
            "ok": true,
            "already_deployed": true,
            "arch": arch,
            "arch_supported": arch_supported,
            "has_systemd": has_systemd,
            "has_existing_docker": has_existing_docker,
            "existing_docker_containers": docker_containers,
            "hbbs_status": hbbs_status,
            "hbbr_status": hbbr_status,
            "version": inspect_json["version"],
            "installed_at": inspect_json["installed_at"],
            "install_dir": inspect_json["install_dir"],
            "work_dir": inspect_json["work_dir"],
            "ports": inspect_json["ports"],
            "relay_policy": inspect_json["relay_policy"],
            "user_count": inspect_json["user_count"],
            "has_admin": inspect_json["has_admin"],
            "device_count": inspect_json["device_count"],
        }))
    }

    pub(super) fn deploy_inner(cfg: &SshConfig, ports: &InitialPortsConfig) -> ResultType<Value> {
        cfg.validate()?;
        ports.validate()?;

        // Hard idempotency check: never overwrite an already client-deployed server.
        let existing = inspect_inner(cfg)?;
        if existing.get("already_deployed").and_then(|v| v.as_bool()) == Some(true) {
            let mut resp = existing;
            resp["skipped"] = json!(true);
            resp["deployed"] = json!(false);
            resp["message"] = json!("服务端已通过客户端部署，不重复部署");
            return Ok(resp);
        }

        if existing.get("arch_supported").and_then(|v| v.as_bool()) != Some(true) {
            let arch = existing
                .get("arch")
                .and_then(|v| v.as_str())
                .unwrap_or("unknown");
            bail!("不支持目标主机架构 '{}'：当前仅支持 Linux x86_64", arch);
        }
        if existing.get("has_systemd").and_then(|v| v.as_bool()) != Some(true) {
            bail!("目标主机未检测到可用的 systemd 环境，无法托管服务端");
        }

        let (hbbs_bin, hbbr_bin) = resolve_server_binaries()?;
        let has_existing_docker =
            existing.get("has_existing_docker").and_then(|v| v.as_bool()) == Some(true);
        let do_docker_cutover = ports.cutover_existing_docker && has_existing_docker;

        // Collect requested ports for conflict checking.
        let mut check_ports = vec![
            ports.api_port,
            ports.rendezvous_port,
            ports.nat_port,
            ports.ws_port,
            ports.relay_port,
            ports.relay_ws_port,
        ];
        check_ports.extend(&ports.extra_api_ports);
        check_ports.extend(&ports.extra_rendezvous_ports);
        check_ports.extend(&ports.extra_relay_ports);
        let port_list_str: Vec<String> = check_ports.iter().map(|p| p.to_string()).collect();

        // Pre-flight port check BEFORE uploading when not cutting over existing Docker.
        if !do_docker_cutover {
            let port_check_cmd = format!(
                "if command -v ss >/dev/null 2>&1; then \
                 used=$(ss -Htln 2>/dev/null | awk '{{print $4}}'; ss -Huln 2>/dev/null | awk '{{print $4}}'); \
                 for p in {ports}; do \
                   if printf '%s\\n' \"$used\" | grep -qE \":$p$\"; then echo \"PORT_IN_USE=$p\"; fi; \
                 done; \
                 fi",
                ports = port_list_str.join(" ")
            );
            let (_, port_out, _) = ssh_exec(cfg, &port_check_cmd, None)?;
            let busy: Vec<&str> = port_out
                .lines()
                .filter_map(|l| l.strip_prefix("PORT_IN_USE="))
                .collect();
            if !busy.is_empty() {
                bail!("目标主机以下端口已被占用: {}", busy.join(", "));
            }
        }

        let local_stage = TempStageDir::create()?;
        let server_toml_path = local_stage.path.join("server.toml");
        let marker_path = local_stage.path.join("managed-by-client.json");
        let hbbs_svc_path = local_stage.path.join("rustdesk-hbbs.service");
        let hbbr_svc_path = local_stage.path.join("rustdesk-hbbr.service");

        fs::write(&server_toml_path, ports.render_server_toml_with_host(&cfg.host))?;
        fs::write(&marker_path, render_managed_marker_json(ports))?;
        let (hbbs_unit, hbbr_unit) = render_systemd_units();
        fs::write(&hbbs_svc_path, hbbs_unit)?;
        fs::write(&hbbr_svc_path, hbbr_unit)?;

        let remote_stage = format!("/tmp/wgq-rd-stage-{}", uuid::Uuid::new_v4());
        let (mk_code, _, mk_err) =
            ssh_exec(cfg, &format!("mkdir -p '{}'", remote_stage), None)?;
        if mk_code != 0 {
            bail!("创建远程临时目录失败: {}", mk_err.trim());
        }

        let upload_res = scp_upload(
            cfg,
            &[
                hbbs_bin.as_path(),
                hbbr_bin.as_path(),
                server_toml_path.as_path(),
                marker_path.as_path(),
                hbbs_svc_path.as_path(),
                hbbr_svc_path.as_path(),
            ],
            &remote_stage,
        );
        if let Err(e) = upload_res {
            let _ = ssh_exec(cfg, &format!("rm -rf '{}'", remote_stage), None);
            return Err(e);
        }

        // Pre-flight binary/glibc compatibility check BEFORE stopping any existing container.
        let preflight_cmd = format!(
            "chmod 0755 '{stage}/hbbs' '{stage}/hbbr' && '{stage}/hbbs' --version >/dev/null && '{stage}/hbbr' --version >/dev/null",
            stage = remote_stage
        );
        let (pf_code, pf_out, pf_err) = ssh_exec(cfg, &preflight_cmd, None)?;
        if pf_code != 0 {
            let _ = ssh_exec(cfg, &format!("rm -rf '{}'", remote_stage), None);
            bail!(
                "远端二进制兼容性预检失败（未停止任何现有服务，常见原因为目标主机 glibc 版本低于构建环境）: {} {}",
                pf_err.trim(),
                pf_out.trim()
            );
        }

        // Optional safe Docker cutover: backup + generate rollback.sh/switch-to-new.sh + stop old containers (never rm).
        let mut backup_dir = String::new();
        let mut rollback_script = String::new();
        if do_docker_cutover {
            let cutover_script = format!(
                "set -e\n\
                 BACKUP_DIR=\"/var/backups/wgq-rustdesk-cutover-$(date +%Y%m%d-%H%M%S)\"\n\
                 mkdir -p \"$BACKUP_DIR/data-backup\"\n\
                 CONTAINERS=$(docker ps -a --format '{{{{.Names}}}}' | grep -E '^(hbbs|hbbr)$' || true)\n\
                 RESTORE_LINES=\"\"\n\
                 START_NAMES=\"\"\n\
                 for c in $CONTAINERS; do\n\
                   docker inspect \"$c\" > \"$BACKUP_DIR/docker-inspect-$c.json\"\n\
                   RP=$(docker inspect --format '{{{{.HostConfig.RestartPolicy.Name}}}}' \"$c\" 2>/dev/null || echo 'unless-stopped')\n\
                   if [ -z \"$RP\" ] || [ \"$RP\" = \"no\" ]; then RP='unless-stopped'; fi\n\
                   RESTORE_LINES=\"${{RESTORE_LINES}}docker update --restart=${{RP}} ${{c}}\\n\"\n\
                   START_NAMES=\"${{START_NAMES}} ${{c}}\"\n\
                   for src in $(docker inspect --format '{{{{range .Mounts}}}}{{{{if eq .Type \"bind\"}}}}{{{{.Source}}}}\\n{{{{end}}}}{{{{end}}}}' \"$c\" 2>/dev/null); do\n\
                     if [ -e \"$src\" ]; then\n\
                       safe_name=\"${{c}}-$(printf '%s' \"$src\" | sed 's|^/||; s|/|_|g')\"\n\
                       rm -rf \"$BACKUP_DIR/data-backup/$safe_name\"\n\
                       cp -a \"$src\" \"$BACKUP_DIR/data-backup/$safe_name\"\n\
                     fi\n\
                   done\n\
                 done\n\
                 cat > \"$BACKUP_DIR/rollback.sh\" <<ROLLBACK_EOF\n\
#!/usr/bin/env bash\n\
set -e\n\
echo \"[rollback] Stopping and disabling systemd rustdesk-hbbs / rustdesk-hbbr...\"\n\
systemctl disable --now rustdesk-hbbr rustdesk-hbbs 2>/dev/null || true\n\
for i in 1 2 3 4 5; do\n\
  if ! ss -tulpn | grep -qE ':(2111[4-9])\\b'; then break; fi\n\
  sleep 1\n\
done\n\
$(printf '%b' \"$RESTORE_LINES\")\n\
if [ -n \"${{START_NAMES# }}\" ]; then\n\
  docker start${{START_NAMES}}\n\
fi\n\
sleep 2\n\
docker ps --filter name=hbb --format 'table {{{{.Names}}}}\\t{{{{.Status}}}}\\t{{{{.Ports}}}}'\n\
ROLLBACK_EOF\n\
                 cat > \"$BACKUP_DIR/switch-to-new.sh\" <<'SWITCH_EOF'\n\
#!/usr/bin/env bash\n\
set -e\n\
for c in $(docker ps -a --format '{{{{.Names}}}}' | grep -E '^(hbbs|hbbr)$' || true); do\n\
  docker update --restart=no \"$c\" 2>/dev/null || true\n\
  docker stop \"$c\" 2>/dev/null || true\n\
done\n\
sleep 1\n\
systemctl enable --now rustdesk-hbbs\n\
sleep 1\n\
systemctl enable --now rustdesk-hbbr\n\
sleep 2\n\
curl -fsS http://127.0.0.1:{api}/api/health\n\
echo\n\
SWITCH_EOF\n\
                 chmod 0755 \"$BACKUP_DIR/rollback.sh\" \"$BACKUP_DIR/switch-to-new.sh\"\n\
                 ln -sfn \"$BACKUP_DIR\" /var/backups/wgq-rustdesk-cutover-latest\n\
                 for c in $CONTAINERS; do\n\
                   docker update --restart=no \"$c\" >/dev/null 2>&1 || true\n\
                   docker stop \"$c\" >/dev/null 2>&1 || true\n\
                 done\n\
                 for i in 1 2 3 4 5; do\n\
                   used=$(ss -Htln 2>/dev/null | awk '{{print $4}}'; ss -Huln 2>/dev/null | awk '{{print $4}}')\n\
                   busy=0\n\
                   for p in {ports}; do\n\
                     if printf '%s\\n' \"$used\" | grep -qE \":$p$\"; then busy=1; fi\n\
                   done\n\
                   if [ \"$busy\" = \"0\" ]; then break; fi\n\
                   sleep 1\n\
                 done\n\
                 echo \"BACKUP_DIR=$BACKUP_DIR\"\n\
                 echo \"ROLLBACK_SCRIPT=$BACKUP_DIR/rollback.sh\"\n",
                api = ports.api_port,
                ports = port_list_str.join(" "),
            );
            let (co_code, co_out, co_err) = run_privileged_script(cfg, &cutover_script)?;
            if co_code != 0 {
                let _ = ssh_exec(cfg, &format!("rm -rf '{}'", remote_stage), None);
                bail!(
                    "备份并停止旧版 Docker 服务端失败 (exit {}): {} {}",
                    co_code,
                    co_err.trim(),
                    co_out.trim()
                );
            }
            for line in co_out.lines() {
                if let Some(v) = line.strip_prefix("BACKUP_DIR=") {
                    backup_dir = v.trim().to_owned();
                } else if let Some(v) = line.strip_prefix("ROLLBACK_SCRIPT=") {
                    rollback_script = v.trim().to_owned();
                }
            }

            // Re-check ports after stopping Docker containers; auto-rollback if anything else occupies them.
            let port_check_cmd = format!(
                "if command -v ss >/dev/null 2>&1; then \
                 used=$(ss -Htln 2>/dev/null | awk '{{print $4}}'; ss -Huln 2>/dev/null | awk '{{print $4}}'); \
                 for p in {ports}; do \
                   if printf '%s\\n' \"$used\" | grep -qE \":$p$\"; then echo \"PORT_IN_USE=$p\"; fi; \
                 done; \
                 fi",
                ports = port_list_str.join(" ")
            );
            let (_, port_out, _) = ssh_exec(cfg, &port_check_cmd, None)?;
            let busy: Vec<&str> = port_out
                .lines()
                .filter_map(|l| l.strip_prefix("PORT_IN_USE="))
                .collect();
            if !busy.is_empty() {
                let _ = ssh_exec(cfg, &format!("rm -rf '{}'", remote_stage), None);
                if !rollback_script.is_empty() {
                    let _ = run_privileged_script(cfg, &format!("bash '{}'", rollback_script));
                    bail!(
                        "停止旧 Docker 后端口仍被其他进程占用 ({})，已自动回退恢复旧版 Docker 服务。",
                        busy.join(", ")
                    );
                }
                bail!("目标主机以下端口已被占用: {}", busy.join(", "));
            }
        }

        let install_script = format!(
            "set -e\n\
             trap 'rm -rf \"{stage}\"' EXIT\n\
             mkdir -p '{install_dir}' '{work_dir}' '{log_dir}'\n\
             install -m 0755 '{stage}/hbbs' '{install_dir}/hbbs'\n\
             install -m 0755 '{stage}/hbbr' '{install_dir}/hbbr'\n\
             install -m 0644 '{stage}/server.toml' '{cfg_path}'\n\
             install -m 0644 '{stage}/managed-by-client.json' '{marker_path}'\n\
             install -m 0644 '{stage}/rustdesk-hbbs.service' /etc/systemd/system/rustdesk-hbbs.service\n\
             install -m 0644 '{stage}/rustdesk-hbbr.service' /etc/systemd/system/rustdesk-hbbr.service\n\
             systemctl daemon-reload\n\
             systemctl enable rustdesk-hbbs rustdesk-hbbr\n\
             systemctl restart rustdesk-hbbs\n\
             sleep 1\n\
             systemctl restart rustdesk-hbbr\n",
            stage = remote_stage,
            install_dir = REMOTE_INSTALL_DIR,
            work_dir = REMOTE_WORK_DIR,
            log_dir = REMOTE_LOG_DIR,
            cfg_path = REMOTE_CONFIG_PATH,
            marker_path = REMOTE_MARKER_PATH,
        );
        let (inst_code, inst_out, inst_err) = run_privileged_script(cfg, &install_script)?;
        if inst_code != 0 {
            if !rollback_script.is_empty() {
                let _ = run_privileged_script(cfg, &format!("bash '{}'", rollback_script));
                bail!(
                    "远端安装服务端失败 (exit {})，已自动执行回退脚本恢复旧版 Docker 服务: {} {}",
                    inst_code,
                    inst_err.trim(),
                    inst_out.trim()
                );
            }
            bail!(
                "远端安装服务端失败 (exit {}): {} {}",
                inst_code,
                inst_err.trim(),
                inst_out.trim()
            );
        }

        // Wait up to 10s for /api/health to answer locally on remote host
        let health_cmd = format!(
            "ok=0; \
             for i in 1 2 3 4 5 6 7 8 9 10; do \
               if command -v curl >/dev/null 2>&1; then \
                 if curl -fsS http://127.0.0.1:{api}/api/health >/dev/null 2>&1; then ok=1; break; fi; \
               elif command -v python3 >/dev/null 2>&1; then \
                 if python3 -c \"import urllib.request; urllib.request.urlopen('http://127.0.0.1:{api}/api/health', timeout=1).read()\" >/dev/null 2>&1; then ok=1; break; fi; \
               elif systemctl is-active --quiet rustdesk-hbbs && systemctl is-active --quiet rustdesk-hbbr; then \
                 ok=1; break; \
               fi; \
               sleep 1; \
             done; \
             echo HEALTH=$ok",
            api = ports.api_port
        );
        let (_, h_out, _) = ssh_exec(cfg, &health_cmd, None)?;
        let healthy = h_out.lines().any(|l| l.trim() == "HEALTH=1");
        if !healthy {
            if !rollback_script.is_empty() {
                let _ = run_privileged_script(cfg, &format!("bash '{}'", rollback_script));
                bail!(
                    "新服务端健康检查 /api/health 超时未就绪，已自动执行回退脚本恢复旧版 Docker 服务（日志目录: {}）",
                    REMOTE_LOG_DIR
                );
            }
            bail!("服务端服务已安装，但健康检查 /api/health 超时未就绪，请检查远端日志 {}", REMOTE_LOG_DIR);
        }

        let mut info = inspect_inner(cfg)?;
        info["deployed"] = json!(true);
        info["skipped"] = json!(false);
        if !backup_dir.is_empty() {
            info["backup_dir"] = json!(backup_dir);
        }
        if !rollback_script.is_empty() {
            info["rollback_script"] = json!(rollback_script);
            info["message"] = json!(format!(
                "服务端切换成功并已启动（旧版 Docker 已备份保留，一键回退脚本: {}）",
                rollback_script
            ));
        } else {
            info["message"] = json!("服务端部署成功并已启动");
        }
        Ok(info)
    }

    pub(super) fn register_account_inner(
        cfg: &SshConfig,
        username: &str,
        password: &str,
        role: &str,
    ) -> ResultType<Value> {
        cfg.validate()?;
        if username.trim().is_empty() || password.is_empty() {
            bail!("用户名和密码不能为空");
        }
        let info = inspect_inner(cfg)?;
        if info.get("already_deployed").and_then(|v| v.as_bool()) != Some(true) {
            bail!("目标服务器尚未通过客户端部署服务端，请先完成部署");
        }

        let mut req = json!({
            "action": "register_user",
            "username": username.trim(),
            "password": password,
        });
        if !role.trim().is_empty() {
            req["role"] = json!(role.trim());
        }
        let resp = run_admin_ctl(cfg, &req.to_string())?;
        if resp.get("ok").and_then(|v| v.as_bool()) != Some(true) {
            let err = resp
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("注册账号失败");
            bail!("{}", err);
        }
        Ok(resp)
    }
}

pub fn ssh_inspect_server(cfg_json: &str) -> String {
    #[cfg(target_os = "linux")]
    {
        let res = (|| -> ResultType<Value> {
            let cfg: SshConfig = serde_json::from_str(cfg_json)?;
            let cfg = cfg.normalized();
            linux_impl::inspect_inner(&cfg)
        })();
        match res {
            Ok(v) => v.to_string(),
            Err(e) => json!({"ok": false, "error": e.to_string()}).to_string(),
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = cfg_json;
        json!({"ok": false, "error": "SSH deployment is only supported on Linux"}).to_string()
    }
}

pub fn ssh_deploy_server(cfg_json: &str, ports_json: &str) -> String {
    #[cfg(target_os = "linux")]
    {
        let res = (|| -> ResultType<Value> {
            let cfg: SshConfig = serde_json::from_str(cfg_json)?;
            let cfg = cfg.normalized();
            let ports: InitialPortsConfig = if ports_json.trim().is_empty() {
                InitialPortsConfig::default()
            } else {
                serde_json::from_str(ports_json)?
            };
            linux_impl::deploy_inner(&cfg, &ports)
        })();
        match res {
            Ok(v) => v.to_string(),
            Err(e) => json!({"ok": false, "error": e.to_string()}).to_string(),
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = (cfg_json, ports_json);
        json!({"ok": false, "error": "SSH deployment is only supported on Linux"}).to_string()
    }
}

pub fn ssh_register_account(cfg_json: &str, username: &str, password: &str, role: &str) -> String {
    #[cfg(target_os = "linux")]
    {
        let res = (|| -> ResultType<Value> {
            let cfg: SshConfig = serde_json::from_str(cfg_json)?;
            let cfg = cfg.normalized();
            linux_impl::register_account_inner(&cfg, username, password, role)
        })();
        match res {
            Ok(v) => v.to_string(),
            Err(e) => json!({"ok": false, "error": e.to_string()}).to_string(),
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = (cfg_json, username, password, role);
        json!({"ok": false, "error": "SSH registration is only supported on Linux"}).to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_ssh_config_normalized_strips_scheme() {
        let mut cfg = SshConfig {
            host: " http://120.24.179.52/ ".to_owned(),
            ..Default::default()
        };
        assert_eq!(cfg.normalized().host, "120.24.179.52");

        cfg.host = "https://example.com".to_owned();
        assert_eq!(cfg.normalized().host, "example.com");

        cfg.host = "HTTPS://example.com/api/health".to_owned();
        assert_eq!(cfg.normalized().host, "example.com");

        cfg.host = "[2001:db8::1]".to_owned();
        assert_eq!(cfg.normalized().host, "[2001:db8::1]");
    }

    #[test]
    fn test_ports_validation_and_toml_render() {
        let mut ports = InitialPortsConfig::default();
        assert!(ports.validate().is_ok());
        let toml_str = ports.render_server_toml();
        assert!(toml_str.contains("api_port = 21114"));
        assert!(toml_str.contains("rendezvous_port = 21116"));
        assert!(toml_str.contains("relay_port = 21117"));
        assert!(toml_str.contains("relay_servers = []"));

        let pub_toml = ports.render_server_toml_with_host("120.24.179.52");
        assert!(pub_toml.contains("relay_servers = [\"120.24.179.52:21117\"]"));

        let local_toml = ports.render_server_toml_with_host("127.0.0.1");
        assert!(local_toml.contains("relay_servers = []"));

        let legacy: InitialPortsConfig =
            serde_json::from_str(r#"{"api_port": 21114}"#).unwrap();
        assert!(!legacy.cutover_existing_docker);
        assert!(legacy.relay_servers.is_empty());

        ports.extra_api_ports.push(21116);
        assert!(ports.validate().is_err());

        ports.extra_api_ports = vec![0];
        assert!(ports.validate().is_err());
    }

    #[test]
    fn test_managed_marker_has_zero_keys() {
        let ports = InitialPortsConfig::default();
        let marker_json = render_managed_marker_json(&ports);
        let lower = marker_json.to_lowercase();
        assert!(!lower.contains("id_ed25519"));
        assert!(!lower.contains("secret"));
        assert!(!lower.contains("password"));
        assert!(!lower.contains("\"key\""));
    }

    #[test]
    fn test_resolve_server_binaries_finds_release_bins() {
        let (hbbs, hbbr) = resolve_server_binaries().expect("expected hbbs & hbbr in workspace");
        assert!(hbbs.is_file());
        assert!(hbbr.is_file());
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn test_askpass_guard_creates_exec_and_cleans_up() {
        let path = {
            let guard = linux_impl::AskpassGuard::create().unwrap();
            assert!(guard.path.exists());
            let out = std::process::Command::new(&guard.path)
                .env("WGQ_SSH_SECRET", "s3cr3t-pass")
                .output()
                .unwrap();
            assert_eq!(String::from_utf8_lossy(&out.stdout), "s3cr3t-pass\n");
            guard.path.clone()
        };
        assert!(!path.exists());
    }
}
