use crate::config::{keys, option2bool, Config, LocalConfig};
use serde_derive::Serialize;
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::{Mutex, RwLock};
use std::time::{Duration, Instant};

#[cfg(unix)]
use std::os::unix::io::RawFd;

const CACHE_TTL: Duration = Duration::from_secs(15);
const REJECT_TTL: Duration = Duration::from_secs(30);
/// Non-DNS UDP port (STUN 3478) used to probe whether Linux `SO_BINDTODEVICE`
/// is permitted for non-53 traffic. Port 53 must NOT be used because Clash/Mihomo
/// TUN policy routing often installs `not from all dport 53 lookup main`, which
/// causes false positives on port 53 while blocking STUN/hbbs/P2P ports.
pub const UDP_BYPASS_PROBE_PORT: u16 = 3478;

#[derive(Debug, Clone, Copy, Default)]
pub struct BypassApplyResult {
    pub applied: bool,
    pub mark_applied: bool,
    pub device_applied: bool,
    pub android_applied: bool,
}

#[derive(Debug, Clone, Serialize)]
pub struct BypassTunStatus {
    pub enabled: bool,
    pub platform: &'static str,
    pub tun_detected: bool,
    pub tun_interfaces: Vec<String>,
    pub physical_iface: String,
    pub physical_ip: String,
    pub configured_iface: String,
    pub detected_fwmark: String,
    pub configured_mark: String,
    pub effective_mark: String,
    pub can_set_mark: bool,
    pub can_bind_device: bool,
    pub firewall_blocked: bool,
    pub note: String,
}

#[derive(Default)]
struct RuntimeCache {
    refreshed_at: Option<Instant>,
    tun_interfaces: Vec<String>,
    physical_iface: Option<String>,
    physical_ip: Option<Ipv4Addr>,
    detected_fwmark: Option<u32>,
    udp_probe_at: Option<Instant>,
    udp_probe_ok: Option<bool>,
    udp_probe_err: Option<String>,
    last_rejected_at: Option<Instant>,
    last_rejected_err: Option<String>,
}

lazy_static::lazy_static! {
    static ref CACHE: Mutex<RuntimeCache> = Mutex::new(RuntimeCache::default());
    static ref ANDROID_BIND_CB: RwLock<Option<fn(i32) -> bool>> = RwLock::new(None);
    static ref ANDROID_STATUS_CB: RwLock<Option<fn() -> String>> = RwLock::new(None);
}

#[cfg(target_os = "android")]
pub fn register_android_callbacks(bind_fn: fn(i32) -> bool, status_fn: fn() -> String) {
    if let Ok(mut g) = ANDROID_BIND_CB.write() {
        *g = Some(bind_fn);
    }
    if let Ok(mut g) = ANDROID_STATUS_CB.write() {
        *g = Some(status_fn);
    }
    invalidate_cache();
}

pub fn invalidate_cache() {
    if let Ok(mut c) = CACHE.lock() {
        *c = RuntimeCache::default();
    }
}

fn get_opt_local_then_global(key: &str) -> String {
    let v = LocalConfig::get_option(key);
    if !v.trim().is_empty() {
        return v.trim().to_owned();
    }
    Config::get_option(key).trim().to_owned()
}

pub fn is_enabled() -> bool {
    let v = get_opt_local_then_global(keys::OPTION_ENABLE_BYPASS_TUN);
    option2bool(keys::OPTION_ENABLE_BYPASS_TUN, &v)
}

pub fn configured_iface() -> String {
    get_opt_local_then_global(keys::OPTION_BYPASS_TUN_IFACE)
}

pub fn configured_mark() -> String {
    get_opt_local_then_global(keys::OPTION_BYPASS_TUN_MARK)
}

/// Parse user-configured fwmark:
/// - empty or "auto" => `None` (auto-detect)
/// - "0", "off", "none" => `Some(0)` (disable fwmark)
/// - "0x..." or decimal => `Some(value)`
pub fn parse_fwmark(raw: &str) -> Option<u32> {
    let s = raw.trim().to_ascii_lowercase();
    if s.is_empty() || s == "auto" {
        return None;
    }
    if s == "0" || s == "0x0" || s == "off" || s == "none" {
        return Some(0);
    }
    if let Some(hex) = s.strip_prefix("0x") {
        u32::from_str_radix(hex, 16).ok()
    } else {
        s.parse::<u32>().ok()
    }
}

pub fn is_virtual_or_tun_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            v4.is_loopback()
                || v4.is_link_local()
                || v4.is_unspecified()
                // RFC 2544 benchmark range commonly used by Clash/Mihomo/sing-box TUN fake-IP
                || (o[0] == 198 && (o[1] == 18 || o[1] == 19))
        }
        IpAddr::V6(v6) => {
            let seg0 = v6.segments()[0];
            v6.is_loopback() || v6.is_unspecified() || (seg0 & 0xffc0) == 0xfe80
        }
    }
}

