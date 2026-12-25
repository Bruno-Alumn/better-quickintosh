//! Installed applications: where their .desktop files are, what is in them, their icons.

use crate::engine::home_dir;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

#[derive(Debug, Clone, Default)]
pub struct AppEntry {
    pub id: String,
    /// In the user's language.
    pub name: String,
    /// As in the file, the same in every language.
    pub raw_name: String,
    pub exec: String,
    pub icon_path: String,
    pub wm_class: String,
    /// Names in other languages; they count like the name.
    pub aliases: Vec<String>,
    /// Generic name, keywords and program; they count half. Folded.
    pub hints: Vec<String>,
    pub terminal: bool,
    /// Working directory, or empty.
    pub dir: String,
    pub actions: Vec<AppAction>,
}

/// "New Private Window" and the like.
#[derive(Debug, Clone, PartialEq)]
pub struct AppAction {
    pub id: String,
    pub name: String,
    pub exec: String,
}

/// What decides how a .desktop file is read, apart from the file.
#[derive(Debug, Clone, Default)]
pub struct Context {
    /// Keys for the text on screen, the best first: "es_ES", "es".
    pub locales: Vec<String>,
    /// Languages the user may type names in as well.
    pub also: Vec<String>,
    /// XDG_CURRENT_DESKTOP
    pub desktops: Vec<String>,
}

impl Context {
    /// `layouts` are the keyboard layouts: someone who types on a Spanish keyboard
    /// looks for "calculadora" also when the desktop speaks English.
    pub fn from_env(layouts: &[String]) -> Self {
        let var = |n: &str| env::var(n).ok().filter(|v| !v.is_empty());
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].iter().find_map(|n| var(n)).unwrap_or_default();
        let mut also: Vec<String> = var("LANGUAGE")
            .unwrap_or_default()
            .split(':')
            .chain([locale.as_str()])
            .flat_map(locale_keys)
            .collect();
        also.extend(layouts.iter().map(|l| layout_language(l).to_string()));
        let mut desktops: Vec<String> =
            var("XDG_CURRENT_DESKTOP").unwrap_or_default().split(':').filter(|d| !d.is_empty()).map(Into::into).collect();
        if !desktops.is_empty() {
            // Only one of the two ways to start the session puts it into the variable.
            desktops.push("Quickintosh".into());
        }
        Self { locales: locale_keys(&locale), also, desktops }
    }
}

/// "es_ES.UTF-8@euro" -> es_ES@euro, es_ES, es@euro, es (the order of the specification).
fn locale_keys(locale: &str) -> Vec<String> {
    let (rest, modifier) = locale.split_once('@').unwrap_or((locale, ""));
    let base = rest.split('.').next().unwrap_or_default();
    if matches!(base, "" | "C" | "POSIX") {
        return Vec::new();
    }
    let lang = base.split('_').next().unwrap_or_default();
    let mut out: Vec<String> = Vec::new();
    for b in [base, lang] {
        for k in [format!("{b}@{modifier}"), b.to_string()] {
            if !k.ends_with('@') && !out.contains(&k) {
                out.push(k);
            }
        }
    }
    out
}

fn layout_language(layout: &str) -> &str {
    match layout.trim() {
        "latam" => "es",
        "br" => "pt_BR",
        "gb" | "us" => "en",
        "cz" => "cs",
        "dk" => "da",
        "se" => "sv",
        "gr" => "el",
        "jp" => "ja",
        "ua" => "uk",
        other => other,
    }
}

/// Directory, and what it is now: the real path (a Nix profile is a link that moves
/// between directories that all have the same date) and when it last changed.
pub type AppDirStamp = Vec<(PathBuf, Option<(PathBuf, SystemTime)>)>;

pub fn stamp_dirs(dirs: Vec<PathBuf>) -> AppDirStamp {
    dirs.into_iter()
        .map(|d| {
            let t = fs::canonicalize(&d).ok().and_then(|real| {
                let t = fs::metadata(&real).and_then(|m| m.modified()).ok()?;
                Some((real, t))
            });
            (d, t)
        })
        .collect()
}

