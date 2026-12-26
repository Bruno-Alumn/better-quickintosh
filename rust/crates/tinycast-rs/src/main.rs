//! tinycast-rs — Ultra-fast, native Rust Wayland frosted-glass command palette for Linux.
//!
//! Replaces both Tinycast.qml (229 MB Quickshell) + engine.py (31 MB Python) with ONE
//! single ~5 MB idle native binary:
//!   - Destroys its Wayland surface & SHM buffer when closed (0 GPU/SHM RAM while idle!)
//!   - Opens in <4 ms via inotify watch on $XDG_RUNTIME_DIR/quickintosh-ipc/tinycast-cmd.json
//!   - Full xkbcommon keyboard support (Spanish es layout, Cmd+K, Tab, Up/Down, Paste, Notes)
//!   - Native Hyprland frosted glass backdrop blur via `quickintosh-tinycast` layer rule

mod apps;
mod engine;
mod icons;
mod rank;
mod render;

use engine::{
    QR_CUT,
    copy_to_clipboard, file_search_query, read_clipboard, run_background_job, run_byok_ai,
    search_files, Engine, ExecOutcome, RowItem,
};
use icons::IconCache;
use libc::{
    flock, ftruncate, inotify_add_watch, inotify_init1, memfd_create, mmap, munmap,
    IN_CLOEXEC, IN_CLOSE_WRITE, IN_MOVED_TO, IN_NONBLOCK, LOCK_EX, LOCK_NB, MAP_SHARED,
    MFD_CLOEXEC, PROT_READ, PROT_WRITE,
};
use render::{render_palette, ClickTarget, FontPack, ThemePalette, UiState, AI_CHIPS, CARD_H, CARD_W};
use serde::Deserialize;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::os::fd::{AsFd, AsRawFd, BorrowedFd, FromRawFd, OwnedFd};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use wayland_client::protocol::{
    wl_buffer, wl_compositor, wl_keyboard, wl_output, wl_pointer, wl_registry, wl_seat, wl_shm,
    wl_shm_pool, wl_surface,
};
use wayland_client::{Connection, Dispatch, Proxy, QueueHandle, WEnum};
use wayland_protocols::wp::cursor_shape::v1::client::{
    wp_cursor_shape_device_v1, wp_cursor_shape_manager_v1,
};
use wayland_protocols::wp::fractional_scale::v1::client::{
    wp_fractional_scale_manager_v1, wp_fractional_scale_v1,
};
use wayland_protocols::wp::viewporter::client::{wp_viewport, wp_viewporter};
use wayland_protocols_wlr::layer_shell::v1::client::{zwlr_layer_shell_v1, zwlr_layer_surface_v1};
use xkbcommon::xkb;
use xkbcommon::xkb::compose;

const CMD_FILENAME: &str = "tinycast-cmd.json";

fn ipc_dir() -> PathBuf {
    engine::runtime_dir().join("quickintosh-ipc")
}

fn setup_ipc_dir() -> (PathBuf, PathBuf) {
    let dir = ipc_dir();
    let _ = fs::create_dir_all(&dir);
    let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
    let cmd_path = dir.join(CMD_FILENAME);
    if !cmd_path.exists() {
        let _ = fs::write(&cmd_path, "{\"seq\":0,\"action\":\"close\"}\n");
    }
    (dir, cmd_path)
}

#[derive(Debug, Clone, Deserialize, Default)]
struct CmdPayload {
    #[serde(default)]
    seq: u64,
    #[serde(default)]
    action: String,
    #[serde(default)]
    mode: String,
}

fn read_cmd_file(path: &Path) -> Option<CmdPayload> {
    fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str::<CmdPayload>(&s).ok())
}

struct ActiveWindow {
    surface: wl_surface::WlSurface,
    layer_surface: zwlr_layer_surface_v1::ZwlrLayerSurfaceV1,
    viewport: Option<wp_viewport::WpViewport>,
    frac_scale: Option<wp_fractional_scale_v1::WpFractionalScaleV1>,
    buffer: Option<wl_buffer::WlBuffer>,
    configured: bool,
}

impl Drop for ActiveWindow {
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
        self.surface.destroy();
    }
}

/// Longest text accepted by the search field and by the notes.
const MAX_QUERY: usize = 4096;
const MAX_NOTES: usize = 256 * 1024;

/// Does holding this key down repeat it? Only for editing and moving around:
/// a held Return would quit one process after another in Force Quit, and a held
/// shortcut would toggle menus back and forth.
fn key_may_repeat(
    sym: xkb::Keysym,
    super_down: bool,
    ctrl_down: bool,
    alt_down: bool,
    notes: bool,
    prints: bool,
) -> bool {
    use xkb::Keysym as K;
    match sym {
        K::Return | K::KP_Enter => notes && !super_down && !ctrl_down,
        K::Escape | K::Tab => false,
        // Option+Delete is a chord that Hyprland forwards and repeats itself; a second
        // repeat from here would take two words at a time.
        K::BackSpace => !super_down && !ctrl_down && !alt_down,
        K::Up | K::Down | K::Left | K::Right | K::Prior | K::Next => true,
        K::n | K::N | K::p | K::P if ctrl_down => !super_down,
        _ => prints && !super_down && !ctrl_down,
    }
}

/// Modifier state as one `modifiers` event of the compositor gives it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Mods {
    depressed: u32,
    latched: u32,
    locked: u32,
    group: u32,
}

/// Undoes the wrong "no modifiers" that ends a chord forwarded by Hyprland.
///
/// `hl.dsp.send_shortcut` delivers Cmd+V as three events in a row: the modifiers of the
/// chord, the key, and then no modifiers at all, with Caps Lock, Num Lock and the layout
/// cleared as well. Cmd is usually still down at that point, and Hyprland says nothing
/// more until a modifier key really changes, so the next key would count as typed text.
/// The state from before such a burst is put back when the burst ends.
///
/// A real change of the modifiers never looks like a burst: Hyprland sends the modifier
/// key itself right before it.
#[derive(Default)]
struct ModTracker {
    current: Mods,
    /// State before the last `modifiers` event, if that event may have opened a burst.
    before_burst: Option<Mods>,
    /// Ordinary key events since the last `modifiers` event.
    keys: u8,
    /// The next `modifiers` event is the compositor's real state.
    next_is_real: bool,
}

impl ModTracker {
    /// A `modifiers` event arrived. Returns the state that is true from now on.
    fn modifiers(&mut self, new: Mods) -> Mods {
        let real = std::mem::take(&mut self.next_is_real);
        let before = self.before_burst.take();
        let keys = std::mem::take(&mut self.keys);
        // A burst knows no latch, lock or layout, and holds a press, a release or both.
        let bare = new.latched == 0 && new.locked == 0 && new.group == 0;
        match before {
            Some(b) if !real && bare && new.depressed == 0 && (1..=2).contains(&keys) => self.current = b,
            _ => {
                if !real && bare {
                    self.before_burst = Some(self.current);
                }
                self.current = new;
            }
        }
        self.current
    }

    /// A key was pressed or released.
    fn key(&mut self, is_modifier: bool) {
        self.next_is_real = is_modifier;
        if is_modifier {
            self.before_burst = None;
        } else {
            self.keys = self.keys.saturating_add(1);
        }
    }

    /// The keyboard came, went or changed: the next state is sent in full.
    fn resync(&mut self) {
        self.before_burst = None;
        self.keys = 0;
        self.next_is_real = true;
    }
}

/// Is this a modifier key: Shift, Cmd, Caps Lock, AltGr, a layout switch?
fn is_modifier_key(st: &xkb::State, keycode: u32) -> bool {
    st.key_get_one_sym(keycode.into()).is_modifier_key()
        // Whatever it is called, pressing it changes the modifiers or the layout.
        || xkb::State::new(&st.get_keymap()).update_key(keycode.into(), xkb::KeyDirection::Down) != 0
}

/// Remove back to the start of the line (Cmd+Delete); at the start, the line break before it.
fn delete_line(s: &mut String) {
    match s.rfind('\n') {
        Some(i) if i + 1 < s.len() => s.truncate(i + 1),
        _ if s.ends_with('\n') => {
            s.pop();
        }
        _ => s.clear(),
    }
}

/// Remove what looks like the last character: an emoji of several, a letter with its accents.
fn delete_char(s: &mut String) {
    let flag = |c: char| ('\u{1F1E6}'..='\u{1F1FF}').contains(&c);
    while let Some(c) = s.pop() {
        // Accents, keycap, variation selectors, skin tones, tags: they belong to the one before.
        if matches!(c, '\u{300}'..='\u{36F}' | '\u{20D0}'..='\u{20FF}' | '\u{FE00}'..='\u{FE0F}' | '\u{1F3FB}'..='\u{1F3FF}' | '\u{E0020}'..='\u{E007F}') {
            continue;
        }
        if flag(c) && s.chars().rev().take_while(|c| flag(*c)).count() % 2 == 1 {
            s.pop();
        }
        if !s.ends_with('\u{200D}') {
            return;
        }
        s.pop();
    }
}

/// Remove the last word and the blanks after it (Option+Delete).
fn delete_word(s: &mut String) {
    s.truncate(s.trim_end().len());
    let keep = s.char_indices().rev().find(|(_, c)| c.is_whitespace()).map_or(0, |(i, c)| i + c.len_utf8());
    s.truncate(keep);
}

/// Append as much of `add` as fits into `max` bytes.
fn push_capped(s: &mut String, add: &str, max: usize) {
    let mut n = add.len().min(max.saturating_sub(s.len()));
    while !add.is_char_boundary(n) {
        n -= 1;
    }
    s.push_str(&add[..n]);
}

/// Put as much of `add` as fits into `max` bytes at byte `at`, or at the end if the text
/// has become shorter.
fn insert_capped(s: &mut String, at: usize, add: &str, max: usize) {
    let mut at = at.min(s.len());
    while !s.is_char_boundary(at) {
        at -= 1;
    }
    let mut part = String::new();
    push_capped(&mut part, add, max.saturating_sub(s.len()));
    s.insert_str(at, &part);
}

/// The key as a Latin keyboard names it, for shortcuts. Under a Russian or Greek layout the
/// C key gives "с" or "ψ", and Cmd+C must still copy: another layout of the user decides,
/// or else where the key is.
fn shortcut_sym(st: &xkb::State, keycode: u32, sym: xkb::Keysym) -> xkb::Keysym {
    // ASCII, the Latin letters of Western Europe, and Return, arrows, modifiers, media keys.
    if matches!(sym.raw(), 0x20..=0xff | 0xfe00..=0xffff | 0x1000_0000..) {
        return sym;
    }
    let map = st.get_keymap();
    let latin = (0..map.num_layouts_for_key(keycode.into()))
        .filter_map(|l| map.key_get_syms_by_level(keycode.into(), l, 0).first().copied())
        .find(|s| (0x21..=0x7e).contains(&s.raw()));
    let by_place = || {
        let rows = [(24, "qwertyuiop"), (38, "asdfghjkl"), (52, "zxcvbnm")];
        rows.iter().find_map(|(first, keys)| {
            let i = keycode.checked_sub(*first)? as usize;
            keys.as_bytes().get(i).map(|b| xkb::Keysym::new(*b as u32))
        })
    };
    latin.or_else(by_place).unwrap_or(sym)
}

/// Which row Cmd and this key run. The digits of a French or Czech keyboard need Shift, so
/// without it the place of the key counts.
fn quick_row(sym: xkb::Keysym, keycode: u32, other_mods: bool) -> Option<usize> {
    match sym.raw() {
        s @ 0x31..=0x39 => Some((s - 0x31) as usize),
        0x30 => None,
        _ if !other_mods => keycode.checked_sub(10).filter(|i| *i < 9).map(|i| i as usize),
        _ => None,
    }
}

/// A Cmd+V that waits for the clipboard.
struct PendingPaste {
    seq: u64,
    /// Where the text goes: what is typed meanwhile comes after it.
    at: usize,
    times: usize,
    /// Enter was pressed after it.
    enter: bool,
}

/// Dead keys and Compose sequences (´ + a = á) for the user's language.
fn new_compose_state(ctx: &xkb::Context) -> Option<compose::State> {
    let locale = ["LC_ALL", "LC_CTYPE", "LANG"]
        .iter()
        .find_map(|v| std::env::var(v).ok().filter(|s| !s.is_empty()))
        .filter(|l| l != "C" && l != "POSIX")
        .unwrap_or_else(|| "en_US.UTF-8".into());
    [locale.as_str(), "en_US.UTF-8"].iter().find_map(|l| {
        compose::Table::new_from_locale(ctx, l.as_ref(), compose::COMPILE_NO_FLAGS)
            .ok()
            .map(|t| compose::State::new(&t, compose::STATE_NO_FLAGS))
    })
}

/// Result of a worker thread with the number of the request it answers.
type Slot<T> = Arc<Mutex<Option<(u64, T)>>>;