pub fn is_tun_or_virtual_iface_name(name: &str) -> bool {
    let n = name.trim().to_ascii_lowercase();
    const EXACT: &[&str] = &["lo", "docker0"];
    const PREFIXES: &[&str] = &[
        "tun",
        "tap",
        "utun",
        "wintun",
        "wg",
        "tailscale",
        "zt",
        "docker",
        "br-",
        "virbr",
        "veth",
        "podman",
        "cni",
        "flannel",
        "clash",
        "mihomo",
        "sing",
        "meta",
        "easytier",
        "ppp",
    ];
    EXACT.contains(&n.as_str()) || PREFIXES.iter().any(|p| n.starts_with(p))
}

/// Returns true if an interface is a TUN/VPN or virtual/container bridge interface,
/// checking both interface name patterns and (on Linux) kernel ARPHRD_NONE TUN devices
/// whose names may be obfuscated (e.g. `_________`).
pub fn is_tun_or_virtual_interface(name: &str) -> bool {
    if is_tun_or_virtual_iface_name(name) {
        return true;
    }
    #[cfg(target_os = "linux")]
    {
        if is_linux_tun_iface(name, &[]) {
            return true;
        }
    }
    false
}

/// Compute the preferred local bind address when Linux bypass_tun uses
/// `SO_BINDTODEVICE` (without `SO_MARK`). Binding the physical NIC's IPv4 address
/// instead of `0.0.0.0` avoids TUN policy-routing rules such as
/// `from 0.0.0.0 iif lo lookup 2022`.
pub fn rewrite_bind_addr_for_device_bypass(
    requested: SocketAddr,
    apply_res: BypassApplyResult,
    phys_ip: Option<Ipv4Addr>,
) -> SocketAddr {
    if apply_res.device_applied
        && !apply_res.mark_applied
        && requested.is_ipv4()
        && requested.ip().is_unspecified()
    {
        if let Some(ip) = phys_ip {
            if !is_virtual_or_tun_ip(IpAddr::V4(ip)) {
                return SocketAddr::new(IpAddr::V4(ip), requested.port());
            }
        }
    }
    requested
}

pub fn preferred_bind_addr_for_bypass(
    requested: SocketAddr,
    apply_res: BypassApplyResult,
) -> SocketAddr {
    let phys_ip = if apply_res.device_applied
        && !apply_res.mark_applied
        && requested.is_ipv4()
        && requested.ip().is_unspecified()
    {
        primary_physical_interface().and_then(|(_, ip)| ip)
    } else {
        None
    };
    rewrite_bind_addr_for_device_bypass(requested, apply_res, phys_ip)
}

pub fn parse_fwmark_from_ip_rule_output(output: &str) -> Option<u32> {
    for line in output.lines() {
        let trimmed = line.trim();
        let lower = trimmed.to_ascii_lowercase();
        if lower.is_empty() || lower.starts_with("not ") || !lower.contains("lookup main") {
            continue;
        }
        let tokens: Vec<&str> = trimmed.split_whitespace().collect();
        for pair in tokens.windows(2) {
            if pair[0].eq_ignore_ascii_case("fwmark") {
                let mark_tok = pair[1].split('/').next().unwrap_or(pair[1]);
                if let Some(m) = parse_fwmark(mark_tok) {
                    if m != 0 {
                        return Some(m);
                    }
                }
            }
        }
    }
    None
}

pub fn parse_default_iface_from_proc_net_route(content: &str) -> Vec<(String, u32)> {
    let mut out = Vec::new();
    for line in content.lines().skip(1) {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 8 {
            continue;
        }
        let iface = cols[0];
        let dest = cols[1];
        let flags = u32::from_str_radix(cols[3], 16).unwrap_or(0);
        let metric = cols[6].parse::<u32>().unwrap_or(u32::MAX);
        // RTF_GATEWAY = 0x2
        if dest == "00000000" && (flags & 0x2) != 0 {
            out.push((iface.to_owned(), metric));
        }
    }
    out.sort_by_key(|(_, m)| *m);
    out
}

pub fn is_bypass_rejection_error(err: &std::io::Error) -> bool {
    matches!(
        err.raw_os_error(),
        Some(libc::EHOSTUNREACH)
            | Some(libc::ENETUNREACH)
            | Some(libc::EPERM)
            | Some(libc::EACCES)
            | Some(libc::ENODEV)
    )
}

pub fn note_bypass_rejected(err: &std::io::Error) {
    if let Ok(mut c) = CACHE.lock() {
        c.last_rejected_at = Some(Instant::now());
        c.last_rejected_err = Some(err.to_string());
    }
    log::debug!("bypass_tun socket rejected by OS/firewall: {}", err);
}

