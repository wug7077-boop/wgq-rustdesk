use crate::{
    client::{Data, FileManager, Interface},
    ui_session_interface::{io_loop, InvokeUiSession, Session},
};
use base::{
    fs::JobType,
    message_proto::{
        terminal_response, CursorData, CursorPosition, DisplayInfo, FileEntry, PeerInfo,
        SwitchDisplay, TerminalResponse, WindowsSession,
    },
};
use hbb_common::{
    anyhow::anyhow,
    bail,
    base64::{engine::general_purpose::STANDARD as BASE64, Engine as _},
    compress,
    rendezvous_proto::ConnType,
    ResultType,
};
use serde::Serialize;
use serde_json::{json, Value};
#[cfg(all(feature = "vram", feature = "flutter"))]
use std::ffi::c_void;
use std::{
    path::Path,
    sync::{
        mpsc::{self, Receiver, RecvTimeoutError, Sender},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};

#[derive(Debug)]
enum CliSessionEvent {
    Connected(ConnType),
    Error(String),
    Closed,
    TerminalOpened {
        success: bool,
        message: String,
    },
    TerminalData(Vec<u8>),
    TerminalClosed {
        exit_code: i32,
    },
    TerminalError(String),
    FolderFiles {
        id: i32,
        path: String,
        entries: Vec<FileEntry>,
        is_local: bool,
        only_count: bool,
    },
    JobDone {
        id: i32,
        file_num: i32,
    },
    JobError {
        id: i32,
        err: String,
        file_num: i32,
    },
    OverrideConfirm {
        id: i32,
        file_num: i32,
        is_upload: bool,
    },
}

#[derive(Clone, Default)]
pub struct CliUiSession {
    tx: Arc<Mutex<Option<Sender<CliSessionEvent>>>>,
}

impl CliUiSession {
    fn new(tx: Sender<CliSessionEvent>) -> Self {
        Self {
            tx: Arc::new(Mutex::new(Some(tx))),
        }
    }

    fn emit(&self, ev: CliSessionEvent) {
        if let Ok(guard) = self.tx.lock() {
            if let Some(tx) = guard.as_ref() {
                let _ = tx.send(ev);
            }
        }
    }
}

impl InvokeUiSession for CliUiSession {
    fn set_cursor_data(&self, _cd: CursorData) {}
    fn set_cursor_id(&self, _id: String) {}
    fn set_cursor_position(&self, _cp: CursorPosition) {}
    fn set_display(
        &self,
        _x: i32,
        _y: i32,
        _w: i32,
        _h: i32,
        _cursor_embedded: bool,
        _scale: f64,
    ) {
    }
    fn switch_display(&self, _display: &SwitchDisplay) {}
    fn set_peer_info(&self, _peer_info: &PeerInfo) {}
    fn set_displays(&self, _displays: &Vec<DisplayInfo>) {}
    fn set_platform_additions(&self, _data: &str) {}
    fn on_connected(&self, conn_type: ConnType) {
        self.emit(CliSessionEvent::Connected(conn_type));
    }
    fn update_privacy_mode(&self) {}
    fn set_permission(&self, _name: &str, _value: bool) {}
    fn close_success(&self) {
        self.emit(CliSessionEvent::Closed);
    }
    fn update_quality_status(&self, _qs: crate::client::QualityStatus) {}
    fn set_connection_type(
        &self,
        _is_secured: bool,
        _direct: bool,
        _stream_type: &str,
        _bypass_tun: bool,
    ) {
    }
    fn set_fingerprint(&self, _fingerprint: String) {}
    fn job_error(&self, id: i32, err: String, file_num: i32) {
        self.emit(CliSessionEvent::JobError { id, err, file_num });
    }
    fn job_done(&self, id: i32, file_num: i32) {
        self.emit(CliSessionEvent::JobDone { id, file_num });
    }
    fn clear_all_jobs(&self) {}
    fn new_message(&self, _msg: String) {}
    fn update_transfer_list(&self) {}
    fn load_last_job(&self, _cnt: i32, _job_json: &str, _auto_start: bool) {}
    fn update_folder_files(
        &self,
        id: i32,
        entries: &Vec<FileEntry>,
        path: String,
        is_local: bool,
        only_count: bool,
    ) {
        self.emit(CliSessionEvent::FolderFiles {
            id,
            path,
            entries: entries.clone(),
            is_local,
            only_count,
        });
    }
    fn confirm_delete_files(&self, _id: i32, _i: i32, _name: String) {}
    fn override_file_confirm(
        &self,
        id: i32,
        file_num: i32,
        _to: String,
        is_upload: bool,
        _is_identical: bool,
    ) {
        self.emit(CliSessionEvent::OverrideConfirm {
            id,
            file_num,
            is_upload,
        });
    }
    fn update_block_input_state(&self, _on: bool) {}
    fn job_progress(&self, _id: i32, _file_num: i32, _speed: f64, _finished_size: f64) {}
    fn adapt_size(&self) {}
    fn on_rgba(&self, _display: usize, _rgba: &mut scrap::ImageRgb) {}
    fn msgbox(&self, msgtype: &str, title: &str, text: &str, _link: &str, _retry: bool) {
        if msgtype == "error" || msgtype == "custom-error" {
            let msg = if title.trim().is_empty() {
                text.to_owned()
            } else if text.trim().is_empty() {
                title.to_owned()
            } else {
                format!("{title}: {text}")
            };
            self.emit(CliSessionEvent::Error(msg));
        }
    }
    #[cfg(any(target_os = "android", target_os = "ios"))]
    fn clipboard(&self, _content: String) {}
    fn cancel_msgbox(&self, _tag: &str) {}
    fn switch_back(&self, _id: &str) {}
    fn portable_service_running(&self, _running: bool) {}
    fn on_voice_call_started(&self) {}
    fn on_voice_call_closed(&self, _reason: &str) {}
    fn on_voice_call_waiting(&self) {}
    fn on_voice_call_incoming(&self) {}
    fn get_rgba(&self, _display: usize) -> *const u8 {
        std::ptr::null()
    }
    fn next_rgba(&self, _display: usize) {}
    #[cfg(all(feature = "vram", feature = "flutter"))]
    fn on_texture(&self, _display: usize, _texture: *mut c_void) {}
    fn set_multiple_windows_session(&self, _sessions: Vec<WindowsSession>) {}
    fn set_current_display(&self, _disp_idx: i32) {}
    #[cfg(feature = "flutter")]
    fn is_multi_ui_session(&self) -> bool {
        false
    }
    fn update_record_status(&self, _start: bool) {}
    fn printer_request(&self, _id: i32, _path: String) {}
    fn handle_screenshot_resp(&self, _sid: String, _msg: String) {}
    fn handle_terminal_response(&self, response: TerminalResponse) {
        match response.union {
            Some(terminal_response::Union::Opened(opened)) => {
                self.emit(CliSessionEvent::TerminalOpened {
                    success: opened.success,
                    message: opened.message,
                });
            }
            Some(terminal_response::Union::Data(data)) => {
                let bytes = if data.compressed {
                    compress::decompress(&data.data)
                } else {
                    data.data.to_vec()
                };
                self.emit(CliSessionEvent::TerminalData(bytes));
            }
            Some(terminal_response::Union::Closed(closed)) => {
                self.emit(CliSessionEvent::TerminalClosed {
                    exit_code: closed.exit_code,
                });
            }
            Some(terminal_response::Union::Error(err)) => {
                self.emit(CliSessionEvent::TerminalError(err.message));
            }
            _ => {}
        }
    }
}

struct HeadlessSessionGuard {
    session: Session<CliUiSession>,
    handle: Option<std::thread::JoinHandle<()>>,
}

impl Drop for HeadlessSessionGuard {
    fn drop(&mut self) {
        self.session.send(Data::Close);
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

fn start_headless_session(
    device_id: &str,
    conn_type: ConnType,
    force_relay: bool,
    ephemeral_terminal: bool,
    connect_timeout_secs: u64,
) -> ResultType<(HeadlessSessionGuard, Receiver<CliSessionEvent>)> {
    let (tx, rx) = mpsc::channel();
    let session = Session {
        ui_handler: CliUiSession::new(tx),
        server_keyboard_enabled: Arc::new(std::sync::RwLock::new(true)),
        server_file_transfer_enabled: Arc::new(std::sync::RwLock::new(true)),
        server_clipboard_enabled: Arc::new(std::sync::RwLock::new(true)),
        ..Default::default()
    };

    {
        let mut lc = session.lc.write().unwrap();
        lc.initialize(
            device_id.to_owned(),
            conn_type,
            None,
            force_relay,
            None,
            None,
            None,
            "",
        );
        if ephemeral_terminal {
            lc.ephemeral_terminal_service_id = Some(format!("cli-{}", uuid::Uuid::new_v4()));
        }
    }

    let io_session = session.clone();
    let handle = std::thread::spawn(move || {
        let round = io_session
            .connection_round_state
            .lock()
            .unwrap()
            .new_round();
        io_loop(io_session, round);
    });

    let guard = HeadlessSessionGuard {
        session,
        handle: Some(handle),
    };

    let deadline = Instant::now() + Duration::from_secs(connect_timeout_secs.max(5));
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out connecting to device {}", device_id))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::Connected(_)) => return Ok((guard, rx)),
            Ok(CliSessionEvent::Error(err)) => bail!("Connection failed: {}", err),
            Ok(CliSessionEvent::Closed) => bail!("Connection closed before ready"),
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                bail!("Timed out connecting to device {}", device_id)
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("Connection event channel closed unexpectedly")
            }
        }
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct ExecResult {
    pub device_id: String,
    pub exit_code: i32,
    pub output: String,
}

fn posix_shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\"'\"'"))
}

