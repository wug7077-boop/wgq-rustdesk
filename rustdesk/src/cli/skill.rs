use hbb_common::{anyhow::anyhow, bail, config::LocalConfig, ResultType};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
    fs,
    path::{Path, PathBuf},
};

pub const SKILL_MD: &str = include_str!("../../res/skills/wgq-rustdesk/SKILL.md");
pub const CLI_REFERENCE_MD: &str =
    include_str!("../../res/skills/wgq-rustdesk/references/cli-reference.md");
pub const SKILL_NAME: &str = "wgq-rustdesk";

#[derive(Debug, Clone, Serialize)]
pub struct SkillTargetInfo {
    pub id: String,
    pub label: String,
    pub path: String,
    pub installed: bool,
    pub has_reference: bool,
}

fn home_dir() -> Option<PathBuf> {
    if let Ok(h) = std::env::var("HOME") {
        let trimmed = h.trim();
        if !trimmed.is_empty() {
            return Some(PathBuf::from(trimmed));
        }
    }
    hbb_common::config::Config::path("")
        .parent()
        .and_then(|p| p.parent())
        .map(|p| p.to_path_buf())
}

fn default_target_defs() -> Vec<(&'static str, &'static str, &'static str)> {
    vec![
        (
            "antigravity",
            "Antigravity",
            ".gemini/config/skills/wgq-rustdesk",
        ),
        ("claude", "Claude Code", ".claude/skills/wgq-rustdesk"),
        ("codex", "Codex CLI", ".codex/skills/wgq-rustdesk"),
        ("openclaw", "OpenClaw", ".openclaw/skills/wgq-rustdesk"),
    ]
}

pub fn get_skill_doc(kind: &str) -> &'static str {
    match kind.trim().to_ascii_lowercase().as_str() {
        "reference" | "cli-reference" | "ref" => CLI_REFERENCE_MD,
        _ => SKILL_MD,
    }
}

pub fn detect_bundled_skill_dir() -> String {
    let mut candidates = vec![PathBuf::from("/usr/share/rustdesk/skills/wgq-rustdesk")];
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("skills/wgq-rustdesk"));
            candidates.push(dir.join("../share/rustdesk/skills/wgq-rustdesk"));
        }
    }
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    candidates.push(manifest.join("res/skills/wgq-rustdesk"));
    for c in candidates {
        if c.join("SKILL.md").is_file() {
            return c.to_string_lossy().to_string();
        }
    }
    "/usr/share/rustdesk/skills/wgq-rustdesk".to_owned()
}

pub fn list_skill_targets() -> Vec<SkillTargetInfo> {
    let home = home_dir().unwrap_or_else(|| PathBuf::from("."));
    default_target_defs()
        .into_iter()
        .map(|(id, label, rel)| {
            let p = home.join(rel);
            SkillTargetInfo {
                id: id.to_owned(),
                label: label.to_owned(),
                installed: p.join("SKILL.md").is_file(),
                has_reference: p.join("references/cli-reference.md").is_file(),
                path: p.to_string_lossy().to_string(),
            }
        })
        .collect()
}

pub(crate) fn install_skill_to_dir(dir: &Path, force: bool) -> ResultType<PathBuf> {
    let skill_path = dir.join("SKILL.md");
    let ref_dir = dir.join("references");
    let ref_path = ref_dir.join("cli-reference.md");
    if !force && skill_path.exists() {
        // Still keep idempotent update behavior when overwrite/force requested,
        // otherwise return an explicit message if caller opts out.
        bail!(
            "Skill already exists at {} (pass --force to overwrite)",
            dir.display()
        );
    }
    fs::create_dir_all(&ref_dir)?;
    fs::write(&skill_path, SKILL_MD)?;
    fs::write(&ref_path, CLI_REFERENCE_MD)?;
    Ok(dir.to_path_buf())
}

