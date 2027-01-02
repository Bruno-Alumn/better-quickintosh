//! sequoia-snap-rs — Native Rust Wayland macOS Sequoia frosted-glass snap overlay.
//!
//! Replaces sequoia-snap-overlay.qml (42 MB RSS Quickshell) with a ~2 MB native binary:
//!   - Watches $XDG_RUNTIME_DIR/sequoia-snap-preview.json via Linux inotify (0% idle CPU)
//!   - Creates click-through wlr-layer-shell surface ONLY while dragging (0 SHM/GPU bytes when idle)
//!   - Places it on the right monitor: the rect in the file is in global layout coordinates,
//!     layer-shell margins count from the corner of one output
//!   - Renders anti-aliased Sequoia glass rect via SIMD tiny-skia; Hyprland handles backdrop blur
//!   - Idle dim/lock/sleep moved to quickintosh-idled.

use libc::{
    flock, ftruncate, inotify_add_watch, inotify_init1, memfd_create, mmap, munmap,
    IN_CLOEXEC, IN_CLOSE_WRITE, IN_DELETE_SELF, IN_MOVE_SELF, IN_NONBLOCK, LOCK_EX, LOCK_NB, MAP_SHARED,
    MFD_CLOEXEC, PROT_READ, PROT_WRITE,
};
use serde::Deserialize;
use std::env;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::os::fd::{AsFd, AsRawFd, BorrowedFd, FromRawFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};
use tiny_skia::{Color, FillRule, Paint, PathBuilder, Pixmap, Stroke, Transform};
use wayland_client::protocol::{
    wl_buffer, wl_compositor, wl_output, wl_region, wl_registry, wl_shm, wl_shm_pool, wl_surface,
};
use wayland_client::{Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols::wp::fractional_scale::v1::client::{
    wp_fractional_scale_manager_v1, wp_fractional_scale_v1,
};
use wayland_protocols::wp::viewporter::client::{wp_viewport, wp_viewporter};
use wayland_protocols::xdg::xdg_output::zv1::client::{zxdg_output_manager_v1, zxdg_output_v1};
use wayland_protocols_wlr::layer_shell::v1::client::{zwlr_layer_shell_v1, zwlr_layer_surface_v1};

const STATE_NAME: &str = "sequoia-snap-preview.json";

fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

fn state_file() -> PathBuf {
    runtime_dir().join(STATE_NAME)
}

#[derive(Debug, Clone, Deserialize, Default, PartialEq)]
struct SnapState {
    #[serde(default)]
    visible: bool,
    #[serde(default)]
    x: f64,
    #[serde(default)]
    y: f64,
    #[serde(default)]
    w: f64,
    #[serde(default)]
    h: f64,
}

/// None: the file is unreadable or half written, so keep the current state.
fn parse_snap_state(raw: &str) -> Option<SnapState> {
    serde_json::from_str(raw).ok()
}

fn read_snap_state() -> Option<SnapState> {
    match fs::read_to_string(state_file()) {
        Ok(s) => parse_snap_state(&s),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some(SnapState::default()),
        Err(_) => None,
    }
}

/// One animation step. Every commit makes the compositor answer (buffer release),
/// so without this the loop would redraw as fast as the CPU can.
const FRAME: Duration = Duration::from_millis(16);

const MIN_SIZE: i32 = 80;
const MAX_SIZE: i32 = 8192;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Rect {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
}

impl Rect {
    fn contains(&self, px: i64, py: i64) -> bool {
        let (x, y) = (self.x as i64, self.y as i64);
        px >= x && px < x + self.w as i64 && py >= y && py < y + self.h as i64
    }

    fn overlap(&self, o: &Rect) -> i64 {
        let span = |a: i32, al: i32, b: i32, bl: i32| {
            ((a as i64 + al as i64).min(b as i64 + bl as i64) - (a.max(b) as i64)).max(0)
        };
        span(self.x, self.w, o.x, o.w) * span(self.y, self.h, o.y, o.h)
    }
}

impl SnapState {
    fn rect(&self) -> Rect {
        let pos = |v: f64| v.round().clamp(-1e6, 1e6) as i32;
        let size = |v: f64| v.round().clamp(MIN_SIZE as f64, MAX_SIZE as f64) as i32;
        Rect { x: pos(self.x), y: pos(self.y), w: size(self.w), h: size(self.h) }
    }
}

/// Index of the output a snap rect belongs to: the one under its centre, or else
/// the one it overlaps most.
fn pick_output(outputs: &[Option<Rect>], r: &Rect) -> Option<usize> {
    let (cx, cy) = (r.x as i64 + r.w as i64 / 2, r.y as i64 + r.h as i64 / 2);
    let known = || outputs.iter().enumerate().filter_map(|(i, o)| Some((i, o.as_ref()?)));
    known()
        .find(|(_, o)| o.contains(cx, cy))
        .or_else(|| known().filter(|(_, o)| o.overlap(r) > 0).max_by_key(|(_, o)| o.overlap(r)))
        .map(|(i, _)| i)
}

/// Buffer size and scale. The scale drops for absurd sizes, to bound memory.
fn buffer_geometry(w: i32, h: i32, scale: f32) -> (u32, u32, f32) {
    let scale = scale.min(MAX_SIZE as f32 / w.max(h).max(1) as f32);
    let px = |v: i32| (v as f32 * scale).round().max(1.0) as u32;
    (px(w), px(h), scale)
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct Look {
    light: bool,
    reduce_motion: bool,
}

/// Reduce Motion is a switch of the Settings application, which has its own file. The key
/// in shell-config.json is the older one; both count, as in ShellMotion.qml.
fn parse_look(config: &str, settings: &str) -> Look {
    let read = |raw: &str| serde_json::from_str::<serde_json::Value>(raw).unwrap_or_default();
    let (v, saved) = (read(config), read(settings));
    Look {
        light: v["appearance"]["mode"].as_str().is_some_and(|m| m.eq_ignore_ascii_case("light")),
        reduce_motion: v["appearance"]["reduceMotion"].as_bool().unwrap_or(false)
            || saved["accessibility"]["reduceMotion"].as_bool().unwrap_or(false),
    }
}

fn read_look() -> Look {
    let Some(home) = env::var_os("HOME") else { return Look::default() };
    let dir = PathBuf::from(home).join(".config/quickintosh");
    let text = |name: &str| fs::read_to_string(dir.join(name)).unwrap_or_default();
    parse_look(&text("shell-config.json"), &text("core/settings-preferences.json"))
}

/// Watches the state file itself, not the busy runtime dir around it, so other
/// daemons' files never wake this process.
struct StateWatch {
    fd: OwnedFd,
    path: PathBuf,
}

impl StateWatch {
    fn new(path: PathBuf) -> std::io::Result<Self> {
        let fd = unsafe { inotify_init1(IN_NONBLOCK | IN_CLOEXEC) };
        if fd < 0 {
            return Err(std::io::Error::last_os_error());
        }
        let watch = Self { fd: unsafe { OwnedFd::from_raw_fd(fd) }, path };
        watch.rearm()?;
        Ok(watch)
    }

    /// Make sure the file exists and watch the inode that is there now.
    fn rearm(&self) -> std::io::Result<()> {
        let created = OpenOptions::new().write(true).create_new(true).open(&self.path);
        if let Ok(mut f) = created {
            let _ = std::io::Write::write_all(&mut f, b"{\"visible\":false}\n");
        }
        let c = CString::new(self.path.as_os_str().as_encoded_bytes())?;
        let mask = IN_CLOSE_WRITE | IN_DELETE_SELF | IN_MOVE_SELF;
        if unsafe { inotify_add_watch(self.fd.as_raw_fd(), c.as_ptr(), mask) } < 0 {
            return Err(std::io::Error::last_os_error());
        }
        Ok(())
    }

    /// Read all pending events. True when the state should be read again.
    fn drain(&self) -> std::io::Result<bool> {
        const HDR: usize = std::mem::size_of::<libc::inotify_event>();
        let (mut any, mut replaced) = (false, false);
        let mut buf = [0u8; 4096];
        loop {
            let n = unsafe { libc::read(self.fd.as_raw_fd(), buf.as_mut_ptr().cast(), buf.len()) };
            if n <= 0 {
                break;
            }
            let mut off = 0;
            while off + HDR <= n as usize {
                let ev = unsafe {
                    std::ptr::read_unaligned(buf.as_ptr().add(off).cast::<libc::inotify_event>())
                };
                // IN_IGNORED only confirms the end of an old watch.
                any |= ev.mask & libc::IN_IGNORED == 0;
                replaced |= ev.mask & (IN_DELETE_SELF | IN_MOVE_SELF) != 0;
                off += HDR + ev.len as usize;
            }
        }
        if replaced {
            self.rearm()?;
        }
        Ok(any)
    }
}

fn close_inherited_fds() {
    unsafe {
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
}

#[derive(Debug, Clone, Copy)]
enum AnimPhase {
    Revealing { started: Instant },
    Idle,
    FadingOut { started: Instant, start_alpha: f32 },
}

struct ActiveOverlay {
    surface: wl_surface::WlSurface,
    layer_surface: zwlr_layer_surface_v1::ZwlrLayerSurfaceV1,
    viewport: Option<wp_viewport::WpViewport>,
    frac_scale: Option<wp_fractional_scale_v1::WpFractionalScaleV1>,
    empty_region: wl_region::WlRegion,
    buffer: Option<wl_buffer::WlBuffer>,
    configured: bool,
    width: i32,
    height: i32,
    /// Global position and the output (registry name) the margins refer to.
    x: i32,
    y: i32,
    output: Option<u32>,
    look: Look,
    needs_redraw: bool,
    phase: AnimPhase,
}

impl ActiveOverlay {
    fn current_alpha(&self) -> f32 {
        match self.phase {
            AnimPhase::Revealing { started } => {
                let t = (started.elapsed().as_secs_f32() * 1000.0 / 160.0).clamp(0.0, 1.0);
                1.0 - (1.0 - t).powi(3)
            }
            AnimPhase::Idle => 1.0,
            AnimPhase::FadingOut { started, start_alpha } => {
                let t = (started.elapsed().as_secs_f32() * 1000.0 / 90.0).clamp(0.0, 1.0);
                start_alpha * (1.0 - t).powi(3)
            }
        }
    }
}

impl Drop for ActiveOverlay {
    fn drop(&mut self) {
        if let Some(b) = self.buffer.take() {
            b.destroy();
        }
        if let Some(fs) = self.frac_scale.take() {
            fs.destroy();
        }
        if let Some(vp) = self.viewport.take() {
            vp.destroy();
        }
        self.layer_surface.destroy();
        self.empty_region.destroy();
        self.surface.destroy();
    }
}

struct Output {
    name: u32,
    output: wl_output::WlOutput,
    xdg: Option<zxdg_output_v1::ZxdgOutputV1>,
    pos: Option<(i32, i32)>,
    size: Option<(i32, i32)>,
    /// Scale the compositor last asked for on this output.
    scale: Option<f32>,
}

impl Output {
    fn rect(&self) -> Option<Rect> {
        let ((x, y), (w, h)) = (self.pos?, self.size?);
        Some(Rect { x, y, w, h })
    }
}

struct App {
    outputs: Vec<Output>,
    xdg_mgr: Option<zxdg_output_manager_v1::ZxdgOutputManagerV1>,
    compositor: Option<wl_compositor::WlCompositor>,
    shm: Option<wl_shm::WlShm>,
    layer_shell: Option<zwlr_layer_shell_v1::ZwlrLayerShellV1>,
    viewporter: Option<wp_viewporter::WpViewporter>,
    frac_mgr: Option<wp_fractional_scale_manager_v1::WpFractionalScaleManagerV1>,
    overlay: Option<ActiveOverlay>,
    surface_scale: f32,
    desired: SnapState,
    applied: SnapState,
    /// Monitors changed: the shown preview may belong to another place now.
    layout_changed: bool,
    /// No animation step before this moment.
    next_frame: Instant,
}

impl App {
    /// Ask for the logical geometry of outputs that have no xdg_output yet.
    fn track_outputs(&mut self, qh: &QueueHandle<Self>) {
        let Some(mgr) = &self.xdg_mgr else { return };
        for o in self.outputs.iter_mut().filter(|o| o.xdg.is_none()) {
            o.xdg = Some(mgr.get_xdg_output(&o.output, qh, o.name));
        }
    }

    fn sync_overlay(&mut self, qh: &QueueHandle<Self>) {
        let target = self.desired.clone();
        if !needs_sync(&target, &self.applied, std::mem::take(&mut self.layout_changed)) {
            return;
        }
        self.applied = target.clone();

        if !target.visible {
            let mut destroy_now = false;
            let mut start_fade = false;
            if let Some(ref mut ov) = self.overlay {
                if !matches!(ov.phase, AnimPhase::FadingOut { .. }) {
                    let alpha = ov.current_alpha();
                    if !ov.configured || alpha <= 0.01 || ov.look.reduce_motion {
                        destroy_now = true;
                    } else {
                        // Smooth 90ms fade-out before destroying Wayland surface & SHM buffer
                        ov.phase = AnimPhase::FadingOut {
                            started: Instant::now(),
                            start_alpha: alpha,
                        };
                        ov.needs_redraw = true;
                        start_fade = true;
                    }
                }
            }
            if destroy_now {
                self.overlay = None;
            } else if start_fade {
                self.redraw(qh);
            }
            return;
        }

        // Read the appearance settings only when showing an overlay (0 idle cost)
        let look = read_look();
        let Rect { x, y, w, h } = target.rect();
        let rects: Vec<_> = self.outputs.iter().map(Output::rect).collect();
        let picked = pick_output(&rects, &target.rect());
        let output = picked.map(|i| self.outputs[i].name);
        // Layer-shell margins count from the corner of the output, not of the layout.
        let (ox, oy) = picked.and_then(|i| rects[i]).map_or((0, 0), |r| (r.x, r.y));
        let (mx, my) = (x - ox, y - oy);

        // A layer surface cannot move to another output.
        if self.overlay.as_ref().is_some_and(|ov| ov.output != output) {
            self.overlay = None;
        }

        if let Some(ref mut ov) = self.overlay {
            let zone_changed = ov.x != x || ov.y != y || ov.width != w || ov.height != h;
            let was_fading = matches!(ov.phase, AnimPhase::FadingOut { .. });
            let mode_changed = ov.look != look;
            ov.look = look;
            ov.x = x;
            ov.y = y;
            ov.width = w;
            ov.height = h;
            ov.layer_surface.set_margin(my, 0, 0, mx);
            ov.layer_surface.set_size(w as u32, h as u32);
            if zone_changed || was_fading {
                // Re-trigger Sequoia reveal bloom when switching snap zones
                ov.phase = AnimPhase::Revealing { started: Instant::now() };
                ov.needs_redraw = true;
            } else if mode_changed {
                ov.needs_redraw = true;
            }
            ov.surface.commit();
            if ov.configured && ov.needs_redraw {
                self.redraw(qh);
            }
            return;
        }

        // Sharp from the first frame, also right after a drag on another monitor.
        if let Some(scale) = picked.and_then(|i| self.outputs[i].scale) {
            self.surface_scale = scale;
        }
        let (Some(comp), Some(ls)) = (&self.compositor, &self.layer_shell) else {
            return;
        };
        let surface = comp.create_surface(qh, ());
        let empty_region = comp.create_region(qh, ());
        surface.set_input_region(Some(&empty_region));

        let layer_surface = ls.get_layer_surface(
            &surface,
            picked.map(|i| &self.outputs[i].output),
            zwlr_layer_shell_v1::Layer::Top,
            "quickintosh-sequoia-snap".into(),
            qh,
            (),
        );
        layer_surface.set_anchor(
            zwlr_layer_surface_v1::Anchor::Top | zwlr_layer_surface_v1::Anchor::Left,
        );
        layer_surface.set_exclusive_zone(-1);
        layer_surface.set_keyboard_interactivity(
            zwlr_layer_surface_v1::KeyboardInteractivity::None,
        );
        layer_surface.set_margin(my, 0, 0, mx);
        layer_surface.set_size(w as u32, h as u32);
        let viewport = self.viewporter.as_ref().map(|vp| {
            let v = vp.get_viewport(&surface, qh, ());
            v.set_destination(w, h);
            v
        });
        let frac_scale = self
            .frac_mgr
            .as_ref()
            .map(|fm| fm.get_fractional_scale(&surface, qh, ()));
        surface.commit();

        self.overlay = Some(ActiveOverlay {
            surface,
            layer_surface,
            viewport,
            frac_scale,
            empty_region,
            buffer: None,
            configured: false,
            width: w,
            height: h,
            x,
            y,
            output,
            look,
            needs_redraw: true,
            phase: AnimPhase::Revealing { started: Instant::now() },
        });
    }

    fn is_animating(&self) -> bool {
        self.overlay
            .as_ref()
            .map(|ov| ov.configured && !matches!(ov.phase, AnimPhase::Idle))
            .unwrap_or(false)
    }

    fn step_animation(&mut self, qh: &QueueHandle<Self>) {
        let fade_done = self
            .overlay
            .as_ref()
            .map(|ov| match ov.phase {
                AnimPhase::FadingOut { started, .. } => {
                    started.elapsed() >= Duration::from_millis(90)
                }
                _ => false,
            })
            .unwrap_or(false);
        if fade_done {
            // Destroy Wayland surface & SHM buffer completely -> 0 GPU/SHM RAM while idle
            self.overlay = None;
            return;
        }
        if self.is_animating() && Instant::now() >= self.next_frame {
            self.redraw(qh);
        }
    }

    /// Milliseconds until the next animation step, -1 when nothing moves.
    fn poll_timeout_ms(&self) -> i32 {
        if self.is_animating() { ms_until(self.next_frame, Instant::now()) } else { -1 }
    }

    fn redraw(&mut self, qh: &QueueHandle<Self>) {
        self.next_frame = Instant::now() + FRAME;
        let Some(shm) = &self.shm else { return };
        let (alpha, inset, fade_finished) = {
            let Some(ref mut ov) = self.overlay else { return };
            if ov.width <= 0 || ov.height <= 0 {
                return;
            }
            if ov.look.reduce_motion && matches!(ov.phase, AnimPhase::Revealing { .. }) {
                ov.phase = AnimPhase::Idle;
            }
            match ov.phase {
                // Smooth 160ms cubic-out macOS Sequoia reveal fade + subtle bloom
                AnimPhase::Revealing { started } => {
                    let elapsed_ms = started.elapsed().as_secs_f32() * 1000.0;
                    let t = (elapsed_ms / 160.0).clamp(0.0, 1.0);
                    let eased = 1.0 - (1.0 - t).powi(3);
                    if t >= 1.0 {
                        ov.phase = AnimPhase::Idle;
                    }
                    (eased, (1.0 - eased) * 10.0, false)
                }
                AnimPhase::Idle => (1.0, 0.0, false),
                // Smooth 90ms cubic-out fade-out on hide/cancel before destroying overlay
                AnimPhase::FadingOut { started, start_alpha } => {
                    let elapsed_ms = started.elapsed().as_secs_f32() * 1000.0;
                    let t = (elapsed_ms / 90.0).clamp(0.0, 1.0);
                    if t >= 1.0 {
                        (0.0, 5.0, true)
                    } else {
                        let progress = 1.0 - (1.0 - t).powi(3);
                        (start_alpha * (1.0 - progress), progress * 5.0, false)
                    }
                }
            }
        };
        if fade_finished {
            self.overlay = None;
            return;
        }

        let Some(ref mut ov) = self.overlay else { return };
        let scale = if ov.viewport.is_some() {
            self.surface_scale.clamp(1.0, 3.0)
        } else {
            1.0
        };
        let log_w = ov.width;
        let log_h = ov.height;
        let (phys_w, phys_h, scale) = buffer_geometry(log_w, log_h, scale);
        let Some(mut pixmap) = Pixmap::new(phys_w, phys_h) else {
            return;
        };

        // Authentic macOS Sequoia neutral Liquid Glass (radius 12, matching Hyprland windows)
        let wf = log_w as f32;
        let hf = log_h as f32;
        let x0 = 1.0 + inset;
        let y0 = 1.0 + inset;
        let rw = (wf - 2.0 - inset * 2.0).max(20.0);
        let rh = (hf - 2.0 - inset * 2.0).max(20.0);
        let tr = Transform::from_scale(scale, scale);

        if ov.look.light {
            // Light mode: frosted white fill, dark outer contrast hairline, crisp white inner specular rim
            if let Some(fill_path) = rounded_rect(x0, y0, rw, rh, 12.0) {
                let mut fill = Paint::default();
                fill.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.36 * alpha).unwrap());
                fill.anti_alias = true;
                pixmap.fill_path(&fill_path, &fill, FillRule::Winding, tr, None);

                let mut outer = Paint::default();
                outer.set_color(Color::from_rgba(0.0, 0.0, 0.0, 0.18 * alpha).unwrap());
                outer.anti_alias = true;
                let stroke = Stroke { width: 1.0, ..Default::default() };
                pixmap.stroke_path(&fill_path, &outer, &stroke, tr, None);
            }
            if let Some(inner_path) =
                rounded_rect(x0 + 1.25, y0 + 1.25, (rw - 2.5).max(16.0), (rh - 2.5).max(16.0), 10.75)
            {
                let mut inner = Paint::default();
                inner.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.80 * alpha).unwrap());
                inner.anti_alias = true;
                let stroke = Stroke { width: 1.5, ..Default::default() };
                pixmap.stroke_path(&inner_path, &inner, &stroke, tr, None);
            }
        } else {
            // Dark mode: neutral frosted white fill, crisp 1.5px outer rim, 1.0px inner specular rim
            if let Some(fill_path) = rounded_rect(x0, y0, rw, rh, 12.0) {
                let mut fill = Paint::default();
                fill.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.14 * alpha).unwrap());
                fill.anti_alias = true;
                pixmap.fill_path(&fill_path, &fill, FillRule::Winding, tr, None);

                let mut outer = Paint::default();
                outer.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.56 * alpha).unwrap());
                outer.anti_alias = true;
                let stroke = Stroke { width: 1.5, ..Default::default() };
                pixmap.stroke_path(&fill_path, &outer, &stroke, tr, None);
            }
            if let Some(inner_path) =
                rounded_rect(x0 + 1.5, y0 + 1.5, (rw - 3.0).max(16.0), (rh - 3.0).max(16.0), 10.5)
            {
                let mut inner = Paint::default();
                inner.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.24 * alpha).unwrap());
                inner.anti_alias = true;
                let stroke = Stroke { width: 1.0, ..Default::default() };
                pixmap.stroke_path(&inner_path, &inner, &stroke, tr, None);
            }
        }

        // Convert tiny-skia premultiplied RGBA -> Wayland premultiplied ARGB8888 (little-endian BGRA)
        let byte_len = phys_w as usize * phys_h as usize * 4;
        let Some(fd) = create_shm_fd(byte_len) else {
            return;
        };
        unsafe {
            let ptr = mmap(
                std::ptr::null_mut(),
                byte_len,
                PROT_READ | PROT_WRITE,
                MAP_SHARED,
                fd.as_raw_fd(),
                0,
            );
            if ptr == libc::MAP_FAILED {
                return;
            }
            // mmap memory is page aligned, so it can be written pixel by pixel.
            let dst = std::slice::from_raw_parts_mut(ptr as *mut u32, byte_len / 4);
            for (d, p) in dst.iter_mut().zip(pixmap.pixels()) {
                *d = u32::from_le_bytes([p.blue(), p.green(), p.red(), p.alpha()]).to_le();
            }
            munmap(ptr, byte_len);
        }

        let pool = shm.create_pool(
            unsafe { BorrowedFd::borrow_raw(fd.as_raw_fd()) },
            byte_len as i32,
            qh,
            (),
        );
        let buffer = pool.create_buffer(
            0,
            phys_w as i32,
            phys_h as i32,
            (phys_w * 4) as i32,
            wl_shm::Format::Argb8888,
            qh,
            (),
        );
        pool.destroy();

        if let Some(ref vp) = ov.viewport {
            vp.set_destination(log_w, log_h);
        }
        let old = ov.buffer.replace(buffer);
        ov.surface.attach(ov.buffer.as_ref(), 0, 0);
        ov.surface.damage_buffer(0, 0, phys_w as i32, phys_h as i32);
        ov.surface.commit();
        // Only now is the old buffer no longer the surface's current content.
        if let Some(old) = old {
            old.destroy();
        }
        ov.needs_redraw = false;
    }
}