pub(crate) fn extract_exec_output(
    raw_stream: &str,
    tok: &str,
    normalize_crlf: bool,
) -> Option<(String, i32)> {
    let begin_marker = format!("__RD_BEGIN_{tok}__");
    let end_prefix = format!("__RD_END_{tok}:");

    let begin_pos = raw_stream.find(&begin_marker)?;
    let after_begin_idx = begin_pos + begin_marker.len();
    let after_begin = &raw_stream[after_begin_idx..];

    let end_rel = after_begin.find(&end_prefix)?;
    let exit_start = end_rel + end_prefix.len();
    let after_exit_start = &after_begin[exit_start..];
    let end_suffix_rel = after_exit_start.find("__")?;
    let exit_str = after_exit_start[..end_suffix_rel].trim();
    let exit_code = exit_str.parse::<i32>().ok()?;

    let mut body = &after_begin[..end_rel];
    // Strip the single newline emitted right after begin marker
    if let Some(stripped) = body.strip_prefix("\r\n") {
        body = stripped;
    } else if let Some(stripped) = body.strip_prefix('\n') {
        body = stripped;
    }
    // Strip the single newline emitted right before end marker
    if let Some(stripped) = body.strip_suffix("\r\n") {
        body = stripped;
    } else if let Some(stripped) = body.strip_suffix('\n') {
        body = stripped;
    }

    let output = if normalize_crlf {
        body.replace("\r\n", "\n")
    } else {
        body.to_owned()
    };
    Some((output, exit_code))
}

