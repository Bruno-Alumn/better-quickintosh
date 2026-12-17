//! quickintosh-idled — idle dim / lock / sleep watcher for the Quickintosh session.
//!
//! Registers ext-idle-notify-v1 timeouts with the compositor and runs the idle
//! action script (`battery-idle-action.sh`) when the user goes idle or comes
//! back. It used to live inside the snap overlay, where a crash of the overlay
//! silently disabled auto-lock; here it is a small process supervised by
//! systemd (`quickintosh-idled.service`).
//!
//! Environment:
//!   QI_IDLE_TIMEOUTS  stage=seconds list, default "dim=180,lock=300,sleep=900"
//!   QI_IDLE_ACTION    action script, default
//!                     $HOME/.config/quickintosh/hypr/battery-idle-action.sh
//!
//! The script receives: dim / undim, lock / wake, sleep.
//! Exit codes: 0 when the compositor went away (session ended), 1 on any other
//! failure so systemd restarts it.

use std::env;
use std::fs::{self, OpenOptions};
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};
use std::process::{exit, Command, Stdio};
use std::thread;

use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, QueueHandle};
use wayland_protocols::ext::idle_notify::v1::client::{
    ext_idle_notification_v1, ext_idle_notifier_v1,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Stage {
    Dim,
    Lock,
    Sleep,
}

impl Stage {
    fn parse(s: &str) -> Option<Self> {
        match s.trim() {
            "dim" => Some(Stage::Dim),
            "lock" => Some(Stage::Lock),
            "sleep" => Some(Stage::Sleep),
            _ => None,
        }
    }
    fn on_idle(self) -> &'static str {
        match self {
            Stage::Dim => "dim",
            Stage::Lock => "lock",
            Stage::Sleep => "sleep",
        }
    }
    fn on_resume(self) -> Option<&'static str> {
        match self {
            Stage::Dim => Some("undim"),
            Stage::Lock => Some("wake"),
            Stage::Sleep => None,
        }
    }
}

fn parse_timeouts(spec: &str) -> Vec<(Stage, u32)> {
    let mut out = Vec::new();
    for part in spec.split(',') {
        let Some((name, secs)) = part.split_once('=') else { continue };
        let (Some(stage), Ok(secs)) = (Stage::parse(name), secs.trim().parse::<u32>()) else {
            eprintln!("quickintosh-idled: ignoring bad timeout {part:?}");
            continue;
        };
        if secs == 0 || out.iter().any(|(s, _)| *s == stage) {
            continue;
        }
        out.push((stage, secs));
    }
    out
}

struct App {
    seat: Option<wl_seat::WlSeat>,
    notifier: Option<ext_idle_notifier_v1::ExtIdleNotifierV1>,
    action: PathBuf,
}

fn run_action(script: &Path, arg: &str) {
    eprintln!("quickintosh-idled: {arg}");
    match Command::new(script)
        .arg(arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
    {
        Ok(mut child) => {
            thread::spawn(move || {
                let _ = child.wait();
            });
        }
        Err(e) => eprintln!("quickintosh-idled: cannot run {}: {e}", script.display()),
    }
}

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
                "wl_seat" if state.seat.is_none() => {
                    state.seat = Some(reg.bind(name, version.min(7), qh, ()));
                }
                "ext_idle_notifier_v1" => {
                    state.notifier = Some(reg.bind(name, version.min(1), qh, ()));
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<ext_idle_notification_v1::ExtIdleNotificationV1, Stage> for App {
    fn event(
        state: &mut Self,
        _: &ext_idle_notification_v1::ExtIdleNotificationV1,
        event: ext_idle_notification_v1::Event,
        stage: &Stage,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_idle_notification_v1::Event::Idled => run_action(&state.action, stage.on_idle()),
            ext_idle_notification_v1::Event::Resumed => {
                if let Some(arg) = stage.on_resume() {
                    run_action(&state.action, arg);
                }
            }
            _ => {}
        }
    }
}

wayland_client::delegate_noop!(App: ignore wl_seat::WlSeat);
wayland_client::delegate_noop!(App: ignore ext_idle_notifier_v1::ExtIdleNotifierV1);

fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })))
}

