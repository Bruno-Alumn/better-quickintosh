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
//! The script receives: dim / undim, lock / wake, sleep. Calls never overlap, so
//! a quick "undim" cannot overtake the "dim" it is meant to undo.
//!
//! The script does nothing on external power or with Caffeine on. A stage that
//! fires in that state is armed again once it ends: unplugging an untouched
//! laptop still leads to dim, lock and sleep.
//!
//! A resume from suspend counts as activity: if nobody touches the laptop after
//! it woke up (lid, USB, RTC), it dims, locks and sleeps once more.
//!
//! Exit codes: 0 when the compositor went away (session ended) or on
//! SIGTERM/SIGINT, 1 on any other failure so systemd restarts it.

use std::env;
use std::fs::{self, OpenOptions};
use std::os::fd::{AsFd, AsRawFd, RawFd};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{exit, Command, Stdio};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::mpsc::{channel, RecvTimeoutError, Sender};
use std::thread;
use std::time::{Duration, Instant};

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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    /// Armed; the user is active.
    Waiting,
    /// The user is idle and the action ran.
    Active,
    /// The user is idle but the action was held back (AC power / Caffeine).
    Blocked,
}

impl Phase {
    fn idled(stage: Stage, blocked: bool) -> (Phase, Option<&'static str>) {
        if blocked {
            (Phase::Blocked, None)
        } else {
            (Phase::Active, Some(stage.on_idle()))
        }
    }

    /// Action that undoes this phase when the user returns (or we exit).
    fn undo(self, stage: Stage) -> Option<&'static str> {
        if self == Phase::Active { stage.on_resume() } else { None }
    }
}

struct Watch {
    stage: Stage,
    secs: u32,
    phase: Phase,
    /// `suspended_secs()` at the moment this stage went idle.
    idle_since: f64,
    note: Option<ext_idle_notification_v1::ExtIdleNotificationV1>,
}

struct App {
    seat: Option<wl_seat::WlSeat>,
    notifier: Option<ext_idle_notifier_v1::ExtIdleNotifierV1>,
    actions: Sender<&'static str>,
    watches: Vec<Watch>,
}

impl App {
    fn run(&self, arg: Option<&'static str>) {
        if let Some(arg) = arg {
            let _ = self.actions.send(arg);
        }
    }

    /// (Re)start the idle timer of every watch that has none.
    fn arm(&mut self, qh: &QueueHandle<Self>) {
        let (Some(notifier), Some(seat)) = (&self.notifier, &self.seat) else { return };
        for w in self.watches.iter_mut().filter(|w| w.note.is_none()) {
            w.phase = Phase::Waiting;
            w.note = Some(notifier.get_idle_notification(w.secs.saturating_mul(1000), seat, qh, w.stage));
        }
    }

    fn any_blocked(&self) -> bool {
        self.watches.iter().any(|w| w.phase == Phase::Blocked)
    }

    fn any_idle(&self) -> bool {
        self.watches.iter().any(|w| w.phase != Phase::Waiting)
    }

    /// The compositor reported stage `i` idle.
    fn on_idled(&mut self, i: usize, blocked: bool, suspended_now: f64) {
        let w = &mut self.watches[i];
        let (phase, action) = Phase::idled(w.stage, blocked);
        w.phase = phase;
        w.idle_since = suspended_now;
        self.run(action);
    }

    /// Did the system sleep while a stage was idle? Each stage remembers the
    /// suspend counter from when it went idle. One shared value, refreshed by the
    /// event loop, is stale after any suspend that happened while the user was
    /// active (nothing wakes the loop then): the next "idled" would look like a
    /// resume and be undone at once.
    fn slept_while_idle(&self, suspended_now: f64) -> bool {
        self.watches
            .iter()
            .any(|w| w.phase != Phase::Waiting && suspended_now - w.idle_since > 1.0)
    }

    /// Undo every idle stage and drop all timers, to start them again from now.
    fn disarm_all(&mut self) {
        for i in 0..self.watches.len() {
            let w = &mut self.watches[i];
            if let Some(n) = w.note.take() {
                n.destroy();
            }
            let undo = std::mem::replace(&mut w.phase, Phase::Waiting).undo(w.stage);
            self.run(undo);
        }
    }