#[cfg(target_os = "linux")]
fn is_linux_physical_ether_iface(name: &str) -> bool {
    if name.trim().is_empty() || is_tun_or_virtual_iface_name(name) {
        return false;
    }
    let typ = std::fs::read_to_string(format!("/sys/class/net/{name}/type"))
        .unwrap_or_default()
        .trim()
        .to_owned();
    if typ != "1" {
        // 1 = ARPHRD_ETHER
        return false;
    }
    let state = std::fs::read_to_string(format!("/sys/class/net/{name}/operstate"))
        .unwrap_or_default()
        .trim()
        .to_ascii_lowercase();
    state == "up" || state == "unknown"
}

#[cfg(target_os = "linux")]
fn is_linux_tun_iface(name: &str, ipv4s: &[Ipv4Addr]) -> bool {
    let lower = name.to_ascii_lowercase();
    if lower == "lo"
        || lower.starts_with("docker")
        || lower.starts_with("br-")
        || lower.starts_with("veth")
        || lower.starts_with("virbr")
    {
        return false;
    }
    if ipv4s.iter().any(|ip| is_virtual_or_tun_ip(IpAddr::V4(*ip))) {
        return true;
    }
    let typ = std::fs::read_to_string(format!("/sys/class/net/{name}/type"))
        .unwrap_or_default()
        .trim()
        .to_owned();
    // 65534 = ARPHRD_NONE (TUN devices, including renamed ones like `_________`)
    if typ == "65534" && !lower.starts_with("easytier") {
        let oper = std::fs::read_to_string(format!("/sys/class/net/{name}/operstate"))
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase();
        if oper == "up" || oper == "unknown" {
            return true;
        }
    }
    lower.starts_with("tun")
        || lower.starts_with("utun")
        || lower.starts_with("clash")
        || lower.starts_with("mihomo")
        || lower.starts_with("sing")
}

#[cfg(target_os = "linux")]
fn detect_linux_fwmark() -> Option<u32> {
    let output = std::process::Command::new("ip")
        .args(["rule", "show"])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    parse_fwmark_from_ip_rule_output(&String::from_utf8_lossy(&output.stdout))
}

#[cfg(all(unix, not(any(target_os = "android", target_os = "ios"))))]
fn list_ipv4_interfaces() -> Vec<(String, Ipv4Addr, Ipv4Addr)> {
    let mut out = Vec::new();
    let mut ifap: *mut libc::ifaddrs = std::ptr::null_mut();
    unsafe {
        if libc::getifaddrs(&mut ifap) != 0 {
            return out;
        }
        let mut cur = ifap;
        while !cur.is_null() {
            let ifa = &*cur;
            if !ifa.ifa_name.is_null() && !ifa.ifa_addr.is_null() {
                if (*ifa.ifa_addr).sa_family as i32 == libc::AF_INET {
                    let name = std::ffi::CStr::from_ptr(ifa.ifa_name)
                        .to_string_lossy()
                        .into_owned();
                    let addr_in = &*(ifa.ifa_addr as *const libc::sockaddr_in);
                    let ip = Ipv4Addr::from(u32::from_be(addr_in.sin_addr.s_addr));
                    let mask = if !ifa.ifa_netmask.is_null()
                        && (*ifa.ifa_netmask).sa_family as i32 == libc::AF_INET
                    {
                        let mask_in = &*(ifa.ifa_netmask as *const libc::sockaddr_in);
                        Ipv4Addr::from(u32::from_be(mask_in.sin_addr.s_addr))
                    } else {
                        Ipv4Addr::new(0, 0, 0, 0)
                    };
                    out.push((name, ip, mask));
                }
            }
            cur = ifa.ifa_next;
        }
        libc::freeifaddrs(ifap);
    }
    out
}