pub fn remote_exec(
    device_id: &str,
    command: &str,
    cwd: Option<&str>,
    timeout_secs: u64,
    force_relay: bool,
    raw: bool,
) -> ResultType<ExecResult> {
    if command.trim().is_empty() {
        bail!("Command cannot be empty");
    }
    let (guard, rx) =
        start_headless_session(device_id, ConnType::TERMINAL, force_relay, true, 20)?;
    guard.session.open_terminal(1, 40, 200);

    let deadline = Instant::now() + Duration::from_secs(timeout_secs.max(1));
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out waiting for remote terminal to open"))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::TerminalOpened { success, message }) => {
                if !success {
                    bail!("Failed to open remote terminal: {}", message);
                }
                break;
            }
            Ok(CliSessionEvent::TerminalError(err)) => {
                bail!("Remote terminal error: {}", err);
            }
            Ok(CliSessionEvent::Error(err)) => {
                bail!("Remote session error: {}", err);
            }
            Ok(CliSessionEvent::Closed) => {
                bail!("Remote session closed before terminal opened");
            }
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                bail!("Timed out waiting for remote terminal to open")
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("Terminal channel disconnected before open")
            }
        }
    }

    // Slight settle so shell prompt starts cleanly before injecting wrapper
    std::thread::sleep(Duration::from_millis(150));

    let mut script = String::new();
    if let Some(dir) = cwd {
        if !dir.trim().is_empty() {
            script.push_str(&format!("cd {} || exit 1\n", posix_shell_quote(dir)));
        }
    }
    script.push_str(command);
    if !script.ends_with('\n') {
        script.push('\n');
    }

    let b64 = BASE64.encode(script.as_bytes());
    let tok_full = uuid::Uuid::new_v4().simple().to_string();
    let tok = &tok_full[..16];

    // Split marker literals so PTY echo of the command line never matches markers.
    let wrapper = format!(
        " printf '__RD_BEG''IN_{tok}__\\n'; printf '%s' '{b64}' | base64 -d | sh; __rd_rc=$?; printf '\\n__RD_E''ND_{tok}:%d__\\n' \"$__rd_rc\"\n"
    );
    guard.session.send_terminal_input(1, wrapper);

    let mut captured: Vec<u8> = Vec::new();
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out waiting for remote command after {}s", timeout_secs))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::TerminalData(chunk)) => {
                captured.extend_from_slice(&chunk);
                let text = String::from_utf8_lossy(&captured);
                if let Some((output, exit_code)) = extract_exec_output(&text, tok, !raw) {
                    guard.session.close_terminal(1);
                    return Ok(ExecResult {
                        device_id: device_id.to_owned(),
                        exit_code,
                        output,
                    });
                }
            }
            Ok(CliSessionEvent::TerminalClosed { exit_code }) => {
                let text = String::from_utf8_lossy(&captured);
                if let Some((output, rc)) = extract_exec_output(&text, tok, !raw) {
                    return Ok(ExecResult {
                        device_id: device_id.to_owned(),
                        exit_code: rc,
                        output,
                    });
                }
                return Ok(ExecResult {
                    device_id: device_id.to_owned(),
                    exit_code,
                    output: if !raw {
                        text.replace("\r\n", "\n")
                    } else {
                        text.into_owned()
                    },
                });
            }
            Ok(CliSessionEvent::TerminalError(err)) => {
                guard.session.close_terminal(1);
                bail!("Remote terminal error: {}", err);
            }
            Ok(CliSessionEvent::Error(err)) => {
                bail!("Remote session error: {}", err);
            }
            Ok(CliSessionEvent::Closed) => {
                let text = String::from_utf8_lossy(&captured);
                if let Some((output, rc)) = extract_exec_output(&text, tok, !raw) {
                    return Ok(ExecResult {
                        device_id: device_id.to_owned(),
                        exit_code: rc,
                        output,
                    });
                }
                bail!("Remote session closed before command completed");
            }
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                guard.session.close_terminal(1);
                bail!(
                    "Timed out waiting for remote command after {}s",
                    timeout_secs
                );
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("Terminal channel disconnected before command completed");
            }
        }
    }
}

