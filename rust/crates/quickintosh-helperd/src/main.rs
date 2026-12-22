//! quickintosh-helperd — Unified ultra-lean Rust background daemon + Native Menubar SNI Icons.
//!
//! Single ~2 MB native binary handling:
//!   1. Auto Night Shift schedule (20:30..07:00, applied by quickintosh-ambientd)
//!   2. Suspend-Lock (logind sleep delay inhibitor -> hyprlock before lid-close/sleep)
//!   3. Zero-Fork Unix Datagram Brightness Engine ($XDG_RUNTIME_DIR/quickintosh-brightness.sock)
//!   4. Low-Battery Alerts (15% & 7%) + Auto AC/Battery 60Hz<->40Hz + RAPL + tinycast-rs Watchdog
//!   5. Native Top Menubar Icons (org.kde.StatusNotifierItem via zbus):
//!        - TailClip Universal Clipboard (click: Hub, middle-click: Clipboard History)
//!        - Power & 60Hz/40Hz Refresh (click: Toggle 60/40Hz, middle-click: Notes)
//!        - Audio Output Switcher (click: Cycle B&O Speakers <-> Bluetooth/USB)
//!   6. AirPods-Style Auto-Pause Media on Headphones Disconnect
//!   7. Tinycast Countdown Timer Watcher
//!   8. Native Fan Curve & Set-Speed Controller (EC PWM + hp-wmi + RAPL + Debounced Failsafe)
//!   9. Indestructible Touch ID Lock Watchdog
//!  10. Clean shutdown: SIGTERM / SIGINT / SIGHUP (and panics) hand the fan back to the BIOS

use chrono::{Local, Timelike};
use serde::Deserialize;
use serde_json::Value;
use std::collections::HashMap;
use std::env;
use std::fs::OpenOptions;
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::os::unix::net::UnixDatagram;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicI32, AtomicU32, AtomicU64, Ordering};
use std::sync::mpsc::RecvTimeoutError;
use std::sync::{Condvar, Mutex, MutexGuard, TryLockError};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use zbus::blocking::Connection;
use zbus::zvariant::{OwnedFd, OwnedObjectPath, OwnedValue};
use zbus::MatchRule;

fn home_dir() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

/// Expand a leading "~/" to $HOME.
fn expand_home(p: &str) -> PathBuf {
    match p.strip_prefix("~/") {
        Some(rest) => home_dir().join(rest),
        None => PathBuf::from(p),
    }
}

/// The Hyprland we were started under has ended. (Its socket file may remain.)
fn compositor_gone() -> bool {
    let Some(sig) = env::var_os("HYPRLAND_INSTANCE_SIGNATURE") else { return false };
    socket_is_dead(&runtime_dir().join("hypr").join(sig).join(".socket.sock"))
}

fn socket_is_dead(sock: &Path) -> bool {
    matches!(
        std::os::unix::net::UnixStream::connect(sock).map_err(|e| e.kind()),
        Err(std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused)
    )
}

fn hyprctl_path() -> PathBuf {
    home_dir().join(".local/share/quickintosh/bin/hyprctl")
}

fn lock_script_path() -> PathBuf {
    home_dir().join(".config/quickintosh/hypr/lock-screen.sh")
}

/// Ask Hyprland (over its IPC socket, no fork) whether an ext-session-lock is
/// active. Once it is, the compositor shows nothing but the lock surface, so
/// it is safe to let the system suspend. `j/monitors` lists "LOCK" in
/// `solitaryBlockedBy` while the session is locked (verified on 0.57.2).
fn hypr_session_locked() -> bool {
    let (Ok(rt), Ok(sig)) = (env::var("XDG_RUNTIME_DIR"), env::var("HYPRLAND_INSTANCE_SIGNATURE")) else {
        return false;
    };
    let path = PathBuf::from(rt).join("hypr").join(sig).join(".socket.sock");
    let Ok(mut s) = std::os::unix::net::UnixStream::connect(path) else {
        return false;
    };
    let _ = s.set_read_timeout(Some(Duration::from_millis(500)));
    let _ = s.set_write_timeout(Some(Duration::from_millis(500)));
    if s.write_all(b"j/monitors").is_err() {
        return false;
    }
    let mut out = Vec::with_capacity(8192);
    let _ = s.read_to_end(&mut out);
    let text = String::from_utf8_lossy(&out);
    text.split("\"solitaryBlockedBy\"")
        .skip(1)
        .any(|rest| rest.split(']').next().is_some_and(|list| list.contains("\"LOCK\"")))
}

fn comm_matches_name(comm_raw: &[u8], name: &str) -> bool {
    if name.is_empty() {
        return false;
    }
    let target = &name.as_bytes()[..name.len().min(15)];
    let mut start = 0;
    let mut end = comm_raw.len();
    while start < end && matches!(comm_raw[start], b' ' | b'\t' | b'\r' | b'\n') {
        start += 1;
    }
    while end > start && matches!(comm_raw[end - 1], b' ' | b'\t' | b'\r' | b'\n') {
        end -= 1;
    }
    &comm_raw[start..end] == target
}

/// `/proc/<pid>/stat` says the process is a zombie (exited, not reaped yet).
fn stat_is_zombie(stat: &str) -> bool {
    stat.rsplit_once(')')
        .is_some_and(|(_, rest)| matches!(rest.trim_start().as_bytes().first(), Some(b'Z' | b'X')))
}

/// Is `pid` a live process called `name`? One or two small reads, no /proc walk.
fn pid_is(pid: i32, name: &str) -> bool {
    let mut buf = [0u8; 32];
    let Ok(n) = std::fs::File::open(format!("/proc/{pid}/comm")).and_then(|mut f| f.read(&mut buf)) else {
        return false;
    };
    comm_matches_name(&buf[..n], name)
        && !std::fs::read(format!("/proc/{pid}/stat"))
            .is_ok_and(|s| stat_is_zombie(&String::from_utf8_lossy(&s)))
}

fn find_pid_exact(name: &str) -> Option<i32> {
    if name.is_empty() {
        return None;
    }
    std::fs::read_dir("/proc")
        .ok()?
        .flatten()
        .filter_map(|e| e.file_name().to_str()?.parse::<i32>().ok())
        .find(|&pid| pid_is(pid, name))
}

#[cfg(test)]
fn pgrep_exact(name: &str) -> bool {
    find_pid_exact(name).is_some()
}

/// Remembers the PID of a process so asking "is it still running?" several
/// times a second does not walk the whole of /proc every time.
struct ProcTracker {
    name: &'static str,
    pid: Option<i32>,
}

impl ProcTracker {
    fn new(name: &'static str) -> Self {
        Self { name, pid: None }
    }

    fn alive(&mut self) -> bool {
        if self.pid.is_some_and(|p| pid_is(p, self.name)) {
            return true;
        }
        self.pid = find_pid_exact(self.name);
        self.pid.is_some()
    }

    /// Sleep for `total`, returning early (false) once the process is gone.
    fn sleep_while_alive(&mut self, total: Duration) -> bool {
        let deadline = Instant::now() + total;
        loop {
            if !self.alive() {
                return false;
            }
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return true;
            }
            thread::sleep(left.min(Duration::from_millis(100)));
        }
    }
}

fn read_on_ac() -> bool {
    mains_online(Path::new("/sys/class/power_supply")).unwrap_or(true)
}

/// Is any mains adapter online, whatever the firmware calls it (ADP1, AC, ACAD...)?
/// None when the machine has no mains supply at all.
fn mains_online(dir: &Path) -> Option<bool> {
    let read = |p: PathBuf| std::fs::read_to_string(p).unwrap_or_default();
    let mut found = None;
    for e in std::fs::read_dir(dir).ok()?.flatten() {
        if read(e.path().join("type")).trim() == "Mains" {
            if read(e.path().join("online")).trim() == "1" {
                return Some(true);
            }
            found = Some(false);
        }
    }
    found
}

/// System bus connection whose method calls cannot hang a daemon thread forever.
fn system_bus() -> Option<Connection> {
    zbus::blocking::connection::Builder::system()
        .ok()?
        .method_timeout(Duration::from_secs(3))
        .build()
        .ok()
}

