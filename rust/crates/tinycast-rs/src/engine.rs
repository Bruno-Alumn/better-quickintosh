//! Native Rust search, calculator, snippets, clipboard, file search, WM, system actions & BYOK AI engine.

use chrono::{DateTime, Datelike, Local, NaiveDate, NaiveDateTime, Utc, Weekday};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{hash_map::Entry, HashMap, HashSet};
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::net::Shutdown;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime};

// "~/" paths are expanded by spawn_detached_cmd (and by /bin/sh for app exec lines).
const QUICKINTOSH: &str = "~/.local/share/quickintosh/bin/quickintosh";
const RICE_SHELL: &str = "~/.local/share/quickintosh/bin/rice-shell";
// wl-clipboard comes from the Quickintosh bundle, which is on the session PATH.
const WL_COPY_FALLBACK: &str = "wl-copy";
const WL_PASTE_FALLBACK: &str = "wl-paste";

pub fn home_dir() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

pub fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

/// Expand a leading "~/" to $HOME.
pub fn expand_home(p: &str) -> String {
    match p.strip_prefix("~/") {
        Some(rest) => home_dir().join(rest).to_string_lossy().into_owned(),
        None => p.to_string(),
    }
}

pub fn config_dir() -> PathBuf {
    home_dir().join(".config/tinycast-linux")
}

fn which_or(bin: &str, fallback: &str) -> String {
    if let Ok(path) = env::var("PATH") {
        for dir in path.split(':') {
            let cand = Path::new(dir).join(bin);
            if cand.is_file() {
                return cand.to_string_lossy().into_owned();
            }
        }
    }
    fallback.to_string()
}

pub fn copy_to_clipboard(text: &str) {
    let wl_copy = which_or("wl-copy", WL_COPY_FALLBACK);
    if let Ok(mut child) = Command::new(wl_copy)
        .args(["--type", "text/plain;charset=utf-8"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        // Large text does not fit the pipe buffer: never block the UI on wl-copy.
        let text = text.to_string();
        std::thread::spawn(move || {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(text.as_bytes());
            }
            let _ = child.wait();
        });
    }
}

pub fn read_clipboard() -> String {
    let wl_paste = which_or("wl-paste", WL_PASTE_FALLBACK);
    let Ok(mut child) = Command::new(wl_paste)
        .args(["--no-newline", "--type", "text/plain;charset=utf-8"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return String::new();
    };
    let mut stdout_pipe = child.stdout.take();
    let reader = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(ref mut out) = stdout_pipe {
            let _ = std::io::Read::read_to_end(out, &mut buf);
        }
        buf
    });
    let deadline = std::time::Instant::now() + std::time::Duration::from_millis(1200);
    let ok = loop {
        match child.try_wait() {
            Ok(Some(st)) => break st.success(),
            Ok(None) => {
                if std::time::Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    break false;
                }
                std::thread::sleep(std::time::Duration::from_millis(15));
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break false;
            }
        }
    };
    if !ok {
        return String::new();
    }
    reader
        .join()
        .ok()
        .map(|b| String::from_utf8_lossy(&b).into_owned())
        .unwrap_or_default()
}

fn curl_with_stdin_config(args: &[&str], config: &str) -> std::io::Result<std::process::Output> {
    let mut child = Command::new("curl")
        .arg("-K")
        .arg("-")
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(config.as_bytes());
    }
    child.wait_with_output()
}

fn curl_escape(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"").replace(['\r', '\n'], "")
}

fn spawn_detached_cmd(prog: &str, args: &[&str]) {
    let mut cmd = Command::new(expand_home(prog));
    cmd.args(args.iter().map(|a| expand_home(a)))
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
        std::thread::spawn(move || {
            let _ = child.wait();
        });
    }
}

fn spawn_detached_shell(shell_cmd: &str) {
    spawn_detached_cmd("/bin/sh", &["-c", shell_cmd]);
}

#[derive(Debug, Clone)]
pub struct AppEntry {
    pub id: String,
    pub name: String,
    pub exec: String,
    pub icon_path: String,
    pub wm_class: String,
    pub keywords: String,
    pub terminal: bool,
}

#[derive(Debug, Clone)]
pub struct CalcResult {
    pub expr: String,
    pub result: String,
    pub raw: String,
    pub subtitle: String,
    pub swatch: Option<[u8; 3]>,
}

#[derive(Debug, Clone)]
pub struct RowItem {
    pub id: String,
    pub section: String,
    pub title: String,
    pub subtitle: String,
    pub badge: String,
    pub icon_path: String,
    pub glyph: String,
    pub running: bool,
    pub action_label: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Snippet {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub keyword: String,
    pub content: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Quicklink {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub keyword: String,
    pub url: String,
}

#[derive(Debug, Clone, Default)]
pub struct ExecOutcome {
    pub close: bool,
    pub switch_mode: Option<String>,
    pub toast: Option<String>,
    pub shell_output: Option<String>,
    pub qr_display: Option<(String, String)>, // (title, payload)
    /// Slow work the UI thread must not wait for; main.rs runs it on a worker
    /// thread and shows the resulting outcome when it finishes.
    pub background: Option<BackgroundJob>,
    /// For the clipboard, unless the user has moved on before the job finished.
    pub copy: Option<String>,
}

#[derive(Debug, Clone)]
pub enum BackgroundJob {
    Shell(String),
    Define(String),
    EmptyTrash,
}

const SHELL_TIMEOUT: Duration = Duration::from_secs(30);
const MAX_OUTPUT: usize = 1 << 20;
const NO_OUTPUT: &str = "(no output)";

struct BoundedOutput {
    success: bool,
    timed_out: bool,
    stdout: String,
    stderr: String,
}

/// Run a command with a time limit and a cap on the output kept in memory.
fn run_bounded(mut cmd: Command, input: Option<String>, limit: Duration) -> std::io::Result<BoundedOutput> {
    let mut child = cmd
        .stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() })
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .spawn()?;
    if let (Some(text), Some(mut stdin)) = (input, child.stdin.take()) {
        std::thread::spawn(move || {
            let _ = stdin.write_all(text.as_bytes());
        });
    }
    // Drain the pipes on helper threads so a chatty command can't fill them and stall.
    fn drain(mut pipe: impl Read + Send + 'static) -> (Arc<Mutex<Vec<u8>>>, std::thread::JoinHandle<()>) {
        let kept = Arc::new(Mutex::new(Vec::new()));
        let sink = Arc::clone(&kept);
        let t = std::thread::spawn(move || {
            let mut buf = [0u8; 16 * 1024];
            while let Ok(n) = pipe.read(&mut buf) {
                if n == 0 {
                    break;
                }
                let mut v = sink.lock().unwrap();
                let room = MAX_OUTPUT.saturating_sub(v.len());
                v.extend_from_slice(&buf[..n.min(room)]);
            }
        });
        (kept, t)
    }
    let (out, out_t) = drain(child.stdout.take().expect("piped"));
    let (err, err_t) = drain(child.stderr.take().expect("piped"));
    let started = Instant::now();
    let mut timed_out = false;
    let success = loop {
        match child.try_wait()? {
            Some(st) => break st.success(),
            None if started.elapsed() >= limit => {
                // Kill the whole process group (the shell and anything it started).
                unsafe { libc::kill(-(child.id() as i32), libc::SIGKILL) };
                let _ = child.wait();
                timed_out = true;
                break false;
            }
            None => std::thread::sleep(Duration::from_millis(15)),
        }
    };
    // Something the command left in the background ("server &") may keep the
    // pipes open for ever: show what arrived so far.
    let grace = Instant::now() + Duration::from_millis(400);
    while !(out_t.is_finished() && err_t.is_finished()) && Instant::now() < grace {
        std::thread::sleep(Duration::from_millis(5));
    }
    let text = |v: &Mutex<Vec<u8>>| String::from_utf8_lossy(&v.lock().unwrap()).trim().to_string();
    Ok(BoundedOutput { success, timed_out, stdout: text(&out), stderr: text(&err) })
}

/// Remove ANSI escape sequences and control characters a terminal would act on.
fn strip_terminal_codes(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut it = s.chars().peekable();
    while let Some(c) = it.next() {
        match c {
            '\x1b' => match it.next() {
                // CSI: parameters, then one final byte in '@'..='~'
                Some('[') => while it.next().is_some_and(|c| !('@'..='~').contains(&c)) {},
                // OSC (titles, links): until BEL or ESC backslash
                Some(']') => {
                    while let Some(c) = it.next() {
                        if c == '\x07' {
                            break;
                        }
                        if c == '\x1b' {
                            it.next();
                            break;
                        }
                    }
                }
                _ => {}
            },
            '\n' | '\t' => out.push(c),
            c if c.is_control() => {}
            c => out.push(c),
        }
    }
    out
}

/// Run a typed shell command with no stdin and a 30 s limit.
fn run_shell_bounded(cmd_str: &str, limit: Duration) -> String {
    let mut cmd = Command::new("/bin/sh");
    cmd.args(["-c", cmd_str]);
    let res = match run_bounded(cmd, None, limit) {
        Ok(o) => o,
        Err(e) => return e.to_string(),
    };
    let mut out = strip_terminal_codes(if res.stdout.is_empty() { &res.stderr } else { &res.stdout });
    // Why a command failed is usually on stderr, also after some normal output.
    if !res.success && !res.stdout.is_empty() && !res.stderr.is_empty() {
        out.push('\n');
        out.push_str(&strip_terminal_codes(&res.stderr));
    }
    if out.is_empty() {
        out = NO_OUTPUT.into();
    }
    if res.timed_out {
        out.push_str(&format!("\n(stopped after {} s)", limit.as_secs()));
    } else if !res.success {
        out.push_str("\n(command failed)");
    }
    out
}

/// Question to ask before running something that cannot be undone.
pub fn confirm_prompt(item_id: &str) -> Option<&'static str> {
    match item_id {
        "sys:empty_trash" => Some("Press Enter again to erase the Trash"),
        "sys:reboot" => Some("Press Enter again to restart"),
        "sys:poweroff" => Some("Press Enter again to shut down"),
        _ => None,
    }
}

/// Returns how many entries could not be removed.
fn empty_trash(trash: &Path) -> usize {
    let (files, info) = (trash.join("files"), trash.join("info"));
    let entries = |dir: &Path| fs::read_dir(dir).into_iter().flatten().flatten().collect::<Vec<_>>();
    let mut failed = 0;
    for e in entries(&files) {
        failed += remove_any(&e).is_err() as usize;
    }
    // An item that is still there keeps its .trashinfo: without it no file manager
    // shows it or knows where it came from.
    for e in entries(&info) {
        let name = e.file_name();
        let item = Path::new(&name).with_extension("");
        if Path::new(&name).extension().is_some_and(|x| x == "trashinfo")
            && fs::symlink_metadata(files.join(item)).is_ok()
        {
            continue;
        }
        failed += remove_any(&e).is_err() as usize;
    }
    failed
}

fn remove_any(e: &fs::DirEntry) -> std::io::Result<()> {
    // file_type() does not follow links: a trashed link to a folder is only a link.
    if !e.file_type()?.is_dir() {
        return fs::remove_file(e.path());
    }
    fs::remove_dir_all(e.path()).or_else(|_| {
        // Read-only folders (a Go module cache, for example) can't be emptied as they are.
        make_dirs_writable(&e.path());
        fs::remove_dir_all(e.path())
    })
}

/// `dir` must be a real directory; links below it are not followed.
fn make_dirs_writable(dir: &Path) {
    let _ = fs::set_permissions(dir, fs::Permissions::from_mode(0o700));
    for e in fs::read_dir(dir).into_iter().flatten().flatten() {
        if e.file_type().is_ok_and(|t| t.is_dir()) {
            make_dirs_writable(&e.path());
        }
    }
}

/// Runs on a worker thread (see main.rs).
pub fn run_background_job(job: BackgroundJob) -> ExecOutcome {
    match job {
        BackgroundJob::Shell(cmd) => {
            let out = run_shell_bounded(&cmd, SHELL_TIMEOUT);
            let copy = !out.starts_with(NO_OUTPUT);
            ExecOutcome {
                shell_output: Some(out.chars().take(64_000).collect()),
                toast: copy.then(|| "Output copied to clipboard".into()),
                copy: copy.then_some(out),
                ..Default::default()
            }
        }
        BackgroundJob::Define(word) => {
            let def = lookup_definition(&word);
            ExecOutcome {
                toast: def.is_ok().then(|| "Definition copied".into()),
                copy: def.as_ref().ok().cloned(),
                shell_output: Some(def.unwrap_or_else(|e| e)),
                ..Default::default()
            }
        }
        BackgroundJob::EmptyTrash => {
            let failed = empty_trash(&home_dir().join(".local/share/Trash"));
            ExecOutcome {
                toast: Some(match failed {
                    0 => "Trash emptied".into(),
                    n => format!("{n} item(s) could not be erased"),
                }),
                ..Default::default()
            }
        }
    }
}

#[derive(Debug, Clone)]
pub struct ProcInfo {
    pub pid: u32,
    pub comm: String,
    pub display_name: String,
    pub cmdline: String,
    pub rss_kb: u64,
    pub cpu_pct: f32,
    pub icon_path: String,
}

/// Directories with .desktop files and when each last changed.
type AppDirStamp = Vec<(PathBuf, Option<SystemTime>)>;

pub struct Engine {
    pub apps: Vec<AppEntry>,
    app_dirs: AppDirStamp,
    icon_cache: HashMap<String, String>,
    pub tailclip_port: u16,
    pub clients: Vec<Value>,
    pub tailclip_cache: Vec<Value>,
    pub processes: Vec<ProcInfo>,
    prev_cpu_total: u64,
    prev_proc_ticks: HashMap<u32, u64>,
    last_proc_scan: Option<Instant>,
}

impl Engine {
    pub fn new() -> Self {
        ensure_defaults();
        let tailclip_port = env::var("TAILCLIP_PORT")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(8787);
        let mut eng = Self {
            apps: Vec::new(),
            app_dirs: Vec::new(),
            icon_cache: HashMap::new(),
            tailclip_port,
            clients: Vec::new(),
            tailclip_cache: Vec::new(),
            processes: Vec::new(),
            prev_cpu_total: 0,
            prev_proc_ticks: HashMap::new(),
            last_proc_scan: None,
        };
        eng.refresh_apps();
        eng.refresh_clients();
        maybe_refresh_fx_rates_bg();
        eng
    }

    pub fn refresh_clients(&mut self) {
        self.clients = hypr_clients();
    }

    pub fn remove_client_by_addr(&mut self, addr: &str) {
        self.clients
            .retain(|c| c.get("address").and_then(|v| v.as_str()) != Some(addr));
    }

    pub fn refresh_processes(&mut self) {
        self.processes = scan_processes(
            &self.apps,
            &mut self.prev_cpu_total,
            &mut self.prev_proc_ticks,
        );
        self.last_proc_scan = Some(Instant::now());
    }

    pub fn match_app_icon(&self, class: &str, hint: &str) -> String {
        let cls = class.trim().to_lowercase();
        let hnt = hint.trim().to_lowercase();
        if !cls.is_empty() {
            for app in &self.apps {
                if app.icon_path.is_empty() {
                    continue;
                }
                let stem = app.id.strip_prefix("app:").unwrap_or(&app.id).to_lowercase();
                if app.wm_class == cls || app.name.to_lowercase() == cls || stem == cls {
                    return app.icon_path.clone();
                }
            }
            if cls.len() >= 3 {
                for app in &self.apps {
                    if app.icon_path.is_empty() {
                        continue;
                    }
                    let nm = app.name.to_lowercase();
                    if (!app.wm_class.is_empty()
                        && (app.wm_class.contains(&cls) || cls.contains(&app.wm_class)))
                        || nm.contains(&cls)
                        || cls.contains(&nm)
                    {
                        return app.icon_path.clone();
                    }
                }
            }
        }
        if !hnt.is_empty() {
            let base = Path::new(&hnt)
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or(&hnt);
            if base.len() >= 3 {
                for app in &self.apps {
                    if app.icon_path.is_empty() {
                        continue;
                    }
                    let nm = app.name.to_lowercase();
                    if app.wm_class == base
                        || nm == base
                        || (!app.wm_class.is_empty() && app.wm_class.contains(base))
                        || app.exec.to_lowercase().contains(base)
                    {
                        return app.icon_path.clone();
                    }
                }
            }
        }
        String::new()
    }

    fn resolve_icon(&mut self, icon_name: &str) -> String {
        if icon_name.is_empty() {
            return String::new();
        }
        if let Some(hit) = self.icon_cache.get(icon_name) {
            return hit.clone();
        }
        let p = Path::new(icon_name);
        if p.is_absolute() && p.is_file() {
            let s = p.to_string_lossy().into_owned();
            self.icon_cache.insert(icon_name.into(), s.clone());
            return s;
        }
        let home = home_dir();
        let search_dirs = [
            home.join(".local/share/icons/hicolor/256x256/apps"),
            home.join(".local/share/icons/hicolor/128x128/apps"),
            home.join(".local/share/icons/hicolor/scalable/apps"),
            PathBuf::from("/usr/share/icons/Papirus-Dark/48x48/apps"),
            PathBuf::from("/usr/share/icons/Papirus-Dark/64x64/apps"),
            PathBuf::from("/usr/share/icons/hicolor/256x256/apps"),
            PathBuf::from("/usr/share/icons/hicolor/128x128/apps"),
            PathBuf::from("/usr/share/icons/hicolor/scalable/apps"),
            PathBuf::from("/usr/share/icons/hicolor/48x48/apps"),
            PathBuf::from("/usr/share/pixmaps"),
        ];
        for d in &search_dirs {
            if !d.is_dir() {
                continue;
            }
            for ext in ["", ".png", ".svg"] {
                let cand = d.join(format!("{}{}", icon_name, ext));
                if cand.is_file() {
                    let s = cand.to_string_lossy().into_owned();
                    self.icon_cache.insert(icon_name.into(), s.clone());
                    return s;
                }
            }
        }
        self.icon_cache.insert(icon_name.into(), String::new());
        String::new()
    }

    /// Notice installed and removed applications: compares a dozen directory
    /// times and only re-reads the .desktop files when one of them changed.
    pub fn refresh_apps_if_changed(&mut self) {
        if stamp_dirs(app_dirs()) != self.app_dirs {
            self.refresh_apps();
        }
    }

    pub fn refresh_apps(&mut self) {
        self.app_dirs = stamp_dirs(app_dirs());
        // An icon that was missing before may have been installed since.
        self.icon_cache.retain(|_, path| !path.is_empty());

        let mut seen: HashMap<String, AppEntry> = HashMap::new();
        // The same file name in a directory with higher precedence replaces the
        // whole entry, also when it only says "NoDisplay=true".
        let mut seen_files: HashSet<std::ffi::OsString> = HashSet::new();
        let dirs = self.app_dirs.clone();
        for (d, _) in &dirs {
            let Ok(rd) = fs::read_dir(d) else { continue };
            let mut files: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("desktop"))
                .collect();
            files.sort();
            for f in files {
                if !f.file_name().is_some_and(|n| seen_files.insert(n.to_owned())) {
                    continue;
                }
                let Ok(content) = fs::read(&f).map(|b| String::from_utf8_lossy(&b).into_owned()) else {
                    continue;
                };
                if let Some(mut entry) = parse_desktop_file(&f, &content) {
                    if let Entry::Vacant(slot) = seen.entry(entry.name.to_lowercase()) {
                        entry.icon_path = self.resolve_icon(&entry.icon_path);
                        slot.insert(entry);
                    }
                }
            }
        }

