//! quickintosh-ambientd — Native macOS True Tone & Auto-Brightness daemon for Linux/Hyprland.
//!
//! Features:
//! - Pure Linux V4L2 ioctl ambient photometer & colorimeter (zero external capture deps).
//! - Never interrupts active camera apps (/proc/*/fd check), gives the camera up at once when
//!   an app opens it during a sample, skips when the session is locked or the screen is off.
//! - Samples less often while the light does not change and on battery, or only after an
//!   unlock (intervalSecs 0): every sample turns the camera's light on.
//! - Detects covered lens / physical HP camera privacy switch gracefully (solar CCT fallback).
//! - Apple True Tone von Kries chromatic adaptation (4700K..6500K) smoothly blended with Night Shift.
//! - Apple Auto-Brightness with calibrated black-pedestal photometry, hysteresis, and learned user bias.
//! - Unified flicker-free hyprsunset manager + instant Unix datagram control socket.

use std::env;
use std::ffi::CString;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixDatagram, UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

// Exact Linux x86_64 V4L2 ioctl constants (verified against linux/videodev2.h)
const VIDIOC_S_FMT: libc::c_ulong = 0xc0d05605;
const VIDIOC_REQBUFS: libc::c_ulong = 0xc0145608;
const VIDIOC_QUERYBUF: libc::c_ulong = 0xc0585609;
const VIDIOC_QBUF: libc::c_ulong = 0xc058560f;
const VIDIOC_DQBUF: libc::c_ulong = 0xc0585611;
const VIDIOC_STREAMON: libc::c_ulong = 0x40045612;
const VIDIOC_STREAMOFF: libc::c_ulong = 0x40045613;
const VIDIOC_G_CTRL: libc::c_ulong = 0xc008561b;
const VIDIOC_S_CTRL: libc::c_ulong = 0xc008561c;

const V4L2_BUF_TYPE_VIDEO_CAPTURE: u32 = 1;
const V4L2_MEMORY_MMAP: u32 = 1;
const V4L2_PIX_FMT_YUYV: u32 = 0x56595559;

// V4L2 control IDs
const V4L2_CID_AUTO_WHITE_BALANCE: u32 = 0x0098090c;
const V4L2_CID_WHITE_BALANCE_TEMPERATURE: u32 = 0x0098091a;
const V4L2_CID_EXPOSURE_AUTO: u32 = 0x009a0901;
const V4L2_CID_EXPOSURE_ABSOLUTE: u32 = 0x009a0902;
const V4L2_EXPOSURE_MANUAL: i32 = 1;

const CAPTURE_W: u32 = 320;
const CAPTURE_H: u32 = 240;
const BLACK_PEDESTAL: f64 = 22.0;

/// How far the learned brightness preference may move the automatic level.
const MAX_BIAS: f64 = 100.0;
/// Auto-brightness goes no lower than this, unless the user chose a lower level.
const MIN_AUTO_PCT: i32 = 12;
/// How long a real colour reading stays valid while another app uses the camera.
const READING_VALID: Duration = Duration::from_secs(45 * 60);
/// Retry delay after a cycle skipped for a locked, dimmed or switched-off screen. It
/// doubles up to the second value; lock-screen.sh asks for a sample after an unlock.
const RETRY_SKIPPED: Duration = Duration::from_secs(30);
const RETRY_SKIPPED_MAX: Duration = Duration::from_secs(120);
/// Steady light never stretches the interval beyond this (unless the user set more).
const MAX_STRETCHED: Duration = Duration::from_secs(600);

#[repr(C)]
struct V4l2Control {
    id: u32,
    value: i32,
}

#[repr(C)]
struct V4l2RequestBuffers {
    count: u32,
    buf_type: u32,
    memory: u32,
    capabilities: u32,
    flags: u8,
    reserved: [u8; 3],
}

#[derive(Clone, Debug, PartialEq)]
struct Config {
    true_tone: bool,
    auto_brightness: bool,
    night_shift: bool,
    night_temperature: i32,
    /// Seconds between samples; 0: none by itself, only when asked to (after an unlock).
    interval_secs: u64,
    user_bias: f64,
    /// Lowest automatic level, see MIN_AUTO_PCT: a user who chose less keeps it.
    floor_pct: i32,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            true_tone: true,
            auto_brightness: true,
            night_shift: false,
            night_temperature: 4000,
            interval_secs: 180,
            user_bias: 0.0,
            floor_pct: MIN_AUTO_PCT,
        }
    }
}

#[derive(Clone, Debug)]
struct AmbientReading {
    mean_y: f64,
    p90_y: f64,
    cct_k: f64,
    sensor_state: &'static str,
}

#[derive(Clone, Debug)]
struct LiveState {
    applied_temp_k: i32,
    ambient_cct_k: i32,
    ambient_lux: i32,
    lighting_label: String,
    target_brightness: i32,
    sensor_state: String,
    last_sample_epoch: u64,
    last_auto_brightness: Option<i32>,
    /// Automatic level of the last adjustment before the user's bias was added.
    last_base_pct: Option<f64>,
    true_tone_k: i32,
    /// When the camera last measured the room's colour.
    last_good: Option<Instant>,
    /// Result of the last sample, and how many in a row were like it.
    last_light: Option<Light>,
    steady: u32,
}

/// What one sample said, for "did the light change?".
#[derive(Clone, Copy, Debug, PartialEq)]
struct Light {
    base_pct: f64,
    true_tone_k: i32,
    sensor_state: &'static str,
}

impl Light {
    fn like(&self, o: &Light) -> bool {
        self.sensor_state == o.sensor_state
            && (self.base_pct - o.base_pct).abs() <= 4.0
            && (self.true_tone_k - o.true_tone_k).abs() <= 100
    }
}

impl LiveState {
    fn new(label: &str) -> Self {
        Self {
            applied_temp_k: 6500,
            ambient_cct_k: solar_fallback_cct().round() as i32,
            ambient_lux: 0,
            lighting_label: label.to_string(),
            target_brightness: read_backlight_pct().map(|v| v.0).unwrap_or(50),
            sensor_state: "starting".to_string(),
            last_sample_epoch: 0,
            last_auto_brightness: None,
            last_base_pct: None,
            true_tone_k: 5800,
            last_good: None,
            last_light: None,
            steady: 0,
        }
    }

    fn note_light(&mut self, now: Light) {
        // Compared with the first of the row, so that a slow dusk is not "steady".
        if self.last_light.is_some_and(|l| l.like(&now)) {
            self.steady = self.steady.saturating_add(1);
        } else {
            self.steady = 0;
            self.last_light = Some(now);
        }
    }
}

/// Pause after a sample. Each one powers up the camera and its light, so look less
/// often when nothing changes, and on battery.
fn sample_pause(interval: Duration, steady: u32, on_battery: bool) -> Duration {
    let factor = match steady {
        0 | 1 => 2,
        2..=4 => 4,
        _ => 6,
    } + u32::from(on_battery);
    (interval * factor / 2).min(MAX_STRETCHED.max(interval))
}

/// Pause after the `skips`-th skipped cycle in a row (counted from 1).
fn skipped_pause(interval: Duration, skips: u32) -> Duration {
    (RETRY_SKIPPED * (1 << skips.saturating_sub(1).min(4))).min(RETRY_SKIPPED_MAX).min(interval)
}

/// "Not by itself": ten years, which every clock here can hold.
const NEVER: Duration = Duration::from_secs(10 * 365 * 86_400);

fn valid_interval(secs: f64) -> u64 {
    if secs == 0.0 { 0 } else { (secs.round() as u64).clamp(30, 1800) }
}

/// Pause after a cycle that ran (`skips` is 0) or was skipped. A skipped one is still
/// owed, so it is tried again even when nothing else is planned.
fn next_pause(interval_secs: u64, skips: u32, steady: u32, on_battery: bool) -> Duration {
    let interval = Duration::from_secs(if interval_secs == 0 { 180 } else { interval_secs.max(30) });
    match (skips, interval_secs) {
        (0, 0) => NEVER,
        (0, _) => sample_pause(interval, steady, on_battery),
        _ => skipped_pause(interval, skips),
    }
}

/// Running from the battery: there is a mains adapter and none is online.
fn on_battery(dir: &Path) -> bool {
    let read = |p: PathBuf| fs::read_to_string(p).unwrap_or_default().trim().to_string();
    let Ok(rd) = fs::read_dir(dir) else { return false };
    let mains: Vec<bool> = rd
        .flatten()
        .filter(|e| read(e.path().join("type")) == "Mains")
        .map(|e| read(e.path().join("online")) == "1")
        .collect();
    !mains.is_empty() && !mains.contains(&true)
}

// ---------- Shutdown ----------
static STOP: AtomicBool = AtomicBool::new(false);
static SIGNAL_PIPE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_signal(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
    unsafe {
        let errno = libc::__errno_location();
        let saved = *errno;
        libc::write(SIGNAL_PIPE.load(Ordering::Relaxed), b"x".as_ptr().cast(), 1);
        *errno = saved;
    }
}

fn stopping() -> bool {
    STOP.load(Ordering::SeqCst)
}

/// SIGTERM / SIGINT finish the current step instead of killing us in the middle
/// of a camera sample, which would leave the webcam with our measuring settings.
fn install_signal_handler() -> RawFd {
    let mut fds = [-1i32; 2];
    unsafe {
        if libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK) == 0 {
            SIGNAL_PIPE.store(fds[1], Ordering::SeqCst);
        }
        let mut sa: libc::sigaction = std::mem::zeroed();
        sa.sa_sigaction = on_signal as extern "C" fn(libc::c_int) as usize;
        sa.sa_flags = libc::SA_RESTART;
        libc::sigemptyset(&mut sa.sa_mask);
        libc::sigaction(libc::SIGTERM, &sa, ptr::null_mut());
        libc::sigaction(libc::SIGINT, &sa, ptr::null_mut());
    }
    fds[0]
}

/// Seconds since boot including suspend, unlike `Instant`: after a night asleep
/// the room has to be measured again right away.
fn boot_secs() -> f64 {
    unsafe {
        let mut ts: libc::timespec = std::mem::zeroed();
        libc::clock_gettime(libc::CLOCK_BOOTTIME, &mut ts);
        ts.tv_sec as f64 + ts.tv_nsec as f64 / 1e9
    }
}

fn home_dir() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