fn entry_type_label(t: i32) -> &'static str {
    match t {
        1 => "file",
        2 => "dir",
        3 => "dir_link",
        4 => "file_link",
        5 => "dir_drive",
        _ => "unknown",
    }
}

pub fn remote_ls(
    device_id: &str,
    remote_path: &str,
    include_hidden: bool,
    timeout_secs: u64,
    force_relay: bool,
) -> ResultType<Value> {
    let path = if remote_path.trim().is_empty() {
        "/"
    } else {
        remote_path.trim()
    };
    let (guard, rx) =
        start_headless_session(device_id, ConnType::FILE_TRANSFER, force_relay, false, 20)?;
    guard
        .session
        .read_remote_dir(path.to_owned(), include_hidden);

    let deadline = Instant::now() + Duration::from_secs(timeout_secs.max(5));
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out listing remote directory {}", path))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::FolderFiles {
                path: resp_path,
                entries,
                is_local,
                only_count,
                ..
            }) if !is_local && !only_count => {
                let list: Vec<Value> = entries
                    .into_iter()
                    .map(|e| {
                        json!({
                            "name": e.name,
                            "entry_type": entry_type_label(e.entry_type.value()),
                            "size": e.size,
                            "modified_time": e.modified_time,
                            "is_hidden": e.is_hidden,
                        })
                    })
                    .collect();
                return Ok(json!({
                    "ok": true,
                    "device_id": device_id,
                    "path": if resp_path.is_empty() { path.to_owned() } else { resp_path },
                    "entries": list,
                }));
            }
            Ok(CliSessionEvent::JobError { err, .. }) => {
                bail!("Failed to list {}: {}", path, err);
            }
            Ok(CliSessionEvent::Error(err)) => {
                bail!("Remote session error: {}", err);
            }
            Ok(CliSessionEvent::Closed) => {
                bail!("Remote session closed while listing {}", path);
            }
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                bail!("Timed out listing remote directory {}", path);
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("File session disconnected unexpectedly");
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum CpDirection {
    Upload {
        local_src: String,
        target: String,
        remote_dst: String,
    },
    Download {
        target: String,
        remote_src: String,
        local_dst: String,
    },
}