        let extras = [
            (
                "Ghostty",
                "env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty --gtk-single-instance=true".to_string(),
                "com.mitchellh.ghostty",
                "com.mitchellh.ghostty",
            ),
            (
                "Finder",
                "quickintosh-finder".to_string(),
                "system-file-manager",
                "org.gnome.nautilus",
            ),
            (
                "Quickintosh Settings",
                format!("{} ipc call rice settings", QUICKINTOSH),
                "preferences-system",
                "org.quickshell",
            ),
        ];
        for (nm, cmd, ic, wmc) in extras {
            if let Entry::Vacant(slot) = seen.entry(nm.to_lowercase()) {
                let icon_path = self.resolve_icon(ic);
                slot.insert(AppEntry {
                    id: format!("app:{}", nm.to_lowercase().replace(' ', "-")),
                    name: nm.into(),
                    exec: cmd,
                    icon_path,
                    wm_class: wmc.into(),
                    keywords: String::new(),
                    terminal: false,
                });
            }
        }
        let mut list: Vec<AppEntry> = seen.into_values().collect();
        list.sort_by_cached_key(|a| a.name.to_lowercase());
        self.apps = list;
    }

    pub fn load_notes(&self) -> String {
        fs::read(config_dir().join("notes.md"))
            .map(|b| String::from_utf8_lossy(&b).into_owned())
            .unwrap_or_default()
    }

    pub fn save_notes(&self, text: &str) -> std::io::Result<()> {
        write_atomic(&config_dir().join("notes.md"), text.as_bytes())
    }

    pub fn toggle_favorite(&self, app_name: &str) -> bool {
        let p = config_dir().join("favorites.json");
        let mut favs: Vec<String> = read_json_for_update(&p);
        let pinned = if let Some(pos) = favs.iter().position(|x| x == app_name) {
            favs.remove(pos);
            false
        } else {
            favs.insert(0, app_name.to_string());
            true
        };
        write_json(&p, &favs);
        pinned
    }

    pub fn search(&mut self, query: &str, mode: &str) -> (Option<CalcResult>, Vec<RowItem>) {
        let qs = query.trim();

        if mode == "clipboard" {
            let mut rows = Vec::new();
            for it in &self.tailclip_cache {
                let kind = it.get("kind").and_then(|v| v.as_str()).unwrap_or("text");
                let id = it.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let device = it.get("device").and_then(|v| v.as_str()).unwrap_or("");
                let platform = it.get("platform").and_then(|v| v.as_str()).unwrap_or("");
                let title = if kind == "text" {
                    it.get("preview")
                        .and_then(|v| v.as_str())
                        .unwrap_or("(empty)")
                        .replace('\n', " ")
                        .chars()
                        .take(86)
                        .collect::<String>()
                } else {
                    it.get("filename")
                        .and_then(|v| v.as_str())
                        .unwrap_or("File")
                        .to_string()
                };
                if !qs.is_empty() && fuzzy_score(qs, &format!("{} {}", title, device)) == 0 {
                    continue;
                }
                rows.push(RowItem {
                    id: format!("clip:{}", id),
                    section: "TailClip History".into(),
                    title: if title.is_empty() { "(empty)".into() } else { title },
                    subtitle: format!("{} ({})", device, platform),
                    badge: capitalize(kind),
                    icon_path: String::new(),
                    glyph: match kind {
                        "image" => "IMG".into(),
                        "file" => "FILE".into(),
                        _ => "CLIP".into(),
                    },
                    running: false,
                    action_label: if kind == "text" {
                        "Copy to Clipboard".into()
                    } else {
                        "Download & Copy".into()
                    },
                });
                if rows.len() >= 30 {
                    break;
                }
            }
            return (None, rows);
        }

        if mode == "snippets" {
            let snips: Vec<Snippet> = read_json_list(&config_dir().join("snippets.json"));
            let mut rows = Vec::new();
            for s in snips {
                let hay = format!("{} {} {}", s.name, s.keyword, s.content);
                if !qs.is_empty() && fuzzy_score(qs, &hay) == 0 {
                    continue;
                }
                let preview: String = s.content.replace('\n', " ").chars().take(52).collect();
                rows.push(RowItem {
                    id: format!("snip:{}", s.id),
                    section: "Snippets".into(),
                    title: s.name,
                    subtitle: format!("{} · {}", s.keyword, preview),
                    badge: "Snippet".into(),
                    icon_path: String::new(),
                    glyph: "SNIP".into(),
                    running: false,
                    action_label: "Copy Snippet".into(),
                });
            }
            return (None, rows);
        }

        if mode == "windows" || (mode == "root" && qs.to_lowercase().starts_with("w ")) {
            let wq = if mode == "windows" {
                qs
            } else {
                qs[2..].trim()
            };
            let mut mapped: Vec<&Value> = self
                .clients
                .iter()
                .filter(|c| c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true))
                .collect();
            mapped.sort_by_key(|c| {
                c.get("focusHistoryID")
                    .and_then(|v| v.as_i64())
                    .unwrap_or(i64::MAX)
            });
            let mut rows = Vec::new();
            for c in mapped {
                let addr = c.get("address").and_then(|v| v.as_str()).unwrap_or("");
                if addr.is_empty() {
                    continue;
                }
                let t = c.get("title").and_then(|v| v.as_str()).unwrap_or("");
                let cls = c.get("class").and_then(|v| v.as_str()).unwrap_or("");
                let ws_id = c
                    .get("workspace")
                    .and_then(|w| w.get("id"))
                    .and_then(|v| v.as_i64())
                    .unwrap_or(0);
                let ws_name = c
                    .get("workspace")
                    .and_then(|w| w.get("name"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("");
                let ws_badge = if ws_id < 0 || ws_name.starts_with("special:") {
                    "Special".to_string()
                } else if ws_id > 0 {
                    format!("WS {}", ws_id)
                } else if !ws_name.is_empty() {
                    format!("WS {}", ws_name)
                } else {
                    "Window".to_string()
                };
                if !wq.is_empty()
                    && fuzzy_score(wq, &format!("{} {} {}", t, cls, ws_badge)) == 0
                {
                    continue;
                }
                let short_t: String = if t.is_empty() {
                    cls.into()
                } else {
                    t.chars().take(64).collect()
                };
                let icon_path = self.match_app_icon(cls, t);
                rows.push(RowItem {
                    id: format!("win:{}", addr),
                    section: "Open Windows".into(),
                    title: short_t,
                    subtitle: cls.into(),
                    badge: ws_badge,
                    icon_path,
                    glyph: "WIN".into(),
                    running: true,
                    action_label: "Focus Window".into(),
                });
            }
            return (None, rows);
        }

        let low_qs = qs.to_lowercase();
        if mode == "kill"
            || (mode == "root" && (low_qs.starts_with("kill ") || low_qs.starts_with("fq ")))
        {
            let kq = if mode == "kill" {
                qs
            } else if low_qs.starts_with("kill ") {
                qs[5..].trim()
            } else {
                qs[3..].trim()
            };
            let stale = self
                .last_proc_scan
                .map(|t| t.elapsed() >= Duration::from_millis(900))
                .unwrap_or(true);
            if stale {
                self.refresh_processes();
            }
            let mut rows = Vec::new();
            for p in &self.processes {
                if !process_matches(p, kq) {
                    continue;
                }
                let rss_mb = p.rss_kb / 1024;
                rows.push(RowItem {
                    id: format!("kill:{}", p.pid),
                    section: "Force Quit (Enter: Quit · Shift+Enter: Force Kill)".into(),
                    title: p.display_name.clone(),
                    subtitle: format!("PID {} · {} MB · {:.1}% CPU", p.pid, rss_mb, p.cpu_pct),
                    badge: if p.cpu_pct >= 1.0 {
                        format!("{:.1}% CPU", p.cpu_pct)
                    } else {
                        format!("{} MB", rss_mb)
                    },
                    icon_path: p.icon_path.clone(),
                    glyph: "KILL".into(),
                    running: true,
                    action_label: "Quit (SIGTERM)".into(),
                });
                if rows.len() >= 40 {
                    break;
                }
            }
            return (None, rows);
        }

        if let Some(fq) = file_search_query(qs, mode) {
            return (None, search_files(fq, 25));
        }

        if qs.starts_with("$ ") || qs.starts_with("> ") {
            let cmd_str = qs[2..].trim();
            return (
                None,
                vec![RowItem {
                    id: format!("shell:{}", cmd_str),
                    section: "Shell Command".into(),
                    title: if cmd_str.is_empty() {
                        "Type a shell command...".into()
                    } else {
                        cmd_str.into()
                    },
                    subtitle: "Run command and copy output to clipboard".into(),
                    badge: "Shell".into(),
                    icon_path: String::new(),
                    glyph: "SH".into(),
                    running: false,
                    action_label: "Run Command".into(),
                }],
            );
        }

        if let Some(qr_arg) = qs.to_lowercase().strip_prefix("qr ") {
            let payload = qs[3..].trim();
            if !payload.is_empty() {
                let _ = qr_arg;
                return (
                    None,
                    vec![RowItem {
                        id: format!("qr:{}", payload),
                        section: "QR Code".into(),
                        title: format!("Generate QR Code for \"{}\"", payload.chars().take(48).collect::<String>()),
                        subtitle: "Scan instantly with your phone camera".into(),
                        badge: "QR Code".into(),
                        icon_path: String::new(),
                        glyph: "WEB".into(),
                        running: false,
                        action_label: "Show QR Code".into(),
                    }],
                );
            }
        }

        if let Some(f_arg) = qs.to_lowercase().strip_prefix("fan ") {
            let arg = f_arg.trim();
            if !arg.is_empty() {
                if let Ok(pct) = arg.trim_end_matches('%').parse::<u8>() {
                    if pct <= 100 {
                        return (
                            None,
                            vec![RowItem {
                                id: format!("fan:{}", pct),
                                section: "Fan Speed Control".into(),
                                title: format!("Set Fan Speed to {}%", pct),
                                subtitle: "Locks target fan speed (93°C hardware failsafe always active)".into(),
                                badge: "Cooling".into(),
                                icon_path: String::new(),
                                glyph: "SYS".into(),
                                running: false,
                                action_label: "Set Speed".into(),
                            }],
                        );
                    }
                } else if matches!(arg, "auto" | "max" | "boost" | "silent" | "balanced" | "performance") {
                    let norm = if arg == "boost" { "max" } else { arg };
                    return (
                        None,
                        vec![RowItem {
                            id: format!("fan:{}", norm),
                            section: "Fan Curve & Mode".into(),
                            title: format!("Switch Fan Mode -> {}", capitalize(norm)),
                            subtitle: "Applies HP ENVY fan curve & RAPL envelope immediately".into(),
                            badge: "Cooling".into(),
                            icon_path: String::new(),
                            glyph: "SYS".into(),
                            running: false,
                            action_label: "Apply Curve".into(),
                        }],
                    );
                }
            }
        }

        if let Some(t_arg) = qs.to_lowercase().strip_prefix("timer ") {
            let rest = qs[6..].trim();
            if let Some((secs, label)) = parse_timer_spec(rest) {
                let _ = t_arg;
                return (
                    None,
                    vec![RowItem {
                        id: format!("timer:{}:{}", secs, label),
                        section: "Timer".into(),
                        title: format!("Start {} timer{}", format_duration(secs), if label.is_empty() { String::new() } else { format!(" · {}", label) }),
                        subtitle: "Rings with chime & notification when done".into(),
                        badge: "Timer".into(),
                        icon_path: String::new(),
                        glyph: "SYS".into(),
                        running: false,
                        action_label: "Start Timer".into(),
                    }],
                );
            }
        }

        if let Some(emoji_q) = qs.strip_prefix(':') {
            let eq = emoji_q.trim().to_lowercase();
            let mut rows = Vec::new();
            for &(code, name, ch, kw) in EMOJI_LIST {
                let hay = format!("{} {} {}", code, name, kw);
                if !eq.is_empty() && fuzzy_score(&eq, &hay) == 0 {
                    continue;
                }
                rows.push(RowItem {
                    id: format!("emoji:{}:{}", ch, name),
                    section: "Emoji Picker (Enter copies emoji)".into(),
                    title: format!(":{}:  {}", code, name),
                    subtitle: kw.into(),
                    badge: "Emoji".into(),
                    icon_path: String::new(),
                    glyph: "AI".into(),
                    running: false,
                    action_label: "Copy Emoji".into(),
                });
                if rows.len() >= 24 {
                    break;
                }
            }
            return (None, rows);
        }

        if let Some(word) = qs.to_lowercase().strip_prefix("define ") {
            let w = word.trim();
            if !w.is_empty() {
                return (
                    None,
                    vec![RowItem {
                        id: format!("define:{}", w),
                        section: "Dictionary".into(),
                        title: format!("Define \"{}\"", w),
                        subtitle: "Look up English definition inline".into(),
                        badge: "Dictionary".into(),
                        icon_path: String::new(),
                        glyph: "NOTE".into(),
                        running: false,
                        action_label: "Look Up".into(),
                    }],
                );
            }
        }

        // Root unified search
        let calc = try_calculate(qs);
        let fav_vec: Vec<String> = read_json(&config_dir().join("favorites.json")).unwrap_or_default();
        let favs: HashSet<String> = fav_vec.into_iter().collect();
        let usage: HashMap<String, i32> = read_json(&config_dir().join("usage.json")).unwrap_or_default();
        let running_classes: HashSet<String> = self
            .clients
            .iter()
            .filter_map(|c| c.get("class").and_then(|v| v.as_str()).map(|s| s.to_lowercase()))
            .collect();

        if qs.is_empty() {
            let mut rows = Vec::new();
            for (ends_at, label, rem) in active_timers() {
                rows.push(RowItem {
                    id: format!("timer_cancel:{}", ends_at),
                    section: "Active Timers".into(),
                    title: format!("{} · {} left", label, format_mm_ss(rem)),
                    subtitle: "Press Enter to cancel timer".into(),
                    badge: "Timer".into(),
                    icon_path: String::new(),
                    glyph: "SYS".into(),
                    running: true,
                    action_label: "Cancel Timer".into(),
                });
            }
            for app in &self.apps {
                if favs.contains(&app.name) {
                    rows.push(RowItem {
                        id: app.id.clone(),
                        section: "Favorites".into(),
                        title: app.name.clone(),
                        subtitle: String::new(),
                        badge: "Application".into(),
                        icon_path: app.icon_path.clone(),
                        glyph: "APP".into(),
                        running: running_classes.contains(&app.wm_class),
                        action_label: "Open Application".into(),
                    });
                }
            }
            for &(cid, title, sub, badge, glyph) in SYSTEM_COMMANDS.iter().take(8) {
                rows.push(RowItem {
                    id: cid.into(),
                    section: "Suggestions".into(),
                    title: title.into(),
                    subtitle: sub.into(),
                    badge: badge.into(),
                    icon_path: String::new(),
                    glyph: glyph.into(),
                    running: false,
                    action_label: "Run Command".into(),
                });
            }
            for &(wid, title, sub, glyph) in WM_COMMANDS.iter().take(4) {
                rows.push(RowItem {
                    id: wid.into(),
                    section: "Window Management".into(),
                    title: title.into(),
                    subtitle: sub.into(),
                    badge: "Window".into(),
                    icon_path: String::new(),
                    glyph: glyph.into(),
                    running: false,
                    action_label: "Snap Window".into(),
                });
            }
            rows.truncate(18);
            return (None, rows);
        }

        let mut scored: Vec<(i32, RowItem)> = Vec::new();

        // 1. Open Windows
        for c in &self.clients {
            if !c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true) {
                continue;
            }
            let t = c.get("title").and_then(|v| v.as_str()).unwrap_or("");
            let cls = c.get("class").and_then(|v| v.as_str()).unwrap_or("");
            let addr = c.get("address").and_then(|v| v.as_str()).unwrap_or("");
            let sc = fuzzy_score(qs, t).max(fuzzy_score(qs, cls));
            if sc > 0 && !addr.is_empty() {
                let short_t: String = if t.is_empty() {
                    cls.into()
                } else {
                    t.chars().take(68).collect()
                };
                let icon_path = self.match_app_icon(cls, t);
                scored.push((
                    sc + 40,
                    RowItem {
                        id: format!("win:{}", addr),
                        section: "Open Windows".into(),
                        title: short_t,
                        subtitle: cls.into(),
                        badge: "Window".into(),
                        icon_path,
                        glyph: "WIN".into(),
                        running: true,
                        action_label: "Focus Window".into(),
                    },
                ));
            }
        }

        // 2. Applications
        for app in &self.apps {
            let sc = fuzzy_score(qs, &app.name).max(fuzzy_score(qs, &app.keywords) / 2);
            if sc > 0 {
                let boost = if favs.contains(&app.name) { 120 } else { 0 }
                    + (usage.get(&app.id).copied().unwrap_or(0) * 15).min(150);
                scored.push((
                    sc + boost,
                    RowItem {
                        id: app.id.clone(),
                        section: "Applications".into(),
                        title: app.name.clone(),
                        subtitle: String::new(),
                        badge: "Application".into(),
                        icon_path: app.icon_path.clone(),
                        glyph: "APP".into(),
                        running: running_classes.contains(&app.wm_class),
                        action_label: "Open Application".into(),
                    },
                ));
            }
        }

        // 3. System commands
        for &(cid, title, sub, badge, glyph) in SYSTEM_COMMANDS {
            let sc = fuzzy_score(qs, title).max(fuzzy_score(qs, sub) / 2);
            if sc > 0 {
                scored.push((
                    sc + 20,
                    RowItem {
                        id: cid.into(),
                        section: "Commands".into(),
                        title: title.into(),
                        subtitle: sub.into(),
                        badge: badge.into(),
                        icon_path: String::new(),
                        glyph: glyph.into(),
                        running: false,
                        action_label: "Run Command".into(),
                    },
                ));
            }
        }

        // 4. Window management
        for &(wid, title, sub, glyph) in WM_COMMANDS {
            let sc = fuzzy_score(qs, title).max(fuzzy_score(qs, &format!("window {}", sub)) / 2);
            if sc > 0 {
                scored.push((
                    sc,
                    RowItem {
                        id: wid.into(),
                        section: "Window Management".into(),
                        title: title.into(),
                        subtitle: sub.into(),
                        badge: "Window".into(),
                        icon_path: String::new(),
                        glyph: glyph.into(),
                        running: false,
                        action_label: "Snap Window".into(),
                    },
                ));
            }
        }

        // 5. Snippets
        let snips: Vec<Snippet> = read_json_list(&config_dir().join("snippets.json"));
        for s in snips {
            let kw_sc = if !s.keyword.is_empty() && fuzzy_score(qs, &s.keyword) > 0 {
                fuzzy_score(qs, &s.keyword) + 50
            } else {
                0
            };
            let sc = fuzzy_score(qs, &s.name).max(kw_sc);
            if sc > 0 {
                scored.push((
                    sc,
                    RowItem {
                        id: format!("snip:{}", s.id),
                        section: "Snippets".into(),
                        title: s.name,
                        subtitle: s.keyword,
                        badge: "Snippet".into(),
                        icon_path: String::new(),
                        glyph: "SNIP".into(),
                        running: false,
                        action_label: "Copy Snippet".into(),
                    },
                ));
            }
        }

        // 6. Quicklinks
        let qlinks: Vec<Quicklink> = read_json_list(&config_dir().join("quicklinks.json"));
        let split_kw = qs.split_once(' ');
        for ql in qlinks {
            let kw = ql.keyword.to_lowercase();
            if let Some((prefix, rest)) = split_kw {
                if prefix.to_lowercase() == kw && !rest.trim().is_empty() {
                    scored.push((
                        950,
                        RowItem {
                            id: format!("ql:{}:{}", ql.id, rest.trim()),
                            section: "Quicklinks".into(),
                            title: format!("{}: {}", ql.name, rest.trim()),
                            subtitle: ql.url,
                            badge: "Quicklink".into(),
                            icon_path: String::new(),
                            glyph: "WEB".into(),
                            running: false,
                            action_label: "Open Link".into(),
                        },
                    ));
                    continue;
                }
            }
            let sc = fuzzy_score(qs, &ql.name);
            if sc > 0 {
                scored.push((
                    sc,
                    RowItem {
                        id: format!("ql:{}:{}", ql.id, qs),
                        section: "Quicklinks".into(),
                        title: ql.name,
                        subtitle: format!("Keyword: {}", kw),
                        badge: "Quicklink".into(),
                        icon_path: String::new(),
                        glyph: "WEB".into(),
                        running: false,
                        action_label: "Open Link".into(),
                    },
                ));
            }
        }

        if let Some((url, certain)) = as_web_address(qs) {
            scored.push((
                if certain { 2000 } else { 300 },
                RowItem {
                    id: format!("url:{url}"),
                    section: "Web".into(),
                    title: format!("Open {qs}"),
                    subtitle: "Opens in default browser".into(),
                    badge: "Web".into(),
                    icon_path: String::new(),
                    glyph: "WEB".into(),
                    running: false,
                    action_label: "Open Link".into(),
                },
            ));
        }

        if calc.is_none() && qs.len() >= 2 {
            scored.push((
                5,
                RowItem {
                    id: format!("ql:ql-google:{}", qs),
                    section: "Web".into(),
                    title: format!("Search Google for \"{}\"", qs),
                    subtitle: "Opens in default browser".into(),
                    badge: "Web".into(),
                    icon_path: String::new(),
                    glyph: "WEB".into(),
                    running: false,
                    action_label: "Search Web".into(),
                },
            ));
        }

        scored.sort_by_key(|r| std::cmp::Reverse(r.0));
        let rows: Vec<RowItem> = scored.into_iter().take(22).map(|(_, r)| r).collect();
        (calc, rows)
    }

    pub fn execute(&mut self, item_id: &str, extra: &str) -> ExecOutcome {
        if item_id.starts_with("app:") {
            let p = config_dir().join("usage.json");
            let mut usage: HashMap<String, i32> = read_json_for_update(&p);
            *usage.entry(item_id.to_string()).or_insert(0) += 1;
            write_json(&p, &usage);
        }

        if item_id == "calc:copy" {
            copy_to_clipboard(extra);
            return ExecOutcome {
                close: true,
                toast: Some(format!("Copied {}", extra)),
                ..Default::default()
            };
        }

        if let Some(m) = item_id.strip_prefix("mode:") {
            return ExecOutcome {
                switch_mode: Some(m.into()),
                ..Default::default()
            };
        }

        if item_id.starts_with("app:") {
            if let Some(app) = self.apps.iter().find(|a| a.id == item_id) {
                let base_cmd = if app.terminal {
                    format!("env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty -e {}", app.exec)
                } else {
                    app.exec.clone()
                };
                let cmd = if extra == "mx250" {
                    format!("DRI_PRIME=1 {}", base_cmd)
                } else {
                    base_cmd
                };
                spawn_detached_shell(&cmd);
                return ExecOutcome {
                    close: true,
                    toast: if extra == "mx250" {
                        Some(format!("Launched {} on NVIDIA MX250", app.name))
                    } else {
                        None
                    },
                    ..Default::default()
                };
            }
            return ExecOutcome::default();
        }

        if let Some(addr) = item_id.strip_prefix("win:") {
            let addr_valid = addr.starts_with("0x")
                && addr.len() > 2
                && addr[2..].bytes().all(|b| b.is_ascii_hexdigit());
            if !addr_valid {
                return ExecOutcome {
                    toast: Some("Invalid window address".into()),
                    ..Default::default()
                };
            }
            let sel_json = serde_json::to_string(&format!("address:{addr}")).unwrap_or_default();
            if extra == "close_win" {
                if hypr_dispatch_lua(&format!("hl.dsp.window.close({{ window = {sel_json} }})")) {
                    self.remove_client_by_addr(addr);
                    return ExecOutcome {
                        close: false,
                        toast: Some("Closed window".into()),
                        ..Default::default()
                    };
                }
                return ExecOutcome {
                    close: false,
                    toast: Some("Failed to close window".into()),
                    ..Default::default()
                };
            }
            let focus_lua = focus_window_lua(addr);
            if hypr_eval_lua(&focus_lua) {
                return ExecOutcome { close: true, ..Default::default() };
            }
            return ExecOutcome {
                close: false,
                toast: Some("Could not focus window".into()),
                ..Default::default()
            };
        }

        if let Some(pid_s) = item_id.strip_prefix("kill:") {
            if let Ok(pid) = pid_s.parse::<u32>() {
                // Killing the compositor or the shell ends the whole session.
                let comm = std::fs::read_to_string(format!("/proc/{pid}/comm")).unwrap_or_default();
                let comm = comm.trim();
                let listed = self.processes.iter().find(|p| p.pid == pid);
                if comm.is_empty() || listed.is_some_and(|p| p.comm != comm) {
                    // Exited since the list was drawn; the PID may belong to someone else now.
                    return ExecOutcome {
                        toast: Some("That process has already quit".into()),
                        ..Default::default()
                    };
                }
                if pid <= 1 || pid == std::process::id() || is_session_process(comm) || started_the_session(pid) {
                    return ExecOutcome {
                        toast: Some(format!("{} is part of the desktop and can't be force quit", comm)),
                        ..Default::default()
                    };
                }
                let pname = self
                    .processes
                    .iter()
                    .find(|p| p.pid == pid)
                    .map(|p| p.display_name.clone())
                    .unwrap_or_else(|| format!("PID {}", pid));
                let is_force = extra == "sigkill";
                let sig = if is_force { libc::SIGKILL } else { libc::SIGTERM };
                let rc = unsafe { libc::kill(pid as libc::pid_t, sig) };
                if rc == 0 {
                    if is_force {
                        self.processes.retain(|p| p.pid != pid);
                    }
                    let msg = if is_force {
                        format!("Force killed {} (PID {})", pname, pid)
                    } else {
                        format!("Sent SIGTERM to {} (PID {})", pname, pid)
                    };
                    return ExecOutcome {
                        close: false,
                        toast: Some(msg),
                        ..Default::default()
                    };
                } else {
                    return ExecOutcome {
                        close: false,
                        toast: Some(format!("Failed to signal {} (PID {})", pname, pid)),
                        ..Default::default()
                    };
                }
            }
        }

        if let Some(wmode) = item_id.strip_prefix("wm:") {
            return window_outcome(snap_window(wmode));
        }

        if let Some(sid) = item_id.strip_prefix("snip:") {
            let snips: Vec<Snippet> = read_json_list(&config_dir().join("snippets.json"));
            if let Some(s) = snips.into_iter().find(|x| x.id == sid) {
                let now = Local::now();
                let expanded = s
                    .content
                    .replace("{date}", &now.format("%Y-%m-%d").to_string())
                    .replace("{time}", &now.format("%H:%M").to_string());
                let expanded = if expanded.contains("{clipboard}") {
                    expanded.replace("{clipboard}", &read_clipboard())
                } else {
                    expanded
                };
                copy_to_clipboard(&expanded);
                return ExecOutcome {
                    close: true,
                    toast: Some(format!("Copied snippet: {}", s.name)),
                    ..Default::default()
                };
            }
        }

        if let Some(cid) = item_id.strip_prefix("clip:") {
            let items = if self.tailclip_cache.is_empty() {
                Self::fetch_tailclip_history(self.tailclip_port)
            } else {
                self.tailclip_cache.clone()
            };
            for it in items {
                if it.get("id").and_then(|v| v.as_str()) == Some(cid) {
                    let kind = it.get("kind").and_then(|v| v.as_str()).unwrap_or("text");
                    if kind == "text" {
                        let txt = it.get("text").and_then(|v| v.as_str()).unwrap_or("");
                        if txt.is_empty() {
                            return ExecOutcome {
                                toast: Some("This clip has no text".into()),
                                ..Default::default()
                            };
                        }
                        copy_to_clipboard(txt);
                        return ExecOutcome {
                            close: true,
                            toast: Some("Copied to clipboard".into()),
                            ..Default::default()
                        };
                    }
                    // Download file from local TailClip hub
                    let tok = fs::read_to_string(home_dir().join(".config/tailclip/token"))
                        .unwrap_or_default()
                        .trim()
                        .to_string();
                    let raw_fname = it
                        .get("filename")
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    let fname = Path::new(raw_fname)
                        .file_name()
                        .and_then(|s| s.to_str())
                        .filter(|s| !s.is_empty() && *s != "." && *s != "..")
                        .map(|s| s.to_string())
                        .unwrap_or_else(|| format!("clip-{}.bin", cid));
                    let dl = home_dir().join("Downloads/TailClip");
                    let _ = fs::create_dir_all(&dl);
                    let fname = free_download_name(&dl, &fname, cid);
                    let dest = dl.join(&fname);
                    // Under its real name only once it is complete.
                    let part = dl.join(format!(".{fname}.part"));
                    let url = format!(
                        "http://127.0.0.1:{}/api/files/{}",
                        self.tailclip_port,
                        urlencoding::encode(cid)
                    );
                    let kind_owned = kind.to_string();
                    let fname_owned = fname.clone();
                    std::thread::spawn(move || {
                        let cfg = format!(
                            "header = \"X-TailClip-Token: {}\"\noutput = \"{}\"\n",
                            curl_escape(&tok),
                            curl_escape(&part.to_string_lossy())
                        );
                        let ok = curl_with_stdin_config(
                            &[
                                "-fsSL",
                                "--connect-timeout",
                                "3",
                                "--max-time",
                                "60",
                                &url,
                            ],
                            &cfg,
                        )
                        .is_ok_and(|o| o.status.success())
                            && fs::rename(&part, &dest).is_ok();
                        if !ok {
                            let _ = fs::remove_file(&part);
                            let msg = format!("Download failed: {}", fname_owned);
                            spawn_detached_cmd("notify-send", &["-a", "TailClip", "-t", "3000", "TailClip", &msg]);
                            return;
                        }
                        let wl_copy = which_or("wl-copy", WL_COPY_FALLBACK);
                        if kind_owned == "image" && fname_owned.to_lowercase().ends_with(".png") {
                            if let Ok(bytes) = fs::read(&dest) {
                                if let Ok(mut p) = Command::new(wl_copy)
                                    .args(["--type", "image/png"])
                                    .stdin(Stdio::piped())
                                    .stdout(Stdio::null())
                                    .stderr(Stdio::null())
                                    .spawn()
                                {
                                    if let Some(mut si) = p.stdin.take() {
                                        let _ = si.write_all(&bytes);
                                    }
                                    let _ = p.wait();
                                }
                            }
                        } else if let Ok(mut p) = Command::new(wl_copy)
                            .args(["--type", "text/uri-list"])
                            .stdin(Stdio::piped())
                            .stdout(Stdio::null())
                            .stderr(Stdio::null())
                            .spawn()
                        {
                            let uri = format!(
                                "file://{}\r\n",
                                urlencoding::encode(&dest.to_string_lossy()).replace("%2F", "/")
                            );
                            if let Some(mut si) = p.stdin.take() {
                                let _ = si.write_all(uri.as_bytes());
                            }
                            let _ = p.wait();
                        }
                        let msg = format!("Ready to Cmd+V: {}", fname_owned);
                        spawn_detached_cmd("notify-send", &["-a", "TailClip", "-t", "2500", "TailClip", &msg]);
                    });
                    return ExecOutcome {
                        close: true,
                        toast: Some(format!("Downloading {}…", fname)),
                        ..Default::default()
                    };
                }
            }
        }

        if let Some(fpath) = item_id.strip_prefix("file:") {
            if extra == "copy_path" {
                copy_to_clipboard(fpath);
                return ExecOutcome {
                    close: true,
                    toast: Some("Copied file path".into()),
                    ..Default::default()
                };
            }
            if extra == "tailclip" {
                spawn_detached_cmd("~/.local/bin/tailclip", &["send", fpath]);
                return ExecOutcome {
                    close: true,
                    toast: Some("Sent via TailClip".into()),
                    ..Default::default()
                };
            }
            spawn_detached_cmd("xdg-open", &[fpath]);
            return ExecOutcome { close: true, ..Default::default() };
        }

        if let Some(url) = item_id.strip_prefix("url:") {
            spawn_detached_cmd("xdg-open", &[url]);
            return ExecOutcome { close: true, ..Default::default() };
        }

        if let Some(rest) = item_id.strip_prefix("ql:") {
            if let Some((ql_id, qval)) = rest.split_once(':') {
                let qlinks: Vec<Quicklink> = read_json_list(&config_dir().join("quicklinks.json"));
                let link = qlinks.into_iter().find(|x| x.id == ql_id).map(|x| x.url);
                // "Search Google" is always offered, also after its quicklink was deleted.
                let link = link.or_else(|| {
                    (ql_id == "ql-google").then(|| "https://www.google.com/search?q={query}".to_string())
                });
                if let Some(link) = link {
                    if link == "tailclip://open" {
                        spawn_detached_cmd("~/.local/bin/tailclip", &["open"]);
                    } else {
                        let url = link.replace("{query}", &urlencoding::encode(qval));
                        spawn_detached_cmd("xdg-open", &[&url]);
                    }
                    return ExecOutcome { close: true, ..Default::default() };
                }
            }
        }

        if let Some(cmd_str) = item_id.strip_prefix("shell:") {
            if cmd_str.is_empty() {
                return ExecOutcome::default();
            }
            return ExecOutcome {
                shell_output: Some(format!("$ {cmd_str}\nRunning\u{2026}")),
                background: Some(BackgroundJob::Shell(cmd_str.to_string())),
                ..Default::default()
            };
        }

        if let Some(payload) = item_id.strip_prefix("qr:") {
            return ExecOutcome {
                close: false,
                qr_display: Some(("Scan with Phone Camera".into(), payload.to_string())),
                ..Default::default()
            };
        }

        if let Some(rest) = item_id.strip_prefix("emoji:") {
            if let Some((ch, name)) = rest.split_once(':') {
                copy_to_clipboard(ch);
                return ExecOutcome {
                    close: true,
                    toast: Some(format!("Copied {} emoji", name)),
                    ..Default::default()
                };
            }
        }

        if let Some(ends_s) = item_id.strip_prefix("timer_cancel:") {
            if let Ok(target_ts) = ends_s.parse::<i64>() {
                cancel_timer(target_ts);
                return ExecOutcome {
                    close: false,
                    toast: Some("Timer cancelled".into()),
                    ..Default::default()
                };
            }
        }

        if let Some(farg) = item_id.strip_prefix("fan:") {
            spawn_detached_cmd("~/.config/quickintosh/hypr/fan-control.sh", &[farg]);
            return ExecOutcome {
                close: true,
                toast: Some(format!("Fan -> {}", farg)),
                ..Default::default()
            };
        }

        if let Some(rest) = item_id.strip_prefix("timer:") {
            if let Some((secs_s, label)) = rest.split_once(':') {
                if let Ok(secs) = secs_s.parse::<u64>() {
                    start_timer(secs, label);
                    let msg = if label.is_empty() {
                        format!("Timer set for {}", format_duration(secs))
                    } else {
                        format!("Timer set: {} ({})", format_duration(secs), label)
                    };
                    spawn_detached_cmd("notify-send", &["-a", "Timer", "-t", "2500", "Timer Started", &msg]);
                    return ExecOutcome {
                        close: true,
                        toast: Some(msg),
                        ..Default::default()
                    };
                }
            }
        }

        if let Some(layout) = item_id.strip_prefix("layout:") {
            let ratio = if layout == "split70" { 0.70 } else { 0.50 };
            return window_outcome(hypr_eval_lua(&layout_lua(ratio)));
        }

        if let Some(word) = item_id.strip_prefix("define:") {
            return ExecOutcome {
                shell_output: Some(format!("Looking up \u{201c}{word}\u{201d}\u{2026}")),
                background: Some(BackgroundJob::Define(word.to_string())),
                ..Default::default()
            };
        }

        if let Some(act) = item_id.strip_prefix("sys:") {
            if act == "qr_clip" {
                let clip = read_clipboard();
                if clip.trim().is_empty() {
                    return ExecOutcome {
                        close: false,
                        toast: Some("Clipboard is empty".into()),
                        ..Default::default()
                    };
                }
                return ExecOutcome {
                    close: false,
                    qr_display: Some(("QR Code from Clipboard".into(), clip.chars().take(600).collect())),
                    ..Default::default()
                };
            }
            if act == "qr_tailclip" {
                let tok = fs::read_to_string(home_dir().join(".config/tailclip/token"))
                    .unwrap_or_default()
                    .trim()
                    .to_string();
                let ts_ip = iface_ipv4("tailscale0")
                    .or_else(lan_ipv4)
                    .unwrap_or_else(|| "127.0.0.1".into());
                let pair_url = format!("http://{}:{}/?token={}", ts_ip, self.tailclip_port, urlencoding::encode(&tok));
                return ExecOutcome {
                    close: false,
                    qr_display: Some(("TailClip Mobile Pairing QR".into(), pair_url)),
                    ..Default::default()
                };
            }
            if act == "cheatsheet" {
                let sheet = shortcuts_cheatsheet();
                return ExecOutcome {
                    close: false,
                    shell_output: Some(sheet),
                    toast: Some("Esc to go back".into()),
                    ..Default::default()
                };
            }
            if act == "stats" {
                let stats = gather_system_stats();
                copy_to_clipboard(&stats);
                return ExecOutcome {
                    close: false,
                    shell_output: Some(stats),
                    toast: Some("System stats copied".into()),
                    ..Default::default()
                };
            }
            if act == "caffeine" {
                std::thread::spawn(toggle_caffeine);
                return ExecOutcome { close: true, ..Default::default() };
            }
            if act == "paste_plain" {
                let txt = read_clipboard();
                if !txt.is_empty() {
                    copy_to_clipboard(&txt);
                }
                return ExecOutcome {
                    close: true,
                    toast: Some("Clipboard converted to plain text".into()),
                    ..Default::default()
                };
            }
            if act == "empty_trash" {
                return ExecOutcome {
                    toast: Some("Emptying Trash\u{2026}".into()),
                    background: Some(BackgroundJob::EmptyTrash),
                    ..Default::default()
                };
            }
            let cmd_opt: Option<(&str, &[&str])> = match act {
                "lock" => Some(("~/.config/quickintosh/hypr/lock-screen.sh", &[])),
                "sleep" => Some(("systemctl", &["suspend-then-hibernate"])),
                "nightshift" => Some((QUICKINTOSH, &["ipc", "call", "rice", "nightlight"])),
                "dnd" => Some((QUICKINTOSH, &["ipc", "call", "rice", "dnd"])),
                "darkmode" => Some((QUICKINTOSH, &["ipc", "call", "rice", "theme"])),
                "screenshot_full" => Some((QUICKINTOSH, &["ipc", "call", "capture", "fullscreen"])),
                "screenshot_region" => Some((RICE_SHELL, &["action", "screenshot-region"])),
                "colorpicker" => Some((QUICKINTOSH, &["ipc", "call", "capture", "colorPicker"])),
                "emoji" => Some((QUICKINTOSH, &["ipc", "call", "rice", "emoji"])),
                "launchpad" => Some((QUICKINTOSH, &["ipc", "call", "rice", "launchpad"])),
                "control_center" => Some((QUICKINTOSH, &["ipc", "call", "rice", "controlCenter"])),
                "notifications" => Some((QUICKINTOSH, &["ipc", "call", "rice", "notifications"])),
                "tailclip" => Some(("~/.local/bin/tailclip", &["open"])),
                "audio_switch" => Some(("~/.config/quickintosh/hypr/switch-audio-output.sh", &[])),
                "ocr" => Some(("~/.config/quickintosh/hypr/live-text-ocr.sh", &[])),
                "qr_scan" => Some(("~/.config/quickintosh/hypr/scan-qr-screen.sh", &[])),
                "record_toggle" => Some(("~/.config/quickintosh/hypr/screen-record.sh", &[])),
                "fan_toggle" => Some(("~/.config/quickintosh/hypr/fan-boost.sh", &["toggle"])),
                "fan_auto" => Some(("~/.config/quickintosh/hypr/fan-control.sh", &["auto"])),
                "fan_silent" => Some(("~/.config/quickintosh/hypr/fan-control.sh", &["silent"])),
                "fan_balanced" => Some(("~/.config/quickintosh/hypr/fan-control.sh", &["balanced"])),
                "fan_perf" => Some(("~/.config/quickintosh/hypr/fan-control.sh", &["performance"])),
                "fan_max" => Some(("~/.config/quickintosh/hypr/fan-control.sh", &["max"])),
                "fan_edit" => Some(("xdg-open", &["~/.config/quickintosh/fan-curve.json"])),
                "cam_studio" => Some(("~/.config/quickintosh/hypr/webcam-preset.sh", &["studio"])),
                "cam_lowlight" => Some(("~/.config/quickintosh/hypr/webcam-preset.sh", &["lowlight"])),
                "cam_warm" => Some(("~/.config/quickintosh/hypr/webcam-preset.sh", &["warm"])),
                "cam_reset" => Some(("~/.config/quickintosh/hypr/webcam-preset.sh", &["reset"])),
                "power_perf" => Some(("~/.config/quickintosh/hypr/power-profile.sh", &["performance"])),
                "power_eco" => Some(("~/.config/quickintosh/hypr/power-profile.sh", &["eco"])),
                "power_toggle" => Some(("~/.config/quickintosh/hypr/power-profile.sh", &["toggle"])),
                "refresh_40" => Some(("~/.config/quickintosh/hypr/power-profile.sh", &["40hz"])),
                "refresh_60" => Some(("~/.config/quickintosh/hypr/power-profile.sh", &["60hz"])),
                "reboot" => Some(("systemctl", &["reboot"])),
                "poweroff" => Some(("systemctl", &["poweroff"])),
                _ => None,
            };
            if act == "reload_hypr" {
                let ok = hypr_ipc_cmd("reload")
                    .is_some_and(|r| !r.trim_start().starts_with("error"));
                return ExecOutcome {
                    close: ok,
                    toast: Some(if ok { "Reloaded Hyprland" } else { "Hyprland reload failed" }.into()),
                    ..Default::default()
                };
            }
            if act == "dock_autohide" {
                let ok = hypr_dispatch_lua(r#"hl.dsp.global("quickintosh:dock-autohide")"#);
                return ExecOutcome {
                    close: ok,
                    toast: Some(if ok { "Toggled Dock Auto-Hide" } else { "Failed to toggle Dock Auto-Hide" }.into()),
                    ..Default::default()
                };
            }
            if act == "reload_shell" {
                let ok = hypr_dispatch_lua(r#"hl.dsp.global("quickintosh:reload")"#);
                return ExecOutcome {
                    close: ok,
                    toast: Some(if ok { "Reloaded Quickintosh Shell" } else { "Failed to reload shell" }.into()),
                    ..Default::default()
                };
            }
            if let Some((prog, args)) = cmd_opt {
                spawn_detached_cmd(prog, args);
                return ExecOutcome { close: true, ..Default::default() };
            }
        }

        ExecOutcome::default()
    }

    pub fn fetch_tailclip_history(port: u16) -> Vec<Value> {
        let Ok(tok) = fs::read_to_string(home_dir().join(".config/tailclip/token")) else {
            return Vec::new();
        };
        let url = format!("http://127.0.0.1:{}/api/history", port);
        let cfg = format!("header = \"X-TailClip-Token: {}\"\n", curl_escape(tok.trim()));
        let Ok(out) = curl_with_stdin_config(&["-fsS", "--max-time", "1.5", &url], &cfg)
        else {
            return Vec::new();
        };
        if !out.status.success() {
            return Vec::new();
        }
        serde_json::from_slice::<Value>(&out.stdout)
            .ok()
            .and_then(|v| v.get("items").and_then(|a| a.as_array()).cloned())
            .unwrap_or_default()
    }
}

/// Which service to use when the settings say "auto".
fn guess_provider(api_key: &str, env_key: impl Fn(&str) -> Option<String>, has_claude: bool) -> &'static str {
    for p in ["gemini", "anthropic", "openai"] {
        if env_key(p).is_some() {
            return p;
        }
    }
    match api_key {
        k if k.starts_with("sk-ant-") => "anthropic",
        k if k.starts_with("AIza") => "gemini",
        k if k.starts_with("sk-") => "openai",
        _ if has_claude => "claude_cli",
        _ => "ollama",
    }
}