/// Hand a result to the UI thread. Workers may finish out of order: an older
/// result must not push out a newer one that was not picked up yet.
fn store_newest<T>(slot: &Mutex<Option<(u64, T)>>, seq: u64, value: T) {
    let mut g = slot.lock().unwrap();
    if g.as_ref().is_none_or(|(s, _)| *s <= seq) {
        *g = Some((seq, value));
    }
}

/// Wake the event loop from a worker thread.
fn wake_ui(fd: i32) {
    unsafe { libc::write(fd, b"x".as_ptr().cast(), 1) };
}

/// The compositor closed the connection: the session is over, not an error.
fn is_hangup(e: &wayland_client::backend::WaylandError) -> bool {
    use std::io::ErrorKind::{BrokenPipe, ConnectionReset};
    matches!(e, wayland_client::backend::WaylandError::Io(io)
        if matches!(io.kind(), BrokenPipe | ConnectionReset))
}

/// A second click this soon belongs to a double-click.
const DOUBLE_CLICK: Duration = Duration::from_millis(400);
/// Enter does nothing for this long after the selected process went away.
const SELECTION_LOST: Duration = Duration::from_millis(1500);

/// Shortest time between two pictures of an animation. The answers of the compositor to
/// one picture wake the event loop, which must not draw the next one right away.
const FRAME: Duration = Duration::from_millis(15);

const ROW_H: f32 = 44.0;
const SECTION_H: f32 = 26.0;

/// Top of row `idx` in the list and the height of the whole list.
fn list_layout(rows: &[RowItem], idx: usize) -> (f32, f32) {
    let (mut y, mut top) = (0.0, 0.0);
    for (i, row) in rows.iter().enumerate() {
        if !row.section.is_empty() && (i == 0 || rows[i - 1].section != row.section) {
            y += SECTION_H;
        }
        if i == idx {
            top = y;
        }
        y += ROW_H;
    }
    (top, y)
}

struct AiReply {
    seq: u64,
    provider: String,
    answer: String,
}

struct App {
    compositor: Option<wl_compositor::WlCompositor>,
    shm: Option<wl_shm::WlShm>,
    layer_shell: Option<zwlr_layer_shell_v1::ZwlrLayerShellV1>,
    viewporter: Option<wp_viewporter::WpViewporter>,
    frac_mgr: Option<wp_fractional_scale_manager_v1::WpFractionalScaleManagerV1>,
    seat: Option<wl_seat::WlSeat>,
    keyboard: Option<wl_keyboard::WlKeyboard>,
    pointer: Option<wl_pointer::WlPointer>,
    cursor_mgr: Option<wp_cursor_shape_manager_v1::WpCursorShapeManagerV1>,
    cursor: Option<wp_cursor_shape_device_v1::WpCursorShapeDeviceV1>,
    xkb_ctx: xkb::Context,
    xkb_state: Option<xkb::State>,
    mods: ModTracker,
    compose: Option<compose::State>,

    win: Option<ActiveWindow>,
    /// Largest output mode, used only if Hyprland can't tell the logical height.
    monitor_h: i32,
    logical_h: Option<i32>,
    surface_scale: f32,
    pointer_x: f32,
    pointer_y: f32,
    // Apple UIScrollView 0.55 rubber-band overscroll & critically-damped spring state
    scroll_raw: f32,
    scroll_vel: f32,
    spring_active: bool,
    last_scroll_at: Option<Instant>,
    last_frame_at: Instant,
    open_anim_started: Option<Instant>,
    last_draw: Instant,

    engine: Engine,
    fonts: FontPack,
    icons: IconCache,
    ui: UiState,
    dirty: bool,
    last_seq: u64,
    toast_until: Option<Instant>,
    notes_dirty_at: Option<Instant>,
    last_timer_tick: Instant,
    last_proc_tick: Instant,

    // Wayland keyboard repeat state
    repeat_rate: i32,
    repeat_delay: i32,
    held_key: Option<u32>,
    repeat_next_at: Option<Instant>,
    /// The key that went down last and has not come up yet.
    down_key: Option<u32>,

    pending_cmd: Arc<Mutex<Option<CmdPayload>>>,
    ai_result: Arc<Mutex<Option<AiReply>>>,
    ai_seq: u64,
    /// The next result list selects its first row (the query just changed).
    follow_top: bool,
    /// An irreversible action waits for a second Enter until this moment.
    confirm: Option<(String, Instant)>,
    tailclip_result: Arc<Mutex<Option<Vec<serde_json::Value>>>>,
    job_result: Slot<ExecOutcome>,
    job_seq: u64,
    paste: Option<PendingPaste>,
    paste_result: Slot<String>,
    paste_seq: u64,
    file_search_result: Slot<Vec<RowItem>>,
    file_search_pending: Option<(Instant, String)>,
    file_search_seq: u64,
    /// Enter was pressed before the file search answered: open its first hit.
    enter_pending: bool,
    /// Last click that ran something.
    last_run_click: Option<Instant>,
    /// The selected process vanished from Force Quit and another took its place.
    selection_lost_until: Option<Instant>,
    pointer_inside: bool,
    /// The notes in memory could not be written to disk.
    notes_unsaved: bool,
    wake_write: i32,
}

impl App {
    fn reset_scroll(&mut self) {
        self.ui.scroll_y = 0.0;
        self.scroll_raw = 0.0;
        self.scroll_vel = 0.0;
        self.spring_active = false;
        self.last_scroll_at = None;
    }

    fn trigger_tailclip_refresh(&self) {
        let port = self.engine.tailclip_port;
        let slot = Arc::clone(&self.tailclip_result);
        let wake = self.wake_write;
        thread::spawn(move || {
            if let Some(items) = Engine::fetch_tailclip_history(port) {
                *slot.lock().unwrap() = Some(items);
                wake_ui(wake);
            }
        });
    }

    /// Save soon. Typing on does not put it off, or a long note would be saved only at its end.
    fn note_changed(&mut self) {
        self.notes_dirty_at.get_or_insert_with(|| Instant::now() + Duration::from_millis(400));
    }

    /// The palette goes away and its message with it: say in a notification that a note is not saved.
    fn flush_notes_and_leave(&mut self) {
        self.flush_notes();
        if self.notes_unsaved {
            engine::notify("Notes could not be saved", "Free some disk space, then open the notes again.");
        }
    }

    /// The program ends, and the text is only in its memory: put it where there is room, and say where.
    fn flush_notes_and_end(&mut self) {
        self.flush_notes();
        if !self.notes_unsaved {
            return;
        }
        match engine::rescue_notes(&self.ui.notes_text) {
            Ok(path) => engine::notify("Notes could not be saved", &format!("Until the next restart they are in {}.", path.display())),
            Err(e) => engine::notify("Notes could not be saved", &format!("The last changes are lost: {e}")),
        }
    }

    fn flush_notes(&mut self) {
        if self.notes_dirty_at.take().is_some() || self.notes_unsaved {
            self.store_notes();
        }
    }

    fn store_notes(&mut self) {
        match self.engine.save_notes(&self.ui.notes_text) {
            Ok(()) => self.notes_unsaved = false,
            Err(e) => {
                eprintln!("tinycast-rs: cannot save the notes: {e}");
                self.notes_unsaved = true;
                self.show_toast("Notes could not be saved".into());
            }
        }
    }

    fn top_margin(&self) -> i32 {
        let h = self
            .logical_h
            .unwrap_or_else(|| (self.monitor_h as f32 / self.surface_scale.max(1.0)).round() as i32);
        ((h - CARD_H as i32) / 2 - 36).max(48)
    }

    /// Nobody waits for the command any more: what it still says must not replace the clipboard.
    fn drop_output(&mut self) {
        if !self.ui.shell_output.is_empty() {
            self.job_seq += 1;
            self.ui.shell_output.clear();
        }
    }

    /// The query changed: search again and select the best match.
    fn query_changed(&mut self) {
        self.drop_output();
        self.ui.qr_title.clear();
        self.ui.qr_payload.clear();
        self.confirm = None;
        self.enter_pending = false;
        self.selection_lost_until = None;
        if self.ui.mode == "ai" {
            self.dirty = true;
            return;
        }
        self.ui.selected = 0;
        self.follow_top = true;
        self.reset_scroll();
        self.refresh_search();
    }

    /// Tab: take the typed text along, so a search can become a question.
    fn toggle_ai(&mut self, qh: &QueueHandle<Self>) {
        let query = std::mem::take(&mut self.ui.query);
        let next = if self.ui.mode == "ai" { "root" } else { "ai" };
        self.open_with_mode(next, qh);
        if !query.is_empty() {
            self.ui.query = query;
            self.query_changed();
        }
    }

    /// Notes, AI answers and command output scroll as text; the rest are lists.
    fn text_view_active(&self) -> bool {
        self.ui.qr_payload.is_empty()
            && (!self.ui.shell_output.is_empty() || matches!(self.ui.mode.as_str(), "ai" | "notes"))
    }

    fn scroll_text(&mut self, delta: f32) {
        self.ui.text_scroll = (self.ui.text_scroll + delta).clamp(0.0, self.ui.text_max_scroll);
        self.ui.text_follow = false;
        self.dirty = true;
    }

    fn open_with_mode(&mut self, mode: &str, qh: &QueueHandle<Self>) {
        self.flush_notes();
        if self.win.is_none() {
            if self.engine.refresh_apps_if_changed() {
                self.icons.clear(); // an update may have changed the pictures
            }
            engine::maybe_refresh_fx_rates_bg();
        }
        // Live Light/Dark mode & highlightColor sync from shell-config.json (0 idle cost)
        self.ui.theme = ThemePalette::load();
        self.ui.mode = if mode.is_empty() { "root".into() } else { mode.into() };
        self.ui.query.clear();
        self.ui.selected = 0;
        self.ui.hovered_row = None;
        self.reset_scroll();
        self.ui.text_scroll = 0.0;
        self.ui.text_follow = self.ui.mode == "notes";
        self.follow_top = true;
        self.confirm = None;
        self.enter_pending = false;
        self.selection_lost_until = None;
        self.ui.actions_open = false;
        self.ui.mode_menu_open = false;
        self.ui.menu_selected = 0;
        self.ui.shell_output.clear();
        self.job_seq += 1; // a still-running job must not write into the reopened palette
        self.paste = None;
        self.file_search_seq += 1;
        self.file_search_pending = None;
        self.ui.qr_title.clear();
        self.ui.qr_payload.clear();

        // Zero-fork Hyprland Unix socket refresh once on palette open
        self.engine.refresh_clients();

        if matches!(self.ui.mode.as_str(), "notes" | "ai") {
            // No list here: Cmd+K and Cmd+C must not act on rows nobody can see.
            self.ui.rows.clear();
            self.ui.calc = None;
            self.ui.calc_focused = false;
        }
        if self.ui.mode == "notes" {
            // Text that could not be saved exists only here: never replace it.
            if !self.notes_unsaved {
                match self.engine.load_notes() {
                    Ok(text) => self.ui.notes_text = text,
                    Err(e) => {
                        // An empty page here would be saved over the notes with the first key.
                        eprintln!("tinycast-rs: cannot read the notes: {e}");
                        self.ui.mode = "root".into();
                        self.refresh_search();
                        self.show_toast("Notes could not be opened".into());
                    }
                }
            }
        } else if self.ui.mode == "clipboard" {
            self.trigger_tailclip_refresh();
            self.refresh_search();
            // These are the cached clips; the newest one arrives in a moment.
            self.follow_top = true;
        } else if self.ui.mode == "kill" {
            self.engine.refresh_processes();
            self.last_proc_tick = Instant::now();
            self.refresh_search();
        } else if self.ui.mode != "ai" {
            self.refresh_search();
        }

        if self.win.is_none() {
            let (Some(comp), Some(ls)) = (&self.compositor, &self.layer_shell) else {
                return;
            };
            let surface = comp.create_surface(qh, ());
            let layer_surface = ls.get_layer_surface(
                &surface,
                None,
                zwlr_layer_shell_v1::Layer::Overlay,
                "quickintosh-tinycast".into(),
                qh,
                (),
            );
            layer_surface.set_anchor(zwlr_layer_surface_v1::Anchor::Top);
            layer_surface.set_exclusive_zone(-1);
            layer_surface.set_keyboard_interactivity(
                zwlr_layer_surface_v1::KeyboardInteractivity::Exclusive,
            );
            // The compositor tells the scale only once something is on screen: without this
            // the first picture on another monitor has the size of the last one.
            let monitor = engine::focused_monitor();
            self.logical_h = monitor.map(|m| m.0);
            if let Some((_, scale)) = monitor {
                self.surface_scale = scale.clamp(1.0, 3.0);
            }
            layer_surface.set_margin(self.top_margin(), 0, 0, 0);
            layer_surface.set_size(CARD_W, CARD_H);

            let viewport = self.viewporter.as_ref().map(|vp| {
                let v = vp.get_viewport(&surface, qh, ());
                v.set_destination(CARD_W as i32, CARD_H as i32);
                v
            });
            let frac_scale = self
                .frac_mgr
                .as_ref()
                .map(|fm| fm.get_fractional_scale(&surface, qh, ()));
            surface.commit();

            self.win = Some(ActiveWindow {
                surface,
                layer_surface,
                viewport,
                frac_scale,
                buffer: None,
                configured: false,
            });
        }
        self.dirty = true;
    }