/// Does the overlay have to follow? A new monitor layout counts only while a preview
/// is wanted: its margins count from the corner of a monitor that may have moved.
fn needs_sync(desired: &SnapState, applied: &SnapState, layout_changed: bool) -> bool {
    desired != applied || (layout_changed && desired.visible)
}

/// Rounded up, so that poll() does not return just before the moment.
fn ms_until(t: Instant, now: Instant) -> i32 {
    t.saturating_duration_since(now).as_micros().div_ceil(1000).min(1000) as i32
}

/// The compositor closed the connection: the session is over, not an error.
fn is_hangup(e: &wayland_client::backend::WaylandError) -> bool {
    use std::io::ErrorKind::{BrokenPipe, ConnectionReset};
    matches!(e, wayland_client::backend::WaylandError::Io(io)
        if matches!(io.kind(), BrokenPipe | ConnectionReset))
}

fn hung_up() -> ! {
    eprintln!("sequoia-snap-rs: compositor hung up");
    std::process::exit(0)
}

fn rounded_rect(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<tiny_skia::Path> {
    let r = r.min(w * 0.5).min(h * 0.5);
    let k = 0.5522848 * r;
    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(x + w - r, y);
    pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    pb.line_to(x + w, y + h - r);
    pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    pb.line_to(x + r, y + h);
    pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();
    pb.finish()
}

fn create_shm_fd(size: usize) -> Option<OwnedFd> {
    let name = CString::new("sequoia-snap-shm").ok()?;
    let fd = unsafe { memfd_create(name.as_ptr(), MFD_CLOEXEC) };
    if fd < 0 {
        return None;
    }
    if unsafe { ftruncate(fd, size as libc::off_t) } != 0 {
        unsafe { libc::close(fd) };
        return None;
    }
    Some(unsafe { OwnedFd::from_raw_fd(fd) })
}

// ---------- Wayland Dispatch Implementations ----------
impl Dispatch<wl_registry::WlRegistry, ()> for App {
    fn event(
        state: &mut Self,
        reg: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_registry::Event::Global { name, interface, version } => match interface.as_str() {
                "wl_compositor" => {
                    state.compositor = Some(reg.bind(name, version.min(6), qh, ()));
                }
                "wl_shm" => {
                    state.shm = Some(reg.bind(name, version.min(1), qh, ()));
                }
                "wl_output" => {
                    state.outputs.push(Output {
                        name,
                        output: reg.bind(name, version.min(3), qh, ()),
                        xdg: None,
                        pos: None,
                        size: None,
                        scale: None,
                    });
                    state.track_outputs(qh);
                }
                "zxdg_output_manager_v1" => {
                    state.xdg_mgr = Some(reg.bind(name, version.min(3), qh, ()));
                    state.track_outputs(qh);
                }
                "zwlr_layer_shell_v1" => {
                    state.layer_shell = Some(reg.bind(name, version.min(4), qh, ()));
                }
                "wp_viewporter" => {
                    state.viewporter = Some(reg.bind(name, version.min(1), qh, ()));
                }
                "wp_fractional_scale_manager_v1" => {
                    state.frac_mgr = Some(reg.bind(name, version.min(1), qh, ()));
                }
                _ => {}
            },
            wl_registry::Event::GlobalRemove { name } => {
                if state.overlay.as_ref().is_some_and(|ov| ov.output == Some(name)) {
                    state.overlay = None;
                }
                // Still dragging: place the preview again on what is left.
                state.layout_changed = true;
                state.outputs.retain(|o| {
                    if o.name == name {
                        if let Some(x) = &o.xdg {
                            x.destroy();
                        }
                        if o.output.version() >= 3 {
                            o.output.release();
                        }
                    }
                    o.name != name
                });
            }
            _ => {}
        }
    }
}