    /// The system slept and woke up while the user was away. The compositor only
    /// reports "idled" again after some input, so without this the laptop would
    /// stay on, with the panel lit, until its battery is empty. A resume counts
    /// as activity for every stage: the timers of the stages that had not fired
    /// yet kept the time from before the sleep, and would lock or suspend again
    /// moments after a wake-up.
    fn restart_after_resume(&mut self, qh: &QueueHandle<Self>) {
        self.disarm_all();
        self.arm(qh);
    }

    /// The block is over while the user is still away: count again from now.
    fn rearm_blocked(&mut self, qh: &QueueHandle<Self>) {
        for w in self.watches.iter_mut().filter(|w| w.phase == Phase::Blocked) {
            if let Some(n) = w.note.take() {
                n.destroy();
            }
        }
        self.arm(qh);
    }
}

/// Same rule as `on_ac` in battery-idle-action.sh.
fn idle_blocked(runtime: &Path, power_dir: &Path) -> bool {
    if runtime.join("quickintosh-caffeine").is_file() {
        return true;
    }
    let is = |p: PathBuf, want: &str| fs::read_to_string(p).is_ok_and(|s| s.trim() == want);
    fs::read_dir(power_dir).is_ok_and(|rd| {
        rd.flatten()
            .any(|e| is(e.path().join("type"), "Mains") && is(e.path().join("online"), "1"))
    })
}

fn idle_blocked_now() -> bool {
    let power = env::var_os("QI_POWER_SUPPLY_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/sys/class/power_supply"));
    idle_blocked(&runtime_dir(), &power)
}

/// Run the script and wait for it, but not forever: a hung script must not
/// block the "wake" that turns the screen back on.
fn run_action(script: &Path, arg: &str, max_wait: Duration) {
    eprintln!("quickintosh-idled: {arg}");
    let mut child = match Command::new(script)
        .arg(arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            eprintln!("quickintosh-idled: cannot run {}: {e}", script.display());
            return;
        }
    };
    let (tx, rx) = channel();
    thread::spawn(move || {
        let _ = tx.send(child.wait());
    });
    match rx.recv_timeout(max_wait) {
        Ok(Ok(st)) if !st.success() => eprintln!("quickintosh-idled: {arg} failed: {st}"),
        Err(RecvTimeoutError::Timeout) => {
            eprintln!("quickintosh-idled: {arg} still running after {max_wait:?}, moving on");
        }
        _ => {}
    }
}

/// One worker runs the actions strictly in order. It ends when the sender is dropped.
fn spawn_action_worker(script: PathBuf, max_wait: Duration) -> (Sender<&'static str>, thread::JoinHandle<()>) {
    let (tx, rx) = channel::<&'static str>();
    let worker = thread::spawn(move || {
        for arg in rx {
            run_action(&script, arg, max_wait);
        }
    });
    (tx, worker)
}

static SIGNAL_PIPE: AtomicI32 = AtomicI32::new(-1);

extern "C" fn on_signal(_: libc::c_int) {
    unsafe {
        let errno = libc::__errno_location();
        let saved = *errno;
        libc::write(SIGNAL_PIPE.load(Ordering::Relaxed), b"x".as_ptr().cast(), 1);
        *errno = saved;
    }
}