fn ai_env_key(provider: &str) -> Option<String> {
    let var = match provider {
        "gemini" => "GEMINI_API_KEY",
        "anthropic" => "ANTHROPIC_API_KEY",
        "openai" => "OPENAI_API_KEY",
        _ => return None,
    };
    env::var(var).ok().map(|k| k.trim().to_string()).filter(|k| !k.is_empty())
}

/// Text of a successful reply, or the service's own error message.
fn parse_ai_reply(provider: &str, v: &Value) -> Result<String, String> {
    let joined = |parts: &Value| -> Option<String> {
        let text: String = parts.as_array()?.iter().filter_map(|p| p["text"].as_str()).collect();
        Some(text)
    };
    let text = match provider {
        "gemini" => joined(&v["candidates"][0]["content"]["parts"]),
        "anthropic" => joined(&v["content"]),
        "openai" => v["choices"][0]["message"]["content"].as_str().map(str::to_string),
        _ => v["response"].as_str().map(str::to_string),
    };
    if let Some(t) = text.map(|t| t.trim().to_string()).filter(|t| !t.is_empty()) {
        return Ok(t);
    }
    let err = &v["error"];
    Err(err["message"].as_str().or(err.as_str()).unwrap_or("The reply was empty.").to_string())
}

/// POST a JSON body. Everything private (key, prompt, clipboard) goes through
/// stdin: command line arguments are visible to every process on the machine.
fn post_json(url: &str, headers: &[String], body: &Value, max_secs: u32) -> Result<Value, String> {
    let mut cfg = format!(
        "url = \"{}\"\nheader = \"Content-Type: application/json\"\ndata-binary = \"{}\"\n",
        curl_escape(url),
        curl_escape(&body.to_string())
    );
    for h in headers {
        cfg.push_str(&format!("header = \"{}\"\n", curl_escape(h)));
    }
    let max = max_secs.to_string();
    let out = curl_with_stdin_config(&["-sS", "--connect-timeout", "8", "--max-time", &max], &cfg)
        .map_err(|e| format!("Could not run curl: {e}"))?;
    if !out.status.success() {
        let e = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if e.is_empty() { "The request failed.".into() } else { e });
    }
    serde_json::from_slice(&out.stdout).map_err(|_| "The service sent an unexpected reply.".to_string())
}

/// Returns (heading, answer or explanation of what went wrong).
pub fn run_byok_ai(prompt: &str, include_clip: bool) -> (String, String) {
    let cfg: Value = read_json(&config_dir().join("config.json")).unwrap_or(Value::Null);
    let ai = &cfg["ai"];
    let setting = |key: &str| ai[key].as_str().unwrap_or("").trim().to_string();
    let or = |s: String, default: &str| if s.is_empty() { default.to_string() } else { s };

    let mut full_prompt = prompt.trim().to_string();
    if include_clip {
        let clip = read_clipboard();
        if clip.trim().is_empty() {
            return ("Clipboard is empty".into(), "Copy some text first, then try again.".into());
        }
        let trimmed: String = clip.chars().take(4000).collect();
        full_prompt = format!("{}\n\nClipboard content:\n{}", full_prompt, trimmed);
    }

    let mut provider = or(setting("provider").to_lowercase(), "auto");
    let mut api_key = setting("api_key");
    if provider == "auto" {
        let has_claude = Path::new(&which_or("claude", "")).is_file();
        provider = guess_provider(&api_key, ai_env_key, has_claude).into();
        // The key in the settings may belong to another service than the one
        // the environment selected.
        if let Some(k) = ai_env_key(&provider) {
            api_key = k;
        }
    } else if api_key.is_empty() {
        api_key = ai_env_key(&provider).unwrap_or_default();
    }
    let model = setting("model");

    let (name, result) = match provider.as_str() {
        "gemini" | "openai" | "anthropic" if api_key.is_empty() => (
            "No API key".to_string(),
            Err(format!("Add your {} key to ~/.config/tinycast-linux/config.json.", capitalize(&provider))),
        ),
        "gemini" => {
            let mdl = or(model, "gemini-2.5-flash");
            let url = format!("https://generativelanguage.googleapis.com/v1beta/models/{mdl}:generateContent");
            let body = serde_json::json!({"contents":[{"parts":[{"text": full_prompt}]}]});
            let res = post_json(&url, &[format!("x-goog-api-key: {api_key}")], &body, 30);
            (format!("Gemini ({mdl})"), res.and_then(|v| parse_ai_reply("gemini", &v)))
        }
        "openai" => {
            let mdl = or(model, "gpt-4o-mini");
            let body = serde_json::json!({"model": mdl, "messages": [{"role":"user","content": full_prompt}]});
            let auth = format!("Authorization: Bearer {api_key}");
            let res = post_json("https://api.openai.com/v1/chat/completions", &[auth], &body, 30);
            (format!("OpenAI ({mdl})"), res.and_then(|v| parse_ai_reply("openai", &v)))
        }
        "anthropic" => {
            let mdl = or(model, "claude-haiku-5-5");
            let body = serde_json::json!({
                "model": mdl, "max_tokens": 2048,
                "messages": [{"role":"user","content": full_prompt}]
            });
            let headers = [format!("x-api-key: {api_key}"), "anthropic-version: 2023-06-01".to_string()];
            let res = post_json("https://api.anthropic.com/v1/messages", &headers, &body, 30);
            (format!("Anthropic ({mdl})"), res.and_then(|v| parse_ai_reply("anthropic", &v)))
        }
        "claude_cli" => {
            let mut cmd = Command::new("claude");
            cmd.arg("-p");
            let res = match run_bounded(cmd, Some(full_prompt), Duration::from_secs(90)) {
                Ok(o) if o.success && !o.stdout.is_empty() => Ok(o.stdout),
                Ok(o) if o.timed_out => Err("Claude did not answer within 90 seconds.".into()),
                Ok(o) => Err([o.stderr, o.stdout].into_iter().find(|s| !s.is_empty())
                    .unwrap_or_else(|| "Claude sent no answer. Run `claude` once to sign in.".into())),
                Err(e) => Err(format!("Could not run the claude command: {e}")),
            };
            ("Claude CLI (BYO Sub)".to_string(), res)
        }
        "ollama" => {
            let base = or(setting("ollama_url"), "http://127.0.0.1:11434");
            let mdl = or(setting("ollama_model"), "llama3.2");
            let body = serde_json::json!({"model": mdl, "prompt": full_prompt, "stream": false});
            let res = post_json(&format!("{}/api/generate", base.trim_end_matches('/')), &[], &body, 45);
            let res = res.and_then(|v| parse_ai_reply("ollama", &v)).map_err(|e| {
                format!("{e}\n\nTo use another service, add your own API key (Gemini, OpenAI or Anthropic) to ~/.config/tinycast-linux/config.json, or sign in to the `claude` CLI.")
            });
            (format!("Ollama ({mdl})"), res)
        }
        other => (
            "Not configured".to_string(),
            Err(format!("Unknown AI provider \"{other}\" in ~/.config/tinycast-linux/config.json. Use auto, gemini, openai, anthropic, claude_cli or ollama.")),
        ),
    };
    match result {
        Ok(answer) => (name, strip_terminal_codes(&answer)),
        Err(e) => (format!("{name} · failed"), strip_terminal_codes(&e)),
    }
}

fn stamp_dirs(dirs: Vec<PathBuf>) -> AppDirStamp {
    dirs.into_iter()
        .map(|d| {
            let t = fs::metadata(&d).and_then(|m| m.modified()).ok();
            (d, t)
        })
        .collect()
}

/// A name that does not overwrite another file ("image.png" is a common one).
/// The same clip downloaded again gets the same name.
fn free_download_name(dir: &Path, name: &str, clip_id: &str) -> String {
    if fs::symlink_metadata(dir.join(name)).is_err() {
        return name.to_string();
    }
    let id: String = clip_id.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '-').take(40).collect();
    match name.rsplit_once('.').filter(|(stem, _)| !stem.is_empty()) {
        Some((stem, ext)) => format!("{stem}-{id}.{ext}"),
        None => format!("{name}-{id}"),
    }
}

fn app_dirs() -> Vec<PathBuf> {
    let home = home_dir();
    let dirs = [
        home.join(".local/share/applications"),
        PathBuf::from("/usr/share/applications"),
    ];
    // Plus <prefix>/share/applications for every <prefix>/bin on PATH (this picks up the
    // Quickintosh bundle and its optimized builds without hard-coding store hashes) and
    // every XDG_DATA_DIRS entry.
    let mut dirs: Vec<PathBuf> = dirs.into();
    let path_prefixes = env::var("PATH")
        .unwrap_or_default()
        .split(':')
        .filter_map(|d| Path::new(d).parent().map(|p| p.join("share/applications")))
        .collect::<Vec<_>>();
    let xdg = env::var("XDG_DATA_DIRS")
        .unwrap_or_default()
        .split(':')
        .filter(|d| !d.is_empty())
        .map(|d| Path::new(d).join("applications"))
        .collect::<Vec<_>>();
    for d in path_prefixes.into_iter().chain(xdg) {
        if !dirs.contains(&d) && d.is_dir() {
            dirs.push(d);
        }
    }
    dirs
}

fn ensure_defaults() {
    let dir = config_dir();
    let _ = fs::create_dir_all(&dir);
    let cfg = dir.join("config.json");
    // It can hold API keys: private from the first byte, also if the user made it.
    if !cfg.exists() {
        let text = serde_json::to_string_pretty(&serde_json::json!({
                "ai": {
                    "provider": "auto",
                    "model": "",
                    "api_key": "",
                    "ollama_url": "http://127.0.0.1:11434",
                    "ollama_model": "llama3.2"
                }
        }))
        .unwrap_or_default();
        let file = fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&cfg);
        if let Ok(mut file) = file {
            let _ = file.write_all(format!("{text}\n").as_bytes());
        }
    }
    if fs::metadata(&cfg).is_ok_and(|m| m.permissions().mode() & 0o077 != 0) {
        let _ = fs::set_permissions(&cfg, fs::Permissions::from_mode(0o600));
    }
    let fav = dir.join("favorites.json");
    if !fav.exists() {
        write_json(
            &fav,
            &vec![
                "Ghostty",
                "Ardia (Quickintosh)",
                "Antigravity",
                "Files",
                "LocalSend (AirDrop)",
            ],
        );
    }
    let snip = dir.join("snippets.json");
    if !snip.exists() {
        write_json(
            &snip,
            &vec![
                Snippet { id: "snip-date".into(), name: "Today's Date (ISO)".into(), keyword: ";date".into(), content: "{date}".into() },
                Snippet { id: "snip-now".into(), name: "Current Date & Time".into(), keyword: ";now".into(), content: "{date} {time}".into() },
                Snippet { id: "snip-shrug".into(), name: "Shrug".into(), keyword: ";shrug".into(), content: "¯\\_(ツ)_/¯".into() },
                Snippet { id: "snip-email".into(), name: "Quick Sign-off".into(), keyword: ";best".into(), content: "Best regards,\n".into() },
            ],
        );
    }
    let ql = dir.join("quicklinks.json");
    if !ql.exists() {
        write_json(
            &ql,
            &vec![
                Quicklink { id: "ql-google".into(), name: "Search Google".into(), keyword: "g".into(), url: "https://www.google.com/search?q={query}".into() },
                Quicklink { id: "ql-github".into(), name: "Search GitHub".into(), keyword: "gh".into(), url: "https://github.com/search?q={query}".into() },
                Quicklink { id: "ql-yt".into(), name: "Search YouTube".into(), keyword: "yt".into(), url: "https://www.youtube.com/results?search_query={query}".into() },
                Quicklink { id: "ql-arch".into(), name: "Arch Wiki".into(), keyword: "aw".into(), url: "https://wiki.archlinux.org/index.php?search={query}".into() },
                Quicklink { id: "ql-tailclip".into(), name: "Open TailClip Hub".into(), keyword: "tc".into(), url: "tailclip://open".into() },
            ],
        );
    }
    let notes = dir.join("notes.md");
    if !notes.exists() {
        let _ = fs::write(&notes, "# Quick Notes\n\n- Welcome to Tinycast for Linux.\n");
    }
}

fn read_json<T: for<'de> Deserialize<'de>>(path: &Path) -> Option<T> {
    fs::read_to_string(path).ok().and_then(|s| serde_json::from_str(&s).ok())
}

/// The contents before a change. A file with a typo in it is kept as "<name>.bad",
/// because writing the changed value back would erase it.
fn read_json_for_update<T: for<'de> Deserialize<'de> + Default>(path: &Path) -> T {
    let Ok(text) = fs::read(path) else { return T::default() };
    serde_json::from_slice(&text).unwrap_or_else(|_| {
        if !text.trim_ascii().is_empty() {
            let mut bad = path.as_os_str().to_os_string();
            bad.push(".bad");
            let _ = fs::copy(path, bad);
        }
        T::default()
    })
}

/// Like read_json for a list, but one bad entry does not hide all the others.
fn read_json_list<T: for<'de> Deserialize<'de>>(path: &Path) -> Vec<T> {
    read_json::<Vec<Value>>(path)
        .unwrap_or_default()
        .into_iter()
        .filter_map(|v| serde_json::from_value(v).ok())
        .collect()
}

fn write_json<T: Serialize>(path: &Path, val: &T) {
    if let Ok(s) = serde_json::to_string_pretty(val) {
        let _ = write_atomic(path, format!("{}\n", s).as_bytes());
    }
}

/// Replace a file in one step, so a crash or a full disk never leaves half of
/// it. Follows a symlink (dotfiles repo) and keeps the permissions.
fn write_atomic(path: &Path, data: &[u8]) -> std::io::Result<()> {
    let target = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let mut name = target.file_name().unwrap_or_default().to_os_string();
    name.push(".tinycast-tmp");
    let tmp = target.with_file_name(name);
    let res = fs::write(&tmp, data).and_then(|_| {
        if let Ok(m) = fs::metadata(&target) {
            fs::set_permissions(&tmp, m.permissions())?;
        }
        fs::rename(&tmp, &target)
    });
    if res.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    res
}