impl Dispatch<zxdg_output_v1::ZxdgOutputV1, u32> for App {
    fn event(
        state: &mut Self,
        _: &zxdg_output_v1::ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        name: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(o) = state.outputs.iter_mut().find(|o| o.name == *name) else { return };
        let before = o.rect();
        match event {
            zxdg_output_v1::Event::LogicalPosition { x, y } => o.pos = Some((x, y)),
            zxdg_output_v1::Event::LogicalSize { width, height } => o.size = Some((width, height)),
            _ => {}
        }
        // The events of one change arrive together and are handled before the next sync.
        state.layout_changed |= o.rect() != before;
    }
}

impl Dispatch<zwlr_layer_surface_v1::ZwlrLayerSurfaceV1, ()> for App {
    fn event(
        state: &mut Self,
        ls: &zwlr_layer_surface_v1::ZwlrLayerSurfaceV1,
        event: zwlr_layer_surface_v1::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_layer_surface_v1::Event::Configure { serial, width, height } => {
                if state.overlay.as_ref().map(|ov| &ov.layer_surface) != Some(ls) {
                    return;
                }
                ls.ack_configure(serial);
                if let Some(ref mut ov) = state.overlay {
                    let first_configure = !ov.configured;
                    if width > 0 {
                        ov.width = width as i32;
                    }
                    if height > 0 {
                        ov.height = height as i32;
                    }
                    ov.configured = true;
                    if first_configure {
                        ov.phase = AnimPhase::Revealing { started: Instant::now() };
                    }
                }
                state.redraw(qh);
            }
            // Ignore a late close for a surface that was replaced meanwhile.
            zwlr_layer_surface_v1::Event::Closed
                if state.overlay.as_ref().is_some_and(|ov| &ov.layer_surface == ls) =>
            {
                state.overlay = None;
            }
            _ => {}
        }
    }
}