#[cfg(all(not(unix), not(any(target_os = "android", target_os = "ios"))))]
fn list_ipv4_interfaces() -> Vec<(String, Ipv4Addr, Ipv4Addr)> {
    Vec::new()
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn is_local_subnet_target(target_ip: IpAddr) -> bool {
    let IpAddr::V4(target_v4) = target_ip else {
        return false;
    };
    let target_u32 = u32::from(target_v4);
    for (_, addr, mask) in list_ipv4_interfaces() {
        let mask_u32 = u32::from(mask);
        if mask_u32 == 0 {
            continue;
        }
        if is_virtual_or_tun_ip(IpAddr::V4(addr)) {
            continue;
        }
        if (target_u32 & mask_u32) == (u32::from(addr) & mask_u32) {
            return true;
        }
    }
    false
}

#[cfg(any(target_os = "android", target_os = "ios"))]
pub fn is_local_subnet_target(target_ip: IpAddr) -> bool {
    target_ip.is_loopback()
}

#[cfg(target_os = "linux")]
fn refresh_cache_locked(c: &mut RuntimeCache) {
    let stale = c
        .refreshed_at
        .map(|t| t.elapsed() >= CACHE_TTL)
        .unwrap_or(true);
    if !stale {
        return;
    }
    let if_addrs = list_ipv4_interfaces();
    let mut by_name: std::collections::HashMap<String, Vec<Ipv4Addr>> =
        std::collections::HashMap::new();
    for (name, ip, _) in &if_addrs {
        by_name.entry(name.clone()).or_default().push(*ip);
    }

    let mut tuns = Vec::new();
    for (name, ipv4s) in &by_name {
        if is_linux_tun_iface(name, ipv4s) {
            tuns.push(name.clone());
        }
    }
    // Check /sys/class/net for TUN interfaces without IPv4 addresses
    if let Ok(entries) = std::fs::read_dir("/sys/class/net") {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if !tuns.contains(&name) && is_linux_tun_iface(&name, &[]) {
                tuns.push(name);
            }
        }
    }
    tuns.sort();
    tuns.dedup();

    let cfg_if = configured_iface();
    let mut phys_iface: Option<String> = None;
    let mut phys_ip: Option<Ipv4Addr> = None;

    if !cfg_if.is_empty() {
        phys_iface = Some(cfg_if.clone());
        phys_ip = by_name.get(&cfg_if).and_then(|ips| {
            ips.iter()
                .copied()
                .find(|ip| !is_virtual_or_tun_ip(IpAddr::V4(*ip)))
        });
    } else {
        if let Ok(route_txt) = std::fs::read_to_string("/proc/net/route") {
            for (name, _) in parse_default_iface_from_proc_net_route(&route_txt) {
                if is_linux_physical_ether_iface(&name) {
                    let ip = by_name.get(&name).and_then(|ips| {
                        ips.iter()
                            .copied()
                            .find(|ip| !is_virtual_or_tun_ip(IpAddr::V4(*ip)))
                    });
                    phys_iface = Some(name);
                    phys_ip = ip;
                    break;
                }
            }
        }
        if phys_iface.is_none() {
            for (name, ip, _) in &if_addrs {
                if !is_linux_physical_ether_iface(name) {
                    continue;
                }
                if !is_virtual_or_tun_ip(IpAddr::V4(*ip)) {
                    phys_iface = Some(name.clone());
                    phys_ip = Some(*ip);
                    break;
                }
            }
        }
    }

    c.tun_interfaces = tuns;
    c.physical_iface = phys_iface;
    c.physical_ip = phys_ip;
    c.detected_fwmark = detect_linux_fwmark();
    c.refreshed_at = Some(Instant::now());
}

#[cfg(target_os = "linux")]
pub fn primary_physical_interface() -> Option<(String, Option<Ipv4Addr>)> {
    let mut c = CACHE.lock().ok()?;
    refresh_cache_locked(&mut c);
    c.physical_iface.clone().map(|name| (name, c.physical_ip))
}

#[cfg(all(
    not(target_os = "linux"),
    not(any(target_os = "android", target_os = "ios"))
))]
pub fn primary_physical_interface() -> Option<(String, Option<Ipv4Addr>)> {
    let cfg_if = configured_iface();
    let if_addrs = list_ipv4_interfaces();
    if !cfg_if.is_empty() {
        let ip = if_addrs
            .iter()
            .filter(|(n, _, _)| n == &cfg_if)
            .map(|(_, ip, _)| *ip)
            .find(|ip| !is_virtual_or_tun_ip(IpAddr::V4(*ip)));
        return Some((cfg_if, ip));
    }
    for (name, ip, _) in if_addrs {
        if is_tun_or_virtual_iface_name(&name) {
            continue;
        }
        if !is_virtual_or_tun_ip(IpAddr::V4(ip)) {
            return Some((name, Some(ip)));
        }
    }
    None
}

#[cfg(any(target_os = "android", target_os = "ios"))]
pub fn primary_physical_interface() -> Option<(String, Option<Ipv4Addr>)> {
    let status = read_android_status_json();
    let v: serde_json::Value = serde_json::from_str(&status).ok()?;
    let iface = v.get("physical_iface")?.as_str()?.trim().to_owned();
    let ip = v
        .get("physical_ip")
        .and_then(|x| x.as_str())
        .and_then(|s| s.parse::<Ipv4Addr>().ok());
    if iface.is_empty() && ip.is_none() {
        None
    } else {
        Some((iface, ip))
    }
}

pub fn primary_physical_ipv4() -> Option<IpAddr> {
    primary_physical_interface()
        .and_then(|(_, ip)| ip)
        .map(IpAddr::V4)
}

#[cfg(target_os = "linux")]
fn effective_fwmark_locked(c: &RuntimeCache) -> Option<u32> {
    match parse_fwmark(&configured_mark()) {
        Some(0) => None,
        Some(m) => Some(m),
        None => c.detected_fwmark,
    }
}

