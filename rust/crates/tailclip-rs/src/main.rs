//! tailclip-rs — Ultra-lean native Rust Universal Clipboard & File Sync Hub + Wayland Agent.
//!
//! Drop-in replacement for tailclip/server.py + tailclip/clients/linux_agent.py.
//! 100% API-compatible with macOS, Windows, Android PWA/Termux, and Tinycast.
//! Cuts RAM from ~58 MB (Python) down to ~4 MB total with native async SSE & streaming I/O.

use axum::{
    body::Body,
    extract::{Path as AxumPath, Query, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{
        sse::{Event, KeepAlive, Sse},
        IntoResponse, Response,
    },
    routing::{delete, get, post},
    Json, Router,
};
use chrono::Utc;
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::convert::Infallible;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::net::SocketAddr;
use std::os::fd::AsRawFd;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use subtle::ConstantTimeEq;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::TcpListener;
use tokio::sync::broadcast;
use tokio_stream::wrappers::BroadcastStream;
use tokio_util::io::ReaderStream;
use uuid::Uuid;

fn app_dir() -> PathBuf {
    if let Ok(v) = env::var("TAILCLIP_APP_DIR") {
        if !v.is_empty() {
            return PathBuf::from(v);
        }
    }
    if Path::new("web/index.html").is_file() {
        return PathBuf::from(".");
    }
    if Path::new("../web/index.html").is_file() {
        return PathBuf::from("..");
    }
    home_dir().join(".local/share/tailclip/app")
}
// Resolved through PATH unless TAILCLIP_WL_PASTE / TAILCLIP_WL_COPY / TAILCLIP_NOTIFY_SEND
// point somewhere else (the systemd unit may not see the session PATH).
const WL_PASTE_FALLBACK: &str = "wl-paste";
const WL_COPY_FALLBACK: &str = "wl-copy";
const NOTIFY_FALLBACK: &str = "notify-send";

fn home_dir() -> PathBuf {
    PathBuf::from(env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

fn config_dir() -> PathBuf {
    env::var("TAILCLIP_CONFIG_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| home_dir().join(".config/tailclip"))
}

fn data_dir() -> PathBuf {
    env::var("TAILCLIP_DATA_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| home_dir().join(".local/share/tailclip"))
}

fn downloads_dir() -> PathBuf {
    env::var("TAILCLIP_DOWNLOAD_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| home_dir().join("Downloads/TailClip"))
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

fn hostname_str() -> String {
    let mut buf = [0u8; 128];
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr() as *mut libc::c_char, buf.len()) };
    if rc == 0 {
        let len = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
        if let Ok(s) = std::str::from_utf8(&buf[..len]) {
            if !s.is_empty() {
                return s.to_string();
            }
        }
    }
    "linux".to_string()
}

fn ensure_token() -> String {
    let cfg = config_dir();
    let _ = fs::create_dir_all(&cfg);
    let tfile = cfg.join("token");
    if let Ok(existing) = fs::read_to_string(&tfile) {
        let tok = existing.trim().to_string();
        if tok.len() >= 16 {
            return tok;
        }
    }
    let tok = format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple());
    let _ = fs::set_permissions(&cfg, fs::Permissions::from_mode(0o700));
    // Create with 0600 from the start: no window where the token is world-readable.
    if let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tfile)
    {
        let _ = writeln!(f, "{}", tok);
    }
    tok
}

fn detect_tailscale_ip() -> String {
    if let Ok(h) = env::var("TAILCLIP_HOST") {
        let h = h.trim();
        if !h.is_empty() {
            return h.to_string();
        }
    }
    if let Ok(out) = Command::new("tailscale").args(["ip", "-4"]).output() {
        if out.status.success() {
            if let Some(line) = String::from_utf8_lossy(&out.stdout).lines().next() {
                let ip = line.trim();
                if !ip.is_empty() {
                    return ip.to_string();
                }
            }
        }
    }
    "127.0.0.1".to_string()
}

fn safe_filename(name: &str) -> String {
    let base = Path::new(if name.is_empty() { "file.bin" } else { name })
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file.bin");
    let cleaned: String = base
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || "._- ()+".contains(c) {
                c
            } else {
                '_'
            }
        })
        .collect();
    let trimmed = cleaned.trim_matches(|c| c == ' ' || c == '.');
    let mut out = String::new();
    for ch in trimmed.chars() {
        if out.len() + ch.len_utf8() > 180 {
            break;
        }
        out.push(ch);
    }
    if out.is_empty() {
        "file.bin".into()
    } else {
        out
    }
}

fn ct_eq(a: &str, b: &str) -> bool {
    a.as_bytes().ct_eq(b.as_bytes()).into()
}

// ============================================================================
// Hub State & SSE Types
// ============================================================================
#[derive(Debug, Clone, Serialize, Deserialize)]
struct ClipItem {
    id: String,
    kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    preview: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    filename: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    file_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    mime: Option<String>,
    size: u64,
    sha256: String,
    device: String,
    platform: String,
    created_at: String,
}

#[derive(Debug, Clone, Serialize)]
struct PeerInfo {
    device: String,
    platform: String,
    connected_at: i64,
}

#[derive(Debug, Clone)]
struct SseBroadcast {
    event: String,
    data: String,
}

struct InnerState {
    items: Vec<ClipItem>,
    peers: HashMap<String, PeerInfo>,
}

struct AppState {
    token: String,
    ts_ip: String,
    port: u16,
    max_history: usize,
    max_upload_bytes: usize,
    files_dir: PathBuf,
    history_file: PathBuf,
    inner: Mutex<InnerState>,
    tx: broadcast::Sender<SseBroadcast>,
}

impl AppState {
    fn new(token: String, ts_ip: String, port: u16) -> Arc<Self> {
        let max_history = env::var("TAILCLIP_MAX_HISTORY")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(30);
        let max_upload_mb: usize = env::var("TAILCLIP_MAX_UPLOAD_MB")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(250);
        let ddir = data_dir();
        let files_dir = ddir.join("files");
        let history_file = ddir.join("history.json");
        let _ = fs::create_dir_all(&files_dir);
        // Clipboard history can hold anything that was ever copied: keep it private.
        let _ = fs::set_permissions(&ddir, fs::Permissions::from_mode(0o700));
        let _ = fs::set_permissions(&files_dir, fs::Permissions::from_mode(0o700));
        let _ = fs::set_permissions(&history_file, fs::Permissions::from_mode(0o600));

        let mut items = Vec::new();
        if let Ok(raw) = fs::read_to_string(&history_file) {
            if let Ok(parsed) = serde_json::from_str::<Vec<ClipItem>>(&raw) {
                for it in parsed {
                    if let Some(ref fid) = it.file_id {
                        if !files_dir.join(fid).is_file() {
                            continue;
                        }
                    }
                    items.push(it);
                    if items.len() >= max_history {
                        break;
                    }
                }
            }
        }

        let (tx, _) = broadcast::channel(64);
        Arc::new(Self {
            token,
            ts_ip,
            port,
            max_history,
            max_upload_bytes: max_upload_mb * 1024 * 1024,
            files_dir,
            history_file,
            inner: Mutex::new(InnerState {
                items,
                peers: HashMap::new(),
            }),
            tx,
        })
    }

    fn save_locked(&self, items: &[ClipItem]) {
        let tmp = self.history_file.with_extension("json.tmp");
        if let Ok(s) = serde_json::to_string_pretty(items) {
            let written = OpenOptions::new()
                .write(true)
                .create(true)
                .truncate(true)
                .mode(0o600)
                .open(&tmp)
                .and_then(|mut f| f.write_all(s.as_bytes()));
            if written.is_ok() {
                let _ = fs::rename(&tmp, &self.history_file);
            }
        }
    }

    fn prune_files_locked(&self, items: &[ClipItem]) {
        let keep: HashSet<&str> = items.iter().filter_map(|i| i.file_id.as_deref()).collect();
        if let Ok(entries) = fs::read_dir(&self.files_dir) {
            for e in entries.flatten() {
                let p = e.path();
                if p.is_file() {
                    if let Some(name) = p.file_name().and_then(|n| n.to_str()) {
                        // Never delete in-flight .partial-* staging files.
                        if name.starts_with('.') {
                            continue;
                        }
                        if !keep.contains(name) {
                            let _ = fs::remove_file(&p);
                        }
                    }
                }
            }
        }
    }

    fn peers_locked(peers: &HashMap<String, PeerInfo>) -> Vec<PeerInfo> {
        let mut seen: HashMap<(String, String), PeerInfo> = HashMap::new();
        for p in peers.values() {
            seen.insert((p.device.clone(), p.platform.clone()), p.clone());
        }
        let mut out: Vec<PeerInfo> = seen.into_values().collect();
        out.sort_by(|a, b| {
            a.platform
                .cmp(&b.platform)
                .then_with(|| a.device.cmp(&b.device))
        });
        out
    }

    fn broadcast(&self, event: &str, payload: &impl Serialize) {
        if let Ok(data) = serde_json::to_string(payload) {
            let _ = self.tx.send(SseBroadcast {
                event: event.to_string(),
                data,
            });
        }
    }

    fn add_item(&self, item: ClipItem) -> (ClipItem, bool) {
        self.add_item_with_file(item, None)
    }

    fn add_item_with_file(&self, item: ClipItem, partial: Option<PathBuf>) -> (ClipItem, bool) {
        let mut g = self.inner.lock().unwrap();
        if let Some(head) = g.items.first() {
            if head.sha256 == item.sha256 && head.kind == item.kind {
                if let Some(tmp) = partial {
                    let _ = fs::remove_file(tmp);
                } else if let Some(ref fid) = item.file_id {
                    if head.file_id.as_deref() != Some(fid.as_str()) {
                        let _ = fs::remove_file(self.files_dir.join(fid));
                    }
                }
                return (head.clone(), false);
            }
        }
        if let (Some(tmp), Some(ref fid)) = (partial, &item.file_id) {
            let dest = self.files_dir.join(fid);
            if fs::rename(&tmp, &dest).is_err() {
                let _ = fs::remove_file(&tmp);
            }
        }
        g.items.insert(0, item.clone());
        if g.items.len() > self.max_history {
            g.items.truncate(self.max_history);
        }
        self.save_locked(&g.items);
        self.prune_files_locked(&g.items);
        self.broadcast("clip", &item);
        (item, true)
    }

    fn delete_item(&self, id: &str) -> bool {
        let mut g = self.inner.lock().unwrap();
        let before = g.items.len();
        g.items.retain(|it| it.id != id);
        if g.items.len() == before {
            return false;
        }
        self.save_locked(&g.items);
        self.prune_files_locked(&g.items);
        self.broadcast("delete", &json!({ "id": id }));
        true
    }

    fn clear(&self) {
        let mut g = self.inner.lock().unwrap();
        g.items.clear();
        self.save_locked(&g.items);
        self.prune_files_locked(&g.items);
        self.broadcast("clear", &json!({}));
    }
}

// ============================================================================
// HTTP Auth & Helpers
// ============================================================================
fn extract_token(headers: &HeaderMap, qs: &HashMap<String, String>) -> String {
    if let Some(v) = headers.get("x-tailclip-token").and_then(|v| v.to_str().ok()) {
        let t = v.trim();
        if !t.is_empty() {
            return t.to_string();
        }
    }
    if let Some(v) = headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok()) {
        let s = v.trim();
        if s.len() > 7 && s[..7].eq_ignore_ascii_case("bearer ") {
            return s[7..].trim().to_string();
        }
    }
    if let Some(t) = qs.get("token") {
        let t = t.trim();
        if !t.is_empty() {
            return t.to_string();
        }
    }
    if let Some(cookie) = headers.get(header::COOKIE).and_then(|v| v.to_str().ok()) {
        for part in cookie.split(';') {
            if let Some((k, v)) = part.trim().split_once('=') {
                if k == "tailclip_token" && !v.is_empty() {
                    return urlencoding::decode(v)
                        .map(|s| s.into_owned())
                        .unwrap_or_else(|_| v.to_string());
                }
            }
        }
    }
    String::new()
}