fn close_inherited_fds() {
    unsafe {
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
}

fn spawn_detached(prog: &str, args: &[&str]) -> bool {
    let mut cmd = Command::new(expand_home(prog));
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    if let Ok(mut child) = cmd.spawn() {
        thread::spawn(move || {
            let _ = child.wait();
        });
        true
    } else {
        false
    }
}

// ============================================================================
// 1. Auto Night Shift (20:30 - 07:00 -> 4300K warm tint)
// ============================================================================
// quickintosh-ambientd is the only owner of hyprsunset (AGENTS.md rule 7). We
// only tell it about the 20:30 / 07:00 schedule transitions.
fn send_ambientd_cmd(cmd: &str) -> bool {
    let sock_path = runtime_dir().join("quickintosh-ambient").join("cmd.sock");
    if !sock_path.exists() {
        return false;
    }
    UnixDatagram::unbound()
        .and_then(|s| s.send_to(cmd.as_bytes(), &sock_path))
        .is_ok()
}

fn is_night_minute(mins: u32) -> bool {
    !(7 * 60..20 * 60 + 30).contains(&mins)
}

/// Tell ambientd about real sunset / sunrise transitions. No temperature: the
/// user's own warmth setting stays.
fn run_nightshift_loop() {
    // At startup ambientd / NightShift.qml keep the user's persisted state.
    let mut last_night: Option<bool> = None;
    let mut seen_resume = RESUME_GEN.load(Ordering::SeqCst);
    loop {
        let now = Local::now();
        let is_night = is_night_minute(now.hour() * 60 + now.minute());
        // Not delivered (ambientd restarting): try again on the next round.
        if last_night.is_none_or(|last| {
            last != is_night
                && send_ambientd_cmd(if is_night { "nightshift:1" } else { "nightshift:0" })
        }) {
            last_night = Some(is_night);
        }
        sleep_or_resume(Duration::from_secs(300), &mut seen_resume);
    }
}

static RESUME_GEN: AtomicU64 = AtomicU64::new(0);
static RESUME_LOCK: Mutex<()> = Mutex::new(());
static RESUME_WAKE: Condvar = Condvar::new();

fn announce_resume() {
    RESUME_GEN.fetch_add(1, Ordering::SeqCst);
    let _guard = RESUME_LOCK.lock();
    RESUME_WAKE.notify_all();
}

/// Sleep for `total`, or less if the system resumes from suspend: thread::sleep
/// does not count the time asleep, so a long pause would run on after a wake-up.
fn sleep_or_resume(total: Duration, seen_resume: &mut u64) {
    let guard = RESUME_LOCK.lock().unwrap_or_else(|p| p.into_inner());
    let _ = RESUME_WAKE.wait_timeout_while(guard, total, |_| {
        RESUME_GEN.load(Ordering::SeqCst) == *seen_resume
    });
    *seen_resume = RESUME_GEN.load(Ordering::SeqCst);
}

// ============================================================================
// 2. Suspend-Lock (logind PrepareForSleep delay inhibitor via zbus)
// ============================================================================
fn acquire_sleep_inhibitor(conn: &Connection) -> Option<OwnedFd> {
    let reply = conn
        .call_method(
            Some("org.freedesktop.login1"),
            "/org/freedesktop/login1",
            Some("org.freedesktop.login1.Manager"),
            "Inhibit",
            &("sleep", "Quickintosh Lock", "Lock screen before suspend", "delay"),
        )
        .ok()?;
    reply.body().deserialize::<OwnedFd>().ok()
}

fn run_suspend_lock_loop() {
    loop {
        let Some(conn) = system_bus() else {
            thread::sleep(Duration::from_secs(5));
            continue;
        };

        let Ok(rule) = MatchRule::builder()
            .msg_type(zbus::message::Type::Signal)
            .sender("org.freedesktop.login1")
            .and_then(|b| b.interface("org.freedesktop.login1.Manager"))
            .and_then(|b| b.member("PrepareForSleep"))
            .and_then(|b| b.path("/org/freedesktop/login1"))
            .map(|b| b.build())
        else {
            thread::sleep(Duration::from_secs(5));
            continue;
        };

        let Ok(iter) = zbus::blocking::MessageIterator::for_match_rule(rule, &conn, Some(8)) else {
            thread::sleep(Duration::from_secs(5));
            continue;
        };

        // Inhibit only once the signal subscription is live, so a suspend that
        // starts right now cannot slip between the two.
        let mut inhibitor_slot: Option<OwnedFd> = acquire_sleep_inhibitor(&conn);
        if inhibitor_slot.is_none() {
            eprintln!("quickintosh-helperd: logind refused the sleep inhibitor, retrying");
            thread::sleep(Duration::from_secs(5));
            continue;
        }

        for msg in iter {
            let Ok(msg) = msg else { break };
            let Ok(going_to_sleep) = msg.body().deserialize::<bool>() else {
                continue;
            };
            if going_to_sleep {
                // Hold the delay inhibitor until the compositor reports the
                // session as locked, not merely until a hyprlock process
                // exists -- otherwise the desktop can be visible on resume.
                if !hypr_session_locked() {
                    let script = lock_script_path();
                    let mut hyprlock = ProcTracker::new("hyprlock");
                    let mut next_try = Instant::now();
                    // logind's InhibitDelayMaxSec defaults to 5 s; stay under it
                    // in wall time (each query alone can take up to 500 ms).
                    let deadline = Instant::now() + Duration::from_millis(4400);
                    while !hypr_session_locked() && Instant::now() < deadline {
                        // Tried again now and then: a hyprlock that was just unlocked
                        // still runs for a moment, but will not lock any more.
                        if Instant::now() >= next_try && !hyprlock.alive() {
                            next_try = Instant::now() + Duration::from_millis(1000);
                            if let Some(s) = script.to_str() {
                                spawn_detached(s, &[]);
                            }
                        }
                        thread::sleep(Duration::from_millis(50));
                    }
                    // Give hyprlock one frame to paint before the panel sleeps.
                    thread::sleep(Duration::from_millis(120));
                }
                drop(inhibitor_slot.take());
            } else {
                // System just resumed (e.g. lid opened): bump resume generation so
                // the Touch ID watchdog re-arms fprintd cleanly after USB resume,
                // and ensure eDP-1 DPMS is enabled both immediately and after settle.
                announce_resume();
                inhibitor_slot = acquire_sleep_inhibitor(&conn);
                let _ = Command::new(hyprctl_path())
                    .args(["eval", r#"hl.dispatch(hl.dsp.dpms({ action = "enable" }))"#])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status();
                thread::sleep(Duration::from_millis(350));
                let _ = Command::new(hyprctl_path())
                    .args(["eval", r#"hl.dispatch(hl.dsp.dpms({ action = "enable" }))"#])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status();
                // logind may be busy right after a resume. Without the inhibitor the
                // next suspend would not wait for the lock screen.
                if inhibitor_slot.is_none() {
                    inhibitor_slot = acquire_sleep_inhibitor(&conn);
                }
                if inhibitor_slot.is_none() {
                    eprintln!("quickintosh-helperd: lost the sleep inhibitor, reconnecting");
                    break;
                }
            }
        }
        drop(inhibitor_slot);
        thread::sleep(Duration::from_secs(2));
    }
}

// ============================================================================
// 3. Zero-Fork Unix Datagram Brightness Engine ($XDG_RUNTIME_DIR/quickintosh-brightness.sock)
// ============================================================================
const BACKLIGHT_CUR: &str = "/sys/class/backlight/intel_backlight/brightness";
const BACKLIGHT_MAX: &str = "/sys/class/backlight/intel_backlight/max_brightness";

fn read_sysfs_u32(path: &str) -> Option<u32> {
    std::fs::read_to_string(path).ok()?.trim().parse().ok()
}

/// Exact shifted-exponential perceptual brightness curve matching `macos-brightness.sh`,
/// plus authentic MacBook 0% backlight-off step:
///   frac(t) = min + (1 - min) * (exp(k * t) - 1) / (exp(k) - 1), t in [0, 1]
///   TOTAL_STEPS = 24, K = 2.2, MIN_FRAC = 0.01 (min_raw = 240 on max = 24000).
/// Stepping down from min_raw (1%) turns the backlight completely OFF (raw = 0).
/// Stepping up from 0 immediately wakes the screen cleanly to min_raw (1%).
fn compute_shifted_exp_brightness(cur: u32, max: u32, delta_steps: f64) -> u32 {
    if max == 0 {
        return 0;
    }
    const TOTAL_STEPS: f64 = 24.0;
    const K: f64 = 2.2;
    const MIN_FRAC: f64 = 0.01;

    let max_f = max as f64;
    let min_raw = ((max_f * MIN_FRAC + 0.5).floor() as u32).max(1);

    // MacBook backlight-off transitions (0 <-> 1%)
    if cur == 0 {
        if delta_steps <= 0.0 {
            return 0;
        }
        if delta_steps <= 1.05 {
            return min_raw;
        }
        // Multi-step upward jump from 0: consume 1 step to wake to min_raw, apply rest
        return compute_shifted_exp_brightness(min_raw, max, delta_steps - 1.0);
    }
    if delta_steps < 0.0 && cur <= min_raw {
        return 0;
    }

    let ek = K.exp() - 1.0;
    let frac = (cur as f64 / max_f).clamp(MIN_FRAC, 1.0);
    let u = (frac - MIN_FRAC) / (1.0 - MIN_FRAC);
    let t = (1.0 + u * ek).ln() / K;
    let t_new = (t + delta_steps / TOTAL_STEPS).clamp(0.0, 1.0);
    let frac_new = MIN_FRAC + (1.0 - MIN_FRAC) * (((K * t_new).exp() - 1.0) / ek);
    let mut raw = (frac_new * max_f + 0.5).floor() as u32;
    if delta_steps > 0.0 && raw <= cur && cur < max {
        raw = cur.saturating_add(1);
    }
    if delta_steps < 0.0 && raw >= cur && cur > min_raw {
        raw = cur.saturating_sub(1);
    }
    raw.clamp(min_raw, max)
}

/// Parses datagram command into shifted-exponential step delta.
/// - Bare signed numbers (e.g. "+1", "-1", "+0.33", "-0.33", "+5", "-5") are steps out of 24
///   (exact 1:1 match with `macos-brightness.sh`).
/// - Percentage-suffixed numbers (e.g. "+5%", "-5%", "+2%") map directly to % of the curve.
fn parse_brightness_delta(cmd: &str) -> Option<f64> {
    let s = cmd.trim();
    if s.is_empty() {
        return None;
    }
    let val = if let Some(pct_str) = s.strip_suffix('%') {
        (pct_str.trim().parse::<f64>().ok()? * 24.0) / 100.0
    } else {
        s.parse::<f64>().ok()?
    };
    if val.is_finite() {
        Some(val)
    } else {
        None
    }
}

fn resolve_login1_session_path(conn: &Connection) -> OwnedObjectPath {
    // 1. Prefer user's primary local graphical Display session (always owns seat0,
    // even if the daemon was ever restarted from an SSH or systemd --user context).
    if let Ok(reply) = conn.call_method(
        Some("org.freedesktop.login1"),
        "/org/freedesktop/login1/user/self",
        Some("org.freedesktop.DBus.Properties"),
        "Get",
        &("org.freedesktop.login1.User", "Display"),
    ) {
        if let Ok(val) = reply.body().deserialize::<OwnedValue>() {
            if let Ok((_id, path)) = <(String, OwnedObjectPath)>::try_from(val) {
                if path.as_str() != "/" {
                    return path;
                }
            }
        }
    }
    // 2. Fallback to session owning this daemon PID
    if let Ok(reply) = conn.call_method(
        Some("org.freedesktop.login1"),
        "/org/freedesktop/login1",
        Some("org.freedesktop.login1.Manager"),
        "GetSessionByPID",
        &(std::process::id(),),
    ) {
        if let Ok(path) = reply.body().deserialize::<OwnedObjectPath>() {
            if path.as_str() != "/" {
                return path;
            }
        }
    }
    // 3. Final logind alias fallback
    OwnedObjectPath::try_from("/org/freedesktop/login1/session/auto").unwrap()
}

fn apply_brightness_raw(
    conn_slot: &mut Option<Connection>,
    session_path_slot: &mut Option<OwnedObjectPath>,
    raw: u32,
) -> bool {
    for attempt in 0..2 {
        if conn_slot.is_none() {
            *conn_slot = system_bus();
            *session_path_slot = None;
        }
        if let Some(conn) = conn_slot.as_ref() {
            let path = session_path_slot
                .get_or_insert_with(|| resolve_login1_session_path(conn));
            let res = conn.call_method(
                Some("org.freedesktop.login1"),
                path.as_str(),
                Some("org.freedesktop.login1.Session"),
                "SetBrightness",
                &("backlight", "intel_backlight", raw),
            );
            if res.is_ok() {
                return true;
            }
        }
        if attempt == 0 {
            *conn_slot = None;
            *session_path_slot = None;
        }
    }
    // Fallback 1: direct sysfs write if writable
    if std::fs::write(BACKLIGHT_CUR, format!("{}\n", raw)).is_ok() {
        return true;
    }
    // Fallback 2: brightnessctl CLI
    Command::new("/usr/bin/brightnessctl")
        .args(["-q", "-d", "intel_backlight", "set", &raw.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn write_brightness_value_json(val_path: &Path, new_raw: u32, max_raw: u32) {
    if let Some(parent) = val_path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let pct = if max_raw > 0 {
        (new_raw as f64 * 100.0) / (max_raw as f64)
    } else {
        50.0
    };
    let now_secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0);
    let payload = format!(
        "{{\"available\": true, \"value\": {:.3}, \"backend\": \"backlight\", \"at\": {:.6}}}\n",
        pct, now_secs
    );
    // Write in-place (preserving inode) so Quickshell QFileSystemWatcher never loses its watch.
    if let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(val_path)
    {
        let _ = f.write_all(payload.as_bytes());
    }
}

fn run_brightness_socket_loop(runtime: String) {
    let sock_path = PathBuf::from(&runtime).join("quickintosh-brightness.sock");
    let val_path = PathBuf::from(&runtime)
        .join("quickintosh-brightness")
        .join("value.json");

    let sock = loop {
        let _ = std::fs::remove_file(&sock_path);
        match UnixDatagram::bind(&sock_path) {
            Ok(s) => break s,
            Err(e) => {
                eprintln!("quickintosh-helperd: cannot bind {}: {e}", sock_path.display());
                thread::sleep(Duration::from_secs(10));
            }
        }
    };

    // Pre-warm system D-Bus connection and logind session path so even the first press is <1ms
    let mut dbus_conn = system_bus();
    let mut session_path = dbus_conn.as_ref().map(resolve_login1_session_path);
    let mut cached_max = read_sysfs_u32(BACKLIGHT_MAX).unwrap_or(0);
    let mut buf = [0u8; 64];
    let mut deltas: Vec<f64> = Vec::new();

    loop {
        let Ok(n) = sock.recv(&mut buf) else {
            thread::sleep(Duration::from_millis(50));
            continue;
        };
        deltas.clear();
        deltas.extend(parse_brightness_datagram(&buf[..n]));
        // Fold everything already queued into one write, so a held key never
        // keeps moving the backlight after it is released.
        while deltas.len() < 64 {
            let n = unsafe {
                libc::recv(sock.as_raw_fd(), buf.as_mut_ptr().cast(), buf.len(), libc::MSG_DONTWAIT)
            };
            if n < 0 {
                break;
            }
            deltas.extend(parse_brightness_datagram(&buf[..n as usize]));
        }
        if deltas.is_empty() {
            continue;
        }

        if cached_max == 0 {
            cached_max = read_sysfs_u32(BACKLIGHT_MAX).unwrap_or(0);
        }
        let max_raw = cached_max;
        let Some(cur_raw) = read_sysfs_u32(BACKLIGHT_CUR) else {
            continue;
        };
        if max_raw == 0 {
            continue;
        }

        let new_raw = fold_brightness_steps(cur_raw, max_raw, &deltas);
        if apply_brightness_raw(&mut dbus_conn, &mut session_path, new_raw) {
            write_brightness_value_json(&val_path, new_raw, max_raw);
        }
    }
}

fn parse_brightness_datagram(raw: &[u8]) -> Option<f64> {
    parse_brightness_delta(std::str::from_utf8(raw).ok()?)
}

/// Apply queued steps one after another (the 0 <-> 1% backlight-off step makes
/// this different from applying their sum).
fn fold_brightness_steps(cur: u32, max: u32, deltas: &[f64]) -> u32 {
    deltas
        .iter()
        .fold(cur, |raw, &d| compute_shifted_exp_brightness(raw, max, d))
}

// ============================================================================
// 4. Low Battery Alerts (15% / 7%) + Auto 60Hz<->40Hz + AC Chime
//    (Intel RAPL limits are owned exclusively by run_fan_curve_loop below.)
// ============================================================================
const POWER_PLUG_CHIME_FALLBACK: &str = "/usr/share/sounds/freedesktop/stereo/power-plug.oga";

fn resolve_sound_path(name: &str, fallback: &str) -> Option<String> {
    let custom = home_dir().join(".local/share/quickintosh/sounds").join(name);
    if custom.exists() {
        return Some(custom.to_string_lossy().into_owned());
    }
    if Path::new(fallback).exists() {
        return Some(fallback.to_string());
    }
    None
}

fn play_sound(name: &str, fallback: &str, volume: &str) {
    let Some(path) = resolve_sound_path(name, fallback) else {
        return;
    };
    if !spawn_detached("pw-play", &["--volume", volume, &path]) {
        let _ = spawn_detached("paplay", &[&path]);
    }
}

fn play_ac_plug_chime() {
    play_sound("power-plug.wav", POWER_PLUG_CHIME_FALLBACK, "0.65");
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum BatteryAlert {
    Low,
    Critical,
}

/// One alert per threshold per discharge. Only external power re-arms them: the
/// firmware also reports "Unknown" / "Not charging" for a moment on battery.
#[derive(Default)]
struct BatteryAlerts {
    warned_low: bool,
    warned_critical: bool,
}

impl BatteryAlerts {
    fn step(&mut self, on_ac: bool, status: &str, cap: i32) -> Option<BatteryAlert> {
        if status != "Discharging" {
            if on_ac {
                *self = Self::default();
            }
            return None;
        }
        if cap <= 7 && !self.warned_critical {
            self.warned_critical = true;
            self.warned_low = true;
            return Some(BatteryAlert::Critical);
        }
        if cap <= 15 && !self.warned_low {
            self.warned_low = true;
            return Some(BatteryAlert::Low);
        }
        None
    }
}

/// Kernel uevent socket, so plugging in the charger is noticed at once instead
/// of at the next 15 s poll. Unprivileged processes may listen to group 1.
fn open_uevent_socket() -> Option<std::os::fd::OwnedFd> {
    unsafe {
        let fd = libc::socket(
            libc::AF_NETLINK,
            libc::SOCK_DGRAM | libc::SOCK_CLOEXEC | libc::SOCK_NONBLOCK,
            libc::NETLINK_KOBJECT_UEVENT,
        );
        if fd < 0 {
            return None;
        }
        let fd = std::os::fd::OwnedFd::from_raw_fd(fd);
        let mut addr: libc::sockaddr_nl = std::mem::zeroed();
        addr.nl_family = libc::AF_NETLINK as libc::sa_family_t;
        addr.nl_groups = 1;
        let rc = libc::bind(
            fd.as_raw_fd(),
            (&addr as *const libc::sockaddr_nl).cast(),
            std::mem::size_of::<libc::sockaddr_nl>() as libc::socklen_t,
        );
        (rc == 0).then_some(fd)
    }
}

fn uevent_is_power_supply(msg: &[u8]) -> bool {
    msg.split(|&b| b == 0).any(|kv| kv == b"SUBSYSTEM=power_supply")
}

/// Wait until a file descriptor is readable. False on timeout or error.
fn poll_readable(fd: RawFd, timeout: Duration) -> bool {
    let mut pfd = libc::pollfd { fd, events: libc::POLLIN, revents: 0 };
    let ms = timeout.as_millis().min(i32::MAX as u128) as i32;
    unsafe { libc::poll(&mut pfd, 1, ms) > 0 && pfd.revents & libc::POLLIN != 0 }
}

/// Sleep for `timeout`, or less if a power_supply uevent arrives.
fn wait_for_power_event(sock: Option<RawFd>, timeout: Duration) {
    let deadline = Instant::now() + timeout;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return;
        }
        let Some(fd) = sock else {
            thread::sleep(left);
            return;
        };
        if !poll_readable(fd, left) {
            thread::sleep(deadline.saturating_duration_since(Instant::now()));
            return;
        }
        let mut buf = [0u8; 4096];
        let mut relevant = false;
        loop {
            let n = unsafe { libc::recv(fd, buf.as_mut_ptr().cast(), buf.len(), 0) };
            if n < 0 {
                // ENOBUFS: events were dropped, so look at the power state anyway.
                relevant |= std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOBUFS);
                break;
            }
            relevant |= uevent_is_power_supply(&buf[..n as usize]);
        }
        if relevant {
            // Let the driver finish updating every power_supply attribute.
            thread::sleep(Duration::from_millis(150));
            return;
        }
    }
}

fn run_power_and_battery_loop() {
    const PERIOD: Duration = Duration::from_secs(15);
    let mut alerts = BatteryAlerts::default();
    let mut last_ac: Option<bool> = None;
    let mut last_tinycast_check: Option<Instant> = None;
    let tinycast_bin = home_dir().join(".local/bin/tinycast-rs");
    let mut gone_checks = 0u32;
    let mut tinycast = ProcTracker::new("tinycast-rs");
    let uevents = open_uevent_socket();

    loop {
        let on_ac = read_on_ac();

        // Play macOS-style chime when power adapter is plugged in.
        // Do NOT force-override the user's chosen Energy Mode / refresh rate on
        // AC plug/unplug (RAPL limits already adapt automatically in run_fan_curve_loop).
        if last_ac == Some(false) && on_ac {
            play_ac_plug_chime();
        }
        last_ac = Some(on_ac);

        // Lightweight tinycast-rs watchdog: keep zero-fork Tinycast triggers alive
        if last_tinycast_check.is_none_or(|t| t.elapsed() >= PERIOD) {
            last_tinycast_check = Some(Instant::now());
            // After a logout: stop, or we would restart tinycast for ever and
            // hold up every suspend to lock a session that is over.
            gone_checks = if compositor_gone() { gone_checks + 1 } else { 0 };
            if gone_checks >= 2 {
                eprintln!("quickintosh-helperd: compositor gone, exiting");
                unsafe { libc::kill(libc::getpid(), libc::SIGTERM) };
                return;
            }
            if !tinycast.alive() && tinycast_bin.exists() {
                if let Some(bin_str) = tinycast_bin.to_str() {
                    spawn_detached(bin_str, &[]);
                }
            }
        }

        let status = std::fs::read_to_string("/sys/class/power_supply/BAT0/status")
            .unwrap_or_default();
        let cap: i32 = std::fs::read_to_string("/sys/class/power_supply/BAT0/capacity")
            .ok()
            .and_then(|s| s.trim().parse().ok())
            .unwrap_or(100);
        match alerts.step(on_ac, status.trim(), cap) {
            Some(BatteryAlert::Critical) => {
                spawn_detached(
                    "notify-send",
                    &[
                        "-u",
                        "critical",
                        "-a",
                        "Battery",
                        "Critically Low Battery",
                        &format!("{}% remaining — plug in power adapter soon.", cap),
                    ],
                );
            }
            Some(BatteryAlert::Low) => {
                spawn_detached(
                    "notify-send",
                    &[
                        "-u",
                        "normal",
                        "-a",
                        "Battery",
                        "Low Battery",
                        &format!("{}% remaining — plug in power adapter or enable Low Power Mode.", cap),
                    ],
                );
            }
            None => {}
        }
        wait_for_power_event(uevents.as_ref().map(|f| f.as_raw_fd()), PERIOD);
    }
}

// ============================================================================
// 6. AirPods-Style Auto-Pause Media on Headphones Disconnect (pactl subscribe)
// ============================================================================
fn is_headphone_sink(sink: &str) -> bool {
    let low = sink.to_lowercase();
    low.contains("bluez") || low.contains("headphone") || low.contains("headset")
}

/// A `pactl subscribe` line after which the output device may have changed. Not
/// "sink-input": that is a stream, and one ends with every volume-key sound.
fn may_change_output(line: &str) -> bool {
    line.contains("on server") || line.contains("remove' on sink #")
}

/// Decides when a default-sink change means "the headphones just went away".
/// The default may switch to the speakers slightly before the old sink is
/// removed, so a headphone sink that is still listed is remembered briefly.
#[derive(Default)]
struct AutoPause {
    default_sink: String,
    leaving: Option<(String, Instant)>,
}

impl AutoPause {
    const LEAVE_WINDOW: Duration = Duration::from_secs(3);

    fn new(default_sink: String) -> Self {
        Self { default_sink, leaving: None }
    }

    /// Feed the current default sink. True when playback should be paused.
    fn update(&mut self, current: &str, now: Instant, sink_present: impl Fn(&str) -> bool) -> bool {
        // No default sink at all: the audio server is restarting. Not a disconnect.
        if current.is_empty() {
            return false;
        }
        if current != self.default_sink {
            let old = std::mem::replace(&mut self.default_sink, current.to_string());
            self.leaving = (is_headphone_sink(&old) && !is_headphone_sink(current)).then_some((old, now));
        }
        let Some((old, since)) = &self.leaving else {
            return false;
        };
        if now.duration_since(*since) > Self::LEAVE_WINDOW {
            // Still connected: the user simply picked another output.
            self.leaving = None;
            return false;
        }
        if sink_present(old) {
            return false;
        }
        self.leaving = None;
        true
    }
}

fn run_headphone_autopause_loop() {
    // LC_ALL=C: the `pactl subscribe` / `playerctl` words matched below are translated otherwise.
    let get_default_sink = || -> String {
        Command::new("pactl")
            .env("LC_ALL", "C")
            .arg("get-default-sink")
            .stderr(Stdio::null())
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
            .unwrap_or_default()
    };
    let sink_present = |name: &str| -> bool {
        Command::new("pactl")
            .env("LC_ALL", "C")
            .args(["list", "short", "sinks"])
            .stderr(Stdio::null())
            .output()
            .map(|o| {
                String::from_utf8_lossy(&o.stdout)
                    .lines()
                    .any(|l| l.split_whitespace().nth(1) == Some(name))
            })
            .unwrap_or(false)
    };

    let mut state = AutoPause::new(get_default_sink());
    loop {
        let mut cmd = Command::new("pactl");
        cmd.arg("subscribe")
            .env("LC_ALL", "C")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        unsafe {
            cmd.pre_exec(|| {
                // Ensure pactl subscribe ALWAYS terminates cleanly if quickintosh-helperd exits/restarts
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                Ok(())
            });
        }
        if let Ok(mut child) = cmd.spawn() {
            if let Some(stdout) = child.stdout.take() {
                // map_while: a persistent read error must end the loop, not spin in it.
                for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                    if !may_change_output(&line) {
                        continue;
                    }
                    if state.update(&get_default_sink(), Instant::now(), sink_present) {
                        pause_media_after_headphone_loss();
                    }
                }
            }
            let _ = child.kill();
            let _ = child.wait();
        }
        thread::sleep(Duration::from_secs(3));
    }
}

fn pause_media_after_headphone_loss() {
    // Check if anything is currently playing before pausing
    let playing = Command::new("playerctl")
        .env("LC_ALL", "C")
        .args(["-a", "status"])
        .stderr(Stdio::null())
        .output()
        .ok()
        .map(|o| String::from_utf8_lossy(&o.stdout).contains("Playing"))
        .unwrap_or(false);
    if !playing {
        return;
    }
    let _ = Command::new("playerctl")
        .args(["-a", "pause"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    spawn_detached(
        "notify-send",
        &[
            "-a",
            "Audio",
            "-t",
            "2500",
            "Headphones Disconnected",
            "Media automatically paused to protect speakers.",
        ],
    );
}

// ============================================================================
// 7. Tinycast Countdown Timer Watcher (rings with chime + notification)
// ============================================================================
#[derive(Debug, Default, PartialEq)]
struct TimerScan {
    fired: Vec<String>,
    remaining: Vec<Value>,
    next_end: Option<i64>,
    /// Entries were removed, so the file must be rewritten.
    changed: bool,
}

fn scan_timers(items: Vec<Value>, now: i64) -> TimerScan {
    let mut out = TimerScan::default();
    for item in items {
        let ends = item
            .get("ends_at")
            .and_then(|v| v.as_i64().or_else(|| v.as_f64().map(|f| f.ceil() as i64)))
            .unwrap_or(0);
        if ends <= 0 {
            out.changed = true; // malformed: could never ring
        } else if now >= ends {
            out.changed = true;
            out.fired.push(
                item.get("label")
                    .and_then(|v| v.as_str())
                    .unwrap_or("Timer")
                    .to_string(),
            );
        } else {
            out.next_end = Some(out.next_end.map_or(ends, |n| n.min(ends)));
            out.remaining.push(item);
        }
    }
    out
}

/// Exclusive lock shared with tinycast-rs around every read-modify-write of
/// tinycast-timers.json, so a timer added while another rings is never lost.
fn lock_timers(dir: &Path) -> Option<std::fs::File> {
    let f = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(dir.join("tinycast-timers.lock"))
        .ok()?;
    (unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX) } == 0).then_some(f)
}

/// Remove and return the timers that are due. None when there is no timer file.
fn take_due_timers(dir: &Path, now: i64) -> Option<TimerScan> {
    let path = dir.join("tinycast-timers.json");
    let _lock = lock_timers(dir);
    let raw = std::fs::read_to_string(&path).ok()?;
    let scan = scan_timers(serde_json::from_str(&raw).unwrap_or_default(), now);
    if scan.changed {
        if scan.remaining.is_empty() {
            let _ = std::fs::remove_file(&path);
        } else if let Ok(s) = serde_json::to_string(&scan.remaining) {
            let tmp = dir.join("tinycast-timers.json.tmp");
            if std::fs::write(&tmp, s).is_ok() {
                let _ = std::fs::rename(&tmp, &path);
            }
        }
    }
    Some(scan)
}

fn run_timer_watcher_loop() {
    use std::os::unix::fs::MetadataExt;
    const IDLE_POLL: Duration = Duration::from_secs(2);
    let dir = runtime_dir();
    let path = dir.join("tinycast-timers.json");
    let mut seen: Option<(u64, i64, i64)> = None;
    let mut next_end: Option<i64> = None;
    loop {
        let stamp = std::fs::metadata(&path)
            .ok()
            .map(|m| (m.ino(), m.mtime(), m.mtime_nsec()));
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);
        // Parse only when the file changed or a timer is due.
        if stamp != seen || next_end.is_some_and(|e| now >= e as f64) {
            seen = stamp;
            let scan = take_due_timers(&dir, now as i64).unwrap_or_default();
            next_end = scan.next_end;
            if !scan.fired.is_empty() {
                play_sound(
                    "alarm.wav",
                    "/usr/share/sounds/freedesktop/stereo/complete.oga",
                    "0.70",
                );
            }
            for lbl in &scan.fired {
                // "--": a label such as "-5 eggs" is text, not an option.
                spawn_detached(
                    "notify-send",
                    &["-u", "critical", "-a", "Timer", "--", "Timer Done", lbl],
                );
            }
        }
        let until_next = next_end
            .map(|e| Duration::from_secs_f64((e as f64 - now).clamp(0.05, 2.0)))
            .unwrap_or(IDLE_POLL);
        thread::sleep(until_next.min(IDLE_POLL));
    }
}

// ============================================================================
// 8. Native Fan Curve & Set-Speed Controller (EC PWM + hp-wmi + RAPL + 93C Failsafe)
// ============================================================================
#[derive(Debug, Clone, Deserialize)]
struct CurvePoint {
    temp_c: f64,
    speed_pct: f64,
}

#[derive(Debug, Clone, Deserialize, Default)]
struct EcFanConfig {
    #[serde(default)]
    enabled: bool,
    write_reg: Option<u16>,
    read_reg: Option<u16>,
    mode_reg: Option<u16>,
    mode_manual_val: Option<u8>,
    mode_auto_val: Option<u8>,
    #[serde(default)]
    min_val: u8,
    #[serde(default = "default_255")]
    max_val: u8,
    #[serde(default)]
    invert: bool,
}

fn default_255() -> u8 {
    255
}

#[derive(Debug, Clone, Deserialize)]
struct FanCurveConfig {
    #[serde(default = "default_mode")]
    mode: String,
    manual_percent: Option<u8>,
    #[serde(default)]
    ec: EcFanConfig,
    #[serde(default)]
    curves: HashMap<String, Vec<CurvePoint>>,
    #[serde(default = "default_hyst")]
    hysteresis_c: f64,
    #[serde(default = "default_failsafe")]
    failsafe_temp_c: f64,
}

fn default_mode() -> String {
    "auto".into()
}
fn default_hyst() -> f64 {
    3.0
}
fn default_failsafe() -> f64 {
    93.0
}

impl Default for FanCurveConfig {
    fn default() -> Self {
        Self {
            mode: default_mode(),
            manual_percent: None,
            ec: EcFanConfig::default(),
            curves: HashMap::new(),
            hysteresis_c: default_hyst(),
            failsafe_temp_c: default_failsafe(),
        }
    }
}

/// Single-owner Intel RAPL power envelope (micro-watts) for HP ENVY 13 CometLake-U.
/// PL1 is strictly capped at 25 W (Intel cTDP-up ceiling).
fn target_rapl_uw(on_ac: bool, mode: &str, failsafe_active: bool) -> (u32, u32) {
    if !on_ac {
        return if mode == "silent" {
            (9_000_000, 15_000_000)
        } else {
            (12_000_000, 18_000_000)
        };
    }
    if failsafe_active {
        return (15_000_000, 22_000_000);
    }
    match mode {
        "silent" => (15_000_000, 22_000_000),
        "performance" | "max" => (25_000_000, 35_000_000),
        _ => (22_000_000, 30_000_000),
    }
}

fn write_rapl_limits(pl1_uw: u32, pl2_uw: u32) -> bool {
    let ok1 = std::fs::write(
        "/sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw",
        format!("{pl1_uw}\n"),
    )
    .is_ok();
    let ok2 = std::fs::write(
        "/sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw",
        format!("{pl2_uw}\n"),
    )
    .is_ok();
    ok1 && ok2
}

fn interpolate_curve(pts: &[CurvePoint], temp_c: f64) -> f64 {
    if pts.is_empty() {
        return 50.0;
    }
    if temp_c <= pts[0].temp_c {
        return pts[0].speed_pct.clamp(0.0, 100.0);
    }
    for win in pts.windows(2) {
        let a = &win[0];
        let b = &win[1];
        if temp_c <= b.temp_c {
            let span = (b.temp_c - a.temp_c).max(0.1);
            let t = ((temp_c - a.temp_c) / span).clamp(0.0, 1.0);
            return (a.speed_pct + (b.speed_pct - a.speed_pct) * t).clamp(0.0, 100.0);
        }
    }
    pts.last().unwrap().speed_pct.clamp(0.0, 100.0)
}

fn ec_write_byte(reg: u16, val: u8) -> bool {
    let Ok(mut f) = OpenOptions::new()
        .read(true)
        .write(true)
        .open("/sys/kernel/debug/ec/ec0/io")
    else {
        return false;
    };
    if f.seek(SeekFrom::Start(reg as u64)).is_err() {
        return false;
    }
    f.write_all(&[val]).is_ok()
}

fn ec_read_byte(reg: u16) -> Option<u8> {
    let mut f = OpenOptions::new()
        .read(true)
        .open("/sys/kernel/debug/ec/ec0/io")
        .ok()?;
    f.seek(SeekFrom::Start(reg as u64)).ok()?;
    let mut b = [0u8; 1];
    f.read_exact(&mut b).ok()?;
    Some(b[0])
}

fn pct_to_ec_val(pct: f64, ec: &EcFanConfig) -> u8 {
    let frac = (pct / 100.0).clamp(0.0, 1.0);
    let f = if ec.invert { 1.0 - frac } else { frac };
    let lo = ec.min_val as f64;
    let hi = ec.max_val as f64;
    (lo + (hi - lo) * f).round().clamp(0.0, 255.0) as u8
}

const HP_WMI_HWMON: &str = "/sys/devices/platform/hp-wmi/hwmon";
/// hp-wmi `pwm1_enable` values.
const PWM_MAX: &str = "0\n";
const PWM_BIOS_AUTO: &str = "2\n";

fn find_hp_fan_pwm() -> Option<PathBuf> {
    find_hp_fan_pwm_in(Path::new(HP_WMI_HWMON))
}

fn find_hp_fan_pwm_in(dir: &Path) -> Option<PathBuf> {
    let rd = std::fs::read_dir(dir).ok()?;
    for e in rd.flatten() {
        let p = e.path().join("pwm1_enable");
        if p.exists() {
            return Some(p);
        }
    }
    None
}

fn write_hp_fan_pwm(cached_pwm: &mut Option<PathBuf>, value: &str) -> bool {
    if let Some(ref p) = cached_pwm {
        if std::fs::write(p, value).is_ok() {
            return true;
        }
        *cached_pwm = None;
    }
    if let Some(p) = find_hp_fan_pwm() {
        if std::fs::write(&p, value).is_ok() {
            *cached_pwm = Some(p);
            return true;
        }
    }
    false
}

fn resolve_cpu_temp_path() -> Option<PathBuf> {
    // 1. Prefer x86_pkg_temp thermal zone
    if let Ok(rd) = std::fs::read_dir("/sys/class/thermal") {
        for e in rd.flatten() {
            let p = e.path();
            if let Ok(t) = std::fs::read_to_string(p.join("type")) {
                if t.trim() == "x86_pkg_temp" {
                    let temp_path = p.join("temp");
                    if temp_path.exists() {
                        return Some(temp_path);
                    }
                }
            }
        }
    }
    // 2. Fallback to coretemp hwmon sensor
    if let Ok(rd) = std::fs::read_dir("/sys/class/hwmon") {
        for e in rd.flatten() {
            let p = e.path();
            if let Ok(name) = std::fs::read_to_string(p.join("name")) {
                if name.trim() == "coretemp" {
                    let temp_path = p.join("temp1_input");
                    if temp_path.exists() {
                        return Some(temp_path);
                    }
                }
            }
        }
    }
    // 3. Final fallback to thermal_zone0
    let fallback = PathBuf::from("/sys/class/thermal/thermal_zone0/temp");
    if fallback.exists() {
        Some(fallback)
    } else {
        None
    }
}

fn read_temp_c_from_path(path: &Path) -> Option<f64> {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| s.trim().parse::<f64>().ok())
        .map(|mc| mc / 1000.0)
        // A sensor that reads 0 or nonsense is a broken sensor, not a cool CPU.
        .filter(|c| (1.0..=130.0).contains(c))
}

fn read_cached_cpu_pkg_temp_c(cached_path: &mut Option<PathBuf>) -> Option<f64> {
    if let Some(ref path) = cached_path {
        if let Some(temp) = read_temp_c_from_path(path) {
            return Some(temp);
        }
        *cached_path = None;
    }
    if let Some(path) = resolve_cpu_temp_path() {
        if let Some(temp) = read_temp_c_from_path(&path) {
            *cached_path = Some(path);
            return Some(temp);
        }
    }
    None
}

fn round_temp_half_c(temp_c: f64) -> f64 {
    (temp_c * 2.0).round() / 2.0
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PwmState {
    Auto,
    Max,
}

impl PwmState {
    fn sysfs(self) -> &'static str {
        match self {
            PwmState::Auto => PWM_BIOS_AUTO,
            PwmState::Max => PWM_MAX,
        }
    }
}

/// hp-wmi only knows "Max" and "BIOS Auto": engage Max at >= 80% demand, release
/// it at <= 65%. In between keep the current state; when it is unknown (daemon
/// start, resume) pick Auto, so a Max left behind by a crash gets released.
fn hp_wmi_curve_target(pct: u8, last: Option<PwmState>) -> PwmState {
    match pct {
        80.. => PwmState::Max,
        0..=65 => PwmState::Auto,
        _ => last.unwrap_or(PwmState::Auto),
    }
}

/// The fan loop holds this lock while it writes, so a shutdown can neither
/// interleave with a cycle nor be overwritten by one that starts later.
#[derive(Default)]
struct FanGate {
    stopping: bool,
}

static FAN_GATE: Mutex<FanGate> = Mutex::new(FanGate { stopping: false });

/// EC (mode register, automatic value) to write back while the EC is in manual
/// mode. Not inside the gate: a panic or a hung firmware call in the fan loop
/// keeps the gate locked, and the fan must be released even then.
struct EcUndo(AtomicU32);

impl EcUndo {
    const SET: u32 = 1 << 31;

    const fn new() -> Self {
        Self(AtomicU32::new(0))
    }

    fn set(&self, reg: u16, val: u8) {
        self.0.store(Self::SET | (reg as u32) << 8 | val as u32, Ordering::SeqCst);
    }

    fn get(&self) -> Option<(u16, u8)> {
        let v = self.0.load(Ordering::SeqCst);
        (v & Self::SET != 0).then_some(((v >> 8) as u16, v as u8))
    }

    fn clear(&self) {
        self.0.store(0, Ordering::SeqCst);
    }
}

static EC_UNDO: EcUndo = EcUndo::new();

fn lock_fan_gate(max_wait: Duration) -> Option<MutexGuard<'static, FanGate>> {
    let deadline = Instant::now() + max_wait;
    loop {
        match FAN_GATE.try_lock() {
            Ok(g) => return Some(g),
            Err(TryLockError::Poisoned(p)) => return Some(p.into_inner()),
            Err(TryLockError::WouldBlock) if Instant::now() < deadline => {
                thread::sleep(Duration::from_millis(5));
            }
            Err(TryLockError::WouldBlock) => return None,
        }
    }
}

/// Hand the fan back to the firmware for good. Without this, stopping helperd in
/// Max or EC-manual mode would leave the fan pinned with nobody watching the CPU.
fn release_fan_to_bios(max_wait: Duration) {
    if let Some(mut g) = lock_fan_gate(max_wait) {
        g.stopping = true;
        // Never unlock again: the fan loop must not start another cycle.
        std::mem::forget(g);
    }
    if let Some((reg, val)) = EC_UNDO.get() {
        ec_write_byte(reg, val);
    }
    if let Some(p) = find_hp_fan_pwm() {
        if let Err(e) = std::fs::write(&p, PWM_BIOS_AUTO) {
            eprintln!("quickintosh-helperd: cannot restore BIOS fan control: {e}");
        }
    }
}

/// Put the EC in manual mode, remembering how to undo it first.
fn ec_enter_manual(ec: &EcFanConfig, undo: &EcUndo) -> bool {
    let (Some(mreg), Some(mval)) = (ec.mode_reg, ec.mode_manual_val) else {
        return true; // no mode register: the duty register works on its own
    };
    // Without an automatic value there is no way back, so never go manual.
    let Some(aval) = ec.mode_auto_val else {
        return false;
    };
    undo.set(mreg, aval);
    ec_write_byte(mreg, mval)
}

fn ec_leave_manual(undo: &EcUndo) {
    if let Some((reg, val)) = undo.get() {
        if ec_write_byte(reg, val) {
            undo.clear();
        }
    }
}

/// Drive the fan through the EC. False when the EC did not take it: then it is
/// put back in automatic mode, never left in manual mode with an old duty.
fn ec_drive(ec: &EcFanConfig, wreg: u16, pct: f64, undo: &EcUndo) -> bool {
    if ec_enter_manual(ec, undo) && ec_write_byte(wreg, pct_to_ec_val(pct, ec)) {
        return true;
    }
    ec_leave_manual(undo);
    false
}

/// Curves come from a hand-edited file: drop non-finite points, sort by temperature.
fn normalize_curves(cfg: &mut FanCurveConfig) {
    for pts in cfg.curves.values_mut() {
        pts.retain(|p| p.temp_c.is_finite() && p.speed_pct.is_finite());
        pts.sort_by(|a, b| a.temp_c.total_cmp(&b.temp_c));
    }
}

/// False only when the kernel reports limits that differ from ours by > 0.5 W.
fn rapl_limits_match(want: (u32, u32)) -> bool {
    let near = |n: u8, want: u32| {
        read_sysfs_u32(&format!("/sys/class/powercap/intel-rapl:0/constraint_{n}_power_limit_uw"))
            .is_none_or(|cur| cur.abs_diff(want) <= 500_000)
    };
    near(0, want.0) && near(1, want.1)
}

fn run_fan_curve_loop() {
    let cfg_path = home_dir().join(".config/quickintosh/fan-curve.json");
    let state_path = &runtime_dir().join("quickintosh-fan-state.json");
    let mut cached_cfg: Option<FanCurveConfig> = None;
    let mut cached_cfg_mtime: Option<SystemTime> = None;
    let mut cached_temp_path: Option<PathBuf> = resolve_cpu_temp_path();
    let mut cached_pwm_path: Option<PathBuf> = find_hp_fan_pwm();
    let mut last_state_json = String::new();
    let mut filtered_temp: f64 = 50.0;
    let mut last_pwm_state: Option<PwmState> = None;
    let mut last_pwm_write = Instant::now();
    let mut last_rapl_check = Instant::now();
    let mut seen_resume = RESUME_GEN.load(Ordering::SeqCst);
    let mut failsafe_active = false;
    let mut hot_streak: u8 = 0;
    let mut last_mode = String::new();
    let mut last_rapl: Option<(u32, u32)> = None;
    let mut temp_read_failures: u32 = 0;
    let mut ec_checked = false;
    let fallback_cfg = FanCurveConfig::default();

    loop {
        let cur_mtime = std::fs::metadata(&cfg_path)
            .and_then(|m| m.modified())
            .ok();
        match cur_mtime {
            None => {
                cached_cfg = None;
                cached_cfg_mtime = None;
            }
            Some(mtime) => {
                if cached_cfg.is_none() || cached_cfg_mtime != Some(mtime) {
                    if let Some(mut parsed) = std::fs::read_to_string(&cfg_path)
                        .ok()
                        .and_then(|s| serde_json::from_str::<FanCurveConfig>(&s).ok())
                    {
                        normalize_curves(&mut parsed);
                        cached_cfg = Some(parsed);
                        cached_cfg_mtime = Some(mtime);
                    }
                }
            }
        }
        // Never skip the thermal failsafe or RAPL limits if fan-curve.json is missing/invalid.
        let cfg = cached_cfg.as_ref().unwrap_or(&fallback_cfg);

        // Suspend, hibernation and lid events can reset the fan mode and power
        // limits behind our back: forget what we wrote and apply it all again.
        let cur_resume = RESUME_GEN.load(Ordering::SeqCst);
        if cur_resume != seen_resume {
            seen_resume = cur_resume;
            last_rapl = None;
            last_pwm_state = None;
        }

        // An unreadable sensor must never look "cool": after 3 consecutive
        // failed reads, treat it as failsafe temperature (fans to max).
        let failsafe_c = cfg.failsafe_temp_c.clamp(80.0, 95.0);
        let raw_temp = match read_cached_cpu_pkg_temp_c(&mut cached_temp_path) {
            Some(t) => {
                temp_read_failures = 0;
                t
            }
            None => {
                temp_read_failures = temp_read_failures.saturating_add(1);
                cached_temp_path = resolve_cpu_temp_path();
                if temp_read_failures >= 3 { failsafe_c } else { filtered_temp }
            }
        };
        // Asymmetric hysteresis smoothing: fast response rising, smooth decay falling
        let hyst = cfg.hysteresis_c.clamp(1.0, 10.0);
        if raw_temp > filtered_temp || filtered_temp - raw_temp >= hyst {
            filtered_temp = raw_temp;
        }

        let mode = cfg.mode.to_lowercase();
        let mode_changed = mode != last_mode;
        last_mode = mode.clone();

        // Debounced hard thermal safety override: require 3 consecutive polls (~6-9s sustained heat)
        if raw_temp >= failsafe_c {
            hot_streak = hot_streak.saturating_add(1);
            if hot_streak >= 3 && !failsafe_active {
                failsafe_active = true;
                spawn_detached(
                    "notify-send",
                    &[
                        "-u",
                        "critical",
                        "-a",
                        "Fan Control",
                        "Thermal Failsafe Engaged",
                        &format!(
                            "CPU sustained {:.0}°C — overriding fan to 100% Max Cooling.",
                            raw_temp
                        ),
                    ],
                );
            }
        } else {
            hot_streak = 0;
            if failsafe_active && raw_temp <= (failsafe_c - 12.0) {
                failsafe_active = false;
            }
        }

        // Single-owner RAPL power envelope across AC/battery, fan mode, and thermal failsafe.
        let desired_rapl = target_rapl_uw(read_on_ac(), &mode, failsafe_active);
        // The firmware may rewrite the limits (charger events, thermal tables).
        if last_rapl_check.elapsed() >= Duration::from_secs(30) {
            last_rapl_check = Instant::now();
            if last_rapl.is_some_and(|want| !rapl_limits_match(want)) {
                last_rapl = None;
            }
        }
        if last_rapl != Some(desired_rapl) && write_rapl_limits(desired_rapl.0, desired_rapl.1) {
            last_rapl = Some(desired_rapl);
        }

        let Some(gate) = lock_fan_gate(Duration::from_secs(1)) else {
            // Only a shutdown keeps the gate: helperd is exiting.
            return;
        };
        if gate.stopping {
            return;
        }
        // A helperd that was killed may have left the EC in manual mode.
        if !ec_checked && cfg.ec.enabled {
            ec_checked = true;
            if let (Some(mreg), Some(aval)) = (cfg.ec.mode_reg, cfg.ec.mode_auto_val) {
                EC_UNDO.set(mreg, aval);
            }
        }
        // EC control was switched off in the config while the EC was in manual mode.
        if !cfg.ec.enabled {
            ec_leave_manual(&EC_UNDO);
        }
        let ec_reg = cfg.ec.write_reg.filter(|_| cfg.ec.enabled);
        let (target_pct, backend): (Option<u8>, &'static str) = if failsafe_active || mode == "max" {
            // Maximum cooling via hp-wmi AND EC if enabled
            if write_hp_fan_pwm(&mut cached_pwm_path, PWM_MAX) {
                last_pwm_state = Some(PwmState::Max);
                last_pwm_write = Instant::now();
            }
            let ec_ok = ec_reg.is_some_and(|wreg| ec_drive(&cfg.ec, wreg, 100.0, &EC_UNDO));
            (Some(100), if ec_ok { "ec+hp-wmi" } else { "hp-wmi" })
        } else if mode == "auto" {
            if (mode_changed || last_pwm_state != Some(PwmState::Auto))
                && write_hp_fan_pwm(&mut cached_pwm_path, PWM_BIOS_AUTO)
            {
                last_pwm_state = Some(PwmState::Auto);
            }
            // Retried every cycle until the EC accepts it.
            ec_leave_manual(&EC_UNDO);
            (None, "bios-auto")
        } else {
            // Manual % or named multi-point curve (silent / balanced / performance)
            let pct_f = if mode == "manual" {
                cfg.manual_percent.unwrap_or(50).min(100) as f64
            } else if let Some(pts) = cfg.curves.get(&mode) {
                interpolate_curve(pts, filtered_temp)
            } else {
                50.0
            };
            let pct = pct_f.round().clamp(0.0, 100.0) as u8;

            // The kernel may refuse EC writes (ec_sys without write support): then
            // hp-wmi has to follow the curve, or nothing would.
            if ec_reg.is_some_and(|wreg| ec_drive(&cfg.ec, wreg, pct as f64, &EC_UNDO)) {
                if last_pwm_state != Some(PwmState::Auto)
                    && write_hp_fan_pwm(&mut cached_pwm_path, PWM_BIOS_AUTO)
                {
                    last_pwm_state = Some(PwmState::Auto);
                }
                (Some(pct), "ec-pwm")
            } else {
                let target = match mode.as_str() {
                    // A fixed speed needs no dead band: take the closest state.
                    "manual" if pct >= 50 => PwmState::Max,
                    "manual" => PwmState::Auto,
                    _ => hp_wmi_curve_target(pct, last_pwm_state),
                };
                // Some HP firmware drops Max by itself after ~2 minutes: renew it.
                let renew = target == PwmState::Max && last_pwm_write.elapsed() >= Duration::from_secs(60);
                if (last_pwm_state != Some(target) || renew)
                    && write_hp_fan_pwm(&mut cached_pwm_path, target.sysfs())
                {
                    last_pwm_state = Some(target);
                    last_pwm_write = Instant::now();
                }
                (Some(pct), "hp-wmi-curve")
            }
        };
        drop(gate);

        let ec_read_raw = if cfg.ec.enabled {
            cfg.ec.read_reg.and_then(ec_read_byte)
        } else {
            None
        };

        let state_json = serde_json::json!({
            "mode": if failsafe_active { "failsafe-max" } else { &mode },
            "temp_c": round_temp_half_c(raw_temp),
            "target_pct": target_pct,
            "backend": backend,
            "ec_enabled": cfg.ec.enabled,
            "ec_raw": ec_read_raw
        });
        let payload = format!("{}\n", state_json);
        if payload != last_state_json && std::fs::write(state_path, &payload).is_ok() {
            last_state_json = payload;
        }

        // Sleep 2s when actively driving EC/curve, 3s in BIOS Auto (0.0% CPU!)
        thread::sleep(Duration::from_secs(if mode == "auto" { 3 } else { 2 }));
    }
}

// ============================================================================
// 9. Indestructible Touch ID Lock Watchdog (auto-rearms past 60s Synaptics timeout!)
// ============================================================================
fn set_touchid_status(markup: &str) {
    let _ = std::fs::write(runtime_dir().join("quickintosh-touchid-status"), format!("{}\n", markup));
}

fn terminate_child_gracefully(child: &mut std::process::Child) {
    let pid = child.id() as libc::pid_t;
    if pid > 0 {
        unsafe { libc::kill(pid, libc::SIGTERM) };
        for _ in 0..8 {
            if let Ok(Some(_)) = child.try_wait() {
                return;
            }
            thread::sleep(Duration::from_millis(25));
        }
    }
    let _ = child.kill();
    let _ = child.wait();
}

fn spawn_fprintd_verify(user: &str) -> std::io::Result<std::process::Child> {
    // Prefer line-buffered stdout (stdbuf -oL) so partial scan hints & verify-match arrive in <5ms
    let mut cmd = if Path::new("/usr/bin/stdbuf").exists() {
        let mut c = Command::new("/usr/bin/stdbuf");
        c.args(["-oL", "/usr/bin/fprintd-verify"]);
        c
    } else {
        Command::new("/usr/bin/fprintd-verify")
    };
    cmd.args(["-f", "any"]).env("LC_ALL", "C");
    if !user.is_empty() {
        cmd.arg(user);
    }
    unsafe {
        cmd.pre_exec(|| {
            // Never outlive helperd: an orphan would keep the sensor claimed and
            // block the next helperd's Touch ID for up to a minute.
            libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
            Ok(())
        });
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
}

const TOUCHID_READY: &str = r#"<span weight="medium">Touch ID or Enter Password</span>"#;
const TOUCHID_RETRY: &str = r##"<span weight="medium" foreground="#ffd60a">Try Touch ID Again</span>"##;
const TOUCHID_UNLOCKED: &str =
    r##"<span weight="semibold" foreground="#a7c080">Unlocked with Touch ID</span>"##;
const TOUCHID_PASSWORD_ONLY: &str = r#"<span weight="medium">Enter Password to Unlock</span>"#;

#[derive(Debug, PartialEq, Eq)]
enum FpEvent {
    Match,
    NoMatch,
    /// Partial scan: guidance to show on the lock screen.
    Hint(&'static str),
    Other,
}

fn classify_fprint_line(line: &str) -> FpEvent {
    if line.contains("verify-no-match") {
        FpEvent::NoMatch
    } else if line.contains("verify-match") {
        FpEvent::Match
    } else if line.contains("verify-retry-scan") || line.contains("verify-swipe-too-short") {
        FpEvent::Hint(r##"<span weight="medium" foreground="#ffd60a">Press Finger Firmly &amp; Try Again</span>"##)
    } else if line.contains("verify-finger-not-centered") {
        FpEvent::Hint(r##"<span weight="medium" foreground="#ffd60a">Center Finger on Touch ID</span>"##)
    } else if line.contains("verify-remove-and-retry") {
        FpEvent::Hint(r##"<span weight="medium" foreground="#ffd60a">Lift Finger &amp; Touch Again</span>"##)
    } else {
        FpEvent::Other
    }
}

const LOCK_FLAG: &str = "quickintosh-lock-active";

/// inotify watch for files appearing in the runtime dir (-1 if unavailable).
fn open_runtime_watch() -> RawFd {
    use std::os::unix::ffi::OsStrExt;
    let Ok(dir) = std::ffi::CString::new(runtime_dir().as_os_str().as_bytes()) else {
        return -1;
    };
    unsafe {
        let fd = libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC);
        if fd >= 0 && libc::inotify_add_watch(fd, dir.as_ptr(), libc::IN_CREATE | libc::IN_MOVED_TO) < 0 {
            libc::close(fd);
            return -1;
        }
        fd
    }
}

/// Does a buffer of inotify events mention `name` (or report lost events)?
fn inotify_mentions(buf: &[u8], name: &str) -> bool {
    const HDR: usize = std::mem::size_of::<libc::inotify_event>();
    let mut off = 0;
    while off + HDR <= buf.len() {
        let ev = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(off).cast::<libc::inotify_event>()) };
        if ev.mask & libc::IN_Q_OVERFLOW != 0 {
            return true;
        }
        let end = (off + HDR + ev.len as usize).min(buf.len());
        let raw = &buf[off + HDR..end];
        if raw.split(|&b| b == 0).next() == Some(name.as_bytes()) {
            return true;
        }
        off = end;
    }
    false
}

/// Sleep up to `timeout`, waking as soon as the lock flag file appears.
fn wait_for_lock_flag(watch: RawFd, timeout: Duration) {
    let deadline = Instant::now() + timeout;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return;
        }
        if watch < 0 {
            // Without inotify, fall back to a short poll.
            thread::sleep(left.min(Duration::from_millis(500)));
            return;
        }
        if !poll_readable(watch, left) {
            return;
        }
        let mut buf = [0u8; 4096];
        let n = unsafe { libc::read(watch, buf.as_mut_ptr().cast(), buf.len()) };
        if n > 0 && inotify_mentions(&buf[..n as usize], LOCK_FLAG) {
            return;
        }
    }
}

/// Block until hyprlock is running.
fn wait_until_locked(watch: RawFd, hyprlock: &mut ProcTracker) {
    const GRACE: Duration = Duration::from_secs(5);
    let flag = runtime_dir().join(LOCK_FLAG);
    let waiting_since = Instant::now();
    loop {
        if hyprlock.alive() {
            return;
        }
        if let Ok(meta) = std::fs::metadata(&flag) {
            // lock-screen.sh creates the flag just before it starts hyprlock.
            let fresh = meta
                .modified()
                .ok()
                .and_then(|t| t.elapsed().ok())
                .is_some_and(|age| age < GRACE);
            // It also restarts a hyprlock that crashed, with the old flag in place.
            if fresh || waiting_since.elapsed() < GRACE {
                thread::sleep(Duration::from_millis(60));
                continue;
            }
            // Clean up stale lock flag if hyprlock exited abnormally
            let _ = std::fs::remove_file(&flag);
            let _ = std::fs::remove_file(runtime_dir().join("quickintosh-touchid-status"));
        }
        // The flag wakes us at once; the timeout only covers a hyprlock that was
        // started some other way.
        wait_for_lock_flag(watch, Duration::from_secs(5));
    }
}

fn run_touchid_lock_watchdog() {
    let user = env::var("USER").unwrap_or_default();
    let watch = open_runtime_watch();
    let mut hyprlock = ProcTracker::new("hyprlock");
    loop {
        wait_until_locked(watch, &mut hyprlock);
        guard_locked_session(&user, &mut hyprlock);
        let _ = std::fs::remove_file(runtime_dir().join("quickintosh-touchid-status"));
        thread::sleep(Duration::from_millis(250));
    }
}

/// Pause before fprintd-verify is started again. One that keeps failing at once
/// (no finger enrolled, no sensor) must not fork all night on battery.
fn rearm_pause(quick_exits: u32) -> Duration {
    Duration::from_millis(match quick_exits {
        0..=2 => 400,
        3..=19 => 1500,
        _ => 10_000,
    })
}

/// How long fprintd gets to wake its sensor before a verify is started after a resume.
const RESUME_SETTLE: Duration = Duration::from_millis(350);

/// The re-arm pause, cut short by a resume from suspend. A lock that starts as
/// the lid closes always collects a few quick failures (fprintd refuses work
/// while it suspends its devices); the pause they earn does not count the time
/// asleep, so it would run on after the lid is opened again.
fn pause_until_resume(hyprlock: &mut ProcTracker, total: Duration, resumes: &AtomicU64, seen_resume: u64) {
    let deadline = Instant::now() + total;
    while resumes.load(Ordering::SeqCst) == seen_resume {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() || !hyprlock.sleep_while_alive(left.min(Duration::from_millis(100))) {
            return;
        }
    }
}

/// Keep re-arming fprintd-verify for as long as hyprlock stays open (seconds or hours!)
fn guard_locked_session(user: &str, hyprlock: &mut ProcTracker) {
    // Like macOS: after a few failed fingerprints, require the password.
    // Without a cap this loop would allow unlimited guesses, and these
    // attempts bypass PAM (and so pam_faillock) entirely.
    const MAX_FP_FAILURES: u32 = 5;
    let mut fp_failures: u32 = 0;
    let mut quick_exits: u32 = 0;
    let mut seen_resume = RESUME_GEN.load(Ordering::SeqCst);
    set_touchid_status(TOUCHID_READY);

    while hyprlock.alive() {
        if fp_failures >= MAX_FP_FAILURES {
            set_touchid_status(TOUCHID_PASSWORD_ONLY);
            while hyprlock.alive() {
                thread::sleep(Duration::from_millis(500));
            }
            return;
        }
        // Resumed while no verify was running: there is no pre-suspend handle to
        // throw away. Without this the verify started below would be taken for
        // one and killed a moment later, with a finger perhaps already on it.
        let cur_resume = RESUME_GEN.load(Ordering::SeqCst);
        if cur_resume != seen_resume {
            seen_resume = cur_resume;
            quick_exits = 0;
            if !hyprlock.sleep_while_alive(RESUME_SETTLE) {
                return;
            }
        }
        let spawned_at = Instant::now();
        let Ok(mut child) = spawn_fprintd_verify(user) else {
            hyprlock.sleep_while_alive(Duration::from_secs(1));
            continue;
        };
        let (tx, rx) = std::sync::mpsc::channel::<String>();
        if let Some(stdout) = child.stdout.take() {
            thread::spawn(move || {
                for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                    if tx.send(line).is_err() {
                        break;
                    }
                }
            });
        }

        let mut saw_nomatch = false;
        let mut hinted = false;
        loop {
            match rx.recv_timeout(Duration::from_millis(250)) {
                Ok(line) => match classify_fprint_line(&line) {
                    FpEvent::Match => {
                        set_touchid_status(TOUCHID_UNLOCKED);
                        if hyprlock.alive() {
                            if let Some(pid) = hyprlock.pid {
                                unsafe { libc::kill(pid, libc::SIGUSR1) };
                            }
                        }
                        terminate_child_gracefully(&mut child);
                        hyprlock.sleep_while_alive(Duration::from_millis(1600));
                        return;
                    }
                    FpEvent::NoMatch => {
                        saw_nomatch = true;
                        fp_failures += 1;
                        if fp_failures >= MAX_FP_FAILURES {
                            break;
                        }
                        set_touchid_status(TOUCHID_RETRY);
                    }
                    FpEvent::Hint(markup) => {
                        hinted = true;
                        set_touchid_status(markup);
                    }
                    FpEvent::Other => {}
                },
                Err(RecvTimeoutError::Timeout) => {
                    if !hyprlock.alive() {
                        // User unlocked via password -> cleanly SIGTERM fprintd-verify so sensor releases cleanly!
                        terminate_child_gracefully(&mut child);
                        return;
                    }
                    // If system just resumed from suspend (lid opened), re-arm fprintd cleanly
                    // so a pre-suspend verification handle can never stay wedged.
                    if RESUME_GEN.load(Ordering::SeqCst) != seen_resume {
                        break;
                    }
                }
                // stdout closed: fprintd-verify is done, and every line it printed
                // (a last-moment match or no-match included) was handled above.
                Err(RecvTimeoutError::Disconnected) => break,
            }
        }
        terminate_child_gracefully(&mut child);

        let cur_resume = RESUME_GEN.load(Ordering::SeqCst);
        if cur_resume != seen_resume {
            seen_resume = cur_resume;
            quick_exits = 0;
            hyprlock.sleep_while_alive(RESUME_SETTLE);
            set_touchid_status(TOUCHID_READY);
        } else if saw_nomatch {
            quick_exits = 0;
            hyprlock.sleep_while_alive(Duration::from_millis(700));
            set_touchid_status(TOUCHID_READY);
        } else {
            // Silent auto-recovery from 60s Synaptics USB timeout / wake hiccup!
            if spawned_at.elapsed() < Duration::from_millis(800) {
                quick_exits = quick_exits.saturating_add(1);
            } else {
                quick_exits = 0;
            }
            if hinted {
                set_touchid_status(TOUCHID_READY);
            }
            pause_until_resume(hyprlock, rearm_pause(quick_exits), &RESUME_GEN, seen_resume);
        }
    }
}

