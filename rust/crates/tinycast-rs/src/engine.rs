//! Native Rust search, calculator, snippets, clipboard, file search, WM, system actions & BYOK AI engine.

use chrono::{DateTime, Local, Timelike, Utc};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::net::Shutdown;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

// "~/" paths are expanded by spawn_detached_cmd (and by /bin/sh for app exec lines).
const HYPRCTL: &str = "~/.local/share/quickintosh/bin/hyprctl";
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
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(text.as_bytes());
        }
        std::thread::spawn(move || {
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

#[derive(Debug, Clone)]
pub struct ExecOutcome {
    pub close: bool,
    pub switch_mode: Option<String>,
    pub toast: Option<String>,
    pub shell_output: Option<String>,
    pub qr_display: Option<(String, String)>, // (title, payload)
    /// Slow work the UI thread must not wait for; main.rs runs it on a worker
    /// thread and shows the resulting outcome when it finishes.
    pub background: Option<BackgroundJob>,
}

#[derive(Debug, Clone)]
pub enum BackgroundJob {
    Shell(String),
    Define(String),
}

const SHELL_TIMEOUT: Duration = Duration::from_secs(30);

/// Run a typed shell command with no stdin and a 30 s limit.
fn run_shell_bounded(cmd_str: &str) -> String {
    let child = Command::new("/bin/sh")
        .args(["-c", cmd_str])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .spawn();
    let mut child = match child {
        Ok(c) => c,
        Err(e) => return e.to_string(),
    };
    // Drain the pipes on helper threads so a chatty command can't fill them and stall.
    let mut so = child.stdout.take();
    let mut se = child.stderr.take();
    let out_t = std::thread::spawn(move || {
        let mut v = Vec::new();
        if let Some(ref mut r) = so {
            let _ = std::io::Read::read_to_end(r, &mut v);
        }
        v
    });
    let err_t = std::thread::spawn(move || {
        let mut v = Vec::new();
        if let Some(ref mut r) = se {
            let _ = std::io::Read::read_to_end(r, &mut v);
        }
        v
    });
    let started = Instant::now();
    let mut timed_out = false;
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if started.elapsed() >= SHELL_TIMEOUT => {
                // Kill the whole process group (the shell and anything it started).
                unsafe { libc::kill(-(child.id() as i32), libc::SIGKILL) };
                let _ = child.wait();
                timed_out = true;
                break;
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(20)),
            Err(e) => return e.to_string(),
        }
    }
    let stdout = out_t.join().unwrap_or_default();
    let stderr = err_t.join().unwrap_or_default();
    let s = String::from_utf8_lossy(&stdout).trim().to_string();
    let mut out = if s.is_empty() {
        let e = String::from_utf8_lossy(&stderr).trim().to_string();
        if e.is_empty() { "(no output)".into() } else { e }
    } else {
        s
    };
    if timed_out {
        out.push_str("\n(stopped after 30 s)");
    }
    out
}

/// Runs on a worker thread (see main.rs).
pub fn run_background_job(job: BackgroundJob) -> ExecOutcome {
    match job {
        BackgroundJob::Shell(cmd) => {
            let out = run_shell_bounded(&cmd);
            copy_to_clipboard(&out);
            ExecOutcome {
                shell_output: Some(out.chars().take(4000).collect()),
                toast: Some("Output copied to clipboard".into()),
                ..Default::default()
            }
        }
        BackgroundJob::Define(word) => {
            let def = lookup_definition(&word);
            copy_to_clipboard(&def);
            ExecOutcome {
                shell_output: Some(def),
                toast: Some("Definition copied".into()),
                ..Default::default()
            }
        }
    }
}

