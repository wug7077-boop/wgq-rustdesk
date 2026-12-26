use super::{
    CloudFirewallProvider, DesiredPortRule, FirewallCredentials, FirewallRule,
    InspectFirewallResult, SecurityGroupSummary, MANAGED_DESC_PREFIX,
};
use hbb_common::{anyhow::anyhow, bail, ResultType};
use reqwest::blocking::Client;
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{collections::BTreeMap, time::Duration};

const ECS_API_VERSION: &str = "2014-05-26";
const EMPTY_SHA256: &str = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

pub struct AliyunEcsProvider;

/// RFC 2104 HMAC-SHA256 built directly on `sha2::Sha256` (zero extra crates).
pub(crate) fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    let mut k_block = [0u8; 64];
    if key.len() > 64 {
        let hashed = Sha256::digest(key);
        k_block[..32].copy_from_slice(&hashed);
    } else {
        k_block[..key.len()].copy_from_slice(key);
    }
    let mut ipad = [0x36u8; 64];
    let mut opad = [0x5cu8; 64];
    for i in 0..64 {
        ipad[i] ^= k_block[i];
        opad[i] ^= k_block[i];
    }
    let mut inner = Sha256::new();
    inner.update(&ipad);
    inner.update(data);
    let inner_digest = inner.finalize();

    let mut outer = Sha256::new();
    outer.update(&opad);
    outer.update(&inner_digest);
    let out = outer.finalize();
    let mut res = [0u8; 32];
    res.copy_from_slice(&out);
    res
}

pub(crate) fn sha256_hex(data: &[u8]) -> String {
    hex::encode(Sha256::digest(data))
}

/// RFC 3986 percent-encoding required by Alibaba Cloud ACS3-HMAC-SHA256.
pub(crate) fn rfc3986_encode(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for b in input.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push('%');
            out.push_str(&format!("{b:02X}"));
        }
    }
    out
}

pub(crate) fn canonical_query_string(params: &BTreeMap<String, String>) -> String {
    params
        .iter()
        .map(|(k, v)| format!("{}={}", rfc3986_encode(k), rfc3986_encode(v)))
        .collect::<Vec<_>>()
        .join("&")
}