// ============================================================================
// 10. Clean shutdown (the fan must never stay pinned without a supervisor)
// ============================================================================
static SHUTDOWN_PIPE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_shutdown_signal(sig: libc::c_int) {
    // Async-signal-safe: one write(2), errno preserved.
    unsafe {
        let errno = libc::__errno_location();
        let saved = *errno;
        let byte = sig as u8;
        libc::write(SHUTDOWN_PIPE.load(Ordering::Relaxed), (&byte as *const u8).cast(), 1);
        *errno = saved;
    }
}

/// Handle SIGTERM/SIGINT/SIGHUP and panics by handing the fan back to the BIOS.
/// Handlers rather than a blocked mask + signalfd: spawned children (hyprlock,
/// tinycast) would inherit a blocked mask and ignore SIGTERM themselves.
fn install_shutdown_handler(cleanup: Vec<PathBuf>) {
    // Release builds abort on panic, but the hook still runs first.
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        release_fan_to_bios(Duration::from_millis(50));
        default_hook(info);
    }));

    let mut fds = [-1i32; 2];
    if unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) } != 0 {
        eprintln!("quickintosh-helperd: no shutdown pipe: {}", std::io::Error::last_os_error());
        return;
    }
    SHUTDOWN_PIPE.store(fds[1], Ordering::SeqCst);
    let read_fd = fds[0];
    thread::spawn(move || {
        let mut byte = 0u8;
        while unsafe { libc::read(read_fd, (&mut byte as *mut u8).cast(), 1) } != 1 {
            thread::sleep(Duration::from_millis(20));
        }
        // Firmware calls can hang; exit regardless. A replacing helperd waits
        // 2 s for our lock, so stay below that.
        thread::spawn(|| {
            thread::sleep(Duration::from_millis(1500));
            unsafe { libc::_exit(1) };
        });
        release_fan_to_bios(Duration::from_millis(800));
        for p in &cleanup {
            let _ = std::fs::remove_file(p);
        }
        unsafe { libc::_exit(0) };
    });
    unsafe {
        let mut sa: libc::sigaction = std::mem::zeroed();
        sa.sa_sigaction = on_shutdown_signal as extern "C" fn(libc::c_int) as usize;
        sa.sa_flags = libc::SA_RESTART;
        libc::sigemptyset(&mut sa.sa_mask);
        for sig in [libc::SIGTERM, libc::SIGINT, libc::SIGHUP] {
            libc::sigaction(sig, &sa, std::ptr::null_mut());
        }
    }
}