impl Dispatch<wp_fractional_scale_v1::WpFractionalScaleV1, ()> for App {
    fn event(
        state: &mut Self,
        _: &wp_fractional_scale_v1::WpFractionalScaleV1,
        event: wp_fractional_scale_v1::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wp_fractional_scale_v1::Event::PreferredScale { scale } = event {
            let new_scale = (scale as f32 / 120.0).clamp(1.0, 3.0);
            let shown_on = state.overlay.as_ref().and_then(|ov| ov.output);
            if let Some(o) = state.outputs.iter_mut().find(|o| Some(o.name) == shown_on) {
                o.scale = Some(new_scale);
            }
            if (new_scale - state.surface_scale).abs() > 0.001 {
                state.surface_scale = new_scale;
                if state.overlay.as_ref().map(|o| o.configured).unwrap_or(false) {
                    state.redraw(qh);
                }
            }
        }
    }
}

wayland_client::delegate_noop!(App: ignore wl_output::WlOutput);
wayland_client::delegate_noop!(App: ignore zxdg_output_manager_v1::ZxdgOutputManagerV1);
wayland_client::delegate_noop!(App: ignore wl_compositor::WlCompositor);
wayland_client::delegate_noop!(App: ignore wl_surface::WlSurface);
wayland_client::delegate_noop!(App: ignore wl_region::WlRegion);
wayland_client::delegate_noop!(App: ignore wl_shm::WlShm);
wayland_client::delegate_noop!(App: ignore wl_shm_pool::WlShmPool);
wayland_client::delegate_noop!(App: ignore wl_buffer::WlBuffer);
wayland_client::delegate_noop!(App: ignore zwlr_layer_shell_v1::ZwlrLayerShellV1);
wayland_client::delegate_noop!(App: ignore wp_viewporter::WpViewporter);
wayland_client::delegate_noop!(App: ignore wp_viewport::WpViewport);
wayland_client::delegate_noop!(App: ignore wp_fractional_scale_manager_v1::WpFractionalScaleManagerV1);