fn capitalize(s: &str) -> String {
    let mut c = s.chars();
    match c.next() {
        None => String::new(),
        Some(f) => f.to_uppercase().collect::<String>() + c.as_str(),
    }
}

fn parse_desktop_file(path: &Path, content: &str) -> Option<AppEntry> {
    let mut in_entry = false;
    let mut name = String::new();
    let mut exec = String::new();
    let mut icon = String::new();
    let mut wm_class = String::new();
    let mut keywords = String::new();
    let mut terminal = false;
    let mut entry_type = String::from("Application");

    for line in content.lines() {
        let l = line.trim();
        if l.starts_with('[') && l.ends_with(']') {
            in_entry = l == "[Desktop Entry]";
            continue;
        }
        if !in_entry || l.starts_with('#') {
            continue;
        }
        let Some((k, v)) = l.split_once('=') else { continue };
        let k = k.trim();
        let v = v.trim();
        match k {
            "NoDisplay" | "Hidden" if v.eq_ignore_ascii_case("true") => return None,
            "Type" => entry_type = v.to_string(),
            "Name" if name.is_empty() => name = v.to_string(),
            "Exec" if exec.is_empty() => exec = strip_field_codes(v),
            "Icon" if icon.is_empty() => icon = v.to_string(),
            "StartupWMClass" => wm_class = v.to_lowercase(),
            "Keywords" => keywords = v.to_string(),
            "Terminal" => terminal = v.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }
    if entry_type != "Application" || name.is_empty() || exec.is_empty() {
        return None;
    }
    let stem = path.file_stem()?.to_str()?.to_string();
    Some(AppEntry {
        id: format!("app:{}", stem),
        name,
        exec,
        icon_path: icon,
        wm_class: if wm_class.is_empty() { stem.to_lowercase() } else { wm_class },
        keywords,
        terminal,
    })
}

/// Remove %f, %U etc. from an Exec line, also inside a word ("--url=%u").
/// "%%" is a literal percent sign.
fn strip_field_codes(cmd: &str) -> String {
    let mut words = Vec::new();
    for word in cmd.split_whitespace() {
        let mut out = String::with_capacity(word.len());
        let mut it = word.chars();
        while let Some(c) = it.next() {
            if c != '%' {
                out.push(c);
                continue;
            }
            match it.next() {
                Some('%') => out.push('%'),
                Some(c) if c.is_ascii_alphabetic() => {}
                Some(c) => out.extend(['%', c]),
                None => out.push('%'),
            }
        }
        // Drop words that were nothing but a field code, quoted or not.
        if out == word || !out.trim_matches(['"', '\'']).is_empty() {
            words.push(out);
        }
    }
    words.join(" ")
}

pub fn hypr_ipc_cmd(cmd: &str) -> Option<String> {
    let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    if sig.is_empty() {
        return None;
    }
    let rt = runtime_dir().to_string_lossy().into_owned();
    let sock_path = format!("{}/hypr/{}/.socket.sock", rt, sig);
    let mut stream = UnixStream::connect(&sock_path).ok()?;
    let timeout = Some(Duration::from_millis(150));
    let _ = stream.set_read_timeout(timeout);
    let _ = stream.set_write_timeout(timeout);
    stream.write_all(cmd.as_bytes()).ok()?;
    let _ = stream.shutdown(Shutdown::Write);
    // Window titles are whatever the application sent, not always valid UTF-8.
    let mut out = Vec::new();
    stream.read_to_end(&mut out).ok()?;
    Some(String::from_utf8_lossy(&out).into_owned())
}

/// Logical height of the focused monitor, where the palette will open.
pub fn focused_monitor_height() -> Option<i32> {
    logical_height_of_focused(&hypr_ipc_cmd("j/monitors")?)
}

fn logical_height_of_focused(monitors_json: &str) -> Option<i32> {
    let list: Vec<Value> = serde_json::from_str(monitors_json).ok()?;
    let m = list.iter().find(|m| m["focused"].as_bool() == Some(true)).or(list.first())?;
    // Odd transforms are rotated by 90 or 270 degrees.
    let rotated = m["transform"].as_i64().unwrap_or(0) % 2 == 1;
    let px = m[if rotated { "width" } else { "height" }].as_f64()?;
    let scale = m["scale"].as_f64().filter(|s| *s > 0.0).unwrap_or(1.0);
    Some((px / scale).round() as i32)
}

/// Hyprland answers exactly "ok" when the whole request worked. Anything else is a reason
/// why it did not: "error: ...", "warning: ..." (a window that may not be closed yet), or a
/// sentence (the Lua config is not the one in use).
fn hypr_reply_ok(reply: Option<String>) -> bool {
    reply.is_some_and(|r| r.trim() == "ok")
}

/// The shell owns Keep Awake: it also holds the sleep inhibitor, shows the state
/// and writes the flag file. Only without a shell is the flag changed directly.
fn toggle_caffeine() {
    let flag = runtime_dir().join("quickintosh-caffeine");
    let before = flag.exists();
    let mut cmd = Command::new(expand_home(QUICKINTOSH));
    cmd.args(["ipc", "call", "rice", "keepAwake"]);
    if run_bounded(cmd, None, Duration::from_secs(3)).is_ok_and(|o| o.success) {
        let deadline = Instant::now() + Duration::from_secs(1);
        while flag.exists() == before && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(50));
        }
    } else if before {
        let _ = fs::remove_file(&flag);
    } else {
        let _ = fs::write(&flag, "1\n");
    }
    let msg = if flag.exists() {
        "Caffeine ON — display will stay awake on battery"
    } else {
        "Caffeine OFF — normal battery sleep restored"
    };
    spawn_detached_cmd("notify-send", &["-a", "Quickintosh", "-t", "2500", "Caffeine", msg]);
}

fn hypr_dispatch_lua(expr: &str) -> bool {
    hypr_reply_ok(hypr_ipc_cmd(&format!("dispatch {expr}")))
}

fn hypr_eval_lua(code: &str) -> bool {
    hypr_reply_ok(hypr_ipc_cmd(&format!("eval {code}")))
}

fn hypr_clients() -> Vec<Value> {
    hypr_ipc_cmd("j/clients")
        .and_then(|s| serde_json::from_str::<Vec<Value>>(&s).ok())
        .unwrap_or_default()
}

fn read_total_cpu_ticks() -> u64 {
    let Ok(stat) = fs::read_to_string("/proc/stat") else {
        return 0;
    };
    let Some(first) = stat.lines().next() else {
        return 0;
    };
    first
        .split_whitespace()
        .skip(1)
        .filter_map(|tok| tok.parse::<u64>().ok())
        .sum()
}

pub fn scan_processes(
    apps: &[AppEntry],
    prev_cpu_total: &mut u64,
    prev_proc_ticks: &mut HashMap<u32, u64>,
) -> Vec<ProcInfo> {
    let my_euid = unsafe { libc::geteuid() };
    let self_pid = std::process::id();
    let total_now = read_total_cpu_ticks();
    let total_delta = if *prev_cpu_total > 0 && total_now > *prev_cpu_total {
        total_now - *prev_cpu_total
    } else {
        0
    };
    let num_cpus = std::thread::available_parallelism()
        .map(|n| n.get() as f32)
        .unwrap_or(1.0);

    let mut next_ticks: HashMap<u32, u64> = HashMap::new();
    let mut out: Vec<ProcInfo> = Vec::new();

    let Ok(rd) = fs::read_dir("/proc") else {
        return out;
    };

    for entry in rd.flatten() {
        let fname = entry.file_name();
        let Some(pid_str) = fname.to_str() else { continue };
        let Ok(pid) = pid_str.parse::<u32>() else { continue };
        if pid == self_pid {
            continue;
        }
        let pdir = entry.path();

        // Check UID & VmRSS via /proc/<pid>/status (skips other users & kernel threads!)
        let Ok(status) = fs::read_to_string(pdir.join("status")) else {
            continue;
        };
        let mut euid: Option<u32> = None;
        let mut rss_kb: u64 = 0;
        for line in status.lines() {
            if let Some(rest) = line.strip_prefix("Uid:") {
                let mut toks = rest.split_whitespace();
                let real = toks.next().and_then(|s| s.parse::<u32>().ok());
                let eff = toks.next().and_then(|s| s.parse::<u32>().ok());
                euid = eff.or(real);
            } else if let Some(rest) = line.strip_prefix("VmRSS:") {
                rss_kb = rest
                    .split_whitespace()
                    .next()
                    .and_then(|s| s.parse::<u64>().ok())
                    .unwrap_or(0);
            }
        }
        if euid != Some(my_euid) || rss_kb == 0 {
            continue;
        }

        // Parse /proc/<pid>/stat safely handling parentheses inside comm via rfind(')')
        let Ok(stat) = fs::read_to_string(pdir.join("stat")) else {
            continue;
        };
        let (Some(open), Some(close)) = (stat.find('('), stat.rfind(')')) else {
            continue;
        };
        if close <= open {
            continue;
        }
        let comm = stat[open + 1..close].to_string();
        let after = stat.get(close + 2..).unwrap_or("");
        let fields: Vec<&str> = after.split_whitespace().collect();
        if fields.len() < 13 {
            continue;
        }
        if fields[0] == "Z" {
            continue;
        }
        let utime = fields[11].parse::<u64>().unwrap_or(0);
        let stime = fields[12].parse::<u64>().unwrap_or(0);
        let proc_ticks = utime.saturating_add(stime);
        next_ticks.insert(pid, proc_ticks);

        let cpu_pct = if total_delta > 0 {
            if let Some(&prev) = prev_proc_ticks.get(&pid) {
                let d = proc_ticks.saturating_sub(prev) as f32;
                ((d / total_delta as f32) * 100.0 * num_cpus).clamp(0.0, num_cpus * 100.0)
            } else {
                0.0
            }
        } else {
            0.0
        };

        // Read /proc/<pid>/cmdline (skip kernel threads with empty cmdline)
        let cmd_bytes = fs::read(pdir.join("cmdline")).unwrap_or_default();
        if cmd_bytes.is_empty() {
            continue;
        }
        let mut argv_iter = cmd_bytes
            .split(|&b| b == 0)
            .filter(|s| !s.is_empty())
            .map(|s| String::from_utf8_lossy(s).into_owned());
        let argv0 = argv_iter.next().unwrap_or_default();
        let argv0_base = Path::new(&argv0)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(&comm)
            .to_string();
        let cmdline = cmd_bytes
            .split(|&b| b == 0)
            .filter(|s| !s.is_empty())
            .map(|s| String::from_utf8_lossy(s))
            .collect::<Vec<_>>()
            .join(" ");

        // Match real app name & icon from indexed .desktop entries
        let comm_low = comm.to_lowercase();
        let base_low = argv0_base.to_lowercase();
        let mut matched_icon = String::new();
        let mut display_name = if !argv0_base.is_empty() && argv0_base.len() > comm.len() && argv0_base.len() <= 32 {
            argv0_base.clone()
        } else {
            comm.clone()
        };
        for app in apps {
            let wm = app.wm_class.as_str();
            let nm_low = app.name.to_lowercase();
            let stem = app.id.strip_prefix("app:").unwrap_or(&app.id).to_lowercase();
            if wm == comm_low || wm == base_low || stem == comm_low || stem == base_low || nm_low == comm_low || nm_low == base_low {
                display_name = app.name.clone();
                matched_icon = app.icon_path.clone();
                break;
            }
        }
        if matched_icon.is_empty() && base_low.len() >= 3 {
            for app in apps {
                if app.icon_path.is_empty() {
                    continue;
                }
                if (!app.wm_class.is_empty() && (app.wm_class.contains(&base_low) || base_low.contains(&app.wm_class)))
                    || app.exec.to_lowercase().contains(&base_low)
                {
                    matched_icon = app.icon_path.clone();
                    break;
                }
            }
        }

        out.push(ProcInfo {
            pid,
            comm,
            display_name,
            cmdline,
            rss_kb,
            cpu_pct,
            icon_path: matched_icon,
        });
    }

    *prev_cpu_total = total_now;
    *prev_proc_ticks = next_ticks;

    // Sort by combined CPU activity + RSS so active and heavy apps sit at the top
    out.sort_by(|a, b| {
        let sa = (a.cpu_pct * 25.0) as u64 + (a.rss_kb / 1024);
        let sb = (b.cpu_pct * 25.0) as u64 + (b.rss_kb / 1024);
        sb.cmp(&sa).then_with(|| b.rss_kb.cmp(&a.rss_kb))
    });
    out
}

/// Returns the file-search query string when Tinycast is in file-search mode.
pub fn file_search_query<'a>(query: &'a str, mode: &str) -> Option<&'a str> {
    let qs = query.trim();
    let low = qs.to_lowercase();
    if mode == "files" || qs.starts_with('/') || qs.starts_with("~/") || low.starts_with("f ") {
        let fq = if low.starts_with("f ") {
            qs[2..].trim()
        } else {
            qs
        };
        Some(fq)
    } else {
        None
    }
}

/// Entries of the folder being typed ("/etc/ho", "~/Docu"), like Tab completion.
fn complete_path(query: &str, limit: usize) -> Option<Vec<PathBuf>> {
    let full = if query == "~" { home_dir().to_string_lossy().into_owned() + "/" } else { expand_home(query) };
    let (dir, prefix) = full.rsplit_once('/')?;
    if !full.starts_with('/') {
        return None;
    }
    let dir = if dir.is_empty() { "/" } else { dir };
    let prefix = fold(prefix);
    let mut hits: Vec<(bool, String, PathBuf)> = fs::read_dir(dir)
        .ok()?
        .flatten()
        .filter_map(|e| {
            let name = fold(&e.file_name().to_string_lossy());
            let hidden_ok = !name.starts_with('.') || prefix.starts_with('.');
            (hidden_ok && name.starts_with(&prefix)).then(|| (!e.path().is_dir(), name, e.path()))
        })
        .collect();
    hits.sort();
    Some(hits.into_iter().take(limit).map(|h| h.2).collect())
}

/// Words may be typed in part and with anything between them: "tax 24" finds
/// "Tax-return-2024.pdf". Everything else is literal, not a regex.
fn file_pattern(query: &str) -> String {
    let word = |w: &str| {
        let mut out = String::new();
        for c in w.chars() {
            if !c.is_alphanumeric() && c.is_ascii() && c != '/' {
                out.push('\\');
            }
            out.push(c);
        }
        out
    };
    query.split_whitespace().map(word).collect::<Vec<_>>().join(".*")
}

/// Best name match first, then the least deeply nested.
fn rank_files(query: &str, mut paths: Vec<PathBuf>) -> Vec<PathBuf> {
    paths.sort_by_cached_key(|p| {
        let name = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let stem = p.file_stem().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        let score = fuzzy_score(query, &name).max(fuzzy_score(query, &stem));
        (-score, p.components().count(), name.len(), name)
    });
    paths
}

pub fn search_files(query: &str, limit: usize) -> Vec<RowItem> {
    let home = home_dir();
    let home_str = home.to_string_lossy().into_owned();
    let typed_path = query.starts_with('/') || query == "~" || query.starts_with("~/");
    let mut paths = if typed_path { complete_path(query, limit).unwrap_or_default() } else { Vec::new() };
    // "/report" in the launcher means "find a file called report".
    let words = query.trim_start_matches(['~', '/']);
    if paths.is_empty() && !(typed_path && words.contains('/')) {
        let mut cmd = Command::new("fd");
        cmd.args([
            "--print0", "--ignore-case", "--color", "never",
            "--max-depth", "5",
            "--max-results", "400",
            "-E", "node_modules", "-E", ".git", "-E", ".cache", "-E", ".nix-profile",
        ]);
        if words.contains('/') {
            cmd.arg("--full-path"); // fd rejects a "/" in a file name pattern
        }
        // "--": a query like "-xrm" must stay a pattern, not become --exec.
        cmd.args(["--", &file_pattern(words), &home_str]);
        if let Ok(out) = cmd.stdin(Stdio::null()).stderr(Stdio::null()).output() {
            use std::os::unix::ffi::OsStrExt;
            let found = out
                .stdout
                .split(|&b| b == 0)
                .filter(|p| !p.is_empty())
                .map(|p| PathBuf::from(std::ffi::OsStr::from_bytes(p)))
                .collect();
            paths = rank_files(words, found);
        }
    }
    paths
        .into_iter()
        // Row ids are text; a name that isn't valid UTF-8 could not be opened by them.
        .filter(|p| p.to_str().is_some())
        .take(limit)
        .map(|p| {
            let is_dir = p.is_dir();
            let full = p.to_string_lossy().into_owned();
            let rel = match full.strip_prefix(&home_str) {
                Some(rest) if rest.is_empty() || rest.starts_with('/') => format!("~{rest}"),
                _ => full.clone(),
            };
            let name = p.file_name().and_then(|s| s.to_str()).unwrap_or(&full).to_string();
            RowItem {
                id: format!("file:{}", full),
                section: "Files".into(),
                title: name,
                subtitle: rel,
                badge: if is_dir { "Folder".into() } else { "File".into() },
                icon_path: String::new(),
                glyph: if is_dir { "DIR".into() } else { "FILE".into() },
                running: false,
                action_label: if is_dir { "Open Folder".into() } else { "Open File".into() },
            }
        })
        .collect()
}

fn window_outcome(ok: bool) -> ExecOutcome {
    ExecOutcome {
        close: ok,
        toast: (!ok).then(|| "Could not arrange the window".into()),
        ..Default::default()
    }
}

/// Bring a window to the front, wherever it is: on another Space, minimized or hidden.
fn focus_window_lua(addr: &str) -> String {
    format!(
        r#"local target = nil
for _, w in ipairs(hl.get_windows()) do
    if w and w.address and w.address:lower() == {addr_json} then target = w; break end
end
if not target then error("window not found", 0) end
local sel = "address:" .. target.address
local ws = target.workspace
if ws and ws.name == "special:desktop_reveal" and MACOS_REVEAL and MACOS_REVEAL.is_active() then
    MACOS_REVEAL.exit(target.address)
    return
end
if ws and ws.special then
    -- Minimized or hidden. A special workspace has no id, so it cannot be told by one.
    local m = hl.get_active_monitor()
    local cur = m and m.active_workspace
    local dest = "1"
    if cur and cur.id then
        dest = tostring(cur.id)
    elseif cur and not cur.special then
        dest = "name:" .. (cur.addressable_name or cur.name)
    end
    hl.dispatch(hl.dsp.window.move({{ workspace = dest, follow = false, window = sel }}))
    hl.dispatch(hl.dsp.window.tag({{ tag = "-quickintosh-hidden", window = sel }}))
end
-- Focusing a window on another Space switches to it.
hl.dispatch(hl.dsp.focus({{ window = sel }}))
hl.dispatch(hl.dsp.window.alter_zorder({{ mode = "top", window = sel }}))"#,
        // Lowered here: Lua cannot call a method on a bare string literal.
        addr_json = serde_json::to_string(&addr.to_ascii_lowercase()).unwrap_or_default()
    )
}

fn snap_window(mode: &str) -> bool {
    match mode {
        "close" => hypr_dispatch_lua("hl.dsp.window.close()"),
        "float" => hypr_dispatch_lua(r#"hl.dsp.window.float({ action = "toggle" })"#),
        "fullscreen" => hypr_dispatch_lua("hl.dsp.window.fullscreen()"),
        "minimize" => hypr_eval_lua(MINIMIZE_LUA),
        "restore_min" => hypr_dispatch_lua(r#"hl.dsp.workspace.toggle_special("minimized")"#),
        _ => hypr_eval_lua(&snap_lua(mode)),
    }
}

/// `follow = false` keeps the shelf of minimized windows from opening over the desktop.
const MINIMIZE_LUA: &str = r#"local w = hl.get_active_window()
if w and w.address then
    if MACOS_MINIMIZE and MACOS_MINIMIZE.push then MACOS_MINIMIZE.push(w.address) end
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:" .. w.address }))
end"#;

fn snap_lua(mode: &str) -> String {
    format!(
        r#"
local w = hl.get_active_window()
if not w or not w.address then return end
local sel = "address:" .. w.address
local m = (MACOS_SNAP and MACOS_SNAP.window_monitor and MACOS_SNAP.window_monitor(w)) or hl.get_active_monitor()
local z = (MACOS_SNAP and MACOS_SNAP.compute_zones) and MACOS_SNAP.compute_zones(m) or nil
local gap = (z and z.gap) or 10
local wx, wy, ww, wh
if z and z.fill then
    wx, wy, ww, wh = z.fill.x, z.fill.y, z.fill.w, z.fill.h
else
    local sc = (m and m.scale and m.scale > 0) and m.scale or 1.0
    local mx, my = (m and m.x) or 0, (m and m.y) or 0
    local mw, mh = math.floor(((m and m.width) or 1920) / sc + 0.5), math.floor(((m and m.height) or 1080) / sc + 0.5)
    local top = (MACOS_SNAP and MACOS_SNAP.top_bar_height and MACOS_SNAP.top_bar_height(m)) or 35
    wx, wy = mx + gap, my + top + gap
    ww, wh = mw - gap * 2, mh - top - gap * 2
end
local lw = math.floor((ww - gap) / 2)
local rw = ww - gap - lw
local th_half = math.floor((wh - gap) / 2)
local bh_half = wh - gap - th_half
local mode = {mode_json}
if w.fullscreen and w.fullscreen ~= 0 then
    hl.dispatch(hl.dsp.window.fullscreen_state({{ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }}))
end
if not w.floating then
    hl.dispatch(hl.dsp.window.float({{ action = "enable", window = sel }}))
end
local tx, ty, tw, th = wx, wy, ww, wh
if mode == "maximize" then
    if MACOS_SNAP and MACOS_SNAP.record_pre_snap then MACOS_SNAP.record_pre_snap(w, "fill") end
elseif mode == "left" then tw = lw
elseif mode == "right" then tw = rw; tx = wx + lw + gap
elseif mode == "top" then th = th_half
elseif mode == "bottom" then th = bh_half; ty = wy + th_half + gap
elseif mode == "top_left" then tw = lw; th = th_half
elseif mode == "top_right" then tw = rw; th = th_half; tx = wx + lw + gap
elseif mode == "bottom_left" then tw = lw; th = bh_half; ty = wy + th_half + gap
elseif mode == "bottom_right" then tw = rw; th = bh_half; tx = wx + lw + gap; ty = wy + th_half + gap
elseif mode == "almost_max" then tw = math.floor(ww * 0.90); th = math.floor(wh * 0.90); tx = wx + math.floor((ww - tw) / 2); ty = wy + math.floor((wh - th) / 2)
elseif mode == "center" then tw = math.floor(ww * 0.72); th = math.floor(wh * 0.78); tx = wx + math.floor((ww - tw) / 2); ty = wy + math.floor((wh - th) / 2)
end
if mode ~= "maximize" and MACOS_SNAP and MACOS_SNAP.record_pre_snap then
    MACOS_SNAP.record_pre_snap(w, mode)
end
hl.dispatch(hl.dsp.window.resize({{ x = tw, y = th, exact = true, window = sel }}))
hl.dispatch(hl.dsp.window.move({{ x = tx, y = ty, exact = true, window = sel }}))
"#,
        mode_json = serde_json::to_string(mode).unwrap_or_else(|_| "\"center\"".into())
    )
}

// ============================================================================
// Fuzzy Matcher
// ============================================================================
/// Lowercase without accents, so "camara" finds "Cámara".
fn fold(s: &str) -> String {
    s.chars()
        .flat_map(char::to_lowercase)
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c)) // combining accents
        .map(|c| match c {
            'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
            'ç' | 'ć' | 'č' => 'c',
            'è'..='ë' | 'ē' | 'ė' | 'ę' | 'ě' => 'e',
            'ì'..='ï' | 'ī' | 'į' | 'ı' => 'i',
            'ñ' | 'ń' | 'ň' => 'n',
            'ò'..='ö' | 'ø' | 'ō' | 'ő' => 'o',
            'ś' | 'š' | 'ş' => 's',
            'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
            'ý' | 'ÿ' => 'y',
            'ź' | 'ż' | 'ž' => 'z',
            c => c,
        })
        .collect()
}

/// Programs without which the session ends or breaks.
fn is_session_process(comm: &str) -> bool {
    matches!(
        comm,
        "Hyprland" | ".Hyprland-wrapp" | "quickshell" | ".quickshell-wra" | "systemd" | "(sd-pam)"
            | "dbus-daemon" | "dbus-broker" | "dbus-broker-lau" | "hyprlock"
            | "start-hyprland" | ".start-hyprland"
    )
}

/// The login shell, session manager or wrapper that Hyprland runs under. Which
/// one it is differs per setup, but killing any of them ends the session.
fn started_the_session(pid: u32) -> bool {
    let Some(sig) = env::var_os("HYPRLAND_INSTANCE_SIGNATURE") else { return false };
    let lock = runtime_dir().join("hypr").join(sig).join("hyprland.lock");
    fs::read_to_string(lock)
        .ok()
        .and_then(|s| s.lines().next()?.trim().parse().ok())
        .is_some_and(|hyprland| is_self_or_ancestor(pid, hyprland))
}

fn is_self_or_ancestor(pid: u32, of: u32) -> bool {
    let mut cur = of;
    for _ in 0..64 {
        if cur == pid {
            return true;
        }
        let parent = fs::read_to_string(format!("/proc/{cur}/status"))
            .ok()
            .and_then(|s| s.lines().find_map(|l| l.strip_prefix("PPid:")?.trim().parse().ok()));
        match parent {
            Some(p) if p > 1 => cur = p,
            _ => return false,
        }
    }
    false
}

/// Names match loosely; PID and command line only as typed. Command lines are
/// so long that almost any few letters would "fuzzily" match all of them.
fn process_matches(p: &ProcInfo, query: &str) -> bool {
    let q = query.trim();
    q.is_empty()
        || fuzzy_score(q, &p.display_name) > 0
        || fuzzy_score(q, &p.comm) > 0
        || p.pid.to_string().starts_with(q)
        || (q.len() >= 3 && fold(&p.cmdline).contains(&fold(q)))
}