pub fn app_dirs() -> Vec<PathBuf> {
    let var = |n: &str| env::var(n).ok().filter(|v| !v.is_empty());
    app_dirs_from(
        &home_dir(),
        var("XDG_DATA_HOME").as_deref(),
        &var("PATH").unwrap_or_default(),
        &var("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".into()),
        &var("USER").unwrap_or_default(),
    )
}

fn app_dirs_from(home: &Path, data_home: Option<&str>, path: &str, data_dirs: &str, user: &str) -> Vec<PathBuf> {
    let mut data: Vec<PathBuf> = Vec::new();
    data.extend(data_home.map(PathBuf::from));
    data.extend([home.join(".local/share"), PathBuf::from("/usr/share")]);
    // <prefix>/share for every <prefix>/bin on PATH: this picks up the Quickintosh bundle
    // and its optimized builds without hard-coding store hashes.
    data.extend(path.split(':').filter_map(|d| Path::new(d).parent().map(|p| p.join("share"))));
    data.extend(data_dirs.split(':').filter(|d| !d.is_empty()).map(PathBuf::from));
    // Package managers that add themselves in a login shell, which this session may not
    // have gone through.
    data.extend([
        home.join(".local/share/flatpak/exports/share"),
        "/var/lib/flatpak/exports/share".into(),
        "/var/lib/snapd/desktop".into(),
        home.join(".nix-profile/share"),
        home.join(".local/state/nix/profile/share"),
        Path::new("/etc/profiles/per-user").join(user).join("share"),
        "/nix/var/nix/profiles/default/share".into(),
        "/run/current-system/sw/share".into(),
    ]);
    let mut dirs: Vec<PathBuf> = Vec::new();
    for d in data.into_iter().map(|d| d.join("applications")) {
        if d.is_absolute() && !dirs.contains(&d) && d.is_dir() {
            dirs.push(d);
        }
    }
    dirs
}

/// The .desktop files below `top` with their ids: "wine/Notepad.desktop" is
/// "wine-Notepad". The directories in between are added to `subdirs`.
pub fn desktop_files(top: &Path, subdirs: &mut Vec<PathBuf>) -> Vec<(String, PathBuf)> {
    let mut out = Vec::new();
    let mut todo = vec![(top.to_path_buf(), String::new(), 0)];
    while let Some((dir, prefix, depth)) = todo.pop() {
        for e in fs::read_dir(&dir).into_iter().flatten().flatten() {
            let p = e.path();
            let Some(name) = p.file_name().and_then(|n| n.to_str()) else { continue };
            if let Some(stem) = name.strip_suffix(".desktop") {
                out.push((format!("{prefix}{stem}"), p.clone()));
            } else if depth < 5 && !name.contains('.') && p.is_dir() {
                subdirs.push(p.clone());
                todo.push((p.clone(), format!("{prefix}{name}-"), depth + 1));
            }
        }
    }
    out.sort();
    out
}

/// \s, \n, \t, \r and \\ of the file format. Other backslashes belong to the value.
fn unescape(v: &str) -> String {
    let mut out = String::with_capacity(v.len());
    let mut it = v.chars();
    while let Some(c) = it.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match it.next() {
            Some('s') => out.push(' '),
            Some('n') => out.push('\n'),
            Some('t') => out.push('\t'),
            Some('r') => out.push('\r'),
            Some('\\') => out.push('\\'),
            Some(c) => out.extend(['\\', c]),
            None => out.push('\\'),
        }
    }
    out
}

pub fn find_program(name: &str) -> Option<PathBuf> {
    let runs = |p: &Path| fs::metadata(p).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0);
    if name.contains('/') {
        return Some(PathBuf::from(name)).filter(|p| runs(p));
    }
    env::split_paths(&env::var_os("PATH")?).map(|d| d.join(name)).find(|p| runs(p))
}