fn acquire_lock(path: &Path) -> Option<fs::File> {
    let f = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(path)
        .ok()?;
    let rc = unsafe { flock(f.as_raw_fd(), LOCK_EX | LOCK_NB) };
    if rc == 0 { Some(f) } else { None }
}

fn main() {
    close_inherited_fds();
    let rt = runtime_dir();
    let Some(_lock) = acquire_lock(&rt.join("sequoia-snap-overlay.lock")) else {
        return;
    };

    let fail = |what: &str, e: &dyn std::fmt::Display| -> ! {
        eprintln!("sequoia-snap-rs: {what}: {e}");
        std::process::exit(1)
    };
    let watch = StateWatch::new(state_file())
        .unwrap_or_else(|e| fail("cannot watch the preview state", &e));
    let conn = Connection::connect_to_env().unwrap_or_else(|e| fail("cannot connect to Wayland", &e));
    let mut event_queue = conn.new_event_queue::<App>();
    let qh = event_queue.handle();

    // Always start hidden: a "visible" left in the file by a crash belongs to a
    // drag that is long over.
    let mut app = App {
        outputs: Vec::new(),
        xdg_mgr: None,
        compositor: None,
        shm: None,
        layer_shell: None,
        viewporter: None,
        frac_mgr: None,
        overlay: None,
        surface_scale: 1.2,
        desired: SnapState::default(),
        applied: SnapState::default(),
        layout_changed: false,
        next_frame: Instant::now(),
    };

    conn.display().get_registry(&qh, ());
    // Second roundtrip: the outputs bound in the first one report their geometry.
    for _ in 0..2 {
        if let Err(e) = event_queue.roundtrip(&mut app) {
            fail("Wayland setup failed", &e);
        }
    }
    if app.compositor.is_none() || app.shm.is_none() || app.layer_shell.is_none() {
        fail("unsupported compositor", &"wl_compositor, wl_shm or layer-shell missing");
    }

    let wl_fd = conn.as_fd().as_raw_fd();
    loop {
        if let Err(e) = event_queue.dispatch_pending(&mut app) {
            fail("Wayland dispatch failed", &e);
        }
        app.sync_overlay(&qh);
        app.step_animation(&qh);
        let _ = conn.flush();

        let Some(guard) = event_queue.prepare_read() else { continue };

        let timeout_ms = app.poll_timeout_ms();
        let mut pfds = [
            libc::pollfd { fd: wl_fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: watch.fd.as_raw_fd(), events: libc::POLLIN, revents: 0 },
        ];
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 2, timeout_ms) };
        if rc < 0 {
            drop(guard);
            thread::sleep(Duration::from_millis(10));
            continue;
        }
        if (pfds[0].revents & libc::POLLIN) != 0 {
            match guard.read() {
                Ok(_) => {}
                Err(wayland_client::backend::WaylandError::Io(ref e))
                    if e.kind() == std::io::ErrorKind::WouldBlock
                        || e.kind() == std::io::ErrorKind::Interrupted => {}
                // A closed socket reports POLLIN together with POLLHUP.
                Err(e) if is_hangup(&e) => hung_up(),
                Err(e) => fail("Wayland read failed", &e),
            }
        } else if (pfds[0].revents & (libc::POLLHUP | libc::POLLERR)) != 0 {
            hung_up();
        } else {
            drop(guard);
        }
        if pfds[1].revents != 0 {
            match watch.drain() {
                Ok(true) => {
                    if let Some(s) = read_snap_state() {
                        app.desired = s;
                    }
                }
                Ok(false) => {}
                Err(e) => fail("lost the preview state watch", &e),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const fn r(x: i32, y: i32, w: i32, h: i32) -> Rect {
        Rect { x, y, w, h }
    }

    #[test]
    fn parses_what_the_lua_side_writes() {
        let s = parse_snap_state("{\"visible\":true,\"x\":1930,\"y\":45,\"w\":940,\"h\":1000}\n").unwrap();
        assert!(s.visible);
        assert_eq!(s.rect(), r(1930, 45, 940, 1000));
        assert_eq!(parse_snap_state("{\"visible\":false}\n"), Some(SnapState::default()));
        // A truncated or half-written file must not hide the overlay.
        assert_eq!(parse_snap_state(""), None);
        assert_eq!(parse_snap_state("{\"visible\":true,\"x\":19"), None);
    }

    #[test]
    fn sizes_and_positions_are_bounded() {
        let s = SnapState { visible: true, x: -1e300, y: 1e300, w: 1e12, h: -5.0 };
        assert_eq!(s.rect(), r(-1_000_000, 1_000_000, MAX_SIZE, MIN_SIZE));
        let (w, h, scale) = buffer_geometry(MAX_SIZE, MAX_SIZE, 3.0);
        assert_eq!((w, h, scale), (8192, 8192, 1.0));
        assert_eq!(buffer_geometry(100, 50, 1.25), (125, 63, 1.25));
    }

    #[test]
    fn picks_the_monitor_under_the_rect() {
        // Laptop at 0,0, external right of it, another one left of the origin.
        let outs = [Some(r(0, 0, 1600, 900)), Some(r(1600, -180, 1920, 1080)), Some(r(-1280, 0, 1280, 1024))];
        assert_eq!(pick_output(&outs, &r(10, 45, 785, 845)), Some(0));
        assert_eq!(pick_output(&outs, &r(1610, -135, 945, 1025)), Some(1));
        assert_eq!(pick_output(&outs, &r(-1270, 45, 1260, 969)), Some(2));
        // Touching edges belong to the right-hand monitor.
        assert_eq!(pick_output(&outs, &r(1550, 0, 100, 100)), Some(1));
    }

    #[test]
    fn falls_back_to_overlap_then_none() {
        let outs = [None, Some(r(0, 0, 1000, 1000)), Some(r(0, 2000, 1000, 1000))];
        // The centre lies in the gap; more of the rect is on the second monitor.
        assert_eq!(pick_output(&outs, &r(0, 900, 500, 1400)), Some(2));
        assert_eq!(pick_output(&outs, &r(5000, 5000, 100, 100)), None);
        assert_eq!(pick_output(&[None], &r(0, 0, 100, 100)), None);
        assert_eq!(pick_output(&[], &r(0, 0, 100, 100)), None);
    }

    #[test]
    fn a_new_layout_moves_only_a_visible_preview() {
        let shown = SnapState { visible: true, x: 10.0, y: 45.0, w: 700.0, h: 800.0 };
        let hidden = SnapState::default();
        assert!(!needs_sync(&shown, &shown, false));
        assert!(needs_sync(&shown, &shown, true));
        assert!(needs_sync(&hidden, &shown, false) && needs_sync(&shown, &hidden, false));
        assert!(!needs_sync(&hidden, &hidden, true));
    }

    #[test]
    fn look_defaults_survive_bad_config() {
        assert_eq!(parse_look("not json", ""), Look::default());
        assert_eq!(parse_look("{\"appearance\":3}", "{\"accessibility\":[]}"), Look::default());
        assert_eq!(
            parse_look(r#"{"appearance":{"mode":"Light","reduceMotion":true}}"#, "{"),
            Look { light: true, reduce_motion: true }
        );
        // The switch in Settings, also without the other file.
        let on = r#"{"accessibility":{"reduceMotion":true}}"#;
        for config in ["", r#"{"appearance":{"reduceMotion":false}}"#] {
            assert_eq!(parse_look(config, on), Look { light: false, reduce_motion: true });
        }
    }

    #[test]
    fn animation_steps_are_paced_and_hangups_are_clean() {
        let t = Instant::now();
        assert_eq!(ms_until(t + FRAME, t), 16);
        assert_eq!(ms_until(t + Duration::from_micros(200), t), 1);
        assert_eq!(ms_until(t, t + FRAME), 0);
        let io = |k: std::io::ErrorKind| wayland_client::backend::WaylandError::Io(k.into());
        assert!(is_hangup(&io(std::io::ErrorKind::BrokenPipe)));
        assert!(!is_hangup(&io(std::io::ErrorKind::PermissionDenied)));
    }

    #[test]
    fn rounded_rect_handles_tiny_sizes() {
        assert!(rounded_rect(0.0, 0.0, 20.0, 20.0, 12.0).is_some());
        assert!(rounded_rect(0.0, 0.0, 1.0, 1.0, 12.0).is_some());
    }

    #[test]
    fn state_watch_sees_writes_and_survives_replacement() {
        let dir = env::temp_dir().join(format!("snap-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join(STATE_NAME);
        let w = StateWatch::new(file.clone()).unwrap();
        assert_eq!(fs::read_to_string(&file).unwrap(), "{\"visible\":false}\n");
        assert!(!w.drain().unwrap());
        // Unrelated files in the same directory do not wake us.
        fs::write(dir.join("other.json"), "x").unwrap();
        assert!(!w.drain().unwrap());
        fs::write(&file, "{}").unwrap();
        assert!(w.drain().unwrap());
        // Atomic replace, then a write to the new inode.
        fs::write(dir.join("tmp"), "{\"visible\":true}").unwrap();
        fs::rename(dir.join("tmp"), &file).unwrap();
        assert!(w.drain().unwrap());
        assert_eq!(fs::read_to_string(&file).unwrap(), "{\"visible\":true}");
        fs::write(&file, "{}").unwrap();
        assert!(w.drain().unwrap());
        // Deleted: recreated hidden, still watched.
        fs::remove_file(&file).unwrap();
        assert!(w.drain().unwrap());
        fs::write(&file, "{}").unwrap();
        assert!(w.drain().unwrap());
        let _ = fs::remove_dir_all(&dir);
    }
}
