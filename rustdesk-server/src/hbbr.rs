use clap::App;
mod common;
mod relay_server;
use flexi_logger::*;
use hbb_common::{config::RELAY_PORT, ResultType};
use hbbs::config::ServerConfig;
use relay_server::*;
use std::path::{Path, PathBuf};
mod version;

fn main() -> ResultType<()> {
    let _logger = Logger::try_with_env_or_str("info")?
        .log_to_stdout()
        .format(opt_format)
        .write_mode(WriteMode::Async)
        .start()?;
    let args = format!(
        "--config-toml=[FILE] +takes_value 'Sets path to server.toml configuration'
        -p, --port=[NUMBER(default={RELAY_PORT})] 'Sets the listening port'
        -k, --key=[KEY] 'Only allow the client with the same key'
        ",
    );
    let matches = App::new("hbbr")
        .version(version::VERSION)
        .author("Purslane Ltd. <info@rustdesk.com>")
        .about("RustDesk Relay Server")
        .args_from_usage(&args)
        .get_matches();
    if let Ok(v) = ini::Ini::load_from_file(".env") {
        if let Some(section) = v.section(None::<String>) {
            section.iter().for_each(|(k, v)| std::env::set_var(k, v));
        }
    }
    let config_toml = matches.value_of("config-toml").map(PathBuf::from);
    let work_dir = config_toml
        .as_deref()
        .and_then(|p| p.parent())
        .filter(|p| !p.as_os_str().is_empty())
        .map(Path::to_path_buf)
        .unwrap_or_else(|| PathBuf::from("."));
    let config_path = ServerConfig::resolve_path(&work_dir, config_toml.as_deref());

    if config_path.exists() {
        let cfg = ServerConfig::load_or_default(&config_path)?;
        let default_key = std::env::var("KEY").unwrap_or_else(|_| "-".to_owned());
        let key = matches.value_of("key").unwrap_or(&default_key);
        start_with_config_blocking(
            cfg.network.relay_port,
            cfg.network.relay_ws_port,
            cfg.network.extra_relay_ports.clone(),
            key,
            &work_dir,
            Some(cfg.relay_policy),
        )?;
        return Ok(());
    }

    let mut port = RELAY_PORT;
    if let Ok(v) = std::env::var("PORT") {
        let v: i32 = v.parse().unwrap_or_default();
        if v > 0 {
            port = v + 1;
        }
    }
    let port_val: u16 = matches
        .value_of("port")
        .unwrap_or(&port.to_string())
        .parse()?;
    let default_key = std::env::var("KEY").unwrap_or_default();
    let key = matches.value_of("key").unwrap_or(&default_key);
    start_with_config_blocking(
        port_val,
        port_val + 2,
        Vec::new(),
        key,
        &work_dir,
        None,
    )?;
    Ok(())
}