fn is_authed(state: &AppState, headers: &HeaderMap, qs: &HashMap<String, String>) -> bool {
    let tok = extract_token(headers, qs);
    !tok.is_empty() && ct_eq(&tok, &state.token)
}

fn base_url(state: &AppState, headers: &HeaderMap) -> String {
    if let Some(host) = headers.get(header::HOST).and_then(|v| v.to_str().ok()) {
        if !host.is_empty() {
            return format!("http://{}", host);
        }
    }
    format!("http://{}:{}", state.ts_ip, state.port)
}

fn unauthorized() -> Response {
    (StatusCode::UNAUTHORIZED, Json(json!({ "error": "Unauthorized" }))).into_response()
}

// ============================================================================
// HTTP Routes
// ============================================================================
async fn handle_manifest() -> Response {
    let p = app_dir().join("web/manifest.json");
    match tokio::fs::read(&p).await {
        Ok(data) => ([(header::CONTENT_TYPE, "application/manifest+json")], data).into_response(),
        Err(_) => StatusCode::NOT_FOUND.into_response(),
    }
}

async fn handle_index(
    State(state): State<Arc<AppState>>,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if let Some(tok) = qs.get("token") {
        if ct_eq(tok.trim(), &state.token) {
            let cookie = format!(
                "tailclip_token={}; Path=/; HttpOnly; SameSite=Strict; Max-Age=31536000",
                urlencoding::encode(&state.token)
            );
            return (
                StatusCode::FOUND,
                [
                    (header::SET_COOKIE, cookie),
                    (header::LOCATION, "/".to_string()),
                ],
                Body::empty(),
            )
                .into_response();
        }
    }
    let p = app_dir().join("web/index.html");
    match tokio::fs::read(&p).await {
        Ok(data) => (
            [
                (header::CONTENT_TYPE, "text/html; charset=utf-8"),
                (header::CACHE_CONTROL, "no-store"),
            ],
            data,
        )
            .into_response(),
        Err(_) => StatusCode::NOT_FOUND.into_response(),
    }
}