fn split_remote_spec(spec: &str) -> Option<(&str, &str)> {
    // Reject obvious Windows drive-like paths such as C:\...
    let idx = spec.find(':')?;
    if idx <= 1 {
        return None;
    }
    let (host, path) = spec.split_at(idx);
    if host.contains('/') || host.contains('\\') {
        return None;
    }
    let remote = &path[1..];
    if remote.is_empty() {
        return None;
    }
    Some((host, remote))
}

fn basename(path: &str) -> &str {
    let trimmed = path.trim_end_matches(|c| c == '/' || c == '\\');
    trimmed
        .rsplit(|c| c == '/' || c == '\\')
        .next()
        .unwrap_or(trimmed)
}

pub(crate) fn parse_cp_spec(src: &str, dst: &str) -> ResultType<CpDirection> {
    let src_remote = split_remote_spec(src);
    let dst_remote = split_remote_spec(dst);
    match (src_remote, dst_remote) {
        (None, Some((target, remote_dst_raw))) => {
            let mut remote_dst = remote_dst_raw.to_owned();
            if remote_dst.ends_with('/') {
                remote_dst.push_str(basename(src));
            }
            Ok(CpDirection::Upload {
                local_src: src.to_owned(),
                target: target.to_owned(),
                remote_dst,
            })
        }
        (Some((target, remote_src)), None) => {
            let mut local_dst = dst.to_owned();
            let dst_path = Path::new(dst);
            if local_dst.ends_with('/') || dst_path.is_dir() {
                let name = basename(remote_src);
                local_dst = dst_path.join(name).to_string_lossy().to_string();
            }
            Ok(CpDirection::Download {
                target: target.to_owned(),
                remote_src: remote_src.to_owned(),
                local_dst,
            })
        }
        (Some(_), Some(_)) => {
            bail!("Remote-to-remote copy is not supported; one side must be a local path");
        }
        (None, None) => {
            bail!("One side of cp must be remote (<device>:<path>)");
        }
    }
}