/// Returns a descriptor that becomes readable on SIGTERM / SIGINT. (Handlers, not
/// a blocked mask: hyprlock is started from here and would inherit the mask.)
fn install_signal_pipe() -> RawFd {
    let mut fds = [-1i32; 2];
    unsafe {
        if libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC | libc::O_NONBLOCK) != 0 {
            return -1;
        }
        SIGNAL_PIPE.store(fds[1], Ordering::SeqCst);
        let mut sa: libc::sigaction = std::mem::zeroed();
        sa.sa_sigaction = on_signal as extern "C" fn(libc::c_int) as usize;
        sa.sa_flags = libc::SA_RESTART;
        libc::sigemptyset(&mut sa.sa_mask);
        libc::sigaction(libc::SIGTERM, &sa, std::ptr::null_mut());
        libc::sigaction(libc::SIGINT, &sa, std::ptr::null_mut());
    }
    fds[0]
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
        note: &ext_idle_notification_v1::ExtIdleNotificationV1,
        event: ext_idle_notification_v1::Event,
        stage: &Stage,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        // Events still in flight for a notification that was replaced don't count.
        let Some(i) = state.watches.iter().position(|w| w.note.as_ref() == Some(note)) else {
            return;
        };
        match event {
            ext_idle_notification_v1::Event::Idled => {
                state.on_idled(i, idle_blocked_now(), suspended_secs());
            }
            ext_idle_notification_v1::Event::Resumed => {
                let old = std::mem::replace(&mut state.watches[i].phase, Phase::Waiting);
                state.run(old.undo(*stage));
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

fn wayland_socket_path(display: &str, runtime: &Path) -> PathBuf {
    // join() keeps an absolute WAYLAND_DISPLAY as it is.
    runtime.join(display)
}

/// Does a compositor still answer? A crashed one leaves its socket file behind,
/// so the file alone proves nothing.
fn compositor_alive() -> bool {
    let display = env::var("WAYLAND_DISPLAY").unwrap_or_else(|_| "wayland-0".into());
    UnixStream::connect(wayland_socket_path(&display, &runtime_dir())).is_ok()
}

/// Lost the Wayland connection: a clean end if the session is over, else a failure.
fn connection_lost(what: &str, e: &dyn std::fmt::Display) -> i32 {
    if compositor_alive() {
        eprintln!("quickintosh-idled: {what}: {e}");
        1
    } else {
        eprintln!("quickintosh-idled: compositor gone, exiting ({what}: {e})");
        0
    }
}

/// Seconds this system has spent suspended since it booted.
fn suspended_secs() -> f64 {
    let read = |clock| unsafe {
        let mut ts: libc::timespec = std::mem::zeroed();
        libc::clock_gettime(clock, &mut ts);
        ts.tv_sec as f64 + ts.tv_nsec as f64 / 1e9
    };
    read(libc::CLOCK_BOOTTIME) - read(libc::CLOCK_MONOTONIC)
}

/// Handle events until a signal (0) or a connection failure (exit code).
fn event_loop(
    conn: &Connection,
    queue: &mut wayland_client::EventQueue<App>,
    app: &mut App,
    signal_fd: RawFd,
) -> i32 {
    const IDLE_POLL_MS: i32 = 10_000;
    let qh = queue.handle();
    loop {
        if let Err(e) = queue.dispatch_pending(app) {
            return connection_lost("Wayland error", &e);
        }
        if app.slept_while_idle(suspended_secs()) {
            app.restart_after_resume(&qh);
        }
        if app.any_blocked() && !idle_blocked_now() {
            app.rearm_blocked(&qh);
        }
        if let Err(e) = conn.flush() {
            return connection_lost("Wayland flush failed", &e);
        }
        let Some(guard) = queue.prepare_read() else { continue };
        let mut pfds = [
            libc::pollfd { fd: conn.as_fd().as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: signal_fd, events: libc::POLLIN, revents: 0 },
        ];
        // No timer at all while the user is active. Once idle, look now and then
        // whether AC / Caffeine ended or the system was suspended.
        let timeout = if app.any_idle() { IDLE_POLL_MS } else { -1 };
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 2, timeout) };
        if rc < 0 {
            continue; // EINTR: the signal pipe is readable on the next round
        }
        if pfds[1].revents & libc::POLLIN != 0 {
            return 0;
        }
        if pfds[0].revents != 0 {
            if let Err(e) = guard.read() {
                let again = matches!(&e, wayland_client::backend::WaylandError::Io(io)
                    if io.kind() == std::io::ErrorKind::WouldBlock);
                if !again {
                    return connection_lost("Wayland read failed", &e);
                }
            }
        }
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
            exit(connection_lost("cannot connect to Wayland", &e));
        }
    };
    let signal_fd = install_signal_pipe();
    let action_name = action.display().to_string();
    // Longer than the script's own wait for the lock screen (2.5 s plus queries).
    let (actions, worker) = spawn_action_worker(action, Duration::from_secs(15));

    // A previous instance that died while the screen was dimmed left this behind.
    if runtime_dir().join("mac-idle-prev-brightness").exists() {
        let _ = actions.send("undim");
    }

    let mut queue = conn.new_event_queue::<App>();
    let qh = queue.handle();
    let watches = timeouts
        .iter()
        .map(|&(stage, secs)| Watch { stage, secs, phase: Phase::Waiting, idle_since: 0.0, note: None })
        .collect();
    let mut app = App { seat: None, notifier: None, actions, watches };
    conn.display().get_registry(&qh, ());
    if let Err(e) = queue.roundtrip(&mut app) {
        exit(connection_lost("registry roundtrip failed", &e));
    }
    if app.notifier.is_none() || app.seat.is_none() {
        eprintln!("quickintosh-idled: compositor lacks wl_seat or ext_idle_notifier_v1");
        exit(1);
    }
    app.arm(&qh);
    eprintln!(
        "quickintosh-idled: watching {} with {action_name}",
        timeouts
            .iter()
            .map(|(s, t)| format!("{}={t}s", s.on_idle()))
            .collect::<Vec<_>>()
            .join(", "),
    );

    let code = event_loop(&conn, &mut queue, &mut app, signal_fd);

    // Nobody will report the user's return any more: never leave the screen
    // dimmed or switched off.
    for w in &app.watches {
        app.run(w.phase.undo(w.stage));
    }
    drop(app);
    let deadline = Instant::now() + Duration::from_secs(20);
    while !worker.is_finished() && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(20));
    }
    exit(code);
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

    fn temp_dir(tag: &str) -> PathBuf {
        let d = env::temp_dir().join(format!("idled-test-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn huge_timeouts_do_not_overflow() {
        assert_eq!(parse_timeouts("dim=4294967295"), vec![(Stage::Dim, u32::MAX)]);
        assert_eq!(u32::MAX.saturating_mul(1000), u32::MAX);
        assert!(parse_timeouts("dim=-1,lock=99999999999").is_empty());
    }

    #[test]
    fn blocked_stages_run_nothing_and_undo_nothing() {
        assert_eq!(Phase::idled(Stage::Dim, true), (Phase::Blocked, None));
        assert_eq!(Phase::Blocked.undo(Stage::Dim), None);
        assert_eq!(Phase::idled(Stage::Lock, false), (Phase::Active, Some("lock")));
        assert_eq!(Phase::Active.undo(Stage::Dim), Some("undim"));
        assert_eq!(Phase::Active.undo(Stage::Lock), Some("wake"));
        assert_eq!(Phase::Active.undo(Stage::Sleep), None);
        assert_eq!(Phase::Waiting.undo(Stage::Lock), None);
    }

    fn test_app(stages: &[Stage]) -> (App, std::sync::mpsc::Receiver<&'static str>) {
        let (actions, rx) = channel();
        let watches = stages
            .iter()
            .map(|&stage| Watch { stage, secs: 60, phase: Phase::Waiting, idle_since: 0.0, note: None })
            .collect();
        (App { seat: None, notifier: None, actions, watches }, rx)
    }

    #[test]
    fn the_first_idle_after_an_unnoticed_resume_is_kept() {
        // Lid closed while the user was active: nothing woke the loop, eight hours
        // of sleep went by unseen. Much later the user walks away.
        let (mut app, rx) = test_app(&[Stage::Dim, Stage::Lock]);
        let slept = 8.0 * 3600.0;
        assert!(!app.slept_while_idle(slept));
        app.on_idled(0, false, slept);
        assert_eq!(rx.try_recv(), Ok("dim"));
        assert!(!app.slept_while_idle(slept + 0.4), "the dim would be undone at once");
        assert_eq!(app.watches[0].phase, Phase::Active);
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn a_resume_while_idle_restarts_every_stage() {
        let (mut app, rx) = test_app(&[Stage::Dim, Stage::Lock, Stage::Sleep]);
        app.on_idled(0, false, 5.0);
        app.on_idled(1, false, 5.0);
        assert_eq!((rx.try_recv(), rx.try_recv()), (Ok("dim"), Ok("lock")));
        assert!(!app.slept_while_idle(5.5));
        assert!(app.slept_while_idle(3605.0));
        app.disarm_all();
        assert_eq!((rx.try_recv(), rx.try_recv()), (Ok("undim"), Ok("wake")));
        assert!(rx.try_recv().is_err());
        assert!(app.watches.iter().all(|w| w.phase == Phase::Waiting && w.note.is_none()));
        assert!(!app.slept_while_idle(3605.0));
    }

    #[test]
    fn a_resume_on_mains_power_restarts_without_actions() {
        let (mut app, rx) = test_app(&[Stage::Dim, Stage::Sleep]);
        app.on_idled(0, true, 0.0);
        assert_eq!(app.watches[0].phase, Phase::Blocked);
        assert!(app.any_blocked() && app.slept_while_idle(60.0));
        app.disarm_all();
        assert!(rx.try_recv().is_err() && !app.any_idle());
    }

    #[test]
    fn mains_power_or_caffeine_blocks_idle_actions() {
        let d = temp_dir("power");
        let (rt, pw) = (d.join("rt"), d.join("pw"));
        fs::create_dir_all(&rt).unwrap();
        for (name, kind, online) in [("BAT0", "Battery\n", "1\n"), ("ACAD", "Mains\n", "0\n")] {
            fs::create_dir_all(pw.join(name)).unwrap();
            fs::write(pw.join(name).join("type"), kind).unwrap();
            fs::write(pw.join(name).join("online"), online).unwrap();
        }
        assert!(!idle_blocked(&rt, &pw));
        fs::write(pw.join("ACAD/online"), "1\n").unwrap();
        assert!(idle_blocked(&rt, &pw));
        fs::write(pw.join("ACAD/online"), "0\n").unwrap();
        fs::write(rt.join("quickintosh-caffeine"), "").unwrap();
        assert!(idle_blocked(&rt, &pw));
        assert!(!idle_blocked(&d, &d.join("missing")));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn suspended_time_is_sane() {
        let a = suspended_secs();
        assert!(a > -1.0 && (suspended_secs() - a).abs() < 0.5);
    }

    fn script(dir: &Path, body: &str) -> PathBuf {
        use std::os::unix::fs::PermissionsExt;
        let p = dir.join("action.sh");
        fs::write(&p, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
        p
    }

    #[test]
    fn actions_run_one_after_another() {
        let d = temp_dir("order");
        let log = d.join("log");
        let body = format!(
            "[ \"$1\" = dim ] && sleep 0.3; echo \"$1\" >> '{}'",
            log.display()
        );
        let (tx, worker) = spawn_action_worker(script(&d, &body), Duration::from_secs(10));
        tx.send("dim").unwrap();
        tx.send("undim").unwrap();
        drop(tx);
        worker.join().unwrap();
        assert_eq!(fs::read_to_string(&log).unwrap(), "dim\nundim\n");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn a_hung_action_does_not_block_the_next_one() {
        let d = temp_dir("hang");
        let log = d.join("log");
        let body = format!("[ \"$1\" = lock ] && exec sleep 5; echo \"$1\" >> '{}'", log.display());
        let started = Instant::now();
        let (tx, worker) = spawn_action_worker(script(&d, &body), Duration::from_millis(1000));
        tx.send("lock").unwrap();
        tx.send("wake").unwrap();
        drop(tx);
        worker.join().unwrap();
        assert!(started.elapsed() < Duration::from_secs(4));
        assert_eq!(fs::read_to_string(&log).unwrap(), "wake\n");
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn socket_path_honours_absolute_display() {
        let rt = Path::new("/run/user/1000");
        assert_eq!(wayland_socket_path("wayland-1", rt), Path::new("/run/user/1000/wayland-1"));
        assert_eq!(wayland_socket_path("/x/wl", rt), Path::new("/x/wl"));
    }
}