    fn close_palette(&mut self) {
        self.flush_notes_and_leave();
        // Nothing may keep the closed palette waking up: 0% CPU while hidden.
        self.reset_scroll();
        self.toast_until = None;
        self.ui.toast.clear();
        self.confirm = None;
        self.enter_pending = false;
        self.selection_lost_until = None;
        self.last_run_click = None;
        self.pointer_inside = false;
        self.job_seq += 1; // its output is not wanted any more, nor on the clipboard
        self.paste = None;
        self.ui.hovered_row = None;
        if let Some(c) = &mut self.compose {
            c.reset();
        }
        // Dropping ActiveWindow frees 100% of Wayland SHM + compositor surface memory!
        self.win = None;
        self.open_anim_started = None;
        self.held_key = None;
        self.repeat_next_at = None;
        self.ui.actions_open = false;
        self.ui.mode_menu_open = false;
        self.ui.menu_selected = 0;
        self.ui.shell_output.clear();
        self.file_search_seq += 1;
        self.file_search_pending = None;
        self.ui.qr_title.clear();
        self.ui.qr_payload.clear();
        self.dirty = false;
    }

    fn show_toast(&mut self, msg: String) {
        if msg.is_empty() {
            return;
        }
        self.ui.toast = msg;
        self.toast_until = Some(Instant::now() + Duration::from_secs(2));
        self.dirty = true;
    }

    fn apply_search_rows(&mut self, rows: Vec<RowItem>) {
        // Keep the selection on the same item (e.g. the same PID in Force
        // Quit, whose list re-sorts by CPU every second), not the same index.
        // After typing, though, the best match is the one to select.
        let follow_top = std::mem::take(&mut self.follow_top);
        let prev_id = self.ui.rows.get(self.ui.selected).filter(|_| !follow_top).map(|r| r.id.clone());
        // Someone who scrolled away to look around must not be pulled back by
        // the refresh that runs every second.
        let follow_selection = follow_top || self.selected_in_view();
        self.ui.rows = rows;
        if prev_id.as_ref().is_some_and(|id| {
            id.starts_with("kill:") && !self.ui.rows.iter().any(|r| &r.id == id)
        }) {
            // Another process is about to take the selected place. An Enter or an
            // open menu was meant for the one that is gone.
            self.ui.actions_open = false;
            self.selection_lost_until = Some(Instant::now() + SELECTION_LOST);
        }
        if let Some(idx) = prev_id.and_then(|id| self.ui.rows.iter().position(|r| r.id == id)) {
            self.ui.selected = idx;
        } else if follow_top || self.ui.rows.is_empty() {
            self.ui.selected = 0;
        } else if self.ui.selected >= self.ui.rows.len() {
            self.ui.selected = self.ui.rows.len() - 1;
        }
        if follow_selection {
            self.ensure_selected_visible();
        } else if !self.spring_active && self.last_scroll_at.is_none() {
            self.scroll_raw = self.scroll_raw.clamp(0.0, self.max_scroll_y());
            self.ui.scroll_y = self.scroll_raw;
        }
        self.dirty = true;
    }

    fn selected_in_view(&self) -> bool {
        let (top, _) = list_layout(&self.ui.rows, self.ui.selected);
        top + ROW_H > self.ui.scroll_y && top < self.ui.scroll_y + self.ui.list_view_height()
    }

    /// A file search is still running for what was typed.
    fn waiting_for_files(&self) -> bool {
        self.follow_top && file_search_query(&self.ui.query, &self.ui.mode).is_some()
    }

    fn refresh_search(&mut self) {
        if let Some(fq) = file_search_query(&self.ui.query, &self.ui.mode).map(str::to_string) {
            // Run `fd` off the UI thread with a short debounce so typing never blocks the keyboard grab.
            self.ui.calc_focused = false;
            self.ui.calc = None;
            self.file_search_seq += 1;
            let delay = if fq.is_empty() {
                Duration::from_millis(0)
            } else {
                Duration::from_millis(65)
            };
            self.file_search_pending = Some((Instant::now() + delay, fq));
            // Rows of another kind (apps, commands, processes) don't belong here.
            if !self.ui.rows.iter().any(|r| r.id.starts_with("file:")) {
                self.ui.rows = vec![RowItem {
                    id: "noop:searching".into(),
                    section: "Files".into(),
                    title: "Searching files\u{2026}".into(),
                    subtitle: "Running fd in background".into(),
                    badge: "Search".into(),
                    icon_path: String::new(),
                    glyph: "FILE".into(),
                    running: false,
                    action_label: "".into(),
                }];
                self.ui.selected = 0;
            }
            self.dirty = true;
            return;
        }
        if self.file_search_pending.is_some() {
            self.file_search_seq += 1;
            self.file_search_pending = None;
        }
        let (calc, rows) = self.engine.search(&self.ui.query, &self.ui.mode);
        self.ui.calc_focused = calc.is_some();
        self.ui.calc = calc;
        self.apply_search_rows(rows);
    }

    fn ensure_selected_visible(&mut self) {
        let max_s = self.max_scroll_y();
        let prev_scroll = self.ui.scroll_y;
        if self.ui.scroll_y > max_s {
            self.ui.scroll_y = max_s;
        }
        if self.ui.scroll_y < 0.0 {
            self.ui.scroll_y = 0.0;
        }
        let (y, _) = list_layout(&self.ui.rows, self.ui.selected);
        let vis_h = self.ui.list_view_height();
        if y < self.ui.scroll_y {
            self.ui.scroll_y = (y - SECTION_H).max(0.0);
        } else if y + ROW_H > self.ui.scroll_y + vis_h {
            self.ui.scroll_y = (y + ROW_H - vis_h).clamp(0.0, max_s);
        }
        if (self.ui.scroll_y - prev_scroll).abs() > 0.01 {
            self.scroll_raw = self.ui.scroll_y;
            self.scroll_vel = 0.0;
            self.spring_active = false;
            self.last_scroll_at = None;
        }
    }

    /// Cmd+V. The application that owns the clipboard may take its time to answer, or never
    /// do it, so the text is fetched on another thread.
    fn start_paste(&mut self) {
        if let Some(p) = &mut self.paste {
            p.times = (p.times + 1).min(20);
            return;
        }
        self.paste_seq += 1;
        let at = if self.ui.mode == "notes" { self.ui.notes_text.len() } else { self.ui.query.len() };
        let seq = self.paste_seq;
        self.paste = Some(PendingPaste { seq, at, times: 1, enter: false });
        let slot = Arc::clone(&self.paste_result);
        let wake = self.wake_write;
        thread::spawn(move || {
            store_newest(&slot, seq, read_clipboard());
            wake_ui(wake);
        });
    }

    fn finish_paste(&mut self, seq: u64, clip: &str, qh: &QueueHandle<Self>) {
        // Closed or another view meanwhile: nobody waits for it.
        let Some(p) = self.paste.take_if(|p| p.seq == seq) else { return };
        if !clip.is_empty() {
            if self.ui.mode == "notes" {
                let mut text = String::new();
                for _ in 0..p.times {
                    push_capped(&mut text, clip, MAX_NOTES);
                }
                insert_capped(&mut self.ui.notes_text, p.at, &text, MAX_NOTES);
                self.ui.text_follow = true;
                self.note_changed();
                self.dirty = true;
            } else {
                // Limit first: the clipboard may hold megabytes.
                let mut single = String::new();
                push_capped(&mut single, clip.trim_end_matches(['\r', '\n']), MAX_QUERY);
                let mut text = String::new();
                for _ in 0..p.times {
                    push_capped(&mut text, &single.replace(['\r', '\n', '\t'], " "), MAX_QUERY);
                }
                insert_capped(&mut self.ui.query, p.at, &text, MAX_QUERY);
                self.query_changed();
            }
        }
        if p.enter {
            self.run_selected("", qh);
        }
    }

    /// Draw the palette once, unseen, so that fonts and icons are ready for the first time
    /// it opens.
    fn warm_up(&mut self) {
        if let Some((_, scale)) = engine::focused_monitor() {
            self.surface_scale = scale.clamp(1.0, 3.0);
        }
        self.ui.rows = self.engine.search("", "root").1;
        render_palette(&mut self.ui, &mut self.fonts, &mut self.icons, self.surface_scale);
        self.ui.rows.clear();
        self.ui.hit_zones.clear();
    }

    fn trigger_ai(&mut self, prompt: String, include_clip: bool) {
        if prompt.trim().is_empty() {
            return;
        }
        self.ui.ai_loading = true;
        self.ui.ai_provider = "Thinking\u{2026}".into();
        self.ui.ai_answer.clear();
        self.ui.text_scroll = 0.0;
        self.dirty = true;
        // Only the answer to the latest question is shown.
        self.ai_seq += 1;
        let seq = self.ai_seq;

        let slot = Arc::clone(&self.ai_result);
        let wake = self.wake_write;
        thread::spawn(move || {
            let (provider, answer) = run_byok_ai(&prompt, include_clip);
            *slot.lock().unwrap() = Some(AiReply { seq, provider, answer });
            wake_ui(wake);
        });
    }

    fn run_selected(&mut self, extra: &str, qh: &QueueHandle<Self>) {
        // The row behind a command's output or a QR code is not visible: a second
        // Enter must not run the command again.
        if !self.ui.shell_output.is_empty() || !self.ui.qr_payload.is_empty() {
            return;
        }
        if self.ui.mode == "ai" {
            let p = self.ui.query.clone();
            self.trigger_ai(p, false);
            return;
        }
        if self.ui.mode == "notes" {
            return;
        }
        if self.ui.calc_focused || self.ui.rows.is_empty() {
            if let Some(ref c) = self.ui.calc {
                let (action, raw) = (c.action(), c.raw.clone());
                let out = self.engine.execute(action, &raw);
                if out.close {
                    self.close_palette();
                }
                return;
            }
            if self.ui.rows.is_empty() {
                return;
            }
        }
        if self.waiting_for_files() {
            self.enter_pending = extra.is_empty();
            return;
        }
        let Some(item) = self.ui.rows.get(self.ui.selected).cloned() else {
            return;
        };
        if item.id.starts_with("kill:")
            && self.selection_lost_until.is_some_and(|until| Instant::now() < until)
        {
            return;
        }
        if let Some(question) = engine::confirm_prompt(&item.id) {
            let now = Instant::now();
            let confirmed = self.confirm.take().is_some_and(|(id, until)| id == item.id && now < until);
            if !confirmed {
                self.show_toast(question.into());
                let until = now + Duration::from_secs(4);
                self.toast_until = Some(until);
                self.confirm = Some((item.id, until));
                return;
            }
        }
        if matches!(extra, "" | "mx250") {
            let typed = if self.ui.mode == "root" { self.ui.query.as_str() } else { "" };
            self.engine.remember(typed, &item.id);
        }
        let mut out = self.engine.execute(&item.id, extra);
        if let Some(job) = out.background.take() {
            // Latest job wins: a result from an older one is dropped.
            self.job_seq += 1;
            let seq = self.job_seq;
            let slot = Arc::clone(&self.job_result);
            let wake = self.wake_write;
            thread::spawn(move || {
                let res = run_background_job(job);
                store_newest(&slot, seq, res);
                wake_ui(wake);
            });
        }
        if item.id.starts_with("timer_cancel:") || (item.id.starts_with("win:") && extra == "close_win") {
            self.refresh_search();
        } else if item.id.starts_with("kill:") {
            self.engine.refresh_processes();
            self.last_proc_tick = Instant::now();
            self.refresh_search();
        }
        if let Some(m) = out.switch_mode {
            self.open_with_mode(&m, qh);
            return;
        }
        if let Some((qtitle, qpay)) = out.qr_display {
            self.ui.qr_title = qtitle;
            self.ui.qr_payload = qpay;
            self.dirty = true;
            return;
        }
        if let Some(sh) = out.shell_output {
            self.ui.shell_output = sh;
            self.ui.text_scroll = 0.0;
            self.ui.text_follow = false;
            if let Some(t) = out.toast {
                self.show_toast(t);
            }
            self.dirty = true;
            return;
        }
        if let Some(t) = out.toast {
            self.show_toast(t);
        }
        if out.close {
            self.close_palette();
        }
    }