pub fn remote_cp(
    src: &str,
    dst: &str,
    overwrite: bool,
    include_hidden: bool,
    timeout_secs: u64,
    force_relay: bool,
    resolve_target: &dyn Fn(&str) -> ResultType<String>,
) -> ResultType<Value> {
    let spec = parse_cp_spec(src, dst)?;
    let (direction_label, device_id, from_path, to_path, is_remote) = match spec {
        CpDirection::Upload {
            local_src,
            target,
            remote_dst,
        } => {
            if !Path::new(&local_src).exists() {
                bail!("Local source path does not exist: {}", local_src);
            }
            let dev_id = resolve_target(&target)?;
            ("upload", dev_id, local_src, remote_dst, false)
        }
        CpDirection::Download {
            target,
            remote_src,
            local_dst,
        } => {
            let dev_id = resolve_target(&target)?;
            if let Some(parent) = Path::new(&local_dst).parent() {
                if !parent.as_os_str().is_empty() {
                    std::fs::create_dir_all(parent)?;
                }
            }
            ("download", dev_id, remote_src, local_dst, true)
        }
    };

    let job_id = 1001;
    let (guard, rx) =
        start_headless_session(&device_id, ConnType::FILE_TRANSFER, force_relay, false, 20)?;
    guard.session.send_files(
        job_id,
        JobType::Generic as i32,
        from_path.clone(),
        to_path.clone(),
        0,
        include_hidden,
        is_remote,
    );

    let deadline = Instant::now() + Duration::from_secs(timeout_secs.max(10));
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out transferring files after {}s", timeout_secs))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::OverrideConfirm {
                id,
                file_num,
                is_upload,
            }) => {
                guard
                    .session
                    .set_confirm_override_file(id, file_num, overwrite, true, is_upload);
            }
            Ok(CliSessionEvent::JobDone { id, .. }) if id == job_id => {
                return Ok(json!({
                    "ok": true,
                    "direction": direction_label,
                    "device_id": device_id,
                    "from": from_path,
                    "to": to_path,
                }));
            }
            Ok(CliSessionEvent::JobError { id, err, .. }) if id == job_id => {
                bail!("File transfer failed: {}", err);
            }
            Ok(CliSessionEvent::Error(err)) => {
                bail!("Remote session error: {}", err);
            }
            Ok(CliSessionEvent::Closed) => {
                bail!("Remote session closed before transfer completed");
            }
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                bail!("Timed out transferring files after {}s", timeout_secs);
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("File transfer channel disconnected unexpectedly");
            }
        }
    }
}

pub fn remote_mkdir(
    device_id: &str,
    remote_path: &str,
    timeout_secs: u64,
    force_relay: bool,
) -> ResultType<Value> {
    let job_id = 1002;
    let (guard, rx) =
        start_headless_session(device_id, ConnType::FILE_TRANSFER, force_relay, false, 20)?;
    guard.session.create_dir(job_id, remote_path.to_owned(), true);
    wait_job(
        &rx,
        job_id,
        timeout_secs,
        json!({
            "ok": true,
            "action": "mkdir",
            "device_id": device_id,
            "path": remote_path,
        }),
    )
}

pub fn remote_rm(
    device_id: &str,
    remote_path: &str,
    recursive: bool,
    timeout_secs: u64,
    force_relay: bool,
) -> ResultType<Value> {
    let job_id = 1003;
    let (guard, rx) =
        start_headless_session(device_id, ConnType::FILE_TRANSFER, force_relay, false, 20)?;
    if recursive {
        guard
            .session
            .remove_dir(job_id, remote_path.to_owned(), true);
    } else {
        guard
            .session
            .remove_file(job_id, remote_path.to_owned(), 0, true);
    }
    wait_job(
        &rx,
        job_id,
        timeout_secs,
        json!({
            "ok": true,
            "action": "rm",
            "recursive": recursive,
            "device_id": device_id,
            "path": remote_path,
        }),
    )
}

fn wait_job(
    rx: &Receiver<CliSessionEvent>,
    job_id: i32,
    timeout_secs: u64,
    ok_payload: Value,
) -> ResultType<Value> {
    let deadline = Instant::now() + Duration::from_secs(timeout_secs.max(5));
    loop {
        let rem = deadline
            .checked_duration_since(Instant::now())
            .ok_or_else(|| anyhow!("Timed out waiting for remote file operation"))?;
        match rx.recv_timeout(rem) {
            Ok(CliSessionEvent::JobDone { id, .. }) if id == job_id => return Ok(ok_payload),
            Ok(CliSessionEvent::JobError { id, err, .. }) if id == job_id => {
                bail!("Remote file operation failed: {}", err);
            }
            Ok(CliSessionEvent::Error(err)) => {
                bail!("Remote session error: {}", err);
            }
            Ok(CliSessionEvent::Closed) => {
                bail!("Remote session closed before operation completed");
            }
            Ok(_) => continue,
            Err(RecvTimeoutError::Timeout) => {
                bail!("Timed out waiting for remote file operation");
            }
            Err(RecvTimeoutError::Disconnected) => {
                bail!("File session channel disconnected unexpectedly");
            }
        }
    }
}
