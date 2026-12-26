pub mod aliyun;
pub mod storage;

use hbb_common::{bail, ResultType};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashSet;

pub const MANAGED_DESC_PREFIX: &str = "wgq-rustdesk-managed";

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct FirewallCredentials {
    pub provider: String,
    pub access_key_id: String,
    pub access_key_secret: String,
    pub security_token: String,
    pub region_id: String,
    pub security_group_id: String,
    pub instance_id: String,
    pub target_ip: String,
    pub source_cidr: String,
    pub endpoint_override: String,
    pub use_saved_profile: bool,
    pub save_profile: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct FirewallPortsSpec {
    pub api_port: u16,
    pub extra_api_ports: Vec<u16>,
    pub rendezvous_port: u16,
    pub nat_port: u16,
    pub ws_port: u16,
    pub extra_rendezvous_ports: Vec<u16>,
    pub relay_port: u16,
    pub relay_ws_port: u16,
    pub extra_relay_ports: Vec<u16>,
    pub custom_tcp_ports: Vec<u16>,
    pub custom_udp_ports: Vec<u16>,
}

impl Default for FirewallPortsSpec {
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
            custom_tcp_ports: Vec::new(),
            custom_udp_ports: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DesiredPortRule {
    pub protocol: String,
    pub port: u16,
    pub label: String,
    pub source_cidr: String,
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FirewallRule {
    pub rule_id: Option<String>,
    pub protocol: String,
    pub port_range: String,
    pub source_cidr: String,
    pub policy: String,
    pub priority: String,
    pub description: String,
    pub managed: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SecurityGroupSummary {
    pub security_group_id: String,
    pub name: String,
    pub description: String,
    pub vpc_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct InspectFirewallResult {
    pub provider: String,
    pub region_id: String,
    pub resolved_security_group_id: String,
    pub resolved_instance_id: String,
    pub security_groups: Vec<SecurityGroupSummary>,
    pub rules: Vec<FirewallRule>,
    pub managed_rule_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SyncFirewallResult {
    pub provider: String,
    pub region_id: String,
    pub security_group_id: String,
    pub dry_run: bool,
    pub added: Vec<DesiredPortRule>,
    pub skipped: Vec<DesiredPortRule>,
    pub revoked: Vec<FirewallRule>,
    pub errors: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RevokeFirewallResult {
    pub provider: String,
    pub region_id: String,
    pub security_group_id: String,
    pub dry_run: bool,
    pub revoked: Vec<FirewallRule>,
    pub skipped_non_managed: usize,
}

pub trait CloudFirewallProvider: Send + Sync {
    fn id(&self) -> &'static str;
    fn display_name(&self) -> &'static str;
    fn inspect(&self, creds: &FirewallCredentials) -> ResultType<InspectFirewallResult>;
    fn authorize_rule(
        &self,
        creds: &FirewallCredentials,
        sg_id: &str,
        rule: &DesiredPortRule,
    ) -> ResultType<()>;
    fn revoke_rule(
        &self,
        creds: &FirewallCredentials,
        sg_id: &str,
        rule: &FirewallRule,
    ) -> ResultType<()>;
}

pub fn get_provider(id: &str) -> ResultType<Box<dyn CloudFirewallProvider>> {
    match id.trim().to_ascii_lowercase().as_str() {
        "" | "aliyun" | "alibaba" => Ok(Box::new(aliyun::AliyunEcsProvider)),
        other => bail!("Unsupported cloud firewall provider: '{}'", other),
    }
}

pub fn list_providers_json() -> String {
    let aliyun = aliyun::AliyunEcsProvider;
    json!({
        "ok": true,
        "providers": [
            {
                "id": aliyun.id(),
                "display_name": aliyun.display_name(),
                "required_fields": ["access_key_id", "access_key_secret", "region_id"],
                "optional_fields": ["security_group_id", "instance_id", "target_ip", "security_token", "source_cidr"],
                "ram_actions": [
                    "ecs:DescribeInstances",
                    "ecs:DescribeSecurityGroups",
                    "ecs:DescribeSecurityGroupAttribute",
                    "ecs:AuthorizeSecurityGroup",
                    "ecs:RevokeSecurityGroup"
                ]
            }
        ]
    })
    .to_string()
}

pub fn expand_ports_to_rules(
    ports: &FirewallPortsSpec,
    source_cidr: &str,
) -> ResultType<Vec<DesiredPortRule>> {
    let cidr = if source_cidr.trim().is_empty() {
        "0.0.0.0/0".to_owned()
    } else {
        source_cidr.trim().to_owned()
    };
    let mut seen: HashSet<(String, u16)> = HashSet::new();
    let mut out = Vec::new();

    let mut push_rule = |proto: &str, port: u16, label: &str| -> ResultType<()> {
        if port == 0 {
            bail!("Port 0 is invalid for {label}");
        }
        let key = (proto.to_owned(), port);
        if seen.insert(key) {
            out.push(DesiredPortRule {
                protocol: proto.to_owned(),
                port,
                label: label.to_owned(),
                source_cidr: cidr.clone(),
                description: format!("{MANAGED_DESC_PREFIX}: {label}"),
            });
        }
        Ok(())
    };

    push_rule("tcp", ports.api_port, "api")?;
    for &p in &ports.extra_api_ports {
        push_rule("tcp", p, "api-extra")?;
    }
    push_rule("tcp", ports.nat_port, "nat")?;
    push_rule("tcp", ports.rendezvous_port, "rendezvous")?;
    push_rule("udp", ports.rendezvous_port, "rendezvous")?;
    push_rule("tcp", ports.ws_port, "rendezvous-ws")?;
    for &p in &ports.extra_rendezvous_ports {
        push_rule("tcp", p, "rendezvous-extra")?;
        push_rule("udp", p, "rendezvous-extra")?;
    }
    push_rule("tcp", ports.relay_port, "relay")?;
    push_rule("tcp", ports.relay_ws_port, "relay-ws")?;
    for &p in &ports.extra_relay_ports {
        push_rule("tcp", p, "relay-extra")?;
    }
    for &p in &ports.custom_tcp_ports {
        push_rule("tcp", p, "custom")?;
    }
    for &p in &ports.custom_udp_ports {
        push_rule("udp", p, "custom")?;
    }
    Ok(out)
}

fn parse_port_range(range: &str) -> Option<(i32, i32)> {
    let t = range.trim();
    if t == "-1/-1" {
        return Some((1, 65535));
    }
    if let Some((a, b)) = t.split_once('/') {
        let start = a.trim().parse::<i32>().ok()?;
        let end = b.trim().parse::<i32>().ok()?;
        if start == -1 && end == -1 {
            return Some((1, 65535));
        }
        return Some((start, end));
    }
    let single = t.parse::<i32>().ok()?;
    Some((single, single))
}

pub fn rule_covers_port(existing: &FirewallRule, desired: &DesiredPortRule) -> bool {
    if !existing.policy.eq_ignore_ascii_case("accept") {
        return false;
    }
    let ep = existing.protocol.trim().to_ascii_lowercase();
    let dp = desired.protocol.trim().to_ascii_lowercase();
    if ep != "all" && ep != dp {
        return false;
    }
    let ec = existing.source_cidr.trim();
    let dc = desired.source_cidr.trim();
    if ec != dc && !(ec == "0.0.0.0/0" && dc == "0.0.0.0/0") {
        return false;
    }
    if let Some((start, end)) = parse_port_range(&existing.port_range) {
        let p = desired.port as i32;
        return start <= p && p <= end;
    }
    false
}

fn resolve_credentials(raw: &FirewallCredentials) -> ResultType<FirewallCredentials> {
    let mut creds = raw.clone();
    if creds.provider.trim().is_empty() {
        creds.provider = "aliyun".to_owned();
    } else {
        creds.provider = creds.provider.trim().to_ascii_lowercase();
    }

    let should_load = creds.use_saved_profile
        || creds.access_key_id.trim().is_empty()
        || creds.access_key_secret.trim().is_empty();
    if should_load {
        if let Some(saved) = storage::load_profile(&creds.provider)? {
            if creds.access_key_id.trim().is_empty() {
                creds.access_key_id = saved.access_key_id;
            }
            if creds.access_key_secret.trim().is_empty() {
                creds.access_key_secret = saved.access_key_secret;
                if creds.security_token.trim().is_empty() {
                    creds.security_token = saved.security_token;
                }
            }
            if creds.region_id.trim().is_empty() {
                creds.region_id = saved.region_id;
            }
            if creds.security_group_id.trim().is_empty()
                && creds.target_ip.trim().is_empty()
                && creds.instance_id.trim().is_empty()
            {
                creds.security_group_id = saved.security_group_id;
            }
            if creds.target_ip.trim().is_empty() {
                creds.target_ip = saved.target_ip;
            }
            if creds.instance_id.trim().is_empty() {
                creds.instance_id = saved.instance_id;
            }
            if creds.source_cidr.trim().is_empty() {
                creds.source_cidr = saved.source_cidr;
            }
        }
    }

    if creds.source_cidr.trim().is_empty() {
        creds.source_cidr = "0.0.0.0/0".to_owned();
    }
    if creds.save_profile {
        let _ = storage::save_profile(storage::StoredProfile {
            provider: creds.provider.clone(),
            access_key_id: creds.access_key_id.clone(),
            access_key_secret: creds.access_key_secret.clone(),
            security_token: creds.security_token.clone(),
            region_id: creds.region_id.clone(),
            security_group_id: creds.security_group_id.clone(),
            instance_id: creds.instance_id.clone(),
            target_ip: creds.target_ip.clone(),
            source_cidr: creds.source_cidr.clone(),
            updated_at: String::new(),
        })?;
    }
    Ok(creds)
}

pub fn inspect_firewall(raw_creds: &FirewallCredentials) -> ResultType<InspectFirewallResult> {
    let creds = resolve_credentials(raw_creds)?;
    let provider = get_provider(&creds.provider)?;
    provider.inspect(&creds)
}

pub fn sync_firewall(
    raw_creds: &FirewallCredentials,
    ports: &FirewallPortsSpec,
    prune_stale: bool,
    dry_run: bool,
) -> ResultType<SyncFirewallResult> {
    let creds = resolve_credentials(raw_creds)?;
    let provider = get_provider(&creds.provider)?;
    let desired = expand_ports_to_rules(ports, &creds.source_cidr)?;
    let inspected = provider.inspect(&creds)?;
    let sg_id = inspected.resolved_security_group_id.clone();
    if sg_id.is_empty() {
        bail!("Could not resolve SecurityGroupId; specify security_group_id or a valid target_ip/instance_id");
    }

    let mut added = Vec::new();
    let mut skipped = Vec::new();
    let mut errors = Vec::new();

    for d in &desired {
        let covered = inspected.rules.iter().any(|r| rule_covers_port(r, d));
        if covered {
            skipped.push(d.clone());
        } else {
            if !dry_run {
                if let Err(e) = provider.authorize_rule(&creds, &sg_id, d) {
                    errors.push(format!("Authorize {}/{} failed: {}", d.protocol, d.port, e));
                    continue;
                }
            }
            added.push(d.clone());
        }
    }

    let mut revoked = Vec::new();
    if prune_stale {
        for r in &inspected.rules {
            if !r.managed {
                continue;
            }
            let still_needed = desired.iter().any(|d| rule_covers_port(r, d));
            if !still_needed {
                if !dry_run {
                    if let Err(e) = provider.revoke_rule(&creds, &sg_id, r) {
                        errors.push(format!("Revoke {} {} failed: {}", r.protocol, r.port_range, e));
                        continue;
                    }
                }
                revoked.push(r.clone());
            }
        }
    }

    Ok(SyncFirewallResult {
        provider: creds.provider,
        region_id: creds.region_id,
        security_group_id: sg_id,
        dry_run,
        added,
        skipped,
        revoked,
        errors,
    })
}

pub fn revoke_managed_rules(
    raw_creds: &FirewallCredentials,
    only_ports: Option<&FirewallPortsSpec>,
    dry_run: bool,
) -> ResultType<RevokeFirewallResult> {
    let creds = resolve_credentials(raw_creds)?;
    let provider = get_provider(&creds.provider)?;
    let inspected = provider.inspect(&creds)?;
    let sg_id = inspected.resolved_security_group_id.clone();
    if sg_id.is_empty() {
        bail!("Could not resolve SecurityGroupId; specify security_group_id or a valid target_ip/instance_id");
    }

    let filter_rules = if let Some(spec) = only_ports {
        Some(expand_ports_to_rules(spec, &creds.source_cidr)?)
    } else {
        None
    };

    let mut revoked = Vec::new();
    let mut skipped_non_managed = 0usize;

    for r in &inspected.rules {
        if !r.managed {
            skipped_non_managed += 1;
            continue;
        }
        let matches_filter = match &filter_rules {
            None => true,
            Some(list) => list.iter().any(|d| rule_covers_port(r, d)),
        };
        if !matches_filter {
            continue;
        }
        if !dry_run {
            provider.revoke_rule(&creds, &sg_id, r)?;
        }
        revoked.push(r.clone());
    }

    Ok(RevokeFirewallResult {
        provider: creds.provider,
        region_id: creds.region_id,
        security_group_id: sg_id,
        dry_run,
        revoked,
        skipped_non_managed,
    })
}

pub fn get_profile_summary_json(provider: &str) -> String {
    let p = if provider.trim().is_empty() {
        "aliyun"
    } else {
        provider.trim()
    };
    match storage::profile_summary(p) {
        Ok(v) => v.to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

pub fn save_profile_json(req_json: &str) -> String {
    let res = (|| -> ResultType<Value> {
        let mut p: storage::StoredProfile = serde_json::from_str(req_json)?;
        if p.provider.trim().is_empty() {
            p.provider = "aliyun".to_owned();
        }
        storage::save_profile(p)
    })();
    match res {
        Ok(v) => v.to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

pub fn clear_profile_json(provider: &str) -> String {
    let p = if provider.trim().is_empty() {
        "aliyun"
    } else {
        provider.trim()
    };
    match storage::clear_profile(p) {
        Ok(removed) => json!({ "ok": true, "provider": p, "removed": removed }).to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

pub fn inspect_firewall_json(creds_json: &str) -> String {
    let res = (|| -> ResultType<Value> {
        let creds: FirewallCredentials = serde_json::from_str(creds_json)?;
        let out = inspect_firewall(&creds)?;
        let mut val = serde_json::to_value(out)?;
        val["ok"] = json!(true);
        Ok(val)
    })();
    match res {
        Ok(v) => v.to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

pub fn sync_firewall_json(
    creds_json: &str,
    ports_json: &str,
    prune_stale: bool,
    dry_run: bool,
) -> String {
    let res = (|| -> ResultType<Value> {
        let creds: FirewallCredentials = serde_json::from_str(creds_json)?;
        let ports: FirewallPortsSpec = if ports_json.trim().is_empty() {
            FirewallPortsSpec::default()
        } else {
            serde_json::from_str(ports_json)?
        };
        let out = sync_firewall(&creds, &ports, prune_stale, dry_run)?;
        let mut val = serde_json::to_value(out)?;
        val["ok"] = json!(true);
        Ok(val)
    })();
    match res {
        Ok(v) => v.to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

pub fn revoke_firewall_json(creds_json: &str, ports_json: &str, dry_run: bool) -> String {
    let res = (|| -> ResultType<Value> {
        let creds: FirewallCredentials = serde_json::from_str(creds_json)?;
        let only_ports = if ports_json.trim().is_empty() {
            None
        } else {
            Some(serde_json::from_str::<FirewallPortsSpec>(ports_json)?)
        };
        let out = revoke_managed_rules(&creds, only_ports.as_ref(), dry_run)?;
        let mut val = serde_json::to_value(out)?;
        val["ok"] = json!(true);
        Ok(val)
    })();
    match res {
        Ok(v) => v.to_string(),
        Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        io::{Read, Write},
        net::TcpListener,
        sync::{Arc, Mutex},
        thread,
    };

    #[test]
    fn test_hmac_sha256_rfc4231_case2() {
        let mac = aliyun::hmac_sha256(b"Jefe", b"what do ya want for nothing?");
        assert_eq!(
            hex::encode(mac),
            "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        );
    }

    #[test]
    fn test_acs3_signing_and_sts_header() {
        let mut params = BTreeMap::new();
        params.insert("RegionId".to_owned(), "cn-hangzhou".to_owned());
        params.insert("PageSize".to_owned(), "50".to_owned());
        let signed = aliyun::build_acs3_headers(
            "POST",
            "ecs.cn-hangzhou.aliyuncs.com",
            "/",
            &params,
            &[],
            "LTAI5tTestKeyId",
            "test-secret",
            "sts-token-123",
            "DescribeSecurityGroups",
            "2014-05-26",
            "2026-12-19T00:00:00Z",
            "nonce-1",
        );
        assert!(signed.authorization.starts_with("ACS3-HMAC-SHA256 Credential=LTAI5tTestKeyId,SignedHeaders="));
        assert!(signed.authorization.contains("x-acs-security-token"));
        assert!(signed.canonical_request.contains("PageSize=50&RegionId=cn-hangzhou"));
        assert!(signed.string_to_sign.starts_with("ACS3-HMAC-SHA256\n"));
    }

    use std::collections::BTreeMap;

    #[test]
    fn test_expand_ports_and_rule_coverage() {
        let mut spec = FirewallPortsSpec::default();
        spec.extra_api_ports = vec![21124];
        spec.extra_rendezvous_ports = vec![21126];
        let rules = expand_ports_to_rules(&spec, "").unwrap();
        assert!(rules.iter().any(|r| r.protocol == "tcp" && r.port == 21114));
        assert!(rules.iter().any(|r| r.protocol == "tcp" && r.port == 21116));
        assert!(rules.iter().any(|r| r.protocol == "udp" && r.port == 21116));
        assert!(rules.iter().any(|r| r.protocol == "tcp" && r.port == 21124));
        assert!(rules.iter().any(|r| r.protocol == "udp" && r.port == 21126));
        assert!(rules
            .iter()
            .all(|r| r.description.starts_with(MANAGED_DESC_PREFIX)));

        let range_rule = FirewallRule {
            rule_id: Some("r1".to_owned()),
            protocol: "tcp".to_owned(),
            port_range: "21114/21119".to_owned(),
            source_cidr: "0.0.0.0/0".to_owned(),
            policy: "Accept".to_owned(),
            priority: "1".to_owned(),
            description: "manual".to_owned(),
            managed: false,
        };
        let d_tcp = DesiredPortRule {
            protocol: "tcp".to_owned(),
            port: 21116,
            label: "rendezvous".to_owned(),
            source_cidr: "0.0.0.0/0".to_owned(),
            description: "wgq-rustdesk-managed: rendezvous".to_owned(),
        };
        let d_udp = DesiredPortRule {
            protocol: "udp".to_owned(),
            ..d_tcp.clone()
        };
        let d_other_cidr = DesiredPortRule {
            source_cidr: "1.2.3.4/32".to_owned(),
            ..d_tcp.clone()
        };
        assert!(rule_covers_port(&range_rule, &d_tcp));
        assert!(!rule_covers_port(&range_rule, &d_udp));
        assert!(!rule_covers_port(&range_rule, &d_other_cidr));
    }

    #[test]
    fn test_storage_permissions_and_masking() {
        let tmp = std::env::temp_dir().join(format!("wgq_fw_cfg_{}", uuid::Uuid::new_v4()));
        std::env::set_var("XDG_CONFIG_HOME", &tmp);

        let saved_raw = save_profile_json(
            &json!({
                "provider": "aliyun",
                "access_key_id": "LTAI5tABCDEF123456",
                "access_key_secret": "SUPER_SECRET_SHOULD_NOT_LEAK",
                "region_id": "cn-hangzhou",
                "security_group_id": "sg-test01",
                "source_cidr": "0.0.0.0/0"
            })
            .to_string(),
        );
        assert!(saved_raw.contains("LTAI****3456"), "{saved_raw}");
        assert!(!saved_raw.contains("SUPER_SECRET_SHOULD_NOT_LEAK"), "{saved_raw}");

        let path = storage::profiles_path().unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
        }

        let summary = get_profile_summary_json("aliyun");
        assert!(!summary.contains("SUPER_SECRET_SHOULD_NOT_LEAK"));
        assert!(summary.contains("\"saved\":true"));

        let cleared = clear_profile_json("aliyun");
        assert!(cleared.contains("\"removed\":true"));
        let summary_after = get_profile_summary_json("aliyun");
        assert!(summary_after.contains("\"saved\":false"));

        std::env::remove_var("XDG_CONFIG_HOME");
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn test_mock_ecs_inspect_sync_prune_and_revoke() {
        #[derive(Default)]
        struct MockState {
            rules: Vec<Value>,
            auth_headers: Vec<String>,
            authorized: Vec<String>,
            revoked: Vec<String>,
        }

        let state = Arc::new(Mutex::new(MockState {
            rules: vec![
                // Non-managed user rule (SSH) — must NEVER be touched!
                json!({
                    "SecurityGroupRuleId": "sgr-ssh",
                    "IpProtocol": "TCP",
                    "PortRange": "22/22",
                    "SourceCidrIp": "0.0.0.0/0",
                    "Policy": "Accept",
                    "Priority": "1",
                    "Description": "allow ssh"
                }),
                // Already-covered range for 21114..21115 TCP
                json!({
                    "SecurityGroupRuleId": "sgr-api",
                    "IpProtocol": "TCP",
                    "PortRange": "21114/21115",
                    "SourceCidrIp": "0.0.0.0/0",
                    "Policy": "Accept",
                    "Priority": "1",
                    "Description": "existing api range"
                }),
                // Stale managed rule — should be pruned by sync --prune
                json!({
                    "SecurityGroupRuleId": "sgr-stale",
                    "IpProtocol": "TCP",
                    "PortRange": "29999/29999",
                    "SourceCidrIp": "0.0.0.0/0",
                    "Policy": "Accept",
                    "Priority": "1",
                    "Description": "wgq-rustdesk-managed: old-extra"
                }),
            ],
            ..Default::default()
        }));

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let st = state.clone();

        let server = thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let mut stream = stream;
                let mut buf = [0u8; 8192];
                let n = stream.read(&mut buf).unwrap_or(0);
                if n == 0 {
                    break;
                }
                let req = String::from_utf8_lossy(&buf[..n]);
                let mut lines = req.lines();
                let first = lines.next().unwrap_or("");
                let path = first.split_whitespace().nth(1).unwrap_or("/");
                let mut action = String::new();
                let mut auth_hdr = String::new();
                for line in lines {
                    if line.is_empty() {
                        break;
                    }
                    let lower = line.to_ascii_lowercase();
                    if lower.starts_with("x-acs-action:") {
                        action = line.split_once(':').unwrap().1.trim().to_owned();
                    } else if lower.starts_with("authorization:") {
                        auth_hdr = line.split_once(':').unwrap().1.trim().to_owned();
                    }
                }
                let query = path.split_once('?').map(|(_, q)| q).unwrap_or("");
                let qmap: std::collections::HashMap<String, String> =
                    url::form_urlencoded::parse(query.as_bytes())
                        .into_owned()
                        .collect();

                let mut guard = st.lock().unwrap();
                guard.auth_headers.push(auth_hdr);

                let resp_body = match action.as_str() {
                    "DescribeSecurityGroups" => json!({
                        "SecurityGroups": {
                            "SecurityGroup": [{
                                "SecurityGroupId": "sg-auto-1",
                                "SecurityGroupName": "default-sg",
                                "Description": "mock sg",
                                "VpcId": "vpc-1"
                            }]
                        }
                    }),
                    "DescribeInstances" => json!({
                        "Instances": {
                            "Instance": [{
                                "InstanceId": "i-mock-01",
                                "SecurityGroupIds": { "SecurityGroupId": ["sg-auto-1"] }
                            }]
                        }
                    }),
                    "DescribeSecurityGroupAttribute" => json!({
                        "Permissions": { "Permission": guard.rules.clone() }
                    }),
                    "AuthorizeSecurityGroup" => {
                        let proto = qmap.get("IpProtocol").cloned().unwrap_or_default();
                        let pr = qmap.get("PortRange").cloned().unwrap_or_default();
                        let desc = qmap.get("Description").cloned().unwrap_or_default();
                        let rid = format!("sgr-new-{}", guard.authorized.len() + 1);
                        guard.authorized.push(format!("{proto}:{pr}"));
                        guard.rules.push(json!({
                            "SecurityGroupRuleId": rid,
                            "IpProtocol": proto.to_ascii_uppercase(),
                            "PortRange": pr,
                            "SourceCidrIp": qmap.get("SourceCidrIp").cloned().unwrap_or_default(),
                            "Policy": "Accept",
                            "Priority": "1",
                            "Description": desc
                        }));
                        json!({ "RequestId": "req-auth" })
                    }
                    "RevokeSecurityGroup" => {
                        let rid = qmap
                            .get("SecurityGroupRuleId.1")
                            .cloned()
                            .unwrap_or_default();
                        guard.revoked.push(rid.clone());
                        guard.rules.retain(|r| {
                            r.get("SecurityGroupRuleId").and_then(|v| v.as_str()) != Some(rid.as_str())
                        });
                        json!({ "RequestId": "req-rev" })
                    }
                    _ => json!({ "Code": "InvalidAction", "Message": action }),
                };
                drop(guard);
                let body_str = resp_body.to_string();
                let http_resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body_str.len(),
                    body_str
                );
                let _ = stream.write_all(http_resp.as_bytes());
            }
        });

        let creds = FirewallCredentials {
            provider: "aliyun".to_owned(),
            access_key_id: "LTAI5tMockAK".to_owned(),
            access_key_secret: "MockSecret".to_owned(),
            region_id: "cn-hangzhou".to_owned(),
            target_ip: "1.2.3.4".to_owned(),
            endpoint_override: format!("http://{addr}"),
            source_cidr: "0.0.0.0/0".to_owned(),
            ..Default::default()
        };

        // 1. Inspect resolves SG from IP
        let insp = inspect_firewall(&creds).unwrap();
        assert_eq!(insp.resolved_security_group_id, "sg-auto-1");
        assert_eq!(insp.resolved_instance_id, "i-mock-01");
        assert_eq!(insp.managed_rule_count, 1);

        // 2. Sync skips 21114/21115 TCP, authorizes remaining, prunes sgr-stale, keeps sgr-ssh
        let sync_res = sync_firewall(&creds, &FirewallPortsSpec::default(), true, false).unwrap();
        assert!(sync_res.errors.is_empty(), "{:?}", sync_res.errors);
        assert!(sync_res.skipped.iter().any(|r| r.protocol == "tcp" && r.port == 21114));
        assert!(sync_res.skipped.iter().any(|r| r.protocol == "tcp" && r.port == 21115));
        assert!(sync_res.added.iter().any(|r| r.protocol == "udp" && r.port == 21116));
        assert_eq!(sync_res.revoked.len(), 1);
        assert_eq!(sync_res.revoked[0].rule_id.as_deref(), Some("sgr-stale"));

        // 3. Revoke removes ONLY managed rules; sgr-ssh and sgr-api remain
        let rev_res = revoke_managed_rules(&creds, None, false).unwrap();
        assert_eq!(rev_res.skipped_non_managed, 2);
        let guard = state.lock().unwrap();
        assert!(guard
            .auth_headers
            .iter()
            .all(|h| h.starts_with("ACS3-HMAC-SHA256 Credential=LTAI5tMockAK")));
        assert!(guard.revoked.contains(&"sgr-stale".to_owned()));
        assert!(!guard.revoked.contains(&"sgr-ssh".to_owned()));
        assert!(!guard.revoked.contains(&"sgr-api".to_owned()));
        drop(guard);
        drop(creds);
        drop(server);
    }
}