impl Default for ExecOutcome {
    fn default() -> Self {
        Self {
            close: false,
            switch_mode: None,
            toast: None,
            shell_output: None,
            qr_display: None,
            background: None,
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

pub struct Engine {
    pub apps: Vec<AppEntry>,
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

    pub fn refresh_apps(&mut self) {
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
        let mut seen: HashMap<String, AppEntry> = HashMap::new();
        for d in &dirs {
            let Ok(rd) = fs::read_dir(d) else { continue };
            let mut files: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("desktop"))
                .collect();
            files.sort();
            for f in files {
                let Ok(content) = fs::read_to_string(&f) else {
                    continue;
                };
                if let Some(mut entry) = parse_desktop_file(&f, &content) {
                    let key = entry.name.to_lowercase();
                    if !seen.contains_key(&key) {
                        entry.icon_path = self.resolve_icon(&entry.icon_path);
                        seen.insert(key, entry);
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
            let key = nm.to_lowercase();
            if !seen.contains_key(&key) {
                let icon_path = self.resolve_icon(ic);
                seen.insert(
                    key,
                    AppEntry {
                        id: format!("app:{}", nm.to_lowercase().replace(' ', "-")),
                        name: nm.into(),
                        exec: cmd,
                        icon_path,
                        wm_class: wmc.into(),
                        keywords: String::new(),
                        terminal: false,
                    },
                );
            }
        }
        let mut list: Vec<AppEntry> = seen.into_values().collect();
        list.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
        self.apps = list;
    }

    pub fn load_notes(&self) -> String {
        fs::read_to_string(config_dir().join("notes.md")).unwrap_or_default()
    }

    pub fn save_notes(&self, text: &str) {
        let _ = fs::write(config_dir().join("notes.md"), text);
    }

    pub fn toggle_favorite(&self, app_name: &str) -> bool {
        let p = config_dir().join("favorites.json");
        let mut favs: Vec<String> = read_json(&p).unwrap_or_default();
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
            let snips: Vec<Snippet> = read_json(&config_dir().join("snippets.json")).unwrap_or_default();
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
                if !kq.is_empty()
                    && fuzzy_score(
                        kq,
                        &format!("{} {} {} {}", p.display_name, p.comm, p.pid, p.cmdline),
                    ) == 0
                {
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
        let snips: Vec<Snippet> = read_json(&config_dir().join("snippets.json")).unwrap_or_default();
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
        let qlinks: Vec<Quicklink> =
            read_json(&config_dir().join("quicklinks.json")).unwrap_or_default();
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

        scored.sort_by(|a, b| b.0.cmp(&a.0));
        let rows: Vec<RowItem> = scored.into_iter().take(22).map(|(_, r)| r).collect();
        (calc, rows)
    }

    pub fn execute(&mut self, item_id: &str, extra: &str) -> ExecOutcome {
        if item_id.starts_with("app:") {
            let p = config_dir().join("usage.json");
            let mut usage: HashMap<String, i32> = read_json(&p).unwrap_or_default();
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
            let addr_json = serde_json::to_string(addr).unwrap_or_default();
            let focus_lua = format!(
                r#"local target = nil
for _, w in ipairs(hl.get_windows()) do
    if w and w.address and w.address:lower() == {addr_json}:lower() then target = w; break end
end
if not target then error("window not found", 0) end
local sel = "address:" .. target.address
local ws = target.workspace
local m = hl.get_active_monitor()
local activeWs = (m and m.active_workspace and m.active_workspace.id) or 1
if ws and ws.name == "special:desktop_reveal" and MACOS_REVEAL and MACOS_REVEAL.is_active() then
    MACOS_REVEAL.exit(target.address)
    return
end
if ws and ws.id and ws.id < 0 then
    hl.dispatch(hl.dsp.window.tag({{ tag = "-quickintosh-hidden", window = sel }}))
    hl.dispatch(hl.dsp.window.move({{ workspace = tostring(activeWs), window = sel, follow = false }}))
elseif ws and ws.id and ws.id > 0 and ws.id ~= activeWs then
    hl.dispatch(hl.dsp.focus({{ workspace = tostring(ws.id) }}))
end
hl.dispatch(hl.dsp.focus({{ window = sel }}))
hl.dispatch(hl.dsp.window.alter_zorder({{ mode = "top", window = sel }}))"#
            );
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
                if matches!(comm, "Hyprland" | ".Hyprland-wrapp" | "quickshell" | ".quickshell-wra" | "systemd")
                    || pid == std::process::id()
                {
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
            snap_window(wmode);
            return ExecOutcome { close: true, ..Default::default() };
        }

        if let Some(sid) = item_id.strip_prefix("snip:") {
            let snips: Vec<Snippet> = read_json(&config_dir().join("snippets.json")).unwrap_or_default();
            if let Some(s) = snips.into_iter().find(|x| x.id == sid) {
                let now = Local::now();
                let expanded = s
                    .content
                    .replace("{date}", &now.format("%Y-%m-%d").to_string())
                    .replace("{time}", &now.format("%H:%M").to_string())
                    .replace("{clipboard}", &read_clipboard());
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
                    let dest = dl.join(&fname);
                    let url = format!(
                        "http://127.0.0.1:{}/api/files/{}",
                        self.tailclip_port,
                        urlencoding::encode(cid)
                    );
                    let kind_owned = kind.to_string();
                    let fname_owned = fname.clone();
                    std::thread::spawn(move || {
                        let cfg = format!("header = \"X-TailClip-Token: {}\"\n", curl_escape(&tok));
                        let ok = curl_with_stdin_config(
                            &[
                                "-fsSL",
                                "--connect-timeout",
                                "3",
                                "--max-time",
                                "60",
                                "-o",
                                dest.to_str().unwrap_or("/tmp/tc.bin"),
                                &url,
                            ],
                            &cfg,
                        )
                        .map(|o| o.status.success())
                        .unwrap_or(false);
                        if !ok {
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

        if let Some(rest) = item_id.strip_prefix("ql:") {
            if let Some((ql_id, qval)) = rest.split_once(':') {
                let qlinks: Vec<Quicklink> =
                    read_json(&config_dir().join("quicklinks.json")).unwrap_or_default();
                if let Some(ql) = qlinks.into_iter().find(|x| x.id == ql_id) {
                    if ql.url == "tailclip://open" {
                        spawn_detached_cmd("~/.local/bin/tailclip", &["open"]);
                    } else {
                        let url = ql.url.replace("{query}", &urlencoding::encode(qval));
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
            apply_multi_window_layout(layout);
            return ExecOutcome { close: true, ..Default::default() };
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
                let ts_ip = Command::new("tailscale")
                    .args(["ip", "-4"])
                    .output()
                    .ok()
                    .filter(|o| o.status.success())
                    .map(|o| String::from_utf8_lossy(&o.stdout).lines().next().unwrap_or("127.0.0.1").trim().to_string())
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
                let flag = runtime_dir().join("quickintosh-caffeine");
                let enabled = if flag.exists() {
                    let _ = fs::remove_file(flag);
                    false
                } else {
                    let _ = fs::write(flag, "1\n");
                    true
                };
                let msg = if enabled {
                    "Caffeine ON — display will stay awake on battery"
                } else {
                    "Caffeine OFF — normal battery sleep restored"
                };
                spawn_detached_cmd("notify-send", &["-a", "Quickintosh", "-t", "2500", "Caffeine", msg]);
                return ExecOutcome {
                    close: true,
                    toast: Some(msg.into()),
                    ..Default::default()
                };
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
                for sub in ["files", "info"] {
                    let d = home_dir().join(".local/share/Trash").join(sub);
                    if let Ok(rd) = fs::read_dir(&d) {
                        for e in rd.flatten() {
                            let p = e.path();
                            if p.is_dir() {
                                let _ = fs::remove_dir_all(&p);
                            } else {
                                let _ = fs::remove_file(&p);
                            }
                        }
                    }
                }
                return ExecOutcome {
                    close: true,
                    toast: Some("Trash emptied".into()),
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

pub fn run_byok_ai(prompt: &str, include_clip: bool) -> (String, String) {
    let cfg: Value = read_json(&config_dir().join("config.json")).unwrap_or(Value::Null);
    let ai = cfg.get("ai").cloned().unwrap_or(Value::Null);
    let mut provider = ai
        .get("provider")
        .and_then(|v| v.as_str())
        .unwrap_or("auto")
        .to_lowercase();
    let mut api_key = ai
        .get("api_key")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let model = ai
        .get("model")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();

    let mut full_prompt = prompt.trim().to_string();
    if include_clip {
        let clip = read_clipboard();
        if !clip.is_empty() {
            let trimmed: String = clip.chars().take(4000).collect();
            full_prompt = format!("{}\n\nClipboard content:\n{}", full_prompt, trimmed);
        }
    }

    if provider == "auto" {
        if let Ok(k) = env::var("GEMINI_API_KEY") {
            if !k.is_empty() {
                provider = "gemini".into();
                api_key = k;
            }
        } else if let Ok(k) = env::var("ANTHROPIC_API_KEY") {
            if !k.is_empty() {
                provider = "anthropic".into();
                api_key = k;
            }
        } else if let Ok(k) = env::var("OPENAI_API_KEY") {
            if !k.is_empty() {
                provider = "openai".into();
                api_key = k;
            }
        } else if Path::new(&which_or("claude", "")).is_file() {
            provider = "claude_cli".into();
        } else {
            provider = "ollama".into();
        }
    }

    if provider == "gemini" && !api_key.is_empty() {
        let mdl = if model.is_empty() { "gemini-2.5-flash" } else { &model };
        let url = format!(
            "https://generativelanguage.googleapis.com/v1beta/models/{}:generateContent",
            mdl
        );
        let body = serde_json::json!({"contents":[{"parts":[{"text": full_prompt}]}]}).to_string();
        let cfg = format!("header = \"x-goog-api-key: {}\"\n", curl_escape(&api_key));
        if let Ok(out) = curl_with_stdin_config(
            &["-fsS", "--max-time", "30", "-H", "Content-Type: application/json", "-d", &body, &url],
            &cfg,
        ) {
            if let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) {
                if let Some(ans) = v["candidates"][0]["content"]["parts"][0]["text"].as_str() {
                    return (format!("Gemini ({})", mdl), ans.trim().to_string());
                }
            }
        }
    } else if provider == "openai" && !api_key.is_empty() {
        let mdl = if model.is_empty() { "gpt-4o-mini" } else { &model };
        let body = serde_json::json!({"model": mdl, "messages": [{"role":"user","content": full_prompt}]}).to_string();
        let cfg = format!("header = \"Authorization: Bearer {}\"\n", curl_escape(&api_key));
        if let Ok(out) = curl_with_stdin_config(
            &[
                "-fsS", "--max-time", "30",
                "-H", "Content-Type: application/json",
                "-d", &body,
                "https://api.openai.com/v1/chat/completions",
            ],
            &cfg,
        ) {
            if let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) {
                if let Some(ans) = v["choices"][0]["message"]["content"].as_str() {
                    return (format!("OpenAI ({})", mdl), ans.trim().to_string());
                }
            }
        }
    } else if provider == "anthropic" && !api_key.is_empty() {
        let mdl = if model.is_empty() { "claude-3-5-haiku-latest" } else { &model };
        let body = serde_json::json!({"model": mdl, "max_tokens": 1024, "messages": [{"role":"user","content": full_prompt}]}).to_string();
        let cfg = format!("header = \"x-api-key: {}\"\n", curl_escape(&api_key));
        if let Ok(out) = curl_with_stdin_config(
            &[
                "-fsS", "--max-time", "30",
                "-H", "Content-Type: application/json",
                "-H", "anthropic-version: 2023-06-01",
                "-d", &body,
                "https://api.anthropic.com/v1/messages",
            ],
            &cfg,
        ) {
            if let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) {
                if let Some(ans) = v["content"][0]["text"].as_str() {
                    return (format!("Anthropic ({})", mdl), ans.trim().to_string());
                }
            }
        }
    } else if provider == "claude_cli" {
        if let Ok(out) = Command::new("claude").args(["-p", &full_prompt]).output() {
            if out.status.success() {
                let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !s.is_empty() {
                    return ("Claude CLI (BYO Sub)".into(), s);
                }
            }
        }
    } else if provider == "ollama" {
        let ourl = ai
            .get("ollama_url")
            .and_then(|v| v.as_str())
            .unwrap_or("http://127.0.0.1:11434")
            .trim_end_matches('/');
        let omdl = ai
            .get("ollama_model")
            .and_then(|v| v.as_str())
            .unwrap_or("llama3.2");
        let body = serde_json::json!({"model": omdl, "prompt": full_prompt, "stream": false}).to_string();
        if let Ok(out) = Command::new("curl")
            .args(["-fsS", "--max-time", "45", "-H", "Content-Type: application/json", "-d", &body, &format!("{}/api/generate", ourl)])
            .output()
        {
            if let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) {
                if let Some(ans) = v["response"].as_str() {
                    return (format!("Ollama ({})", omdl), ans.trim().to_string());
                }
            }
        }
    }

    (
        "Not configured".into(),
        "Configure your own API key in ~/.config/tinycast-linux/config.json (Gemini, OpenAI, Anthropic, or local Ollama) or sign in to `claude` CLI for zero-key BYOK AI.".into(),
    )
}

fn ensure_defaults() {
    let dir = config_dir();
    let _ = fs::create_dir_all(&dir);
    let cfg = dir.join("config.json");
    if !cfg.exists() {
        let _ = fs::write(
            &cfg,
            serde_json::to_string_pretty(&serde_json::json!({
                "ai": {
                    "provider": "auto",
                    "model": "",
                    "api_key": "",
                    "ollama_url": "http://127.0.0.1:11434",
                    "ollama_model": "llama3.2"
                }
            }))
            .unwrap()
                + "\n",
        );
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

fn write_json<T: Serialize>(path: &Path, val: &T) {
    let tmp = path.with_extension("tmp");
    if let Ok(s) = serde_json::to_string_pretty(val) {
        if fs::write(&tmp, format!("{}\n", s)).is_ok() {
            let _ = fs::rename(&tmp, path);
        }
    }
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

fn strip_field_codes(cmd: &str) -> String {
    cmd.split_whitespace()
        .filter(|tok| {
            !(tok.len() == 2
                && tok.starts_with('%')
                && matches!(
                    tok.as_bytes()[1],
                    b'f' | b'F' | b'u' | b'U' | b'd' | b'D' | b'n' | b'N' | b'i' | b'c' | b'k' | b'v' | b'm'
                ))
        })
        .collect::<Vec<_>>()
        .join(" ")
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
    let mut out = String::new();
    stream.read_to_string(&mut out).ok()?;
    Some(out)
}

fn hypr_reply_ok(reply: Option<String>) -> bool {
    match reply {
        Some(r) => {
            let t = r.trim();
            !t.is_empty() && !t.starts_with("error")
        }
        None => false,
    }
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
    if mode == "files" || qs.starts_with('/') || low.starts_with("f ") {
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

pub fn search_files(query: &str, limit: usize) -> Vec<RowItem> {
    let home = home_dir();
    let home_str = home.to_string_lossy().into_owned();
    let mut paths = Vec::new();
    if let Ok(out) = Command::new("fd")
        .stdin(Stdio::null())
        .args([
            "--max-depth", "5",
            "--max-results", &limit.to_string(),
            "-E", "node_modules", "-E", ".git", "-E", ".cache", "-E", ".nix-profile",
            // "--": a query like "-xrm" must stay a pattern, not become --exec.
            "--", query, &home_str,
        ])
        .output()
    {
        if out.status.success() {
            for line in String::from_utf8_lossy(&out.stdout).lines() {
                let p = PathBuf::from(line.trim());
                if p.exists() {
                    paths.push(p);
                }
            }
        }
    }
    paths
        .into_iter()
        .take(limit)
        .map(|p| {
            let is_dir = p.is_dir();
            let full = p.to_string_lossy().into_owned();
            let rel = full.replacen(&home_str, "~", 1);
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

fn snap_window(mode: &str) {
    match mode {
        "close" => {
            let _ = hypr_dispatch_lua("hl.dsp.window.close()");
            return;
        }
        "float" => {
            let _ = hypr_dispatch_lua(r#"hl.dsp.window.float({ action = "toggle" })"#);
            return;
        }
        "fullscreen" => {
            let _ = hypr_dispatch_lua("hl.dsp.window.fullscreen()");
            return;
        }
        "minimize" => {
            let _ = hypr_eval_lua(
                r#"local w = hl.get_active_window()
if w and w.address then
    if MACOS_MINIMIZE and MACOS_MINIMIZE.push then MACOS_MINIMIZE.push(w.address) end
    hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", silent = true, window = "address:" .. w.address }))
end"#,
            );
            return;
        }
        "restore_min" => {
            let _ = hypr_dispatch_lua(r#"hl.dsp.workspace.toggle_special("minimized")"#);
            return;
        }
        _ => {}
    }
    let lua = format!(
        r#"
local w = hl.get_active_window()
if not w or not w.address then return end
local sel = "address:" .. w.address
local m = hl.get_focused_monitor()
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
    hl.dispatch(hl.dsp.window.float({{ action = "set", window = sel }}))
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
    );
    spawn_detached_cmd(HYPRCTL, &["eval", &lua]);
}

// ============================================================================
// Fuzzy Matcher
// ============================================================================
pub fn fuzzy_score(query: &str, target: &str) -> i32 {
    let q = query.trim().to_lowercase();
    let t = target.to_lowercase();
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
        return 620 + bonus - idx as i32;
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
fn format_num(val: f64) -> String {
    if !val.is_finite() {
        return String::new();
    }
    if val.fract().abs() < 1e-9 && val.abs() < 1e15 {
        let rounded = val.round();
        let n = if rounded == 0.0 { 0 } else { rounded as i64 };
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
        if let (Ok(pct), Ok(base)) = (
            left.trim().parse::<f64>(),
            right.trim().replace(',', "").parse::<f64>(),
        ) {
            let res = (pct / 100.0) * base;
            let raw = format!("{:.6}", res).trim_end_matches('0').trim_end_matches('.').to_string();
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
            if let Ok(val) = lhs[..split_pos].trim().replace(',', "").parse::<f64>() {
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
                        let raw = format!("{:.6}", out)
                            .trim_end_matches('0')
                            .trim_end_matches('.')
                            .to_string();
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
    let raw = if val.fract().abs() < 1e-9 && val.abs() < 1e15 {
        format!("{}", val.round() as i64)
    } else {
        format!("{:.8}", val).trim_end_matches('0').trim_end_matches('.').to_string()
    };
    Some(CalcResult {
        expr: s.into(),
        result: format_num(val),
        raw,
        subtitle: "Calculator · Enter to copy".into(),
        swatch: None,
    })
}

fn maybe_refresh_fx_rates_bg() {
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
    std::thread::spawn(move || {
        if let Ok(out) = Command::new("curl")
            .args(["-fsS", "--max-time", "6", "https://api.frankfurter.app/latest?from=USD"])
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

fn fx_rate_from_usd(code: &str) -> Option<f64> {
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
        return Some(1.0);
    }
    if let Some(v) = read_json::<Value>(&config_dir().join("fx_rates.json")) {
        if let Some(r) = v.get("rates").and_then(|r| r.get(up)).and_then(|x| x.as_f64()) {
            return Some(r);
        }
    }
    // Offline fallback approximate rates (USD base)
    Some(match up {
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
    })
}

fn try_currency_convert(val: f64, u1: &str, u2: &str) -> Option<CalcResult> {
    let r1 = fx_rate_from_usd(u1)?;
    let r2 = fx_rate_from_usd(u2)?;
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
        subtitle: "Currency (ECB) · Enter to copy".into(),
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

fn try_world_clock(s: &str) -> Option<CalcResult> {
    let low = s.to_lowercase();
    let city = if low == "utc" || low == "gmt" {
        "utc"
    } else if let Some(c) = low.strip_prefix("time in ") {
        c.trim()
    } else if let Some(c) = low.strip_prefix("time ") {
        c.trim()
    } else {
        return None;
    };
    // Standard UTC offsets in minutes (clean offline World Clock)
    let (label, offset_min): (&str, i32) = match city {
        "utc" | "gmt" => ("UTC / GMT", 0),
        "london" | "uk" => ("London (UK)", 0),
        "madrid" | "spain" | "paris" | "berlin" | "rome" | "cet" => ("Madrid / CET", 60),
        "dubai" | "uae" => ("Dubai (GST)", 240),
        "mumbai" | "delhi" | "india" | "ist" => ("India (IST)", 330),
        "singapore" | "sgt" | "beijing" | "shanghai" | "hong kong" => ("Singapore / HKT", 480),
        "tokyo" | "japan" | "jst" | "seoul" | "korea" => ("Tokyo / Seoul", 540),
        "sydney" | "melbourne" | "australia" => ("Sydney (AEDT)", 660),
        "nyc" | "new york" | "est" | "miami" | "toronto" | "boston" => ("New York / EST", -300),
        "chicago" | "cst" | "dallas" | "mexico" | "mexico city" => ("Chicago / CST", -360),
        "denver" | "mst" => ("Denver (MST)", -420),
        "sf" | "san francisco" | "la" | "los angeles" | "seattle" | "pst" => ("San Francisco / PST", -480),
        "sao paulo" | "brazil" | "buenos aires" | "argentina" => ("São Paulo / ART", -180),
        _ => return None,
    };
    let now_utc = Utc::now();
    let total_mins = (now_utc.hour() as i32) * 60 + (now_utc.minute() as i32) + offset_min;
    let wrapped = total_mins.rem_euclid(24 * 60);
    let hh = wrapped / 60;
    let mm = wrapped % 60;
    let t24 = format!("{:02}:{:02}", hh, mm);
    let (h12, ampm) = match hh {
        0 => (12, "AM"),
        1..=11 => (hh, "AM"),
        12 => (12, "PM"),
        _ => (hh - 12, "PM"),
    };
    let t12 = format!("{}:{:02} {}", h12, mm, ampm);
    Some(CalcResult {
        expr: format!("{} · {}", label, t12),
        result: t24.clone(),
        raw: format!("{} ({})", t24, label),
        subtitle: "World Clock · Enter to copy".into(),
        swatch: None,
    })
}

fn lookup_definition(word: &str) -> String {
    let url = format!(
        "https://api.dictionaryapi.dev/api/v2/entries/en/{}",
        urlencoding::encode(word)
    );
    let Ok(out) = Command::new("curl")
        .args(["-fsS", "--max-time", "6", &url])
        .output()
    else {
        return format!("Could not look up \"{}\".", word);
    };
    if !out.status.success() {
        return format!("No definition found for \"{}\".", word);
    }
    let Ok(v) = serde_json::from_slice::<Value>(&out.stdout) else {
        return format!("No definition found for \"{}\".", word);
    };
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
    if lines.is_empty() {
        format!("No definition found for \"{}\".", word)
    } else {
        lines.join("\n\n")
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
        "cm" => ("len", 0.01),
        "m" => ("len", 1.0),
        "km" => ("len", 1000.0),
        "in" | "inch" | "inches" => ("len", 0.0254),
        "ft" | "foot" | "feet" => ("len", 0.3048),
        "yd" | "yard" | "yards" => ("len", 0.9144),
        "mi" | "mile" | "miles" => ("len", 1609.344),
        // Mass (base: gram)
        "mg" => ("mass", 0.001),
        "g" => ("mass", 1.0),
        "kg" => ("mass", 1000.0),
        "t" | "tonne" => ("mass", 1_000_000.0),
        "oz" => ("mass", 28.349523125),
        "lb" | "lbs" => ("mass", 453.59237),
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
        "l" | "liter" | "liters" | "litre" | "litres" => ("vol", 1.0),
        "gal" | "gallon" | "gallons" => ("vol", 3.785411784),
        "cup" | "cups" => ("vol", 0.2365882365),
        "floz" | "fl_oz" => ("vol", 0.0295735295625),
        "pt" | "pint" => ("vol", 0.473176473),
        "qt" | "quart" => ("vol", 0.946352946),
        // Area (base: m2)
        "cm2" => ("area", 1e-4),
        "m2" | "sqm" => ("area", 1.0),
        "km2" | "sqkm" => ("area", 1_000_000.0),
        "sqft" | "ft2" => ("area", 0.09290304),
        "acre" | "acres" => ("area", 4046.8564224),
        "ha" | "hectare" | "hectares" => ("area", 10_000.0),
        // Time (base: second)
        "ms" => ("time", 0.001),
        "s" | "sec" | "secs" => ("time", 1.0),
        "min" | "mins" => ("time", 60.0),
        "h" | "hr" | "hrs" => ("time", 3600.0),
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
}

impl<'a> ExprParser<'a> {
    fn new(s: &'a str) -> Self {
        Self { bytes: s.as_bytes(), pos: 0 }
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
            let s = std::str::from_utf8(&self.bytes[start..self.pos]).ok()?;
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
            let mut args = vec![self.parse_expr()?];
            while self.peek() == Some(b',') {
                self.pos += 1;
                args.push(self.parse_expr()?);
            }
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
    ("sys:fan_balanced", "Fan Curve: Balanced (MacBook)", "Silent idle -> smooth 52°C-86°C ramp (25W/35W RAPL)", "Cooling", "SYS"),
    ("sys:fan_perf", "Fan Curve: Performance", "Early aggressive cooling -> 100% at 80°C (35W RAPL)", "Cooling", "SYS"),
    ("sys:fan_max", "Fan Speed: 100% Cooler Boost", "Lock maximum hardware fan cooling immediately", "Cooling", "SYS"),
    ("sys:fan_auto", "Fan Mode: BIOS Auto", "Restore HP firmware automatic fan control", "Cooling", "SYS"),
    ("sys:fan_edit", "Edit Custom Fan Curve JSON", "Customize temp/speed points in ~/.config/quickintosh/fan-curve.json", "Cooling", "NOTE"),
    ("sys:cam_studio", "Webcam: Studio Daylight Preset", "Crisp lighting, 50 Hz anti-flicker & backlight comp", "Camera", "CAP"),
    ("sys:cam_lowlight", "Webcam: Low-Light Boost", "High-gamma exposure & gain boost for dim rooms", "Camera", "CAP"),
    ("sys:cam_warm", "Webcam: Warm Key Light (4600K)", "Locked warm studio white balance", "Camera", "CAP"),
    ("sys:cam_reset", "Webcam: Reset to Auto", "Restore balanced camera defaults with 50 Hz anti-flicker", "Camera", "CAP"),
    ("sys:caffeine", "Toggle Caffeine (Keep Awake)", "Prevent idle dim, lock, or sleep on battery", "Power", "SYS"),
    ("sys:power_toggle", "Toggle 60Hz / 40Hz Refresh Rate", "Switch hardware display between 60 Hz & 40 Hz Eco", "Power", "SYS"),
    ("sys:power_perf", "Performance Mode (60 Hz)", "Full 60 Hz refresh & maximum desktop responsiveness", "Power", "SYS"),
    ("sys:power_eco", "Ultra-Eco Battery Mode (40 Hz)", "Hardware 40 Hz display refresh for max battery life", "Power", "SYS"),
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

fn parse_timer_spec(spec: &str) -> Option<(u64, String)> {
    let mut parts = spec.splitn(2, ' ');
    let dur = parts.next()?.trim().to_lowercase();
    let label = parts.next().unwrap_or("").trim().to_string();
    if dur.is_empty() {
        return None;
    }
    let (num_s, mult) = if let Some(n) = dur.strip_suffix('s') {
        (n, 1u64)
    } else if let Some(n) = dur.strip_suffix('m') {
        (n, 60u64)
    } else if let Some(n) = dur.strip_suffix('h') {
        (n, 3600u64)
    } else {
        (dur.as_str(), 60u64)
    };
    let val: f64 = num_s.parse().ok()?;
    let secs = (val * mult as f64).round() as u64;
    if secs == 0 || secs > 86400 {
        return None;
    }
    Some((secs, label))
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

fn start_timer(secs: u64, label: &str) {
    let path = &runtime_dir().join("tinycast-timers.json");
    let mut list: Vec<Value> = fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();
    let ends_at = Utc::now().timestamp() + secs as i64;
    list.push(serde_json::json!({
        "label": if label.is_empty() { format!("{} Timer", format_duration(secs)) } else { label.to_string() },
        "ends_at": ends_at
    }));
    let tmp = &runtime_dir().join("tinycast-timers.json.tmp");
    if let Ok(s) = serde_json::to_string(&list) {
        if fs::write(tmp, s).is_ok() {
            let _ = fs::rename(tmp, path);
        }
    }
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
    let path = &runtime_dir().join("tinycast-timers.json");
    let list: Vec<Value> = fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();
    let filtered: Vec<Value> = list
        .into_iter()
        .filter(|item| item.get("ends_at").and_then(|v| v.as_i64()) != Some(target_ends_at))
        .collect();
    let tmp = &runtime_dir().join("tinycast-timers.json.tmp");
    if let Ok(s) = serde_json::to_string(&filtered) {
        if fs::write(tmp, s).is_ok() {
            let _ = fs::rename(tmp, path);
        }
    }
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
    let mut out = String::with_capacity((data.len() + 2) / 3 * 4);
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
        let mut rnd = [0u8; 64];
        if !read_urandom(&mut rnd[..len]) {
            return None;
        }
        let pw: String = rnd[..len]
            .iter()
            .map(|&v| ALPHA[(v as usize) % ALPHA.len()] as char)
            .collect();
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
        let lan = Command::new("ip")
            .args(["-4", "route", "get", "1.1.1.1"])
            .output()
            .ok()
            .and_then(|o| {
                let txt = String::from_utf8_lossy(&o.stdout).into_owned();
                let toks: Vec<&str> = txt.split_whitespace().collect();
                toks.windows(2)
                    .find(|w| w[0] == "src")
                    .map(|w| w[1].to_string())
            })
            .unwrap_or_else(|| "offline".into());
        let ts = Command::new("tailscale")
            .args(["ip", "-4"])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| String::from_utf8_lossy(&o.stdout).lines().next().unwrap_or("").trim().to_string())
            .filter(|x| !x.is_empty())
            .unwrap_or_else(|| "offline".into());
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

fn apply_multi_window_layout(layout: &str) {
    let ratio = if layout == "split70" { 0.70 } else { 0.50 };
    let lua = format!(
        r#"
local m = hl.get_focused_monitor()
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
local aw = hl.get_active_window()
if not aw or not aw.workspace then return end
local wins = hl.get_workspace_windows(aw.workspace)
local picked = {{ aw }}
for _, w in ipairs(wins) do
    if w.address ~= aw.address and not w.hidden then
        table.insert(picked, w)
        if #picked >= 2 then break end
    end
end
if #picked == 1 then
    local sel = "address:" .. picked[1].address
    if MACOS_SNAP and MACOS_SNAP.record_pre_snap then MACOS_SNAP.record_pre_snap(picked[1], "fill") end
    hl.dispatch(hl.dsp.window.fullscreen_state({{ internal = 0, client = 0, action = "set", layout_aware = false, window = sel }}))
    hl.dispatch(hl.dsp.window.float({{ action = "set", window = sel }}))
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
    hl.dispatch(hl.dsp.window.float({{ action = "set", window = sel }}))
    hl.dispatch(hl.dsp.window.resize({{ x = sp.w, y = sp.h, exact = true, window = sel }}))
    hl.dispatch(hl.dsp.window.move({{ x = sp.x, y = sp.y, exact = true, window = sel }}))
end
"#,
        ratio = ratio
    );
    spawn_detached_cmd(HYPRCTL, &["eval", &lua]);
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
}