/// Something to open in the browser: (URL, is it certainly an address?).
fn as_web_address(q: &str) -> Option<(String, bool)> {
    if q.contains(char::is_whitespace) {
        return None;
    }
    let low = q.to_ascii_lowercase();
    if let Some(rest) = low.strip_prefix("https://").or_else(|| low.strip_prefix("http://")) {
        return (!rest.is_empty()).then(|| (q.to_string(), true));
    }
    let host = low.split(['/', '?', '#']).next()?;
    let labels: Vec<&str> = host.split('.').collect();
    let tld = labels.last()?;
    let ok = labels.len() >= 2
        && tld.len() >= 2
        && tld.bytes().all(|b| b.is_ascii_alphabetic())
        && labels.iter().all(|l| {
            !l.is_empty() && l.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') && !l.starts_with('-')
        });
    ok.then(|| (format!("https://{q}"), labels[0] == "www"))
}

pub fn fuzzy_score(query: &str, target: &str) -> i32 {
    let q = fold(query.trim());
    let t = fold(target);
    if q.is_empty() {
        return 1;
    }
    if q == t {
        return 1000;
    }
    if t.starts_with(&q) {
        return 820 - (t.len().saturating_sub(q.len())).min(100) as i32;
    }
    if let Some(idx) = t.find(&q) {
        let prev_sep = idx == 0 || matches!(t.as_bytes()[idx - 1], b' ' | b'-' | b'_' | b'.' | b'/' | b':');
        let bonus = if prev_sep { 80 } else { 0 };
        return (620 + bonus - idx.min(600) as i32).max(1);
    }
    let q_chars: Vec<char> = q.chars().collect();
    let mut qi = 0usize;
    let mut score = 0i32;
    let mut streak = 0i32;
    let mut prev_c = ' ';
    for (i, ch) in t.chars().enumerate() {
        if qi < q_chars.len() && ch == q_chars[qi] {
            qi += 1;
            streak += 1;
            let word_start = i == 0 || matches!(prev_c, ' ' | '-' | '_' | '.' | '/' | ':');
            score += 18 + streak * 6 + if word_start { 20 } else { 0 };
        } else {
            streak = 0;
        }
        prev_c = ch;
    }
    if qi == q_chars.len() { score } else { 0 }
}

// ============================================================================
// Safe Recursive-Descent Math, Units, Temp & Base Converter (Zero external deps!)
// ============================================================================
/// Whole numbers up to rounding noise (0.1 + 0.2 - 0.3), but 1e-10 is not zero.
/// A number as people write it: "1,234.5", "1.234,5", "2,5". A single comma before
/// exactly three digits separates thousands, any other one is a decimal comma.
fn parse_number(s: &str) -> Option<f64> {
    let s = s.trim();
    let grouped = |int: &str, sep: char| -> Option<String> {
        let digits = int.strip_prefix('-').unwrap_or(int);
        let mut parts = digits.split(sep);
        let first = parts.next()?;
        let ok = (1..=3).contains(&first.len()) && !first.starts_with('0') && parts.all(|p| p.len() == 3);
        ok.then(|| int.replace(sep, ""))
    };
    let plain = match (s.find(','), s.rfind(','), s.rfind('.')) {
        (None, ..) => s.to_string(),
        (Some(_), Some(comma), Some(dot)) if dot > comma => {
            format!("{}{}", grouped(&s[..dot], ',')?, &s[dot..])
        }
        (Some(first), Some(comma), Some(_)) if first == comma => {
            format!("{}.{}", grouped(&s[..comma], '.')?, &s[comma + 1..])
        }
        (Some(first), Some(comma), None) => match grouped(s, ',') {
            Some(n) => n,
            None if first == comma => s.replace(',', "."),
            None => return None,
        },
        _ => return None,
    };
    plain.parse::<f64>().ok().filter(|v| v.is_finite())
}

fn as_whole_number(val: f64) -> Option<i64> {
    let r = val.round();
    let noise = if r == 0.0 { 1e-15 } else { 1e-9 };
    ((val - r).abs() < noise && val.abs() < 1e15).then_some(r as i64)
}

/// Plain number to put on the clipboard.
fn raw_num(val: f64, decimals: usize) -> String {
    if let Some(n) = as_whole_number(val) {
        return n.to_string();
    }
    if val.abs() < 1e-4 {
        return format!("{:e}", format!("{val:.8e}").parse().unwrap_or(val));
    }
    format!("{val:.decimals$}").trim_end_matches('0').trim_end_matches('.').to_string()
}

fn format_num(val: f64) -> String {
    if !val.is_finite() {
        return String::new();
    }
    if let Some(n) = as_whole_number(val) {
        return format_with_commas(n);
    }
    if val.abs() >= 1e-4 && val.abs() < 1e12 {
        let neg = val < 0.0;
        let s = format!("{:.6}", val.abs());
        let trimmed = s.trim_end_matches('0').trim_end_matches('.');
        let formatted = if let Some((int_p, dec_p)) = trimmed.split_once('.') {
            if let Ok(iv) = int_p.parse::<i64>() {
                format!("{}.{}", format_with_commas(iv), dec_p)
            } else {
                trimmed.to_string()
            }
        } else {
            trimmed.to_string()
        };
        return if neg && formatted != "0" {
            format!("-{}", formatted)
        } else {
            formatted
        };
    }
    format!("{:.6e}", val)
}

fn format_with_commas(n: i64) -> String {
    let neg = n < 0;
    let s = n.unsigned_abs().to_string();
    let mut out = String::new();
    for (i, ch) in s.chars().rev().enumerate() {
        if i > 0 && i % 3 == 0 {
            out.push(',');
        }
        out.push(ch);
    }
    if neg {
        out.push('-');
    }
    out.chars().rev().collect()
}

pub fn try_calculate(q: &str) -> Option<CalcResult> {
    let mut s = q.trim();
    if s.is_empty() || s.len() > 120 {
        return None;
    }
    if let Some(rest) = s.strip_prefix('=') {
        s = rest.trim();
    }

    // 0a. Color converter (#hex / rgb(...)) with live swatch preview
    if let Some(c) = try_color_convert(s) {
        return Some(c);
    }

    // 0b. World Clock ("time in tokyo", "time nyc", "utc")
    if let Some(wc) = try_world_clock(s) {
        return Some(wc);
    }

    // 0c. Instant Dev & Power Utilities (uuid, pass, b64/unb64, ts/epoch, ip)
    if let Some(dev) = try_dev_utility(s) {
        return Some(dev);
    }

    let low = s.to_lowercase();

    // 1. Percentage: "25% of 480"
    if let Some((left, right)) = low.split_once("% of ") {
        if let (Some(pct), Some(base)) = (
            parse_number(left),
            parse_number(right),
        ) {
            let res = (pct / 100.0) * base;
            let raw = raw_num(res, 6);
            return Some(CalcResult {
                expr: s.into(),
                result: format_num(res),
                raw,
                subtitle: "Calculator · Enter to copy".into(),
                swatch: None,
            });
        }
    }

    // 2. Conversions via " to " or " in " (use rsplit_once for " in " so "10 in in cm" works!)
    if let Some((lhs, rhs)) = low.split_once(" to ").or_else(|| low.rsplit_once(" in ")) {
        let lhs = lhs.trim();
        let rhs = rhs.trim().trim_start_matches('°');
        // "$100 to eur" means "100$ to eur"
        let swapped = lhs
            .chars()
            .next()
            .filter(|c| "$€£¥".contains(*c))
            .map(|c| format!("{} {c}", lhs[c.len_utf8()..].trim()));
        let lhs = swapped.as_deref().unwrap_or(lhs);

        // Hex/Bin/Oct/Dec
        if matches!(rhs, "hex" | "dec" | "bin" | "oct") {
            let clean_lhs = lhs.replace('_', "");
            let parsed = if let Some(h) = clean_lhs.strip_prefix("0x") {
                i64::from_str_radix(h, 16).ok()
            } else if let Some(b) = clean_lhs.strip_prefix("0b") {
                i64::from_str_radix(b, 2).ok()
            } else if let Some(o) = clean_lhs.strip_prefix("0o") {
                i64::from_str_radix(o, 8).ok()
            } else {
                clean_lhs.parse::<i64>().ok()
            };
            if let Some(n) = parsed {
                let out = match rhs {
                    "hex" => format!("0x{:x}", n),
                    "bin" => format!("0b{:b}", n),
                    "oct" => format!("0o{:o}", n),
                    _ => n.to_string(),
                };
                return Some(CalcResult {
                    expr: s.into(),
                    result: out.clone(),
                    raw: out,
                    subtitle: "Base Converter · Enter to copy".into(),
                    swatch: None,
                });
            }
        }

        // Split numeric prefix + unit/currency suffix
        let split_pos = lhs
            .find(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-' || c == ','))
            .unwrap_or(lhs.len());
        if split_pos > 0 && split_pos < lhs.len() {
            if let Some(val) = parse_number(&lhs[..split_pos]) {
                let u1 = lhs[split_pos..].trim().trim_start_matches('°');
                let u2 = rhs;
                // Temperature
                if matches!(u1, "c" | "f" | "k") && matches!(u2, "c" | "f" | "k") {
                    let c = match u1 {
                        "c" => val,
                        "f" => (val - 32.0) * 5.0 / 9.0,
                        _ => val - 273.15,
                    };
                    let out = match u2 {
                        "c" => c,
                        "f" => c * 9.0 / 5.0 + 32.0,
                        _ => c + 273.15,
                    };
                    return Some(CalcResult {
                        expr: format!("{}°{} -> °{}", val, u1.to_uppercase(), u2.to_uppercase()),
                        result: format!("{} °{}", format_num(out), u2.to_uppercase()),
                        raw: format!("{:.2}", out),
                        subtitle: "Temperature · Enter to copy".into(),
                        swatch: None,
                    });
                }
                // Currency conversion ("100 usd to eur", "50 gbp to eur")
                if let Some(fx) = try_currency_convert(val, u1, u2) {
                    return Some(fx);
                }
                // Linear units
                if let (Some((c1, f1)), Some((c2, f2))) = (unit_factor(u1), unit_factor(u2)) {
                    if c1 == c2 {
                        let out = val * f1 / f2;
                        let raw = raw_num(out, 6);
                        return Some(CalcResult {
                            expr: format!("{} {} -> {}", val, u1, u2),
                            result: format!("{} {}", format_num(out), u2),
                            raw,
                            subtitle: "Unit Converter · Enter to copy".into(),
                            swatch: None,
                        });
                    }
                }
            }
        }
    }

    // 2b. Auto-convert bare 0x... / 0b... / 0o... literals
    if !low.contains(' ') {
        let clean = low.replace('_', "");
        let parsed = if let Some(h) = clean.strip_prefix("0x") {
            if !h.is_empty() && h.chars().all(|c| c.is_ascii_hexdigit()) {
                i64::from_str_radix(h, 16).ok().map(|n| ("hex", n))
            } else {
                None
            }
        } else if let Some(b) = clean.strip_prefix("0b") {
            if !b.is_empty() && b.chars().all(|c| c == '0' || c == '1') {
                i64::from_str_radix(b, 2).ok().map(|n| ("bin", n))
            } else {
                None
            }
        } else if let Some(o) = clean.strip_prefix("0o") {
            if !o.is_empty() && o.chars().all(|c| ('0'..='7').contains(&c)) {
                i64::from_str_radix(o, 8).ok().map(|n| ("oct", n))
            } else {
                None
            }
        } else {
            None
        };
        if let Some((kind, n)) = parsed {
            let expr = match kind {
                "hex" => format!("{} · 0b{:b} · 0o{:o}", s, n, n),
                "bin" => format!("{} · 0x{:x} · 0o{:o}", s, n, n),
                _ => format!("{} · 0x{:x} · 0b{:b}", s, n, n),
            };
            let dec = n.to_string();
            return Some(CalcResult {
                expr,
                result: format_with_commas(n),
                raw: dec,
                subtitle: "Base Converter · Enter to copy decimal".into(),
                swatch: None,
            });
        }
    }

    // 3. Arithmetic expression (operators, parens, postfix !/%, or implicit mul like "2pi")
    let has_op = s.chars().any(|c| "+-*/^%()×÷!".contains(c));
    let has_implicit_const = s.as_bytes().first().map(|b| b.is_ascii_digit()).unwrap_or(false)
        && s.bytes().any(|b| b.is_ascii_alphabetic());
    if !has_op && !has_implicit_const {
        return None;
    }
    let norm = s.replace('×', "*").replace('÷', "/");
    let mut parser = ExprParser::new(&norm);
    let val = parser.parse_expr()?;
    parser.skip_ws();
    if parser.pos != parser.bytes.len() || !val.is_finite() {
        return None;
    }
    let raw = raw_num(val, 8);
    Some(CalcResult {
        expr: s.into(),
        result: format_num(val),
        raw,
        subtitle: "Calculator · Enter to copy".into(),
        swatch: None,
    })
}

/// Called whenever the palette opens; fetches at most once in ten minutes and
/// only when the cached rates are older than twelve hours.
pub fn maybe_refresh_fx_rates_bg() {
    static LAST_TRY: Mutex<Option<Instant>> = Mutex::new(None);
    let cache_path = config_dir().join("fx_rates.json");
    let fresh = fs::metadata(&cache_path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.elapsed().ok())
        .map(|d| d.as_secs() < 12 * 3600)
        .unwrap_or(false);
    if fresh {
        return;
    }
    if let Ok(mut last) = LAST_TRY.lock() {
        if last.is_some_and(|t| t.elapsed() < Duration::from_secs(600)) {
            return;
        }
        *last = Some(Instant::now());
    }
    std::thread::spawn(move || {
        if let Ok(out) = Command::new("curl")
            .args(["-fsSL", "--max-time", "6", "https://api.frankfurter.app/latest?from=USD"])
            .output()
        {
            if out.status.success() {
                if let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) {
                    if v.get("rates").is_some() {
                        let tmp = cache_path.with_extension("tmp");
                        if fs::write(&tmp, &out.stdout).is_ok() {
                            let _ = fs::rename(&tmp, &cache_path);
                        }
                    }
                }
            }
        }
    });
}

/// (Units per USD, is it a real ECB rate?)
fn fx_rate_from_usd(code: &str) -> Option<(f64, bool)> {
    let up = match code {
        "$" | "usd" | "dollar" | "dollars" => "USD",
        "€" | "eur" | "euro" | "euros" => "EUR",
        "£" | "gbp" | "pound" | "pounds" => "GBP",
        "¥" | "jpy" | "yen" => "JPY",
        "cad" => "CAD",
        "aud" => "AUD",
        "chf" => "CHF",
        "cny" | "rmb" => "CNY",
        "mxn" => "MXN",
        "brl" => "BRL",
        "inr" => "INR",
        "krw" => "KRW",
        "sek" => "SEK",
        "nok" => "NOK",
        "dkk" => "DKK",
        "pln" => "PLN",
        "try" => "TRY",
        "nzd" => "NZD",
        "sgd" => "SGD",
        "hkd" => "HKD",
        _ => return None,
    };
    if up == "USD" {
        return Some((1.0, true));
    }
    if let Some(v) = read_json::<Value>(&config_dir().join("fx_rates.json")) {
        if let Some(r) = v.get("rates").and_then(|r| r.get(up)).and_then(|x| x.as_f64()).filter(|r| *r > 0.0) {
            return Some((r, true));
        }
    }
    // Offline fallback approximate rates (USD base)
    let approx = match up {
        "EUR" => 0.92,
        "GBP" => 0.79,
        "JPY" => 152.0,
        "CAD" => 1.38,
        "AUD" => 1.53,
        "CHF" => 0.88,
        "CNY" => 7.24,
        "MXN" => 19.8,
        "BRL" => 5.75,
        "INR" => 84.5,
        "KRW" => 1380.0,
        "SEK" => 10.6,
        "NOK" => 10.9,
        "DKK" => 6.87,
        "PLN" => 4.02,
        "NZD" => 1.67,
        "SGD" => 1.34,
        "HKD" => 7.78,
        _ => return None,
    };
    Some((approx, false))
}

fn try_currency_convert(val: f64, u1: &str, u2: &str) -> Option<CalcResult> {
    let (r1, live1) = fx_rate_from_usd(u1)?;
    let (r2, live2) = fx_rate_from_usd(u2)?;
    let out = (val / r1) * r2;
    let c1 = u1.to_uppercase();
    let c2 = u2.to_uppercase();
    let sym = match c2.as_str() {
        "EUR" => "€",
        "USD" => "$",
        "GBP" => "£",
        "JPY" => "¥",
        _ => "",
    };
    let formatted = if sym.is_empty() {
        format!("{:.2} {}", out, c2)
    } else {
        format!("{}{:.2} {}", sym, out, c2)
    };
    Some(CalcResult {
        expr: format!("{:.2} {} -> {}", val, c1, c2),
        result: formatted,
        raw: format!("{:.2}", out),
        subtitle: if live1 && live2 {
            "Currency (ECB) · Enter to copy".into()
        } else {
            "Currency (rough offline estimate) · Enter to copy".into()
        },
        swatch: None,
    })
}

fn try_color_convert(s: &str) -> Option<CalcResult> {
    let rgb = if let Some(hex_s) = s.strip_prefix('#') {
        if hex_s.len() == 6 && hex_s.chars().all(|c| c.is_ascii_hexdigit()) {
            let r = u8::from_str_radix(&hex_s[0..2], 16).ok()?;
            let g = u8::from_str_radix(&hex_s[2..4], 16).ok()?;
            let b = u8::from_str_radix(&hex_s[4..6], 16).ok()?;
            Some([r, g, b])
        } else if hex_s.len() == 3 && hex_s.chars().all(|c| c.is_ascii_hexdigit()) {
            let r = u8::from_str_radix(&hex_s[0..1], 16).ok()? * 17;
            let g = u8::from_str_radix(&hex_s[1..2], 16).ok()? * 17;
            let b = u8::from_str_radix(&hex_s[2..3], 16).ok()? * 17;
            Some([r, g, b])
        } else {
            None
        }
    } else if let Some(inner) = s
        .to_lowercase()
        .strip_prefix("rgb(")
        .and_then(|x| x.strip_suffix(')'))
    {
        let parts: Vec<u8> = inner
            .split(',')
            .filter_map(|p| p.trim().parse::<u8>().ok())
            .collect();
        if parts.len() == 3 {
            Some([parts[0], parts[1], parts[2]])
        } else {
            None
        }
    } else {
        None
    }?;

    let [r, g, b] = rgb;
    let rf = r as f32 / 255.0;
    let gf = g as f32 / 255.0;
    let bf = b as f32 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let l = (max + min) * 0.5;
    let d = max - min;
    let (h, sat) = if d.abs() < 1e-6 {
        (0.0, 0.0)
    } else {
        let sat = d / (1.0 - (2.0 * l - 1.0).abs());
        let h = if (max - rf).abs() < 1e-6 {
            60.0 * (((gf - bf) / d).rem_euclid(6.0))
        } else if (max - gf).abs() < 1e-6 {
            60.0 * (((bf - rf) / d) + 2.0)
        } else {
            60.0 * (((rf - gf) / d) + 4.0)
        };
        (h, sat)
    };
    let hex_out = format!("#{:02x}{:02x}{:02x}", r, g, b);
    let rgb_str = format!("rgb({}, {}, {})", r, g, b);
    let hsl_str = format!("hsl({:.0}°, {:.0}%, {:.0}%)", h, sat * 100.0, l * 100.0);
    Some(CalcResult {
        expr: format!("{} · {}", rgb_str, hsl_str),
        result: hex_out.clone(),
        raw: if s.starts_with('#') { rgb_str } else { hex_out },
        subtitle: "Color Swatch · Enter to copy converted value".into(),
        swatch: Some(rgb),
    })
}

/// Daylight saving rules of the cities the World Clock knows.
#[derive(Clone, Copy)]
enum Dst {
    None,
    Eu,
    Us,
    Australia,
}

impl Dst {
    fn active(self, utc: NaiveDateTime, std_offset_min: i64) -> bool {
        // nth Sunday of a month at `hour`; n = 0 means the last one.
        let sunday = |month: u32, n: u8, hour: u32| -> Option<NaiveDateTime> {
            let day = if n == 0 {
                (25..=31).rev().find_map(|d| {
                    NaiveDate::from_ymd_opt(utc.year(), month, d).filter(|d| d.weekday() == Weekday::Sun)
                })
            } else {
                NaiveDate::from_weekday_of_month_opt(utc.year(), month, Weekday::Sun, n)
            };
            day?.and_hms_opt(hour, 0, 0)
        };
        let std_time = utc + chrono::Duration::minutes(std_offset_min);
        // Start and end; the end is given in standard time.
        let (now, start, end) = match self {
            Dst::None => return false,
            Dst::Eu => (utc, sunday(3, 0, 1), sunday(10, 0, 1)),
            Dst::Us => (std_time, sunday(3, 2, 2), sunday(11, 1, 1)),
            Dst::Australia => (std_time, sunday(10, 1, 2), sunday(4, 1, 2)),
        };
        let (Some(start), Some(end)) = (start, end) else { return false };
        if start < end { now >= start && now < end } else { now >= start || now < end }
    }
}

fn try_world_clock(s: &str) -> Option<CalcResult> {
    let low = s.to_lowercase();
    let city = if low == "utc" || low == "gmt" {
        "utc"
    } else {
        low.strip_prefix("time in ").or_else(|| low.strip_prefix("time "))?.trim()
    };
    // Standard UTC offset in minutes plus daylight saving rule (offline World Clock)
    let (label, offset_min, dst): (&str, i64, Dst) = match city {
        "utc" | "gmt" => ("UTC / GMT", 0, Dst::None),
        "london" | "uk" | "lisbon" | "portugal" | "dublin" | "ireland" => ("London / Lisbon", 0, Dst::Eu),
        "madrid" | "spain" | "paris" | "france" | "berlin" | "germany" | "rome" | "italy" | "amsterdam" | "cet" => {
            ("Madrid / CET", 60, Dst::Eu)
        }
        "athens" | "greece" | "helsinki" | "finland" | "kyiv" => ("Athens / EET", 120, Dst::Eu),
        "istanbul" | "turkey" | "moscow" => ("Istanbul / Moscow", 180, Dst::None),
        "dubai" | "uae" => ("Dubai (GST)", 240, Dst::None),
        "mumbai" | "delhi" | "india" | "ist" => ("India (IST)", 330, Dst::None),
        "singapore" | "sgt" | "beijing" | "shanghai" | "china" | "hong kong" => ("Singapore / HKT", 480, Dst::None),
        "tokyo" | "japan" | "jst" | "seoul" | "korea" => ("Tokyo / Seoul", 540, Dst::None),
        "sydney" | "melbourne" | "australia" => ("Sydney", 600, Dst::Australia),
        "nyc" | "new york" | "est" | "miami" | "toronto" | "boston" => ("New York / Eastern", -300, Dst::Us),
        "chicago" | "cst" | "dallas" => ("Chicago / Central", -360, Dst::Us),
        "mexico" | "mexico city" => ("Mexico City", -360, Dst::None),
        "bogota" | "colombia" | "lima" | "peru" => ("Bogotá / Lima", -300, Dst::None),
        "denver" | "mst" => ("Denver / Mountain", -420, Dst::Us),
        "sf" | "san francisco" | "la" | "los angeles" | "seattle" | "pst" => ("San Francisco / Pacific", -480, Dst::Us),
        "sao paulo" | "brazil" | "buenos aires" | "argentina" => ("São Paulo / ART", -180, Dst::None),
        _ => return None,
    };
    let now_utc = Utc::now().naive_utc();
    let shift = offset_min + if dst.active(now_utc, offset_min) { 60 } else { 0 };
    let there = now_utc + chrono::Duration::minutes(shift);
    let (hh, mm) = there.format("%H:%M").to_string().split_once(':').and_then(|(h, m)| {
        Some((h.parse::<i32>().ok()?, m.parse::<i32>().ok()?))
    })?;
    let t24 = format!("{:02}:{:02}", hh, mm);
    let (h12, ampm) = match hh {
        0 => (12, "AM"),
        1..=11 => (hh, "AM"),
        12 => (12, "PM"),
        _ => (hh - 12, "PM"),
    };
    let t12 = format!("{}:{:02} {}", h12, mm, ampm);
    Some(CalcResult {
        expr: format!("{} · {} {}", label, there.format("%a"), t12),
        result: t24.clone(),
        raw: format!("{} ({})", t24, label),
        subtitle: "World Clock · Enter to copy".into(),
        swatch: None,
    })
}

/// The definition, or a message that says why there is none.
fn lookup_definition(word: &str) -> Result<String, String> {
    let unreachable = || "Could not reach the dictionary. Check the connection and try again.".to_string();
    let not_found = || format!("No definition found for \"{word}\".");
    let url = format!(
        "https://api.dictionaryapi.dev/api/v2/entries/en/{}",
        urlencoding::encode(word)
    );
    let out = Command::new("curl")
        .args(["-fsS", "--max-time", "6", &url])
        .output()
        .map_err(|_| unreachable())?;
    if !out.status.success() {
        // 22: the server answered with an HTTP error. A word it lacks is a 404.
        let missing = out.status.code() == Some(22) && String::from_utf8_lossy(&out.stderr).contains("404");
        return Err(if missing { not_found() } else { unreachable() });
    }
    let v: Value = serde_json::from_slice(&out.stdout).map_err(|_| unreachable())?;
    let mut lines = Vec::new();
    if let Some(entry) = v.get(0) {
        let phon = entry
            .get("phonetic")
            .and_then(|x| x.as_str())
            .unwrap_or("");
        lines.push(format!("{} {}", word, phon).trim().to_string());
        if let Some(meanings) = entry.get("meanings").and_then(|m| m.as_array()) {
            for m in meanings.iter().take(3) {
                let pos = m.get("partOfSpeech").and_then(|x| x.as_str()).unwrap_or("");
                if let Some(defs) = m.get("definitions").and_then(|d| d.as_array()) {
                    for d in defs.iter().take(2) {
                        if let Some(txt) = d.get("definition").and_then(|x| x.as_str()) {
                            lines.push(format!("[{}] {}", pos, txt));
                        }
                    }
                }
            }
        }
    }
    // The first line is only the word itself.
    if lines.len() < 2 {
        Err(not_found())
    } else {
        Ok(lines.join("\n\n"))
    }
}