fn wayland_socket_exists() -> bool {
    let display = env::var("WAYLAND_DISPLAY").unwrap_or_else(|_| "wayland-0".into());
    let p = Path::new(&display);
    if p.is_absolute() {
        p.exists()
    } else {
        runtime_dir().join(p).exists()
    }
}

fn main() {
    if env::args().any(|a| a == "--help" || a == "-h") {
        println!("quickintosh-idled: idle dim/lock/sleep watcher. See source header for env vars.");
        return;
    }

    let lock_path = runtime_dir().join("quickintosh-idled.lock");
    let lock = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(&lock_path)
        .unwrap_or_else(|e| {
            eprintln!("quickintosh-idled: cannot open {}: {e}", lock_path.display());
            exit(1)
        });
    if unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        eprintln!("quickintosh-idled: already running");
        return;
    }

    let action = env::var_os("QI_IDLE_ACTION").map(PathBuf::from).unwrap_or_else(|| {
        let home = env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
        home.join(".config/quickintosh/hypr/battery-idle-action.sh")
    });
    if fs::metadata(&action).is_err() {
        eprintln!("quickintosh-idled: action script {} not found", action.display());
        exit(1);
    }
    let spec = env::var("QI_IDLE_TIMEOUTS").unwrap_or_else(|_| "dim=180,lock=300,sleep=900".into());
    let timeouts = parse_timeouts(&spec);
    if timeouts.is_empty() {
        eprintln!("quickintosh-idled: no valid timeouts in {spec:?}");
        exit(1);
    }

    let conn = match Connection::connect_to_env() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("quickintosh-idled: cannot connect to Wayland: {e}");
            exit(if wayland_socket_exists() { 1 } else { 0 });
        }
    };
    let mut queue = conn.new_event_queue::<App>();
    let qh = queue.handle();
    let mut app = App { seat: None, notifier: None, action };
    conn.display().get_registry(&qh, ());
    if let Err(e) = queue.roundtrip(&mut app) {
        eprintln!("quickintosh-idled: registry roundtrip failed: {e}");
        exit(1);
    }

    let (Some(notifier), Some(seat)) = (app.notifier.clone(), app.seat.clone()) else {
        eprintln!("quickintosh-idled: compositor lacks wl_seat or ext_idle_notifier_v1");
        exit(1);
    };
    let _notifications: Vec<_> = timeouts
        .iter()
        .map(|&(stage, secs)| notifier.get_idle_notification(secs.saturating_mul(1000), &seat, &qh, stage))
        .collect();
    eprintln!(
        "quickintosh-idled: watching {} with {}",
        timeouts
            .iter()
            .map(|(s, t)| format!("{}={t}s", s.on_idle()))
            .collect::<Vec<_>>()
            .join(", "),
        app.action.display()
    );

    loop {
        if let Err(e) = queue.blocking_dispatch(&mut app) {
            if wayland_socket_exists() {
                eprintln!("quickintosh-idled: Wayland error: {e}");
                exit(1);
            }
            eprintln!("quickintosh-idled: compositor gone, exiting");
            exit(0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_default_spec() {
        assert_eq!(
            parse_timeouts("dim=180,lock=300,sleep=900"),
            vec![(Stage::Dim, 180), (Stage::Lock, 300), (Stage::Sleep, 900)]
        );
    }

    #[test]
    fn skips_bad_zero_and_duplicate_entries() {
        assert_eq!(
            parse_timeouts("dim=x, lock=60 ,sleep=0,lock=5,bogus=3"),
            vec![(Stage::Lock, 60)]
        );
    }
}