fn runtime_dir() -> PathBuf {
    // Never /tmp: another user could plant our directory or socket there first.
    env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

fn config_path() -> PathBuf {
    home_dir().join(".config/quickintosh/ambient.json")
}

fn ambient_runtime_dir() -> PathBuf {
    runtime_dir().join("quickintosh-ambient")
}

/// Create `dir` for this user only, and refuse one that somebody else controls.
fn ensure_private_dir(dir: &Path) -> std::io::Result<()> {
    if let Err(e) = fs::DirBuilder::new().mode(0o700).create(dir) {
        if e.kind() != std::io::ErrorKind::AlreadyExists {
            return Err(e);
        }
    }
    let m = fs::symlink_metadata(dir)?;
    if !m.is_dir() || m.uid() != unsafe { libc::getuid() } {
        return Err(std::io::Error::new(
            std::io::ErrorKind::PermissionDenied,
            "not a directory owned by this user",
        ));
    }
    if m.mode() & 0o077 != 0 {
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

fn state_path() -> PathBuf {
    ambient_runtime_dir().join("state.json")
}

fn socket_path() -> PathBuf {
    ambient_runtime_dir().join("cmd.sock")
}

fn lock_path() -> PathBuf {
    ambient_runtime_dir().join("daemon.lock")
}

fn brightness_json_path() -> PathBuf {
    runtime_dir().join("quickintosh-brightness/value.json")
}

fn now_epoch() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn local_hour_f64() -> f64 {
    unsafe {
        let t = libc::time(ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&t, &mut tm);
        tm.tm_hour as f64 + (tm.tm_min as f64) / 60.0
    }
}

/// Minimal zero-dependency JSON field extractor for our flat config file.
fn parse_json_bool(src: &str, key: &str) -> Option<bool> {
    let needle = format!("\"{}\"", key);
    let idx = src.find(&needle)?;
    let rest = src[idx + needle.len()..].trim_start();
    let rest = rest.strip_prefix(':')?.trim_start();
    if rest.starts_with("true") {
        Some(true)
    } else if rest.starts_with("false") {
        Some(false)
    } else {
        None
    }
}

fn parse_json_f64(src: &str, key: &str) -> Option<f64> {
    let needle = format!("\"{}\"", key);
    let idx = src.find(&needle)?;
    let rest = src[idx + needle.len()..].trim_start();
    let rest = rest.strip_prefix(':')?.trim_start();
    let end = rest
        .find(|c: char| !c.is_ascii_digit() && c != '-' && c != '+' && c != '.')
        .unwrap_or(rest.len());
    rest[..end].parse::<f64>().ok()
}

/// Overlay the settings found in `text` on `cfg`. The file is rewritten in place
/// by several programs, so a key that is missing right now keeps its value.
fn merge_config(mut cfg: Config, text: &str) -> Config {
    if let Some(v) = parse_json_bool(text, "trueTone") {
        cfg.true_tone = v;
    }
    if let Some(v) = parse_json_bool(text, "autoBrightness") {
        cfg.auto_brightness = v;
    }
    if let Some(v) = parse_json_bool(text, "nightShift") {
        cfg.night_shift = v;
    }
    if let Some(v) = parse_json_f64(text, "nightTemperature") {
        cfg.night_temperature = (v.round() as i32).clamp(2500, 6000);
    }
    if let Some(v) = parse_json_f64(text, "intervalSecs") {
        cfg.interval_secs = valid_interval(v);
    }
    if let Some(v) = parse_json_f64(text, "userBias") {
        cfg.user_bias = v.clamp(-MAX_BIAS, MAX_BIAS);
    }
    if let Some(v) = parse_json_f64(text, "floorPct") {
        cfg.floor_pct = (v.round() as i32).clamp(1, MIN_AUTO_PCT);
    }
    cfg
}

/// Current settings: `base` updated from the file.
fn load_config(base: Config) -> Config {
    match fs::read_to_string(config_path()) {
        Ok(text) => merge_config(base, &text),
        Err(e) => {
            // Only a missing file gets created; any other error must not wipe it.
            if e.kind() == std::io::ErrorKind::NotFound {
                save_config(&base);
            }
            base
        }
    }
}

fn save_config(cfg: &Config) {
    let path = config_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let body = format!(
        "{{\n  \"trueTone\": {},\n  \"autoBrightness\": {},\n  \"nightShift\": {},\n  \"nightTemperature\": {},\n  \"intervalSecs\": {},\n  \"userBias\": {:.1},\n  \"floorPct\": {}\n}}\n",
        cfg.true_tone,
        cfg.auto_brightness,
        cfg.night_shift,
        cfg.night_temperature,
        cfg.interval_secs,
        cfg.user_bias,
        cfg.floor_pct
    );
    if let Err(e) = replace_file(&path, &body) {
        eprintln!("quickintosh-ambientd: cannot save {}: {e}", path.display());
    }
}

/// In one step: half a file would be read as the defaults, which turn the camera and the automatic
/// brightness on. Follows a symlink.
fn replace_file(path: &Path, body: &str) -> std::io::Result<()> {
    let target = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let tmp = target.with_extension("json.tmp");
    let done = File::create(&tmp)
        .and_then(|mut f| f.write_all(body.as_bytes()).and_then(|()| f.sync_all()))
        .and_then(|()| fs::rename(&tmp, &target));
    if done.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    done
}

fn write_state(cfg: &Config, st: &LiveState) {
    let dir = ambient_runtime_dir();
    let _ = ensure_private_dir(&dir);
    let path = state_path();
    let tmp = dir.join("state.json.tmp");
    let body = format!(
        "{{\"trueTone\":{},\"autoBrightness\":{},\"nightShift\":{},\"nightTemperature\":{},\"appliedTempK\":{},\"trueToneK\":{},\"ambientCctK\":{},\"ambientLux\":{},\"lightingLabel\":\"{}\",\"targetBrightness\":{},\"sensorState\":\"{}\",\"lastSampleEpoch\":{},\"intervalSecs\":{}}}\n",
        cfg.true_tone,
        cfg.auto_brightness,
        cfg.night_shift,
        cfg.night_temperature,
        st.applied_temp_k,
        st.true_tone_k,
        st.ambient_cct_k,
        st.ambient_lux,
        st.lighting_label.replace('"', ""),
        st.target_brightness,
        st.sensor_state.replace('"', ""),
        st.last_sample_epoch,
        cfg.interval_secs
    );
    if fs::write(&tmp, body).is_ok() {
        let _ = fs::rename(&tmp, &path);
    }
}

fn process_running(exact_name: &str) -> bool {
    if let Ok(entries) = fs::read_dir("/proc") {
        for entry in entries.flatten() {
            let fname = entry.file_name();
            let s = fname.to_string_lossy();
            if !s.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            if let Ok(comm) = fs::read_to_string(entry.path().join("comm")) {
                if comm.trim() == exact_name {
                    // Ignore zombie (<defunct>) children that haven't been reaped yet.
                    if let Ok(stat) = fs::read_to_string(entry.path().join("stat")) {
                        if let Some(after_comm) = stat.rsplit_once(')') {
                            if after_comm.1.trim_start().starts_with('Z') {
                                continue;
                            }
                        }
                    }
                    return true;
                }
            }
        }
    }
    false
}

/// The camera to measure with: the laptop's own (HP Wide Vision, 05c8:03d3) if it is
/// there, else the first. Only index 0 of a camera gives pictures, and a virtual one
/// (OBS) has no device behind it. Same rule as hypr/find-device.sh.
fn find_camera(sys: &Path, dev: &Path) -> Option<PathBuf> {
    let read = |p: PathBuf| fs::read_to_string(p).unwrap_or_default().trim().to_string();
    let mut found: Vec<(bool, u32, PathBuf)> = fs::read_dir(sys)
        .ok()?
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            let number = name.strip_prefix("video")?.parse().ok()?;
            let (node, p) = (dev.join(&name), e.path());
            if !p.join("device").exists() || read(p.join("index")) != "0" || !node.exists() {
                return None;
            }
            let usb = |f: &str| read(p.join("device/..").join(f));
            let other = (usb("idVendor"), usb("idProduct")) != ("05c8".into(), "03d3".into());
            Some((other, number, node))
        })
        .collect();
    found.sort();
    found.into_iter().next().map(|(_, _, node)| node)
}

/// Watch for anybody opening `dev` from now on.
fn watch_opens(dev: &Path) -> Option<OwnedFd> {
    let c = CString::new(dev.as_os_str().as_encoded_bytes()).ok()?;
    let fd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
    if fd < 0 {
        return None;
    }
    let fd = unsafe { OwnedFd::from_raw_fd(fd) };
    (unsafe { libc::inotify_add_watch(fd.as_raw_fd(), c.as_ptr(), libc::IN_OPEN) } >= 0).then_some(fd)
}

/// Returns true if any other process currently holds the camera open (e.g. Zoom, Discord, Meet).
fn camera_in_use(dev_path: &Path) -> bool {
    let my_pid = std::process::id().to_string();
    if let Ok(entries) = fs::read_dir("/proc") {
        for entry in entries.flatten() {
            let pid_str = entry.file_name().to_string_lossy().into_owned();
            if pid_str == my_pid || !pid_str.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            let fd_dir = entry.path().join("fd");
            if let Ok(fds) = fs::read_dir(fd_dir) {
                for fd in fds.flatten() {
                    if let Ok(target) = fs::read_link(fd.path()) {
                        if target == dev_path {
                            return true;
                        }
                    }
                }
            }
        }
    }
    false
}

/// False only if every monitor is off: with the lid panel off and an external
/// display on, the user is still there.
fn any_display_on(monitors_json: &str) -> bool {
    let compact: String = monitors_json.split_whitespace().collect();
    compact.contains("\"dpmsStatus\":true") || !compact.contains("\"dpmsStatus\":false")
}

/// One request over Hyprland's IPC socket, or else through hyprctl.
fn hypr_request(req: &str) -> Option<String> {
    let direct = || -> std::io::Result<String> {
        let sig = env::var_os("HYPRLAND_INSTANCE_SIGNATURE").ok_or(std::io::ErrorKind::NotFound)?;
        let mut s = UnixStream::connect(runtime_dir().join("hypr").join(sig).join(".socket.sock"))?;
        s.set_read_timeout(Some(Duration::from_millis(500)))?;
        s.set_write_timeout(Some(Duration::from_millis(500)))?;
        s.write_all(format!("j/{req}").as_bytes())?;
        let mut out = Vec::new();
        s.read_to_end(&mut out)?;
        Ok(String::from_utf8_lossy(&out).into_owned())
    };
    direct().ok().filter(|r| !r.is_empty()).or_else(|| {
        let out = Command::new("hyprctl").args([req, "-j"]).stderr(Stdio::null()).output().ok()?;
        out.status.success().then(|| String::from_utf8_lossy(&out.stdout).into_owned())
    })
}

/// Is somebody looking at the desktop? Not while it is locked or every screen is off.
fn desktop_visible() -> bool {
    let locked = hypr_request("locked").and_then(|r| parse_json_bool(&r, "locked"));
    // A Hyprland that does not say: look for the lock program.
    !locked.unwrap_or_else(|| process_running("hyprlock"))
        && hypr_request("monitors").is_none_or(|m| any_display_on(&m))
}

fn find_hyprsunset_bin() -> String {
    // From the Quickintosh bundle, which is on the session PATH.
    "hyprsunset".to_string()
}

static HYPRSUNSET_FAIL_UNTIL: std::sync::Mutex<Option<Instant>> = std::sync::Mutex::new(None);

#[derive(Clone, Copy, PartialEq, Eq)]
enum Sunset {
    Running,
    /// Just started by us, so it shows neutral colours whatever was set before.
    Started,
    Unavailable,
}

fn ensure_hyprsunset_running() -> Sunset {
    if process_running("hyprsunset") {
        return Sunset::Running;
    }
    if let Ok(g) = HYPRSUNSET_FAIL_UNTIL.lock() {
        if g.is_some_and(|until| Instant::now() < until) {
            return Sunset::Unavailable;
        }
    }
    let bin = find_hyprsunset_bin();
    match Command::new(bin)
        .arg("--identity")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        Ok(mut child) => {
            thread::spawn(move || {
                let _ = child.wait();
            });
            thread::sleep(Duration::from_millis(450));
            Sunset::Started
        }
        Err(_) => {
            if let Ok(mut g) = HYPRSUNSET_FAIL_UNTIL.lock() {
                *g = Some(Instant::now() + Duration::from_secs(15));
            }
            Sunset::Unavailable
        }
    }
}