    fn run_action_menu_item(&mut self, idx: usize, qh: &QueueHandle<Self>) {
        let items = self.ui.active_popup_items();
        let Some(&(_, code)) = items.get(idx) else {
            return;
        };
        self.ui.actions_open = false;
        self.ui.mode_menu_open = false;
        self.ui.menu_selected = 0;
        if let Some(m) = code.strip_prefix("mode:") {
            self.open_with_mode(m, qh);
            return;
        }
        // The menu is about the list, also while the calculator card has the focus.
        if !self.ui.rows.is_empty() {
            self.ui.calc_focused = false;
        }
        self.follow_top = false;
        match code {
            "open" => self.run_selected("", qh),
            "close_win" => self.run_selected("close_win", qh),
            "sigkill" => self.run_selected("sigkill", qh),
            "mx250" => self.run_selected("mx250", qh),
            "copy_path" => self.run_selected("copy_path", qh),
            "tailclip" => self.run_selected("tailclip", qh),
            "favorite" => {
                if let Some(row) = self.ui.rows.get(self.ui.selected).cloned() {
                    let pinned = self.engine.toggle_favorite(&row.id);
                    self.show_toast(if pinned {
                        format!("Pinned {}", row.title)
                    } else {
                        format!("Unpinned {}", row.title)
                    });
                    self.refresh_search();
                }
            }
            "refresh" => {
                self.engine.refresh_apps();
                self.icons.clear();
                self.show_toast(format!("Indexed {} apps", self.engine.apps.len()));
                self.refresh_search();
            }
            _ => {}
        }
    }

    fn handle_click(&mut self, px: f32, py: f32, qh: &QueueHandle<Self>) {
        // Check hit zones from back to front (popups rendered last take priority)
        let target = self
            .ui
            .hit_zones
            .iter()
            .rev()
            .find(|z| z.rect.contains(px, py))
            .map(|z| z.target.clone());

        // A click beside an open menu only closes it.
        let popup_open = self.ui.actions_open || self.ui.mode_menu_open;
        let for_popup = matches!(
            target,
            Some(ClickTarget::ActionMenuItem(_) | ClickTarget::BottomModeMenu | ClickTarget::BottomActionsToggle)
        );
        if popup_open && !for_popup {
            self.ui.actions_open = false;
            self.ui.mode_menu_open = false;
            self.dirty = true;
            return;
        }
        // The second half of a double-click must not confirm "Shut Down", nor hit
        // the row that moved under the pointer.
        if matches!(target, Some(ClickTarget::Row(_) | ClickTarget::BottomPrimaryAction)) {
            let now = Instant::now();
            if self.last_run_click.is_some_and(|t| now.duration_since(t) < DOUBLE_CLICK) {
                return;
            }
            self.last_run_click = Some(now);
        }

        if let Some(t) = target {
            match t {
                ClickTarget::ActionMenuItem(i) => self.run_action_menu_item(i, qh),
                ClickTarget::Row(i) => {
                    self.ui.actions_open = false;
                    self.ui.mode_menu_open = false;
                    self.ui.calc_focused = false;
                    self.ui.selected = i;
                    self.follow_top = false;
                    self.selection_lost_until = None;
                    self.run_selected("", qh);
                }
                ClickTarget::CalcCopy => {
                    if let Some(ref c) = self.ui.calc {
                        let (action, raw) = (c.action(), c.raw.clone());
                        self.engine.execute(action, &raw);
                        self.close_palette();
                    }
                }
                ClickTarget::QuickAiToggle => {
                    self.toggle_ai(qh);
                }
                ClickTarget::ModeBadgeReset => {
                    self.open_with_mode("root", qh);
                }
                ClickTarget::BottomModeMenu => {
                    self.ui.actions_open = false;
                    self.ui.mode_menu_open = !self.ui.mode_menu_open;
                    self.ui.menu_selected = 0;
                    self.dirty = true;
                }
                ClickTarget::BottomPrimaryAction => {
                    self.run_selected("", qh);
                }
                ClickTarget::BottomActionsToggle => {
                    self.ui.mode_menu_open = false;
                    self.ui.actions_open = !self.ui.actions_open;
                    self.ui.menu_selected = 0;
                    self.dirty = true;
                }
                ClickTarget::AiChip(i) => {
                    if let Some(&(_, prompt)) = AI_CHIPS.get(i) {
                        self.trigger_ai(prompt.into(), true);
                    }
                }
                ClickTarget::AiCopyAnswer => {
                    copy_to_clipboard(&self.ui.ai_answer);
                    self.show_toast("Copied AI response".into());
                }
            }
        }
    }

    fn max_scroll_y(&self) -> f32 {
        let (_, content_h) = list_layout(&self.ui.rows, 0);
        (content_h - self.ui.list_view_height()).max(0.0)
    }

    /// Apple UIScrollView / NSScrollView exact 0.55 asymptotic rubber-band clamp
    fn apply_apple_rubber_band(&mut self) {
        let max_s = self.max_scroll_y();
        let dim = 364.0f32;
        let c = 0.55f32;
        if self.scroll_raw < 0.0 {
            let x = -self.scroll_raw;
            let b = (1.0 - 1.0 / (x * c / dim + 1.0)) * dim;
            self.ui.scroll_y = -b;
        } else if self.scroll_raw > max_s {
            let x = self.scroll_raw - max_s;
            let b = (1.0 - 1.0 / (x * c / dim + 1.0)) * dim;
            self.ui.scroll_y = max_s + b;
        } else {
            self.ui.scroll_y = self.scroll_raw;
        }
    }

    /// Critically-damped (zeta = 1.0) Apple spring snap-back back to [0, max_scroll]
    fn step_overscroll_spring(&mut self) {
        let max_s = self.max_scroll_y();
        // Auto-release spring if no wheel event arrived for 95 ms (covers discrete wheels & touchpads)
        if !self.spring_active {
            if let Some(t) = self.last_scroll_at {
                if t.elapsed() >= Duration::from_millis(95)
                    && (self.ui.scroll_y < -0.2 || self.ui.scroll_y > max_s + 0.2)
                {
                    self.spring_active = true;
                    self.last_frame_at = Instant::now();
                } else if t.elapsed() >= Duration::from_millis(95) {
                    // Came to rest inside the list: stop polling.
                    self.last_scroll_at = None;
                    self.scroll_vel = 0.0;
                }
            }
        }
        if !self.spring_active || self.last_frame_at.elapsed() < FRAME {
            return;
        }

        let now = Instant::now();
        let dt = now
            .duration_since(self.last_frame_at)
            .as_secs_f32()
            .clamp(0.001, 0.05);
        self.last_frame_at = now;

        let target = self.ui.scroll_y.clamp(0.0, max_s);
        let disp = self.ui.scroll_y - target;
        // Critically damped spring: omega = 22 rad/s, zeta = 1.0 => k = 484, d = 44
        let omega = 22.0f32;
        let accel = -(omega * omega) * disp - (2.0 * omega) * self.scroll_vel;
        self.scroll_vel += accel * dt;
        self.ui.scroll_y += self.scroll_vel * dt;
        self.scroll_raw = self.ui.scroll_y;

        if (self.ui.scroll_y - target).abs() < 0.35 && self.scroll_vel.abs() < 1.5 {
            self.ui.scroll_y = target;
            self.scroll_raw = target;
            self.scroll_vel = 0.0;
            self.spring_active = false;
            self.last_scroll_at = None;
        }
        self.dirty = true;
    }

    fn process_cmd_and_timers(&mut self, qh: &QueueHandle<Self>) {
        let maybe_cmd = self.pending_cmd.lock().unwrap().take();
        if let Some(cmd) = maybe_cmd {
            if cmd.seq > 0 && cmd.seq != self.last_seq {
                self.last_seq = cmd.seq;
                let mode = if cmd.mode.is_empty() { "root" } else { &cmd.mode };
                match cmd.action.as_str() {
                    "toggle" => {
                        // The shortcut of another view (clipboard, notes) switches to it.
                        if self.win.is_some() && (mode == "root" || self.ui.mode == mode) {
                            self.close_palette();
                        } else {
                            self.open_with_mode(mode, qh);
                        }
                    }
                    "open" => self.open_with_mode(mode, qh),
                    "close" => self.close_palette(),
                    _ => {}
                }
            }
        }
        let maybe_reply = self.ai_result.lock().unwrap().take();
        if let Some(reply) = maybe_reply.filter(|r| r.seq == self.ai_seq) {
            if self.ui.mode == "ai" {
                self.ui.text_scroll = 0.0;
            }
            self.ui.ai_loading = false;
            self.ui.ai_provider = reply.provider;
            self.ui.ai_answer = reply.answer;
            self.dirty = true;
        }
        let maybe_job = self.job_result.lock().unwrap().take();
        if let Some((seq, out)) = maybe_job {
            if seq == self.job_seq && self.win.is_some() {
                if let Some(text) = &out.copy {
                    copy_to_clipboard(text);
                }
                // The user may have closed the output meanwhile; don't reopen it.
                if let Some(sh) = out.shell_output.filter(|_| !self.ui.shell_output.is_empty()) {
                    self.ui.shell_output = sh;
                    self.ui.text_scroll = 0.0;
                }
                if let Some((title, payload)) = out.qr_display {
                    self.ui.qr_title = title;
                    self.ui.qr_payload = payload;
                }
                if let Some(t) = out.toast {
                    self.show_toast(t);
                }
                self.dirty = true;
                if out.close {
                    self.close_palette();
                }
            }
        }
        let pasted = self.paste_result.lock().unwrap().take();
        if let Some((seq, clip)) = pasted {
            self.finish_paste(seq, &clip, qh);
        }
        let maybe_clip = self.tailclip_result.lock().unwrap().take();
        if let Some(items) = maybe_clip {
            self.engine.tailclip_cache = items;
            if self.win.is_some() && self.ui.mode == "clipboard" {
                self.refresh_search();
            }
        }
        if let Some((due, _)) = &self.file_search_pending {
            if Instant::now() >= *due {
                if let Some((_, fq)) = self.file_search_pending.take() {
                    let seq = self.file_search_seq;
                    let slot = Arc::clone(&self.file_search_result);
                    let wake = self.wake_write;
                    thread::spawn(move || {
                        let rows = search_files(&fq, 25);
                        store_newest(&slot, seq, rows);
                        wake_ui(wake);
                    });
                }
            }
        }
        let maybe_files = self.file_search_result.lock().unwrap().take();
        if let Some((seq, rows)) = maybe_files {
            if seq == self.file_search_seq
                && self.win.is_some()
                && file_search_query(&self.ui.query, &self.ui.mode).is_some()
            {
                self.apply_search_rows(rows);
                if std::mem::take(&mut self.enter_pending) {
                    self.run_selected("", qh);
                }
            }
        }
        // Wayland key repeat tick (smooth Backspace / Arrow / character repeat)
        if self.win.is_some() {
            if let (Some(kc), Some(next_at)) = (self.held_key, self.repeat_next_at) {
                let now = Instant::now();
                if now >= next_at {
                    // Pressing Cmd while a key is held must not turn it into a shortcut.
                    // A held Backspace ends at the empty field: leaving the current
                    // view takes a new key press.
                    if self.key_repeats(kc) && !self.erased_all(kc) {
                        self.handle_key(kc, qh);
                    }
                    if self.win.is_some() && self.held_key == Some(kc) && self.key_repeats(kc) && !self.erased_all(kc) {
                        let interval_ms = (1000 / self.repeat_rate.max(1)).max(15) as u64;
                        self.repeat_next_at = Some(now + Duration::from_millis(interval_ms));
                    } else {
                        self.held_key = None;
                        self.repeat_next_at = None;
                    }
                }
            }
        }
        if let Some(until) = self.toast_until {
            if Instant::now() >= until {
                self.toast_until = None;
                self.ui.toast.clear();
                self.dirty = true;
            }
        }
        if let Some(dirty_at) = self.notes_dirty_at {
            if Instant::now() >= dirty_at {
                self.notes_dirty_at = None;
                self.store_notes();
            }
        }
        // Auto-refresh Force Quit process list every 1s while kill mode is open
        if self.win.is_some()
            && self.ui.mode == "kill"
            && self.last_proc_tick.elapsed() >= Duration::from_secs(1)
        {
            self.last_proc_tick = Instant::now();
            self.engine.refresh_processes();
            self.refresh_search();
        }
        // Refresh live ticking Active Timers once per second ONLY while root palette is open
        if self.win.is_some()
            && self.ui.mode == "root"
            && self.ui.query.is_empty()
            && self.last_timer_tick.elapsed() >= Duration::from_secs(1)
            && self.timer_rows_due()
        {
            self.last_timer_tick = Instant::now();
            self.refresh_search();
        }
        if self.open_anim_started.is_some()
            && self.last_draw.elapsed() >= FRAME
            && self.win.as_ref().map(|w| w.configured).unwrap_or(false)
        {
            self.dirty = true;
        }
        self.step_overscroll_spring();
    }

    /// Timers tick, or a row is left of one that has just ended.
    fn timer_rows_due(&self) -> bool {
        engine::has_active_timers() || self.ui.rows.iter().any(|r| r.id.starts_with("timer_cancel:"))
    }

    fn erased_all(&self, keycode: u32) -> bool {
        self.ui.mode != "notes"
            && self.ui.query.is_empty()
            && self
                .xkb_state
                .as_ref()
                .is_some_and(|st| st.key_get_one_sym(keycode.into()) == xkb::Keysym::BackSpace)
    }