fn read_cpu_temp_c() -> Option<f64> {
    if let Ok(rd) = fs::read_dir("/sys/class/thermal") {
        for e in rd.flatten() {
            let p = e.path();
            if let Ok(t) = fs::read_to_string(p.join("type")) {
                if t.trim() == "x86_pkg_temp" {
                    if let Some(v) = fs::read_to_string(p.join("temp"))
                        .ok()
                        .and_then(|s| s.trim().parse::<f64>().ok())
                    {
                        return Some(v / 1000.0);
                    }
                }
            }
        }
    }
    if let Ok(rd) = fs::read_dir("/sys/class/hwmon") {
        for e in rd.flatten() {
            let p = e.path();
            if let Ok(nm) = fs::read_to_string(p.join("name")) {
                if nm.trim() == "coretemp" {
                    if let Some(v) = fs::read_to_string(p.join("temp1_input"))
                        .ok()
                        .and_then(|s| s.trim().parse::<f64>().ok())
                    {
                        return Some(v / 1000.0);
                    }
                }
            }
        }
    }
    fs::read_to_string("/sys/class/thermal/thermal_zone0/temp")
        .ok()
        .and_then(|s| s.trim().parse::<f64>().ok())
        .map(|m| m / 1000.0)
}

fn read_meminfo_summary() -> String {
    let Ok(txt) = fs::read_to_string("/proc/meminfo") else {
        return "?".into();
    };
    let mut total_kb = 0u64;
    let mut avail_kb = 0u64;
    for line in txt.lines() {
        if let Some(rest) = line.strip_prefix("MemTotal:") {
            total_kb = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("MemAvailable:") {
            avail_kb = rest
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
        }
    }
    if total_kb == 0 {
        return "?".into();
    }
    let used_kb = total_kb.saturating_sub(avail_kb);
    let to_gib = |kb: u64| kb as f64 / (1024.0 * 1024.0);
    format!(
        "{:.1} GiB used / {:.1} GiB total ({:.1} GiB avail)",
        to_gib(used_kb),
        to_gib(total_kb),
        to_gib(avail_kb)
    )
}

struct BatteryTelemetry {
    capacity: String,
    status: String,
    health: String,
    power_w: Option<f64>,
}

fn read_battery_telemetry() -> BatteryTelemetry {
    let base = Path::new("/sys/class/power_supply/BAT0");
    let cap = fs::read_to_string(base.join("capacity"))
        .unwrap_or_else(|_| "?".into())
        .trim()
        .to_string();
    let status = fs::read_to_string(base.join("status"))
        .unwrap_or_else(|_| "?".into())
        .trim()
        .to_string();
    let full: f64 = fs::read_to_string(base.join("charge_full"))
        .or_else(|_| fs::read_to_string(base.join("energy_full")))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0.0);
    let design: f64 = fs::read_to_string(base.join("charge_full_design"))
        .or_else(|_| fs::read_to_string(base.join("energy_full_design")))
        .ok()
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0.0);
    let health = if design > 0.0 {
        format!("{:.0}%", (full / design * 100.0).min(100.0))
    } else {
        "N/A".into()
    };
    let power_w = fs::read_to_string(base.join("power_now"))
        .ok()
        .and_then(|s| s.trim().parse::<f64>().ok())
        .map(|uw| uw.abs() / 1_000_000.0)
        .or_else(|| {
            let ua = fs::read_to_string(base.join("current_now"))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok())?;
            let uv = fs::read_to_string(base.join("voltage_now"))
                .ok()
                .and_then(|s| s.trim().parse::<f64>().ok())?;
            Some((ua.abs() * uv.abs()) / 1e12)
        });
    BatteryTelemetry {
        capacity: cap,
        status,
        health,
        power_w,
    }
}

/// Address of the interface that carries the default route. connect() on a UDP
/// socket only looks up the route; nothing is sent.
fn lan_ipv4() -> Option<String> {
    let s = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("192.0.2.1:9").ok()?;
    let ip = s.local_addr().ok()?.ip();
    (!ip.is_unspecified()).then(|| ip.to_string())
}

fn iface_ipv4(target_iface: &str) -> Option<String> {
    unsafe {
        let mut ifap: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut ifap) != 0 || ifap.is_null() {
            return None;
        }
        let mut cur = ifap;
        let mut found = None;
        while !cur.is_null() {
            let ifa = &*cur;
            if !ifa.ifa_name.is_null() && !ifa.ifa_addr.is_null() {
                let name = std::ffi::CStr::from_ptr(ifa.ifa_name).to_string_lossy();
                if name == target_iface && (*ifa.ifa_addr).sa_family as i32 == libc::AF_INET {
                    let sin = &*(ifa.ifa_addr as *const libc::sockaddr_in);
                    let ip = u32::from_be(sin.sin_addr.s_addr);
                    found = Some(format!(
                        "{}.{}.{}.{}",
                        (ip >> 24) & 0xff,
                        (ip >> 16) & 0xff,
                        (ip >> 8) & 0xff,
                        ip & 0xff
                    ));
                    break;
                }
            }
            cur = ifa.ifa_next;
        }
        libc::freeifaddrs(ifap);
        found
    }
}

fn read_fan_mode_label() -> String {
    fs::read_to_string(runtime_dir().join("quickintosh-fan-state.json"))
        .ok()
        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
        .map(|v| {
            let m = v.get("mode").and_then(|x| x.as_str()).unwrap_or("auto");
            let b = v.get("backend").and_then(|x| x.as_str()).unwrap_or("hp-wmi");
            if let Some(p) = v.get("target_pct").and_then(|x| x.as_u64()) {
                format!("{} {}% ({})", capitalize(m), p, b)
            } else {
                format!("{} ({})", capitalize(m), b)
            }
        })
        .unwrap_or_else(|| "Auto".into())
}

fn gather_system_stats() -> String {
    let bat = read_battery_telemetry();
    let watt_str = bat
        .power_w
        .map(|w| format!(" · {:.1}W", w))
        .unwrap_or_default();
    let cpu_temp = read_cpu_temp_c()
        .map(|c| format!("{:.1}°C", c))
        .unwrap_or_else(|| "?".into());
    let gov = fs::read_to_string("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")
        .unwrap_or_else(|_| "?".into())
        .trim()
        .to_string();
    let mem = read_meminfo_summary();
    let ts_ip = iface_ipv4("tailscale0").unwrap_or_else(|| "offline".into());
    let caffeine = if runtime_dir().join("quickintosh-caffeine").exists() { "ON" } else { "OFF" };
    let pl1 = fs::read_to_string("/sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw")
        .ok()
        .and_then(|s| s.trim().parse::<u64>().ok())
        .map(|u| format!("{}W", u / 1_000_000))
        .unwrap_or_else(|| "?".into());
    let pl2 = fs::read_to_string("/sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw")
        .ok()
        .and_then(|s| s.trim().parse::<u64>().ok())
        .map(|u| format!("{}W", u / 1_000_000))
        .unwrap_or_else(|| "?".into());
    let fan_mode = read_fan_mode_label();

    format!(
        "HP ENVY 13 · Quickintosh System Health\n\
         ────────────────────────────────────────\n\
         Battery:     {}% ({}){} · Health: {}\n\
         CPU:         {} · Governor: {} · RAPL: {} / {}\n\
         Cooling:     HP Fan ({}) · Caffeine: {}\n\
         Memory:      {}\n\
         Tailscale:   {} (TailClip :8787)\n\
         Display:     1920x1080 @ 1.2x HiDPI · Intel iHD VA-API",
        bat.capacity, bat.status, watt_str, bat.health, cpu_temp, gov, pl1, pl2, fan_mode, caffeine, mem, ts_ip
    )
}

fn unit_factor(u: &str) -> Option<(&'static str, f64)> {
    Some(match u {
        // Length (base: meter)
        "mm" => ("len", 0.001),
        "cm" | "centimeter" | "centimeters" => ("len", 0.01),
        "m" | "meter" | "meters" | "metre" | "metres" => ("len", 1.0),
        "km" | "kilometer" | "kilometers" => ("len", 1000.0),
        "in" | "inch" | "inches" => ("len", 0.0254),
        "ft" | "foot" | "feet" => ("len", 0.3048),
        "yd" | "yard" | "yards" => ("len", 0.9144),
        "mi" | "mile" | "miles" => ("len", 1609.344),
        // Mass (base: gram)
        "mg" => ("mass", 0.001),
        "g" | "gram" | "grams" => ("mass", 1.0),
        "kg" | "kilo" | "kilos" | "kilogram" | "kilograms" => ("mass", 1000.0),
        "t" | "tonne" | "tonnes" => ("mass", 1_000_000.0),
        "oz" | "ounce" | "ounces" => ("mass", 28.349523125),
        "lb" | "lbs" | "pound" | "pounds" => ("mass", 453.59237),
        "st" | "stone" => ("mass", 6350.29318),
        // Data (base: byte; SI decimal + IEC binary + bits)
        "bit" | "bits" => ("data", 0.125),
        "kbit" => ("data", 125.0),
        "mbit" => ("data", 125_000.0),
        "gbit" => ("data", 125_000_000.0),
        "b" | "byte" | "bytes" => ("data", 1.0),
        "kb" => ("data", 1_000.0),
        "mb" => ("data", 1_000_000.0),
        "gb" => ("data", 1_000_000_000.0),
        "tb" => ("data", 1_000_000_000_000.0),
        "kib" => ("data", 1024.0),
        "mib" => ("data", 1024.0 * 1024.0),
        "gib" => ("data", 1024.0 * 1024.0 * 1024.0),
        "tib" => ("data", 1024.0 * 1024.0 * 1024.0 * 1024.0),
        // Speed (base: m/s)
        "m/s" | "mps" => ("speed", 1.0),
        "km/h" | "kph" | "kmh" => ("speed", 1.0 / 3.6),
        "mph" => ("speed", 0.44704),
        "kt" | "kn" | "knot" | "knots" => ("speed", 1852.0 / 3600.0),
        // Volume (base: liter)
        "ml" => ("vol", 0.001),
        "cl" => ("vol", 0.01),
        "tbsp" => ("vol", 0.01478676478125),
        "tsp" => ("vol", 0.00492892159375),
        "l" | "liter" | "liters" | "litre" | "litres" => ("vol", 1.0),
        "gal" | "gallon" | "gallons" => ("vol", 3.785411784),
        "cup" | "cups" => ("vol", 0.2365882365),
        "floz" | "fl_oz" => ("vol", 0.0295735295625),
        "pt" | "pint" | "pints" => ("vol", 0.473176473),
        "qt" | "quart" | "quarts" => ("vol", 0.946352946),
        // Area (base: m2)
        "cm2" => ("area", 1e-4),
        "m2" | "sqm" => ("area", 1.0),
        "km2" | "sqkm" => ("area", 1_000_000.0),
        "sqft" | "ft2" => ("area", 0.09290304),
        "acre" | "acres" => ("area", 4046.8564224),
        "ha" | "hectare" | "hectares" => ("area", 10_000.0),
        // Time (base: second)
        "ms" => ("time", 0.001),
        "s" | "sec" | "secs" | "second" | "seconds" => ("time", 1.0),
        "min" | "mins" | "minute" | "minutes" => ("time", 60.0),
        "h" | "hr" | "hrs" | "hour" | "hours" => ("time", 3600.0),
        "d" | "day" | "days" => ("time", 86400.0),
        "wk" | "week" | "weeks" => ("time", 7.0 * 86400.0),
        "mo" | "month" | "months" => ("time", 30.0 * 86400.0),
        "yr" | "year" | "years" => ("time", 365.0 * 86400.0),
        _ => return None,
    })
}

struct ExprParser<'a> {
    bytes: &'a [u8],
    pos: usize,
    /// Inside a function call a comma separates arguments, not thousands.
    call_depth: usize,
}

impl<'a> ExprParser<'a> {
    fn new(s: &'a str) -> Self {
        Self { bytes: s.as_bytes(), pos: 0, call_depth: 0 }
    }
    fn skip_ws(&mut self) {
        while self.pos < self.bytes.len() && self.bytes[self.pos].is_ascii_whitespace() {
            self.pos += 1;
        }
    }
    fn peek(&mut self) -> Option<u8> {
        self.skip_ws();
        self.bytes.get(self.pos).copied()
    }
    fn peek_after_one(&self, from: usize) -> Option<u8> {
        let mut i = from;
        while i < self.bytes.len() && self.bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        self.bytes.get(i).copied()
    }
    fn parse_expr(&mut self) -> Option<f64> {
        let mut lhs = self.parse_term()?;
        while let Some(c) = self.peek() {
            if c == b'+' || c == b'-' {
                self.pos += 1;
                let rhs = self.parse_term()?;
                lhs = if c == b'+' { lhs + rhs } else { lhs - rhs };
            } else {
                break;
            }
        }
        Some(lhs)
    }
    fn parse_term(&mut self) -> Option<f64> {
        let mut lhs = self.parse_unary()?;
        while let Some(c) = self.peek() {
            if c == b'*' || c == b'/' || c == b'%' {
                self.pos += 1;
                let rhs = self.parse_unary()?;
                lhs = match c {
                    b'*' => lhs * rhs,
                    b'/' => lhs / rhs,
                    _ => lhs % rhs,
                };
            } else if c == b'(' || c.is_ascii_alphabetic() {
                // Implicit multiplication: 2pi, 2(3+4), (1+2)(3+4), 2sqrt(9)
                let rhs = self.parse_unary()?;
                lhs *= rhs;
            } else {
                break;
            }
        }
        Some(lhs)
    }
    fn parse_unary(&mut self) -> Option<f64> {
        match self.peek() {
            Some(b'-') => {
                self.pos += 1;
                Some(-self.parse_unary()?)
            }
            Some(b'+') => {
                self.pos += 1;
                self.parse_unary()
            }
            _ => self.parse_pow(),
        }
    }
    fn parse_pow(&mut self) -> Option<f64> {
        let base = self.parse_postfix()?;
        if self.peek() == Some(b'^') {
            self.pos += 1;
            let exp = self.parse_unary()?;
            if exp.abs() > 500.0 {
                return None;
            }
            return Some(base.powf(exp));
        }
        Some(base)
    }
    fn parse_postfix(&mut self) -> Option<f64> {
        let mut val = self.parse_primary()?;
        loop {
            match self.peek() {
                Some(b'!') => {
                    self.pos += 1;
                    if !val.is_finite() || val < 0.0 || val > 170.0 || val.fract().abs() > 1e-9 {
                        return None;
                    }
                    let n = val.round() as u64;
                    let mut acc = 1.0f64;
                    for k in 2..=n {
                        acc *= k as f64;
                    }
                    val = acc;
                }
                Some(b'%') => {
                    // Treat '%' as postfix percent unless followed by a primary operand (binary modulo)
                    let next = self.peek_after_one(self.pos + 1);
                    let starts_rhs = matches!(
                        next,
                        Some(b'0'..=b'9') | Some(b'.') | Some(b'(') | Some(b'a'..=b'z') | Some(b'A'..=b'Z')
                    );
                    if starts_rhs {
                        break;
                    }
                    self.pos += 1;
                    val /= 100.0;
                }
                _ => break,
            }
        }
        Some(val)
    }
    fn parse_primary(&mut self) -> Option<f64> {
        let c = self.peek()?;
        if c == b'(' {
            self.pos += 1;
            let v = self.parse_expr()?;
            if self.peek() != Some(b')') {
                return None;
            }
            self.pos += 1;
            return Some(v);
        }
        // Hex (0x...), binary (0b...), octal (0o...) integer literals
        if c == b'0' && self.pos + 1 < self.bytes.len() {
            let nxt = self.bytes[self.pos + 1];
            let radix = match nxt {
                b'x' | b'X' => Some(16u32),
                b'b' | b'B' => Some(2u32),
                b'o' | b'O' => Some(8u32),
                _ => None,
            };
            if let Some(rad) = radix {
                self.pos += 2;
                let start = self.pos;
                while self.pos < self.bytes.len() {
                    let b = self.bytes[self.pos];
                    let ok = b == b'_'
                        || match rad {
                            16 => b.is_ascii_hexdigit(),
                            2 => b == b'0' || b == b'1',
                            _ => (b'0'..=b'7').contains(&b),
                        };
                    if ok {
                        self.pos += 1;
                    } else {
                        break;
                    }
                }
                let raw = std::str::from_utf8(&self.bytes[start..self.pos])
                    .ok()?
                    .replace('_', "");
                if raw.is_empty() {
                    return None;
                }
                let n = i64::from_str_radix(&raw, rad).ok()?;
                return Some(n as f64);
            }
        }
        if c.is_ascii_digit() || c == b'.' {
            let start = self.pos;
            while self.pos < self.bytes.len()
                && (self.bytes[self.pos].is_ascii_digit() || self.bytes[self.pos] == b'.')
            {
                self.pos += 1;
            }
            // Thousands: "1,234,567"
            let digits = |from: usize| self.bytes[from.min(self.bytes.len())..].iter().take_while(|b| b.is_ascii_digit()).count();
            let mut end = self.pos;
            if self.call_depth == 0 && (1..=3).contains(&digits(start)) && end == start + digits(start) {
                while self.bytes.get(end) == Some(&b',') && digits(end + 1) == 3 {
                    end += 4;
                }
                if end > self.pos && self.bytes.get(end) == Some(&b'.') {
                    end += 1 + digits(end + 1);
                }
            }
            // Exponent: "1.5e3", "2e-6". A lone "e" stays Euler's number.
            if matches!(self.bytes.get(end), Some(b'e' | b'E')) {
                let sign = matches!(self.bytes.get(end + 1), Some(b'+' | b'-')) as usize;
                let n = digits(end + 1 + sign);
                if n > 0 {
                    end += 1 + sign + n;
                }
            }
            self.pos = end;
            let s = std::str::from_utf8(&self.bytes[start..end]).ok()?.replace(',', "");
            return s.parse::<f64>().ok();
        }
        if c.is_ascii_alphabetic() {
            let start = self.pos;
            while self.pos < self.bytes.len()
                && (self.bytes[self.pos].is_ascii_alphanumeric() || self.bytes[self.pos] == b'_')
            {
                self.pos += 1;
            }
            let ident = std::str::from_utf8(&self.bytes[start..self.pos])
                .ok()?
                .to_lowercase();
            match ident.as_str() {
                "pi" => return Some(std::f64::consts::PI),
                "e" => return Some(std::f64::consts::E),
                "tau" => return Some(std::f64::consts::TAU),
                _ => {}
            }
            if self.peek() != Some(b'(') {
                return None;
            }
            self.pos += 1;
            self.call_depth += 1;
            let mut args = vec![self.parse_expr()?];
            while self.peek() == Some(b',') {
                self.pos += 1;
                args.push(self.parse_expr()?);
            }
            self.call_depth -= 1;
            if self.peek() != Some(b')') {
                return None;
            }
            self.pos += 1;
            return match ident.as_str() {
                "sqrt" if args.len() == 1 => Some(args[0].sqrt()),
                "abs" if args.len() == 1 => Some(args[0].abs()),
                "round" if args.len() == 1 => Some(args[0].round()),
                "floor" if args.len() == 1 => Some(args[0].floor()),
                "ceil" if args.len() == 1 => Some(args[0].ceil()),
                "sin" if args.len() == 1 => Some(args[0].sin()),
                "cos" if args.len() == 1 => Some(args[0].cos()),
                "tan" if args.len() == 1 => Some(args[0].tan()),
                "log" | "log10" if args.len() == 1 => Some(args[0].log10()),
                "log2" if args.len() == 1 => Some(args[0].log2()),
                "ln" if args.len() == 1 => Some(args[0].ln()),
                "exp" if args.len() == 1 => Some(args[0].exp()),
                "min" if args.len() >= 2 => args.into_iter().reduce(f64::min),
                "max" if args.len() >= 2 => args.into_iter().reduce(f64::max),
                "pow" if args.len() == 2 => {
                    if args[1].abs() > 500.0 {
                        None
                    } else {
                        Some(args[0].powf(args[1]))
                    }
                }
                _ => None,
            };
        }
        None
    }
}

const WM_COMMANDS: &[(&str, &str, &str, &str)] = &[
    ("wm:left", "Left Half", "Snap active window to left half", "WM"),
    ("wm:right", "Right Half", "Snap active window to right half", "WM"),
    ("wm:top", "Top Half", "Snap active window to top half", "WM"),
    ("wm:bottom", "Bottom Half", "Snap active window to bottom half", "WM"),
    ("wm:top_left", "Top Left Quarter", "Snap window to top-left corner", "WM"),
    ("wm:top_right", "Top Right Quarter", "Snap window to top-right corner", "WM"),
    ("wm:bottom_left", "Bottom Left Quarter", "Snap window to bottom-left corner", "WM"),
    ("wm:bottom_right", "Bottom Right Quarter", "Snap window to bottom-right corner", "WM"),
    ("wm:maximize", "Maximize / Fill", "Fill work area keeping rounded corners", "WM"),
    ("wm:almost_max", "Almost Maximize", "Resize window to 90% centered", "WM"),
    ("wm:center", "Center Window", "Center window at comfortable size", "WM"),
    ("wm:float", "Toggle Floating", "Switch between tiled and floating", "WM"),
    ("wm:fullscreen", "Toggle Fullscreen", "Enter or exit true fullscreen", "WM"),
    ("wm:minimize", "Minimize Window", "Move active window to minimized shelf", "WM"),
    ("wm:restore_min", "Show Minimized Windows", "Toggle minimized windows shelf", "WM"),
    ("wm:close", "Close Active Window", "Close currently focused window", "WM"),
    ("layout:split50", "Layout: Coding Split 50/50", "Tile 2 active windows cleanly side-by-side", "WM"),
    ("layout:split70", "Layout: Focus Split 70/30", "Main window 70% left + secondary 30% right", "WM"),
];

const SYSTEM_COMMANDS: &[(&str, &str, &str, &str, &str)] = &[
    ("mode:windows", "Open Windows", "Switch to or close any open window (w <filter>)", "Windows", "WIN"),
    ("mode:kill", "Force Quit Applications", "Monitor & terminate running apps (kill / fq)", "System", "KILL"),
    ("mode:clipboard", "Clipboard History", "Browse & paste TailClip history across all devices", "Clipboard", "CLIP"),
    ("mode:snippets", "Snippets", "Search and expand saved text snippets", "Snippets", "SNIP"),
    ("mode:notes", "Quick Notes", "Open floating Markdown scratchpad", "Notes", "NOTE"),
    ("mode:files", "Search Files", "Fuzzy search files in your home folder", "Files", "FILE"),
    ("mode:ai", "Quick AI Chat", "Ask AI or run quick actions (Tab)", "AI", "AI"),
    ("sys:ocr", "Live Text OCR (Screen Region)", "Extract text from any image/video -> Universal Clipboard", "Capture", "CAP"),
    ("sys:qr_scan", "Scan QR Code on Screen", "Decode any QR code on screen -> Clipboard", "Capture", "CAP"),
    ("sys:record_toggle", "Record Screen / Stop Recording", "Toggle Intel VA-API screen recorder (Cmd+Shift+6)", "Capture", "CAP"),
    ("sys:cheatsheet", "Shortcuts Cheat Sheet", "View all macOS, Tinycast, TailClip & capture hotkeys", "Help", "NOTE"),
    ("sys:qr_clip", "QR Code from Clipboard", "Display scannable QR code for current clipboard", "Tools", "WEB"),
    ("sys:qr_tailclip", "TailClip Pairing QR Code", "Scan with phone to pair TailClip immediately", "TailClip", "CLIP"),
    ("sys:stats", "System Health & Battery Info", "Live battery health, CPU temp, RAPL, fan, RAM, Tailscale IP", "System", "SYS"),
    ("sys:fan_toggle", "Cooler Boost: Toggle Max Fan", "HP hardware fan: Max Cooling <-> Quiet Auto", "Cooling", "SYS"),
    ("sys:fan_silent", "Fan Curve: Silent", "Whisper-quiet curve (0% < 45°C, gentle ramp, 15W RAPL)", "Cooling", "SYS"),
    ("sys:fan_balanced", "Fan Curve: Balanced (MacBook)", "Silent idle -> smooth 52°C-86°C ramp (22W/30W RAPL)", "Cooling", "SYS"),
    ("sys:fan_perf", "Fan Curve: Performance", "Early aggressive cooling -> 100% at 80°C (25W/35W RAPL)", "Cooling", "SYS"),
    ("sys:fan_max", "Fan Speed: 100% Cooler Boost", "Lock maximum hardware fan cooling immediately", "Cooling", "SYS"),
    ("sys:fan_auto", "Fan Mode: BIOS Auto", "Restore HP firmware automatic fan control", "Cooling", "SYS"),
    ("sys:fan_edit", "Edit Custom Fan Curve JSON", "Customize temp/speed points in ~/.config/quickintosh/fan-curve.json", "Cooling", "NOTE"),
    ("sys:cam_studio", "Webcam: Studio Daylight Preset", "Crisp lighting, 50 Hz anti-flicker & backlight comp", "Camera", "CAP"),
    ("sys:cam_lowlight", "Webcam: Low-Light Boost", "High-gamma exposure & gain boost for dim rooms", "Camera", "CAP"),
    ("sys:cam_warm", "Webcam: Warm Key Light (4600K)", "Locked warm studio white balance", "Camera", "CAP"),
    ("sys:cam_reset", "Webcam: Reset to Auto", "Restore balanced camera defaults with 50 Hz anti-flicker", "Camera", "CAP"),
    ("sys:caffeine", "Toggle Caffeine (Keep Awake)", "Prevent idle dim, lock, or sleep on battery", "Power", "SYS"),
    ("sys:power_toggle", "Toggle Low Power Mode", "Switch between Low Power and Automatic", "Power", "SYS"),
    ("sys:power_perf", "High Power Mode", "Full CPU performance & active cooling", "Power", "SYS"),
    ("sys:power_eco", "Low Power Mode", "Reduced CPU power cap & silent fan curve", "Power", "SYS"),
    ("sys:refresh_40", "Display: 40 Hz (Eco)", "Lower refresh rate of the built-in display to save battery", "Power", "SYS"),
    ("sys:refresh_60", "Display: 60 Hz", "Normal refresh rate of the built-in display", "Power", "SYS"),
    ("sys:audio_switch", "Switch Audio Output", "Cycle between B&O Speakers and Bluetooth / HDMI", "Audio", "SYS"),
    ("sys:paste_plain", "Convert Clipboard to Plain Text", "Strip rich HTML formatting from clipboard", "Clipboard", "CLIP"),
    ("sys:lock", "Lock Screen (Touch ID)", "Lock immediately with Touch ID / hyprlock", "System", "LOCK"),
    ("sys:sleep", "Sleep", "Suspend-then-hibernate this laptop", "System", "SYS"),
    ("sys:nightshift", "Toggle Night Shift", "Switch warm evening color tint", "System", "SYS"),
    ("sys:dnd", "Toggle Do Not Disturb", "Silence desktop notifications", "System", "SYS"),
    ("sys:darkmode", "Toggle Dark / Light Mode", "Switch Quickintosh appearance", "System", "SYS"),
    ("sys:screenshot_full", "Screenshot Fullscreen", "Save fullscreen capture + copy to clipboard", "System", "CAP"),
    ("sys:screenshot_region", "Screenshot Region", "Capture selected region / OCR / annotate", "System", "CAP"),
    ("sys:colorpicker", "Color Picker", "Pick hex color from screen", "System", "CAP"),
    ("sys:emoji", "Emoji Picker", "Open Quickintosh Emoji picker", "System", "SYS"),
    ("sys:launchpad", "Launchpad", "Open full-screen app grid", "System", "SYS"),
    ("sys:control_center", "Control Center", "Open Quickintosh Control Center", "System", "SYS"),
    ("sys:notifications", "Notification Center", "Open notifications drawer", "System", "SYS"),
    ("sys:tailclip", "Open TailClip Universal Clipboard", "Open TailClip web app & device pairing", "TailClip", "CLIP"),
    ("sys:dock_autohide", "Toggle Dock Auto-Hide", "Show or auto-hide the Quickintosh Dock", "System", "SYS"),
    ("sys:reload_shell", "Reload Quickintosh Shell", "Reload Quickintosh bar, dock & widgets via IPC", "System", "SYS"),
    ("sys:reload_hypr", "Reload Hyprland Config", "Reload Hyprland & Quickintosh rules", "System", "SYS"),
    ("sys:empty_trash", "Empty Trash", "Permanently empty ~/.local/share/Trash", "System", "SYS"),
    ("sys:reboot", "Restart Laptop", "Reboot EndeavourOS / Quickintosh", "System", "SYS"),
    ("sys:poweroff", "Shut Down", "Power off laptop", "System", "SYS"),
];

