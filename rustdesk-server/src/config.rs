use hbb_common::{bail, ResultType};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashSet,
    fs,
    net::{TcpListener, UdpSocket},
    path::{Path, PathBuf},
};

pub const DEFAULT_CONFIG_FILE: &str = "server.toml";
pub const MANAGED_MARKER_FILE: &str = "managed-by-client.json";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(default)]
pub struct NetworkConfig {
    pub api_port: u16,
    pub extra_api_ports: Vec<u16>,
    pub rendezvous_port: u16,
    pub nat_port: u16,
    pub ws_port: u16,
    pub extra_rendezvous_ports: Vec<u16>,
    pub relay_port: u16,
    pub relay_ws_port: u16,
    pub extra_relay_ports: Vec<u16>,
    pub relay_servers: Vec<String>,
}

impl Default for NetworkConfig {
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
            relay_servers: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct RelayPolicyConfig {
    pub always_use_relay: bool,
    pub single_bandwidth_mbps: f64,
    pub total_bandwidth_mbps: f64,
    pub limit_speed_mbps: f64,
    pub downgrade_threshold: f64,
    pub downgrade_start_check_secs: usize,
}

impl Default for RelayPolicyConfig {
    fn default() -> Self {
        Self {
            always_use_relay: false,
            single_bandwidth_mbps: 128.0,
            total_bandwidth_mbps: 1024.0,
            limit_speed_mbps: 32.0,
            downgrade_threshold: 0.66,
            downgrade_start_check_secs: 1800,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(default)]
pub struct ServerConfig {
    pub network: NetworkConfig,
    pub relay_policy: RelayPolicyConfig,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct PortsSummary {
    pub api_port: u16,
    pub extra_api_ports: Vec<u16>,
    pub rendezvous_port: u16,
    pub nat_port: u16,
    pub ws_port: u16,
    pub extra_rendezvous_ports: Vec<u16>,
    pub relay_port: u16,
    pub relay_ws_port: u16,
    pub extra_relay_ports: Vec<u16>,
}

impl From<&NetworkConfig> for PortsSummary {
    fn from(n: &NetworkConfig) -> Self {
        Self {
            api_port: n.api_port,
            extra_api_ports: n.extra_api_ports.clone(),
            rendezvous_port: n.rendezvous_port,
            nat_port: n.nat_port,
            ws_port: n.ws_port,
            extra_rendezvous_ports: n.extra_rendezvous_ports.clone(),
            relay_port: n.relay_port,
            relay_ws_port: n.relay_ws_port,
            extra_relay_ports: n.extra_relay_ports.clone(),
        }
    }
}

/// Marker written to /var/lib/rustdesk-server/managed-by-client.json on deployment.
/// Never stores any key, secret, or token.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ManagedMarker {
    pub managed_by: String,
    pub version: String,
    pub installed_at: String,
    pub install_dir: String,
    pub work_dir: String,
    #[serde(default)]
    pub ports_summary: Option<PortsSummary>,
}

impl ManagedMarker {
    pub fn load(work_dir: &Path) -> ResultType<Option<Self>> {
        let p = work_dir.join(MANAGED_MARKER_FILE);
        if !p.exists() {
            return Ok(None);
        }
        let s = fs::read_to_string(&p)?;
        let marker: Self = serde_json::from_str(&s)?;
        Ok(Some(marker))
    }

    pub fn save_atomic(&self, work_dir: &Path) -> ResultType<()> {
        let p = work_dir.join(MANAGED_MARKER_FILE);
        let content = serde_json::to_string_pretty(self)?;
        write_atomic(&p, content.as_bytes(), false)
    }
}

impl ServerConfig {
    pub fn resolve_path(work_dir: &Path, explicit: Option<&Path>) -> PathBuf {
        match explicit {
            Some(p) => p.to_path_buf(),
            None => work_dir.join(DEFAULT_CONFIG_FILE),
        }
    }

    pub fn load_or_default(path: &Path) -> ResultType<Self> {
        if !path.exists() {
            return Ok(Self::default());
        }
        let content = fs::read_to_string(path)?;
        let cfg: Self = toml::from_str(&content)?;
        cfg.validate()?;
        Ok(cfg)
    }

    pub fn save_atomic(&self, path: &Path) -> ResultType<()> {
        self.validate()?;
        let content = toml::to_string_pretty(self)?;
        write_atomic(path, content.as_bytes(), true)
    }

    pub fn all_api_ports(&self) -> Vec<u16> {
        let mut out = vec![self.network.api_port];
        for &p in &self.network.extra_api_ports {
            if !out.contains(&p) {
                out.push(p);
            }
        }
        out
    }

    pub fn all_rendezvous_ports(&self) -> Vec<u16> {
        let mut out = vec![self.network.rendezvous_port];
        for &p in &self.network.extra_rendezvous_ports {
            if !out.contains(&p) {
                out.push(p);
            }
        }
        out
    }

    pub fn all_relay_ports(&self) -> Vec<u16> {
        let mut out = vec![self.network.relay_port];
        for &p in &self.network.extra_relay_ports {
            if !out.contains(&p) {
                out.push(p);
            }
        }
        out
    }

    pub fn all_tcp_ports(&self) -> Vec<u16> {
        let mut out = Vec::new();
        out.extend(self.all_api_ports());
        out.push(self.network.nat_port);
        out.extend(self.all_rendezvous_ports());
        out.push(self.network.ws_port);
        out.extend(self.all_relay_ports());
        out.push(self.network.relay_ws_port);
        out
    }

    pub fn all_udp_ports(&self) -> Vec<u16> {
        self.all_rendezvous_ports()
    }

    pub fn validate(&self) -> ResultType<()> {
        let mut seen = HashSet::new();
        let named_ports: Vec<(&str, u16)> = {
            let mut v = vec![
                ("api_port", self.network.api_port),
                ("rendezvous_port", self.network.rendezvous_port),
                ("nat_port", self.network.nat_port),
                ("ws_port", self.network.ws_port),
                ("relay_port", self.network.relay_port),
                ("relay_ws_port", self.network.relay_ws_port),
            ];
            for &p in &self.network.extra_api_ports {
                v.push(("extra_api_ports", p));
            }
            for &p in &self.network.extra_rendezvous_ports {
                v.push(("extra_rendezvous_ports", p));
            }
            for &p in &self.network.extra_relay_ports {
                v.push(("extra_relay_ports", p));
            }
            v
        };

        for (label, port) in named_ports {
            if port < 1 {
                bail!("Invalid port 0 in {}", label);
            }
            if !seen.insert(port) {
                bail!("Duplicate port {} configured in {}", port, label);
            }
        }

        if self.relay_policy.single_bandwidth_mbps <= 0.0
            || !self.relay_policy.single_bandwidth_mbps.is_finite()
        {
            bail!("single_bandwidth_mbps must be > 0");
        }
        if self.relay_policy.total_bandwidth_mbps <= 0.0
            || !self.relay_policy.total_bandwidth_mbps.is_finite()
        {
            bail!("total_bandwidth_mbps must be > 0");
        }
        if self.relay_policy.limit_speed_mbps <= 0.0
            || !self.relay_policy.limit_speed_mbps.is_finite()
        {
            bail!("limit_speed_mbps must be > 0");
        }
        if self.relay_policy.downgrade_threshold <= 0.0
            || self.relay_policy.downgrade_threshold > 1.0
            || !self.relay_policy.downgrade_threshold.is_finite()
        {
            bail!("downgrade_threshold must be in (0.0, 1.0]");
        }
        if self.relay_policy.downgrade_start_check_secs == 0 {
            bail!("downgrade_start_check_secs must be > 0");
        }
        Ok(())
    }

    pub fn precheck_bind_ports(&self, current: &ServerConfig) -> ResultType<()> {
        self.validate()?;
        let cur_tcp: HashSet<u16> = current.all_tcp_ports().into_iter().collect();
        let cur_udp: HashSet<u16> = current.all_udp_ports().into_iter().collect();

        for port in self.all_tcp_ports() {
            if !cur_tcp.contains(&port) {
                TcpListener::bind(("0.0.0.0", port)).map_err(|e| {
                    hbb_common::anyhow::anyhow!("TCP port {} is unavailable: {}", port, e)
                })?;
            }
        }
        for port in self.all_udp_ports() {
            if !cur_udp.contains(&port) {
                UdpSocket::bind(("0.0.0.0", port)).map_err(|e| {
                    hbb_common::anyhow::anyhow!("UDP port {} is unavailable: {}", port, e)
                })?;
            }
        }
        Ok(())
    }
}

fn write_atomic(path: &Path, bytes: &[u8], keep_backup: bool) -> ResultType<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    if keep_backup && path.exists() {
        let bak = PathBuf::from(format!("{}.bak", path.display()));
        fs::copy(path, &bak).ok();
    }
    let tmp = PathBuf::from(format!("{}.tmp.{}", path.display(), std::process::id()));
    fs::write(&tmp, bytes)?;
    fs::rename(&tmp, path)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_default_config_valid() {
        let cfg = ServerConfig::default();
        assert!(cfg.validate().is_ok());
        assert_eq!(cfg.network.api_port, 21114);
        assert_eq!(cfg.network.rendezvous_port, 21116);
        assert_eq!(cfg.network.relay_port, 21117);
    }

    #[test]
    fn test_duplicate_ports_rejected() {
        let mut cfg = ServerConfig::default();
        cfg.network.extra_api_ports.push(21116);
        assert!(cfg.validate().is_err());

        let mut cfg2 = ServerConfig::default();
        cfg2.network.extra_relay_ports.push(21117);
        assert!(cfg2.validate().is_err());

        let mut cfg3 = ServerConfig::default();
        cfg3.network.extra_api_ports.push(0);
        assert!(cfg3.validate().is_err());
    }

    #[test]
    fn test_atomic_save_and_reload() {
        let dir = std::env::temp_dir().join(format!("wgq_cfg_test_{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("server.toml");

        let mut cfg = ServerConfig::default();
        cfg.network.extra_api_ports = vec![21124, 21134];
        cfg.relay_policy.always_use_relay = true;
        cfg.save_atomic(&path).unwrap();

        let loaded = ServerConfig::load_or_default(&path).unwrap();
        assert_eq!(cfg, loaded);

        cfg.network.extra_relay_ports = vec![21127];
        cfg.save_atomic(&path).unwrap();
        assert!(dir.join("server.toml.bak").exists());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_precheck_port_conflict() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let bound_port = listener.local_addr().unwrap().port();
        // Wait: precheck binds 0.0.0.0, which conflicts with 127.0.0.1 on the same port.
        let cur = ServerConfig::default();
        let mut next = cur.clone();
        next.network.extra_api_ports.push(bound_port);
        assert!(next.precheck_bind_ports(&cur).is_err());
        drop(listener);
    }
}