    fn target_under_pointer(&self) -> Option<ClickTarget> {
        self.ui
            .hit_zones
            .iter()
            .rev()
            .find(|z| z.rect.contains(self.pointer_x, self.pointer_y))
            .map(|z| z.target.clone())
    }

    /// Highlight the row that a click would run. True when that changed.
    fn update_hover(&mut self) -> bool {
        let popup_open = self.ui.actions_open || self.ui.mode_menu_open;
        let hov = match self.target_under_pointer() {
            Some(ClickTarget::Row(i)) if self.pointer_inside && !popup_open => Some(i),
            _ => None,
        };
        let changed = hov != self.ui.hovered_row;
        self.ui.hovered_row = hov;
        changed
    }

    fn next_poll_timeout_ms(&self) -> i32 {
        let mut best: Option<i32> = None;
        let mut consider = |ms: i32| {
            let clamped = ms.max(1);
            best = Some(match best {
                Some(cur) => cur.min(clamped),
                None => clamped,
            });
        };
        if self.dirty && self.win.as_ref().is_some_and(|w| w.configured) {
            consider(1);
        }
        if self.spring_active
            || (self.open_anim_started.is_some()
                && self.win.as_ref().map(|w| w.configured).unwrap_or(false))
        {
            consider(16);
        }
        if self.win.is_some() {
            if let Some(next_at) = self.repeat_next_at {
                let rem = next_at.saturating_duration_since(Instant::now()).as_millis() as i32;
                consider(rem.clamp(1, 50));
            }
        }
        if self.last_scroll_at.is_some() {
            consider(30);
        }
        if self.toast_until.is_some() || self.notes_dirty_at.is_some() {
            consider(200);
        }
        if self.win.is_some() && self.ui.mode == "kill" {
            let rem = Duration::from_secs(1)
                .saturating_sub(self.last_proc_tick.elapsed())
                .as_millis() as i32;
            consider(rem.clamp(50, 500));
        }
        if self.win.is_some() {
            if let Some((due, _)) = &self.file_search_pending {
                let rem = due.saturating_duration_since(Instant::now()).as_millis() as i32;
                consider(rem.clamp(1, 100));
            }
        }
        if self.win.is_some()
            && self.ui.mode == "root"
            && self.ui.query.is_empty()
            && self.timer_rows_due()
        {
            consider(500);
        }
        best.unwrap_or(-1)
    }