/// "25m focus", "1h30m", "1 h 30 min tea", "90 seconds", "10" (minutes).
/// Returns the length in seconds and the label.
fn parse_timer_spec(spec: &str) -> Option<(u64, String)> {
    let mut rest = spec.trim();
    let mut total = 0.0f64;
    let mut parts = 0;
    let mut after_hours = false;
    loop {
        let num_len = rest.find(|c: char| !c.is_ascii_digit() && c != '.').unwrap_or(rest.len());
        let Ok(val) = rest[..num_len].parse::<f64>() else { break };
        let after = &rest[num_len..];
        let word_start = after.trim_start();
        let unit_len = word_start.find(|c: char| !c.is_alphabetic()).unwrap_or(word_start.len());
        let mult = match word_start[..unit_len].to_lowercase().as_str() {
            "s" | "sec" | "secs" | "second" | "seconds" => 1.0,
            "m" | "min" | "mins" | "minute" | "minutes" => 60.0,
            "h" | "hr" | "hrs" | "hour" | "hours" => 3600.0,
            _ => 0.0,
        };
        if mult > 0.0 {
            total += val * mult;
            parts += 1;
            after_hours = mult == 3600.0;
            rest = word_start[unit_len..].trim_start();
            continue;
        }
        // A bare number is minutes, but only as the whole length: in
        // "25m 3 eggs" the 3 belongs to the label.
        if parts == 0 {
            if !after.is_empty() && !after.starts_with(char::is_whitespace) {
                return None;
            }
            total = val * 60.0;
            parts = 1;
            rest = word_start;
        } else if after_hours && after.is_empty() && val < 60.0 {
            total += val * 60.0; // "1h30"
            rest = "";
        }
        break;
    }
    let secs = total.round() as u64;
    if parts == 0 || secs == 0 || secs > 86400 {
        return None;
    }
    Some((secs, rest.to_string()))
}

fn format_duration(secs: u64) -> String {
    if secs >= 3600 {
        let h = secs / 3600;
        let m = (secs % 3600) / 60;
        if m > 0 { format!("{}h {}m", h, m) } else { format!("{}h", h) }
    } else if secs >= 60 {
        let m = secs / 60;
        let s = secs % 60;
        if s > 0 { format!("{}m {}s", m, s) } else { format!("{}m", m) }
    } else {
        format!("{}s", secs)
    }
}

/// Change the timer list. The lock is shared with quickintosh-helperd, which
/// removes timers when they ring; without it one side could undo the other.
fn update_timers(dir: &Path, change: impl FnOnce(&mut Vec<Value>)) {
    let lock = fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(dir.join("tinycast-timers.lock"));
    if let Ok(l) = &lock {
        unsafe { libc::flock(l.as_raw_fd(), libc::LOCK_EX) };
    }
    let path = dir.join("tinycast-timers.json");
    let mut list: Vec<Value> = read_json(&path).unwrap_or_default();
    change(&mut list);
    let tmp = dir.join("tinycast-timers.json.tmp");
    if let Ok(s) = serde_json::to_string(&list) {
        if fs::write(&tmp, s).is_ok() {
            let _ = fs::rename(&tmp, &path);
        }
    }
}

fn start_timer(secs: u64, label: &str) {
    let ends_at = Utc::now().timestamp() + secs as i64;
    let label = if label.is_empty() { format!("{} Timer", format_duration(secs)) } else { label.to_string() };
    update_timers(&runtime_dir(), |list| {
        list.push(serde_json::json!({ "label": label, "ends_at": ends_at }));
    });
}

pub fn active_timers() -> Vec<(i64, String, u64)> {
    let path = &runtime_dir().join("tinycast-timers.json");
    let list: Vec<Value> = fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();
    let now = Utc::now().timestamp();
    let mut out = Vec::new();
    for item in list {
        let ends = item.get("ends_at").and_then(|v| v.as_i64()).unwrap_or(0);
        if ends > now {
            let label = item
                .get("label")
                .and_then(|v| v.as_str())
                .unwrap_or("Timer")
                .to_string();
            out.push((ends, label, (ends - now) as u64));
        }
    }
    out.sort_by_key(|x| x.0);
    out
}

pub fn has_active_timers() -> bool {
    !active_timers().is_empty()
}

fn cancel_timer(target_ends_at: i64) {
    update_timers(&runtime_dir(), |list| {
        list.retain(|item| item.get("ends_at").and_then(|v| v.as_i64()) != Some(target_ends_at));
    });
}

fn format_mm_ss(secs: u64) -> String {
    if secs >= 3600 {
        format!("{}:{:02}:{:02}", secs / 3600, (secs % 3600) / 60, secs % 60)
    } else {
        format!("{:02}:{:02}", secs / 60, secs % 60)
    }
}

fn read_urandom(buf: &mut [u8]) -> bool {
    fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(buf))
        .is_ok()
}