#[derive(Debug, Clone)]
pub(crate) struct Acs3SignedHeaders {
    pub host: String,
    pub action: String,
    pub version: String,
    pub date_iso: String,
    pub nonce: String,
    pub content_sha256: String,
    pub security_token: Option<String>,
    pub authorization: String,
    pub canonical_request: String,
    pub string_to_sign: String,
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn build_acs3_headers(
    method: &str,
    host: &str,
    canonical_uri: &str,
    params: &BTreeMap<String, String>,
    body: &[u8],
    access_key_id: &str,
    access_key_secret: &str,
    security_token: &str,
    action: &str,
    version: &str,
    date_iso: &str,
    nonce: &str,
) -> Acs3SignedHeaders {
    let content_sha256 = if body.is_empty() {
        EMPTY_SHA256.to_owned()
    } else {
        sha256_hex(body)
    };
    let canonical_query = canonical_query_string(params);

    let mut hdrs: BTreeMap<String, String> = BTreeMap::new();
    hdrs.insert("host".to_owned(), host.trim().to_owned());
    hdrs.insert("x-acs-action".to_owned(), action.trim().to_owned());
    hdrs.insert(
        "x-acs-content-sha256".to_owned(),
        content_sha256.clone(),
    );
    hdrs.insert("x-acs-date".to_owned(), date_iso.trim().to_owned());
    let token_opt = if security_token.trim().is_empty() {
        None
    } else {
        let tok = security_token.trim().to_owned();
        hdrs.insert("x-acs-security-token".to_owned(), tok.clone());
        Some(tok)
    };
    hdrs.insert(
        "x-acs-signature-nonce".to_owned(),
        nonce.trim().to_owned(),
    );
    hdrs.insert("x-acs-version".to_owned(), version.trim().to_owned());

    let canonical_headers = hdrs
        .iter()
        .map(|(k, v)| format!("{k}:{v}\n"))
        .collect::<Vec<_>>()
        .join("");
    let signed_headers = hdrs.keys().cloned().collect::<Vec<_>>().join(";");

    let canonical_request = format!(
        "{}\n{}\n{}\n{}\n{}\n{}",
        method.to_ascii_uppercase(),
        canonical_uri,
        canonical_query,
        canonical_headers,
        signed_headers,
        content_sha256
    );
    let hashed_canonical_req = sha256_hex(canonical_request.as_bytes());
    let string_to_sign = format!("ACS3-HMAC-SHA256\n{hashed_canonical_req}");
    let sig = hex::encode(hmac_sha256(
        access_key_secret.trim().as_bytes(),
        string_to_sign.as_bytes(),
    ));
    let authorization = format!(
        "ACS3-HMAC-SHA256 Credential={},SignedHeaders={},Signature={}",
        access_key_id.trim(),
        signed_headers,
        sig
    );

    Acs3SignedHeaders {
        host: host.trim().to_owned(),
        action: action.trim().to_owned(),
        version: version.trim().to_owned(),
        date_iso: date_iso.trim().to_owned(),
        nonce: nonce.trim().to_owned(),
        content_sha256,
        security_token: token_opt,
        authorization,
        canonical_request,
        string_to_sign,
    }
}

fn validate_creds(creds: &FirewallCredentials) -> ResultType<()> {
    if creds.access_key_id.trim().is_empty() {
        bail!("Aliyun AccessKey ID is required");
    }
    if creds.access_key_secret.trim().is_empty() {
        bail!("Aliyun AccessKey Secret is required");
    }
    if creds.region_id.trim().is_empty() {
        bail!("Aliyun RegionId is required (e.g. cn-hangzhou)");
    }
    Ok(())
}

fn resolve_base_url(creds: &FirewallCredentials) -> ResultType<(String, String)> {
    let ov = creds.endpoint_override.trim();
    if !ov.is_empty() {
        let base = ov.trim_end_matches('/').to_owned();
        let parsed = url::Url::parse(&base)
            .map_err(|e| anyhow!("Invalid endpoint_override '{}': {}", base, e))?;
        let host = match parsed.port() {
            Some(p) => format!("{}:{}", parsed.host_str().unwrap_or(""), p),
            None => parsed.host_str().unwrap_or("").to_owned(),
        };
        return Ok((base, host));
    }
    let host = format!("ecs.{}.aliyuncs.com", creds.region_id.trim());
    Ok((format!("https://{host}"), host))
}

fn call_ecs_api(
    creds: &FirewallCredentials,
    action: &str,
    params: &BTreeMap<String, String>,
) -> ResultType<Value> {
    validate_creds(creds)?;
    let (base_url, host) = resolve_base_url(creds)?;
    let query = canonical_query_string(params);
    let url = if query.is_empty() {
        format!("{base_url}/")
    } else {
        format!("{base_url}/?{query}")
    };

    let date_iso = chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string();
    let nonce = uuid::Uuid::new_v4().to_string();
    let signed = build_acs3_headers(
        "POST",
        &host,
        "/",
        params,
        &[],
        &creds.access_key_id,
        &creds.access_key_secret,
        &creds.security_token,
        action,
        ECS_API_VERSION,
        &date_iso,
        &nonce,
    );

    let client = Client::builder()
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(|e| anyhow!("Failed to create HTTP client: {}", e))?;

    let mut req = client
        .post(&url)
        .header("Host", &signed.host)
        .header("x-acs-action", &signed.action)
        .header("x-acs-version", &signed.version)
        .header("x-acs-date", &signed.date_iso)
        .header("x-acs-signature-nonce", &signed.nonce)
        .header("x-acs-content-sha256", &signed.content_sha256)
        .header("Authorization", &signed.authorization);
    if let Some(tok) = &signed.security_token {
        req = req.header("x-acs-security-token", tok);
    }

    let resp = req
        .send()
        .map_err(|e| anyhow!("Aliyun ECS API {action} request failed: {e}"))?;
    let status = resp.status();
    let text = resp
        .text()
        .map_err(|e| anyhow!("Failed reading Aliyun ECS response: {e}"))?;
    let json: Value = serde_json::from_str(&text).unwrap_or_else(|_| {
        serde_json::json!({ "Message": text.trim() })
    });

    if !status.is_success() {
        let code = json.get("Code").and_then(|v| v.as_str()).unwrap_or("");
        let msg = json
            .get("Message")
            .and_then(|v| v.as_str())
            .unwrap_or("Unknown Aliyun API error");
        if code.is_empty() {
            bail!("Aliyun ECS {action} HTTP {}: {}", status.as_u16(), msg);
        } else {
            bail!(
                "Aliyun ECS {action} failed ({code}, HTTP {}): {}",
                status.as_u16(),
                msg
            );
        }
    }
    if let Some(code) = json.get("Code").and_then(|v| v.as_str()) {
        if !code.is_empty() {
            let msg = json
                .get("Message")
                .and_then(|v| v.as_str())
                .unwrap_or("API error");
            bail!("Aliyun ECS {action} failed ({code}): {msg}");
        }
    }
    Ok(json)
}

fn describe_security_groups(creds: &FirewallCredentials) -> ResultType<Vec<SecurityGroupSummary>> {
    let mut params = BTreeMap::new();
    params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
    params.insert("PageSize".to_owned(), "50".to_owned());
    let resp = call_ecs_api(creds, "DescribeSecurityGroups", &params)?;
    let arr = resp
        .pointer("/SecurityGroups/SecurityGroup")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    Ok(arr
        .into_iter()
        .map(|g| SecurityGroupSummary {
            security_group_id: g
                .get("SecurityGroupId")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_owned(),
            name: g
                .get("SecurityGroupName")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_owned(),
            description: g
                .get("Description")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_owned(),
            vpc_id: g
                .get("VpcId")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_owned(),
        })
        .collect())
}

fn first_instance_sg(resp: &Value) -> Option<(String, String)> {
    let inst = resp
        .pointer("/Instances/Instance")
        .and_then(|v| v.as_array())?
        .first()?;
    let inst_id = inst
        .get("InstanceId")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_owned();
    let sg_id = inst
        .pointer("/SecurityGroupIds/SecurityGroupId")
        .and_then(|v| v.as_array())
        .and_then(|a| a.first())
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_owned();
    if sg_id.is_empty() {
        None
    } else {
        Some((inst_id, sg_id))
    }
}

fn resolve_sg_via_describe_instances(
    creds: &FirewallCredentials,
) -> ResultType<Option<(String, String)>> {
    let inst_id = creds.instance_id.trim();
    if !inst_id.is_empty() {
        let mut params = BTreeMap::new();
        params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
        params.insert(
            "InstanceIds".to_owned(),
            serde_json::to_string(&vec![inst_id])?,
        );
        let resp = call_ecs_api(creds, "DescribeInstances", &params)?;
        if let Some(found) = first_instance_sg(&resp) {
            return Ok(Some(found));
        }
    }

    let ip = creds.target_ip.trim();
    if !ip.is_empty() {
        // 1. PublicIpAddresses lookup
        let mut params = BTreeMap::new();
        params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
        params.insert(
            "PublicIpAddresses".to_owned(),
            serde_json::to_string(&vec![ip])?,
        );
        let resp = call_ecs_api(creds, "DescribeInstances", &params)?;
        if let Some(found) = first_instance_sg(&resp) {
            return Ok(Some(found));
        }

        // 2. Fallback to EipAddresses lookup
        let mut eip_params = BTreeMap::new();
        eip_params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
        eip_params.insert(
            "EipAddresses".to_owned(),
            serde_json::to_string(&vec![ip])?,
        );
        let resp2 = call_ecs_api(creds, "DescribeInstances", &eip_params)?;
        if let Some(found) = first_instance_sg(&resp2) {
            return Ok(Some(found));
        }
    }
    Ok(None)
}

fn describe_ingress_rules(
    creds: &FirewallCredentials,
    sg_id: &str,
) -> ResultType<Vec<FirewallRule>> {
    let mut params = BTreeMap::new();
    params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
    params.insert("SecurityGroupId".to_owned(), sg_id.to_owned());
    params.insert("Direction".to_owned(), "ingress".to_owned());
    let resp = call_ecs_api(creds, "DescribeSecurityGroupAttribute", &params)?;
    let arr = resp
        .pointer("/Permissions/Permission")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();
    Ok(arr
        .into_iter()
        .map(|p| {
            let desc = p
                .get("Description")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_owned();
            let rule_id = p
                .get("SecurityGroupRuleId")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(|s| s.to_owned());
            FirewallRule {
                rule_id,
                protocol: p
                    .get("IpProtocol")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_ascii_lowercase(),
                port_range: p
                    .get("PortRange")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_owned(),
                source_cidr: p
                    .get("SourceCidrIp")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_owned(),
                policy: p
                    .get("Policy")
                    .and_then(|v| v.as_str())
                    .unwrap_or("Accept")
                    .to_owned(),
                priority: p
                    .get("Priority")
                    .map(|v| match v {
                        Value::String(s) => s.clone(),
                        other => other.to_string(),
                    })
                    .unwrap_or_else(|| "1".to_owned()),
                managed: desc.starts_with(MANAGED_DESC_PREFIX),
                description: desc,
            }
        })
        .collect())
}

impl CloudFirewallProvider for AliyunEcsProvider {
    fn id(&self) -> &'static str {
        "aliyun"
    }

