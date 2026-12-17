//! quickintosh-ambientd — Native macOS True Tone & Auto-Brightness daemon for Linux/Hyprland.
//!
//! Features:
//! - Pure Linux V4L2 ioctl ambient photometer & colorimeter (zero external capture deps).
//! - Never interrupts active camera apps (/proc/*/fd check), skips when hyprlock is active.
//! - Detects covered lens / physical HP camera privacy switch gracefully (solar CCT fallback).
//! - Apple True Tone von Kries chromatic adaptation (4700K..6500K) smoothly blended with Night Shift.
//! - Apple Auto-Brightness with calibrated black-pedestal photometry, hysteresis, and learned user bias.
//! - Unified flicker-free hyprsunset manager + instant Unix datagram control socket.

use std::env;
use std::ffi::CString;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixDatagram;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::ptr;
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
const VIDIOC_S_CTRL: libc::c_ulong = 0xc008561c;

const V4L2_BUF_TYPE_VIDEO_CAPTURE: u32 = 1;
const V4L2_MEMORY_MMAP: u32 = 1;
const V4L2_PIX_FMT_YUYV: u32 = 0x56595559;

// V4L2 control IDs
const V4L2_CID_AUTO_WHITE_BALANCE: u32 = 0x0098090c;
const V4L2_CID_WHITE_BALANCE_TEMPERATURE: u32 = 0x0098091a;
const V4L2_CID_EXPOSURE_AUTO: u32 = 0x009a0901;

const CAPTURE_W: u32 = 320;
const CAPTURE_H: u32 = 240;
const BLACK_PEDESTAL: f64 = 22.0;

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

#[derive(Clone, Debug)]
struct Config {
    true_tone: bool,
    auto_brightness: bool,
    night_shift: bool,
    night_temperature: i32,
    interval_secs: u64,
    user_bias: f64,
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
    true_tone_k: i32,
}

fn home_dir() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

fn runtime_dir() -> PathBuf {
    PathBuf::from(env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into()))
}

fn config_path() -> PathBuf {
    home_dir().join(".config/quickintosh/ambient.json")
}

fn ambient_runtime_dir() -> PathBuf {
    runtime_dir().join("quickintosh-ambient")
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

fn load_config() -> Config {
    let mut cfg = Config::default();
    if let Ok(text) = fs::read_to_string(config_path()) {
        if let Some(v) = parse_json_bool(&text, "trueTone") {
            cfg.true_tone = v;
        }
        if let Some(v) = parse_json_bool(&text, "autoBrightness") {
            cfg.auto_brightness = v;
        }
        if let Some(v) = parse_json_bool(&text, "nightShift") {
            cfg.night_shift = v;
        }
        if let Some(v) = parse_json_f64(&text, "nightTemperature") {
            cfg.night_temperature = (v.round() as i32).clamp(2500, 6000);
        }
        if let Some(v) = parse_json_f64(&text, "intervalSecs") {
            cfg.interval_secs = (v.round() as u64).clamp(30, 1800);
        }
        if let Some(v) = parse_json_f64(&text, "userBias") {
            cfg.user_bias = v.clamp(-35.0, 35.0);
        }
    } else {
        save_config(&cfg);
    }
    cfg
}

fn save_config(cfg: &Config) {
    let path = config_path();
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let body = format!(
        "{{\n  \"trueTone\": {},\n  \"autoBrightness\": {},\n  \"nightShift\": {},\n  \"nightTemperature\": {},\n  \"intervalSecs\": {},\n  \"userBias\": {:.1}\n}}\n",
        cfg.true_tone,
        cfg.auto_brightness,
        cfg.night_shift,
        cfg.night_temperature,
        cfg.interval_secs,
        cfg.user_bias
    );
    // Write in-place to preserve inode for Quickshell FileView watchChanges.
    let _ = fs::write(&path, body);
}

fn write_state(cfg: &Config, st: &LiveState) {
    let dir = ambient_runtime_dir();
    let _ = fs::create_dir_all(&dir);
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

/// Returns true if any other process currently holds /dev/video0 open (e.g. Zoom, Discord, Meet).
fn camera_in_use(dev_path: &str) -> bool {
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
                        if target.to_string_lossy() == dev_path {
                            return true;
                        }
                    }
                }
            }
        }
    }
    false
}