async fn handle_health(State(state): State<Arc<AppState>>) -> Response {
    Json(json!({ "ok": true, "host": state.ts_ip, "port": state.port })).into_response()
}

async fn handle_login(State(state): State<Arc<AppState>>, Json(body): Json<Value>) -> Response {
    let tok = body.get("token").and_then(|v| v.as_str()).unwrap_or("").trim();
    if !ct_eq(tok, &state.token) {
        return (StatusCode::UNAUTHORIZED, Json(json!({ "error": "Invalid token" }))).into_response();
    }
    let cookie = format!(
        "tailclip_token={}; Path=/; HttpOnly; SameSite=Strict; Max-Age=31536000",
        urlencoding::encode(&state.token)
    );
    (
        StatusCode::OK,
        [(header::SET_COOKIE, cookie)],
        Json(json!({ "ok": true })),
    )
        .into_response()
}

async fn handle_info(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let peers = {
        let g = state.inner.lock().unwrap();
        AppState::peers_locked(&g.peers)
    };
    Json(json!({
        "host": state.ts_ip,
        "port": state.port,
        "url": format!("http://{}:{}", state.ts_ip, state.port),
        "pair_url": format!("http://{}:{}/?token={}", state.ts_ip, state.port, urlencoding::encode(&state.token)),
        "hostname": hostname_str(),
        "peers": peers,
        "max_upload_mb": state.max_upload_bytes / (1024 * 1024),
    }))
    .into_response()
}

async fn handle_latest(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let latest = state.inner.lock().unwrap().items.first().cloned();
    Json(json!({ "item": latest })).into_response()
}

async fn handle_history(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let (items, peers) = {
        let g = state.inner.lock().unwrap();
        (g.items.clone(), AppState::peers_locked(&g.peers))
    };
    Json(json!({ "items": items, "peers": peers })).into_response()
}

struct PeerGuard {
    state: Arc<AppState>,
    sub_id: String,
}

impl Drop for PeerGuard {
    fn drop(&mut self) {
        let mut g = self.state.inner.lock().unwrap();
        if g.peers.remove(&self.sub_id).is_some() {
            let peers = AppState::peers_locked(&g.peers);
            self.state.broadcast("peers", &peers);
        }
    }
}

async fn handle_events(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let device: String = qs
        .get("device")
        .cloned()
        .or_else(|| {
            headers
                .get("x-tailclip-device")
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string())
        })
        .unwrap_or_else(|| "Web".into())
        .chars()
        .take(64)
        .collect();
    let platform: String = qs
        .get("platform")
        .cloned()
        .or_else(|| {
            headers
                .get("x-tailclip-platform")
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string())
        })
        .unwrap_or_else(|| "web".into())
        .chars()
        .take(32)
        .collect();

    let sub_id = Uuid::new_v4().simple().to_string()[..12].to_string();
    let rx = state.tx.subscribe();
    let init_payload = {
        let mut g = state.inner.lock().unwrap();
        g.peers.insert(
            sub_id.clone(),
            PeerInfo {
                device,
                platform,
                connected_at: Utc::now().timestamp(),
            },
        );
        let peers = AppState::peers_locked(&g.peers);
        state.broadcast("peers", &peers);
        json!({ "latest": g.items.first(), "peers": peers }).to_string()
    };

    let guard = PeerGuard {
        state: Arc::clone(&state),
        sub_id,
    };

    let hello = futures_util::stream::once(async move {
        Ok::<Event, Infallible>(Event::default().event("hello").data(init_payload))
    });

    let updates = BroadcastStream::new(rx).filter_map(move |res| {
        let _keep_guard = &guard;
        async move {
            match res {
                Ok(msg) => Some(Ok::<Event, Infallible>(
                    Event::default().event(msg.event).data(msg.data),
                )),
                Err(_) => None,
            }
        }
    });

    let stream = hello.chain(updates);
    let mut resp = Sse::new(stream)
        .keep_alive(KeepAlive::new().interval(Duration::from_secs(20)).text("keepalive"))
        .into_response();
    resp.headers_mut()
        .insert("x-accel-buffering", HeaderValue::from_static("no"));
    resp
}

async fn handle_get_file(
    State(state): State<Arc<AppState>>,
    AxumPath(item_id): AxumPath<String>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let item = {
        let g = state.inner.lock().unwrap();
        g.items.iter().find(|it| it.id == item_id).cloned()
    };
    let Some(item) = item else {
        return (StatusCode::NOT_FOUND, Json(json!({ "error": "File not found" }))).into_response();
    };
    let Some(fid) = item.file_id else {
        return (StatusCode::NOT_FOUND, Json(json!({ "error": "File not found" }))).into_response();
    };
    let fpath = state.files_dir.join(&fid);
    let Ok(file) = tokio::fs::File::open(&fpath).await else {
        return (StatusCode::NOT_FOUND, Json(json!({ "error": "File missing on disk" })))
            .into_response();
    };
    let size = file.metadata().await.map(|m| m.len()).unwrap_or(0);
    let mime = item
        .mime
        .unwrap_or_else(|| "application/octet-stream".into());
    let fname = safe_filename(item.filename.as_deref().unwrap_or("file.bin"));
    // The uploader picks `mime`. Serving e.g. text/html inline on the hub's
    // origin would run script with the hub cookie (stored XSS), so only
    // raster images may be shown inline; everything else downloads.
    let inline_ok = mime.starts_with("image/") && !mime.contains("svg");
    let disp = if inline_ok && qs.get("inline").map(|s| s.as_str()) == Some("1") {
        "inline"
    } else {
        "attachment"
    };
    let mime = if inline_ok { mime } else { "application/octet-stream".to_string() };

    let stream = ReaderStream::with_capacity(file, 256 * 1024);
    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, mime)
        .header(header::CONTENT_LENGTH, size.to_string())
        .header(
            header::CONTENT_DISPOSITION,
            format!("{}; filename=\"{}\"", disp, fname),
        )
        .header(header::CACHE_CONTROL, "private, max-age=3600")
        .header(header::X_CONTENT_TYPE_OPTIONS, "nosniff")
        .header(header::CONTENT_SECURITY_POLICY, "sandbox; default-src 'none'")
        .body(Body::from_stream(stream))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