pub(crate) fn uninstall_skill_from_dir(dir: &Path) -> ResultType<bool> {
    if !dir.exists() {
        return Ok(false);
    }
    let skill_path = dir.join("SKILL.md");
    let ref_path = dir.join("references/cli-reference.md");
    let ref_dir = dir.join("references");
    let mut removed_any = false;
    if skill_path.exists() {
        fs::remove_file(&skill_path)?;
        removed_any = true;
    }
    if ref_path.exists() {
        fs::remove_file(&ref_path)?;
        removed_any = true;
    }
    if ref_dir.is_dir() && ref_dir.read_dir().map(|mut d| d.next().is_none()).unwrap_or(false) {
        let _ = fs::remove_dir(&ref_dir);
    }
    if dir.is_dir() && dir.read_dir().map(|mut d| d.next().is_none()).unwrap_or(false) {
        let _ = fs::remove_dir(dir);
    }
    Ok(removed_any)
}

fn resolve_dirs(target: &str, custom_dir: &str) -> ResultType<Vec<PathBuf>> {
    let custom = custom_dir.trim();
    if !custom.is_empty() {
        return Ok(vec![PathBuf::from(custom)]);
    }
    let home = home_dir().ok_or_else(|| anyhow!("HOME directory is not set"))?;
    let defs = default_target_defs();
    let t = target.trim().to_ascii_lowercase();
    if t.is_empty() || t == "all" {
        return Ok(defs.into_iter().map(|(_, _, rel)| home.join(rel)).collect());
    }
    for (id, _, rel) in defs {
        if id == t {
            return Ok(vec![home.join(rel)]);
        }
    }
    bail!(
        "Unknown skill target '{}': expected antigravity, claude, codex, openclaw, or all",
        target
    );
}

pub fn install_skill(target: &str, custom_dir: &str) -> ResultType<Vec<String>> {
    install_skill_with_force(target, custom_dir, true)
}

pub fn install_skill_with_force(
    target: &str,
    custom_dir: &str,
    force: bool,
) -> ResultType<Vec<String>> {
    let dirs = resolve_dirs(target, custom_dir)?;
    let mut installed = Vec::new();
    for dir in dirs {
        let out = install_skill_to_dir(&dir, force)?;
        installed.push(out.to_string_lossy().to_string());
    }
    Ok(installed)
}

pub fn uninstall_skill(target: &str, custom_dir: &str) -> ResultType<Vec<String>> {
    let dirs = resolve_dirs(target, custom_dir)?;
    let mut removed = Vec::new();
    for dir in dirs {
        if uninstall_skill_from_dir(&dir)? {
            removed.push(dir.to_string_lossy().to_string());
        }
    }
    Ok(removed)
}

/// Returns live CLI & Skill integration status. Strictly zero keys or tokens.
pub fn get_cli_integration_info() -> Value {
    let alias_path = Path::new("/usr/bin/rustdesk-cli");
    let alias_available = alias_path.exists();
    let current_exe = std::env::current_exe()
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default();

    let access_token = LocalConfig::get_option("access_token");
    let username = LocalConfig::get_option("account_user");
    let is_admin = LocalConfig::get_option("account_is_admin") == "Y";
    let api_server = {
        let opts = crate::ipc::get_options();
        let s = opts.get("api-server").cloned().unwrap_or_default();
        if !s.trim().is_empty() {
            s
        } else {
            opts.get(base::config::keys::OPTION_ACCOUNT_SERVER)
                .cloned()
                .unwrap_or_default()
        }
    };
    let logged_in = !access_token.trim().is_empty() && !username.trim().is_empty();
    let device_id = crate::ipc::get_id();

    json!({
        "ok": true,
        "skill_name": SKILL_NAME,
        "cli_command": if alias_available { "rustdesk-cli" } else { "rustdesk cli" },
        "alias_path": "/usr/bin/rustdesk-cli",
        "alias_available": alias_available,
        "current_exe": current_exe,
        "bundled_skill_dir": detect_bundled_skill_dir(),
        "version": crate::VERSION,
        "device_id": device_id,
        "session": {
            "logged_in": logged_in,
            "username": if logged_in { username } else { String::new() },
            "is_admin": logged_in && is_admin,
            "server": api_server,
        },
        "targets": list_skill_targets(),
    })
}