fn acquire_instance_lock(path: &Path) -> Option<std::fs::File> {
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(path)
        .ok()?;
    let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if rc == 0 {
        Some(file)
    } else {
        None
    }
}

fn main() {
    // Diagnostics: `quickintosh-helperd --session-locked` prints what the
    // suspend path sees (exit 0 = locked).
    if env::args().nth(1).as_deref() == Some("--session-locked") {
        let locked = hypr_session_locked();
        println!("{}", if locked { "locked" } else { "unlocked" });
        std::process::exit(if locked { 0 } else { 1 });
    }
    close_inherited_fds();
    let runtime = runtime_dir().to_string_lossy().into_owned();
    // One helperd per user, not per Hyprland instance: after a compositor
    // restart the old copy (bound to a dead instance) is replaced, instead of
    // two daemons fighting over fans, RAPL and the brightness socket.
    let lock_path = PathBuf::from(&runtime).join("quickintosh-helperd.lock");
    let pid_path = PathBuf::from(&runtime).join("quickintosh-helperd.pid");
    let mut lock = acquire_instance_lock(&lock_path);
    if lock.is_none() {
        if let Some(old) = std::fs::read_to_string(&pid_path)
            .ok()
            .and_then(|s| s.trim().parse::<i32>().ok())
            .filter(|&p| p > 1 && p != std::process::id() as i32)
            // Never signal a recycled PID: confirm it is really helperd.
            .filter(|&p| {
                std::fs::read(format!("/proc/{p}/comm"))
                    .is_ok_and(|c| comm_matches_name(&c, "quickintosh-helperd"))
            })
            // Same compositor instance (e.g. a config reload re-running
            // exec): keep the running daemon and quietly exit instead.
            .filter(|&p| {
                let mine = env::var("HYPRLAND_INSTANCE_SIGNATURE").unwrap_or_default();
                let theirs = std::fs::read(format!("/proc/{p}/environ")).unwrap_or_default();
                let needle = format!("HYPRLAND_INSTANCE_SIGNATURE={mine}");
                // Started without a session (SSH, a script): never replace a good one.
                !mine.is_empty() && !theirs.split(|&b| b == 0).any(|kv| kv == needle.as_bytes())
            })
        {
            unsafe { libc::kill(old, libc::SIGTERM) };
            for _ in 0..40 {
                thread::sleep(Duration::from_millis(50));
                lock = acquire_instance_lock(&lock_path);
                if lock.is_some() {
                    break;
                }
            }
        }
    }
    let Some(_lock_guard) = lock else {
        return;
    };
    let _ = std::fs::write(&pid_path, format!("{}\n", std::process::id()));
    // Before any thread that touches the hardware exists.
    install_shutdown_handler(vec![
        pid_path,
        PathBuf::from(&runtime).join("quickintosh-brightness.sock"),
        PathBuf::from(&runtime).join("quickintosh-fan-state.json"),
    ]);

    thread::spawn(run_nightshift_loop);
    thread::spawn(run_suspend_lock_loop);
    thread::spawn(run_power_and_battery_loop);
    thread::spawn(run_headphone_autopause_loop);
    thread::spawn(run_timer_watcher_loop);
    thread::spawn(run_fan_curve_loop);
    thread::spawn(run_touchid_lock_watchdog);

    // Legacy pixel-art SNI menubar icons were migrated to native modular Apple
    // menu bar plugins (~/.config/quickintosh/menubar.d/*.json + MenuBarExtras.qml).

    // Run zero-fork Unix datagram brightness engine on the main thread
    run_brightness_socket_loop(runtime);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_fan_curve_interpolation() {
        let pts = vec![
            CurvePoint { temp_c: 40.0, speed_pct: 0.0 },
            CurvePoint { temp_c: 60.0, speed_pct: 50.0 },
            CurvePoint { temp_c: 80.0, speed_pct: 100.0 },
        ];
        assert_eq!(interpolate_curve(&pts, 30.0), 0.0);
        assert_eq!(interpolate_curve(&pts, 50.0), 25.0);
        assert_eq!(interpolate_curve(&pts, 70.0), 75.0);
        assert_eq!(interpolate_curve(&pts, 95.0), 100.0);
    }

    #[test]
    fn test_pct_to_ec_val() {
        let ec = EcFanConfig { min_val: 0, max_val: 255, invert: false, ..Default::default() };
        assert_eq!(pct_to_ec_val(0.0, &ec), 0);
        assert_eq!(pct_to_ec_val(100.0, &ec), 255);
        let inv = EcFanConfig { min_val: 20, max_val: 200, invert: true, ..Default::default() };
        assert_eq!(pct_to_ec_val(0.0, &inv), 200);
        assert_eq!(pct_to_ec_val(100.0, &inv), 20);
    }

    #[test]
    fn test_shifted_exp_brightness_matches_script() {
        let max = 24000;
        // Min floor is 1% = 240
        assert_eq!(compute_shifted_exp_brightness(240, max, -1.0), 0);
        assert_eq!(compute_shifted_exp_brightness(0, max, -1.0), 0);
        assert_eq!(compute_shifted_exp_brightness(0, max, 1.0), 240);
        assert_eq!(compute_shifted_exp_brightness(24000, max, 1.0), 24000);
        // Reversible +1/-1 and +5/-5 round-trips
        let up1 = compute_shifted_exp_brightness(4033, max, 1.0);
        assert!(up1 > 4033);
        let back1 = compute_shifted_exp_brightness(up1, max, -1.0);
        assert!((back1 as i32 - 4033).abs() <= 1);

        let up5 = compute_shifted_exp_brightness(4033, max, 5.0);
        assert!(up5 > up1);
        let back5 = compute_shifted_exp_brightness(up5, max, -5.0);
        assert!((back5 as i32 - 4033).abs() <= 1);
    }

    #[test]
    fn test_parse_brightness_delta() {
        assert_eq!(parse_brightness_delta("+1\n"), Some(1.0));
        assert_eq!(parse_brightness_delta("-0.33"), Some(-0.33));
        assert_eq!(parse_brightness_delta("+5"), Some(5.0));
        assert!((parse_brightness_delta("-5%").unwrap() - (-1.2)).abs() < 1e-12);
        assert_eq!(parse_brightness_delta(""), None);
        assert_eq!(parse_brightness_delta("NaN"), None);
    }

    #[test]
    fn test_comm_matches_name_and_pgrep_exact() {
        assert!(comm_matches_name(b"hyprlock\n", "hyprlock"));
        assert!(comm_matches_name(b"tinycast-rs\n", "tinycast-rs"));
        assert!(!comm_matches_name(b"hyprlock-extra\n", "hyprlock"));
        assert!(!comm_matches_name(b"hyprlock\n", ""));
        // Linux /proc/<pid>/comm truncates process names to 15 bytes
        assert!(comm_matches_name(
            b"quickintosh-hel\n",
            "quickintosh-helperd"
        ));
        assert!(!comm_matches_name(
            b"quickintosh-xyz\n",
            "quickintosh-helperd"
        ));

        // Live /proc check against our own test binary comm
        let self_comm = std::fs::read_to_string("/proc/self/comm").unwrap();
        assert!(pgrep_exact(self_comm.trim()));
        assert!(!pgrep_exact("nonexistent_proc_9f8e7d6c"));
    }

    #[test]
    fn test_round_temp_half_c() {
        assert_eq!(round_temp_half_c(46.0), 46.0);
        assert_eq!(round_temp_half_c(46.24), 46.0);
        assert_eq!(round_temp_half_c(46.26), 46.5);
        assert_eq!(round_temp_half_c(46.76), 47.0);
    }

    #[test]
    fn test_target_rapl_uw_single_owner() {
        assert_eq!(target_rapl_uw(false, "silent", false), (9_000_000, 15_000_000));
        assert_eq!(target_rapl_uw(false, "performance", false), (12_000_000, 18_000_000));
        assert_eq!(target_rapl_uw(true, "performance", true), (15_000_000, 22_000_000));
        assert_eq!(target_rapl_uw(true, "silent", false), (15_000_000, 22_000_000));
        assert_eq!(target_rapl_uw(true, "balanced", false), (22_000_000, 30_000_000));
        assert_eq!(target_rapl_uw(true, "auto", false), (22_000_000, 30_000_000));
        assert_eq!(target_rapl_uw(true, "performance", false), (25_000_000, 35_000_000));
    }

    fn temp_dir(tag: &str) -> PathBuf {
        let d = env::temp_dir().join(format!("helperd-test-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn hp_wmi_curve_has_hysteresis_and_releases_unknown_state() {
        use PwmState::*;
        assert_eq!(hp_wmi_curve_target(100, None), Max);
        assert_eq!(hp_wmi_curve_target(80, Some(Auto)), Max);
        assert_eq!(hp_wmi_curve_target(70, Some(Max)), Max);
        assert_eq!(hp_wmi_curve_target(70, Some(Auto)), Auto);
        assert_eq!(hp_wmi_curve_target(65, Some(Max)), Auto);
        // A Max left behind by a killed helperd must not survive in the dead band.
        assert_eq!(hp_wmi_curve_target(70, None), Auto);
    }

    #[test]
    fn finds_pwm_node_in_any_hwmon_dir() {
        let d = temp_dir("pwm");
        assert_eq!(find_hp_fan_pwm_in(&d), None);
        std::fs::create_dir_all(d.join("hwmon3")).unwrap();
        assert_eq!(find_hp_fan_pwm_in(&d), None);
        std::fs::create_dir_all(d.join("hwmon7")).unwrap();
        std::fs::write(d.join("hwmon7/pwm1_enable"), "0\n").unwrap();
        assert_eq!(find_hp_fan_pwm_in(&d), Some(d.join("hwmon7/pwm1_enable")));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn ec_never_goes_manual_without_a_way_back() {
        let undo = EcUndo::new();
        let no_auto = EcFanConfig {
            mode_reg: Some(0x21),
            mode_manual_val: Some(1),
            mode_auto_val: None,
            ..Default::default()
        };
        assert!(!ec_enter_manual(&no_auto, &undo));
        assert_eq!(undo.get(), None);
        let ok = EcFanConfig { mode_auto_val: Some(4), ..no_auto };
        // The register write itself fails here (no EC), but the undo is recorded first.
        assert!(!ec_drive(&ok, 0x22, 50.0, &undo));
        assert_eq!(undo.get(), Some((0x21, 4)));
        undo.set(u16::MAX, u8::MAX);
        assert_eq!(undo.get(), Some((u16::MAX, u8::MAX)));
        undo.clear();
        assert_eq!(undo.get(), None);
        undo.set(0, 0);
        assert_eq!(undo.get(), Some((0, 0)));
    }

    #[test]
    fn a_resume_ends_a_long_sleep() {
        let mut seen = RESUME_GEN.load(Ordering::SeqCst);
        let started = Instant::now();
        thread::spawn(|| {
            thread::sleep(Duration::from_millis(50));
            announce_resume();
        });
        sleep_or_resume(Duration::from_secs(20), &mut seen);
        assert!(started.elapsed() < Duration::from_secs(10));
        assert_eq!(seen, RESUME_GEN.load(Ordering::SeqCst));
        sleep_or_resume(Duration::from_millis(20), &mut seen);
        assert!(started.elapsed() >= Duration::from_millis(60));
    }

    #[test]
    fn a_broken_sensor_is_retried_slowly() {
        assert_eq!(rearm_pause(0), Duration::from_millis(400));
        assert_eq!(rearm_pause(3), Duration::from_millis(1500));
        assert_eq!(rearm_pause(u32::MAX), Duration::from_secs(10));
    }

    #[test]
    fn a_resume_ends_the_rearm_pause() {
        // This test process stands in for a hyprlock that stays open.
        let comm = std::fs::read_to_string("/proc/self/comm").unwrap();
        let name: &'static str = Box::leak(comm.trim().to_string().into_boxed_str());
        let mut lock = ProcTracker { name, pid: Some(std::process::id() as i32) };
        assert!(lock.alive());

        // Lid closed: quick failures earned the longest pause. Lid opened again.
        // (A counter of its own: the real one belongs to the tests next to this.)
        static RESUMES: AtomicU64 = AtomicU64::new(0);
        let started = Instant::now();
        thread::spawn(|| {
            thread::sleep(Duration::from_millis(50));
            RESUMES.fetch_add(1, Ordering::SeqCst);
        });
        pause_until_resume(&mut lock, rearm_pause(u32::MAX), &RESUMES, 0);
        assert!(started.elapsed() < Duration::from_secs(5), "Touch ID stayed off after the resume");
        assert_eq!(RESUMES.load(Ordering::SeqCst), 1);

        // Without a resume the pause lasts its full time.
        let started = Instant::now();
        pause_until_resume(&mut lock, Duration::from_millis(150), &RESUMES, 1);
        assert!(started.elapsed() >= Duration::from_millis(150));

        // The lock screen is gone: no reason to wait at all.
        let mut gone = ProcTracker::new("nonexistent_proc_9f8e7d6c");
        let started = Instant::now();
        pause_until_resume(&mut gone, Duration::from_secs(20), &RESUMES, 1);
        assert!(started.elapsed() < Duration::from_secs(5));
    }

    #[test]
    fn pl1_never_exceeds_25_watts() {
        // AGENTS.md invariant 6, for every mode string a config file can hold.
        for mode in ["auto", "silent", "balanced", "performance", "max", "manual", "", "turbo", "PERFORMANCE"] {
            for on_ac in [false, true] {
                let (pl1, pl2) = target_rapl_uw(on_ac, mode, false);
                let (hot_pl1, hot_pl2) = target_rapl_uw(on_ac, mode, true);
                assert!(pl1 <= 25_000_000 && hot_pl1 <= 25_000_000, "{mode:?} on_ac={on_ac}");
                assert!(pl1 <= pl2 && hot_pl1 <= hot_pl2, "{mode:?} on_ac={on_ac}");
                // The thermal failsafe never raises a limit.
                assert!(hot_pl1 <= pl1 && hot_pl2 <= pl2, "{mode:?} on_ac={on_ac}");
            }
        }
    }

    #[test]
    fn curves_are_sorted_before_interpolation() {
        let mut cfg: FanCurveConfig = serde_json::from_str(
            r#"{"mode":"x","curves":{"x":[{"temp_c":80,"speed_pct":100},{"temp_c":40,"speed_pct":0}]}}"#,
        )
        .unwrap();
        normalize_curves(&mut cfg);
        assert_eq!(interpolate_curve(&cfg.curves["x"], 60.0), 50.0);
    }

    #[test]
    fn bogus_temperatures_are_read_failures() {
        let d = temp_dir("temp");
        let p = d.join("temp");
        for (raw, want) in [("47000\n", Some(47.0)), ("0\n", None), ("-1000\n", None), ("999000\n", None), ("x", None)] {
            std::fs::write(&p, raw).unwrap();
            assert_eq!(read_temp_c_from_path(&p), want, "{raw:?}");
        }
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn battery_alerts_fire_once_and_survive_status_flicker() {
        let mut a = BatteryAlerts::default();
        assert_eq!(a.step(false, "Discharging", 40), None);
        assert_eq!(a.step(false, "Discharging", 15), Some(BatteryAlert::Low));
        assert_eq!(a.step(false, "Unknown", 15), None);
        assert_eq!(a.step(false, "Discharging", 14), None);
        assert_eq!(a.step(false, "Discharging", 7), Some(BatteryAlert::Critical));
        assert_eq!(a.step(false, "Discharging", 6), None);
        // Charging re-arms both.
        assert_eq!(a.step(true, "Charging", 10), None);
        assert_eq!(a.step(false, "Discharging", 10), Some(BatteryAlert::Low));
        // Straight to critical skips the low warning.
        let mut b = BatteryAlerts::default();
        assert_eq!(b.step(false, "Discharging", 5), Some(BatteryAlert::Critical));
        assert_eq!(b.step(false, "Discharging", 5), None);
    }

    #[test]
    fn uevents_are_filtered_by_subsystem() {
        assert!(uevent_is_power_supply(
            b"change@/devices/x/ADP1\0ACTION=change\0SUBSYSTEM=power_supply\0POWER_SUPPLY_ONLINE=1\0"
        ));
        assert!(!uevent_is_power_supply(b"change@/b\0ACTION=change\0SUBSYSTEM=backlight\0"));
        assert!(!uevent_is_power_supply(b""));
    }

    #[test]
    fn autopause_only_when_headphones_really_leave() {
        const BT: &str = "bluez_output.AA_BB.1";
        const SPK: &str = "alsa_output.pci.analog-stereo";
        let t = Instant::now();
        // Sink already gone when the default changes.
        assert!(AutoPause::new(BT.into()).update(SPK, t, |_| false));
        // Default changes first, the sink is removed a moment later.
        let mut a = AutoPause::new(BT.into());
        assert!(!a.update(SPK, t, |_| true));
        assert!(a.update(SPK, t + Duration::from_millis(400), |_| false));
        assert!(!a.update(SPK, t + Duration::from_millis(500), |_| false));
        // User picked the speakers; the headphones are switched off much later.
        let mut b = AutoPause::new(BT.into());
        assert!(!b.update(SPK, t, |_| true));
        assert!(!b.update(SPK, t + Duration::from_secs(60), |_| false));
        // Audio server restart (no default sink) is not a disconnect.
        let mut c = AutoPause::new(BT.into());
        assert!(!c.update("", t, |_| false));
        assert!(!c.update(BT, t, |_| true));
        // Speakers -> headphones never pauses.
        assert!(!AutoPause::new(SPK.into()).update(BT, t, |_| false));
    }

    #[test]
    fn only_devices_and_defaults_wake_autopause() {
        assert!(may_change_output("Event 'change' on server #4294967295"));
        assert!(may_change_output("Event 'remove' on sink #52"));
        assert!(!may_change_output("Event 'remove' on sink-input #310"));
        assert!(!may_change_output("Event 'change' on sink #52"));
    }

    #[test]
    fn a_dead_compositor_socket_is_recognised() {
        let d = temp_dir("sock");
        let p = d.join(".socket.sock");
        assert!(socket_is_dead(&p));
        let l = std::os::unix::net::UnixListener::bind(&p).unwrap();
        assert!(!socket_is_dead(&p));
        drop(l); // the file stays behind, as after a crash
        assert!(p.exists() && socket_is_dead(&p));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn timers_due_pending_and_malformed() {
        let items: Vec<Value> = serde_json::from_str(
            r#"[{"label":"tea","ends_at":100},{"label":"cake","ends_at":300},{"ends_at":200},{"label":"bad"},{"ends_at":300.5}]"#,
        )
        .unwrap();
        let s = scan_timers(items, 200);
        assert_eq!(s.fired, vec!["tea".to_string(), "Timer".to_string()]);
        assert_eq!(s.remaining.len(), 2);
        assert_eq!(s.next_end, Some(300));
        assert!(s.changed);
        let quiet = scan_timers(s.remaining, 200);
        assert!(!quiet.changed && quiet.fired.is_empty());
    }

    #[test]
    fn due_timers_are_removed_from_the_file_once() {
        let d = temp_dir("timers");
        assert_eq!(take_due_timers(&d, 1), None);
        let file = d.join("tinycast-timers.json");
        std::fs::write(&file, r#"[{"label":"a","ends_at":10},{"label":"b","ends_at":20}]"#).unwrap();
        assert_eq!(take_due_timers(&d, 10).unwrap().fired, vec!["a".to_string()]);
        assert!(take_due_timers(&d, 10).unwrap().fired.is_empty());
        assert_eq!(take_due_timers(&d, 20).unwrap().fired, vec!["b".to_string()]);
        assert!(!file.exists());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn queued_brightness_steps_match_one_by_one_presses() {
        let max = 24000;
        let one = compute_shifted_exp_brightness(4033, max, 1.0);
        let two = compute_shifted_exp_brightness(one, max, 1.0);
        assert_eq!(fold_brightness_steps(4033, max, &[1.0, 1.0]), two);
        // Down past the 1% floor switches the backlight off, one step up wakes it.
        assert_eq!(fold_brightness_steps(240, max, &[-1.0, -1.0]), 0);
        assert_eq!(fold_brightness_steps(240, max, &[-1.0, 1.0]), 240);
        assert_eq!(parse_brightness_datagram(b"+1\n"), Some(1.0));
        assert_eq!(parse_brightness_datagram(b"\xff"), None);
    }

    #[test]
    fn fprint_lines_are_classified() {
        assert_eq!(classify_fprint_line("Verify result: verify-match (done)"), FpEvent::Match);
        assert_eq!(classify_fprint_line("Verify result: verify-no-match (done)"), FpEvent::NoMatch);
        assert!(matches!(
            classify_fprint_line("Verify result: verify-retry-scan (not done)"),
            FpEvent::Hint(_)
        ));
        assert_eq!(classify_fprint_line("Verifying: right-index-finger"), FpEvent::Other);
        assert_eq!(classify_fprint_line("Verify result: verify-disconnected (done)"), FpEvent::Other);
    }

    #[test]
    fn lock_flag_is_found_in_inotify_events() {
        fn ev(mask: u32, name: &str) -> Vec<u8> {
            let len = if name.is_empty() { 0 } else { (name.len() / 16 + 1) * 16 };
            let mut v = Vec::new();
            v.extend(1i32.to_ne_bytes());
            v.extend(mask.to_ne_bytes());
            v.extend(0u32.to_ne_bytes());
            v.extend((len as u32).to_ne_bytes());
            v.extend(name.as_bytes());
            v.resize(16 + len, 0);
            v
        }
        let other = ev(libc::IN_CREATE, "quickintosh-lock-active.tmp");
        assert!(!inotify_mentions(&other, LOCK_FLAG));
        let both = [other, ev(libc::IN_CREATE, LOCK_FLAG)].concat();
        assert!(inotify_mentions(&both, LOCK_FLAG));
        assert!(inotify_mentions(&ev(libc::IN_Q_OVERFLOW, ""), LOCK_FLAG));
        assert!(!inotify_mentions(&both[..10], LOCK_FLAG));
    }

    #[test]
    fn zombies_do_not_count_as_running() {
        assert!(stat_is_zombie("42 (hyprlock) Z 1 42 42 0"));
        assert!(!stat_is_zombie("42 (a) Z (b) S 1 42 42 0"));
        let mut child = Command::new("sleep").arg("30").spawn().unwrap();
        let pid = child.id() as i32;
        // The child may still be between fork and exec.
        let deadline = Instant::now() + Duration::from_secs(5);
        while !pid_is(pid, "sleep") && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(5));
        }
        assert!(pid_is(pid, "sleep"));
        unsafe { libc::kill(pid, libc::SIGKILL) };
        while pid_is(pid, "sleep") && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(5));
        }
        assert!(!pid_is(pid, "sleep"), "zombie still counted as alive");
        let _ = child.wait();
    }

    #[test]
    fn night_window_wraps_midnight() {
        assert!(is_night_minute(20 * 60 + 30));
        assert!(is_night_minute(0));
        assert!(is_night_minute(6 * 60 + 59));
        assert!(!is_night_minute(7 * 60));
        assert!(!is_night_minute(20 * 60 + 29));
    }

    #[test]
    fn mains_adapter_is_found_by_type() {
        let d = temp_dir("mains");
        let add = |name: &str, kind: &str, online: &str| {
            std::fs::create_dir_all(d.join(name)).unwrap();
            std::fs::write(d.join(name).join("type"), kind).unwrap();
            std::fs::write(d.join(name).join("online"), online).unwrap();
        };
        add("BAT0", "Battery\n", "1\n");
        assert_eq!(mains_online(&d), None);
        add("ACAD", "Mains\n", "0\n");
        assert_eq!(mains_online(&d), Some(false));
        add("ADP1", "Mains\n", "1\n");
        assert_eq!(mains_online(&d), Some(true));
        let _ = std::fs::remove_dir_all(&d);
    }
}