async fn handle_install_script(
    State(state): State<Arc<AppState>>,
    AxumPath(name): AxumPath<String>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let clients_dir = app_dir().join("clients");
    let (fname, ctype, substitute) = match name.as_str() {
        "macos.sh" => ("install_macos.sh", "text/plain; charset=utf-8", true),
        "macos_agent.py" => ("macos_agent.py", "text/x-python; charset=utf-8", false),
        "windows.ps1" => ("install_windows.ps1", "text/plain; charset=utf-8", true),
        "windows_agent.ps1" => ("windows_agent.ps1", "text/plain; charset=utf-8", false),
        "android-termux.sh" => ("android_termux.sh", "text/plain; charset=utf-8", true),
        _ => return (StatusCode::NOT_FOUND, Json(json!({ "error": "Not found" }))).into_response(),
    };
    let Ok(raw) = tokio::fs::read_to_string(clients_dir.join(fname)).await else {
        return (StatusCode::NOT_FOUND, Json(json!({ "error": "Script missing" }))).into_response();
    };
    let body = if substitute {
        raw.replace("__HUB_URL__", &base_url(&state, &headers))
            .replace("__TOKEN__", &state.token)
    } else {
        raw
    };
    ([(header::CONTENT_TYPE, ctype)], body).into_response()
}

async fn handle_clear(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    state.clear();
    Json(json!({ "ok": true })).into_response()
}

async fn handle_delete_item(
    State(state): State<Arc<AppState>>,
    AxumPath(item_id): AxumPath<String>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }
    let ok = state.delete_item(&item_id);
    (
        if ok { StatusCode::OK } else { StatusCode::NOT_FOUND },
        Json(json!({ "ok": ok })),
    )
        .into_response()
}

async fn handle_post_clip(
    State(state): State<Arc<AppState>>,
    headers: HeaderMap,
    Query(qs): Query<HashMap<String, String>>,
    body: Body,
) -> Response {
    if !is_authed(&state, &headers, &qs) {
        return unauthorized();
    }

    let ctype = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("application/octet-stream")
        .split(';')
        .next()
        .unwrap_or("application/octet-stream")
        .trim()
        .to_lowercase();

    let mut origin: String = headers
        .get("x-tailclip-device")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string())
        .or_else(|| qs.get("device").cloned())
        .unwrap_or_else(|| "Unknown".into())
        .chars()
        .take(64)
        .collect();

    let mut platform: String = headers
        .get("x-tailclip-platform")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string())
        .or_else(|| qs.get("platform").cloned())
        .unwrap_or_else(|| "unknown".into())
        .chars()
        .take(32)
        .collect();

    let now_iso = Utc::now().to_rfc3339();
    let item_id = Uuid::new_v4().simple().to_string()[..12].to_string();

    if ctype == "application/json" {
        let Ok(bytes) = axum::body::to_bytes(body, 16 * 1024 * 1024).await else {
            return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Failed reading body" })))
                .into_response();
        };
        let Ok(payload) = serde_json::from_slice::<Value>(&bytes) else {
            return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Invalid JSON" })))
                .into_response();
        };
        let text = payload
            .get("text")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        if text.is_empty() {
            return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Empty text" })))
                .into_response();
        }
        if let Some(d) = payload.get("device").and_then(|v| v.as_str()) {
            if !d.is_empty() {
                origin = d.chars().take(64).collect();
            }
        }
        if let Some(p) = payload.get("platform").and_then(|v| v.as_str()) {
            if !p.is_empty() {
                platform = p.chars().take(32).collect();
            }
        }
        let digest = hex::encode(Sha256::digest(text.as_bytes()));
        let preview: String = text.chars().take(280).collect();
        let size = text.len() as u64;
        let item = ClipItem {
            id: item_id,
            kind: "text".into(),
            text: Some(text),
            preview: Some(preview),
            filename: None,
            file_id: None,
            mime: None,
            size,
            sha256: digest,
            device: origin,
            platform,
            created_at: now_iso,
        };
        let (saved, is_new) = state.add_item(item);
        return Json(json!({ "ok": true, "duplicate": !is_new, "item": saved })).into_response();
    }

    // Stream binary upload directly to disk with incremental SHA-256
    let raw_fname = headers
        .get("x-tailclip-filename")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string())
        .or_else(|| qs.get("filename").cloned())
        .unwrap_or_default();
    let decoded_fname = urlencoding::decode(&raw_fname)
        .map(|s| s.into_owned())
        .unwrap_or(raw_fname);

    let fname = if decoded_fname.is_empty() {
        let ext = mime_guess::get_mime_extensions_str(&ctype)
            .and_then(|exts| exts.first().copied())
            .unwrap_or("bin");
        safe_filename(&format!("clip-{}.{}", item_id, ext))
    } else {
        safe_filename(&decoded_fname)
    };

    let mut kind = headers
        .get("x-tailclip-kind")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_lowercase())
        .or_else(|| qs.get("kind").map(|s| s.to_lowercase()))
        .unwrap_or_default();
    if kind.is_empty() {
        kind = if ctype.starts_with("image/") {
            "image".into()
        } else {
            "file".into()
        };
    }

    let file_id = format!("{}-{}", item_id, fname);
    let partial = state.files_dir.join(format!(".partial-{}", item_id));
    let Ok(mut out) = tokio::fs::File::create(&partial).await else {
        return (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "error": "Cannot create file" })),
        )
            .into_response();
    };

    let mut hasher = Sha256::new();
    let mut total: usize = 0;
    let mut stream = body.into_data_stream();
    while let Some(chunk) = stream.next().await {
        match chunk {
            Ok(data) => {
                total += data.len();
                if total > state.max_upload_bytes {
                    drop(out);
                    let _ = tokio::fs::remove_file(&partial).await;
                    return (
                        StatusCode::PAYLOAD_TOO_LARGE,
                        Json(json!({ "error": "Payload exceeds limit" })),
                    )
                        .into_response();
                }
                hasher.update(&data);
                if out.write_all(&data).await.is_err() {
                    drop(out);
                    let _ = tokio::fs::remove_file(&partial).await;
                    return (
                        StatusCode::INTERNAL_SERVER_ERROR,
                        Json(json!({ "error": "Write failed" })),
                    )
                        .into_response();
                }
            }
            Err(_) => {
                drop(out);
                let _ = tokio::fs::remove_file(&partial).await;
                return (
                    StatusCode::BAD_REQUEST,
                    Json(json!({ "error": "Stream interrupted" })),
                )
                    .into_response();
            }
        }
    }
    if total == 0 {
        drop(out);
        let _ = tokio::fs::remove_file(&partial).await;
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "Empty body" }))).into_response();
    }
    let _ = out.flush().await;
    drop(out);

    let mime = if ctype != "application/octet-stream" {
        ctype
    } else {
        mime_guess::from_path(&fname)
            .first_or_octet_stream()
            .essence_str()
            .to_string()
    };

    let item = ClipItem {
        id: item_id,
        kind,
        text: None,
        preview: None,
        filename: Some(fname),
        file_id: Some(file_id),
        mime: Some(mime),
        size: total as u64,
        sha256: hex::encode(hasher.finalize()),
        device: origin,
        platform,
        created_at: now_iso,
    };
    let (saved, is_new) = state.add_item_with_file(item, Some(partial));
    Json(json!({ "ok": true, "duplicate": !is_new, "item": saved })).into_response()
}