/// None: not an application, or not to be shown here.
pub fn parse_desktop_file(path: &Path, id: &str, content: &str, ctx: &Context) -> Option<AppEntry> {
    // Group -> key -> value; of a repeated key the first counts.
    let mut groups: HashMap<&str, HashMap<&str, &str>> = HashMap::new();
    let mut group = "";
    for line in content.trim_start_matches('\u{feff}').lines() {
        let l = line.trim();
        if let Some(name) = l.strip_prefix('[').and_then(|l| l.strip_suffix(']')) {
            group = name;
        } else if !l.starts_with('#') {
            if let Some((k, v)) = l.split_once('=') {
                groups.entry(group).or_default().entry(k.trim()).or_insert(v.trim());
            }
        }
    }
    let main = groups.get("Desktop Entry")?;
    let get = |k: &str| main.get(k).copied().unwrap_or_default();
    let yes = |k: &str| get(k).eq_ignore_ascii_case("true");
    let list = |k: &str| get(k).split(';').map(str::trim).filter(|s| !s.is_empty()).collect::<Vec<_>>();
    if !matches!(get("Type"), "" | "Application") || yes("NoDisplay") || yes("Hidden") {
        return None;
    }
    let here = |k: &str| list(k).iter().any(|d| ctx.desktops.iter().any(|c| c.eq_ignore_ascii_case(d)));
    if !ctx.desktops.is_empty() && ((!list("OnlyShowIn").is_empty() && !here("OnlyShowIn")) || here("NotShowIn")) {
        return None;
    }
    if !get("TryExec").is_empty() && find_program(&unescape(get("TryExec"))).is_none() {
        return None;
    }

    let localized = |g: &HashMap<&str, &str>, key: &str| -> String {
        let v = ctx.locales.iter().find_map(|l| g.get(format!("{key}[{l}]").as_str()));
        unescape(v.or_else(|| g.get(key)).copied().unwrap_or_default())
    };
    let every = |key: &str| -> Vec<String> {
        let keys = ctx.also.iter().map(|l| format!("{key}[{l}]")).chain([key.to_string()]);
        let mut out: Vec<String> = Vec::new();
        for v in keys.filter_map(|k| main.get(k.as_str()).map(|v| unescape(v))) {
            if !v.is_empty() && !out.contains(&v) {
                out.push(v);
            }
        }
        out
    };

    let raw_name = unescape(get("Name"));
    let name = Some(localized(main, "Name")).filter(|n| !n.is_empty()).unwrap_or_else(|| raw_name.clone());
    let raw_name = if raw_name.is_empty() { name.clone() } else { raw_name };
    let icon = unescape(get("Icon"));
    let command = |g: &HashMap<&str, &str>, name: &str| {
        expand_field_codes(&unescape(g.get("Exec").copied().unwrap_or_default()), name, &icon, path)
    };
    let exec = command(main, &name);
    if name.is_empty() || exec.is_empty() {
        return None;
    }
    let actions = list("Actions")
        .into_iter()
        .filter_map(|a| {
            let g = groups.get(format!("Desktop Action {a}").as_str())?;
            let name = localized(g, "Name");
            let exec = command(g, &name);
            (!name.is_empty() && !exec.is_empty()).then(|| AppAction { id: a.to_string(), name, exec })
        })
        .take(12)
        .collect();

    let mut hints = every("GenericName");
    for k in every("Keywords") {
        hints.extend(k.split(';').map(|w| w.trim().to_string()).filter(|w| !w.is_empty()));
    }
    hints.extend(program_name(&exec));
    let mut seen = HashSet::new();
    let hints: Vec<String> = hints.iter().map(|h| crate::rank::fold(h)).filter(|h| seen.insert(h.clone())).collect();
    let mut aliases = every("Name");
    aliases.retain(|a| *a != name);
    // An unlocalized file name is what StartupWMClass falls back to.
    let stem = path.file_stem()?.to_str()?.to_lowercase();
    let class = get("StartupWMClass").to_lowercase();
    Some(AppEntry {
        id: format!("app:{id}"),
        name,
        raw_name,
        exec,
        icon_path: icon,
        wm_class: if class.is_empty() { stem } else { class },
        aliases,
        hints,
        terminal: yes("Terminal"),
        dir: unescape(get("Path")),
        actions,
    })
}