fn sunset_request(temp_k: i32) -> String {
    if temp_k >= 6480 {
        "identity".to_string()
    } else {
        format!("temperature {}", temp_k.clamp(2500, 6500))
    }
}

/// One request over hyprsunset's own socket, as `hyprctl hyprsunset` does it, but
/// without starting a process for each step of an animation.
fn sunset_socket_request(sock: &Path, req: &str) -> std::io::Result<bool> {
    let mut s = UnixStream::connect(sock)?;
    s.set_read_timeout(Some(Duration::from_millis(500)))?;
    s.set_write_timeout(Some(Duration::from_millis(500)))?;
    s.write_all(req.as_bytes())?;
    let mut buf = [0u8; 128];
    let n = s.read(&mut buf)?;
    Ok(buf[..n].starts_with(b"ok"))
}

/// Set the temperature of a running hyprsunset.
fn set_hyprsunset_temp(temp_k: i32) -> bool {
    let req = sunset_request(temp_k);
    if let Some(sig) = env::var_os("HYPRLAND_INSTANCE_SIGNATURE") {
        let sock = runtime_dir().join("hypr").join(sig).join(".hyprsunset.sock");
        if sunset_socket_request(&sock, &req).unwrap_or(false) {
            return true;
        }
    }
    Command::new("hyprctl")
        .arg("hyprsunset")
        .args(req.split(' '))
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn animate_color_temp(current_k: &mut i32, target_k: i32) {
    let target = target_k.clamp(2500, 6500);
    if target >= 6480 && *current_k >= 6480 {
        return; // neutral either way, no need for a running hyprsunset
    }
    match ensure_hyprsunset_running() {
        Sunset::Running => {}
        Sunset::Started => {
            *current_k = 6500; // e.g. after it crashed
            // It ignores requests until its socket is up, which takes longer on a
            // busy system; the colour would stay neutral until the next cycle.
            for _ in 0..20 {
                if stopping() || set_hyprsunset_temp(6500) {
                    break;
                }
                thread::sleep(Duration::from_millis(100));
            }
        }
        Sunset::Unavailable => return,
    }
    let diff = target - *current_k;
    if diff.abs() < 25 {
        if target >= 6480 && *current_k < 6480 && set_hyprsunset_temp(6500) {
            *current_k = 6500;
        }
        return;
    }
    let steps = (diff.abs() / 35).clamp(6, 26);
    let start = *current_k;
    for i in 1..=steps {
        if stopping() {
            return;
        }
        // Smooth cubic ease-in-out
        let t = (i as f64) / (steps as f64);
        let ease = if t < 0.5 {
            4.0 * t * t * t
        } else {
            1.0 - (-2.0 * t + 2.0).powi(3) / 2.0
        };
        let k = (start as f64 + (target - start) as f64 * ease).round() as i32;
        if !set_hyprsunset_temp(k) {
            return;
        }
        *current_k = k;
        thread::sleep(Duration::from_millis(45));
    }
}

/// The panel's backlight: Intel's own if there is one, else the kind that controls the
/// hardware most directly. Same rule as hypr/find-device.sh and quickintosh-helperd.
fn find_backlight(dir: &Path) -> Option<PathBuf> {
    let mut found: Vec<(usize, PathBuf)> = fs::read_dir(dir)
        .ok()?
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.join("max_brightness").exists())
        .map(|p| {
            let kind = fs::read_to_string(p.join("type")).unwrap_or_default();
            let rank = if p.ends_with("intel_backlight") {
                0
            } else {
                1 + ["raw", "platform", "firmware"].iter().position(|k| *k == kind.trim()).unwrap_or(3)
            };
            (rank, p)
        })
        .collect();
    found.sort();
    found.into_iter().next().map(|(_, p)| p)
}

fn backlight() -> Option<PathBuf> {
    find_backlight(Path::new("/sys/class/backlight"))
}

fn read_backlight_pct() -> Option<(i32, i32, i32)> {
    let base = backlight()?;
    let read = |f: &str| fs::read_to_string(base.join(f)).ok()?.trim().parse::<i32>().ok();
    let cur = read("brightness")?;
    let max = read("max_brightness")?;
    if max <= 0 {
        return None;
    }
    let pct = ((cur as f64 / max as f64) * 100.0).round() as i32;
    Some((pct.clamp(0, 100), cur, max))
}

fn write_brightness_value_json(pct: i32) {
    let path = brightness_json_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0);
    let body = format!(
        "{{\"available\": true, \"value\": {}, \"backend\": \"backlight\", \"automatic\": true, \"at\": {:.6}}}",
        pct.clamp(0, 100),
        ts
    );
    // Write in-place to preserve inode for Quickshell FileView watchChanges.
    let _ = fs::write(&path, body);
}