#[cfg(target_os = "linux")]
fn set_so_mark(fd: RawFd, mark: u32) -> io::Result<()> {
    let val: libc::c_uint = mark;
    let rc = unsafe {
        libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_MARK,
            &val as *const _ as *const libc::c_void,
            std::mem::size_of_val(&val) as libc::socklen_t,
        )
    };
    if rc == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

#[cfg(target_os = "linux")]
fn set_so_bindtodevice(fd: RawFd, iface: &str) -> io::Result<()> {
    let c_iface = std::ffi::CString::new(iface)
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "invalid interface name"))?;
    let rc = unsafe {
        libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_BINDTODEVICE,
            c_iface.as_ptr() as *const libc::c_void,
            (c_iface.as_bytes().len() + 1) as libc::socklen_t,
        )
    };
    if rc == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

#[cfg(target_os = "linux")]
fn probe_udp_bind_device_ok(
    iface: &str,
    phys_ip: Option<Ipv4Addr>,
    target_ip: IpAddr,
) -> Result<(), io::Error> {
    use std::os::unix::io::AsRawFd;
    let sock = socket2::Socket::new(socket2::Domain::ipv4(), socket2::Type::dgram(), None)?;
    sock.set_nonblocking(true)?;
    set_so_bindtodevice(sock.as_raw_fd(), iface)?;
    let requested = SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), 0);
    let device_res = BypassApplyResult {
        applied: true,
        device_applied: true,
        ..Default::default()
    };
    let bind_addr = rewrite_bind_addr_for_device_bypass(requested, device_res, phys_ip);
    if bind_addr != requested {
        if sock.bind(&bind_addr.into()).is_err() {
            sock.bind(&requested.into())?;
        }
    } else {
        sock.bind(&requested.into())?;
    }
    let std_sock = sock.into_udp_socket();
    let probe_addr = SocketAddr::new(target_ip, UDP_BYPASS_PROBE_PORT);
    match std_sock.send_to(&[0u8], probe_addr) {
        Ok(_) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::WouldBlock => Ok(()),
        Err(e) => Err(e),
    }
}

#[cfg(target_os = "linux")]
fn apply_linux_fd(fd: RawFd, target_ip: Option<IpAddr>, is_udp: bool) -> BypassApplyResult {
    let mut res = BypassApplyResult::default();
    if !is_enabled() {
        return res;
    }
    if let Some(ip) = target_ip {
        if ip.is_loopback() || is_local_subnet_target(ip) {
            return res;
        }
        // Only apply IPv4 physical NIC bind to IPv4 targets
        if !ip.is_ipv4() && parse_fwmark(&configured_mark()).unwrap_or(0) == 0 {
            return res;
        }
    }

    let (should_try, mark, iface, phys_ip, reject_recent, cached_udp_probe) = {
        let Ok(mut c) = CACHE.lock() else {
            return res;
        };
        refresh_cache_locked(&mut c);
        let has_override = !configured_iface().is_empty() || !configured_mark().is_empty();
        let active = !c.tun_interfaces.is_empty() || has_override;
        let mark = effective_fwmark_locked(&c);
        let iface = c.physical_iface.clone();
        let phys_ip = c.physical_ip;
        let reject_recent = c
            .last_rejected_at
            .map(|t| t.elapsed() < REJECT_TTL)
            .unwrap_or(false);
        let udp_probe = c
            .udp_probe_at
            .filter(|t| t.elapsed() < REJECT_TTL)
            .and_then(|_| c.udp_probe_ok);
        (active, mark, iface, phys_ip, reject_recent, udp_probe)
    };

    if !should_try {
        return res;
    }

    if let Some(m) = mark {
        if m != 0 && set_so_mark(fd, m).is_ok() {
            res.applied = true;
            res.mark_applied = true;
            return res;
        }
    }

    if reject_recent {
        return res;
    }

    let Some(iface) = iface else {
        return res;
    };

    if is_udp {
        let probe_ok = match cached_udp_probe {
            Some(v) => v,
            None => {
                let probe_ip = target_ip
                    .filter(|ip| ip.is_ipv4() && !is_virtual_or_tun_ip(*ip))
                    .unwrap_or(IpAddr::V4(Ipv4Addr::new(223, 5, 5, 5)));
                let outcome = probe_udp_bind_device_ok(&iface, phys_ip, probe_ip);
                let ok = outcome.is_ok();
                if let Ok(mut c) = CACHE.lock() {
                    c.udp_probe_at = Some(Instant::now());
                    c.udp_probe_ok = Some(ok);
                    c.udp_probe_err = outcome.err().map(|e| e.to_string());
                }
                if !ok {
                    log::debug!(
                        "bypass_tun UDP SO_BINDTODEVICE({}) blocked by firewall/routing; falling back to default route",
                        iface
                    );
                }
                ok
            }
        };
        if !probe_ok {
            return res;
        }
    }

    if set_so_bindtodevice(fd, &iface).is_ok() {
        res.applied = true;
        res.device_applied = true;
    }
    res
}