// ============================================================================
// Built-in Linux Wayland Clipboard Sync Agent (Zero-overhead in-process!)
// ============================================================================
struct AgentSyncState {
    last_sha: String,
    suppress_until: Instant,
    active_copy: Option<std::process::Child>,
}

/// What a command prints if it succeeds in time. After that it is killed.
fn output_within(command: &mut Command, limit: Duration) -> Option<Vec<u8>> {
    let mut child = command.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    let mut stdout = child.stdout.take()?;
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut out = Vec::new();
        let read = stdout.read_to_end(&mut out);
        let _ = tx.send(read.map(|_| out));
    });
    let Ok(Ok(out)) = rx.recv_timeout(limit) else {
        let _ = child.kill();
        let _ = child.wait();
        return None;
    };
    child.wait().ok()?.success().then_some(out)
}

/// Save a received file whole or not at all, and never over another one: "name 2.png" then.
fn save_received(dir: &Path, name: &str, data: &[u8]) -> std::io::Result<PathBuf> {
    fs::create_dir_all(dir)?;
    let part = dir.join(format!(".{}.part", Uuid::new_v4().simple()));
    let saved = fs::write(&part, data).and_then(|()| {
        let (stem, ext) = match name.rfind('.') {
            Some(dot) if dot > 0 => name.split_at(dot),
            _ => (name, ""),
        };
        for n in 1..10_000 {
            let dest = dir.join(if n == 1 { name.to_string() } else { format!("{stem} {n}{ext}") });
            // Unlike a rename, a link fails when the name is taken.
            match fs::hard_link(&part, &dest) {
                Ok(()) => return Ok(dest),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                    if fs::read(&dest).is_ok_and(|old| old == data) {
                        return Ok(dest); // the same file, received again
                    }
                }
                // A disk without links, such as a USB stick.
                Err(_) if !dest.exists() => return fs::rename(&part, &dest).map(|()| dest),
                Err(e) => return Err(e),
            }
        }
        Err(std::io::Error::other("no free name"))
    });
    let _ = fs::remove_file(&part);
    saved
}