    fn display_name(&self) -> &'static str {
        "阿里云 ECS 安全组"
    }

    fn inspect(&self, creds: &FirewallCredentials) -> ResultType<InspectFirewallResult> {
        validate_creds(creds)?;
        let security_groups = describe_security_groups(creds).unwrap_or_default();

        let mut resolved_sg = creds.security_group_id.trim().to_owned();
        let mut resolved_instance = creds.instance_id.trim().to_owned();

        if resolved_sg.is_empty()
            && (!creds.instance_id.trim().is_empty() || !creds.target_ip.trim().is_empty())
        {
            if let Some((inst_id, sg_id)) = resolve_sg_via_describe_instances(creds)? {
                resolved_instance = inst_id;
                resolved_sg = sg_id;
            }
        }

        let rules = if !resolved_sg.is_empty() {
            describe_ingress_rules(creds, &resolved_sg)?
        } else {
            Vec::new()
        };
        let managed_rule_count = rules.iter().filter(|r| r.managed).count();

        Ok(InspectFirewallResult {
            provider: self.id().to_owned(),
            region_id: creds.region_id.trim().to_owned(),
            resolved_security_group_id: resolved_sg,
            resolved_instance_id: resolved_instance,
            security_groups,
            rules,
            managed_rule_count,
        })
    }

    fn authorize_rule(
        &self,
        creds: &FirewallCredentials,
        sg_id: &str,
        rule: &DesiredPortRule,
    ) -> ResultType<()> {
        let mut params = BTreeMap::new();
        params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
        params.insert("SecurityGroupId".to_owned(), sg_id.to_owned());
        params.insert("IpProtocol".to_owned(), rule.protocol.to_ascii_lowercase());
        params.insert(
            "PortRange".to_owned(),
            format!("{}/{}", rule.port, rule.port),
        );
        params.insert("SourceCidrIp".to_owned(), rule.source_cidr.clone());
        params.insert("Policy".to_owned(), "accept".to_owned());
        params.insert("Priority".to_owned(), "1".to_owned());
        params.insert("Description".to_owned(), rule.description.clone());
        let _ = call_ecs_api(creds, "AuthorizeSecurityGroup", &params)?;
        Ok(())
    }

    fn revoke_rule(
        &self,
        creds: &FirewallCredentials,
        sg_id: &str,
        rule: &FirewallRule,
    ) -> ResultType<()> {
        let mut params = BTreeMap::new();
        params.insert("RegionId".to_owned(), creds.region_id.trim().to_owned());
        params.insert("SecurityGroupId".to_owned(), sg_id.to_owned());
        if let Some(rid) = rule.rule_id.as_deref().filter(|s| !s.trim().is_empty()) {
            params.insert("SecurityGroupRuleId.1".to_owned(), rid.to_owned());
        } else {
            params.insert("IpProtocol".to_owned(), rule.protocol.to_ascii_lowercase());
            params.insert("PortRange".to_owned(), rule.port_range.clone());
            params.insert("SourceCidrIp".to_owned(), rule.source_cidr.clone());
            params.insert("Policy".to_owned(), rule.policy.to_ascii_lowercase());
        }
        let _ = call_ecs_api(creds, "RevokeSecurityGroup", &params)?;
        Ok(())
    }
}