#[cfg(target_os = "android")]
fn apply_android_fd(fd: RawFd, target_ip: Option<IpAddr>) -> BypassApplyResult {
    let mut res = BypassApplyResult::default();
    if !is_enabled() {
        return res;
    }
    if let Some(ip) = target_ip {
        if ip.is_loopback() {
            return res;
        }
    }
    let cb = ANDROID_BIND_CB.read().ok().and_then(|g| *g);
    if let Some(bind_fn) = cb {
        if bind_fn(fd) {
            res.applied = true;
            res.android_applied = true;
        }
    }
    res
}

#[cfg(unix)]
pub fn apply_to_tcp_fd(fd: RawFd, target_ip: IpAddr) -> BypassApplyResult {
    #[cfg(target_os = "linux")]
    {
        return apply_linux_fd(fd, Some(target_ip), false);
    }
    #[cfg(target_os = "android")]
    {
        return apply_android_fd(fd, Some(target_ip));
    }
    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    {
        let _ = (fd, target_ip);
        BypassApplyResult::default()
    }
}

#[cfg(unix)]
pub fn apply_to_udp_fd(fd: RawFd, target_ip: Option<IpAddr>) -> BypassApplyResult {
    #[cfg(target_os = "linux")]
    {
        return apply_linux_fd(fd, target_ip, true);
    }
    #[cfg(target_os = "android")]
    {
        return apply_android_fd(fd, target_ip);
    }
    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    {
        let _ = (fd, target_ip);
        BypassApplyResult::default()
    }
}

#[cfg(not(unix))]
pub fn apply_to_tcp_fd(_fd: i64, _target_ip: IpAddr) -> BypassApplyResult {
    BypassApplyResult::default()
}

#[cfg(not(unix))]
pub fn apply_to_udp_fd(_fd: i64, _target_ip: Option<IpAddr>) -> BypassApplyResult {
    BypassApplyResult::default()
}

#[cfg(target_os = "android")]
fn read_android_status_json() -> String {
    let cb = ANDROID_STATUS_CB.read().ok().and_then(|g| *g);
    if let Some(status_fn) = cb {
        status_fn()
    } else {
        "{}".to_owned()
    }
}