fn b64_encode(data: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 63) as usize] as char);
        out.push(TABLE[((n >> 12) & 63) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[((n >> 6) & 63) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(TABLE[(n & 63) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn b64_decode(s: &str) -> Option<String> {
    let mut vals: Vec<u8> = Vec::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_whitespace() || b == b'=' {
            continue;
        }
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            _ => return None,
        };
        vals.push(v);
    }
    let mut out = Vec::with_capacity(vals.len() * 3 / 4);
    let mut i = 0;
    while i + 1 < vals.len() {
        let a = vals[i];
        let b = vals[i + 1];
        out.push((a << 2) | (b >> 4));
        if i + 2 < vals.len() {
            let c = vals[i + 2];
            out.push((b << 4) | (c >> 2));
            if i + 3 < vals.len() {
                let d = vals[i + 3];
                out.push((c << 6) | d);
            }
        }
        i += 4;
    }
    String::from_utf8(out).ok()
}

fn try_dev_utility(s: &str) -> Option<CalcResult> {
    let low = s.to_lowercase();

    // 1. UUID v4 generator ("uuid")
    if low == "uuid" {
        let mut b = [0u8; 16];
        if !read_urandom(&mut b) {
            return None;
        }
        b[6] = (b[6] & 0x0f) | 0x40;
        b[8] = (b[8] & 0x3f) | 0x80;
        let uuid = format!(
            "{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
            b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
            b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]
        );
        return Some(CalcResult {
            expr: "Random UUID v4".into(),
            result: uuid.clone(),
            raw: uuid,
            subtitle: "Dev Tool · Enter to copy · Cmd+R regenerate".into(),
            swatch: None,
        });
    }

    // 2. Strong Password generator ("pass" or "pass 24")
    if low == "pass" || low.starts_with("pass ") {
        let len: usize = if low == "pass" {
            20
        } else {
            let rest = low[5..].trim();
            match rest.parse::<usize>() {
                Ok(n) => n.clamp(8, 64),
                Err(_) => return None,
            }
        };
        const ALPHA: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*_-+=";
        // Skip bytes past the last full multiple of the alphabet: a plain modulo
        // would make its first characters more likely.
        let fair = 256 - 256 % ALPHA.len();
        let mut pw = String::with_capacity(len);
        while pw.len() < len {
            let mut rnd = [0u8; 64];
            if !read_urandom(&mut rnd) {
                return None;
            }
            let picks = rnd.iter().map(|&v| v as usize).filter(|&v| v < fair);
            pw.extend(picks.take(len - pw.len()).map(|v| ALPHA[v % ALPHA.len()] as char));
        }
        return Some(CalcResult {
            expr: format!("Secure Password ({} chars)", len),
            result: pw.clone(),
            raw: pw,
            subtitle: "Dev Tool · Enter to copy · Cmd+R regenerate".into(),
            swatch: None,
        });
    }

    // 3. Base64 encode / decode ("b64 hello" / "unb64 aGVsbG8=")
    if low.starts_with("b64 ") && s.len() > 4 {
        let payload = &s[4..];
        let enc = b64_encode(payload.as_bytes());
        return Some(CalcResult {
            expr: format!("Base64 Encode ({} bytes)", payload.len()),
            result: enc.clone(),
            raw: enc,
            subtitle: "Base64 · Enter to copy".into(),
            swatch: None,
        });
    }
    if low.starts_with("unb64 ") && s.len() > 6 {
        let payload = s[6..].trim();
        if let Some(dec) = b64_decode(payload) {
            return Some(CalcResult {
                expr: "Base64 Decode".into(),
                result: dec.clone(),
                raw: dec,
                subtitle: "Base64 · Enter to copy".into(),
                swatch: None,
            });
        }
    }

    // 4. Unix Timestamp ("ts", "epoch", or 10/13-digit epoch)
    if low == "ts" || low == "epoch" || low == "unix" {
        let now_u = Utc::now();
        let now_l = Local::now();
        let ts = now_u.timestamp();
        return Some(CalcResult {
            expr: format!("{} Local · {} UTC", now_l.format("%Y-%m-%d %H:%M:%S"), now_u.format("%H:%M:%S")),
            result: ts.to_string(),
            raw: ts.to_string(),
            subtitle: "Unix Epoch · Enter to copy · Cmd+R refresh".into(),
            swatch: None,
        });
    }
    if (s.len() == 10 || s.len() == 13) && s.bytes().all(|b| b.is_ascii_digit()) {
        if let Ok(raw_n) = s.parse::<i64>() {
            let secs = if s.len() == 13 { raw_n / 1000 } else { raw_n };
            if (946_684_800..=4_102_444_800).contains(&secs) {
                if let Some(dt_utc) = DateTime::from_timestamp(secs, 0) {
                    let dt_loc: DateTime<Local> = dt_utc.with_timezone(&Local);
                    let loc_str = dt_loc.format("%Y-%m-%d %H:%M:%S").to_string();
                    let utc_str = dt_utc.format("%Y-%m-%d %H:%M UTC").to_string();
                    return Some(CalcResult {
                        expr: format!("Epoch {} -> {}", s, utc_str),
                        result: loc_str.clone(),
                        raw: loc_str,
                        subtitle: "Timestamp Converter · Enter to copy".into(),
                        swatch: None,
                    });
                }
            }
        }
    }

    // 5. Instant Local + Tailscale IP ("ip" / "myip")
    if low == "ip" || low == "myip" {
        let lan = lan_ipv4().unwrap_or_else(|| "offline".into());
        let ts = iface_ipv4("tailscale0").unwrap_or_else(|| "offline".into());
        let copy_val = if ts != "offline" { ts.clone() } else { lan.clone() };
        return Some(CalcResult {
            expr: format!("LAN: {} · Tailscale: {}", lan, ts),
            result: copy_val.clone(),
            raw: copy_val,
            subtitle: "Network IP · Enter to copy Tailscale IP".into(),
            swatch: None,
        });
    }

    // 6. Live Telemetry ("temp" / "thermals" / "battery" / "bat") — zero forks!
    if matches!(low.as_str(), "temp" | "thermals" | "thermal") {
        let temp_str = read_cpu_temp_c()
            .map(|c| format!("{:.1}°C", c))
            .unwrap_or_else(|| "N/A".into());
        let fan_mode = read_fan_mode_label();
        let gov = fs::read_to_string("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")
            .unwrap_or_else(|_| "?".into())
            .trim()
            .to_string();
        let pl1 = fs::read_to_string("/sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw")
            .ok()
            .and_then(|s| s.trim().parse::<u64>().ok())
            .map(|u| format!("{}W", u / 1_000_000))
            .unwrap_or_else(|| "?".into());
        let pl2 = fs::read_to_string("/sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw")
            .ok()
            .and_then(|s| s.trim().parse::<u64>().ok())
            .map(|u| format!("{}W", u / 1_000_000))
            .unwrap_or_else(|| "?".into());
        return Some(CalcResult {
            expr: format!("CPU Package · Fan: {} · {} · {}/{}", fan_mode, gov, pl1, pl2),
            result: temp_str.clone(),
            raw: temp_str,
            subtitle: "Live Thermals · Enter to copy · Cmd+R refresh".into(),
            swatch: None,
        });
    }
    if matches!(low.as_str(), "battery" | "bat") {
        let bat = read_battery_telemetry();
        let watt_str = bat
            .power_w
            .map(|w| format!("{:.1}W", w))
            .unwrap_or_else(|| "0.0W".into());
        let res = format!("{}%", bat.capacity);
        let raw = format!("{}% ({}, {})", bat.capacity, bat.status, watt_str);
        return Some(CalcResult {
            expr: format!("{} · {} · Health {}", bat.status, watt_str, bat.health),
            result: res,
            raw,
            subtitle: "Live Battery · Enter to copy · Cmd+R refresh".into(),
            swatch: None,
        });
    }

    None
}

fn shortcuts_cheatsheet() -> String {
    "Quickintosh · Shortcuts Cheat Sheet\n\
     ──────────────────────────────────────────────────────────────\n\
     Cmd + Space          Tinycast Command Palette (Tab = Quick AI)\n\
     Cmd + Alt + V        TailClip Universal Clipboard History\n\
     Cmd + Alt + N        Floating Markdown Notes (auto-saved)\n\
     Cmd + Shift + V      Paste as Plain Text (strip formatting)\n\
     Cmd + Shift + 3/4/5  Fullscreen / Region / Screen Toolkit\n\
     Cmd + Shift + 6      Toggle VA-API Screen Recorder (~/Videos)\n\
     Cmd + Shift + O      Live Text OCR -> Universal Clipboard\n\
     Cmd + Shift + Q      Scan QR Code on Screen -> Clipboard\n\
     Cmd + Alt + A        Switch Audio Output (B&O / BT / HDMI)\n\
     Ctrl + Alt + Arrows  Snap Window (Halves / Return Max / C)\n\
     Cmd + Ctrl + Q       Lock Screen (Touch ID + Password)\n\
     Tinycast Triggers:   w <win> | kill / fq | temp | bat | uuid | pass 20\n\
                          b64 <txt> | ts | ip | :emoji | qr <txt> | timer 25m"
        .to_string()
}

const EMOJI_LIST: &[(&str, &str, &str, &str)] = &[
    ("fire", "Fire", "🔥", "hot flame lit burn"),
    ("rocket", "Rocket", "🚀", "launch ship space fast"),
    ("sparkles", "Sparkles", "✨", "magic shine clean star"),
    ("check", "White Check Mark", "✅", "done ok yes green"),
    ("x", "Cross Mark", "❌", "no wrong error cancel"),
    ("warn", "Warning", "⚠️", "alert caution danger"),
    ("heart", "Red Heart", "❤️", "love like"),
    ("thumbsup", "Thumbs Up", "👍", "yes ok good approve"),
    ("thumbsdown", "Thumbs Down", "👎", "no bad reject"),
    ("clap", "Clapping Hands", "👏", "bravo applause"),
    ("pray", "Folded Hands", "🙏", "thanks please"),
    ("100", "Hundred Points", "💯", "perfect score"),
    ("tada", "Party Popper", "🎉", "celebrate congrats"),
    ("laugh", "Face with Tears of Joy", "😂", "lol haha funny"),
    ("smile", "Grinning Face", "😄", "happy grin"),
    ("wink", "Winking Face", "😉", "wink"),
    ("cool", "Sunglasses", "😎", "cool shades"),
    ("think", "Thinking Face", "🤔", "hmm wonder"),
    ("mindblown", "Exploding Head", "🤯", "wow amazed"),
    ("eyes", "Eyes", "👀", "look see watch"),
    ("wave", "Waving Hand", "👋", "hello hi bye"),
    ("muscle", "Flexed Biceps", "💪", "strong power"),
    ("brain", "Brain", "🧠", "smart idea think"),
    ("bulb", "Light Bulb", "💡", "idea tip bright"),
    ("zap", "High Voltage", "⚡", "fast bolt lightning"),
    ("star", "Star", "⭐", "favorite gold"),
    ("sun", "Sun", "☀️", "weather bright day"),
    ("moon", "Crescent Moon", "🌙", "night dark sleep"),
    ("cloud", "Cloud", "☁️", "weather sky"),
    ("rain", "Rain Cloud", "🌧️", "weather water"),
    ("coffee", "Hot Coffee", "☕", "caffeine drink morning"),
    ("pizza", "Pizza", "🍕", "food slice"),
    ("beer", "Beer Mug", "🍺", "drink cheers"),
    ("laptop", "Laptop", "💻", "computer code mac dev"),
    ("phone", "Mobile Phone", "📱", "iphone android"),
    ("keyboard", "Keyboard", "⌨️", "type shortcut"),
    ("wrench", "Wrench", "🔧", "fix tool config"),
    ("gear", "Gear", "⚙️", "settings system"),
    ("bug", "Bug", "🐛", "issue debug fix"),
    ("lock", "Locked", "🔒", "security privacy"),
    ("key", "Key", "🔑", "password auth token"),
    ("link", "Link", "🔗", "url chain"),
    ("clip", "Clipboard", "📋", "copy paste notes"),
    ("memo", "Memo", "📝", "note write edit"),
    ("folder", "Folder", "📁", "files directory"),
    ("search", "Magnifying Glass", "🔍", "find lookup"),
    ("bell", "Bell", "🔔", "notification alert"),
    ("timer", "Timer Clock", "⏱️", "stopwatch countdown"),
    ("calendar", "Calendar", "📅", "date schedule"),
    ("chart", "Chart Increasing", "📈", "growth stats metrics"),
    ("music", "Musical Note", "🎵", "audio sound song"),
    ("headphones", "Headphones", "🎧", "audio music airpods"),
    ("camera", "Camera", "📷", "photo screenshot"),
    ("video", "Movie Camera", "🎥", "record screen"),
    ("globe", "Globe", "🌍", "world web internet"),
    ("pin", "Pushpin", "📌", "pinned favorite"),
    ("trash", "Wastebasket", "🗑️", "delete remove"),
    ("arrow_right", "Right Arrow", "➡️", "next direction"),
    ("apple", "Red Apple", "🍎", "mac quickintosh"),
    ("penguin", "Penguin", "🐧", "linux arch"),
];

/// The active window on the left, the one used before it on the right.
fn layout_lua(ratio: f64) -> String {
    format!(
        r#"
local aw = hl.get_active_window()
if not aw or not aw.workspace then return end
local m = (MACOS_SNAP and MACOS_SNAP.window_monitor and MACOS_SNAP.window_monitor(aw)) or hl.get_active_monitor()
if not m then return end
local z = (MACOS_SNAP and MACOS_SNAP.compute_zones) and MACOS_SNAP.compute_zones(m) or nil
local gap = (z and z.gap) or 10
local wx, wy, ww, wh
if z and z.fill then
    wx, wy, ww, wh = z.fill.x, z.fill.y, z.fill.w, z.fill.h
else
    local sc = (m.scale and m.scale > 0) and m.scale or 1.0
    local mx, my = m.x or 0, m.y or 0
    local mw, mh = math.floor((m.width or 1920) / sc + 0.5), math.floor((m.height or 1080) / sc + 0.5)
    local top = (MACOS_SNAP and MACOS_SNAP.top_bar_height and MACOS_SNAP.top_bar_height(m)) or 35
    wx, wy = mx + gap, my + top + gap
    ww, wh = mw - gap * 2, mh - top - gap * 2
end
local rank = (MACOS_SNAP and MACOS_SNAP.focus_rank) or function(w)
    local h = w.focus_history_id
    return (type(h) == "number" and h >= 0) and h or 999998
end
local picked = {{ aw }}
for _, w in ipairs(hl.get_workspace_windows(aw.workspace)) do
    if w.address ~= aw.address and not w.hidden and not w.pinned
        and (not picked[2] or rank(w) < rank(picked[2])) then
        picked[2] = w
    end
end
if #picked == 1 then
    local sel = "address:" .. picked[1].address
    if MACOS_SNAP and MACOS_SNAP.record_pre_snap then MACOS_SNAP.record_pre_snap(picked[1], "fill") end
    hl.dispatch(hl.dsp.window.fullscreen_state({{ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }}))
    hl.dispatch(hl.dsp.window.float({{ action = "enable", window = sel }}))
    hl.dispatch(hl.dsp.window.resize({{ x = ww, y = wh, exact = true, window = sel }}))
    hl.dispatch(hl.dsp.window.move({{ x = wx, y = wy, exact = true, window = sel }}))
    return
end
local w1 = math.floor((ww - gap) * {ratio})
local w2 = ww - gap - w1
local specs = {{
    {{ win = picked[1], zone = "left",  x = wx,            y = wy, w = w1, h = wh }},
    {{ win = picked[2], zone = "right", x = wx + w1 + gap, y = wy, w = w2, h = wh }},
}}
for _, sp in ipairs(specs) do
    local sel = "address:" .. sp.win.address
    if MACOS_SNAP and MACOS_SNAP.record_pre_snap then MACOS_SNAP.record_pre_snap(sp.win, sp.zone) end
    hl.dispatch(hl.dsp.window.fullscreen_state({{ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }}))
    hl.dispatch(hl.dsp.window.float({{ action = "enable", window = sel }}))
    hl.dispatch(hl.dsp.window.resize({{ x = sp.w, y = sp.h, exact = true, window = sel }}))
    hl.dispatch(hl.dsp.window.move({{ x = sp.x, y = sp.y, exact = true, window = sel }}))
end
-- Nothing may cover the pair; the active window ends on top.
for i = 2, 1, -1 do
    hl.dispatch(hl.dsp.window.alter_zorder({{ mode = "top", window = "address:" .. picked[i].address }}))
end
"#
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_calculator_and_conversions() {
        assert_eq!(try_calculate("2 + 3 * 4").unwrap().raw, "14");
        assert_eq!(try_calculate("25% of 400").unwrap().raw, "100");
        assert_eq!(try_calculate("255 to hex").unwrap().raw, "0xff");
        assert_eq!(try_calculate("0xff to dec").unwrap().raw, "255");
        assert_eq!(try_calculate("493 to oct").unwrap().raw, "0o755");
        assert_eq!(try_calculate("0o755 to dec").unwrap().raw, "493");
        // Bare radix auto-conversion
        assert_eq!(try_calculate("0xff").unwrap().raw, "255");
        assert_eq!(try_calculate("0b101010").unwrap().raw, "42");
        assert_eq!(try_calculate("0o755").unwrap().raw, "493");
        // Temperature & linear units including "10 in in cm"
        assert_eq!(try_calculate("100 c to f").unwrap().raw, "212.00");
        assert_eq!(try_calculate("10 km to m").unwrap().raw, "10000");
        assert_eq!(try_calculate("10 in in cm").unwrap().raw, "25.4");
        // IEC/SI data, speed, volume, area, time
        assert_eq!(try_calculate("1 gib to mib").unwrap().raw, "1024");
        assert_eq!(try_calculate("1 gb to mb").unwrap().raw, "1000");
        assert_eq!(try_calculate("1 b to bit").unwrap().raw, "8");
        assert_eq!(try_calculate("36 km/h to m/s").unwrap().raw, "10");
        assert_eq!(try_calculate("1000 ml to l").unwrap().raw, "1");
        assert_eq!(try_calculate("1 ha to m2").unwrap().raw, "10000");
        assert_eq!(try_calculate("2 wk to d").unwrap().raw, "14");
        assert_eq!(try_calculate("1500 ms to s").unwrap().raw, "1.5");
        // Enhanced ExprParser: hex/bin literals, implicit mul, factorial, postfix %, log2, min/max/pow
        assert_eq!(try_calculate("0xff + 1").unwrap().raw, "256");
        assert_eq!(try_calculate("0b1010 * 2").unwrap().raw, "20");
        assert_eq!(try_calculate("2(3 + 4)").unwrap().raw, "14");
        let two_pi: f64 = try_calculate("2pi").unwrap().raw.parse().unwrap();
        assert!((two_pi - std::f64::consts::TAU).abs() < 1e-6);
        assert_eq!(try_calculate("5!").unwrap().raw, "120");
        assert_eq!(try_calculate("50%").unwrap().raw, "0.5");
        assert_eq!(try_calculate("200 * 15%").unwrap().raw, "30");
        assert_eq!(try_calculate("10 % 3").unwrap().raw, "1");
        assert_eq!(try_calculate("log2(1024)").unwrap().raw, "10");
        assert_eq!(try_calculate("min(9, 3, 7)").unwrap().raw, "3");
        assert_eq!(try_calculate("max(9, 3, 7)").unwrap().raw, "9");
        assert_eq!(try_calculate("pow(2, 10)").unwrap().raw, "1024");
        // Negative decimals in (-1, 0) must keep minus sign, and unary '-' binds after '^'
        assert_eq!(try_calculate("1 - 1.5").unwrap().result, "-0.5");
        assert_eq!(try_calculate("31 f to c").unwrap().result, "-0.555556 °C");
        assert_eq!(try_calculate("-2^2").unwrap().result, "-4");
        assert_eq!(try_calculate("(-2)^2").unwrap().result, "4");
        assert_eq!(try_calculate("2^-3").unwrap().result, "0.125");
        assert_eq!(try_calculate("2^3^2").unwrap().result, "512");
        assert!(hypr_reply_ok(Some("ok\n".into())));
        assert!(!hypr_reply_ok(Some("error: syntax\n".into())));
        assert!(!hypr_reply_ok(None));
        // Colors & world clock
        let col = try_calculate("#a7c080").unwrap();
        assert_eq!(col.swatch, Some([0xa7, 0xc0, 0x80]));
        assert_eq!(col.raw, "rgb(167, 192, 128)");
        assert!(try_calculate("time in tokyo").is_some());
    }

    #[test]
    fn test_telemetry_and_proc_scan() {
        assert!(try_calculate("temp").is_some());
        assert!(try_calculate("thermals").is_some());
        assert!(try_calculate("battery").is_some());
        assert!(try_calculate("bat").is_some());
        let stats = gather_system_stats();
        assert!(stats.contains("Memory:"));
        assert!(stats.contains("Battery:"));
        let mut total = 0u64;
        let mut ticks = HashMap::new();
        let procs = scan_processes(&[], &mut total, &mut ticks);
        let self_pid = std::process::id();
        assert!(procs.iter().all(|p| p.pid != self_pid));
    }

    #[test]
    fn test_dev_utilities() {
        let u = try_calculate("uuid").unwrap().raw;
        assert_eq!(u.len(), 36);
        assert_eq!(&u[14..15], "4");
        let p = try_calculate("pass 24").unwrap().raw;
        assert_eq!(p.len(), 24);
        let enc = try_calculate("b64 Quickintosh!").unwrap().raw;
        assert_eq!(enc, "UXVpY2tpbnRvc2gh");
        let dec = try_calculate("unb64 UXVpY2tpbnRvc2gh").unwrap().raw;
        assert_eq!(dec, "Quickintosh!");
        let ts = try_calculate("1700000000").unwrap();
        assert!(ts.expr.contains("2023-11-14"));
    }

    #[test]
    fn test_timers_and_fuzzy() {
        assert_eq!(parse_timer_spec("25m focus"), Some((1500, "focus".into())));
        assert_eq!(parse_timer_spec("90s"), Some((90, String::new())));
        assert_eq!(format_mm_ss(125), "02:05");
        assert!(fuzzy_score("gho", "Ghostty") > fuzzy_score("gho", "Something else"));
        assert_eq!(fuzzy_score("zzz", "Ghostty"), 0);
    }

    fn temp_dir(tag: &str) -> PathBuf {
        let d = env::temp_dir().join(format!("tinycast-test-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    fn calc(q: &str) -> String {
        try_calculate(q).unwrap_or_else(|| panic!("no result for {q:?}")).raw
    }

    #[test]
    fn numbers_with_thousands_and_exponents() {
        assert_eq!(calc("1,234 + 1"), "1235");
        assert_eq!(calc("1,234,567.5 * 2"), "2469135");
        assert_eq!(calc("1.5e3 + 1"), "1501");
        assert_eq!(calc("2e-3 * 1000"), "2");
        assert_eq!(calc("max(1,234)"), "234");
        assert!(calc("2e + 0").starts_with("5.436"));
        assert!(try_calculate("1,23 + 1").is_none());
        // Tiny values are not zero, rounding noise is.
        assert_eq!(calc("1 / 10^10"), "1e-10");
        assert_eq!(calc("0.1 + 0.2 - 0.3 + 1"), "1");
        assert_eq!(calc("sin(pi) * 1"), "0");
    }

    #[test]
    fn hostile_calculator_input_is_harmless() {
        for q in ["(", "((((((((((", "1/0", "-", "0x", "0b2", "%", "5%%", "!", "9999!", "2^9999", "1e", "1e+", "1e999*1", ",", "1,,2+1", "é+1", "€", "$ to eur", "# to", "#é", "rgb(1,2)"] {
            let _ = try_calculate(q);
        }
        let _ = try_calculate(&"(".repeat(120));
        assert!(try_calculate("1/0").is_none());
    }

    #[test]
    fn currency_symbols_and_unit_names() {
        assert_eq!(calc("$100 to usd"), "100.00");
        assert_eq!(calc("100 usd to usd"), "100.00");
        assert_eq!(calc("2 kilograms to grams"), "2000");
        assert_eq!(calc("10 pounds to kg"), "4.535924");
        assert_eq!(calc("2 hours to minutes"), "120");
        assert_eq!(calc("1 tbsp to tsp"), "3");
    }

    #[test]
    fn daylight_saving_switches_on_the_right_hour() {
        let at = |s: &str| NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M").unwrap();
        // EU 2026: 29 March 01:00 UTC .. 25 October 01:00 UTC
        assert!(!Dst::Eu.active(at("2026-03-29 00:59"), 60));
        assert!(Dst::Eu.active(at("2026-03-29 01:00"), 60));
        assert!(Dst::Eu.active(at("2026-10-25 00:59"), 60));
        assert!(!Dst::Eu.active(at("2026-10-25 01:00"), 60));
        // New York 2026: 8 March 07:00 UTC .. 1 November 06:00 UTC
        assert!(!Dst::Us.active(at("2026-03-08 06:59"), -300));
        assert!(Dst::Us.active(at("2026-03-08 07:00"), -300));
        assert!(Dst::Us.active(at("2026-11-01 05:59"), -300));
        assert!(!Dst::Us.active(at("2026-11-01 06:00"), -300));
        // Sydney: summer time over New Year, until 5 April 2026 (4 April 16:00 UTC)
        assert!(Dst::Australia.active(at("2026-01-10 00:00"), 600));
        assert!(Dst::Australia.active(at("2026-04-04 15:59"), 600));
        assert!(!Dst::Australia.active(at("2026-04-04 16:00"), 600));
        assert!(!Dst::Australia.active(at("2026-07-01 00:00"), 600));
        assert!(!Dst::None.active(at("2026-07-01 00:00"), 0));
    }

    #[test]
    fn timer_lengths_in_all_spellings() {
        let t = |s: &str| parse_timer_spec(s);
        let label = |secs: u64, l: &str| Some((secs, l.to_string()));
        assert_eq!(t("1h30m"), label(5400, ""));
        assert_eq!(t("1 h 30 min Tea"), label(5400, "Tea"));
        assert_eq!(t("30 sec"), label(30, ""));
        assert_eq!(t("5 minutes pasta al dente"), label(300, "pasta al dente"));
        assert_eq!(t("10"), label(600, ""));
        assert_eq!(t("10 mangos"), label(600, "mangos"));
        assert_eq!(t("25m 3 eggs"), label(1500, "3 eggs"));
        assert_eq!(t("0.5h"), label(1800, ""));
        assert_eq!(t("1h30"), label(5400, ""));
        assert_eq!(t("1h 30"), label(5400, ""));
        assert_eq!(t("1h 2 eggs"), label(3600, "2 eggs"));
        for bad in ["", "tea", "0", "0s", "25h", "5x", "1.2.3m", "-5m", "."] {
            assert_eq!(t(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn concurrent_timer_updates_are_not_lost() {
        let d = temp_dir("timers");
        let threads: Vec<_> = (0..8)
            .map(|i| {
                let d = d.clone();
                std::thread::spawn(move || {
                    update_timers(&d, |l| l.push(serde_json::json!({"label": "x", "ends_at": i})));
                })
            })
            .collect();
        for t in threads {
            t.join().unwrap();
        }
        let list: Vec<Value> = read_json(&d.join("tinycast-timers.json")).unwrap();
        assert_eq!(list.len(), 8);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn fuzzy_ignores_accents_and_finds_late_matches() {
        assert_eq!(fuzzy_score("camara", "Cámara"), 1000);
        assert_eq!(fuzzy_score("CÁMARA", "camara"), 1000);
        assert_eq!(fuzzy_score("espanol", "Español"), 1000);
        assert!(fuzzy_score("needle", &format!("{}needle", "x".repeat(5000))) > 0);
    }

    #[test]
    fn force_quit_filter_is_not_fooled_by_long_command_lines() {
        let p = ProcInfo {
            pid: 4321,
            comm: "firefox".into(),
            display_name: "Firefox".into(),
            cmdline: "/usr/lib/firefox/firefox -contentproc --type=renderer --lang=en".into(),
            rss_kb: 1,
            cpu_pct: 0.0,
            icon_path: String::new(),
        };
        assert!(process_matches(&p, ""));
        assert!(process_matches(&p, "ffx"));
        assert!(process_matches(&p, "432"));
        assert!(process_matches(&p, "renderer"));
        // The letters occur in this order in the command line, nothing more.
        assert!(!process_matches(&p, "slack"));
        assert!(!process_matches(&p, "ulprang"));
    }

    #[test]
    fn force_quit_refuses_session_and_stale_targets() {
        assert!(is_session_process("systemd") && is_session_process("dbus-broker"));
        assert!(!is_session_process("firefox"));
    }

    #[test]
    fn web_addresses() {
        let u = |s: &str| as_web_address(s);
        assert_eq!(u("https://a.b/c?d"), Some(("https://a.b/c?d".into(), true)));
        assert_eq!(u("example.com/x"), Some(("https://example.com/x".into(), false)));
        assert_eq!(u("www.example.com"), Some(("https://www.example.com".into(), true)));
        for no in ["example", "1.5", "a b.com", ".com", "foo.", "https://", "3.14", "-x.com", "é.com"] {
            assert_eq!(u(no), None, "{no:?}");
        }
    }

    #[test]
    fn exec_field_codes() {
        assert_eq!(strip_field_codes("firefox %u"), "firefox");
        assert_eq!(strip_field_codes("app --url=%u --x"), "app --url= --x");
        assert_eq!(strip_field_codes("app \"%F\""), "app");
        assert_eq!(strip_field_codes("sh -c \"echo 100%%\""), "sh -c \"echo 100%\"");
        assert_eq!(strip_field_codes("app \"\" %U"), "app \"\"");
    }

    #[test]
    fn file_patterns_are_literal_and_ranked() {
        assert_eq!(file_pattern("tax 24"), "tax.*24");
        assert_eq!(file_pattern("a+b (1).txt"), "a\\+b.*\\(1\\)\\.txt");
        assert_eq!(file_pattern("[x"), "\\[x");
        let p = |s: &str| PathBuf::from(s);
        let ranked = rank_files("notes", vec![p("/h/a/b/my-notes-old.txt"), p("/h/a/notes.md"), p("/h/notes")]);
        assert_eq!(ranked, vec![p("/h/notes"), p("/h/a/notes.md"), p("/h/a/b/my-notes-old.txt")]);
    }

    #[test]
    fn typed_paths_complete() {
        let d = temp_dir("paths");
        for n in ["Alpha", "alps"] {
            fs::create_dir_all(d.join(n)).unwrap();
        }
        fs::write(d.join("alone.txt"), "").unwrap();
        fs::write(d.join(".alhidden"), "").unwrap();
        fs::write(d.join("beta"), "").unwrap();
        let hits = complete_path(&format!("{}/al", d.display()), 10).unwrap();
        assert_eq!(hits, vec![d.join("Alpha"), d.join("alps"), d.join("alone.txt")]);
        assert_eq!(complete_path(&format!("{}/.al", d.display()), 10).unwrap(), vec![d.join(".alhidden")]);
        assert_eq!(complete_path("relative", 10), None);
        assert_eq!(file_search_query("~/Doc", "root"), Some("~/Doc"));
        assert_eq!(file_search_query("f x", "root"), Some("x"));
        assert_eq!(file_search_query("foo", "root"), None);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn shell_output_is_bounded_in_time_and_size() {
        // A background child keeps the pipe open; the result must not wait for it.
        let t = Instant::now();
        assert_eq!(run_shell_bounded("echo hi; sleep 20 &", Duration::from_secs(10)), "hi");
        assert!(t.elapsed() < Duration::from_secs(5));
        let t = Instant::now();
        assert!(run_shell_bounded("echo a; sleep 20", Duration::from_millis(1000)).contains("stopped after"));
        assert!(t.elapsed() < Duration::from_secs(5));
        let big = run_shell_bounded("head -c 3000000 /dev/zero | tr '\\0' x", Duration::from_secs(20));
        assert_eq!(big.len(), MAX_OUTPUT);
        assert_eq!(run_shell_bounded("echo err >&2", Duration::from_secs(10)), "err");
        assert_eq!(run_shell_bounded("true", Duration::from_secs(10)), "(no output)");
        assert_eq!(run_shell_bounded("echo a; echo why >&2; false", Duration::from_secs(10)), "a\nwhy\n(command failed)");
        assert_eq!(run_shell_bounded("false", Duration::from_secs(10)), "(no output)\n(command failed)");
    }

    #[test]
    fn terminal_codes_are_removed() {
        assert_eq!(strip_terminal_codes("\x1b[1;31mred\x1b[0m\r\nok\tx\x07"), "red\nok\tx");
        assert_eq!(strip_terminal_codes("\x1b]0;title\x07text"), "text");
        assert_eq!(strip_terminal_codes("\x1b[31"), "");
    }

    #[test]
    fn atomic_write_follows_links_and_keeps_mode() {
        let d = temp_dir("atomic");
        let real = d.join("real.md");
        fs::write(&real, "old").unwrap();
        fs::set_permissions(&real, fs::Permissions::from_mode(0o600)).unwrap();
        std::os::unix::fs::symlink(&real, d.join("notes.md")).unwrap();
        write_atomic(&d.join("notes.md"), b"new").unwrap();
        assert_eq!(fs::read_to_string(&real).unwrap(), "new");
        assert!(fs::symlink_metadata(d.join("notes.md")).unwrap().is_symlink());
        assert_eq!(fs::metadata(&real).unwrap().permissions().mode() & 0o777, 0o600);
        write_atomic(&d.join("fresh"), b"x").unwrap();
        assert!(write_atomic(&d.join("no/dir"), b"x").is_err());
        assert_eq!(fs::read_dir(&d).unwrap().count(), 3, "temporary file left behind");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn one_bad_snippet_does_not_hide_the_rest() {
        let d = temp_dir("list");
        let p = d.join("s.json");
        fs::write(&p, r#"[{"id":"a","name":"A","content":"x"},{"id":"broken"},{"id":"b","name":"B","content":"y"}]"#).unwrap();
        let l: Vec<Snippet> = read_json_list(&p);
        assert_eq!(l.iter().map(|s| s.id.as_str()).collect::<Vec<_>>(), ["a", "b"]);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn emptying_the_trash_does_not_follow_links() {
        let d = temp_dir("trash");
        let keep = d.join("keep");
        fs::create_dir_all(keep.join("sub")).unwrap();
        let files = d.join("Trash/files");
        fs::create_dir_all(files.join("dir/deep")).unwrap();
        fs::create_dir_all(d.join("Trash/info")).unwrap();
        fs::write(files.join("f"), "").unwrap();
        std::os::unix::fs::symlink(&keep, files.join("link")).unwrap();
        assert_eq!(empty_trash(&d.join("Trash")), 0);
        assert_eq!(fs::read_dir(&files).unwrap().count(), 0);
        assert!(keep.join("sub").exists());
        assert!(confirm_prompt("sys:poweroff").is_some() && confirm_prompt("sys:lock").is_none());
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn ai_provider_choice_and_replies() {
        let none = |_: &str| None;
        assert_eq!(guess_provider("", |p| (p == "openai").then(|| "k".into()), true), "openai");
        assert_eq!(guess_provider("sk-ant-x", none, true), "anthropic");
        assert_eq!(guess_provider("", none, true), "claude_cli");
        assert_eq!(guess_provider("", none, false), "ollama");
        let v = serde_json::json!({"content":[{"type":"thinking","thinking":"hm"},{"type":"text","text":" hi "}]});
        assert_eq!(parse_ai_reply("anthropic", &v), Ok("hi".into()));
        let v = serde_json::json!({"error":{"message":"bad key"}});
        for p in ["gemini", "openai", "anthropic", "ollama"] {
            assert_eq!(parse_ai_reply(p, &v), Err("bad key".into()));
        }
        assert_eq!(parse_ai_reply("ollama", &serde_json::json!({"error":"no model"})), Err("no model".into()));
        assert!(parse_ai_reply("gemini", &Value::Null).is_err());
    }

    #[test]
    fn decimal_comma_and_thousands() {
        for (s, v) in [
            ("2,5", 2.5), ("0,125", 0.125), ("1,234", 1234.0), ("1,234,567", 1234567.0), ("1,234.5", 1234.5),
            ("1.234,5", 1234.5), ("1.234", 1.234), ("-3,25", -3.25), (" 12 ", 12.0), ("1234,567", 1234.567),
        ] {
            assert_eq!(parse_number(s), Some(v), "{s:?}");
        }
        for s in ["", ",", "1,2,3", "1,23.4", "12.34,5", "nan", "1.2.3,4", "a"] {
            assert_eq!(parse_number(s), None, "{s:?}");
        }
        assert_eq!(calc("2,5 km to m"), "2500");
        assert_eq!(calc("10% of 2,5"), "0.25");
    }

    #[test]
    fn window_scripts_use_functions_that_exist() {
        // hl.get_focused_monitor() is not part of Hyprland's Lua API.
        for lua in [snap_lua("left"), layout_lua(0.5)] {
            assert!(!lua.contains("get_focused_monitor") && lua.contains("hl.get_active_monitor()"));
            assert!(!lua.contains("{{"), "{lua}");
        }
        // A special workspace (minimized, hidden) has no id in Hyprland 0.57.
        let lua = focus_window_lua("0x1A2b");
        assert!(lua.contains("ws.special") && !lua.contains("ws.id"), "{lua}");
        // `"0x1a2b":lower()` does not compile in Lua.
        assert!(lua.contains(r#":lower() == "0x1a2b" then"#) && !lua.contains(r#"":"#), "{lua}");
        assert!(!lua.contains("{{"), "{lua}");
    }

    #[test]
    fn only_a_plain_ok_from_hyprland_counts_as_done() {
        assert!(hypr_reply_ok(Some("ok".into())) && hypr_reply_ok(Some("ok\n".into())));
        for reply in [
            "",
            "error: window not found",
            "warning: can't close window, it's not closeable yet (noclosefor)",
            "info: Nothing to focus to in direction l",
            "current config provider doesn't support dispatch",
            "eval is only supported with the lua config manager",
            "unknown request",
        ] {
            assert!(!hypr_reply_ok(Some(reply.into())), "{reply:?}");
        }
        assert!(!hypr_reply_ok(None));
    }

    const SNAP_MODES: [&str; 11] = [
        "maximize", "left", "right", "top", "bottom", "top_left", "top_right", "bottom_left", "bottom_right",
        "almost_max", "center",
    ];

    /// A Lua 5.4 interpreter, if this machine has one.
    fn lua_5_4() -> Option<&'static str> {
        ["lua5.4", "lua", "lua5.5", "lua54"].into_iter().find(|bin| {
            Command::new(bin)
                .args(["-e", r#"assert(tonumber(_VERSION:match("%d%.%d")) >= 5.4)"#])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .is_ok_and(|s| s.success())
        })
    }

    #[test]
    fn window_scripts_do_their_job_on_a_fake_hyprland() {
        let mock = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../tools/tests/hl_mock.lua");
        let (Some(lua), true) = (lua_5_4(), mock.is_file()) else {
            eprintln!("skipped: needs Lua 5.4 and tools/tests/hl_mock.lua");
            return;
        };
        // The fake numbers its windows from 0x1001.
        let mut prelude = String::from("S = { focus = {}, snap = {} }\n");
        let mut add = |name: String, code: String| {
            assert!(!code.contains("]==]"));
            prelude.push_str(&format!("S.{name} = [==[{code}]==]\n"));
        };
        for addr in ["0x1001", "0x1002", "0x1003"] {
            add(format!("focus[{addr:?}]"), focus_window_lua(addr));
        }
        add("focus_missing".into(), focus_window_lua("0xdead"));
        for mode in SNAP_MODES {
            add(format!("snap.{mode}"), snap_lua(mode));
        }
        add("layout".into(), layout_lua(0.5));
        add("minimize".into(), MINIMIZE_LUA.into());

        let mut child = Command::new(lua)
            .arg("-")
            .arg(&mock)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut stdin = child.stdin.take().unwrap();
        stdin.write_all(prelude.as_bytes()).unwrap();
        stdin.write_all(include_bytes!("window_scripts_test.lua")).unwrap();
        drop(stdin);
        let out = child.wait_with_output().unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    fn trash_keeps_what_it_cannot_erase_restorable() {
        let d = temp_dir("trash2");
        fs::create_dir_all(d.join("files/ro/deep")).unwrap();
        fs::create_dir_all(d.join("info")).unwrap();
        fs::write(d.join("files/ro/deep/f"), "").unwrap();
        for n in ["ro.trashinfo", "gone.txt.trashinfo"] {
            fs::write(d.join("info").join(n), "").unwrap();
        }
        for p in ["files/ro/deep", "files/ro"] {
            fs::set_permissions(d.join(p), fs::Permissions::from_mode(0o500)).unwrap();
        }
        assert_eq!(empty_trash(&d), 0);
        assert_eq!(fs::read_dir(d.join("files")).unwrap().count(), 0);
        assert_eq!(fs::read_dir(d.join("info")).unwrap().count(), 0);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn broken_json_is_kept_before_it_is_replaced() {
        let d = temp_dir("bad");
        let p = d.join("favorites.json");
        assert_eq!(read_json_for_update::<Vec<String>>(&p), Vec::<String>::new());
        fs::write(&p, r#"["A", "B",]"#).unwrap();
        assert!(read_json_for_update::<Vec<String>>(&p).is_empty());
        assert_eq!(fs::read_to_string(d.join("favorites.json.bad")).unwrap(), r#"["A", "B",]"#);
        fs::write(&p, r#"["A"]"#).unwrap();
        assert_eq!(read_json_for_update::<Vec<String>>(&p), ["A"]);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn downloads_never_overwrite() {
        let d = temp_dir("dl");
        assert_eq!(free_download_name(&d, "image.png", "a/b1"), "image.png");
        fs::write(d.join("image.png"), "").unwrap();
        fs::write(d.join(".rc"), "").unwrap();
        assert_eq!(free_download_name(&d, "image.png", "a/b1"), "image-ab1.png");
        assert_eq!(free_download_name(&d, ".rc", "x"), ".rc-x");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn parents_of_the_compositor_are_found() {
        let me = std::process::id();
        let parent = std::os::unix::process::parent_id();
        assert!(is_self_or_ancestor(me, me) && is_self_or_ancestor(parent, me));
        assert!(!is_self_or_ancestor(me, parent));
        assert!(!is_self_or_ancestor(me, u32::MAX));
    }

    #[test]
    fn palette_height_follows_the_focused_monitor() {
        let j = r#"[{"focused":false,"width":1920,"height":1080,"scale":1.2,"transform":0},
                    {"focused":true,"width":2560,"height":1440,"scale":2.0,"transform":1}]"#;
        assert_eq!(logical_height_of_focused(j), Some(1280));
        assert_eq!(logical_height_of_focused("[]"), None);
        assert_eq!(logical_height_of_focused("x"), None);
    }

    #[test]
    fn hidden_user_entry_replaces_the_system_one() {
        let hidden = "[Desktop Entry]\nType=Application\nName=X\nExec=x\nNoDisplay=true\n";
        assert!(parse_desktop_file(Path::new("/a/x.desktop"), hidden).is_none());
        let shown = "[Desktop Entry]\nType=Application\nName=X\nExec=x %U\n[Desktop Action new]\nName=New\nExec=y\n";
        let e = parse_desktop_file(Path::new("/a/x.desktop"), shown).unwrap();
        assert_eq!((e.name.as_str(), e.exec.as_str(), e.id.as_str()), ("X", "x", "app:x"));
    }

    #[test]
    fn passwords_use_the_whole_length() {
        for n in [8, 20, 64] {
            assert_eq!(calc(&format!("pass {n}")).len(), n);
        }
    }
}