fn set_backlight_raw(raw: i32) -> bool {
    let Some(dev) = backlight() else { return false };
    // A fade is 14 steps: start no process for them where the file may be written.
    if fs::write(dev.join("brightness"), format!("{raw}\n")).is_ok() {
        return true;
    }
    let name = dev.file_name().and_then(|n| n.to_str()).unwrap_or("intel_backlight");
    Command::new("brightnessctl")
        .args(["-q", "-d", name, "set", &raw.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Fade the backlight. Returns the level it ended at (or was heading for, if the
/// user took over), so that a later manual change can be recognised.
fn animate_brightness_to(target_pct: i32, floor_pct: i32) -> Option<i32> {
    let (cur_pct, cur_raw, max_raw) = read_backlight_pct()?;
    let target_pct = target_pct.clamp(floor_pct, 100);
    if (target_pct - cur_pct).abs() <= 3 {
        return Some(cur_pct);
    }
    let target_raw = ((target_pct as f64 / 100.0) * max_raw as f64).round() as i32;
    let min_raw = (max_raw / 100).max(1);
    let steps = 14;
    let mut failed = false;
    for i in 1..=steps {
        if stopping() {
            break;
        }
        let t = i as f64 / steps as f64;
        // Smooth ease-out cubic
        let ease = 1.0 - (1.0 - t).powi(3);
        let raw = ((cur_raw as f64 + (target_raw - cur_raw) as f64 * ease).round() as i32)
            .clamp(min_raw, max_raw);
        if !set_backlight_raw(raw) {
            failed = true;
            break;
        }
        thread::sleep(Duration::from_millis(32));
        // Someone else moved it (brightness keys, slider): the user wins.
        if read_backlight_pct().is_some_and(|(_, now, _)| (now - raw).abs() > (max_raw / 200).max(1)) {
            return Some(target_pct);
        }
    }
    let actual_pct = read_backlight_pct().map(|v| v.0);
    if failed {
        if let Some(p) = actual_pct {
            write_brightness_value_json(p);
        }
        return None;
    }
    let final_pct = actual_pct.unwrap_or(target_pct);
    write_brightness_value_json(final_pct);
    Some(final_pct)
}

fn v4l2_get_ctrl(fd: libc::c_int, id: u32) -> Option<i32> {
    let mut ctrl = V4l2Control { id, value: 0 };
    let rc = unsafe { libc::ioctl(fd, VIDIOC_G_CTRL as _, &mut ctrl as *mut V4l2Control) };
    (rc == 0).then_some(ctrl.value)
}

fn v4l2_set_ctrl(fd: libc::c_int, id: u32, value: i32) {
    let mut ctrl = V4l2Control { id, value };
    unsafe {
        libc::ioctl(fd, VIDIOC_S_CTRL as _, &mut ctrl as *mut V4l2Control);
    }
}

/// The user's webcam settings (e.g. from webcam-preset.sh), put back after a sample.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct CamControls {
    auto_wb: Option<i32>,
    wb_temp: Option<i32>,
    exposure_mode: Option<i32>,
    exposure_abs: Option<i32>,
}

impl CamControls {
    fn read(fd: libc::c_int) -> Self {
        Self {
            auto_wb: v4l2_get_ctrl(fd, V4L2_CID_AUTO_WHITE_BALANCE),
            wb_temp: v4l2_get_ctrl(fd, V4L2_CID_WHITE_BALANCE_TEMPERATURE),
            exposure_mode: v4l2_get_ctrl(fd, V4L2_CID_EXPOSURE_AUTO),
            exposure_abs: v4l2_get_ctrl(fd, V4L2_CID_EXPOSURE_ABSOLUTE),
        }
    }

    /// Writes that restore these settings, in order: the driver only accepts a
    /// manual value while the matching automatic mode is off.
    fn restore_plan(&self) -> Vec<(u32, i32)> {
        let mut plan = Vec::new();
        if let Some(t) = self.wb_temp {
            plan.push((V4L2_CID_WHITE_BALANCE_TEMPERATURE, t));
        }
        plan.push((V4L2_CID_AUTO_WHITE_BALANCE, self.auto_wb.unwrap_or(1)));
        if let Some(m) = self.exposure_mode {
            plan.push((V4L2_CID_EXPOSURE_AUTO, m));
            if let (V4L2_EXPOSURE_MANUAL, Some(v)) = (m, self.exposure_abs) {
                plan.push((V4L2_CID_EXPOSURE_ABSOLUTE, v));
            }
        }
        plan
    }

    fn to_text(self) -> String {
        [self.auto_wb, self.wb_temp, self.exposure_mode, self.exposure_abs]
            .map(|v| v.map_or("-".to_string(), |v| v.to_string()))
            .join(" ")
    }

    fn from_text(s: &str) -> Option<Self> {
        let v: Vec<Option<i32>> = s.split_whitespace().map(|w| w.parse().ok()).collect();
        let [auto_wb, wb_temp, exposure_mode, exposure_abs] = v[..] else { return None };
        Some(Self { auto_wb, wb_temp, exposure_mode, exposure_abs })
    }
}

/// Holds the original settings while a sample runs. If it exists before one, the
/// last sample was killed and the camera still has our measuring settings.
fn cam_backup_path() -> PathBuf {
    ambient_runtime_dir().join("camera-controls")
}

/// Pure-Linux V4L2 single-burst ambient capture (~0.6s, immediately restores all controls & closes device).
fn sample_webcam_ambient() -> Result<AmbientReading, &'static str> {
    static REPORT: std::sync::Once = std::sync::Once::new();
    let Some(dev) = find_camera(Path::new("/sys/class/video4linux"), Path::new("/dev")) else {
        REPORT.call_once(|| eprintln!("quickintosh-ambientd: no camera found, following the time of day"));
        return Err("unavailable");
    };
    if camera_in_use(&dev) {
        return Err("busy");
    }
    let c_dev = CString::new(dev.as_os_str().as_encoded_bytes()).map_err(|_| "unavailable")?;
    let fd = unsafe { libc::open(c_dev.as_ptr(), libc::O_RDWR | libc::O_NONBLOCK | libc::O_CLOEXEC) };
    if fd < 0 {
        return Err("unavailable");
    }
    // After our own open: from here on it reports only others.
    let opens = watch_opens(&dev);
    let opens_fd = opens.as_ref().map_or(-1, |f| f.as_raw_fd());

    let original = fs::read_to_string(cam_backup_path())
        .ok()
        .and_then(|s| CamControls::from_text(&s))
        .unwrap_or_else(|| CamControls::read(fd));
    let _ = fs::write(cam_backup_path(), original.to_text());

    // RAII guard: ALWAYS restore the user's controls & close fd even on early return.
    struct CamGuard {
        original: CamControls,
        fd: libc::c_int,
        streaming: bool,
        maps: Vec<(*mut libc::c_void, usize)>,
    }
    impl Drop for CamGuard {
        fn drop(&mut self) {
            if self.streaming {
                let mut t = V4L2_BUF_TYPE_VIDEO_CAPTURE;
                unsafe {
                    libc::ioctl(self.fd, VIDIOC_STREAMOFF as _, &mut t as *mut u32);
                }
            }
            for &(ptr, len) in &self.maps {
                if !ptr.is_null() && ptr != libc::MAP_FAILED && len > 0 {
                    unsafe {
                        libc::munmap(ptr, len);
                    }
                }
            }
            for (id, value) in self.original.restore_plan() {
                v4l2_set_ctrl(self.fd, id, value);
            }
            let _ = fs::remove_file(cam_backup_path());
            unsafe {
                libc::close(self.fd);
            }
        }
    }

    let mut guard = CamGuard {
        original,
        fd,
        streaming: false,
        maps: Vec::new(),
    };

    // Use Aperture Priority AE (works in dark rooms AND daylight) + neutral 5000K fixed WB so we measure true ambient tint!
    v4l2_set_ctrl(fd, V4L2_CID_EXPOSURE_AUTO, 3);
    v4l2_set_ctrl(fd, V4L2_CID_AUTO_WHITE_BALANCE, 0);
    v4l2_set_ctrl(fd, V4L2_CID_WHITE_BALANCE_TEMPERATURE, 5000);

    // VIDIOC_S_FMT (208 bytes, verified offsets: type=0, w=8, h=12, fmt=16, field=20)
    let mut fmt_buf = [0u8; 208];
    fmt_buf[0..4].copy_from_slice(&V4L2_BUF_TYPE_VIDEO_CAPTURE.to_ne_bytes());
    fmt_buf[8..12].copy_from_slice(&CAPTURE_W.to_ne_bytes());
    fmt_buf[12..16].copy_from_slice(&CAPTURE_H.to_ne_bytes());
    fmt_buf[16..20].copy_from_slice(&V4L2_PIX_FMT_YUYV.to_ne_bytes());
    fmt_buf[20..24].copy_from_slice(&1u32.to_ne_bytes()); // V4L2_FIELD_NONE
    if unsafe { libc::ioctl(fd, VIDIOC_S_FMT as _, fmt_buf.as_mut_ptr()) } < 0 {
        return Err("fmt_error");
    }

    let width = u32::from_ne_bytes(fmt_buf[8..12].try_into().unwrap()) as usize;
    let height = u32::from_ne_bytes(fmt_buf[12..16].try_into().unwrap()) as usize;
    let bpl = u32::from_ne_bytes(fmt_buf[24..28].try_into().unwrap()) as usize;
    // The driver may substitute another format; those bytes are not pixels to us.
    let fourcc = u32::from_ne_bytes(fmt_buf[16..20].try_into().unwrap());
    if width == 0 || height == 0 || bpl < width * 2 || fourcc != V4L2_PIX_FMT_YUYV {
        return Err("fmt_error");
    }

    let mut req = V4l2RequestBuffers {
        count: 4,
        buf_type: V4L2_BUF_TYPE_VIDEO_CAPTURE,
        memory: V4L2_MEMORY_MMAP,
        capabilities: 0,
        flags: 0,
        reserved: [0; 3],
    };
    if unsafe { libc::ioctl(fd, VIDIOC_REQBUFS as _, &mut req as *mut V4l2RequestBuffers) } < 0
        || req.count == 0
    {
        return Err("busy");
    }

    for idx in 0..req.count {
        let mut buf = [0u8; 88];
        buf[0..4].copy_from_slice(&idx.to_ne_bytes());
        buf[4..8].copy_from_slice(&V4L2_BUF_TYPE_VIDEO_CAPTURE.to_ne_bytes());
        buf[60..64].copy_from_slice(&V4L2_MEMORY_MMAP.to_ne_bytes());
        if unsafe { libc::ioctl(fd, VIDIOC_QUERYBUF as _, buf.as_mut_ptr()) } < 0 {
            return Err("buf_error");
        }
        let offset = u32::from_ne_bytes(buf[64..68].try_into().unwrap()) as libc::off_t;
        let length = u32::from_ne_bytes(buf[72..76].try_into().unwrap()) as usize;
        let ptr = unsafe {
            libc::mmap(
                ptr::null_mut(),
                length,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fd,
                offset,
            )
        };
        if ptr == libc::MAP_FAILED {
            return Err("mmap_error");
        }
        guard.maps.push((ptr, length));

        if unsafe { libc::ioctl(fd, VIDIOC_QBUF as _, buf.as_mut_ptr()) } < 0 {
            return Err("qbuf_error");
        }
    }

    let mut stream_type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if unsafe { libc::ioctl(fd, VIDIOC_STREAMON as _, &mut stream_type as *mut u32) } < 0 {
        return Err("busy");
    }
    guard.streaming = true;

    // Skip ~14 warmup frames so CMOS AE/pedestal stabilizes, then average 3 clean frames.
    let total_frames = 17;
    let mut sum_mean_y = 0.0;
    let mut sum_p90_y = 0.0;
    let mut sum_range = 0.0;
    let mut sum_r = 0.0;
    let mut sum_g = 0.0;
    let mut sum_b = 0.0;
    let mut lit_count: usize = 0;
    let mut fallback_r = 0.0;
    let mut fallback_g = 0.0;
    let mut fallback_b = 0.0;
    let mut fallback_count: usize = 0;
    let mut used_frames = 0;

    let deadline = Instant::now() + Duration::from_secs(3);
    let mut got = 0;
    while got < total_frames && Instant::now() < deadline {
        if stopping() {
            return Err("stopping");
        }
        let mut pfds = [
            libc::pollfd { fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: opens_fd, events: libc::POLLIN, revents: 0 },
        ];
        let pr = unsafe { libc::poll(pfds.as_mut_ptr(), 2, 500) };
        if pr <= 0 {
            continue;
        }
        // An app wants the camera, and cannot start it while we stream: let go now.
        if pfds[1].revents != 0 {
            return Err("busy");
        }
        if pfds[0].revents & libc::POLLIN == 0 {
            return Err("unavailable"); // POLLERR / POLLHUP: unplugged or switched off
        }
        let mut buf = [0u8; 88];
        buf[4..8].copy_from_slice(&V4L2_BUF_TYPE_VIDEO_CAPTURE.to_ne_bytes());
        buf[60..64].copy_from_slice(&V4L2_MEMORY_MMAP.to_ne_bytes());
        if unsafe { libc::ioctl(fd, VIDIOC_DQBUF as _, buf.as_mut_ptr()) } < 0 {
            if std::io::Error::last_os_error().raw_os_error() == Some(libc::EAGAIN) {
                continue;
            }
            return Err("unavailable");
        }
        let idx = u32::from_ne_bytes(buf[0..4].try_into().unwrap()) as usize;
        let bytesused = u32::from_ne_bytes(buf[8..12].try_into().unwrap()) as usize;

        if got >= total_frames - 3 && idx < guard.maps.len() {
            let (mptr, mlen) = guard.maps[idx];
            let valid = bytesused.min(mlen);
            let data = unsafe { std::slice::from_raw_parts(mptr as *const u8, valid) };
            let mut ys = Vec::with_capacity((height / 2) * (width / 4));
            let mut min_y = 255.0f64;
            let mut max_y = 0.0f64;

            for row in (0..height).step_by(2) {
                let row_off = row * bpl;
                if row_off + width * 2 > valid {
                    break;
                }
                for col in (0..(width * 2 - 3)).step_by(8) {
                    let i = row_off + col;
                    let y0 = data[i] as f64;
                    let u = data[i + 1] as f64;
                    let y1 = data[i + 2] as f64;
                    let v = data[i + 3] as f64;
                    let y = 0.5 * (y0 + y1);
                    ys.push(y);
                    if y < min_y {
                        min_y = y;
                    }
                    if y > max_y {
                        max_y = y;
                    }

                    // BT.601 YUV -> RGB
                    let c = y - 16.0;
                    let d = u - 128.0;
                    let e = v - 128.0;
                    let r = (1.164 * c + 1.596 * e).clamp(0.0, 255.0);
                    let g = (1.164 * c - 0.392 * d - 0.813 * e).clamp(0.0, 255.0);
                    let b = (1.164 * c + 2.017 * d).clamp(0.0, 255.0);

                    fallback_r += r;
                    fallback_g += g;
                    fallback_b += b;
                    fallback_count += 1;

                    // Prefer non-black, non-clipped illuminated surfaces for accurate illuminant CCT
                    if (32.0..=238.0).contains(&y) {
                        sum_r += r;
                        sum_g += g;
                        sum_b += b;
                        lit_count += 1;
                    }
                }
            }

            if !ys.is_empty() {
                let mean = ys.iter().sum::<f64>() / ys.len() as f64;
                ys.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
                let p90 = ys[(ys.len() as f64 * 0.90) as usize];
                sum_mean_y += mean;
                sum_p90_y += p90;
                sum_range += (max_y - min_y).max(0.0);
                used_frames += 1;
            }
        }

        // Re-queue buffer
        let _ = unsafe { libc::ioctl(fd, VIDIOC_QBUF as _, buf.as_mut_ptr()) };
        got += 1;
    }

    if used_frames == 0 {
        return Err("timeout");
    }

    let mean_y = sum_mean_y / used_frames as f64;
    let p90_y = sum_p90_y / used_frames as f64;
    let dynamic_range = sum_range / used_frames as f64;

    // Detect closed privacy shutter / taped camera lens
    if dynamic_range < 3.5 && p90_y <= BLACK_PEDESTAL + 3.0 {
        return Ok(AmbientReading {
            mean_y,
            p90_y,
            cct_k: solar_fallback_cct(),
            sensor_state: "covered",
        });
    }

    let (mr, mg, mb) = if lit_count >= 25 {
        (
            sum_r / lit_count as f64,
            sum_g / lit_count as f64,
            sum_b / lit_count as f64,
        )
    } else if fallback_count > 0 {
        (
            fallback_r / fallback_count as f64,
            fallback_g / fallback_count as f64,
            fallback_b / fallback_count as f64,
        )
    } else {
        (128.0, 128.0, 128.0)
    };

    let cct_k = rgb_to_cct(mr, mg, mb);
    Ok(AmbientReading {
        mean_y,
        p90_y,
        cct_k,
        sensor_state: "ok",
    })
}

fn srgb_to_linear(v: f64) -> f64 {
    let c = (v / 255.0).clamp(0.0, 1.0);
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

/// Convert mean scene sRGB (at neutral 5000K WB) to Correlated Color Temperature (McCamy's formula).
fn rgb_to_cct(r: f64, g: f64, b: f64) -> f64 {
    let rl = srgb_to_linear(r);
    let gl = srgb_to_linear(g);
    let bl = srgb_to_linear(b);
    let x = 0.4124564 * rl + 0.3575761 * gl + 0.1804375 * bl;
    let y = 0.2126729 * rl + 0.7151522 * gl + 0.0721750 * bl;
    let z = 0.0193339 * rl + 0.1191920 * gl + 0.9503041 * bl;
    let sum = x + y + z;
    if sum <= 1e-6 {
        return solar_fallback_cct();
    }
    let cx = x / sum;
    let cy = y / sum;
    let denom = 0.1858 - cy;
    if denom.abs() < 1e-5 {
        return 5500.0;
    }
    let n = (cx - 0.3320) / denom;
    let cct = 449.0 * n.powi(3) + 3525.0 * n.powi(2) + 6823.3 * n + 5520.33;
    cct.clamp(2000.0, 8000.0)
}

/// Gentle circadian fallback CCT when camera shutter is closed or camera is in use.
fn solar_fallback_cct() -> f64 {
    solar_cct_at(local_hour_f64())
}

/// Continuous over the whole day, so the display never jumps at an hour boundary.
fn solar_cct_at(hour: f64) -> f64 {
    const DAY: [(f64, f64); 8] = [
        (0.0, 3200.0),
        (6.0, 3200.0),
        (7.0, 4400.0),
        (9.0, 6100.0),
        (16.5, 6100.0),
        (21.0, 3400.0),
        (22.0, 3200.0),
        (24.0, 3200.0),
    ];
    let h = hour.clamp(0.0, 24.0);
    DAY.windows(2)
        .find(|w| h <= w[1].0)
        .map(|w| {
            let ((h0, k0), (h1, k1)) = (w[0], w[1]);
            k0 + (k1 - k0) * (h - h0) / (h1 - h0)
        })
        .unwrap_or(3200.0)
}

/// Apple True Tone partial chromatic adaptation:
/// Maps ambient room illuminant CCT (2000K..7500K) into a tasteful, eye-friendly paper-white
/// display white-point (4700K warm indoor tungsten .. 6500K crisp daylight).
fn true_tone_target_k(ambient_cct: f64, luma_above_black: f64) -> i32 {
    // Normalize ambient CCT on a mired (reciprocal megakelvin) scale — perceptually uniform!
    let clamped = ambient_cct.clamp(2200.0, 7200.0);
    let mired = 1_000_000.0 / clamped; // 454 (warm 2200K) .. 139 (cool 7200K)
    let warm_frac = ((mired - 153.8) / (454.5 - 153.8)).clamp(0.0, 1.0); // 0 = 6500K cool, 1 = 2200K warm

    // Subtle dim-room warmth boost (in dim rooms human eyes adapt warmer; in bright daylight stay crisp)
    let dim_factor = (1.0 - (luma_above_black / 90.0).clamp(0.0, 1.0)) * 0.12;
    let blend = (warm_frac * 0.92 + dim_factor).clamp(0.0, 1.0);

    // Map into Apple True Tone's authentic 4700K..6500K range (in mireds for perceptual smoothness)
    let target_mired = 153.85 + blend * (212.77 - 153.85); // 6500K .. 4700K
    let k = (1_000_000.0 / target_mired).round() as i32;
    ((k + 25) / 50) * 50 // round to nearest 50K
}

/// Ignore changes too small to notice: measuring noise would otherwise start a
/// colour animation every few minutes.
fn settle_true_tone(current: i32, measured: i32, first: bool) -> i32 {
    if first || (measured - current).abs() >= 100 { measured } else { current }
}

/// The bias that makes the automatic curve give exactly the level the user chose.
fn learn_bias(user_pct: i32, base_pct: f64) -> f64 {
    (user_pct as f64 - base_pct).clamp(-MAX_BIAS, MAX_BIAS)
}

/// Combine True Tone and Night Shift just like macOS Displays.
fn effective_display_temp(cfg: &Config, true_tone_k: i32) -> i32 {
    match (cfg.true_tone, cfg.night_shift) {
        (false, false) => 6500,
        (true, false) => true_tone_k,
        (false, true) => cfg.night_temperature.clamp(2500, 6000),
        (true, true) => {
            // Both ON: start from Night Shift warmth and nudge gently warmer if room itself is very warm
            let tt_shift = (6500 - true_tone_k).max(0) / 4;
            // Never cooler than True Tone alone: Night Shift only adds warmth.
            (cfg.night_temperature - tt_shift).min(true_tone_k).clamp(2500, 6000)
        }
    }
}

/// Perceptual Auto-Brightness curve calibrated to the HP Wide Vision HD Camera's black pedestal.
/// Returns (level before the user's bias, estimated lux).
fn auto_brightness_base_pct(mean_y: f64, p90_y: f64) -> (f64, i32) {
    let l_mean = (mean_y - BLACK_PEDESTAL).max(0.0);
    let l_p90 = (p90_y - BLACK_PEDESTAL).max(0.0);
    // Weight mean heavily (75%) so a single bright lamp doesn't spike brightness in a dim room
    let effective_l = 0.75 * l_mean + 0.25 * l_p90;

    let norm = (effective_l + 1.0).ln() / (185.0f64 + 1.0).ln();
    let base_pct = 15.0 + 85.0 * norm.clamp(0.0, 1.0).powf(1.15);
    (base_pct, (effective_l * 2.4).round() as i32)
}

fn biased_pct(base_pct: f64, user_bias: f64, floor_pct: i32) -> i32 {
    (base_pct + user_bias).round().clamp(floor_pct as f64, 100.0) as i32
}

/// Automatic floor after the user chose a level: a very low one must stick.
fn learned_floor(user_pct: i32) -> i32 {
    user_pct.clamp(1, MIN_AUTO_PCT)
}

fn describe_lighting(cct_k: f64, effective_l: f64, sensor_state: &str) -> String {
    if sensor_state == "covered" {
        return "Camera Covered · Solar".to_string();
    }
    if sensor_state == "busy" {
        return "Camera In Use".to_string();
    }
    if sensor_state != "ok" {
        return "Solar Schedule".to_string();
    }
    let warmth = if cct_k < 3400.0 {
        "Warm"
    } else if cct_k < 4800.0 {
        "Neutral"
    } else {
        "Daylight"
    };
    let level = if effective_l < 15.0 {
        "Dim"
    } else if effective_l < 65.0 {
        "Indoor"
    } else {
        "Bright"
    };
    format!("{} {}", warmth, level)
}

fn send_command(cmd: &str) -> i32 {
    let sock_path = socket_path();
    let Ok(sock) = UnixDatagram::unbound() else {
        eprintln!("quickintosh-ambientd: failed to create datagram socket");
        return 1;
    };
    if sock.send_to(cmd.as_bytes(), &sock_path).is_err() {
        eprintln!("quickintosh-ambientd: daemon not running at {:?}", sock_path);
        return 1;
    }
    0
}

/// The idle watcher dimmed the screen (battery-idle-action.sh). That level is
/// neither the user's choice nor ours to change.
fn idle_dimmed() -> bool {
    runtime_dir().join("mac-idle-prev-brightness").exists()
}

/// Is a level that is not ours one the user chose? "Adapt Now" can come while the screen is dimmed.
fn should_learn(auto_brightness: bool, screen_off: bool, dimmed: bool) -> bool {
    auto_brightness && !screen_off && !dimmed
}

/// Returns false when the cycle was skipped and should be retried soon.
fn run_sample_cycle(cfg: &mut Config, st: &mut LiveState, force_apply: bool) -> bool {
    // Skip webcam probe if screen is locked or monitor off (unless user explicitly clicked Adapt Now)
    if !force_apply && (idle_dimmed() || !desktop_visible()) {
        return false;
    }

    // If the user intentionally turned the screen backlight completely OFF (raw == 0),
    // never fight them by turning the screen back on or corrupting learned userBias!
    let screen_off_by_user = read_backlight_pct().map(|(_, raw, _)| raw == 0).unwrap_or(false);

    // The user changed the brightness since our last adjustment: remember by how
    // much their level differs from the automatic one, and keep it.
    if should_learn(cfg.auto_brightness, screen_off_by_user, idle_dimmed()) {
        if let (Some(last_auto), Some(base), Some((cur_pct, _, _))) =
            (st.last_auto_brightness, st.last_base_pct, read_backlight_pct())
        {
            if (cur_pct - last_auto).abs() >= 3 {
                cfg.user_bias = learn_bias(cur_pct, base);
                cfg.floor_pct = learned_floor(cur_pct);
                save_config(cfg);
            }
        }
    }

    // Nothing to adapt on a dark panel: don't light up the camera every cycle.
    if screen_off_by_user && !force_apply {
        return false;
    }

    // Only touch the webcam if True Tone OR Auto-Brightness is enabled!
    if !cfg.true_tone && !cfg.auto_brightness {
        st.sensor_state = "idle".to_string();
        st.lighting_label = if cfg.night_shift {
            "Night Shift".to_string()
        } else {
            "Off".to_string()
        };
        let target_k = effective_display_temp(cfg, 6500);
        animate_color_temp(&mut st.applied_temp_k, target_k);
        write_state(cfg, st);
        return true;
    }

    let raw_before = read_backlight_pct().map(|v| v.1);
    match sample_webcam_ambient() {
        Ok(reading) => {
            let eff_l = 0.60 * (reading.mean_y - BLACK_PEDESTAL).max(0.0)
                + 0.40 * (reading.p90_y - BLACK_PEDESTAL).max(0.0);

            st.sensor_state = reading.sensor_state.to_string();
            st.ambient_cct_k = reading.cct_k.round() as i32;
            st.last_sample_epoch = now_epoch();

            let measured_k = true_tone_target_k(reading.cct_k, eff_l);
            let tt_k = settle_true_tone(st.true_tone_k, measured_k, force_apply || st.last_good.is_none());
            st.true_tone_k = tt_k;
            if reading.sensor_state == "ok" {
                st.last_good = Some(Instant::now());
            }
            let (base_pct, lux_est) = auto_brightness_base_pct(reading.mean_y, reading.p90_y);
            st.note_light(Light { base_pct, true_tone_k: measured_k, sensor_state: reading.sensor_state });
            let brt_pct = biased_pct(base_pct, cfg.user_bias, cfg.floor_pct);
            st.ambient_lux = if reading.sensor_state == "ok" { lux_est } else { 0 };
            st.lighting_label = describe_lighting(reading.cct_k, eff_l, reading.sensor_state);

            // Apply True Tone / Night Shift color temperature smoothly
            let target_k = effective_display_temp(cfg, tt_k);
            animate_color_temp(&mut st.applied_temp_k, target_k);

            // Apply Auto-Brightness smoothly ONLY when sensor has an unobstructed view
            // and the user has NOT intentionally turned the backlight off (raw == 0).
            // Sampling takes seconds. If the level changed meanwhile (brightness keys,
            // idle dim), leave it: the next cycle learns what the user chose.
            let untouched = read_backlight_pct().map(|v| v.1) == raw_before && !idle_dimmed();
            if cfg.auto_brightness && reading.sensor_state == "ok" && !screen_off_by_user && untouched {
                st.target_brightness = brt_pct;
                if let Some(actual) = animate_brightness_to(brt_pct, cfg.floor_pct) {
                    st.last_auto_brightness = Some(actual);
                    st.last_base_pct = Some(base_pct);
                }
            } else if let Some((cur_pct, _, _)) = read_backlight_pct() {
                st.target_brightness = cur_pct;
            }

            write_state(cfg, st);
        }
        Err("stopping") => return true,
        Err(reason) => {
            st.sensor_state = reason.to_string();
            st.last_sample_epoch = now_epoch();
            let fallback_cct = solar_fallback_cct();
            // The room does not change colour because a video call started.
            if reason != "busy" || !st.last_good.is_some_and(|t| t.elapsed() < READING_VALID) {
                st.ambient_cct_k = fallback_cct.round() as i32;
                st.true_tone_k = true_tone_target_k(fallback_cct, 30.0);
            }
            st.lighting_label = describe_lighting(fallback_cct, 30.0, reason);

            let target_k = effective_display_temp(cfg, st.true_tone_k);
            animate_color_temp(&mut st.applied_temp_k, target_k);
            write_state(cfg, st);
        }
    }
    true
}

/// The screen does not have the colour it should: hyprsunset was busy, or not there.
fn colour_owed(cfg: &Config, st: &LiveState) -> bool {
    let want = effective_display_temp(cfg, st.true_tone_k).clamp(2500, 6500);
    let neutral = |k: i32| k >= 6480;
    if neutral(want) || neutral(st.applied_temp_k) {
        return neutral(want) != neutral(st.applied_temp_k);
    }
    (want - st.applied_temp_k).abs() >= 25
}

/// Seconds until the colour is tried again, after `tries` that did not help.
fn colour_pause(tries: u32) -> f64 {
    f64::from(15 * (1u32 << tries.min(5))).min(300.0)
}

fn apply_config_only(cfg: &Config, st: &mut LiveState) {
    let target_k = effective_display_temp(cfg, st.true_tone_k);
    animate_color_temp(&mut st.applied_temp_k, target_k);
    if !cfg.auto_brightness {
        st.last_auto_brightness = None;
    }
    write_state(cfg, st);
}

fn acquire_single_instance_lock() -> Option<File> {
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(lock_path())
        .ok()?;
    let ret = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if ret != 0 {
        return None;
    }
    let _ = file.set_len(0);
    let _ = writeln!(&file, "{}", std::process::id());
    Some(file)
}

/// The Hyprland we were started under has ended. (Its socket file may remain.)
fn compositor_gone() -> bool {
    let Some(sig) = env::var_os("HYPRLAND_INSTANCE_SIGNATURE") else { return false };
    let sock = runtime_dir().join("hypr").join(sig).join(".socket.sock");
    matches!(
        UnixStream::connect(sock).map_err(|e| e.kind()),
        Err(std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused)
    )
}

/// `nightshift:<0|1>[:<kelvin>]`
fn parse_nightshift(cmd: &str) -> Option<(bool, Option<i32>)> {
    let mut parts = cmd.strip_prefix("nightshift:")?.split(':');
    let on = match parts.next()? {
        "1" | "true" => true,
        "0" | "false" => false,
        _ => return None,
    };
    let temp = parts.next().and_then(|t| t.parse::<i32>().ok());
    Some((on, temp.map(|t| t.clamp(2500, 6000))))
}

/// Dragging the warmth slider sends a burst of commands and each one means an
/// animation: keep only the last of every run of night shift commands.
fn coalesce(cmds: Vec<String>) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for c in cmds {
        if parse_nightshift(&c).is_some_and(|(_, t)| t.is_some())
            && out.last().is_some_and(|p| parse_nightshift(p).is_some())
        {
            out.pop();
        }
        out.push(c);
    }
    out
}

/// Alarm on the clock that also counts the time asleep: it fires at once after a
/// resume when its moment passed meanwhile, which poll() alone would not notice.
struct BootAlarm(OwnedFd);

impl BootAlarm {
    fn new() -> Option<Self> {
        let fd = unsafe { libc::timerfd_create(libc::CLOCK_BOOTTIME, libc::TFD_CLOEXEC | libc::TFD_NONBLOCK) };
        (fd >= 0).then(|| Self(unsafe { OwnedFd::from_raw_fd(fd) }))
    }

    /// Fire when boot_secs() reaches `at`.
    fn arm(&self, at: f64) -> bool {
        unsafe {
            let mut n = 0u64;
            libc::read(self.0.as_raw_fd(), (&mut n as *mut u64).cast(), 8);
            let mut spec: libc::itimerspec = std::mem::zeroed();
            spec.it_value.tv_sec = at.max(0.0) as libc::time_t;
            spec.it_value.tv_nsec = ((at.max(0.0).fract() * 1e9) as libc::c_long).max(1);
            libc::timerfd_settime(self.0.as_raw_fd(), libc::TFD_TIMER_ABSTIME, &spec, ptr::null_mut()) == 0
        }
    }
}

/// A descriptor that becomes readable when the compositor of this session ends.
fn compositor_end() -> Option<OwnedFd> {
    let sig = env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?;
    let text = fs::read_to_string(runtime_dir().join("hypr").join(sig).join("hyprland.lock")).ok()?;
    let pid: i32 = text.lines().next()?.trim().parse().ok()?;
    let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid, 0) } as RawFd;
    (fd >= 0).then(|| unsafe { OwnedFd::from_raw_fd(fd) })
}