fn wl_list_types(wl_paste: &str) -> Vec<String> {
    output_within(Command::new(wl_paste).arg("--list-types"), Duration::from_secs(3))
        .map(|out| {
            String::from_utf8_lossy(&out)
                .lines()
                .map(|l| l.trim().to_string())
                .filter(|l| !l.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

fn wl_get(wl_paste: &str, mime: &str) -> Option<Vec<u8>> {
    // Large pictures and slow apps take a while; one that hangs must not stop the clipboard for good.
    output_within(Command::new(wl_paste).args(["--no-newline", "--type", mime]), Duration::from_secs(20))
        .filter(|out| !out.is_empty())
}

fn wl_set(sync: &Mutex<AgentSyncState>, wl_copy: &str, mime: &str, data: &[u8]) {
    let mut g = sync.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(ref mut prev) = g.active_copy.take() {
        let _ = prev.kill();
        let _ = prev.wait();
    }
    if let Ok(mut child) = Command::new(wl_copy)
        .args(["--type", mime])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        if let Some(mut stdin) = child.stdin.take() {
            let _ = stdin.write_all(data);
        }
        // Reap wl-copy wrapper immediately in background (wl-copy forks itself; prevents <defunct> zombie!)
        std::thread::spawn(move || {
            let _ = child.wait();
        });
    }
}

fn send_notify(notify_bin: &str, title: &str, body: &str) {
    if Path::new(notify_bin).exists() {
        if let Ok(mut child) = Command::new(notify_bin)
            .args(["-a", "TailClip", "-t", "3500", title, body])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            std::thread::spawn(move || {
                let _ = child.wait();
            });
        }
    }
}

/// Waits for the next `clip` event. If this receiver fell behind and the channel
/// dropped messages (`Lagged`), it resumes from the hub's current head item instead
/// of giving up, so a burst of events can never end the subscriber loop.
/// Returns `None` only when the channel is closed.
async fn next_clip(
    rx: &mut broadcast::Receiver<SseBroadcast>,
    head: &impl Fn() -> Option<ClipItem>,
) -> Option<ClipItem> {
    loop {
        match rx.recv().await {
            Ok(msg) => {
                if msg.event != "clip" {
                    continue;
                }
                if let Ok(item) = serde_json::from_str::<ClipItem>(&msg.data) {
                    return Some(item);
                }
            }
            Err(broadcast::error::RecvError::Lagged(skipped)) => {
                eprintln!("[TailClip-RS] Agent lagged, skipped {skipped} events; resyncing to latest");
                if let Some(item) = head() {
                    return Some(item);
                }
            }
            Err(broadcast::error::RecvError::Closed) => return None,
        }
    }
}

/// Writes a remote item to the local Wayland clipboard (and ~/Downloads/TailClip for files).
/// Blocking: call from `spawn_blocking`.
fn apply_remote_item(
    state: &AppState,
    sync: &Mutex<AgentSyncState>,
    wl_copy: &str,
    notify_bin: &str,
    dl_dir: &Path,
    item: ClipItem,
) {
    {
        let mut g = sync.lock().unwrap();
        if !item.sha256.is_empty() && g.last_sha == item.sha256 {
            return;
        }
        g.last_sha = item.sha256.clone();
        g.suppress_until = Instant::now() + Duration::from_millis(1800);
    }
    if item.kind == "text" {
        if let Some(txt) = item.text {
            wl_set(sync, wl_copy, "text/plain;charset=utf-8", txt.as_bytes());
        }
        return;
    }
    let Some(fid) = item.file_id else {
        return;
    };
    let Ok(data) = fs::read(state.files_dir.join(&fid)) else {
        return;
    };
    let fname = item
        .filename
        .unwrap_or_else(|| format!("clip-{}.bin", item.id));
    let fname = safe_filename(&fname);
    let saved = save_received(dl_dir, &fname, &data);
    if let Err(e) = &saved {
        eprintln!("tailclip: cannot save {fname} in {}: {e}", dl_dir.display());
        send_notify(notify_bin, "TailClip · Not Saved", &format!("{fname} from {}: {e}", item.device));
    }
    {
        let mut g = sync.lock().unwrap();
        g.suppress_until = Instant::now() + Duration::from_millis(2000);
    }
    let is_png = item.kind == "image"
        && (item.mime.as_deref() == Some("image/png") || fname.to_lowercase().ends_with(".png"));
    if is_png {
        wl_set(sync, wl_copy, "image/png", &data);
        send_notify(
            notify_bin,
            "TailClip · Image Ready",
            &format!("From {} — press Cmd+V to paste ({})", item.device, fname),
        );
    } else {
        let Ok(dest) = saved else {
            return;
        };
        let fname = dest.file_name().unwrap_or_default().to_string_lossy();
        let uri = format!(
            "file://{}\r\n",
            urlencoding::encode(&dest.to_string_lossy()).replace("%2F", "/")
        );
        wl_set(sync, wl_copy, "text/uri-list", uri.as_bytes());
        send_notify(
            notify_bin,
            "TailClip · File Ready",
            &format!("{} from {} — press Cmd+V or check ~/Downloads/TailClip", fname, item.device),
        );
    }
}

fn start_embedded_agent(state: Arc<AppState>) {
    let device = env::var("TAILCLIP_DEVICE").unwrap_or_else(|_| hostname_str());
    let wl_paste = env::var("TAILCLIP_WL_PASTE").unwrap_or_else(|_| which_or("wl-paste", WL_PASTE_FALLBACK));
    let wl_copy = env::var("TAILCLIP_WL_COPY").unwrap_or_else(|_| which_or("wl-copy", WL_COPY_FALLBACK));
    let notify_bin =
        env::var("TAILCLIP_NOTIFY_SEND").unwrap_or_else(|_| which_or("notify-send", NOTIFY_FALLBACK));
    let dl_dir = downloads_dir();
    let _ = fs::create_dir_all(&dl_dir);

    let sync_state = Arc::new(Mutex::new(AgentSyncState {
        last_sha: String::new(),
        suppress_until: Instant::now(),
        active_copy: None,
    }));

    // Register local host in peers map
    {
        let mut g = state.inner.lock().unwrap();
        g.peers.insert(
            "local-linux".into(),
            PeerInfo {
                device: device.clone(),
                platform: "linux".into(),
                connected_at: Utc::now().timestamp(),
            },
        );
    }

    // 1. Remote -> Local clipboard task (subscribes directly to in-process broadcast channel!)
    let st_rx = Arc::clone(&state);
    let sync_rx = Arc::clone(&sync_state);
    let dev_rx = device.clone();
    let wl_copy_rx = wl_copy.clone();
    let notify_rx = notify_bin.clone();
    let dl_rx = dl_dir.clone();
    tokio::spawn(async move {
        let mut rx = st_rx.tx.subscribe();
        let head_state = Arc::clone(&st_rx);
        let head = move || head_state.inner.lock().unwrap().items.first().cloned();
        // Only returns None once the hub's broadcast channel is closed (shutdown).
        while let Some(item) = next_clip(&mut rx, &head).await {
            if item.device == dev_rx {
                continue;
            }
            let st = Arc::clone(&st_rx);
            let sync = Arc::clone(&sync_rx);
            let wl_copy = wl_copy_rx.clone();
            let notify = notify_rx.clone();
            let dl = dl_rx.clone();
            // Disk I/O and wl-copy writes block, so keep them off the async workers.
            let _ = tokio::task::spawn_blocking(move || {
                apply_remote_item(&st, &sync, &wl_copy, &notify, &dl, item);
            })
            .await;
        }
    });

    // 2. Local Wayland clipboard -> Hub task (event-driven `wl-paste --watch`, 0% idle CPU)
    tokio::spawn(async move {
        let max_auto: u64 = 150 * 1024 * 1024;
        loop {
            // Wait until Wayland display is active
            if env::var("WAYLAND_DISPLAY").unwrap_or_default().is_empty() {
                // Auto-discover wayland-1 in XDG_RUNTIME_DIR if started by systemd before compositor
                let rt = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/run/user/1000".into());
                if let Ok(rd) = fs::read_dir(&rt) {
                    for e in rd.flatten() {
                        let nm = e.file_name().to_string_lossy().into_owned();
                        if nm.starts_with("wayland-") && !nm.ends_with(".lock") {
                            env::set_var("WAYLAND_DISPLAY", nm);
                            break;
                        }
                    }
                }
            }

            let mut cmd = tokio::process::Command::new(&wl_paste);
            cmd.args(["--watch", "echo", "CHANGED"])
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .kill_on_drop(true);
            unsafe {
                cmd.pre_exec(|| {
                    libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM);
                    Ok(())
                });
            }
            let child = cmd.spawn();

            if let Ok(mut proc) = child {
                if let Some(stdout) = proc.stdout.take() {
                    let mut lines = BufReader::new(stdout).lines();
                    while let Ok(Some(_)) = lines.next_line().await {
                        let suppressed = {
                            let g = sync_state.lock().unwrap();
                            Instant::now() < g.suppress_until
                        };
                        if suppressed {
                            continue;
                        }
                        let st_c = Arc::clone(&state);
                        let sync_c = Arc::clone(&sync_state);
                        let wlp = wl_paste.clone();
                        let dev = device.clone();
                        let _ = tokio::task::spawn_blocking(move || {
                            ingest_local_clipboard(&st_c, &sync_c, &wlp, &dev, max_auto);
                        })
                        .await;
                    }
                }
                let _ = proc.wait().await;
            }
            tokio::time::sleep(Duration::from_secs(2)).await;
        }
    });
}

fn ingest_local_clipboard(
    state: &AppState,
    sync: &Mutex<AgentSyncState>,
    wl_paste: &str,
    device: &str,
    max_auto: u64,
) {
    let types = wl_list_types(wl_paste);
    if types.is_empty() {
        return;
    }
    // Password managers (KeePassXC, Bitwarden, 1Password, tinycast's generator)
    // mark secrets with this hint; never store or sync them.
    if types.iter().any(|t| t == "x-kde-passwordManagerHint") {
        return;
    }

    // 1. Copied file(s) (text/uri-list)
    if types.iter().any(|t| t == "text/uri-list") {
        if let Some(raw) = wl_get(wl_paste, "text/uri-list") {
            let text = String::from_utf8_lossy(&raw);
            for line in text
                .lines()
                .map(|l| l.trim())
                .filter(|l| !l.is_empty() && !l.starts_with('#'))
                .take(5)
            {
                if let Some(rest) = line.strip_prefix("file://") {
                    let path_str = urlencoding::decode(rest)
                        .map(|s| s.into_owned())
                        .unwrap_or_else(|_| rest.to_string());
                    let p = Path::new(&path_str);
                    if let Ok(meta) = fs::metadata(p) {
                        if meta.is_file() && meta.len() > 0 && meta.len() <= max_auto {
                            if let Ok(mut f) = fs::File::open(p) {
                                let mut hasher = Sha256::new();
                                let mut buf = [0u8; 65536];
                                while let Ok(n) = f.read(&mut buf) {
                                    if n == 0 {
                                        break;
                                    }
                                    hasher.update(&buf[..n]);
                                }
                                let sha = hex::encode(hasher.finalize());
                                {
                                    let mut g = sync.lock().unwrap();
                                    if g.last_sha == sha {
                                        continue;
                                    }
                                    g.last_sha = sha.clone();
                                }
                                let fname = safe_filename(
                                    p.file_name().and_then(|n| n.to_str()).unwrap_or("file.bin"),
                                );
                                let item_id = Uuid::new_v4().simple().to_string()[..12].to_string();
                                let file_id = format!("{}-{}", item_id, fname);
                                let partial = state.files_dir.join(format!(".partial-{}", item_id));
                                if fs::copy(p, &partial).is_ok() {
                                    let mime = mime_guess::from_path(&fname)
                                        .first_or_octet_stream()
                                        .essence_str()
                                        .to_string();
                                    let kind = if mime.starts_with("image/") {
                                        "image"
                                    } else {
                                        "file"
                                    };
                                    state.add_item_with_file(
                                        ClipItem {
                                            id: item_id,
                                            kind: kind.into(),
                                            text: None,
                                            preview: None,
                                            filename: Some(fname),
                                            file_id: Some(file_id),
                                            mime: Some(mime),
                                            size: meta.len(),
                                            sha256: sha,
                                            device: device.into(),
                                            platform: "linux".into(),
                                            created_at: Utc::now().to_rfc3339(),
                                        },
                                        Some(partial),
                                    );
                                }
                            }
                        }
                    }
                }
            }
            return;
        }
    }

    // 2. Copied PNG screenshot/image
    if types.iter().any(|t| t == "image/png") {
        if let Some(raw) = wl_get(wl_paste, "image/png") {
            if (raw.len() as u64) <= max_auto {
                let sha = hex::encode(Sha256::digest(&raw));
                {
                    let mut g = sync.lock().unwrap();
                    if g.last_sha == sha {
                        return;
                    }
                    g.last_sha = sha.clone();
                }
                let item_id = Uuid::new_v4().simple().to_string()[..12].to_string();
                let file_id = format!("{}-screenshot.png", item_id);
                let partial = state.files_dir.join(format!(".partial-{}", item_id));
                if fs::write(&partial, &raw).is_ok() {
                    state.add_item_with_file(
                        ClipItem {
                            id: item_id,
                            kind: "image".into(),
                            text: None,
                            preview: None,
                            filename: Some("screenshot.png".into()),
                            file_id: Some(file_id),
                            mime: Some("image/png".into()),
                            size: raw.len() as u64,
                            sha256: sha,
                            device: device.into(),
                            platform: "linux".into(),
                            created_at: Utc::now().to_rfc3339(),
                        },
                        Some(partial),
                    );
                }
            }
            return;
        }
    }

    // 3. Plain text
    for mime in ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING"] {
        if types.iter().any(|t| t == mime) {
            if let Some(raw) = wl_get(wl_paste, mime) {
                let text = String::from_utf8_lossy(&raw).into_owned();
                if text.is_empty() {
                    return;
                }
                let sha = hex::encode(Sha256::digest(text.as_bytes()));
                {
                    let mut g = sync.lock().unwrap();
                    if g.last_sha == sha {
                        return;
                    }
                    g.last_sha = sha.clone();
                }
                let item_id = Uuid::new_v4().simple().to_string()[..12].to_string();
                let preview: String = text.chars().take(280).collect();
                let size = text.len() as u64;
                state.add_item(ClipItem {
                    id: item_id,
                    kind: "text".into(),
                    text: Some(text),
                    preview: Some(preview),
                    filename: None,
                    file_id: None,
                    mime: None,
                    size,
                    sha256: sha,
                    device: device.into(),
                    platform: "linux".into(),
                    created_at: Utc::now().to_rfc3339(),
                });
            }
            return;
        }
    }
}