fn display_dpms_on() -> bool {
    if let Ok(out) = Command::new("hyprctl")
        .args(["monitors", "-j"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output()
    {
        if out.status.success() {
            let text = String::from_utf8_lossy(&out.stdout);
            if text.contains("\"dpmsStatus\": false") || text.contains("\"dpmsStatus\":false") {
                return false;
            }
        }
    }
    true
}

fn find_hyprsunset_bin() -> String {
    // From the Quickintosh bundle, which is on the session PATH.
    "hyprsunset".to_string()
}

static HYPRSUNSET_FAIL_UNTIL: std::sync::Mutex<Option<Instant>> = std::sync::Mutex::new(None);

fn ensure_hyprsunset_running() -> bool {
    if process_running("hyprsunset") {
        return true;
    }
    if let Ok(g) = HYPRSUNSET_FAIL_UNTIL.lock() {
        if let Some(until) = *g {
            if Instant::now() < until {
                return false;
            }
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
            true
        }
        Err(_) => {
            if let Ok(mut g) = HYPRSUNSET_FAIL_UNTIL.lock() {
                *g = Some(Instant::now() + Duration::from_secs(15));
            }
            false
        }
    }
}

fn set_hyprsunset_temp(temp_k: i32) -> bool {
    if !ensure_hyprsunset_running() {
        return false;
    }
    if temp_k >= 6480 {
        Command::new("hyprctl")
            .args(["hyprsunset", "identity"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false)
    } else {
        let t = temp_k.clamp(2500, 6500).to_string();
        Command::new("hyprctl")
            .args(["hyprsunset", "temperature", &t])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false)
    }
}

fn animate_color_temp(current_k: &mut i32, target_k: i32) {
    let target = target_k.clamp(2500, 6500);
    let diff = target - *current_k;
    if diff.abs() < 25 {
        if target >= 6480 && *current_k < 6480 {
            if set_hyprsunset_temp(6500) {
                *current_k = 6500;
            }
        }
        return;
    }
    let steps = ((diff.abs() / 35).clamp(6, 26)) as i32;
    let start = *current_k;
    for i in 1..=steps {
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
    if set_hyprsunset_temp(target) {
        *current_k = target;
    }
}

fn read_backlight_pct() -> Option<(i32, i32, i32)> {
    let base = Path::new("/sys/class/backlight/intel_backlight");
    let cur: i32 = fs::read_to_string(base.join("brightness"))
        .ok()?
        .trim()
        .parse()
        .ok()?;
    let max: i32 = fs::read_to_string(base.join("max_brightness"))
        .ok()?
        .trim()
        .parse()
        .ok()?;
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
        "{{\"available\": true, \"value\": {}, \"backend\": \"backlight\", \"at\": {:.6}}}",
        pct.clamp(0, 100),
        ts
    );
    // Write in-place to preserve inode for Quickshell FileView watchChanges.
    let _ = fs::write(&path, body);
}

fn set_backlight_raw(raw: i32) -> bool {
    Command::new("brightnessctl")
        .args(["-q", "-d", "intel_backlight", "set", &raw.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn animate_brightness_to(target_pct: i32) -> Option<i32> {
    let (cur_pct, cur_raw, max_raw) = read_backlight_pct()?;
    let target_pct = target_pct.clamp(12, 100);
    if (target_pct - cur_pct).abs() <= 3 {
        return Some(cur_pct);
    }
    let target_raw = ((target_pct as f64 / 100.0) * max_raw as f64).round() as i32;
    let steps = 14;
    let mut failed = false;
    for i in 1..=steps {
        let t = i as f64 / steps as f64;
        // Smooth ease-out cubic
        let ease = 1.0 - (1.0 - t).powi(3);
        let raw = (cur_raw as f64 + (target_raw - cur_raw) as f64 * ease).round() as i32;
        if !set_backlight_raw(raw.clamp(240, max_raw)) {
            failed = true;
            break;
        }
        thread::sleep(Duration::from_millis(32));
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

fn v4l2_set_ctrl(fd: libc::c_int, id: u32, value: i32) {
    let mut ctrl = V4l2Control { id, value };
    unsafe {
        libc::ioctl(fd, VIDIOC_S_CTRL, &mut ctrl as *mut V4l2Control);
    }
}

/// Pure-Linux V4L2 single-burst ambient capture (~0.6s, immediately restores AWB & closes device).
fn sample_webcam_ambient() -> Result<AmbientReading, &'static str> {
    let dev = "/dev/video0";
    if !Path::new(dev).exists() {
        return Err("unavailable");
    }
    if camera_in_use(dev) {
        return Err("busy");
    }
    let c_dev = CString::new(dev).unwrap();
    let fd = unsafe { libc::open(c_dev.as_ptr(), libc::O_RDWR | libc::O_NONBLOCK) };
    if fd < 0 {
        return Err("unavailable");
    }

    // RAII guard: ALWAYS restore auto-WB & close fd even on early return.
    struct CamGuard {
        fd: libc::c_int,
        streaming: bool,
        maps: Vec<(*mut libc::c_void, usize)>,
    }
    impl Drop for CamGuard {
        fn drop(&mut self) {
            if self.streaming {
                let mut t = V4L2_BUF_TYPE_VIDEO_CAPTURE;
                unsafe {
                    libc::ioctl(self.fd, VIDIOC_STREAMOFF, &mut t as *mut u32);
                }
            }
            for &(ptr, len) in &self.maps {
                if !ptr.is_null() && ptr != libc::MAP_FAILED && len > 0 {
                    unsafe {
                        libc::munmap(ptr, len);
                    }
                }
            }
            v4l2_set_ctrl(self.fd, V4L2_CID_AUTO_WHITE_BALANCE, 1);
            unsafe {
                libc::close(self.fd);
            }
        }
    }

    let mut guard = CamGuard {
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
    if unsafe { libc::ioctl(fd, VIDIOC_S_FMT, fmt_buf.as_mut_ptr()) } < 0 {
        return Err("fmt_error");
    }

    let width = u32::from_ne_bytes(fmt_buf[8..12].try_into().unwrap()) as usize;
    let height = u32::from_ne_bytes(fmt_buf[12..16].try_into().unwrap()) as usize;
    let bpl = u32::from_ne_bytes(fmt_buf[24..28].try_into().unwrap()) as usize;
    if width == 0 || height == 0 || bpl < width * 2 {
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
    if unsafe { libc::ioctl(fd, VIDIOC_REQBUFS, &mut req as *mut V4l2RequestBuffers) } < 0
        || req.count == 0
    {
        return Err("busy");
    }

    for idx in 0..req.count {
        let mut buf = [0u8; 88];
        buf[0..4].copy_from_slice(&idx.to_ne_bytes());
        buf[4..8].copy_from_slice(&V4L2_BUF_TYPE_VIDEO_CAPTURE.to_ne_bytes());
        buf[60..64].copy_from_slice(&V4L2_MEMORY_MMAP.to_ne_bytes());
        if unsafe { libc::ioctl(fd, VIDIOC_QUERYBUF, buf.as_mut_ptr()) } < 0 {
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

        if unsafe { libc::ioctl(fd, VIDIOC_QBUF, buf.as_mut_ptr()) } < 0 {
            return Err("qbuf_error");
        }
    }

    let mut stream_type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    if unsafe { libc::ioctl(fd, VIDIOC_STREAMON, &mut stream_type as *mut u32) } < 0 {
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
        let mut pfd = libc::pollfd {
            fd,
            events: libc::POLLIN,
            revents: 0,
        };
        let pr = unsafe { libc::poll(&mut pfd as *mut libc::pollfd, 1, 500) };
        if pr <= 0 {
            continue;
        }
        let mut buf = [0u8; 88];
        buf[4..8].copy_from_slice(&V4L2_BUF_TYPE_VIDEO_CAPTURE.to_ne_bytes());
        buf[60..64].copy_from_slice(&V4L2_MEMORY_MMAP.to_ne_bytes());
        if unsafe { libc::ioctl(fd, VIDIOC_DQBUF, buf.as_mut_ptr()) } < 0 {
            continue;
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
        let _ = unsafe { libc::ioctl(fd, VIDIOC_QBUF, buf.as_mut_ptr()) };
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
    let h = local_hour_f64();
    if (9.0..=16.5).contains(&h) {
        6100.0
    } else if (7.0..9.0).contains(&h) {
        let t = (h - 7.0) / 2.0;
        4400.0 + 1700.0 * t
    } else if (16.5..21.0).contains(&h) {
        let t = (h - 16.5) / 4.5;
        6100.0 - 2700.0 * t
    } else {
        3200.0
    }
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

/// Combine True Tone and Night Shift just like macOS Displays.
fn effective_display_temp(cfg: &Config, true_tone_k: i32) -> i32 {
    match (cfg.true_tone, cfg.night_shift) {
        (false, false) => 6500,
        (true, false) => true_tone_k,
        (false, true) => cfg.night_temperature.clamp(2500, 6000),
        (true, true) => {
            // Both ON: start from Night Shift warmth and nudge gently warmer if room itself is very warm
            let tt_shift = (6500 - true_tone_k).max(0) / 4;
            (cfg.night_temperature - tt_shift).clamp(2500, 6000)
        }
    }
}

/// Perceptual Auto-Brightness curve calibrated to the HP Wide Vision HD Camera's black pedestal.
fn auto_brightness_target_pct(mean_y: f64, p90_y: f64, user_bias: f64) -> (i32, i32) {
    let l_mean = (mean_y - BLACK_PEDESTAL).max(0.0);
    let l_p90 = (p90_y - BLACK_PEDESTAL).max(0.0);
    // Weight mean heavily (75%) so a single bright lamp doesn't spike brightness in a dim room
    let effective_l = 0.75 * l_mean + 0.25 * l_p90;

    let norm = (effective_l + 1.0).ln() / (185.0f64 + 1.0).ln();
    let base_pct = 15.0 + 85.0 * norm.clamp(0.0, 1.0).powf(1.15);
    let pct = (base_pct + user_bias).round().clamp(12.0, 100.0) as i32;
    let lux_est = (effective_l * 2.4).round() as i32;
    (pct, lux_est)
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

fn run_sample_cycle(cfg: &mut Config, st: &mut LiveState, force_apply: bool) {
    // Skip webcam probe if screen is locked or monitor off (unless user explicitly clicked Adapt Now)
    if !force_apply && (process_running("hyprlock") || !display_dpms_on()) {
        return;
    }

    // If the user intentionally turned the screen backlight completely OFF (raw == 0),
    // never fight them by turning the screen back on or corrupting learned userBias!
    let screen_off_by_user = read_backlight_pct().map(|(_, raw, _)| raw == 0).unwrap_or(false);

    // Check if the user manually adjusted brightness since our last auto-adjustment -> learn bias!
    if cfg.auto_brightness && !screen_off_by_user {
        if let (Some(last_auto), Some((cur_pct, _, _))) = (st.last_auto_brightness, read_backlight_pct()) {
            let manual_delta = cur_pct - last_auto;
            if manual_delta.abs() >= 3 {
                // Blend user's manual adjustment into persistent userBias (macOS-style adaptive bias!)
                cfg.user_bias = (cfg.user_bias * 0.65 + manual_delta as f64).clamp(-35.0, 35.0);
                save_config(cfg);
            } else {
                // Very gentle decay toward 0 over many hours
                cfg.user_bias *= 0.985;
            }
        }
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
        return;
    }

    match sample_webcam_ambient() {
        Ok(reading) => {
            let eff_l = 0.60 * (reading.mean_y - BLACK_PEDESTAL).max(0.0)
                + 0.40 * (reading.p90_y - BLACK_PEDESTAL).max(0.0);

            st.sensor_state = reading.sensor_state.to_string();
            st.ambient_cct_k = reading.cct_k.round() as i32;
            st.last_sample_epoch = now_epoch();

            let tt_k = true_tone_target_k(reading.cct_k, eff_l);
            st.true_tone_k = tt_k;
            let (brt_pct, lux_est) = auto_brightness_target_pct(reading.mean_y, reading.p90_y, cfg.user_bias);
            st.ambient_lux = if reading.sensor_state == "ok" { lux_est } else { 0 };
            st.lighting_label = describe_lighting(reading.cct_k, eff_l, reading.sensor_state);

            // Apply True Tone / Night Shift color temperature smoothly
            let target_k = effective_display_temp(cfg, tt_k);
            animate_color_temp(&mut st.applied_temp_k, target_k);

            // Apply Auto-Brightness smoothly ONLY when sensor has an unobstructed view
            // and the user has NOT intentionally turned the backlight off (raw == 0).
            if cfg.auto_brightness && reading.sensor_state == "ok" && !screen_off_by_user {
                st.target_brightness = brt_pct;
                if let Some(actual) = animate_brightness_to(brt_pct) {
                    st.last_auto_brightness = Some(actual);
                }
            } else if let Some((cur_pct, _, _)) = read_backlight_pct() {
                st.target_brightness = cur_pct;
            }

            write_state(cfg, st);
        }
        Err(reason) => {
            st.sensor_state = reason.to_string();
            st.last_sample_epoch = now_epoch();
            let fallback_cct = solar_fallback_cct();
            st.ambient_cct_k = fallback_cct.round() as i32;
            st.true_tone_k = true_tone_target_k(fallback_cct, 30.0);
            st.lighting_label = describe_lighting(fallback_cct, 30.0, reason);

            let target_k = effective_display_temp(cfg, st.true_tone_k);
            animate_color_temp(&mut st.applied_temp_k, target_k);
            write_state(cfg, st);
        }
    }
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
    let dir = ambient_runtime_dir();
    let _ = fs::create_dir_all(&dir);
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .open(lock_path())
        .ok()?;
    let ret = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if ret != 0 {
        return None;
    }
    let _ = writeln!(&file, "{}", std::process::id());
    Some(file)
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() >= 3 && args[1] == "--send" {
        std::process::exit(send_command(&args[2]));
    }
    if args.len() >= 2 && args[1] == "--once" {
        let mut cfg = load_config();
        let mut st = LiveState {
            applied_temp_k: 6500,
            ambient_cct_k: 5500,
            ambient_lux: 0,
            lighting_label: "Calibrating…".to_string(),
            target_brightness: read_backlight_pct().map(|v| v.0).unwrap_or(50),
            sensor_state: "starting".to_string(),
            last_sample_epoch: 0,
            last_auto_brightness: None,
            true_tone_k: 5800,
        };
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

    let Some(_lock_file) = acquire_single_instance_lock() else {
        // Already running
        return;
    };

    let sock_p = socket_path();
    let _ = fs::remove_file(&sock_p);
    let sock = match UnixDatagram::bind(&sock_p) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("quickintosh-ambientd: cannot bind {}: {e}", sock_p.display());
            std::process::exit(1);
        }
    };
    let _ = sock.set_read_timeout(Some(Duration::from_secs(2)));

    let mut cfg = load_config();
    let mut st = LiveState {
        applied_temp_k: 6500,
        ambient_cct_k: solar_fallback_cct().round() as i32,
        ambient_lux: 0,
        lighting_label: "Adapting…".to_string(),
        target_brightness: read_backlight_pct().map(|v| v.0).unwrap_or(50),
        sensor_state: "starting".to_string(),
        last_sample_epoch: 0,
        last_auto_brightness: None,
        true_tone_k: 5800,
    };

    let init_k = effective_display_temp(&cfg, 6500);
    if set_hyprsunset_temp(init_k) {
        st.applied_temp_k = init_k;
    }
    write_state(&cfg, &st);

    // Initial sample on startup
    run_sample_cycle(&mut cfg, &mut st, false);
    let mut last_sample = Instant::now();
    let mut buf = [0u8; 256];

    loop {
        if let Ok((n, _)) = sock.recv_from(&mut buf) {
            let cmd = String::from_utf8_lossy(&buf[..n]).trim().to_string();
            match cmd.as_str() {
                "sample" => {
                    cfg = load_config();
                    run_sample_cycle(&mut cfg, &mut st, true);
                    last_sample = Instant::now();
                }
                "reload" => {
                    let prev_tt = cfg.true_tone;
                    let prev_ab = cfg.auto_brightness;
                    cfg = load_config();
                    if (!prev_tt && cfg.true_tone) || (!prev_ab && cfg.auto_brightness) {
                        run_sample_cycle(&mut cfg, &mut st, true);
                        last_sample = Instant::now();
                    } else {
                        apply_config_only(&cfg, &mut st);
                    }
                }
                "toggle-truetone" => {
                    cfg = load_config();
                    cfg.true_tone = !cfg.true_tone;
                    save_config(&cfg);
                    if cfg.true_tone {
                        run_sample_cycle(&mut cfg, &mut st, true);
                        last_sample = Instant::now();
                    } else {
                        apply_config_only(&cfg, &mut st);
                    }
                }
                "toggle-autobrightness" => {
                    cfg = load_config();
                    cfg.auto_brightness = !cfg.auto_brightness;
                    if cfg.auto_brightness {
                        cfg.user_bias = 0.0;
                    }
                    save_config(&cfg);
                    if cfg.auto_brightness {
                        run_sample_cycle(&mut cfg, &mut st, true);
                        last_sample = Instant::now();
                    } else {
                        apply_config_only(&cfg, &mut st);
                    }
                }
                _ if cmd.starts_with("nightshift:") => {
                    // Format: nightshift:1:4000 or nightshift:0:4000
                    let parts: Vec<&str> = cmd.split(':').collect();
                    cfg = load_config();
                    if parts.len() >= 2 {
                        cfg.night_shift = parts[1] == "1" || parts[1] == "true";
                    }
                    if parts.len() >= 3 {
                        if let Ok(t) = parts[2].parse::<i32>() {
                            cfg.night_temperature = t.clamp(2500, 6000);
                        }
                    }
                    save_config(&cfg);
                    apply_config_only(&cfg, &mut st);
                }
                "quit" => break,
                _ => {}
            }
        }

        if last_sample.elapsed() >= Duration::from_secs(cfg.interval_secs.max(30)) {
            cfg = load_config();
            run_sample_cycle(&mut cfg, &mut st, false);
            last_sample = Instant::now();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
}
