//! quickintosh-helperd — Unified ultra-lean Rust background daemon + Native Menubar SNI Icons.
//!
//! Single ~2 MB native binary handling:
//!   1. Auto Night Shift (4300K warm tint 20:30..07:00 via hyprsunset)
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

use chrono::{Local, Timelike};
use serde::Deserialize;
use serde_json::Value;
use std::collections::HashMap;
use std::env;
use std::fs::OpenOptions;
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixDatagram;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use zbus::blocking::Connection;
use zbus::interface;
use zbus::zvariant::{OwnedFd, OwnedObjectPath, OwnedValue};
use zbus::MatchRule;

const NIGHT_TEMP: &str = "4300";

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

/// First executable called `bin` on PATH (hyprsunset etc. come from the Quickintosh bundle).
fn which(bin: &str) -> Option<PathBuf> {
    env::var_os("PATH").and_then(|path| {
        env::split_paths(&path).map(|d| d.join(bin)).find(|p| p.is_file())
    })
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

fn pgrep_exact(name: &str) -> bool {
    if name.is_empty() {
        return false;
    }
    let Ok(entries) = std::fs::read_dir("/proc") else {
        return false;
    };
    let mut buf = [0u8; 32];
    for entry in entries.flatten() {
        let fname = entry.file_name();
        let bytes = fname.as_encoded_bytes();
        if bytes.is_empty() || !bytes.iter().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let comm_path = entry.path().join("comm");
        if let Ok(mut f) = std::fs::File::open(comm_path) {
            if let Ok(n) = f.read(&mut buf) {
                if comm_matches_name(&buf[..n], name) {
                    return true;
                }
            }
        }
    }
    false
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
// When quickintosh-ambientd is active, it is the sole owner of `hyprsunset`
// (blending True Tone + Night Shift smoothly). We only notify ambientd on
// 20:30 / 07:00 schedule transitions and never spawn/pkill hyprsunset behind
// its back. Direct hyprsunset control is kept only as a fallback when ambientd
// is not running.
fn send_ambientd_cmd(cmd: &str) -> bool {
    let sock_path = runtime_dir().join("quickintosh-ambient").join("cmd.sock");
    if !sock_path.exists() {
        return false;
    }
    UnixDatagram::unbound()
        .and_then(|s| s.send_to(cmd.as_bytes(), &sock_path))
        .is_ok()
}

fn run_nightshift_loop() {
    let mut last_night: Option<bool> = None;
    loop {
        let now = Local::now();
        let mins = now.hour() * 60 + now.minute();
        let is_night = mins >= (20 * 60 + 30) || mins < (7 * 60);
        if last_night != Some(is_night) {
            let ambient_active = pgrep_exact("quickintosh-ambientd")
                || runtime_dir().join("quickintosh-ambient").join("cmd.sock").exists();
            if ambient_active {
                // On initial startup, let ambientd/NightShift.qml keep the user's
                // persisted state; only push on real sunset/sunrise transitions.
                if last_night.is_some() {
                    let cmd = if is_night {
                        format!("nightshift:1:{NIGHT_TEMP}")
                    } else {
                        format!("nightshift:0:{NIGHT_TEMP}")
                    };
                    let _ = send_ambientd_cmd(&cmd);
                }
            } else if is_night {
                if let Some(hyprsunset) = which("hyprsunset").filter(|_| !pgrep_exact("hyprsunset")) {
                    spawn_detached(&hyprsunset.to_string_lossy(), &["-t", NIGHT_TEMP]);
                }
            } else {
                let _ = Command::new("pkill")
                    .args(["-x", "hyprsunset"])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status();
            }
            last_night = Some(is_night);
        }
        thread::sleep(Duration::from_secs(300));
    }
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
        let Ok(conn) = Connection::system() else {
            thread::sleep(Duration::from_secs(5));
            continue;
        };

        let mut inhibitor_slot: Option<OwnedFd> = acquire_sleep_inhibitor(&conn);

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
                    if !pgrep_exact("hyprlock") {
                        let script = lock_script_path();
                        if let Some(s) = script.to_str() {
                            spawn_detached(s, &[]);
                        }
                    }
                    // logind's InhibitDelayMaxSec defaults to 5 s; stay under it.
                    for _ in 0..90 {
                        if hypr_session_locked() {
                            break;
                        }
                        thread::sleep(Duration::from_millis(50));
                    }
                    // Give hyprlock one frame to paint before the panel sleeps.
                    thread::sleep(Duration::from_millis(120));
                }
                drop(inhibitor_slot.take());
            } else {
                inhibitor_slot = acquire_sleep_inhibitor(&conn);
                let _ = Command::new(hyprctl_path())
                    .args(["eval", r#"hl.dispatch(hl.dsp.dpms({ action = "enable" }))"#])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status();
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
    // 1. Try active session owning this daemon PID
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
    // 2. Fallback to user's primary graphical Display session (works even when restarted out-of-session)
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
            *conn_slot = Connection::system().ok();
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

    let _ = std::fs::remove_file(&sock_path);
    let Ok(sock) = UnixDatagram::bind(&sock_path) else {
        // Keep main thread parked if socket bind somehow fails
        loop {
            thread::sleep(Duration::from_secs(3600));
        }
    };

    // Pre-warm system D-Bus connection and logind session path so even the first press is <1ms
    let mut dbus_conn = Connection::system().ok();
    let mut session_path = dbus_conn.as_ref().map(resolve_login1_session_path);
    let mut cached_max = read_sysfs_u32(BACKLIGHT_MAX).unwrap_or(0);
    let mut buf = [0u8; 64];

    loop {
        let Ok(n) = sock.recv(&mut buf) else {
            thread::sleep(Duration::from_millis(50));
            continue;
        };
        let Ok(cmd) = std::str::from_utf8(&buf[..n]) else {
            continue;
        };
        let Some(delta) = parse_brightness_delta(cmd) else {
            continue;
        };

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

        let new_raw = compute_shifted_exp_brightness(cur_raw, max_raw, delta);
        if apply_brightness_raw(&mut dbus_conn, &mut session_path, new_raw) {
            write_brightness_value_json(&val_path, new_raw, max_raw);
        }
    }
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

fn run_power_and_battery_loop() {
    let mut warned_15 = false;
    let mut warned_7 = false;
    let mut last_ac: Option<bool> = None;
    let tinycast_bin = home_dir().join(".local/bin/tinycast-rs");

    loop {
        let on_ac = std::fs::read_to_string("/sys/class/power_supply/ADP1/online")
            .map(|s| s.trim() == "1")
            .unwrap_or(true);

        // Play macOS-style chime when power adapter is plugged in.
        // Do NOT force-override the user's chosen Energy Mode / refresh rate on
        // AC plug/unplug (RAPL limits already adapt automatically in run_fan_curve_loop).
        if last_ac == Some(false) && on_ac {
            play_ac_plug_chime();
        }
        last_ac = Some(on_ac);

        // Lightweight tinycast-rs watchdog: keep zero-fork Tinycast triggers alive
        if !pgrep_exact("tinycast-rs") && tinycast_bin.exists() {
            if let Some(bin_str) = tinycast_bin.to_str() {
                spawn_detached(bin_str, &[]);
            }
        }

        let status = std::fs::read_to_string("/sys/class/power_supply/BAT0/status")
            .unwrap_or_default();
        let cap: i32 = std::fs::read_to_string("/sys/class/power_supply/BAT0/capacity")
            .ok()
            .and_then(|s| s.trim().parse().ok())
            .unwrap_or(100);
        if status.trim() == "Discharging" {
            if cap <= 7 && !warned_7 {
                warned_7 = true;
                warned_15 = true;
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
            } else if cap <= 15 && !warned_15 {
                warned_15 = true;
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
        } else {
            warned_15 = false;
            warned_7 = false;
        }
        thread::sleep(Duration::from_secs(15));
    }
}

// ============================================================================
// 5. Native Top Menubar Icons (org.kde.StatusNotifierItem via zbus + ARGB IconPixmap)
// ============================================================================
struct MenubarTrayItem {
    id: &'static str,
    title: &'static str,
    pixmap: Vec<u8>, // 24x24 ARGB32 big-endian (exact SNI IconPixmap format, theme-independent!)
    click_prog: &'static str,
    click_args: &'static [&'static str],
    mid_prog: &'static str,
    mid_args: &'static [&'static str],
}

#[interface(name = "org.kde.StatusNotifierItem")]
impl MenubarTrayItem {
    #[zbus(property)]
    fn category(&self) -> &str {
        "ApplicationStatus"
    }
    #[zbus(property)]
    fn id(&self) -> &str {
        self.id
    }
    #[zbus(property)]
    fn title(&self) -> &str {
        self.title
    }
    #[zbus(property)]
    fn status(&self) -> &str {
        "Active"
    }
    #[zbus(property)]
    fn icon_name(&self) -> &str {
        ""
    }
    #[zbus(property)]
    fn icon_pixmap(&self) -> Vec<(i32, i32, Vec<u8>)> {
        vec![(24, 24, self.pixmap.clone())]
    }
    #[zbus(property)]
    fn item_is_menu(&self) -> bool {
        false
    }
    #[zbus(property)]
    fn menu(&self) -> zbus::zvariant::OwnedObjectPath {
        zbus::zvariant::OwnedObjectPath::try_from("/NO_DBUSMENU").unwrap()
    }
    fn activate(&self, _x: i32, _y: i32) {
        spawn_detached(self.click_prog, self.click_args);
    }
    fn secondary_activate(&self, _x: i32, _y: i32) {
        spawn_detached(self.mid_prog, self.mid_args);
    }
    fn context_menu(&self, _x: i32, _y: i32) {
        spawn_detached(self.mid_prog, self.mid_args);
    }
    fn scroll(&self, _delta: i32, _orientation: &str) {}
}

/// Crisp 24x24 monochrome white ARGB32 (network byte order) SF-Symbol-style tray icon renderer.
fn render_sni_icon(kind: &str) -> Vec<u8> {
    let mut buf = vec![0u8; 24 * 24 * 4];
    fn put(buf: &mut [u8], x: i32, y: i32, a: u8) {
        if (0..24).contains(&x) && (0..24).contains(&y) {
            let i = ((y * 24 + x) * 4) as usize;
            if a > buf[i] {
                buf[i] = a;       // A
                buf[i + 1] = 248; // R
                buf[i + 2] = 250; // G
                buf[i + 3] = 249; // B
            }
        }
    }
    fn hline(buf: &mut [u8], x0: i32, x1: i32, y: i32, thick: i32) {
        for yy in y..(y + thick) {
            for xx in x0..=x1 {
                put(buf, xx, yy, 235);
            }
        }
    }
    fn vline(buf: &mut [u8], x: i32, y0: i32, y1: i32, thick: i32) {
        for xx in x..(x + thick) {
            for yy in y0..=y1 {
                put(buf, xx, yy, 235);
            }
        }
    }

    match kind {
        // Clipboard / TailClip icon (clean rounded clipboard outline + top clip + 2 lines)
        "clipboard" => {
            hline(&mut buf, 8, 15, 3, 2);
            hline(&mut buf, 5, 18, 5, 2);
            hline(&mut buf, 5, 18, 19, 2);
            vline(&mut buf, 5, 5, 20, 2);
            vline(&mut buf, 17, 5, 20, 2);
            hline(&mut buf, 8, 15, 10, 2);
            hline(&mut buf, 8, 13, 14, 2);
        }
        // Display / 60Hz-40Hz Refresh icon (clean Apple monitor bezel + stand + lightning accent)
        "display" => {
            hline(&mut buf, 3, 20, 4, 2);
            hline(&mut buf, 3, 20, 15, 2);
            vline(&mut buf, 3, 4, 16, 2);
            vline(&mut buf, 19, 4, 16, 2);
            vline(&mut buf, 11, 16, 19, 2);
            hline(&mut buf, 7, 16, 19, 2);
            hline(&mut buf, 9, 14, 9, 2);
            hline(&mut buf, 10, 15, 11, 2);
        }
        // Headphones / Audio Output Switcher icon (clean headband arc + earcups)
        "audio" => {
            hline(&mut buf, 7, 16, 4, 2);
            put(&mut buf, 6, 5, 220); put(&mut buf, 17, 5, 220);
            put(&mut buf, 5, 6, 220); put(&mut buf, 18, 6, 220);
            vline(&mut buf, 4, 7, 16, 2);
            vline(&mut buf, 18, 7, 16, 2);
            vline(&mut buf, 6, 12, 18, 3);
            vline(&mut buf, 15, 12, 18, 3);
            hline(&mut buf, 4, 8, 12, 2);
            hline(&mut buf, 4, 8, 18, 2);
            hline(&mut buf, 15, 19, 12, 2);
            hline(&mut buf, 15, 19, 18, 2);
        }
        _ => {
            hline(&mut buf, 6, 17, 11, 2);
        }
    }
    buf
}

fn spawn_menubar_icons(items: Vec<(&'static str, MenubarTrayItem)>) {
    thread::spawn(move || {
        thread::sleep(Duration::from_secs(1));
        let Ok(mut builder) = zbus::blocking::connection::Builder::session()
            .and_then(|b| b.name("org.quickintosh.MenubarTray"))
        else {
            return;
        };
        let mut paths = Vec::with_capacity(items.len());
        for (path, item) in items {
            match builder.serve_at(path, item) {
                Ok(b) => {
                    builder = b;
                    paths.push(path);
                }
                Err(_) => return,
            }
        }
        let Ok(conn) = builder.build() else {
            return;
        };

        let register_all = |conn: &Connection| {
            for path in &paths {
                let _ = conn.call_method(
                    Some("org.kde.StatusNotifierWatcher"),
                    "/StatusNotifierWatcher",
                    Some("org.kde.StatusNotifierWatcher"),
                    "RegisterStatusNotifierItem",
                    &(*path,),
                );
            }
        };

        let get_watcher_owner = |conn: &Connection| -> String {
            conn.call_method(
                Some("org.freedesktop.DBus"),
                "/org/freedesktop/DBus",
                Some("org.freedesktop.DBus"),
                "GetNameOwner",
                &("org.kde.StatusNotifierWatcher",),
            )
            .ok()
            .and_then(|r| r.body().deserialize::<String>().ok())
            .unwrap_or_default()
        };

        // Event-driven watcher monitoring via NameOwnerChanged -> zero idle D-Bus RPCs
        let rule = MatchRule::builder()
            .msg_type(zbus::message::Type::Signal)
            .sender("org.freedesktop.DBus")
            .and_then(|b| b.interface("org.freedesktop.DBus"))
            .and_then(|b| b.member("NameOwnerChanged"))
            .and_then(|b| b.arg(0, "org.kde.StatusNotifierWatcher"))
            .map(|b| b.build());

        if let Ok(rule) = rule {
            if let Ok(iter) = zbus::blocking::MessageIterator::for_match_rule(rule, &conn, Some(8))
            {
                let mut last_owner = get_watcher_owner(&conn);
                if !last_owner.is_empty() {
                    register_all(&conn);
                }

                for msg in iter {
                    let Ok(msg) = msg else { break };
                    if let Ok((_name, _old_owner, new_owner)) =
                        msg.body().deserialize::<(String, String, String)>()
                    {
                        if !new_owner.is_empty() && new_owner != last_owner {
                            register_all(&conn);
                            last_owner = new_owner;
                        } else if new_owner.is_empty() {
                            last_owner.clear();
                        }
                    }
                }
            }
        }

        // Fallback loop with adaptive backoff if signal stream ends
        let mut last_owner = String::new();
        loop {
            let cur_owner = get_watcher_owner(&conn);
            if !cur_owner.is_empty() && cur_owner != last_owner {
                register_all(&conn);
                last_owner = cur_owner;
            } else if cur_owner.is_empty() {
                last_owner.clear();
            }
            thread::sleep(Duration::from_secs(if last_owner.is_empty() { 4 } else { 30 }));
        }
    });
}

// ============================================================================
// 6. AirPods-Style Auto-Pause Media on Headphones Disconnect (pactl subscribe)
// ============================================================================
fn run_headphone_autopause_loop() {
    let get_default_sink = || -> String {
        Command::new("pactl")
            .arg("get-default-sink")
            .output()
            .ok()
            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
            .unwrap_or_default()
    };
    let is_headphone = |s: &str| -> bool {
        let low = s.to_lowercase();
        low.contains("bluez") || low.contains("headphone") || low.contains("headset")
    };

    let mut prev_sink = get_default_sink();
    loop {
        let mut cmd = Command::new("pactl");
        cmd.arg("subscribe")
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
                let reader = BufReader::new(stdout);
                for line in reader.lines().flatten() {
                    if line.contains("on server") || line.contains("remove' on sink") {
                        let cur = get_default_sink();
                        if cur != prev_sink {
                            if is_headphone(&prev_sink) && !is_headphone(&cur) {
                                // Check if anything is currently playing before pausing
                                let playing = Command::new("playerctl")
                                    .args(["-a", "status"])
                                    .output()
                                    .ok()
                                    .map(|o| String::from_utf8_lossy(&o.stdout).contains("Playing"))
                                    .unwrap_or(false);
                                if playing {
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
                            }
                            prev_sink = cur;
                        }
                    }
                }
            }
            let _ = child.wait();
        }
        thread::sleep(Duration::from_secs(3));
    }
}

// ============================================================================
// 7. Tinycast Countdown Timer Watcher (rings with chime + notification)
// ============================================================================
fn run_timer_watcher_loop() {
    let path = &runtime_dir().join("tinycast-timers.json");
    loop {
        if path.exists() {
            if let Ok(raw) = std::fs::read_to_string(path) {
                if let Ok(mut arr) = serde_json::from_str::<Vec<Value>>(&raw) {
                    let now = chrono::Utc::now().timestamp();
                    let mut remaining = Vec::new();
                    let mut fired = Vec::new();
                    for item in arr.drain(..) {
                        let ends = item.get("ends_at").and_then(|v| v.as_i64()).unwrap_or(0);
                        if ends > 0 && now >= ends {
                            let lbl = item
                                .get("label")
                                .and_then(|v| v.as_str())
                                .unwrap_or("Timer")
                                .to_string();
                            fired.push(lbl);
                        } else if ends > 0 {
                            remaining.push(item);
                        }
                    }
                    if !fired.is_empty() {
                        if remaining.is_empty() {
                            let _ = std::fs::remove_file(path);
                        } else if let Ok(s) = serde_json::to_string(&remaining) {
                            let _ = std::fs::write(path, s);
                        }
                        for lbl in fired {
                            play_sound(
                                "alarm.wav",
                                "/usr/share/sounds/freedesktop/stereo/complete.oga",
                                "0.70",
                            );
                            spawn_detached(
                                "notify-send",
                                &["-u", "critical", "-a", "Timer", "Timer Done", &lbl],
                            );
                        }
                    }
                }
            }
            thread::sleep(Duration::from_secs(1));
        } else {
            thread::sleep(Duration::from_secs(2));
        }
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

fn find_hp_fan_pwm() -> Option<PathBuf> {
    let dir = Path::new("/sys/devices/platform/hp-wmi/hwmon");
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

fn run_fan_curve_loop() {
    let cfg_path = home_dir().join(".config/quickintosh/fan-curve.json");
    let state_path = &runtime_dir().join("quickintosh-fan-state.json");
    let mut cached_cfg: Option<FanCurveConfig> = None;
    let mut cached_cfg_mtime: Option<SystemTime> = None;
    let mut cached_temp_path: Option<PathBuf> = resolve_cpu_temp_path();
    let mut cached_pwm_path: Option<PathBuf> = find_hp_fan_pwm();
    let mut last_state_json = String::new();
    let mut filtered_temp: f64 = 50.0;
    let mut last_pwm_state: Option<&'static str> = None;
    let mut failsafe_active = false;
    let mut hot_streak: u8 = 0;
    let mut last_mode = String::new();
    let mut last_rapl: Option<(u32, u32)> = None;
    let mut temp_read_failures: u32 = 0;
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
                    if let Some(parsed) = std::fs::read_to_string(&cfg_path)
                        .ok()
                        .and_then(|s| serde_json::from_str::<FanCurveConfig>(&s).ok())
                    {
                        cached_cfg = Some(parsed);
                        cached_cfg_mtime = Some(mtime);
                    }
                }
            }
        }
        // Never skip the thermal failsafe or RAPL limits if fan-curve.json is missing/invalid.
        let cfg = cached_cfg.as_ref().unwrap_or(&fallback_cfg);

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
        if raw_temp > filtered_temp {
            filtered_temp = raw_temp;
        } else if (filtered_temp - raw_temp) >= hyst {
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
        let on_ac = std::fs::read_to_string("/sys/class/power_supply/ADP1/online")
            .map(|s| s.trim() == "1")
            .unwrap_or(true);
        let desired_rapl = target_rapl_uw(on_ac, &mode, failsafe_active);
        if last_rapl != Some(desired_rapl) && write_rapl_limits(desired_rapl.0, desired_rapl.1) {
            last_rapl = Some(desired_rapl);
        }

        let (target_pct, backend): (Option<u8>, &'static str) = if failsafe_active || mode == "max" {
            // Maximum cooling via hp-wmi AND EC if enabled
            if write_hp_fan_pwm(&mut cached_pwm_path, "0\n") {
                last_pwm_state = Some("max");
            }
            if cfg.ec.enabled {
                if let Some(wreg) = cfg.ec.write_reg {
                    if let (Some(mreg), Some(mval)) = (cfg.ec.mode_reg, cfg.ec.mode_manual_val) {
                        ec_write_byte(mreg, mval);
                    }
                    ec_write_byte(wreg, pct_to_ec_val(100.0, &cfg.ec));
                }
            }
            (Some(100), if cfg.ec.enabled { "ec+hp-wmi" } else { "hp-wmi" })
        } else if mode == "auto" {
            if mode_changed || last_pwm_state != Some("auto") {
                if write_hp_fan_pwm(&mut cached_pwm_path, "2\n") {
                    last_pwm_state = Some("auto");
                }
                if cfg.ec.enabled {
                    if let (Some(mreg), Some(aval)) = (cfg.ec.mode_reg, cfg.ec.mode_auto_val) {
                        ec_write_byte(mreg, aval);
                    }
                }
            }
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

            if cfg.ec.enabled {
                if let Some(wreg) = cfg.ec.write_reg {
                    if last_pwm_state != Some("auto") && write_hp_fan_pwm(&mut cached_pwm_path, "2\n") {
                        last_pwm_state = Some("auto");
                    }
                    if let (Some(mreg), Some(mval)) = (cfg.ec.mode_reg, cfg.ec.mode_manual_val) {
                        ec_write_byte(mreg, mval);
                    }
                    let ec_val = pct_to_ec_val(pct as f64, &cfg.ec);
                    ec_write_byte(wreg, ec_val);
                    (Some(pct), "ec-pwm")
                } else {
                    (Some(pct), "hp-wmi-curve")
                }
            } else {
                // hp-wmi fallback: engages hardware Max Fan once curve/target >= 80%, restores Auto <= 65%
                if pct >= 80 && last_pwm_state != Some("max") {
                    if write_hp_fan_pwm(&mut cached_pwm_path, "0\n") {
                        last_pwm_state = Some("max");
                    }
                } else if pct <= 65 && last_pwm_state != Some("auto") {
                    if write_hp_fan_pwm(&mut cached_pwm_path, "2\n") {
                        last_pwm_state = Some("auto");
                    }
                }
                (Some(pct), "hp-wmi-curve")
            }
        };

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
        if payload != last_state_json {
            if std::fs::write(state_path, &payload).is_ok() {
                last_state_json = payload;
            }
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
    let stdbuf = if Path::new("/usr/bin/stdbuf").exists() {
        Some("/usr/bin/stdbuf")
    } else {
        None
    };
    if let Some(sb) = stdbuf {
        Command::new(sb)
            .args(["-oL", "/usr/bin/fprintd-verify", "-f", "any", user])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
    } else {
        Command::new("/usr/bin/fprintd-verify")
            .args(["-f", "any", user])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
    }
}

fn run_touchid_lock_watchdog() {
    let user = env::var("USER").unwrap_or_default();
    let flag_path = &runtime_dir().join("quickintosh-lock-active");
    let mut idle_ticks: u32 = 0;

    loop {
        // Ultra-low-overhead detection: instant via flag file, plus /proc fallback every ~1.5s
        let locked = if flag_path.exists() {
            if pgrep_exact("hyprlock") {
                true
            } else {
                // Clean up stale lock flag if hyprlock exited abnormally
                let _ = std::fs::remove_file(flag_path);
                let _ = std::fs::remove_file(runtime_dir().join("quickintosh-touchid-status"));
                false
            }
        } else {
            idle_ticks = idle_ticks.wrapping_add(1);
            idle_ticks % 5 == 0 && pgrep_exact("hyprlock")
        };

        if !locked {
            thread::sleep(Duration::from_millis(300));
            continue;
        }

        // Keep re-arming fprintd-verify for as long as hyprlock stays open (seconds or hours!)
        set_touchid_status(r#"<span weight="medium">Touch ID or Enter Password</span>"#);
        // Like macOS: after a few failed fingerprints, require the password.
        // Without a cap this loop would allow unlimited guesses, and these
        // attempts bypass PAM (and so pam_faillock) entirely.
        const MAX_FP_FAILURES: u32 = 5;
        let mut fp_failures: u32 = 0;
        while pgrep_exact("hyprlock") {
            if fp_failures >= MAX_FP_FAILURES {
                set_touchid_status(r#"<span weight="medium">Enter Password to Unlock</span>"#);
                while pgrep_exact("hyprlock") {
                    thread::sleep(Duration::from_millis(300));
                }
                break;
            }
            let Ok(mut child) = spawn_fprintd_verify(&user) else {
                thread::sleep(Duration::from_secs(1));
                continue;
            };

            let (tx, rx) = std::sync::mpsc::channel::<String>();
            if let Some(stdout) = child.stdout.take() {
                thread::spawn(move || {
                    let reader = BufReader::new(stdout);
                    for line in reader.lines().flatten() {
                        let _ = tx.send(line);
                    }
                });
            }

            let mut unlocked = false;
            let mut saw_nomatch = false;
            loop {
                // Drain real-time status lines from fprintd-verify (<5ms reaction!)
                while let Ok(line) = rx.try_recv() {
                    if line.contains("verify-match") {
                        set_touchid_status(
                            r##"<span weight="semibold" foreground="#a7c080">Unlocked with Touch ID</span>"##,
                        );
                        let _ = Command::new("pkill")
                            .args(["-USR1", "-x", "hyprlock"])
                            .stdout(Stdio::null())
                            .stderr(Stdio::null())
                            .status();
                        unlocked = true;
                        break;
                    } else if line.contains("verify-retry-scan") || line.contains("verify-swipe-too-short") {
                        set_touchid_status(
                            r##"<span weight="medium" foreground="#ffd60a">Press Finger Firmly &amp; Try Again</span>"##,
                        );
                    } else if line.contains("verify-finger-not-centered") {
                        set_touchid_status(
                            r##"<span weight="medium" foreground="#ffd60a">Center Finger on Touch ID</span>"##,
                        );
                    } else if line.contains("verify-remove-and-retry") {
                        set_touchid_status(
                            r##"<span weight="medium" foreground="#ffd60a">Lift Finger &amp; Touch Again</span>"##,
                        );
                    } else if line.contains("verify-no-match") {
                        saw_nomatch = true;
                        fp_failures += 1;
                        set_touchid_status(
                            r##"<span weight="medium" foreground="#ffd60a">Try Touch ID Again</span>"##,
                        );
                    }
                }

                if unlocked {
                    terminate_child_gracefully(&mut child);
                    for _ in 0..20 {
                        if !pgrep_exact("hyprlock") {
                            break;
                        }
                        thread::sleep(Duration::from_millis(80));
                    }
                    break;
                }

                if !pgrep_exact("hyprlock") {
                    // User unlocked via password -> cleanly SIGTERM fprintd-verify so sensor releases cleanly!
                    terminate_child_gracefully(&mut child);
                    unlocked = true;
                    break;
                }

                match child.try_wait() {
                    Ok(Some(_)) => {
                        // Drain any trailing lines emitted right at process exit
                        while let Ok(line) = rx.try_recv() {
                            if line.contains("verify-match") {
                                set_touchid_status(
                                    r##"<span weight="semibold" foreground="#a7c080">Unlocked with Touch ID</span>"##,
                                );
                                let _ = Command::new("pkill")
                                    .args(["-USR1", "-x", "hyprlock"])
                                    .stdout(Stdio::null())
                                    .stderr(Stdio::null())
                                    .status();
                                unlocked = true;
                            } else if line.contains("verify-no-match") {
                                saw_nomatch = true;
                                fp_failures += 1;
                            }
                        }
                        if unlocked {
                            for _ in 0..20 {
                                if !pgrep_exact("hyprlock") {
                                    break;
                                }
                                thread::sleep(Duration::from_millis(80));
                            }
                            break;
                        }
                        if saw_nomatch {
                            set_touchid_status(
                                r##"<span weight="medium" foreground="#ffd60a">Try Touch ID Again</span>"##,
                            );
                            for _ in 0..7 {
                                if !pgrep_exact("hyprlock") {
                                    unlocked = true;
                                    break;
                                }
                                thread::sleep(Duration::from_millis(100));
                            }
                            if !unlocked {
                                set_touchid_status(
                                    r#"<span weight="medium">Touch ID or Enter Password</span>"#,
                                );
                            }
                        } else {
                            // Silent auto-recovery from 60s Synaptics USB timeout / wake hiccup!
                            for _ in 0..4 {
                                if !pgrep_exact("hyprlock") {
                                    unlocked = true;
                                    break;
                                }
                                thread::sleep(Duration::from_millis(100));
                            }
                        }
                        break;
                    }
                    Ok(None) => {
                        thread::sleep(Duration::from_millis(60));
                    }
                    Err(_) => {
                        terminate_child_gracefully(&mut child);
                        break;
                    }
                }
            }
            if unlocked {
                break;
            }
        }
        let _ = std::fs::remove_file(runtime_dir().join("quickintosh-touchid-status"));
        thread::sleep(Duration::from_millis(250));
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
                !theirs.split(|&b| b == 0).any(|kv| kv == needle.as_bytes())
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

    thread::spawn(run_nightshift_loop);
    thread::spawn(run_suspend_lock_loop);
    thread::spawn(run_power_and_battery_loop);
    thread::spawn(run_headphone_autopause_loop);
    thread::spawn(run_timer_watcher_loop);
    thread::spawn(run_fan_curve_loop);
    thread::spawn(run_touchid_lock_watchdog);

    // Native Menubar Tray Icons (all 3 served over 1 shared D-Bus connection & thread!)
    spawn_menubar_icons(vec![
        (
            "/StatusNotifierItem/TailClip",
            MenubarTrayItem {
                id: "tailclip",
                title: "TailClip Universal Clipboard (Click: Hub · Right-click: History)",
                pixmap: render_sni_icon("clipboard"),
                click_prog: "~/.local/bin/tailclip",
                click_args: &["open"],
                mid_prog: "~/.local/bin/tinycast",
                mid_args: &["clipboard"],
            },
        ),
        (
            "/StatusNotifierItem/Refresh",
            MenubarTrayItem {
                id: "display-refresh",
                title: "Adaptive Refresh 60Hz/40Hz (Click: Toggle Hz · Right-click: Notes)",
                pixmap: render_sni_icon("display"),
                click_prog: "~/.config/quickintosh/hypr/power-profile.sh",
                click_args: &["toggle"],
                mid_prog: "~/.local/bin/tinycast",
                mid_args: &["notes"],
            },
        ),
        (
            "/StatusNotifierItem/AudioSwitch",
            MenubarTrayItem {
                id: "audio-switch",
                title: "Switch Audio Output (Click: B&O Speakers <-> Bluetooth/USB)",
                pixmap: render_sni_icon("audio"),
                click_prog: "~/.config/quickintosh/hypr/switch-audio-output.sh",
                click_args: &[],
                mid_prog: "~/.local/bin/tinycast",
                mid_args: &["open"],
            },
        ),
    ]);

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
}