/// Wait for commands, a signal, one of `others` or the timeout (seconds, None: no
/// limit); returns everything queued.
fn wait_commands(sock: &UnixDatagram, signal_fd: RawFd, others: [RawFd; 2], timeout: Option<f64>) -> Vec<String> {
    let mut pfds = [sock.as_raw_fd(), signal_fd, others[0], others[1]]
        .map(|fd| libc::pollfd { fd, events: libc::POLLIN, revents: 0 });
    let ms = timeout.map_or(-1, |t| (t * 1000.0).ceil() as i32);
    unsafe { libc::poll(pfds.as_mut_ptr(), pfds.len() as libc::nfds_t, ms) };
    let mut cmds = Vec::new();
    let mut buf = [0u8; 256];
    while cmds.len() < 64 {
        let Ok(n) = sock.recv(&mut buf) else { break };
        cmds.push(String::from_utf8_lossy(&buf[..n]).trim().to_string());
    }
    coalesce(cmds)
}

/// Returns false for "quit". `sampled` is set when a full cycle ran.
fn handle_command(cmd: &str, cfg: &mut Config, st: &mut LiveState, sampled: &mut bool) -> bool {
    let before = cfg.clone();
    match cmd {
        "sample" | "reload" | "toggle-truetone" | "toggle-autobrightness" => {
            *cfg = load_config(before.clone());
        }
        "quit" => return false,
        _ if cmd.starts_with("interval:") => {
            if let Some(v) = cmd["interval:".len()..].parse::<f64>().ok().filter(|v| (0.0..=1e6).contains(v)) {
                *cfg = load_config(before);
                cfg.interval_secs = valid_interval(v);
                save_config(cfg);
                write_state(cfg, st);
            }
            return true;
        }
        _ => {
            if let Some((on, temp)) = parse_nightshift(cmd) {
                *cfg = load_config(before);
                cfg.night_shift = on;
                if let Some(t) = temp {
                    cfg.night_temperature = t;
                }
                save_config(cfg);
                apply_config_only(cfg, st);
            }
            return true;
        }
    }
    let resample = match cmd {
        "sample" => true,
        "reload" => {
            (!before.true_tone && cfg.true_tone) || (!before.auto_brightness && cfg.auto_brightness)
        }
        "toggle-truetone" => {
            cfg.true_tone = !cfg.true_tone;
            save_config(cfg);
            cfg.true_tone
        }
        _ => {
            cfg.auto_brightness = !cfg.auto_brightness;
            if cfg.auto_brightness {
                cfg.user_bias = 0.0;
                st.last_auto_brightness = None;
                cfg.floor_pct = MIN_AUTO_PCT;
            }
            save_config(cfg);
            cfg.auto_brightness
        }
    };
    if resample {
        run_sample_cycle(cfg, st, true);
        *sampled = true;
    } else {
        apply_config_only(cfg, st);
    }
    true
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() >= 3 && args[1] == "--send" {
        std::process::exit(send_command(&args[2]));
    }
    if args.len() > 1 && !(args.len() == 2 && args[1] == "--once") {
        // Without this, a mistyped command would wait for the running daemon's lock.
        eprintln!("usage: quickintosh-ambientd [--once | --send COMMAND]");
        std::process::exit(2);
    }
    if let Err(e) = ensure_private_dir(&ambient_runtime_dir()) {
        eprintln!("quickintosh-ambientd: {}: {e}", ambient_runtime_dir().display());
        std::process::exit(1);
    }
    let signal_fd = install_signal_handler();
    if args.len() >= 2 && args[1] == "--once" {
        let mut cfg = load_config(Config::default());
        let mut st = LiveState::new("Calibrating…");
        run_sample_cycle(&mut cfg, &mut st, true);
        println!(
            "state={} label='{}' ambient={}K trueTone={}K applied={}K targetBrt={}%",
            st.sensor_state,
            st.lighting_label,
            st.ambient_cct_k,
            st.true_tone_k,
            st.applied_temp_k,
            st.target_brightness
        );
        return;
    }

    // A daemon left over from a previous Hyprland session notices within a minute
    // that its compositor is gone and lets go of the lock. Wait for that.
    let give_up = Instant::now() + Duration::from_secs(90);
    let _lock_file = loop {
        if let Some(f) = acquire_single_instance_lock() {
            break f;
        }
        if stopping() || Instant::now() >= give_up {
            return; // Already running
        }
        thread::sleep(Duration::from_millis(500));
    };

    let sock_p = socket_path();
    let _ = fs::remove_file(&sock_p);
    let sock = match UnixDatagram::bind(&sock_p).and_then(|s| s.set_nonblocking(true).map(|_| s)) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("quickintosh-ambientd: cannot bind {}: {e}", sock_p.display());
            std::process::exit(1);
        }
    };

    let mut cfg = load_config(Config::default());
    let mut st = LiveState::new("Adapting…");

    // Restarted in a running session: continue from the colour on screen instead
    // of flashing to neutral first. (state.json does not outlive the session.)
    let last = fs::read_to_string(state_path()).unwrap_or_default();
    let last_k = |key: &str| parse_json_f64(&last, key).map(|v| (v as i32).clamp(2500, 6500));
    if process_running("hyprsunset") {
        if let Some(k) = last_k("appliedTempK").filter(|&k| set_hyprsunset_temp(k)) {
            st.applied_temp_k = k;
        }
    }
    let restored = last_k("trueToneK");
    if let Some(k) = restored {
        st.true_tone_k = k;
    }
    let init_k = effective_display_temp(&cfg, restored.unwrap_or(6500));
    animate_color_temp(&mut st.applied_temp_k, init_k);
    write_state(&cfg, &st);

    let mut colour_tries = 0;
    let mut next_colour = f64::INFINITY;
    let mut next_sample = boot_secs();
    let mut next_probe = next_sample + 60.0;
    let mut skips = 0;
    let alarm = BootAlarm::new();
    let mut session_end = compositor_end();
    while !stopping() {
        let now = boot_secs();
        if !colour_owed(&cfg, &st) {
            colour_tries = 0;
            next_colour = f64::INFINITY;
        } else if next_colour.is_infinite() {
            next_colour = now + colour_pause(colour_tries);
        } else if now >= next_colour {
            colour_tries += 1;
            next_colour = f64::INFINITY;
            apply_config_only(&cfg, &mut st);
            continue;
        }
        if now >= next_sample {
            cfg = load_config(cfg);
            let done = run_sample_cycle(&mut cfg, &mut st, false);
            skips = if done { 0 } else { skips + 1 };
            let bat = on_battery(Path::new("/sys/class/power_supply"));
            next_sample = boot_secs() + next_pause(cfg.interval_secs, skips, st.steady, bat).as_secs_f64();
            continue;
        }
        let mut end = libc::pollfd {
            fd: session_end.as_ref().map_or(-1, |f| f.as_raw_fd()),
            events: libc::POLLIN,
            revents: 0,
        };
        if unsafe { libc::poll(&mut end, 1, 0) } > 0 {
            session_end = None; // said once; compositor_gone() decides what it means
            next_probe = now;
        }
        if session_end.is_none() && now >= next_probe {
            next_probe = now + 60.0;
            if compositor_gone() {
                eprintln!("quickintosh-ambientd: compositor gone, exiting");
                break;
            }
        }
        // With both descriptors nothing has to be looked at between two samples. Without
        // the alarm, wake up now and then so that a resume is noticed quickly.
        let end_fd = session_end.as_ref().map_or(-1, |f| f.as_raw_fd());
        let alarm_fd = alarm.as_ref().filter(|a| a.arm(next_sample)).map_or(-1, |a| a.0.as_raw_fd());
        let mut wait = None;
        if alarm_fd < 0 {
            wait = Some((next_sample - now).clamp(0.05, 15.0));
        }
        if end_fd < 0 {
            wait = Some(wait.unwrap_or(60.0).min((next_probe - now).max(0.05)));
        }
        if next_colour.is_finite() {
            let left = (next_colour - now).max(0.05);
            wait = Some(wait.map_or(left, |w| w.min(left)));
        }
        let mut quit = false;
        for cmd in wait_commands(&sock, signal_fd, [alarm_fd, end_fd], wait) {
            let mut sampled = false;
            let interval = cfg.interval_secs;
            quit |= !handle_command(&cmd, &mut cfg, &mut st, &mut sampled);
            if sampled || cfg.interval_secs != interval {
                if sampled {
                    skips = 0;
                }
                next_sample = boot_secs() + next_pause(cfg.interval_secs, skips, 0, false).as_secs_f64();
            }
            if quit || stopping() {
                break;
            }
        }
        if quit {
            break;
        }
    }
    let _ = fs::remove_file(&sock_p);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_colour_that_was_not_set_is_owed() {
        let mut st = LiveState::new("");
        let mut cfg = Config { true_tone: false, night_shift: false, ..Config::default() };
        st.applied_temp_k = 6500;
        assert!(!colour_owed(&cfg, &st));
        cfg.night_shift = true;
        cfg.night_temperature = 4000;
        assert!(colour_owed(&cfg, &st));
        st.applied_temp_k = 4010;
        assert!(!colour_owed(&cfg, &st));
        cfg.night_shift = false;
        assert!(colour_owed(&cfg, &st), "warm, and it should be neutral");
        assert_eq!((colour_pause(0), colour_pause(1), colour_pause(9)), (15.0, 30.0, 300.0));
    }

    #[test]
    fn settings_are_replaced_in_one_step() {
        let d = env::temp_dir().join(format!("ambientd-replace-{}", std::process::id()));
        fs::create_dir_all(&d).unwrap();
        let (real, link) = (d.join("real.json"), d.join("ambient.json"));
        fs::write(&real, "old").unwrap();
        std::os::unix::fs::symlink(&real, &link).unwrap();
        let before = fs::metadata(&real).unwrap().ino();
        replace_file(&link, "new").unwrap();
        assert_eq!(fs::read_to_string(&real).unwrap(), "new");
        assert_ne!(fs::metadata(&real).unwrap().ino(), before, "a new file, not the old one emptied");
        assert!(fs::symlink_metadata(&link).unwrap().is_symlink());
        assert_eq!(fs::read_dir(&d).unwrap().count(), 2, "nothing left behind");
        fs::remove_dir_all(&d).unwrap();
    }

    #[test]
    fn the_camera_can_be_left_alone() {
        assert_eq!([0.0, 1.0, 180.4, 9e9, -5.0].map(valid_interval), [0, 30, 180, 1800, 30]);
        let secs = |interval, skips| next_pause(interval, skips, 0, false).as_secs();
        assert_eq!((secs(180, 0), secs(600, 0)), (180, 600));
        // Never by itself, but a sample that was asked for on a locked screen is still owed.
        assert_eq!((secs(0, 0), secs(0, 1), secs(0, 9)), (NEVER.as_secs(), 30, 120));
        assert_eq!(merge_config(Config::default(), r#"{"intervalSecs": 0}"#).interval_secs, 0);
        if let Some(a) = BootAlarm::new() {
            assert!(a.arm(boot_secs() + NEVER.as_secs_f64()), "the clock refuses it");
        }
    }

    #[test]
    fn test_json_parsers() {
        let sample = r#"{
  "trueTone": true,
  "autoBrightness": false,
  "nightShift": false,
  "nightTemperature": 4100,
  "intervalSecs": 180,
  "userBias": -7.4
}"#;
        assert_eq!(parse_json_bool(sample, "trueTone"), Some(true));
        assert_eq!(parse_json_bool(sample, "autoBrightness"), Some(false));
        assert_eq!(parse_json_bool(sample, "missing"), None);
        assert_eq!(parse_json_f64(sample, "nightTemperature"), Some(4100.0));
        assert_eq!(parse_json_f64(sample, "userBias"), Some(-7.4));
        assert_eq!(parse_json_f64(sample, "missing"), None);
    }

    #[test]
    fn test_solar_fallback_cct_bounds() {
        let cct = solar_fallback_cct();
        assert!((2500.0..=6600.0).contains(&cct), "unexpected solar CCT {cct}");
    }

    fn temp_dir(tag: &str) -> PathBuf {
        let d = env::temp_dir().join(format!("ambientd-test-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn solar_curve_is_continuous_and_bounded() {
        let mut prev = solar_cct_at(0.0);
        for m in 1..=24 * 60 {
            let k = solar_cct_at(m as f64 / 60.0);
            assert!((3200.0..=6100.0).contains(&k));
            assert!((k - prev).abs() <= 25.0, "jump at minute {m}: {prev} -> {k}");
            prev = k;
        }
        assert_eq!(solar_cct_at(12.0), 6100.0);
        assert_eq!(solar_cct_at(24.0), solar_cct_at(0.0));
        assert_eq!(solar_cct_at(f64::MAX), 3200.0);
    }

    #[test]
    fn a_half_written_config_keeps_current_settings() {
        let cur = Config {
            true_tone: false,
            auto_brightness: false,
            night_shift: true,
            night_temperature: 3300,
            interval_secs: 600,
            user_bias: 12.0,
            floor_pct: 5,
        };
        assert_eq!(merge_config(cur.clone(), ""), cur);
        let got = merge_config(cur.clone(), "{\n  \"trueTone\": true,\n  \"autoBri");
        assert_eq!(got, Config { true_tone: true, ..cur.clone() });
        let wild = r#"{"nightTemperature": 99999, "intervalSecs": 1, "userBias": -500, "floorPct": 0}"#;
        let got = merge_config(cur, wild);
        assert_eq!((got.night_temperature, got.interval_secs, got.user_bias, got.floor_pct), (6000, 30, -MAX_BIAS, 1));
    }

    #[test]
    fn learned_bias_reproduces_the_users_level() {
        let (base, _) = auto_brightness_base_pct(60.0, 90.0);
        for user in [25, 50, 70, 100] {
            assert_eq!(biased_pct(base, learn_bias(user, base), learned_floor(user)), user);
        }
        assert_eq!(biased_pct(10.0, -50.0, MIN_AUTO_PCT), 12);
        assert_eq!(biased_pct(95.0, 50.0, MIN_AUTO_PCT), 100);
    }

    #[test]
    fn only_the_users_own_level_is_learned() {
        assert!(should_learn(true, false, false));
        assert!(!should_learn(true, false, true), "the idle dim");
        assert!(!should_learn(true, true, false), "a dark panel");
        assert!(!should_learn(false, false, false));
    }

    #[test]
    fn a_very_low_level_is_kept() {
        for (user, base) in [(5, 15.0), (1, 98.0), (10, 82.0)] {
            assert_eq!(biased_pct(base, learn_bias(user, base), learned_floor(user)), user);
        }
        // A brighter choice later restores the normal floor.
        assert_eq!(learned_floor(40), MIN_AUTO_PCT);
        assert_eq!(learned_floor(0), 1);
    }

    #[test]
    fn night_shift_never_makes_the_screen_cooler() {
        let cfg = |t| Config { night_shift: true, night_temperature: t, ..Default::default() };
        assert_eq!(effective_display_temp(&cfg(6000), 4700), 4700);
        assert_eq!(effective_display_temp(&cfg(4000), 6500), 4000);
        for tt in (4700..=6500).step_by(50) {
            for night in (2500..=6000).step_by(100) {
                assert!(effective_display_temp(&cfg(night), tt) <= tt);
            }
        }
    }

    #[test]
    fn brightness_rises_with_light() {
        let level = |y: f64| auto_brightness_base_pct(y, y).0;
        assert_eq!(level(0.0), 15.0);
        assert!(level(30.0) < level(60.0) && level(60.0) < level(150.0));
        assert!((level(255.0) - 100.0).abs() < 0.01);
    }

    #[test]
    fn true_tone_stays_in_range_and_ignores_noise() {
        for cct in [1000.0, 2200.0, 3400.0, 5000.0, 7200.0, 20000.0] {
            for l in [0.0, 30.0, 300.0] {
                assert!((4700..=6500).contains(&true_tone_target_k(cct, l)));
            }
        }
        assert_eq!(settle_true_tone(5500, 5550, false), 5500);
        assert_eq!(settle_true_tone(5500, 5600, false), 5600);
        assert_eq!(settle_true_tone(5500, 5550, true), 5550);
    }

    #[test]
    fn screen_counts_as_off_only_when_all_monitors_are() {
        assert!(any_display_on(r#"[{"dpmsStatus": false},{"dpmsStatus": true}]"#));
        assert!(!any_display_on(r#"[{"dpmsStatus": false},{"dpmsStatus":false}]"#));
        assert!(any_display_on("[]"));
    }

    #[test]
    fn nightshift_commands() {
        assert_eq!(parse_nightshift("nightshift:1:4000"), Some((true, Some(4000))));
        assert_eq!(parse_nightshift("nightshift:0"), Some((false, None)));
        assert_eq!(parse_nightshift("nightshift:1:99"), Some((true, Some(2500))));
        assert_eq!(parse_nightshift("nightshift:"), None);
        assert_eq!(parse_nightshift("nightshift:2:4000"), None);
        assert_eq!(parse_nightshift("sample"), None);
    }

    #[test]
    fn slider_bursts_collapse_but_order_is_kept() {
        let v = |s: &[&str]| s.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert_eq!(
            coalesce(v(&["nightshift:1:5000", "nightshift:1:4500", "nightshift:1:4000"])),
            v(&["nightshift:1:4000"])
        );
        assert_eq!(
            coalesce(v(&["nightshift:1:5000", "toggle-truetone", "toggle-truetone", "nightshift:0:5000"])),
            v(&["nightshift:1:5000", "toggle-truetone", "toggle-truetone", "nightshift:0:5000"])
        );
        // Without a temperature the previous command's one still matters.
        assert_eq!(
            coalesce(v(&["nightshift:1:5000", "nightshift:0"])),
            v(&["nightshift:1:5000", "nightshift:0"])
        );
    }

    #[test]
    fn camera_controls_restore_the_users_preset() {
        // webcam-preset.sh "warm": fixed white balance.
        let warm = CamControls {
            auto_wb: Some(0),
            wb_temp: Some(4600),
            exposure_mode: Some(3),
            exposure_abs: Some(150),
        };
        assert_eq!(
            warm.restore_plan(),
            vec![
                (V4L2_CID_WHITE_BALANCE_TEMPERATURE, 4600),
                (V4L2_CID_AUTO_WHITE_BALANCE, 0),
                (V4L2_CID_EXPOSURE_AUTO, 3),
            ]
        );
        let manual = CamControls { exposure_mode: Some(1), ..warm };
        assert_eq!(manual.restore_plan().last(), Some(&(V4L2_CID_EXPOSURE_ABSOLUTE, 150)));
        // A camera that reports nothing gets auto white balance back, as before.
        let none = CamControls { auto_wb: None, wb_temp: None, exposure_mode: None, exposure_abs: None };
        assert_eq!(none.restore_plan(), vec![(V4L2_CID_AUTO_WHITE_BALANCE, 1)]);
        for c in [warm, manual, none] {
            assert_eq!(CamControls::from_text(&c.to_text()), Some(c));
        }
        assert_eq!(CamControls::from_text("1 2"), None);
    }

    #[test]
    fn runtime_dir_must_be_ours() {
        let d = temp_dir("private");
        let ours = d.join("ambient");
        ensure_private_dir(&ours).unwrap();
        assert_eq!(fs::metadata(&ours).unwrap().mode() & 0o777, 0o700);
        fs::set_permissions(&ours, fs::Permissions::from_mode(0o755)).unwrap();
        ensure_private_dir(&ours).unwrap();
        assert_eq!(fs::metadata(&ours).unwrap().mode() & 0o777, 0o700);
        let link = d.join("link");
        std::os::unix::fs::symlink(&ours, &link).unwrap();
        assert!(ensure_private_dir(&link).is_err());
        assert!(ensure_private_dir(&d.join("missing/parent")).is_err());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn hyprsunset_requests_over_its_socket() {
        assert_eq!(sunset_request(6500), "identity");
        assert_eq!(sunset_request(4300), "temperature 4300");
        assert_eq!(sunset_request(100), "temperature 2500");
        let d = temp_dir("sunset");
        let sock = d.join("s.sock");
        let srv = std::os::unix::net::UnixListener::bind(&sock).unwrap();
        let t = thread::spawn(move || {
            for reply in ["ok", "Invalid temperature"] {
                let (mut c, _) = srv.accept().unwrap();
                let mut b = [0u8; 64];
                let n = c.read(&mut b).unwrap();
                assert_eq!(&b[..n], b"temperature 4000");
                c.write_all(reply.as_bytes()).unwrap();
            }
        });
        assert!(sunset_socket_request(&sock, "temperature 4000").unwrap());
        assert!(!sunset_socket_request(&sock, "temperature 4000").unwrap());
        t.join().unwrap();
        assert!(sunset_socket_request(&d.join("none"), "identity").is_err());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn mccamy_direction_is_right() {
        let warm = rgb_to_cct(230.0, 160.0, 90.0);
        let cool = rgb_to_cct(150.0, 180.0, 230.0);
        assert!(warm < 4000.0 && cool > 6500.0, "{warm} {cool}");
    }

    fn put(dir: PathBuf, files: &[(&str, &str)]) {
        fs::create_dir_all(&dir).unwrap();
        for (name, text) in files {
            fs::write(dir.join(name), text).unwrap();
        }
    }

    #[test]
    fn the_laptops_own_camera_is_found() {
        let d = temp_dir("camera");
        let (sys, dev) = (d.join("sys"), d.join("dev"));
        assert_eq!(find_camera(&sys, &dev), None);
        // `device` links to the USB interface; the ids are one level above it.
        let add = |n: u32, index: &str, id: Option<(&str, &str)>| {
            let node = sys.join(format!("video{n}"));
            put(node.clone(), &[("index", index)]);
            put(dev.clone(), &[(&format!("video{n}"), "")]);
            if let Some((v, p)) = id {
                let usb = d.join(format!("usb{n}"));
                put(usb.clone(), &[("idVendor", v), ("idProduct", p)]);
                fs::create_dir_all(usb.join("if0")).unwrap();
                std::os::unix::fs::symlink(usb.join("if0"), node.join("device")).unwrap();
            }
        };
        add(0, "0\n", None); // v4l2loopback
        assert_eq!(find_camera(&sys, &dev), None);
        add(3, "1\n", Some(("046d\n", "0825\n"))); // metadata node
        add(10, "0\n", Some(("046d\n", "0825\n")));
        add(4, "0\n", Some(("046d\n", "0826\n")));
        assert_eq!(find_camera(&sys, &dev), Some(dev.join("video4")));
        // The HP camera wins, also when it came last.
        add(12, "0\n", Some(("05c8\n", "03d3\n")));
        assert_eq!(find_camera(&sys, &dev), Some(dev.join("video12")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn somebody_opening_the_camera_is_noticed() {
        let d = temp_dir("opens");
        let cam = d.join("video0");
        fs::write(&cam, "").unwrap();
        let _ours = File::open(&cam).unwrap();
        let w = watch_opens(&cam).unwrap();
        let mut p = libc::pollfd { fd: w.as_raw_fd(), events: libc::POLLIN, revents: 0 };
        assert_eq!(unsafe { libc::poll(&mut p, 1, 20) }, 0, "our own open counts");
        let _app = File::open(&cam).unwrap();
        assert_eq!(unsafe { libc::poll(&mut p, 1, 1000) }, 1);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn the_backlight_is_found_by_kind() {
        let d = temp_dir("backlight");
        assert_eq!(find_backlight(&d), None);
        put(d.join("acpi_video0"), &[("type", "firmware\n"), ("max_brightness", "15\n")]);
        put(d.join("amdgpu_bl1"), &[("type", "raw\n"), ("max_brightness", "255\n")]);
        assert_eq!(find_backlight(&d), Some(d.join("amdgpu_bl1")));
        put(d.join("intel_backlight"), &[("type", "raw\n"), ("max_brightness", "24000\n")]);
        assert_eq!(find_backlight(&d), Some(d.join("intel_backlight")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn steady_light_is_measured_less_often() {
        let secs = |interval, steady, bat| sample_pause(Duration::from_secs(interval), steady, bat).as_secs();
        // Changing light keeps the interval the user set.
        assert_eq!((secs(180, 0, false), secs(180, 1, false)), (180, 180));
        assert_eq!((secs(180, 2, false), secs(180, 5, false)), (360, 540));
        assert_eq!((secs(180, 0, true), secs(180, 2, true), secs(180, 9, true)), (270, 450, 600));
        // Never shorter than the setting.
        assert_eq!(secs(1800, 9, true), 1800);

        let mut st = LiveState::new("t");
        let mut see = |base_pct, true_tone_k| {
            st.note_light(Light { base_pct, true_tone_k, sensor_state: "ok" });
            st.steady
        };
        assert_eq!((see(50.0, 5500), see(52.0, 5550), see(49.0, 5500)), (0, 1, 2));
        assert_eq!(see(70.0, 5500), 0, "a lamp was switched on");
        // Dusk: each step is small, the sum is not.
        assert_eq!((see(67.0, 5500), see(64.0, 5500)), (1, 0));
    }

    #[test]
    fn a_dark_screen_is_asked_less_and_less() {
        let i = Duration::from_secs(180);
        let p: Vec<u64> = (1..=5).map(|n| skipped_pause(i, n).as_secs()).collect();
        assert_eq!(p, [30, 60, 120, 120, 120]);
        assert_eq!(skipped_pause(Duration::from_secs(45), u32::MAX).as_secs(), 45);
    }

    #[test]
    fn battery_power_is_recognised() {
        let d = temp_dir("power");
        put(d.join("BAT0"), &[("type", "Battery\n")]);
        assert!(!on_battery(&d), "a machine without a mains adapter");
        put(d.join("ACAD"), &[("type", "Mains\n"), ("online", "0\n")]);
        assert!(on_battery(&d));
        put(d.join("ACAD"), &[("online", "1\n")]);
        assert!(!on_battery(&d));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn boot_alarm_rings_at_its_time() {
        let a = BootAlarm::new().unwrap();
        let mut p = libc::pollfd { fd: a.0.as_raw_fd(), events: libc::POLLIN, revents: 0 };
        assert!(a.arm(boot_secs() + 60.0));
        assert_eq!(unsafe { libc::poll(&mut p, 1, 30) }, 0);
        assert!(a.arm(boot_secs() - 5.0)); // passed while asleep
        assert_eq!(unsafe { libc::poll(&mut p, 1, 1000) }, 1);
        assert!(a.arm(boot_secs() + 60.0));
        assert_eq!(unsafe { libc::poll(&mut p, 1, 30) }, 0);
    }
}