/// The program that an Exec line starts, unless it is only a helper that starts another.
fn program_name(exec: &str) -> Option<String> {
    let first = exec.split_whitespace().next()?.trim_matches(['"', '\'']);
    let base = first.rsplit('/').next()?;
    let helper = matches!(
        base,
        "" | "env" | "sh" | "bash" | "flatpak" | "snap" | "python" | "python3" | "java" | "wine" | "gapplication" | "gtk-launch"
    );
    (!helper).then(|| base.to_string())
}

pub fn sh_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', r"'\''"))
}

/// Remove %f, %U etc. from an Exec line, also inside a word ("--url=%u"): nothing is opened
/// along with the application. %c, %i and %k stand for its name, icon and file.
/// "%%" is a literal percent sign.
pub fn expand_field_codes(cmd: &str, name: &str, icon: &str, file: &Path) -> String {
    let mut words = Vec::new();
    for word in cmd.split_whitespace() {
        match word {
            "%c" => words.push(sh_quote(name)),
            "%k" => words.push(sh_quote(&file.to_string_lossy())),
            "%i" if !icon.is_empty() => words.push(format!("--icon {}", sh_quote(icon))),
            _ => {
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
        }
    }
    words.join(" ")
}

/// Shell command that starts `exec` of `app`.
pub fn launch_command(app: &AppEntry, exec: &str, env_prefix: &str) -> String {
    let mut cmd = String::new();
    if !app.dir.is_empty() {
        // Games and Windows programs look for their files where they are started.
        cmd = format!("cd {} 2>/dev/null; ", sh_quote(&app.dir));
    }
    cmd.push_str(env_prefix);
    if app.terminal {
        cmd.push_str(&terminal_command(|p| find_program(p).is_some(), env::var("TERMINAL").ok()));
        cmd.push(' ');
    }
    cmd + exec
}

fn terminal_command(installed: impl Fn(&str) -> bool, preferred: Option<String>) -> String {
    const GHOSTTY: &str = "env -u LD_LIBRARY_PATH -u LD_PRELOAD ghostty -e";
    if installed("ghostty") {
        return GHOSTTY.into();
    }
    if let Some(t) = preferred.filter(|t| !t.is_empty() && installed(t)) {
        return format!("{} -e", sh_quote(&t));
    }
    [
        ("xdg-terminal-exec", "xdg-terminal-exec"),
        ("kitty", "kitty"),
        ("foot", "foot"),
        ("alacritty", "alacritty -e"),
        ("wezterm", "wezterm start --"),
        ("konsole", "konsole -e"),
        ("gnome-terminal", "gnome-terminal --"),
        ("xterm", "xterm -e"),
    ]
    .iter()
    .find(|(p, _)| installed(p))
    .map_or(GHOSTTY, |(_, c)| c)
    .to_string()
}

/// Finds icon files by name.
#[derive(Default)]
pub struct IconFinder {
    found: HashMap<String, String>,
    /// Directories with icons, the best first. Listed when the first icon is not in one
    /// of the usual places.
    dirs: Option<Vec<PathBuf>>,
}

impl IconFinder {
    /// Applications changed: what was missing may be there now.
    pub fn refresh(&mut self) {
        self.dirs = None;
        self.found.retain(|_, path| !path.is_empty() && Path::new(path.as_str()).is_file());
    }

    /// `data` are the directories the .desktop files came from ("…/share/applications").
    pub fn find(&mut self, name: &str, data: &[PathBuf]) -> String {
        if name.is_empty() {
            return String::new();
        }
        if let Some(hit) = self.found.get(name) {
            return hit.clone();
        }
        let path = self.look_up(name, data).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
        self.found.insert(name.into(), path.clone());
        path
    }

    fn look_up(&mut self, name: &str, data: &[PathBuf]) -> Option<PathBuf> {
        let p = Path::new(name);
        if p.is_absolute() {
            return p.is_file().then(|| p.to_path_buf());
        }
        // Not a name but a path out of the icon directories.
        if name.contains('/') {
            return None;
        }
        let home = home_dir();
        let usual = [
            home.join(".local/share/icons/hicolor/256x256/apps"),
            home.join(".local/share/icons/hicolor/128x128/apps"),
            home.join(".local/share/icons/hicolor/scalable/apps"),
            "/usr/share/icons/Papirus-Dark/48x48/apps".into(),
            "/usr/share/icons/Papirus-Dark/64x64/apps".into(),
            "/usr/share/icons/hicolor/256x256/apps".into(),
            "/usr/share/icons/hicolor/128x128/apps".into(),
            "/usr/share/icons/hicolor/scalable/apps".into(),
            "/usr/share/icons/hicolor/48x48/apps".into(),
            "/usr/share/pixmaps".into(),
        ];
        find_in(&shell_icon_dirs(&home), name).or_else(|| find_in(&usual, name)).or_else(|| {
            let dirs = self.dirs.get_or_insert_with(|| icon_dirs(&home, data, &gtk_icon_theme(&home)));
            find_in(dirs, name)
        })
    }
}

/// The icons of the desktop itself, which the Dock shows: an app looks the same in both.
fn shell_icon_dirs(home: &Path) -> [PathBuf; 2] {
    let icons = home.join(".local/share/quickintosh/overlay-quickintosh-source-custom/share/icons");
    ["MacTahoe-dark", "MacTahoe"].map(|theme| icons.join(theme).join("apps/scalable"))
}

fn find_in(dirs: &[PathBuf], name: &str) -> Option<PathBuf> {
    dirs.iter().find_map(|d| {
        // The name may already have its ending; formats that can't be drawn don't count.
        let known = name.ends_with(".png") || name.ends_with(".svg");
        let plain = known.then(|| d.join(name)).filter(|p| p.is_file());
        plain.or_else(|| ["png", "svg"].iter().map(|x| d.join(format!("{name}.{x}"))).find(|p| p.is_file()))
    })
}

fn gtk_icon_theme(home: &Path) -> String {
    let config = env::var_os("XDG_CONFIG_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".config"));
    fs::read_to_string(config.join("gtk-3.0/settings.ini"))
        .ok()
        .and_then(|s| ini_value(&s, "gtk-icon-theme-name"))
        .unwrap_or_default()
}

fn ini_value(text: &str, key: &str) -> Option<String> {
    text.lines()
        .filter_map(|l| l.split_once('='))
        .find(|(k, _)| k.trim() == key)
        .map(|(_, v)| v.trim().trim_matches('"').to_string())
        .filter(|v| !v.is_empty())
}

/// Every directory with icons of the theme in use, of those it builds on, and of some
/// that are often installed.
fn icon_dirs(home: &Path, data: &[PathBuf], theme: &str) -> Vec<PathBuf> {
    let mut roots = vec![home.join(".local/share/icons"), home.join(".icons")];
    let share = |d: &PathBuf| d.parent().map(Path::to_path_buf);
    roots.extend(data.iter().filter_map(share).map(|s| s.join("icons")));
    roots.push("/usr/share/icons".into());
    let mut seen = HashSet::new();
    roots.retain(|r| seen.insert(r.clone()));

    let mut themes: Vec<String> = Vec::new();
    let mut todo = vec![theme.to_string()];
    while let Some(t) = todo.pop() {
        if t.is_empty() || t.contains('/') || t == "hicolor" || themes.contains(&t) || themes.len() >= 12 {
            continue;
        }
        let index = roots.iter().find_map(|r| fs::read_to_string(r.join(&t).join("index.theme")).ok());
        let parents = index.and_then(|i| ini_value(&i, "Inherits")).unwrap_or_default();
        todo.extend(parents.split(',').rev().map(|p| p.trim().to_string()));
        themes.push(t);
    }
    themes.extend(["hicolor", "Papirus", "Adwaita", "AdwaitaLegacy", "breeze"].map(String::from));

    let mut ranked: Vec<(usize, u32, usize, PathBuf)> = Vec::new();
    for (ti, theme) in themes.iter().enumerate() {
        for (ri, root) in roots.iter().enumerate() {
            let base = root.join(theme);
            // <size>/<kind> or <kind>/<size>
            for a in list_dirs(&base) {
                for dir in list_dirs(&a) {
                    let rel = dir.strip_prefix(&base).unwrap_or(&dir).to_string_lossy().into_owned();
                    if let Some(r) = icon_dir_rank(&rel) {
                        ranked.push((ti, r, ri, dir));
                    }
                }
            }
        }
    }
    ranked.sort();
    let mut dirs: Vec<PathBuf> = ranked.into_iter().map(|r| r.3).collect();
    dirs.extend(roots); // icons without a theme
    dirs.extend(data.iter().filter_map(share).map(|s| s.join("pixmaps")));
    dirs
}

fn list_dirs(d: &Path) -> Vec<PathBuf> {
    // Some of these hold thousands of files: ask the disk only about links.
    let is_dir = |e: &fs::DirEntry| e.file_type().is_ok_and(|t| t.is_dir() || (t.is_symlink() && e.path().is_dir()));
    fs::read_dir(d).into_iter().flatten().flatten().filter(is_dir).map(|e| e.path()).collect()
}

/// Lower is better; None for what is not a picture of an application. An icon is drawn at
/// 24 to 72 pixels: shrinking looks better than enlarging, and huge files are slow to read.
fn icon_dir_rank(rel: &str) -> Option<u32> {
    if rel.contains("symbolic") {
        return None;
    }
    let kind = if rel.contains("apps") {
        0
    } else if ["places", "categories", "devices", "legacy", "preferences"].iter().any(|k| rel.contains(k)) {
        1000
    } else {
        return None;
    };
    let digits = |s: &str| s.chars().take_while(char::is_ascii_digit).collect::<String>().parse::<u32>().ok();
    let size = match rel.split('/').find_map(digits) {
        _ if rel.contains("scalable") => 1,
        Some(s @ 64..=256) => s / 64,
        Some(48..=63) => 5,
        Some(s) if s > 256 => 6,
        Some(s) => 100 - s,
        None => 50,
    };
    Some(kind + size)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let d = env::temp_dir().join(format!("tinycast-apps-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    fn write(p: PathBuf, text: &str) {
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
    }

    fn spanish() -> Context {
        Context { locales: locale_keys("es_ES.UTF-8"), also: vec!["es".into()], desktops: vec!["Hyprland".into()] }
    }

    fn parse(text: &str, ctx: &Context) -> Option<AppEntry> {
        parse_desktop_file(Path::new("/a/x.desktop"), "x", &format!("[Desktop Entry]\nType=Application\n{text}"), ctx)
    }

    #[test]
    fn hidden_user_entry_replaces_the_system_one() {
        let ctx = Context::default();
        assert!(parse("Name=X\nExec=x\nNoDisplay=true\n", &ctx).is_none());
        let e = parse("Name=X\nExec=x %U\n[Desktop Action new]\nName=New\nExec=y\n", &ctx).unwrap();
        assert_eq!((e.name.as_str(), e.exec.as_str(), e.id.as_str()), ("X", "x", "app:x"));
        assert!(e.actions.is_empty(), "not listed in Actions=");
    }

    #[test]
    fn exec_field_codes() {
        let strip = |c: &str| expand_field_codes(c, "It's", "pic", Path::new("/a b.desktop"));
        assert_eq!(strip("firefox %u"), "firefox");
        assert_eq!(strip("app --url=%u --x"), "app --url= --x");
        assert_eq!(strip("app \"%F\""), "app");
        assert_eq!(strip("sh -c \"echo 100%%\""), "sh -c \"echo 100%\"");
        assert_eq!(strip("app \"\" %U"), "app \"\"");
        assert_eq!(strip("app -caption %c %i %k"), r"app -caption 'It'\''s' --icon 'pic' '/a b.desktop'");
        // As Wine writes it: one level of backslashes is the file's, the other the shell's.
        let e = parse(r"Name=W
Exec=wine C:\\\\windows\\\\start.exe /Unix /x/Start\\ Menu/W.lnk
Path=/x/drive c", &Context::default()).unwrap();
        assert_eq!(e.exec, r"wine C:\\windows\\start.exe /Unix /x/Start\ Menu/W.lnk");
        assert_eq!(launch_command(&e, &e.exec, "A=1 "), format!("cd '/x/drive c' 2>/dev/null; A=1 {}", e.exec));
    }

    #[test]
    fn names_in_the_users_language_and_the_original() {
        let text = "Name=Camera\nName[es]=Cámara\nName[de]=Kamera\nGenericName[es]=Fotos\nKeywords=photo;webcam;\n\
                    Keywords[es]=foto;vídeo;\nExec=/usr/bin/snapshot %U\nActions=self;gone;\n\
                    [Desktop Action self]\nName=Selfie\nName[es]=Autofoto\nExec=snapshot --self\n";
        let e = parse(text, &spanish()).unwrap();
        assert_eq!((e.name.as_str(), e.raw_name.as_str()), ("Cámara", "Camera"));
        assert_eq!(e.aliases, ["Camera"]);
        assert_eq!(e.hints, ["fotos", "foto", "video", "photo", "webcam", "snapshot"]);
        assert_eq!(e.actions, [AppAction { id: "self".into(), name: "Autofoto".into(), exec: "snapshot --self".into() }]);
        // English desktop, Spanish keyboard.
        let ctx = Context { locales: locale_keys("en_US.UTF-8"), also: vec!["en".into(), "es".into()], desktops: vec![] };
        let e = parse(text, &ctx).unwrap();
        assert_eq!((e.name.as_str(), e.aliases), ("Camera", vec!["Cámara".to_string()]));
        assert_eq!(locale_keys("ca_ES.UTF-8@valencia"), ["ca_ES@valencia", "ca_ES", "ca@valencia", "ca"]);
        assert!(locale_keys("C.UTF-8").is_empty() && locale_keys("").is_empty());
    }

    #[test]
    fn only_what_belongs_on_this_desktop() {
        let ctx = spanish();
        let shown = |extra: &str| parse(&format!("Name=X\nExec=x\n{extra}\n"), &ctx).is_some();
        assert!(shown("") && shown("OnlyShowIn=GNOME;Hyprland;") && shown("NotShowIn=KDE;") && shown("OnlyShowIn="));
        assert!(!shown("OnlyShowIn=GNOME;") && !shown("NotShowIn=KDE;Hyprland;") && !shown("Hidden=true"));
        assert!(shown("TryExec=sh") && shown("TryExec=/bin/sh"));
        assert!(!shown("TryExec=no-such-program") && !shown("TryExec=/etc/passwd"));
        assert!(parse("Name=X\nExec=x\nOnlyShowIn=GNOME;", &Context::default()).is_some(), "desktop unknown");
        assert!(parse("Name=X\n", &ctx).is_none() && parse("Exec=x\n", &ctx).is_none());
    }

    #[test]
    fn applications_of_every_package_manager() {
        let d = temp_dir("dirs");
        let home = d.join("home");
        let make = |p: &str| {
            let p = d.join(p).join("applications");
            fs::create_dir_all(&p).unwrap();
            p
        };
        let want = [
            make("xdg-home"), make("home/.local/share"), make("bundle/share"), make("extra"),
            make("home/.local/share/flatpak/exports/share"), make("home/.nix-profile/share"),
        ];
        let s = |p: &str| d.join(p).to_string_lossy().into_owned();
        let path = format!("{}:{}:relative/bin:", s("bundle/bin"), s("missing/bin"));
        let dirs = app_dirs_from(&home, Some(&s("xdg-home")), &path, &format!("{}::{}", s("extra"), s("bundle/share")), "me");
        let ours: Vec<_> = dirs.into_iter().filter(|p| p.starts_with(&d)).collect();
        assert_eq!(ours, want);

        // Programs installed in Wine are in folders below.
        write(want[1].join("wine/Programs/Note.desktop"), "");
        write(want[1].join("a.desktop"), "");
        let mut sub = Vec::new();
        let ids: Vec<_> = desktop_files(&want[1], &mut sub).into_iter().map(|f| f.0).collect();
        assert_eq!(ids, ["a", "wine-Programs-Note"]);
        assert_eq!(sub.len(), 2);

        // A profile that moves to another directory with the same date.
        let when = SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1);
        for g in ["gen1", "gen2"] {
            fs::create_dir_all(d.join(g)).unwrap();
            fs::File::open(d.join(g)).unwrap().set_modified(when).unwrap();
        }
        let link = d.join("profile");
        std::os::unix::fs::symlink(d.join("gen1"), &link).unwrap();
        let before = stamp_dirs(vec![link.clone()]);
        assert_eq!(before, stamp_dirs(vec![link.clone()]));
        fs::remove_file(&link).unwrap();
        std::os::unix::fs::symlink(d.join("gen2"), &link).unwrap();
        assert_ne!(before, stamp_dirs(vec![link]));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn icons_come_from_the_theme_its_parents_and_any_size() {
        let d = temp_dir("icons");
        let home = d.join("home");
        let data = vec![d.join("share/applications")];
        let icons = d.join("share/icons");
        write(icons.join("Mac/index.theme"), "[Icon Theme]\nName=Mac\nInherits=Base,hicolor\n");
        for f in [
            "Mac/apps/scalable/one.svg", "Mac/apps/16/one.png", "Mac/symbolic/apps/five.svg", "Base/48x48/apps/two.png",
            "Base/32x32/apps/two.png", "hicolor/512x512/apps/three.png", "hicolor/32x32/apps/three.png",
            "hicolor/48x48/mimetypes/five.png", "hicolor/22x22/apps/org.a.B.png", "hicolor/64x64/apps/six.xpm",
        ] {
            write(icons.join(f), "");
        }
        write(d.join("share/pixmaps/four.png"), "");
        let dirs = icon_dirs(&home, &data, "Mac");
        let find = |n: &str| find_in(&dirs, n).map(|p| p.strip_prefix(&d).unwrap().to_string_lossy().into_owned());
        assert_eq!(find("one").unwrap(), "share/icons/Mac/apps/scalable/one.svg");
        assert_eq!(find("two").unwrap(), "share/icons/Base/48x48/apps/two.png");
        assert_eq!(find("three.png").unwrap(), "share/icons/hicolor/512x512/apps/three.png");
        assert_eq!(find("four").unwrap(), "share/pixmaps/four.png");
        assert_eq!(find("org.a.B").unwrap(), "share/icons/hicolor/22x22/apps/org.a.B.png");
        assert_eq!((find("five"), find("six"), find("six.xpm")), (None, None, None));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn the_desktops_own_icons_are_found() {
        let home = temp_dir("shell-icons");
        let dirs = shell_icon_dirs(&home);
        fs::create_dir_all(&dirs[1]).unwrap();
        fs::write(dirs[1].join("system-file-manager.svg"), "").unwrap();
        assert_eq!(find_in(&dirs, "system-file-manager"), Some(dirs[1].join("system-file-manager.svg")));
        assert_eq!(find_in(&dirs, "unknown"), None);
        let _ = fs::remove_dir_all(&home);
    }

    #[test]
    fn terminal_programs_open_in_whatever_terminal_there_is() {
        let only = |p: &'static str| move |q: &str| q == p;
        assert!(terminal_command(|_| true, None).ends_with("ghostty -e"));
        assert!(terminal_command(|_| false, None).ends_with("ghostty -e"));
        assert_eq!(terminal_command(only("konsole"), None), "konsole -e");
        assert_eq!(terminal_command(only("st"), Some("st".into())), "'st' -e");
        assert_eq!(terminal_command(only("foot"), Some("gone".into())), "foot");
    }
}
