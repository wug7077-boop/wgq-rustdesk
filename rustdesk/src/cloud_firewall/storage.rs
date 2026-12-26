use hbb_common::{anyhow::anyhow, ResultType};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs,
    path::PathBuf,
};

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct StoredProfile {
    pub provider: String,
    pub access_key_id: String,
    pub access_key_secret: String,
    pub security_token: String,
    pub region_id: String,
    pub security_group_id: String,
    pub instance_id: String,
    pub target_ip: String,
    pub source_cidr: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
struct ProfilesFile {
    profiles: BTreeMap<String, StoredProfile>,
}

pub fn profiles_path() -> ResultType<PathBuf> {
    if let Ok(xdg) = std::env::var("XDG_CONFIG_HOME") {
        let t = xdg.trim();
        if !t.is_empty() {
            return Ok(PathBuf::from(t)
                .join("rustdesk")
                .join("cloud_firewall_profiles.json"));
        }
    }
    if let Ok(home) = std::env::var("HOME") {
        let t = home.trim();
        if !t.is_empty() {
            return Ok(PathBuf::from(t)
                .join(".config")
                .join("rustdesk")
                .join("cloud_firewall_profiles.json"));
        }
    }
    #[cfg(any(target_os = "android", target_os = "ios"))]
    {
        let p = hbb_common::config::Config::path("cloud_firewall_profiles.json");
        if !p.as_os_str().is_empty() && p.to_string_lossy() != "cloud_firewall_profiles.json" {
            return Ok(p);
        }
    }
    Err(anyhow!("Cannot determine user config directory (HOME / XDG_CONFIG_HOME not set)"))
}

pub fn mask_ak(ak: &str) -> String {
    let t = ak.trim();
    if t.is_empty() {
        return String::new();
    }
    let chars: Vec<char> = t.chars().collect();
    if chars.len() <= 8 {
        return "****".to_owned();
    }
    let prefix: String = chars[..4].iter().collect();
    let suffix: String = chars[chars.len() - 4..].iter().collect();
    format!("{prefix}****{suffix}")
}

fn load_all() -> ResultType<ProfilesFile> {
    let path = profiles_path()?;
    if !path.is_file() {
        return Ok(ProfilesFile::default());
    }
    let raw = fs::read_to_string(&path)?;
    if raw.trim().is_empty() {
        return Ok(ProfilesFile::default());
    }
    let parsed: ProfilesFile = serde_json::from_str(&raw)?;
    Ok(parsed)
}

fn write_all(file: &ProfilesFile) -> ResultType<()> {
    let path = profiles_path()?;
    let parent = path
        .parent()
        .ok_or_else(|| anyhow!("Invalid profile config path: {}", path.display()))?;
    fs::create_dir_all(parent)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }

    let tmp_path = parent.join(format!(
        ".cloud_firewall_profiles.json.tmp.{}",
        uuid::Uuid::new_v4()
    ));
    let body = serde_json::to_string_pretty(file)?;
    fs::write(&tmp_path, body)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))?;
    }
    fs::rename(&tmp_path, &path)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

pub fn load_profile(provider: &str) -> ResultType<Option<StoredProfile>> {
    let all = load_all()?;
    Ok(all.profiles.get(provider.trim()).cloned())
}

pub fn save_profile(mut profile: StoredProfile) -> ResultType<serde_json::Value> {
    let key = profile.provider.trim().to_ascii_lowercase();
    profile.provider = key.clone();
    profile.updated_at = chrono::Utc::now().to_rfc3339();
    if profile.source_cidr.trim().is_empty() {
        profile.source_cidr = "0.0.0.0/0".to_owned();
    }
    let mut all = load_all()?;
    if let Some(prev) = all.profiles.get(&key) {
        if profile.access_key_id.trim().is_empty() {
            profile.access_key_id = prev.access_key_id.clone();
        }
        if profile.access_key_secret.trim().is_empty() {
            profile.access_key_secret = prev.access_key_secret.clone();
        }
        if profile.security_token.trim().is_empty() && profile.access_key_secret == prev.access_key_secret {
            profile.security_token = prev.security_token.clone();
        }
    }
    all.profiles.insert(key.clone(), profile);
    write_all(&all)?;
    profile_summary(&key)
}

pub fn clear_profile(provider: &str) -> ResultType<bool> {
    let key = provider.trim().to_ascii_lowercase();
    let mut all = load_all()?;
    let existed = all.profiles.remove(&key).is_some();
    if existed {
        write_all(&all)?;
    }
    Ok(existed)
}

/// Strictly masked summary — NEVER returns access_key_secret or security_token.
pub fn profile_summary(provider: &str) -> ResultType<serde_json::Value> {
    let key = provider.trim().to_ascii_lowercase();
    let path = profiles_path()
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default();
    let opt = load_profile(&key)?;
    if let Some(p) = opt {
        let has_secret = !p.access_key_secret.trim().is_empty();
        Ok(serde_json::json!({
            "ok": true,
            "provider": key,
            "saved": true,
            "config_path": path,
            "access_key_id_masked": mask_ak(&p.access_key_id),
            "has_secret": has_secret,
            "has_security_token": !p.security_token.trim().is_empty(),
            "region_id": p.region_id,
            "security_group_id": p.security_group_id,
            "instance_id": p.instance_id,
            "target_ip": p.target_ip,
            "source_cidr": if p.source_cidr.trim().is_empty() { "0.0.0.0/0".to_owned() } else { p.source_cidr },
            "updated_at": p.updated_at,
        }))
    } else {
        Ok(serde_json::json!({
            "ok": true,
            "provider": key,
            "saved": false,
            "config_path": path,
            "access_key_id_masked": "",
            "has_secret": false,
            "has_security_token": false,
            "region_id": "",
            "security_group_id": "",
            "instance_id": "",
            "target_ip": "",
            "source_cidr": "0.0.0.0/0",
            "updated_at": "",
        }))
    }
}