pub fn detect_status() -> BypassTunStatus {
    let enabled = is_enabled();
    let cfg_iface = configured_iface();
    let cfg_mark = configured_mark();

    #[cfg(target_os = "linux")]
    {
        use std::os::unix::io::AsRawFd;
        let (tuns, phys_iface, phys_ip_opt, phys_ip, det_mark, eff_mark, reject_err, udp_err) = {
            let mut c = CACHE.lock().unwrap_or_else(|e| e.into_inner());
            refresh_cache_locked(&mut c);
            let eff = effective_fwmark_locked(&c);
            let rej = c
                .last_rejected_at
                .filter(|t| t.elapsed() < REJECT_TTL)
                .and_then(|_| c.last_rejected_err.clone());
            let uerr = c
                .udp_probe_at
                .filter(|t| t.elapsed() < REJECT_TTL && c.udp_probe_ok == Some(false))
                .and_then(|_| c.udp_probe_err.clone());
            (
                c.tun_interfaces.clone(),
                c.physical_iface.clone().unwrap_or_default(),
                c.physical_ip,
                c.physical_ip.map(|ip| ip.to_string()).unwrap_or_default(),
                c.detected_fwmark,
                eff,
                rej,
                uerr,
            )
        };

        let mut can_set_mark = false;
        let mut can_bind_device = false;
        let mut probe_err = udp_err.or(reject_err);

        if let Some(m) = eff_mark {
            if m != 0 {
                if let Ok(sock) =
                    socket2::Socket::new(socket2::Domain::ipv4(), socket2::Type::dgram(), None)
                {
                    can_set_mark = set_so_mark(sock.as_raw_fd(), m).is_ok();
                }
            }
        }
        if !phys_iface.is_empty() {
            if can_set_mark {
                if let Ok(sock) =
                    socket2::Socket::new(socket2::Domain::ipv4(), socket2::Type::dgram(), None)
                {
                    can_bind_device = set_so_bindtodevice(sock.as_raw_fd(), &phys_iface).is_ok();
                }
            } else {
                match probe_udp_bind_device_ok(
                    &phys_iface,
                    phys_ip_opt,
                    IpAddr::V4(Ipv4Addr::new(223, 5, 5, 5)),
                ) {
                    Ok(()) => can_bind_device = true,
                    Err(e) => {
                        probe_err = Some(e.to_string());
                    }
                }
            }
        }

        let tun_detected = !tuns.is_empty();
        let firewall_blocked = tun_detected && !can_set_mark && !can_bind_device && probe_err.is_some();
        let note = if !enabled {
            "已关闭绕过 TUN；流量跟随系统默认路由".to_owned()
        } else if !tun_detected {
            "未检测到活跃 TUN 代理网卡".to_owned()
        } else if can_set_mark {
            format!(
                "已就绪：fwmark 0x{:x} 绕过 {}",
                eff_mark.unwrap_or(0),
                tuns.join(", ")
            )
        } else if can_bind_device {
            format!("已就绪：绑定物理网卡 {} 绕过 TUN", phys_iface)
        } else if firewall_blocked {
            format!(
                "检测到 TUN ({})，但当前非 root 进程被系统防火墙拒绝绕过 ({})；建议以服务模式运行或在代理规则中对服务端 IP 设置 DIRECT",
                tuns.join(", "),
                probe_err.unwrap_or_default()
            )
        } else {
            format!("检测到 TUN ({})，等待物理网卡探测", tuns.join(", "))
        };

        return BypassTunStatus {
            enabled,
            platform: "linux",
            tun_detected,
            tun_interfaces: tuns,
            physical_iface: phys_iface,
            physical_ip: phys_ip,
            configured_iface: cfg_iface,
            detected_fwmark: det_mark.map(|m| format!("0x{m:x}")).unwrap_or_default(),
            configured_mark: cfg_mark,
            effective_mark: eff_mark.map(|m| format!("0x{m:x}")).unwrap_or_default(),
            can_set_mark,
            can_bind_device,
            firewall_blocked,
            note,
        };
    }

    #[cfg(target_os = "android")]
    {
        let raw = read_android_status_json();
        let v: serde_json::Value = serde_json::from_str(&raw).unwrap_or(serde_json::Value::Null);
        let tun_detected = v
            .get("tun_detected")
            .and_then(|x| x.as_bool())
            .unwrap_or(false);
        let physical_iface = v
            .get("physical_iface")
            .and_then(|x| x.as_str())
            .unwrap_or_default()
            .to_owned();
        let physical_ip = v
            .get("physical_ip")
            .and_then(|x| x.as_str())
            .unwrap_or_default()
            .to_owned();
        let has_cb = ANDROID_BIND_CB
            .read()
            .ok()
            .and_then(|g| *g)
            .is_some();
        let note = if !enabled {
            "已关闭绕过 VPN；流量跟随系统 VPN".to_owned()
        } else if !tun_detected {
            "未检测到活跃 VPN".to_owned()
        } else if has_cb && !physical_iface.is_empty() {
            format!("已就绪：通过物理网络 {} 绕过 VPN", physical_iface)
        } else {
            "检测到 VPN，等待系统返回物理网络".to_owned()
        };
        return BypassTunStatus {
            enabled,
            platform: "android",
            tun_detected,
            tun_interfaces: if tun_detected {
                vec!["vpn".to_owned()]
            } else {
                Vec::new()
            },
            physical_iface,
            physical_ip,
            configured_iface: cfg_iface,
            detected_fwmark: String::new(),
            configured_mark: cfg_mark,
            effective_mark: String::new(),
            can_set_mark: false,
            can_bind_device: has_cb,
            firewall_blocked: false,
            note,
        };
    }

    #[cfg(not(any(target_os = "linux", target_os = "android")))]
    {
        let (physical_iface, physical_ip) = primary_physical_interface()
            .map(|(n, ip)| (n, ip.map(|x| x.to_string()).unwrap_or_default()))
            .unwrap_or_default();
        BypassTunStatus {
            enabled,
            platform: std::env::consts::OS,
            tun_detected: false,
            tun_interfaces: Vec::new(),
            physical_iface,
            physical_ip,
            configured_iface: cfg_iface,
            detected_fwmark: String::new(),
            configured_mark: cfg_mark,
            effective_mark: String::new(),
            can_set_mark: false,
            can_bind_device: false,
            firewall_blocked: false,
            note: "当前平台暂未启用内核级 TUN 绕过".to_owned(),
        }
    }
}