fn acquire_lock(path: &Path) -> Option<fs::File> {
    let f = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(path)
        .ok()?;
    let rc = unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if rc == 0 {
        Some(f)
    } else {
        None
    }
}

fn close_inherited_fds() {
    unsafe {
        libc::syscall(libc::SYS_close_range, 3u32, u32::MAX, 0u32);
    }
}

fn main() {
    // Close any inherited non-stdio FDs BEFORE constructing Tokio's epoll/waker FDs!
    close_inherited_fds();
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("Failed to build Tokio runtime");
    rt.block_on(async_main());
}

async fn async_main() {
    let rt_dir = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    let _lock = match acquire_lock(&PathBuf::from(rt_dir).join("tailclip-rs.lock")) {
        Some(f) => f,
        None => {
            eprintln!("[TailClip-RS] Already running.");
            return;
        }
    };

    let port: u16 = env::var("TAILCLIP_PORT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(8787);
    let token = ensure_token();
    let ts_ip = detect_tailscale_ip();
    let state = AppState::new(token.clone(), ts_ip.clone(), port);

    // Embedded Wayland clipboard sync agent (eliminates separate linux_agent.py process!)
    if env::var("TAILCLIP_NO_AGENT").unwrap_or_default() != "1" {
        start_embedded_agent(Arc::clone(&state));
    }

    let app = Router::new()
        .route("/", get(handle_index))
        .route("/index.html", get(handle_index))
        .route("/manifest.json", get(handle_manifest))
        .route("/api/health", get(handle_health))
        .route("/api/login", post(handle_login))
        .route("/api/info", get(handle_info))
        .route("/api/latest", get(handle_latest))
        .route("/api/history", get(handle_history))
        .route("/api/events", get(handle_events))
        .route("/api/files/{id}", get(handle_get_file))
        .route("/api/clear", post(handle_clear))
        .route("/api/clip", post(handle_post_clip))
        .route("/api/items/{id}", delete(handle_delete_item))
        .route("/install/{name}", get(handle_install_script))
        .with_state(Arc::clone(&state));

    println!(
        "[TailClip-RS] Unified Hub + Wayland Agent on http://{}:{} (and 127.0.0.1:{})",
        ts_ip, port, port
    );
    // The pairing URL contains the token; `tailclip pair` prints it on demand.
    // Never write it to stdout, which systemd keeps in the journal.
    let _ = &token;

    let hosts: Vec<String> = if ts_ip == "127.0.0.1" {
        vec!["127.0.0.1".into()]
    } else {
        vec![ts_ip, "127.0.0.1".into()]
    };

    let mut handles = Vec::new();
    for host in hosts {
        let addr: SocketAddr = format!("{}:{}", host, port).parse().unwrap();
        match TcpListener::bind(addr).await {
            Ok(listener) => {
                let router = app.clone();
                handles.push(tokio::spawn(async move {
                    let _ = axum::serve(listener, router).await;
                }));
            }
            Err(e) => eprintln!("[TailClip-RS] Failed to bind {}: {}", addr, e),
        }
    }

    let mut sigterm = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()).ok();
    tokio::select! {
        _ = tokio::signal::ctrl_c() => {},
        _ = async {
            if let Some(ref mut s) = sigterm {
                s.recv().await;
            } else {
                std::future::pending::<()>().await;
            }
        } => {},
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_safe_filename_sanitizes_traversal() {
        assert_eq!(safe_filename("../../etc/passwd"), "passwd");
        assert_eq!(safe_filename("hello world (1).png"), "hello world (1).png");
        assert_eq!(safe_filename("..."), "file.bin");
        assert_eq!(safe_filename(""), "file.bin");
    }

    fn clip(id: &str) -> ClipItem {
        ClipItem {
            id: id.into(),
            kind: "text".into(),
            text: Some(id.into()),
            preview: None,
            filename: None,
            file_id: None,
            mime: None,
            size: 0,
            sha256: id.into(),
            device: "peer".into(),
            platform: "test".into(),
            created_at: String::new(),
        }
    }

    fn send(tx: &broadcast::Sender<SseBroadcast>, event: &str, item: &ClipItem) {
        tx.send(SseBroadcast {
            event: event.into(),
            data: serde_json::to_string(item).unwrap(),
        })
        .unwrap();
    }

    fn block_on<F: std::future::Future>(f: F) -> F::Output {
        tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(f)
    }

    #[test]
    fn test_next_clip_survives_lag_and_resyncs_to_head() {
        block_on(async {
            let (tx, mut rx) = broadcast::channel(64);
            for i in 0..200 {
                send(&tx, "clip", &clip(&format!("old-{i}")));
            }
            send(&tx, "peers", &clip("ignored"));
            send(&tx, "clip", &clip("after"));
            let head = || Some(clip("head"));
            // Overflowed receiver must resync to the hub's head, not stop.
            assert_eq!(next_clip(&mut rx, &head).await.unwrap().id, "head");
            // ...and the same receiver keeps delivering the retained backlog,
            // skipping non-clip events, up to the newest message.
            let mut reached_newest = false;
            for _ in 0..64 {
                let id = next_clip(&mut rx, &head).await.unwrap().id;
                assert_ne!(id, "ignored");
                if id == "after" {
                    reached_newest = true;
                    break;
                }
            }
            assert!(reached_newest);
        });
    }

    #[test]
    fn test_next_clip_ends_only_when_channel_closed() {
        block_on(async {
            let (tx, mut rx) = broadcast::channel::<SseBroadcast>(4);
            drop(tx);
            assert!(next_clip(&mut rx, &|| Some(clip("head"))).await.is_none());
        });
    }

    #[test]
    fn received_files_never_replace_each_other() {
        let dir = std::env::temp_dir().join(format!("tailclip-test-{}", Uuid::new_v4().simple()));
        let save = |data: &[u8]| save_received(&dir, "screenshot.png", data).unwrap();
        let (one, two) = (save(b"one"), save(b"two"));
        assert_eq!(two, dir.join("screenshot 2.png"));
        assert_eq!((fs::read(&one).unwrap(), fs::read(&two).unwrap()), (b"one".to_vec(), b"two".to_vec()));
        // The same picture again is the same file, and nothing half-written stays.
        assert_eq!(save(b"two"), two);
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 2);
        assert_eq!(save_received(&dir, "README", b"a").and(save_received(&dir, "README", b"b")).unwrap(), dir.join("README 2"));
        assert!(save_received(&one, "x", b"x").is_err());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_command_that_hangs_is_given_up() {
        let started = Instant::now();
        assert!(output_within(Command::new("sleep").arg("30"), Duration::from_millis(200)).is_none());
        assert!(started.elapsed() < Duration::from_secs(5));
        assert_eq!(output_within(Command::new("echo").arg("hi"), Duration::from_secs(5)).unwrap(), b"hi\n");
        assert!(output_within(&mut Command::new("false"), Duration::from_secs(5)).is_none());
    }

    #[test]
    fn test_constant_time_eq() {
        assert!(ct_eq("secret-token-1234", "secret-token-1234"));
        assert!(!ct_eq("secret-token-1234", "secret-token-1235"));
        assert!(!ct_eq("short", "longer"));
    }
}
