//! sequoia-snap-rs — Native Rust Wayland macOS Sequoia frosted-glass snap overlay + IdleMonitor.
//!
//! Replaces sequoia-snap-overlay.qml (42 MB RSS Quickshell) with a ~2 MB native binary:
//!   - Watches /tmp/sequoia-snap-preview.json via Linux inotify (0% idle CPU)
//!   - Creates click-through wlr-layer-shell surface ONLY while dragging (0 SHM/GPU bytes when idle)
//!   - Renders anti-aliased Sequoia glass rect via SIMD tiny-skia; Hyprland handles backdrop blur
//!   - Implements native Wayland ext-idle-notify-v1 (180s dim, 300s lock, 900s sleep on battery)

use libc::{
    flock, ftruncate, inotify_add_watch, inotify_init1, memfd_create, mmap, munmap,
    IN_CLOEXEC, IN_CLOSE_WRITE, IN_MOVED_TO, IN_NONBLOCK, LOCK_EX, LOCK_NB, MAP_SHARED,
    MFD_CLOEXEC, PROT_READ, PROT_WRITE,
};
use serde::Deserialize;
use std::env;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::os::fd::{AsFd, AsRawFd, BorrowedFd, FromRawFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tiny_skia::{Color, FillRule, Paint, PathBuilder, Pixmap, Stroke, Transform};
use wayland_client::protocol::{
    wl_buffer, wl_compositor, wl_region, wl_registry, wl_seat, wl_shm, wl_shm_pool, wl_surface,
};
use wayland_client::{Connection, Dispatch, QueueHandle};
use wayland_protocols::ext::idle_notify::v1::client::{
    ext_idle_notification_v1, ext_idle_notifier_v1,
};
use wayland_protocols::wp::fractional_scale::v1::client::{
    wp_fractional_scale_manager_v1, wp_fractional_scale_v1,
};
use wayland_protocols::wp::viewporter::client::{wp_viewport, wp_viewporter};
use wayland_protocols_wlr::layer_shell::v1::client::{zwlr_layer_shell_v1, zwlr_layer_surface_v1};

const STATE_FILE: &str = "/tmp/sequoia-snap-preview.json";
const IDLE_ACTION_SCRIPT: &str = "/home/hotpe/.config/quickintosh/hypr/battery-idle-action.sh";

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

fn read_snap_state() -> SnapState {
    fs::read_to_string(STATE_FILE)
        .ok()
        .and_then(|s| serde_json::from_str::<SnapState>(&s).ok())
        .unwrap_or_default()
}

fn read_is_light_mode() -> bool {
    let home = env::var("HOME").unwrap_or_else(|_| "/home/hotpe".into());
    let cfg = PathBuf::from(home).join(".config/quickintosh/shell-config.json");
    fs::read_to_string(cfg)
        .ok()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .and_then(|v| {
            v.get("appearance")
                .and_then(|a| a.get("mode"))
                .and_then(|m| m.as_str())
                .map(|m| m.eq_ignore_ascii_case("light"))
        })
        .unwrap_or(false)
}

fn close_inherited_fds() {
    unsafe {
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
}

fn run_idle_action(arg: &str) {
    if let Ok(mut child) = Command::new(IDLE_ACTION_SCRIPT)
        .arg(arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        thread::spawn(move || {
            let _ = child.wait();
        });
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
    x: i32,
    y: i32,
    light_mode: bool,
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

struct App {
    compositor: Option<wl_compositor::WlCompositor>,
    shm: Option<wl_shm::WlShm>,
    layer_shell: Option<zwlr_layer_shell_v1::ZwlrLayerShellV1>,
    viewporter: Option<wp_viewporter::WpViewporter>,
    frac_mgr: Option<wp_fractional_scale_manager_v1::WpFractionalScaleManagerV1>,
    seat: Option<wl_seat::WlSeat>,
    idle_notifier: Option<ext_idle_notifier_v1::ExtIdleNotifierV1>,
    idle_registered: bool,
    _idle_notifs: Vec<ext_idle_notification_v1::ExtIdleNotificationV1>,
    overlay: Option<ActiveOverlay>,
    surface_scale: f32,
    desired: Arc<Mutex<SnapState>>,
    applied: SnapState,
}

impl App {
    fn maybe_setup_idle(&mut self, qh: &QueueHandle<Self>) {
        if self.idle_registered {
            return;
        }
        let (Some(notifier), Some(seat)) = (&self.idle_notifier, &self.seat) else {
            return;
        };
        // 180s dim, 300s lock, 900s sleep (exact macOS battery-only idle profile)
        let n1 = notifier.get_idle_notification(180_000, seat, qh, 180u32);
        let n2 = notifier.get_idle_notification(300_000, seat, qh, 300u32);
        let n3 = notifier.get_idle_notification(900_000, seat, qh, 900u32);
        self._idle_notifs = vec![n1, n2, n3];
        self.idle_registered = true;
    }

    fn sync_overlay(&mut self, qh: &QueueHandle<Self>) {
        let target = self.desired.lock().unwrap().clone();
        if target == self.applied {
            return;
        }
        self.applied = target.clone();

        if !target.visible {
            let mut destroy_now = false;
            let mut start_fade = false;
            if let Some(ref mut ov) = self.overlay {
                if !matches!(ov.phase, AnimPhase::FadingOut { .. }) {
                    let alpha = ov.current_alpha();
                    if !ov.configured || alpha <= 0.01 {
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

        // Sync Light/Dark mode from shell-config.json only when showing an overlay (0 idle cost)
        let light_mode = read_is_light_mode();
        let x = target.x.round() as i32;
        let y = target.y.round() as i32;
        let w = (target.w.round() as i32).max(80);
        let h = (target.h.round() as i32).max(80);

        if let Some(ref mut ov) = self.overlay {
            let zone_changed = ov.x != x || ov.y != y || ov.width != w || ov.height != h;
            let was_fading = matches!(ov.phase, AnimPhase::FadingOut { .. });
            let mode_changed = ov.light_mode != light_mode;
            ov.light_mode = light_mode;
            ov.x = x;
            ov.y = y;
            ov.width = w;
            ov.height = h;
            ov.layer_surface.set_margin(y, 0, 0, x);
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

        let (Some(comp), Some(ls)) = (&self.compositor, &self.layer_shell) else {
            return;
        };
        let surface = comp.create_surface(qh, ());
        let empty_region = comp.create_region(qh, ());
        surface.set_input_region(Some(&empty_region));

        let layer_surface = ls.get_layer_surface(
            &surface,
            None,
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
        layer_surface.set_margin(y, 0, 0, x);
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
            light_mode,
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
        if self.is_animating() {
            self.redraw(qh);
        }
    }

    fn redraw(&mut self, qh: &QueueHandle<Self>) {
        let Some(shm) = &self.shm else { return };
        let (alpha, inset, fade_finished) = {
            let Some(ref mut ov) = self.overlay else { return };
            if ov.width <= 0 || ov.height <= 0 {
                return;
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
        let phys_w = ((log_w as f32) * scale).round().max(1.0) as u32;
        let phys_h = ((log_h as f32) * scale).round().max(1.0) as u32;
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

        if ov.light_mode {
            // Light mode: frosted white fill, dark outer contrast hairline, crisp white inner specular rim
            if let Some(fill_path) = rounded_rect(x0, y0, rw, rh, 12.0) {
                let mut fill = Paint::default();
                fill.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.36 * alpha).unwrap());
                fill.anti_alias = true;
                pixmap.fill_path(&fill_path, &fill, FillRule::Winding, tr, None);

                let mut outer = Paint::default();
                outer.set_color(Color::from_rgba(0.0, 0.0, 0.0, 0.18 * alpha).unwrap());
                outer.anti_alias = true;
                let mut stroke = Stroke::default();
                stroke.width = 1.0;
                pixmap.stroke_path(&fill_path, &outer, &stroke, tr, None);
            }
            if let Some(inner_path) =
                rounded_rect(x0 + 1.25, y0 + 1.25, (rw - 2.5).max(16.0), (rh - 2.5).max(16.0), 10.75)
            {
                let mut inner = Paint::default();
                inner.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.80 * alpha).unwrap());
                inner.anti_alias = true;
                let mut stroke = Stroke::default();
                stroke.width = 1.5;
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
                let mut stroke = Stroke::default();
                stroke.width = 1.5;
                pixmap.stroke_path(&fill_path, &outer, &stroke, tr, None);
            }
            if let Some(inner_path) =
                rounded_rect(x0 + 1.5, y0 + 1.5, (rw - 3.0).max(16.0), (rh - 3.0).max(16.0), 10.5)
            {
                let mut inner = Paint::default();
                inner.set_color(Color::from_rgba(1.0, 1.0, 1.0, 0.24 * alpha).unwrap());
                inner.anti_alias = true;
                let mut stroke = Stroke::default();
                stroke.width = 1.0;
                pixmap.stroke_path(&inner_path, &inner, &stroke, tr, None);
            }
        }

        // Convert tiny-skia premultiplied RGBA -> Wayland premultiplied ARGB8888 (little-endian BGRA)
        let byte_len = (phys_w * phys_h * 4) as usize;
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
            let dst = std::slice::from_raw_parts_mut(ptr as *mut u8, byte_len);
            let src = pixmap.data();
            for (d, s) in dst.chunks_exact_mut(4).zip(src.chunks_exact(4)) {
                d[0] = s[2]; // B
                d[1] = s[1]; // G
                d[2] = s[0]; // R
                d[3] = s[3]; // A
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
        if let Some(old) = ov.buffer.replace(buffer) {
            old.destroy();
        }
        ov.surface.attach(ov.buffer.as_ref(), 0, 0);
        ov.surface.damage_buffer(0, 0, phys_w as i32, phys_h as i32);
        ov.surface.commit();
        ov.needs_redraw = false;
    }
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
        if let wl_registry::Event::Global { name, interface, version } = event {
            match interface.as_str() {
                "wl_compositor" => {
                    state.compositor = Some(reg.bind(name, version.min(6), qh, ()));
                }
                "wl_shm" => {
                    state.shm = Some(reg.bind(name, version.min(1), qh, ()));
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
                "wl_seat" => {
                    if state.seat.is_none() {
                        state.seat = Some(reg.bind(name, version.min(7), qh, ()));
                        state.maybe_setup_idle(qh);
                    }
                }
                "ext_idle_notifier_v1" => {
                    state.idle_notifier = Some(reg.bind(name, version.min(1), qh, ()));
                    state.maybe_setup_idle(qh);
                }
                _ => {}
            }
        }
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
            zwlr_layer_surface_v1::Event::Closed => {
                state.overlay = None;
            }
            _ => {}
        }
    }
}

impl Dispatch<ext_idle_notification_v1::ExtIdleNotificationV1, u32> for App {
    fn event(
        _: &mut Self,
        _: &ext_idle_notification_v1::ExtIdleNotificationV1,
        event: ext_idle_notification_v1::Event,
        timeout_sec: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_idle_notification_v1::Event::Idled => match *timeout_sec {
                180 => run_idle_action("dim"),
                300 => run_idle_action("lock"),
                900 => run_idle_action("sleep"),
                _ => {}
            },
            ext_idle_notification_v1::Event::Resumed => match *timeout_sec {
                180 => run_idle_action("undim"),
                300 => run_idle_action("wake"),
                _ => {}
            },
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
            if (new_scale - state.surface_scale).abs() > 0.001 {
                state.surface_scale = new_scale;
                if state.overlay.as_ref().map(|o| o.configured).unwrap_or(false) {
                    state.redraw(qh);
                }
            }
        }
    }
}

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
wayland_client::delegate_noop!(App: ignore wl_seat::WlSeat);
wayland_client::delegate_noop!(App: ignore ext_idle_notifier_v1::ExtIdleNotifierV1);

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
    let rt = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    let Some(_lock) = acquire_lock(&PathBuf::from(&rt).join("sequoia-snap-overlay.lock")) else {
        return;
    };

    if !Path::new(STATE_FILE).exists() {
        let _ = fs::write(STATE_FILE, "{\"visible\":false}\n");
    }

    let conn = Connection::connect_to_env().expect("Cannot connect to Wayland display");
    let display = conn.display();
    let mut event_queue = conn.new_event_queue::<App>();
    let qh = event_queue.handle();

    let desired = Arc::new(Mutex::new(read_snap_state()));
    let mut app = App {
        compositor: None,
        shm: None,
        layer_shell: None,
        viewporter: None,
        frac_mgr: None,
        seat: None,
        idle_notifier: None,
        idle_registered: false,
        _idle_notifs: Vec::new(),
        overlay: None,
        surface_scale: 1.2,
        desired: Arc::clone(&desired),
        applied: SnapState::default(),
    };

    display.get_registry(&qh, ());
    let _ = event_queue.roundtrip(&mut app);
    let _ = event_queue.roundtrip(&mut app);
    app.sync_overlay(&qh);
    let _ = conn.flush();

    // Kernel inotify watching /tmp strictly for IN_CLOSE_WRITE | IN_MOVED_TO (never fires on reads!)
    let inot_fd = unsafe { inotify_init1(IN_NONBLOCK | IN_CLOEXEC) };
    let tmp_c = CString::new("/tmp").unwrap();
    unsafe { inotify_add_watch(inot_fd, tmp_c.as_ptr(), IN_CLOSE_WRITE | IN_MOVED_TO) };

    let wl_fd = conn.as_fd().as_raw_fd();
    let mut inot_buf = [0u8; 4096];
    loop {
        let _ = event_queue.dispatch_pending(&mut app);
        app.sync_overlay(&qh);
        app.step_animation(&qh);
        let _ = conn.flush();

        let guard = match event_queue.prepare_read() {
            Some(g) => g,
            None => continue,
        };

        let timeout_ms: i32 = if app.is_animating() { 16 } else { -1 };
        let mut pfds = [
            libc::pollfd { fd: wl_fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: inot_fd, events: libc::POLLIN, revents: 0 },
        ];
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 2, timeout_ms) };
        if rc < 0 {
            drop(guard);
            thread::sleep(Duration::from_millis(10));
            continue;
        }
        if (pfds[0].revents & libc::POLLIN) != 0 {
            let _ = guard.read();
        } else {
            drop(guard);
        }
        if (pfds[1].revents & libc::POLLIN) != 0 {
            let mut matched = false;
            loop {
                let n = unsafe {
                    libc::read(inot_fd, inot_buf.as_mut_ptr() as *mut libc::c_void, inot_buf.len())
                };
                if n <= 0 {
                    break;
                }
                let mut off = 0usize;
                let hdr_sz = std::mem::size_of::<libc::inotify_event>();
                while off + hdr_sz <= n as usize {
                    let ev = unsafe { &*(inot_buf.as_ptr().add(off) as *const libc::inotify_event) };
                    let name_len = ev.len as usize;
                    if name_len > 0 && off + hdr_sz + name_len <= n as usize {
                        let raw = &inot_buf[off + hdr_sz..off + hdr_sz + name_len];
                        let nul = raw.iter().position(|&b| b == 0).unwrap_or(raw.len());
                        if &raw[..nul] == b"sequoia-snap-preview.json" {
                            matched = true;
                        }
                    }
                    off += hdr_sz + name_len;
                }
            }
            if matched {
                *desired.lock().unwrap() = read_snap_state();
            }
        }
    }
}