pub fn detect_status_json() -> String {
    serde_json::to_string(&detect_status()).unwrap_or_else(|_| "{}".to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_is_virtual_or_tun_ip() {
        assert!(is_virtual_or_tun_ip("198.18.0.0".parse().unwrap()));
        assert!(is_virtual_or_tun_ip("198.19.255.1".parse().unwrap()));
        assert!(is_virtual_or_tun_ip("127.0.0.1".parse().unwrap()));
        assert!(is_virtual_or_tun_ip("169.254.1.2".parse().unwrap()));
        assert!(is_virtual_or_tun_ip("0.0.0.0".parse().unwrap()));
        assert!(is_virtual_or_tun_ip("fe80::1".parse().unwrap()));
        assert!(!is_virtual_or_tun_ip("192.168.1.106".parse().unwrap()));
        assert!(!is_virtual_or_tun_ip("10.144.144.3".parse().unwrap()));
        assert!(!is_virtual_or_tun_ip("120.24.179.52".parse().unwrap()));
    }

    #[test]
    fn test_parse_fwmark_and_ip_rule() {
        assert_eq!(parse_fwmark(""), None);
        assert_eq!(parse_fwmark("auto"), None);
        assert_eq!(parse_fwmark("off"), Some(0));
        assert_eq!(parse_fwmark("0"), Some(0));
        assert_eq!(parse_fwmark("0x2026"), Some(0x2026));
        assert_eq!(parse_fwmark("8230"), Some(8230));

        let sample = "\
0: from all lookup local
8900: from all fwmark 0x2026 lookup main
9000: from all to 198.18.0.0/30 lookup 2022
9001: not from all dport 53 lookup main suppress_prefixlength 0
32766: from all lookup main
";
        assert_eq!(parse_fwmark_from_ip_rule_output(sample), Some(0x2026));
    }

    #[test]
    fn test_parse_proc_net_route() {
        let sample = "\
Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT
wlp1s0\t00000000\t6401A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0
eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0
docker0\t000011AC\t00000000\t0001\t0\t0\t0\t0000FFFF\t0\t0\t0
";
        let routes = parse_default_iface_from_proc_net_route(sample);
        assert_eq!(
            routes,
            vec![("eth0".to_owned(), 100), ("wlp1s0".to_owned(), 600)]
        );
    }

    #[test]
    fn test_rewrite_bind_addr_for_device_bypass() {
        let phys = Some(Ipv4Addr::new(192, 168, 3, 134));
        let dev_only = BypassApplyResult {
            applied: true,
            device_applied: true,
            ..Default::default()
        };
        let mark_applied = BypassApplyResult {
            applied: true,
            mark_applied: true,
            device_applied: false,
            android_applied: false,
        };
        let android_applied = BypassApplyResult {
            applied: true,
            android_applied: true,
            ..Default::default()
        };

        // Rewrites 0.0.0.0:<port> to <phys_ip>:<port> when SO_BINDTODEVICE is active.
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("0.0.0.0:0".parse().unwrap(), dev_only, phys),
            "192.168.3.134:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("0.0.0.0:21116".parse().unwrap(), dev_only, phys),
            "192.168.3.134:21116".parse::<SocketAddr>().unwrap()
        );

        // Must NOT rewrite for SO_MARK, Android, inactive bypass, concrete IP, IPv6, or TUN IP.
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("0.0.0.0:0".parse().unwrap(), mark_applied, phys),
            "0.0.0.0:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass(
                "0.0.0.0:0".parse().unwrap(),
                android_applied,
                phys
            ),
            "0.0.0.0:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass(
                "0.0.0.0:0".parse().unwrap(),
                BypassApplyResult::default(),
                phys
            ),
            "0.0.0.0:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("127.0.0.1:0".parse().unwrap(), dev_only, phys),
            "127.0.0.1:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("[::]:0".parse().unwrap(), dev_only, phys),
            "[::]:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass(
                "0.0.0.0:0".parse().unwrap(),
                dev_only,
                Some(Ipv4Addr::new(198, 18, 0, 1))
            ),
            "0.0.0.0:0".parse::<SocketAddr>().unwrap()
        );
        assert_eq!(
            rewrite_bind_addr_for_device_bypass("0.0.0.0:0".parse().unwrap(), dev_only, None),
            "0.0.0.0:0".parse::<SocketAddr>().unwrap()
        );
    }

    #[test]
    fn test_udp_bypass_probe_port_is_not_dns_53() {
        assert_ne!(UDP_BYPASS_PROBE_PORT, 53);
        assert_eq!(UDP_BYPASS_PROBE_PORT, 3478);
    }

    #[test]
    fn test_is_tun_or_virtual_iface_name() {
        for virtual_if in [
            "lo",
            "docker0",
            "br-1234abcd",
            "veth0a1b2c",
            "virbr0",
            "tun0",
            "utun4",
            "wintun0",
            "mihomo",
            "clash-tun",
        ] {
            assert!(
                is_tun_or_virtual_iface_name(virtual_if),
                "{} should be treated as virtual/TUN",
                virtual_if
            );
        }
        for phys_if in ["wlp130s0", "enp129s0", "eth0", "wlan0", "en0"] {
            assert!(
                !is_tun_or_virtual_iface_name(phys_if),
                "{} should be treated as physical",
                phys_if
            );
        }
    }

    #[test]
    fn test_live_detect_status_smoke() {
        let json = detect_status_json();
        println!("LIVE bypass_tun status: {}", json);
        let parsed: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert!(parsed.get("enabled").is_some());
        assert!(parsed.get("platform").is_some());
        assert!(parsed.get("note").is_some());
    }
}