    fn redraw_if_needed(&mut self, qh: &QueueHandle<Self>) {
        if !self.dirty {
            return;
        }
        let Some(shm) = &self.shm else { return };
        let configured = self.win.as_ref().map(|w| w.configured).unwrap_or(false);
        if !configured {
            return;
        }

        self.last_draw = Instant::now();
        // Fast 100ms cubic-out opacity fade-in on palette open (0 idle cost once complete)
        let fade_alpha = if let Some(started) = self.open_anim_started {
            let t = (started.elapsed().as_secs_f32() * 1000.0 / 100.0).clamp(0.0, 1.0);
            if t >= 1.0 {
                self.open_anim_started = None;
                1.0
            } else {
                let eased = 1.0 - (1.0 - t).powi(3);
                0.15 + 0.85 * eased
            }
        } else {
            1.0
        };

        let render_scale = if self.win.as_ref().and_then(|w| w.viewport.as_ref()).is_some() {
            self.surface_scale.clamp(1.0, 3.0)
        } else {
            1.0
        };
        let pix = render_palette(&mut self.ui, &mut self.fonts, &mut self.icons, render_scale);
        let phys_w = pix.width();
        let phys_h = pix.height();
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
            // mmap memory is page aligned, so it can be written pixel by pixel.
            let dst = std::slice::from_raw_parts_mut(ptr as *mut u32, byte_len / 4);
            let bgra = |c: [u8; 4]| u32::from_le_bytes(c).to_le(); // premultiplied
            if fade_alpha < 0.999 {
                for (d, p) in dst.iter_mut().zip(pix.pixels()) {
                    *d = bgra([p.blue(), p.green(), p.red(), p.alpha()].map(|v| (v as f32 * fade_alpha) as u8));
                }
            } else {
                for (d, p) in dst.iter_mut().zip(pix.pixels()) {
                    *d = bgra([p.blue(), p.green(), p.red(), p.alpha()]);
                }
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

        if let Some(ref mut w) = self.win {
            if let Some(ref vp) = w.viewport {
                vp.set_destination(CARD_W as i32, CARD_H as i32);
            }
            let old = w.buffer.replace(buffer);
            w.surface.attach(w.buffer.as_ref(), 0, 0);
            w.surface.damage_buffer(0, 0, phys_w as i32, phys_h as i32);
            w.surface.commit();
            if let Some(old) = old {
                old.destroy();
            }
        }
        // The list may have moved under a resting pointer.
        self.dirty = self.update_hover();
    }

    fn handle_key(&mut self, keycode: u32, qh: &QueueHandle<Self>) {
        let Some(ref xkb_st) = self.xkb_state else {
            return;
        };
        let sym = xkb_st.key_get_one_sym(keycode.into());
        let super_down = xkb_st.mod_name_is_active(xkb::MOD_NAME_LOGO, xkb::STATE_MODS_EFFECTIVE);
        let ctrl_down = xkb_st.mod_name_is_active(xkb::MOD_NAME_CTRL, xkb::STATE_MODS_EFFECTIVE);
        let shift_down = xkb_st.mod_name_is_active(xkb::MOD_NAME_SHIFT, xkb::STATE_MODS_EFFECTIVE);
        let alt_down = xkb_st.mod_name_is_active(xkb::MOD_NAME_ALT, xkb::STATE_MODS_EFFECTIVE);
        let mut utf8 = xkb_st.key_get_utf8(keycode.into());
        let sym = if super_down || ctrl_down { shortcut_sym(xkb_st, keycode, sym) } else { sym };

        // Dead keys: ´ then a gives á. Shortcuts are not text.
        if !super_down && !ctrl_down {
            if let Some(c) = &mut self.compose {
                let composing = c.status() == compose::Status::Composing;
                if composing && matches!(sym, xkb::Keysym::Escape | xkb::Keysym::BackSpace) {
                    c.reset(); // take back the accent only
                    return;
                }
                c.feed(sym);
                match c.status() {
                    compose::Status::Composing => return,
                    compose::Status::Composed => {
                        utf8 = c.utf8().unwrap_or_default();
                        c.reset();
                    }
                    compose::Status::Cancelled => {
                        c.reset();
                        // No such combination (´ + x): drop the accent, keep the key.
                    }
                    compose::Status::Nothing => {}
                }
            }
        }

        // Escape: close popups / shell output / submode / palette
        if sym == xkb::Keysym::Escape {
            if self.ui.actions_open || self.ui.mode_menu_open {
                self.ui.actions_open = false;
                self.ui.mode_menu_open = false;
                self.ui.menu_selected = 0;
                self.dirty = true;
            } else if !self.ui.qr_payload.is_empty() {
                self.ui.qr_title.clear();
                self.ui.qr_payload.clear();
                self.dirty = true;
            } else if !self.ui.shell_output.is_empty() {
                self.drop_output();
                self.dirty = true;
            } else if self.ui.mode != "root" {
                self.open_with_mode("root", qh);
            } else {
                self.close_palette();
            }
            return;
        }

        // Cmd+K or Ctrl+K -> toggle Actions menu
        if (super_down || ctrl_down) && matches!(sym, xkb::Keysym::k | xkb::Keysym::K) {
            self.ui.mode_menu_open = false;
            self.ui.actions_open = !self.ui.actions_open;
            self.ui.menu_selected = 0;
            self.dirty = true;
            return;
        }

        // Keyboard navigation inside open Actions / Mode Switcher popup
        if self.ui.actions_open || self.ui.mode_menu_open {
            let move_down = sym == xkb::Keysym::Down
                || (ctrl_down && !super_down && matches!(sym, xkb::Keysym::n | xkb::Keysym::N));
            let move_up = sym == xkb::Keysym::Up
                || (ctrl_down && !super_down && matches!(sym, xkb::Keysym::p | xkb::Keysym::P));
            let count = self.ui.active_popup_items().len();
            if move_down && count > 0 {
                self.ui.menu_selected = (self.ui.menu_selected + 1) % count;
                self.dirty = true;
                return;
            }
            if move_up && count > 0 {
                self.ui.menu_selected = if self.ui.menu_selected == 0 {
                    count - 1
                } else {
                    self.ui.menu_selected - 1
                };
                self.dirty = true;
                return;
            }
            if matches!(sym, xkb::Keysym::Return | xkb::Keysym::KP_Enter) {
                let idx = self.ui.menu_selected;
                self.run_action_menu_item(idx, qh);
                return;
            }
        }

        // Cmd+1..9 -> instant quick-launch of top 9 visible results
        if super_down && self.ui.mode != "ai" && self.ui.mode != "notes" {
            let digit_idx = quick_row(sym, keycode, shift_down || ctrl_down || alt_down);
            if let Some(i) = digit_idx {
                if i < self.ui.rows.len() {
                    self.ui.selected = i;
                    self.ui.calc_focused = false;
                    self.follow_top = false; // this row, not the best match still to come
                    self.selection_lost_until = None;
                    self.run_selected("", qh);
                }
                return;
            }
        }

        // Cmd+R or Ctrl+R -> regenerate live calc/dev tool (uuid / pass / ts)
        if (super_down || ctrl_down)
            && matches!(sym, xkb::Keysym::r | xkb::Keysym::R)
            && self.ui.mode == "root"
            && self.ui.calc.is_some()
        {
            self.refresh_search();
            self.show_toast("Regenerated".into());
            return;
        }

        // Cmd+C (Hyprland may deliver it as Ctrl+C) -> copy active calc result, QR payload, shell output, or selected row
        if (super_down || ctrl_down) && matches!(sym, xkb::Keysym::c | xkb::Keysym::C) && self.ui.mode != "notes" {
            if !self.ui.qr_payload.is_empty() {
                if self.ui.qr_payload.chars().count() < QR_CUT {
                    copy_to_clipboard(&self.ui.qr_payload);
                    self.show_toast("Copied QR payload".into());
                }
            } else if !self.ui.shell_output.is_empty() {
                copy_to_clipboard(&self.ui.shell_output);
                self.show_toast("Copied output".into());
            } else if self.ui.mode == "ai" {
                if !self.ui.ai_answer.is_empty() {
                    copy_to_clipboard(&self.ui.ai_answer);
                    self.show_toast("Copied AI response".into());
                }
            } else if self.ui.calc_focused {
                if let Some(ref c) = self.ui.calc {
                    let (action, raw) = (c.action(), c.raw.clone());
                    if let Some(toast) = self.engine.execute(action, &raw).toast {
                        self.show_toast(toast);
                    }
                }
            } else if self.ui.rows.get(self.ui.selected).is_some_and(|r| r.id.starts_with("snip:")) {
                self.run_selected("", qh);
            } else if let Some(row) = self.ui.rows.get(self.ui.selected) {
                let txt = if let Some(text) = self.engine.clip_text(&row.id) {
                    text
                } else if let Some(fp) = row.id.strip_prefix("file:") {
                    fp.to_string()
                } else if let Some(rest) = row.id.strip_prefix("emoji:") {
                    rest.split_once(':').map(|(ch, _)| ch.to_string()).unwrap_or_else(|| row.title.clone())
                } else {
                    row.title.clone()
                };
                copy_to_clipboard(&txt);
                self.show_toast(format!("Copied {}", txt.chars().take(36).collect::<String>()));
            }
            return;
        }

        // Cmd+V or Ctrl+V -> paste clipboard into search or notes
        if (super_down || ctrl_down) && matches!(sym, xkb::Keysym::v | xkb::Keysym::V) {
            self.start_paste();
            return;
        }

        // Scroll text with the arrow and page keys
        if self.text_view_active() {
            let step = match sym {
                xkb::Keysym::Down => 40.0,
                xkb::Keysym::Up => -40.0,
                xkb::Keysym::Next => 300.0,
                xkb::Keysym::Prior => -300.0,
                _ => 0.0,
            };
            if step != 0.0 {
                self.scroll_text(step);
                return;
            }
        }

        // Notes mode text editing
        if self.ui.mode == "notes" {
            if sym == xkb::Keysym::BackSpace {
                if super_down {
                    delete_line(&mut self.ui.notes_text);
                } else if alt_down {
                    delete_word(&mut self.ui.notes_text);
                } else {
                    delete_char(&mut self.ui.notes_text);
                }
                self.ui.text_follow = true;
                self.note_changed();
                self.dirty = true;
            } else if matches!(sym, xkb::Keysym::Return | xkb::Keysym::KP_Enter) {
                push_capped(&mut self.ui.notes_text, "\n", MAX_NOTES);
                self.ui.text_follow = true;
                self.note_changed();
                self.dirty = true;
            } else if !super_down && !ctrl_down && !utf8.is_empty() && !utf8.chars().all(|c| c.is_control()) {
                push_capped(&mut self.ui.notes_text, &utf8, MAX_NOTES);
                self.ui.text_follow = true;
                self.note_changed();
                self.dirty = true;
            }
            return;
        }

        // Tab -> Toggle Quick AI mode
        if sym == xkb::Keysym::Tab {
            self.toggle_ai(qh);
            return;
        }

        // Up / Down (plus Emacs/macOS Ctrl+N / Ctrl+P) navigation
        let move_down = sym == xkb::Keysym::Down
            || (ctrl_down && !super_down && matches!(sym, xkb::Keysym::n | xkb::Keysym::N));
        let move_up = sym == xkb::Keysym::Up
            || (ctrl_down && !super_down && matches!(sym, xkb::Keysym::p | xkb::Keysym::P));
        // A list that is still on its way must not undo the user's own choice.
        if move_down || move_up || matches!(sym, xkb::Keysym::Next | xkb::Keysym::Prior) {
            self.follow_top = false;
            self.enter_pending = false;
            self.selection_lost_until = None;
        }
        if matches!(sym, xkb::Keysym::Next | xkb::Keysym::Prior) && !self.ui.rows.is_empty() {
            self.ui.calc_focused = false;
            self.ui.selected = if sym == xkb::Keysym::Next {
                (self.ui.selected + 7).min(self.ui.rows.len() - 1)
            } else {
                self.ui.selected.saturating_sub(7)
            };
            self.ensure_selected_visible();
            self.dirty = true;
            return;
        }
        if move_down {
            if self.ui.calc_focused && !self.ui.rows.is_empty() {
                self.ui.calc_focused = false;
                self.ui.selected = 0;
                self.ensure_selected_visible();
                self.dirty = true;
            } else if !self.ui.rows.is_empty() && self.ui.selected + 1 < self.ui.rows.len() {
                self.ui.selected += 1;
                self.ensure_selected_visible();
                self.dirty = true;
            }
            return;
        }
        if move_up {
            if self.ui.selected > 0 {
                self.ui.selected -= 1;
                self.ensure_selected_visible();
                self.dirty = true;
            } else if self.ui.calc.is_some() && !self.ui.calc_focused {
                self.ui.calc_focused = true;
                self.dirty = true;
            }
            return;
        }

        // Enter -> execute (Shift+Enter sends SIGKILL for kill: items)
        if matches!(sym, xkb::Keysym::Return | xkb::Keysym::KP_Enter) {
            let is_kill_row = self
                .ui
                .rows
                .get(self.ui.selected)
                .map(|r| r.id.starts_with("kill:"))
                .unwrap_or(false);
            let extra = if shift_down && is_kill_row {
                "sigkill"
            } else {
                ""
            };
            if let Some(p) = &mut self.paste {
                p.enter = true; // about the text that is still to come
                return;
            }
            self.run_selected(extra, qh);
            return;
        }

        // Backspace
        if sym == xkb::Keysym::BackSpace {
            if self.ui.query.is_empty() && self.ui.mode != "root" {
                self.open_with_mode("root", qh);
                return;
            }
            if super_down || ctrl_down {
                self.ui.query.clear();
            } else if alt_down {
                delete_word(&mut self.ui.query);
            } else {
                delete_char(&mut self.ui.query);
            }
            self.query_changed();
            return;
        }

        // Printable text input
        if !super_down && !ctrl_down && !utf8.is_empty() && !utf8.chars().all(|c| c.is_control()) {
            push_capped(&mut self.ui.query, &utf8, MAX_QUERY);
            self.ui.actions_open = false;
            self.ui.mode_menu_open = false;
            self.ui.menu_selected = 0;
            self.query_changed();
        }
    }

    /// Should the key that was just handled repeat while it is held?
    fn key_repeats(&self, keycode: u32) -> bool {
        let Some(st) = &self.xkb_state else { return false };
        if self.repeat_rate <= 0 || !st.get_keymap().key_repeats(keycode.into()) {
            return false;
        }
        // In the middle of an accent sequence.
        if self.compose.as_ref().is_some_and(|c| c.status() == compose::Status::Composing) {
            return false;
        }
        let active = |m: &str| st.mod_name_is_active(m, xkb::STATE_MODS_EFFECTIVE);
        let utf8 = st.key_get_utf8(keycode.into());
        key_may_repeat(
            st.key_get_one_sym(keycode.into()),
            active(xkb::MOD_NAME_LOGO),
            active(xkb::MOD_NAME_CTRL),
            active(xkb::MOD_NAME_ALT),
            self.ui.mode == "notes",
            utf8.chars().any(|c| !c.is_control()),
        )
    }
}

fn create_shm_fd(size: usize) -> Option<OwnedFd> {
    let name = CString::new("tinycast-rs-shm").ok()?;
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

// ============================================================================
// Wayland Event Dispatch
// ============================================================================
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
                "wp_cursor_shape_manager_v1" => {
                    let mgr: wp_cursor_shape_manager_v1::WpCursorShapeManagerV1 =
                        reg.bind(name, version.min(1), qh, ());
                    // The pointer may have been announced first.
                    state.cursor = state.pointer.as_ref().map(|p| mgr.get_pointer(p, qh, ()));
                    state.cursor_mgr = Some(mgr);
                }
                "wl_seat" => {
                    if state.seat.is_none() {
                        state.seat = Some(reg.bind(name, version.min(7), qh, ()));
                    }
                }
                "wl_output" => {
                    let _out: wl_output::WlOutput = reg.bind(name, version.min(4), qh, ());
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<wl_output::WlOutput, ()> for App {
    fn event(
        state: &mut Self,
        _: &wl_output::WlOutput,
        event: wl_output::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Mode { flags: WEnum::Value(f), height, .. } = event {
            if f.contains(wl_output::Mode::Current) && height > 0 {
                state.monitor_h = height;
            }
        }
    }
}

impl Dispatch<wl_seat::WlSeat, ()> for App {
    fn event(
        state: &mut Self,
        seat: &wl_seat::WlSeat,
        event: wl_seat::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_seat::Event::Capabilities { capabilities: WEnum::Value(caps) } = event {
            if caps.contains(wl_seat::Capability::Keyboard) && state.keyboard.is_none() {
                state.keyboard = Some(seat.get_keyboard(qh, ()));
            } else if !caps.contains(wl_seat::Capability::Keyboard) {
                // Gone (unplugged, resume): the old object stays dead, a new one is
                // needed when a keyboard comes back.
                if let Some(k) = state.keyboard.take() {
                    if k.version() >= 3 {
                        k.release();
                    }
                }
                state.held_key = None;
                state.repeat_next_at = None;
            }
            if caps.contains(wl_seat::Capability::Pointer) && state.pointer.is_none() {
                let pointer = seat.get_pointer(qh, ());
                state.cursor = state.cursor_mgr.as_ref().map(|m| m.get_pointer(&pointer, qh, ()));
                state.pointer = Some(pointer);
            } else if !caps.contains(wl_seat::Capability::Pointer) {
                if let Some(c) = state.cursor.take() {
                    c.destroy();
                }
                if let Some(p) = state.pointer.take() {
                    if p.version() >= 3 {
                        p.release();
                    }
                }
            }
        }
    }
}

impl Dispatch<wl_keyboard::WlKeyboard, ()> for App {
    fn event(
        state: &mut Self,
        _: &wl_keyboard::WlKeyboard,
        event: wl_keyboard::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_keyboard::Event::Keymap { format, fd, size } => {
                if format == WEnum::Value(wl_keyboard::KeymapFormat::XkbV1) {
                    if let Ok(Some(keymap)) = unsafe {
                        xkb::Keymap::new_from_fd(
                            &state.xkb_ctx,
                            fd,
                            size as usize,
                            xkb::KEYMAP_FORMAT_TEXT_V1,
                            xkb::KEYMAP_COMPILE_NO_FLAGS,
                        )
                    } {
                        state.xkb_state = Some(xkb::State::new(&keymap));
                        state.mods.resync();
                    }
                }
            }
            wl_keyboard::Event::Modifiers {
                mods_depressed,
                mods_latched,
                mods_locked,
                group,
                ..
            } => {
                let m = state.mods.modifiers(Mods {
                    depressed: mods_depressed,
                    latched: mods_latched,
                    locked: mods_locked,
                    group,
                });
                if let Some(ref mut st) = state.xkb_state {
                    st.update_mask(m.depressed, m.latched, m.locked, 0, 0, m.group);
                }
            }
            wl_keyboard::Event::Enter { .. } => {
                state.mods.resync();
                state.down_key = None;
            }
            wl_keyboard::Event::RepeatInfo { rate, delay } => {
                state.repeat_rate = rate;
                state.repeat_delay = delay;
            }
            wl_keyboard::Event::Leave { surface, .. } => {
                state.mods.resync();
                state.held_key = None;
                state.repeat_next_at = None;
                state.down_key = None;
                if state
                    .win
                    .as_ref()
                    .map(|w| w.surface == surface)
                    .unwrap_or(false)
                {
                    state.close_palette();
                }
            }
            wl_keyboard::Event::Key { key, state: WEnum::Value(ks), .. } => {
                // Wayland keycodes are Linux evdev + 8 for xkbcommon
                let kc = key + 8;
                let is_modifier = state.xkb_state.as_ref().is_some_and(|st| is_modifier_key(st, kc));
                state.mods.key(is_modifier);
                match ks {
                    wl_keyboard::KeyState::Pressed => {
                        // Down again without having come up: Hyprland repeats a forwarded
                        // chord (Option+Delete) that way. Like our own repeat, it ends at
                        // the empty field.
                        let repeated = state.down_key.replace(kc) == Some(kc);
                        if state.win.is_some() && !(repeated && state.erased_all(kc)) {
                            state.handle_key(kc, qh);
                            // Any new key ends the repeat of the previous one.
                            state.held_key = None;
                            state.repeat_next_at = None;
                            if state.win.is_some() && state.key_repeats(kc) {
                                state.held_key = Some(kc);
                                state.repeat_next_at = Some(
                                    Instant::now()
                                        + Duration::from_millis(state.repeat_delay.max(50) as u64),
                                );
                            }
                        }
                    }
                    wl_keyboard::KeyState::Released => {
                        if state.down_key == Some(kc) {
                            state.down_key = None;
                        }
                        if state.held_key == Some(kc) {
                            state.held_key = None;
                            state.repeat_next_at = None;
                        }
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<wl_pointer::WlPointer, ()> for App {
    fn event(
        state: &mut Self,
        _: &wl_pointer::WlPointer,
        event: wl_pointer::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        // Without this the pointer keeps the shape of the app behind the palette:
        // a text cursor, or none at all.
        if let (wl_pointer::Event::Enter { serial, .. }, Some(c)) = (&event, &state.cursor) {
            c.set_shape(*serial, wp_cursor_shape_device_v1::Shape::Default);
        }
        match event {
            wl_pointer::Event::Enter { surface_x, surface_y, .. }
            | wl_pointer::Event::Motion { surface_x, surface_y, .. } => {
                state.pointer_x = surface_x as f32;
                state.pointer_y = surface_y as f32;
                state.pointer_inside = true;
                if let Some(ClickTarget::ActionMenuItem(i)) = state.target_under_pointer() {
                    if state.ui.menu_selected != i {
                        state.ui.menu_selected = i;
                        state.dirty = true;
                    }
                }
                if state.update_hover() {
                    state.dirty = true;
                }
            }
            wl_pointer::Event::Leave { .. } => {
                state.pointer_inside = false;
                if state.ui.hovered_row.is_some() {
                    state.ui.hovered_row = None;
                    state.dirty = true;
                }
            }
            wl_pointer::Event::Button {
                button,
                state: WEnum::Value(wl_pointer::ButtonState::Pressed),
                ..
            } => {
                if button == 272 && state.win.is_some() {
                    state.handle_click(state.pointer_x, state.pointer_y, qh);
                }
            }
            wl_pointer::Event::Axis {
                axis: WEnum::Value(wl_pointer::Axis::VerticalScroll),
                value,
                ..
            } => {
                if state.win.is_some() && state.text_view_active() {
                    state.scroll_text((value as f32) * 2.0);
                } else if state.win.is_some() && state.ui.qr_payload.is_empty() {
                    let delta = (value as f32) * 2.5;
                    state.spring_active = false;
                    state.scroll_raw += delta;
                    state.scroll_vel = delta * 18.0;
                    state.last_scroll_at = Some(Instant::now());
                    state.apply_apple_rubber_band();
                    state.dirty = true;
                }
            }
            wl_pointer::Event::AxisStop {
                axis: WEnum::Value(wl_pointer::Axis::VerticalScroll),
                ..
            } => {
                let max_s = state.max_scroll_y();
                if state.win.is_some() && (state.ui.scroll_y < -0.2 || state.ui.scroll_y > max_s + 0.2) {
                    state.spring_active = true;
                    state.last_frame_at = Instant::now();
                }
            }
            _ => {}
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
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_layer_surface_v1::Event::Configure { serial, .. } => {
                if state.win.as_ref().map(|w| &w.layer_surface) != Some(ls) {
                    return; // the palette was closed and reopened meanwhile
                }
                ls.ack_configure(serial);
                let mut first_configure = false;
                if let Some(ref mut w) = state.win {
                    first_configure = !w.configured;
                    w.configured = true;
                }
                if first_configure && !state.ui.theme.reduce_motion {
                    state.open_anim_started = Some(Instant::now());
                }
                state.dirty = true;
            }
            zwlr_layer_surface_v1::Event::Closed
                if state.win.as_ref().map(|w| &w.layer_surface) == Some(ls) =>
            {
                state.close_palette();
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
        _: &QueueHandle<Self>,
    ) {
        if let wp_fractional_scale_v1::Event::PreferredScale { scale } = event {
            let new_scale = (scale as f32 / 120.0).clamp(1.0, 3.0);
            if (new_scale - state.surface_scale).abs() > 0.001 {
                state.surface_scale = new_scale;
                if let Some(ref w) = state.win {
                    w.layer_surface.set_margin(state.top_margin(), 0, 0, 0);
                }
                state.dirty = true;
            }
        }
    }
}

wayland_client::delegate_noop!(App: ignore wl_compositor::WlCompositor);
wayland_client::delegate_noop!(App: ignore wl_surface::WlSurface);
wayland_client::delegate_noop!(App: ignore wl_shm::WlShm);
wayland_client::delegate_noop!(App: ignore wl_shm_pool::WlShmPool);
wayland_client::delegate_noop!(App: ignore wl_buffer::WlBuffer);
wayland_client::delegate_noop!(App: ignore zwlr_layer_shell_v1::ZwlrLayerShellV1);
wayland_client::delegate_noop!(App: ignore wp_cursor_shape_manager_v1::WpCursorShapeManagerV1);
wayland_client::delegate_noop!(App: ignore wp_cursor_shape_device_v1::WpCursorShapeDeviceV1);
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

/// SIGTERM came (an update, the end of the session): save what was typed, then go.
static STOP: AtomicBool = AtomicBool::new(false);
static STOP_WAKE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_stop(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
    // Wakes poll() also when the signal comes just before it.
    unsafe { libc::write(STOP_WAKE.load(Ordering::SeqCst), [1u8].as_ptr().cast(), 1) };
}

fn stop_on_signal(wake: i32) {
    STOP_WAKE.store(wake, Ordering::SeqCst);
    for sig in [libc::SIGTERM, libc::SIGINT] {
        unsafe { libc::signal(sig, on_stop as *const () as libc::sighandler_t) };
    }
}

fn close_inherited_fds() {
    unsafe {
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
}

fn main() {
    close_inherited_fds();
    let rt = engine::runtime_dir();
    let Some(_lock) = acquire_lock(&PathBuf::from(&rt).join("tinycast-rs.lock")) else {
        return;
    };

    let (ipc_watch_dir, cmd_path) = setup_ipc_dir();
    let initial_seq = read_cmd_file(&cmd_path).map(|c| c.seq).unwrap_or(0);

    let conn = {
        let mut attempt = 0u32;
        loop {
            match Connection::connect_to_env() {
                Ok(c) => break c,
                Err(e) => {
                    attempt += 1;
                    if attempt >= 10 {
                        eprintln!("tinycast-rs: cannot connect to Wayland display: {e}");
                        std::process::exit(1);
                    }
                    thread::sleep(Duration::from_millis(250));
                }
            }
        }
    };
    let display = conn.display();
    let mut event_queue = conn.new_event_queue::<App>();
    let qh = event_queue.handle();

    let mut pipe_fds = [0i32; 2];
    if unsafe { libc::pipe2(pipe_fds.as_mut_ptr(), libc::O_NONBLOCK | libc::O_CLOEXEC) } != 0 {
        eprintln!("tinycast-rs: cannot create a pipe: {}", std::io::Error::last_os_error());
        std::process::exit(1);
    }
    let wake_read = pipe_fds[0];
    let wake_write = pipe_fds[1];
    stop_on_signal(wake_write);

    let pending_cmd: Arc<Mutex<Option<CmdPayload>>> = Arc::new(Mutex::new(None));
    let ai_result: Arc<Mutex<Option<AiReply>>> = Arc::new(Mutex::new(None));
    let tailclip_result: Arc<Mutex<Option<Vec<serde_json::Value>>>> = Arc::new(Mutex::new(None));

    let mut app = App {
        compositor: None,
        shm: None,
        layer_shell: None,
        viewporter: None,
        frac_mgr: None,
        seat: None,
        keyboard: None,
        pointer: None,
        cursor_mgr: None,
        cursor: None,
        xkb_ctx: xkb::Context::new(xkb::CONTEXT_NO_FLAGS),
        xkb_state: None,
        mods: ModTracker::default(),
        compose: None,
        win: None,
        monitor_h: 1080,
        logical_h: None,
        surface_scale: 1.2,
        pointer_x: 0.0,
        pointer_y: 0.0,
        scroll_raw: 0.0,
        scroll_vel: 0.0,
        spring_active: false,
        last_scroll_at: None,
        last_frame_at: Instant::now(),
        open_anim_started: None,
        last_draw: Instant::now(),
        engine: Engine::new(),
        fonts: FontPack::load(),
        icons: IconCache::new(),
        ui: UiState::new(),
        dirty: false,
        last_seq: initial_seq,
        toast_until: None,
        notes_dirty_at: None,
        last_timer_tick: Instant::now(),
        last_proc_tick: Instant::now(),
        repeat_rate: 25,
        repeat_delay: 400,
        held_key: None,
        down_key: None,
        repeat_next_at: None,
        pending_cmd: Arc::clone(&pending_cmd),
        ai_result: Arc::clone(&ai_result),
        ai_seq: 0,
        follow_top: false,
        confirm: None,
        tailclip_result: Arc::clone(&tailclip_result),
        job_result: Arc::new(Mutex::new(None)),
        job_seq: 0,
        paste: None,
        paste_result: Arc::new(Mutex::new(None)),
        paste_seq: 0,
        file_search_result: Arc::new(Mutex::new(None)),
        file_search_pending: None,
        file_search_seq: 0,
        enter_pending: false,
        last_run_click: None,
        selection_lost_until: None,
        pointer_inside: false,
        notes_unsaved: false,
        wake_write,
    };

    app.compose = new_compose_state(&app.xkb_ctx);
    display.get_registry(&qh, ());
    let _ = event_queue.roundtrip(&mut app);
    let _ = event_queue.roundtrip(&mut app);
    eprintln!(
        "[Tinycast-RS] Ready ({} apps indexed, IPC {}, native Wayland layer-shell, ~0% idle CPU)",
        app.engine.apps.len(),
        cmd_path.display()
    );

    // Kernel inotify watching ONLY $XDG_RUNTIME_DIR/quickintosh-ipc (zero spurious /tmp wakeups!)
    let inot_fd = unsafe { inotify_init1(IN_NONBLOCK | IN_CLOEXEC) };
    // Without the watch no command would ever arrive; the supervisor restarts us.
    let watching = CString::new(ipc_watch_dir.to_string_lossy().as_bytes()).is_ok_and(|dir| {
        inot_fd >= 0
            && unsafe { inotify_add_watch(inot_fd, dir.as_ptr(), IN_CLOSE_WRITE | IN_MOVED_TO) } >= 0
    });
    if !watching {
        eprintln!("tinycast-rs: cannot watch {}: {}", ipc_watch_dir.display(), std::io::Error::last_os_error());
        std::process::exit(1);
    }
    app.warm_up();
    // A command written while we were starting is not lost.
    *pending_cmd.lock().unwrap() = read_cmd_file(&cmd_path);

    let wl_fd = conn.as_fd().as_raw_fd();
    let mut inot_buf = [0u8; 4096];
    loop {
        if let Err(e) = event_queue.dispatch_pending(&mut app) {
            eprintln!("tinycast-rs: Wayland dispatch failed: {e}");
            app.flush_notes_and_end();
            std::process::exit(1);
        }
        if STOP.load(Ordering::SeqCst) {
            app.flush_notes_and_end();
            std::process::exit(0);
        }
        app.process_cmd_and_timers(&qh);
        app.redraw_if_needed(&qh);
        let _ = conn.flush();

        let guard = match event_queue.prepare_read() {
            Some(g) => g,
            None => continue,
        };

        let timeout_ms = app.next_poll_timeout_ms();

        let mut pfds = [
            libc::pollfd { fd: wl_fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: wake_read, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: inot_fd, events: libc::POLLIN, revents: 0 },
        ];
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 3, timeout_ms) };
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
                Err(e) if is_hangup(&e) => {
                    eprintln!("tinycast-rs: compositor hung up");
                    app.flush_notes_and_end();
                    std::process::exit(0);
                }
                Err(e) => {
                    eprintln!("tinycast-rs: Wayland read failed: {e}");
                    app.flush_notes_and_end();
                    std::process::exit(1);
                }
            }
        } else if (pfds[0].revents & (libc::POLLHUP | libc::POLLERR)) != 0 {
            eprintln!("tinycast-rs: compositor hung up");
            app.flush_notes_and_end();
            std::process::exit(0);
        } else {
            drop(guard);
        }
        if (pfds[1].revents & libc::POLLIN) != 0 {
            let mut drain = [0u8; 64];
            while unsafe {
                libc::read(wake_read, drain.as_mut_ptr() as *mut libc::c_void, drain.len())
            } > 0
            {}
        }
        if (pfds[2].revents & libc::POLLIN) != 0 {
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
                    let ev = unsafe {
                        std::ptr::read_unaligned(inot_buf.as_ptr().add(off) as *const libc::inotify_event)
                    };
                    // Events were dropped: look at the file to be sure.
                    matched |= ev.mask & libc::IN_Q_OVERFLOW != 0;
                    let name_len = ev.len as usize;
                    if name_len > 0 && off + hdr_sz + name_len <= n as usize {
                        let raw = &inot_buf[off + hdr_sz..off + hdr_sz + name_len];
                        let nul = raw.iter().position(|&b| b == 0).unwrap_or(raw.len());
                        if &raw[..nul] == CMD_FILENAME.as_bytes() {
                            matched = true;
                        }
                    }
                    off += hdr_sz + name_len;
                }
            }
            if matched {
                if let Some(c) = read_cmd_file(&cmd_path) {
                    *pending_cmd.lock().unwrap() = Some(c);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use xkb::Keysym as K;

    #[test]
    fn return_and_shortcuts_never_repeat() {
        let rep = |k, sup, ctrl, notes, prints| key_may_repeat(k, sup, ctrl, false, notes, prints);
        assert!(!rep(K::Return, false, false, false, false));
        assert!(!rep(K::KP_Enter, false, false, false, false));
        assert!(rep(K::Return, false, false, true, false)); // new lines in notes
        assert!(!rep(K::Escape, false, false, false, false));
        assert!(!rep(K::Tab, false, false, false, false));
        assert!(!rep(K::k, true, false, false, true));
        assert!(!rep(K::v, false, true, false, false));
        assert!(!rep(K::BackSpace, true, false, false, false));
        assert!(rep(K::BackSpace, false, false, false, false));
        assert!(rep(K::Down, false, false, false, false));
        assert!(rep(K::n, false, true, false, false));
        assert!(rep(K::a, false, false, false, true));
        assert!(!rep(K::Shift_L, false, false, false, false));
        // Option+Delete: Hyprland repeats the forwarded chord, plain Delete repeats here.
        assert!(!key_may_repeat(K::BackSpace, false, false, true, false, false));
        assert!(!key_may_repeat(K::BackSpace, false, false, true, true, false));
        assert!(key_may_repeat(K::Down, false, false, true, false, false));
    }

    const SHIFT: u32 = 1 << 0;
    const CAPS: u32 = 1 << 1;
    const CMD: u32 = 1 << 6;

    fn mods(depressed: u32, locked: u32, group: u32) -> Mods {
        Mods { depressed, latched: 0, locked, group }
    }

    /// What `hl.dsp.send_shortcut` sends for one chord: its modifiers, the key, nothing.
    fn burst(t: &mut ModTracker, chord: u32, key_events: usize) -> Mods {
        t.modifiers(mods(chord, 0, 0));
        for _ in 0..key_events {
            t.key(false);
        }
        t.modifiers(mods(0, 0, 0))
    }

    /// A modifier key goes down or up: Hyprland sends the key, then the state.
    fn modifier_key(t: &mut ModTracker, state: Mods) -> Mods {
        t.key(true);
        t.modifiers(state)
    }

    #[test]
    fn a_forwarded_chord_leaves_cmd_caps_lock_and_layout_as_they_were() {
        let mut t = ModTracker::default();
        t.resync(); // keyboard focus arrives with Cmd already down (Cmd+Space)
        let held = mods(CMD, CAPS, 1);
        assert_eq!(t.modifiers(held), held);
        assert_eq!(burst(&mut t, CMD, 1), held, "press");
        assert_eq!(burst(&mut t, CMD, 1), held, "repeat by Hyprland");
        assert_eq!(burst(&mut t, CMD, 1), held, "release");
        assert_eq!(burst(&mut t, CMD, 2), held, "press and release in one");
        assert_eq!(burst(&mut t, 0, 1), held, "a chord without modifiers");
        // During the burst the chord itself is what counts.
        assert_eq!(t.modifiers(mods(CMD | SHIFT, 0, 0)), mods(CMD | SHIFT, 0, 0));
        t.key(false);
        assert_eq!(t.modifiers(mods(0, 0, 0)), held);
        // An unbound key while Cmd stays down changes nothing.
        t.key(false);
        assert_eq!(t.current, held);
        // Cmd goes up, the key of the chord after it.
        let up = mods(0, CAPS, 1);
        assert_eq!(modifier_key(&mut t, up), up);
        assert_eq!(burst(&mut t, CMD, 1), up, "release after Cmd");
    }

    #[test]
    fn real_modifier_changes_are_never_taken_for_a_forwarded_chord() {
        let zero = mods(0, 0, 0);
        // Shift, a letter, Shift up.
        let mut t = ModTracker::default();
        assert_eq!(modifier_key(&mut t, mods(SHIFT, 0, 0)), mods(SHIFT, 0, 0));
        t.key(false);
        assert_eq!(modifier_key(&mut t, zero), zero);
        // Two letters later something sends "no modifiers": Shift must not come back.
        t.key(false);
        t.key(false);
        assert_eq!(t.modifiers(zero), zero);

        // Cmd+Shift+Z, Shift up, an unbound key, Cmd up: nothing may stay held.
        let mut t = ModTracker::default();
        modifier_key(&mut t, mods(CMD, 0, 0));
        modifier_key(&mut t, mods(CMD | SHIFT, 0, 0));
        assert_eq!(burst(&mut t, CMD | SHIFT, 1), mods(CMD | SHIFT, 0, 0));
        assert_eq!(modifier_key(&mut t, mods(CMD, 0, 0)), mods(CMD, 0, 0));
        t.key(false);
        assert_eq!(modifier_key(&mut t, zero), zero);

        // Focus arrives with Cmd down; its release is all Hyprland reports.
        let mut t = ModTracker::default();
        t.resync();
        t.modifiers(mods(CMD, 0, 0));
        t.key(false);
        assert_eq!(t.modifiers(zero), zero);

        // More key events than one chord has.
        let mut t = ModTracker::default();
        modifier_key(&mut t, mods(CMD, 0, 0));
        assert_eq!(burst(&mut t, CMD, 3), zero);

        // Caps Lock or another layout is never part of a forwarded chord.
        let mut t = ModTracker::default();
        modifier_key(&mut t, mods(CMD, 0, 0));
        t.modifiers(mods(CMD, CAPS, 0));
        t.key(false);
        assert_eq!(t.modifiers(zero), zero);
    }

    #[test]
    fn a_key_after_a_forwarded_chord_still_sees_cmd() {
        let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
        // Needs the keyboard layouts of xkeyboard-config; not every build machine has them.
        let Some(keymap) = xkb::Keymap::new_from_names(&ctx, "evdev", "pc105", "us", "", None, xkb::KEYMAP_COMPILE_NO_FLAGS)
        else {
            return;
        };
        const SUPER_L: u32 = 133;
        const CAPS_LOCK: u32 = 66;
        const KEY_J: u32 = 44;
        const KEY_V: u32 = 55;
        // `server` is Hyprland's keyboard, `client` is ours.
        let mut server = xkb::State::new(&keymap);
        let mut client = xkb::State::new(&keymap);
        let mut t = ModTracker::default();
        let real_key = |server: &mut xkb::State, client: &mut xkb::State, t: &mut ModTracker, kc: u32, down: bool| {
            t.key(is_modifier_key(client, kc));
            let dir = if down { xkb::KeyDirection::Down } else { xkb::KeyDirection::Up };
            if server.update_key(kc.into(), dir) != 0 {
                let m = t.modifiers(Mods {
                    depressed: server.serialize_mods(xkb::STATE_MODS_DEPRESSED),
                    latched: server.serialize_mods(xkb::STATE_MODS_LATCHED),
                    locked: server.serialize_mods(xkb::STATE_MODS_LOCKED),
                    group: server.serialize_layout(xkb::STATE_LAYOUT_EFFECTIVE),
                });
                client.update_mask(m.depressed, m.latched, m.locked, 0, 0, m.group);
            }
        };
        let cmd = |st: &xkb::State| st.mod_name_is_active(xkb::MOD_NAME_LOGO, xkb::STATE_MODS_EFFECTIVE);

        assert!(is_modifier_key(&client, SUPER_L) && is_modifier_key(&client, CAPS_LOCK));
        assert!(!is_modifier_key(&client, KEY_J) && !is_modifier_key(&client, KEY_V));

        real_key(&mut server, &mut client, &mut t, CAPS_LOCK, true);
        real_key(&mut server, &mut client, &mut t, CAPS_LOCK, false);
        real_key(&mut server, &mut client, &mut t, SUPER_L, true);
        assert!(cmd(&client));

        // Cmd+V, forwarded: Hyprland sends the chord and then clears everything.
        let chord = 1 << keymap.mod_get_index(xkb::MOD_NAME_LOGO);
        for clear in [false, true] {
            let m = t.modifiers(Mods { depressed: if clear { 0 } else { chord }, ..Default::default() });
            client.update_mask(m.depressed, m.latched, m.locked, 0, 0, m.group);
            if !clear {
                t.key(is_modifier_key(&client, KEY_V));
                assert!(cmd(&client));
                assert_eq!(client.key_get_one_sym(KEY_V.into()), K::v);
            }
        }
        // Cmd is still down: J is a shortcut, not the letter. Caps Lock is still on.
        assert!(cmd(&client));
        assert_eq!(client.key_get_utf8(KEY_J.into()), "J");

        real_key(&mut server, &mut client, &mut t, SUPER_L, false);
        assert!(!cmd(&client));
        assert_eq!(client.key_get_utf8(KEY_J.into()), "J");
    }

    #[test]
    fn cmd_delete_removes_one_line() {
        let del = |s: &str| {
            let mut s = s.to_string();
            delete_line(&mut s);
            s
        };
        assert_eq!(del("one\ntwo words"), "one\n");
        assert_eq!(del("one\n"), "one");
        assert_eq!(del("one\n\n"), "one\n");
        assert_eq!(del("only ñandú"), "");
        assert_eq!(del(""), "");
    }

    #[test]
    fn an_older_result_never_replaces_a_newer_one() {
        let slot = Mutex::new(None);
        store_newest(&slot, 2, "new");
        store_newest(&slot, 1, "old");
        assert_eq!(*slot.lock().unwrap(), Some((2, "new")));
        store_newest(&slot, 3, "newer");
        assert_eq!(slot.lock().unwrap().take(), Some((3, "newer")));
        store_newest(&slot, 1, "late");
        assert_eq!(*slot.lock().unwrap(), Some((1, "late")));
    }

    #[test]
    fn list_layout_counts_section_headers() {
        let row = |section: &str| RowItem {
            id: String::new(),
            section: section.into(),
            title: String::new(),
            subtitle: String::new(),
            badge: String::new(),
            icon_path: String::new(),
            glyph: String::new(),
            running: false,
            action_label: String::new(),
        };
        let rows = [row("A"), row("A"), row("B"), row("")];
        assert_eq!(list_layout(&rows, 0), (26.0, 4.0 * 44.0 + 52.0));
        assert_eq!(list_layout(&rows, 1).0, 70.0);
        assert_eq!(list_layout(&rows, 2).0, 140.0);
        assert_eq!(list_layout(&rows, 3).0, 184.0);
        assert_eq!(list_layout(&[], 0), (0.0, 0.0));
    }

    #[test]
    fn delete_removes_what_looks_like_one_character() {
        for (text, left) in [
            ("ab", "a"), ("a\u{1F600}", "a"), ("e\u{301}", ""), ("n\u{F1}", "n"), ("", ""),
            ("a\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "a"), ("x\u{1F469}\u{1F3FD}\u{200D}\u{1F680}", "x"),
            ("\u{1F1EA}\u{1F1F8}\u{1F1EB}\u{1F1F7}", "\u{1F1EA}\u{1F1F8}"), ("a\u{2764}\u{FE0F}", "a"), ("1\u{FE0F}\u{20E3}", ""),
        ] {
            let mut s = text.to_string();
            delete_char(&mut s);
            assert_eq!(s, left, "{text:?}");
        }
    }

    #[test]
    fn option_delete_removes_one_word() {
        let del = |s: &str| {
            let mut s = s.to_string();
            delete_word(&mut s);
            s
        };
        assert_eq!(del("open the door"), "open the ");
        assert_eq!(del("open the  "), "open ");
        assert_eq!(del("canción ñandú"), "canción ");
        assert_eq!(del("word"), "");
        assert_eq!(del("   "), "");
        assert_eq!(del("line\nnext"), "line\n");
    }

    #[test]
    fn pasted_text_is_cut_at_a_character() {
        let mut s = String::from("ab");
        push_capped(&mut s, "ñññ", 5);
        assert_eq!(s, "abñ");
        push_capped(&mut s, "x", 4);
        assert_eq!(s, "abñ");
        push_capped(&mut s, "yz", 100);
        assert_eq!(s, "abñyz");
    }

    #[test]
    fn text_typed_while_a_paste_is_on_its_way_comes_after_it() {
        let mut s = String::from("añb");
        insert_capped(&mut s, 3, "ñX", 100);
        assert_eq!(s, "aññXb");
        insert_capped(&mut s, 2, "-", 100); // never inside a character
        assert_eq!(s, "a-ññXb");
        insert_capped(&mut s, 99, "12345", 10); // erased meanwhile; and no more than fits
        assert_eq!(s, "a-ññXb12");
    }

    #[test]
    fn shortcuts_work_under_any_layout() {
        let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
        // Needs the keyboard layouts of xkeyboard-config; not every build machine has them.
        let sym = |layout: &str, kc: u32| {
            let map = xkb::Keymap::new_from_names(&ctx, "evdev", "pc105", layout, "", None, xkb::KEYMAP_COMPILE_NO_FLAGS)?;
            let st = xkb::State::new(&map);
            Some(shortcut_sym(&st, kc, st.key_get_one_sym(kc.into())))
        };
        const KEY_1: u32 = 10;
        const KEY_C: u32 = 54;
        const KEY_K: u32 = 45;
        const KEY_V: u32 = 55;
        if sym("us", KEY_C).is_none() {
            eprintln!("skipped: no keyboard layouts installed");
            return;
        }
        for layout in ["us", "es", "ru", "gr", "ua", "il", "ru,us", "fr"] {
            assert_eq!(sym(layout, KEY_C), Some(K::c), "{layout}");
            assert_eq!(sym(layout, KEY_V), Some(K::v), "{layout}");
        }
        // The user's own Latin layout comes before the place of the key: Dvorak has T there.
        assert_eq!(sym("ru,us(dvorak)", KEY_K), Some(K::t));
        // Keys that are no letters stay what they are.
        assert_eq!(sym("ru", 36), Some(K::Return));
        assert_eq!(sym("ru", 22), Some(K::BackSpace));
        assert_eq!(sym("es", 47), Some(K::ntilde));
        for layout in ["us", "es", "ru", "fr", "cz"] {
            assert_eq!(quick_row(sym(layout, KEY_1).unwrap(), KEY_1, false), Some(0), "{layout}");
            assert_eq!(quick_row(sym(layout, 18).unwrap(), 18, false), Some(8), "{layout}");
        }
        assert_eq!(quick_row(K::exclam, KEY_1, true), None); // Cmd+Shift+1
        assert_eq!(quick_row(K::_0, 19, false), None);
        assert_eq!(quick_row(K::k, KEY_K, false), None);
        assert_eq!(quick_row(K::_3, 99, true), Some(2)); // as Hyprland forwards it
    }

    #[test]
    fn dead_keys_compose() {
        let ctx = xkb::Context::new(xkb::CONTEXT_NO_FLAGS);
        // Needs the locale data of libX11; not every build machine has it.
        let Some(mut c) = new_compose_state(&ctx) else { return };
        c.feed(K::dead_acute);
        assert_eq!(c.status(), compose::Status::Composing);
        c.feed(K::a);
        assert_eq!(c.status(), compose::Status::Composed);
        assert_eq!(c.utf8().as_deref(), Some("á"));
    }

    #[test]
    fn command_file_tolerates_garbage() {
        let p = std::env::temp_dir().join(format!("tinycast-cmd-{}", std::process::id()));
        fs::write(&p, "{\"seq\":3,\"action\":\"open\",\"extra\":1}").unwrap();
        let c = read_cmd_file(&p).unwrap();
        assert_eq!((c.seq, c.action.as_str(), c.mode.as_str()), (3, "open", ""));
        fs::write(&p, "{\"seq\":").unwrap();
        assert!(read_cmd_file(&p).is_none());
        let _ = fs::remove_file(&p);
    }
}
