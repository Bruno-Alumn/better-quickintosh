//! quickintosh-idled — idle dim / lock / sleep watcher for the Quickintosh session.
//!
//! Registers ext-idle-notify-v1 timeouts with the compositor and runs the idle
//! action script (`battery-idle-action.sh`) when the user goes idle or comes
//! back. It used to live inside the snap overlay, where a crash of the overlay
//! silently disabled auto-lock; here it is a small process supervised by
//! systemd (`quickintosh-idled.service`).
//!
//! The times come from Settings > Automatic Locking, which keeps them in
//! ~/.config/quickintosh/core/settings-preferences.json under "session": batteryDim,
//! batteryLock, batterySleep, lockAfter (on mains power, if autoLock is on) and
//! powerSleep, in seconds, 0 for never. A change takes effect at once. Without the
//! file, or with a broken one: dim=180, lock=300, sleep=900 on battery, and nothing
//! on mains power.
//!
//! Environment:
//!   QI_IDLE_TIMEOUTS  stage=seconds list for battery, instead of the settings
//!   QI_IDLE_ACTION    action script, default
//!                     $HOME/.config/quickintosh/hypr/battery-idle-action.sh
//!
//! The script receives: dim / undim, lock / wake, sleep, and "power" as a second
//! argument for a stage of the mains power set. Calls never overlap, so a quick
//! "undim" cannot overtake the "dim" it is meant to undo.
//!
//! Each set of stages counts only on its own kind of power, and none with Caffeine
//! on. A stage that fires in another state is armed again once that ends: unplugging
//! an untouched laptop still leads to dim, lock and sleep.
//!
//! The script may also refuse a stage by exiting with 75 (a call, music, a suspend
//! that logind refused). QI_IDLE_RETRY=1 in its environment says that this is
//! understood: the stage counts as not run, and its time is counted again for as
//! long as the user stays away.
//!
//! The compositor does not report "idled" while a visible window inhibits idling
//! (Hyprland 0.57.2: get_idle_notification obeys inhibitors), so a video needs
//! nothing here.
//!
//! A resume from suspend counts as activity: if nobody touches the laptop after
//! it woke up (lid, USB, RTC), it dims, locks and sleeps once more.
//!
//! Exit codes: 0 when the compositor went away (session ended) or on
//! SIGTERM/SIGINT, 1 on any other failure so systemd restarts it.

use std::env;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::ffi::OsStrExt;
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
    /// Arguments for the script, separated by a space.
    fn on_idle(self, on: Power) -> &'static str {
        match (self, on) {
            (Stage::Dim, Power::Battery) => "dim",
            (Stage::Lock, Power::Battery) => "lock",
            (Stage::Sleep, Power::Battery) => "sleep",
            (Stage::Dim, Power::Mains) => "dim power",
            (Stage::Lock, Power::Mains) => "lock power",
            (Stage::Sleep, Power::Mains) => "sleep power",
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

/// What a stage is for. It is held back on the other kind of power.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Power {
    Battery,
    Mains,
}

/// Every stage there can be. The script's refusals name one by its index.
const ALL: [(Stage, Power); 6] = [
    (Stage::Dim, Power::Battery),
    (Stage::Lock, Power::Battery),
    (Stage::Sleep, Power::Battery),
    (Stage::Dim, Power::Mains),
    (Stage::Lock, Power::Mains),
    (Stage::Sleep, Power::Mains),
];

const DEFAULT_TIMEOUTS: &str = "dim=180,lock=300,sleep=900";
/// A mistyped "1" must not lock the screen under the user's hands.
const SHORTEST: u32 = 30;

type Plan = Vec<(Stage, Power, u32)>;

/// Which stages to watch. `env` is QI_IDLE_TIMEOUTS, `settings` the text of the
/// settings file. Whatever is missing or makes no sense keeps its default: a broken
/// file must not turn auto-lock off.
fn plan(env: Option<&str>, settings: Option<&str>) -> Plan {
    let json: serde_json::Value =
        settings.and_then(|s| serde_json::from_str(s).ok()).unwrap_or_default();
    let session = &json["session"];
    let secs = |key: &str, default: u32| match session[key].as_f64() {
        Some(n) if (0.0..1.0).contains(&n) => 0,
        Some(n) if n >= 1.0 => (n.min(86_400.0) as u32).max(SHORTEST),
        _ => default,
    };
    let given = env.map(parse_timeouts).filter(|t| !t.is_empty());
    let battery = match given {
        Some(t) => t,
        None => parse_timeouts(DEFAULT_TIMEOUTS)
            .into_iter()
            .map(|(stage, default)| match stage {
                Stage::Dim => (stage, secs("batteryDim", default)),
                Stage::Lock => (stage, secs("batteryLock", default)),
                Stage::Sleep => (stage, secs("batterySleep", default)),
            })
            .collect(),
    };
    let auto_lock = session["autoLock"].as_bool() == Some(true);
    let mains = [
        (Stage::Lock, if auto_lock { secs("lockAfter", 600) } else { 0 }),
        (Stage::Sleep, secs("powerSleep", 0)),
    ];
    let on = |power| move |(stage, secs)| (stage, power, secs);
    battery
        .into_iter()
        .map(on(Power::Battery))
        .chain(mains.into_iter().map(on(Power::Mains)))
        .filter(|&(_, _, secs)| secs > 0)
        .collect()
}

fn describe(plan: &Plan) -> String {
    if plan.is_empty() {
        return "nothing".into();
    }
    let one = |(s, p, t): &(Stage, Power, u32)| format!("{}={t}s", s.on_idle(*p));
    plan.iter().map(one).collect::<Vec<_>>().join(", ")
}

fn settings_path() -> PathBuf {
    let home = env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    home.join(".config/quickintosh/core/settings-preferences.json")
}

fn current_plan() -> Plan {
    let env = env::var("QI_IDLE_TIMEOUTS").ok();
    plan(env.as_deref(), fs::read_to_string(settings_path()).ok().as_deref())
}

/// The directory itself went away or got another name: a new one needs a new watch.
const WATCH_ENDS: u32 = libc::IN_DELETE_SELF | libc::IN_MOVE_SELF;

/// Becomes readable when a file in `dir` is written or replaced. The directory, not the
/// file: the settings are saved by renaming a new file over the old one.
fn watch_dir(dir: &Path) -> Option<OwnedFd> {
    watch(dir, libc::IN_CLOSE_WRITE | libc::IN_MOVED_TO)
}

fn watch(dir: &Path, events: u32) -> Option<OwnedFd> {
    let path = CString::new(dir.as_os_str().as_bytes()).ok()?;
    unsafe {
        let fd = libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK);
        if fd < 0 {
            return None;
        }
        let fd = OwnedFd::from_raw_fd(fd);
        let mask = events | WATCH_ENDS | libc::IN_ONLYDIR;
        (libc::inotify_add_watch(fd.as_raw_fd(), path.as_ptr(), mask) >= 0).then_some(fd)
    }
}

struct SettingsWatch {
    fd: OwnedFd,
    /// A new account has no settings directory yet: the next one on the way to it that is
    /// missing, while its parent is watched.
    missing: Option<PathBuf>,
}

fn watch_settings(dir: &Path) -> Option<SettingsWatch> {
    // Again when the directory appeared just before the watch on its parent began.
    for _ in 0..4 {
        let mut missing: Option<&Path> = None;
        for d in dir.ancestors() {
            let fd = match missing {
                None => watch_dir(d),
                Some(_) => watch(d, libc::IN_CREATE | libc::IN_MOVED_TO),
            };
            if let Some(fd) = fd {
                if missing.is_some_and(Path::is_dir) {
                    break;
                }
                return Some(SettingsWatch { fd, missing: missing.map(Path::to_path_buf) });
            }
            missing = Some(d);
        }
    }
    None
}

/// Read all events of a directory watch. False when it does not follow the directory any more.
fn drain_watch(fd: &OwnedFd) -> bool {
    const HEADER: usize = std::mem::size_of::<libc::inotify_event>();
    let mut buf = [0u8; 4096];
    let mut alive = true;
    loop {
        let n = unsafe { libc::read(fd.as_raw_fd(), buf.as_mut_ptr().cast(), buf.len()) };
        let Ok(n) = usize::try_from(n) else { return alive };
        let mut at = 0;
        while at + HEADER <= n {
            let ev: libc::inotify_event = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(at).cast()) };
            alive &= ev.mask & (WATCH_ENDS | libc::IN_IGNORED) == 0;
            at += HEADER + ev.len as usize;
        }
        if n == 0 {
            return alive;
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
    /// The user is idle but the action was held back (other kind of power / Caffeine).
    Blocked,
}

impl Phase {
    fn idled(stage: Stage, on: Power, blocked: bool) -> (Phase, Option<&'static str>) {
        if blocked {
            (Phase::Blocked, None)
        } else {
            (Phase::Active, Some(stage.on_idle(on)))
        }
    }

    /// Action that undoes this phase when the user returns (or we exit).
    fn undo(self, stage: Stage) -> Option<&'static str> {
        if self == Phase::Active { stage.on_resume() } else { None }
    }
}

struct Watch {
    stage: Stage,
    on: Power,
    secs: u32,
    phase: Phase,
    /// `suspended_secs()` at the moment this stage went idle.
    idle_since: f64,
    note: Option<ext_idle_notification_v1::ExtIdleNotificationV1>,
}

impl Watch {
    fn new((stage, on, secs): (Stage, Power, u32)) -> Self {
        Watch { stage, on, secs, phase: Phase::Waiting, idle_since: 0.0, note: None }
    }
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
        let (phase, action) = Phase::idled(w.stage, w.on, blocked);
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

    /// The block of some stages is over while the user is still away: count again from now.
    fn rearm_blocked(&mut self, qh: &QueueHandle<Self>, state: PowerState) {
        self.drop_notes(|w| w.phase == Phase::Blocked && !state.blocks(w.on));
        self.arm(qh);
    }

    /// The settings changed. What already happened is undone (the user is at the
    /// keyboard, or was a moment ago) and every stage counts from now.
    fn set_plan(&mut self, plan: &Plan) {
        self.disarm_all();
        self.watches = plan.iter().copied().map(Watch::new).collect();
    }

    /// Forget the timers of some stages. arm() starts them again.
    fn drop_notes(&mut self, which: impl Fn(&Watch) -> bool) {
        for w in self.watches.iter_mut().filter(|w| which(w)) {
            if let Some(n) = w.note.take() {
                n.destroy();
            }
            w.phase = Phase::Waiting;
        }
    }

    /// The script did not run this stage ("not now"). There is nothing to undo, and
    /// arm() counts its time again. A user who came back meanwhile already ended it.
    fn on_refused(&mut self, (stage, on): (Stage, Power)) {
        self.drop_notes(|w| w.stage == stage && w.on == on && w.phase == Phase::Active);
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct PowerState {
    caffeine: bool,
    now: Power,
}

impl PowerState {
    fn blocks(self, on: Power) -> bool {
        self.caffeine || self.now != on
    }
}

/// Same rule as `held_back` in battery-idle-action.sh.
fn power_state(runtime: &Path, power_dir: &Path) -> PowerState {
    let caffeine = runtime.join("quickintosh-caffeine").is_file();
    let is = |p: PathBuf, want: &str| fs::read_to_string(p).is_ok_and(|s| s.trim() == want);
    let mains = fs::read_dir(power_dir).is_ok_and(|rd| {
        rd.flatten()
            .any(|e| is(e.path().join("type"), "Mains") && is(e.path().join("online"), "1"))
    });
    PowerState { caffeine, now: if mains { Power::Mains } else { Power::Battery } }
}

fn power_state_now() -> PowerState {
    let power = env::var_os("QI_POWER_SUPPLY_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/sys/class/power_supply"));
    power_state(&runtime_dir(), &power)
}

/// Exit code of the script for "not now, ask again later" (EX_TEMPFAIL).
const NOT_NOW: i32 = 75;

/// Run the script and wait for it, but not forever: a hung script must not
/// block the "wake" that turns the screen back on. False: the script said "not now".
fn run_action(script: &Path, arg: &str, max_wait: Duration) -> bool {
    eprintln!("quickintosh-idled: {arg}");
    let mut child = match Command::new(script)
        .args(arg.split(' '))
        .env("QI_IDLE_RETRY", "1")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            eprintln!("quickintosh-idled: cannot run {}: {e}", script.display());
            return true;
        }
    };
    let (tx, rx) = channel();
    thread::spawn(move || {
        let _ = tx.send(child.wait());
    });
    match rx.recv_timeout(max_wait) {
        Ok(Ok(st)) if st.code() == Some(NOT_NOW) => {
            eprintln!("quickintosh-idled: {arg} refused for now");
            return false;
        }
        Ok(Ok(st)) if !st.success() => eprintln!("quickintosh-idled: {arg} failed: {st}"),
        Err(RecvTimeoutError::Timeout) => {
            eprintln!("quickintosh-idled: {arg} still running after {max_wait:?}, moving on");
        }
        _ => {}
    }
    true
}

/// One worker runs the actions strictly in order. It ends when the sender is dropped.
/// For every stage the script refused, `refused` gets one byte: its index in ALL.
fn spawn_action_worker(
    script: PathBuf,
    max_wait: Duration,
    mut refused: impl Write + Send + 'static,
) -> (Sender<&'static str>, thread::JoinHandle<()>) {
    let (tx, rx) = channel::<&'static str>();
    let worker = thread::spawn(move || {
        for arg in rx {
            if !run_action(&script, arg, max_wait) {
                if let Some(i) = ALL.iter().position(|(s, on)| s.on_idle(*on) == arg) {
                    let _ = refused.write_all(&[i as u8]);
                }
            }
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
                let blocked = power_state_now().blocks(state.watches[i].on);
                state.on_idled(i, blocked, suspended_secs());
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

/// The first success, or the last failure.
fn retry<T, E>(tries: u32, pause: Duration, mut attempt: impl FnMut() -> Result<T, E>) -> Result<T, E> {
    for _ in 1..tries {
        if let Ok(done) = attempt() {
            return Ok(done);
        }
        std::thread::sleep(pause);
    }
    attempt()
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

/// A timer that fires only when the wall clock jumps, as it does at every resume from
/// suspend (poll() itself does not notice one).
fn open_clock_jump_alarm() -> Option<OwnedFd> {
    let fd = unsafe { libc::timerfd_create(libc::CLOCK_REALTIME, libc::TFD_CLOEXEC | libc::TFD_NONBLOCK) };
    if fd < 0 {
        return None;
    }
    let fd = unsafe { OwnedFd::from_raw_fd(fd) };
    rearm_clock_jump_alarm(&fd).then_some(fd)
}

fn rearm_clock_jump_alarm(fd: &OwnedFd) -> bool {
    unsafe {
        let mut n = 0u64;
        libc::read(fd.as_raw_fd(), (&mut n as *mut u64).cast(), 8);
        let mut spec: libc::itimerspec = std::mem::zeroed();
        spec.it_value.tv_sec = (1i64 << 33) as libc::time_t; // the year 2242
        let flags = libc::TFD_TIMER_ABSTIME | libc::TFD_TIMER_CANCEL_ON_SET;
        libc::timerfd_settime(fd.as_raw_fd(), flags, &spec, std::ptr::null_mut()) == 0
    }
}

/// Kernel events (group 1 is open to every user): unplugging the charger sends one.
fn open_uevent_socket() -> Option<OwnedFd> {
    unsafe {
        let kind = libc::SOCK_DGRAM | libc::SOCK_CLOEXEC | libc::SOCK_NONBLOCK;
        let fd = libc::socket(libc::AF_NETLINK, kind, libc::NETLINK_KOBJECT_UEVENT);
        if fd < 0 {
            return None;
        }
        let fd = OwnedFd::from_raw_fd(fd);
        let mut addr: libc::sockaddr_nl = std::mem::zeroed();
        addr.nl_family = libc::AF_NETLINK as libc::sa_family_t;
        addr.nl_groups = 1;
        let len = std::mem::size_of::<libc::sockaddr_nl>() as libc::socklen_t;
        let rc = libc::bind(fd.as_raw_fd(), (&addr as *const libc::sockaddr_nl).cast(), len);
        (rc == 0).then_some(fd)
    }
}

/// Read all pending uevents. True if a power supply changed (or events were lost).
fn drain_power_uevents(fd: &OwnedFd) -> bool {
    let mut buf = [0u8; 4096];
    let mut power = false;
    loop {
        let n = unsafe { libc::recv(fd.as_raw_fd(), buf.as_mut_ptr().cast(), buf.len(), 0) };
        if n < 0 {
            return power || std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOBUFS);
        }
        power |= buf[..n as usize].split(|&b| b == 0).any(|kv| kv == b"SUBSYSTEM=power_supply");
    }
}

/// How long the event loop may sleep (ms, -1 for ever). While the user is active
/// nothing is due. Once idle, a resume and the charger send events; the slow look
/// is for Caffeine being switched off, and for events that never came.
fn poll_timeout(idle: bool, blocked: bool, has_alarm: bool, has_uevents: bool) -> i32 {
    match (idle, blocked) {
        (false, _) => -1,
        (true, false) if has_alarm => 120_000,
        (true, true) if has_alarm && has_uevents => 60_000,
        _ => 10_000,
    }
}

/// Read the settings again, and start over if the times are different now.
fn reload_plan(app: &mut App, active: &mut Plan, qh: &QueueHandle<App>) {
    let new = current_plan();
    if new != *active {
        eprintln!("quickintosh-idled: now watching {}", describe(&new));
        app.set_plan(&new);
        app.arm(qh);
        *active = new;
    }
}

/// Handle events until a signal (0) or a connection failure (exit code).
fn event_loop(
    conn: &Connection,
    queue: &mut wayland_client::EventQueue<App>,
    app: &mut App,
    signal_fd: RawFd,
    refusals: &mut UnixStream,
) -> i32 {
    let qh = queue.handle();
    let alarm = open_clock_jump_alarm();
    // Open only while a stage is blocked: the kernel reports far more than chargers.
    let mut uevents: Option<OwnedFd> = None;
    let settings = settings_path();
    let mut saved: Option<SettingsWatch> = None;
    let mut active = current_plan();
    let raw = |fd: &Option<OwnedFd>| fd.as_ref().map_or(-1, |f| f.as_raw_fd());
    loop {
        if let Err(e) = queue.dispatch_pending(app) {
            return connection_lost("Wayland error", &e);
        }
        if saved.is_none() {
            // Read once more after the watch began: a change just before it would go unseen.
            saved = settings.parent().and_then(watch_settings);
            if saved.as_ref().is_some_and(|w| w.missing.is_none()) {
                reload_plan(app, &mut active, &qh);
            }
        }
        if app.slept_while_idle(suspended_secs()) {
            app.restart_after_resume(&qh);
        }
        if !app.any_blocked() {
            uevents = None;
        } else {
            // Opened before the look at the charger, or an unplug could slip between.
            uevents = uevents.or_else(open_uevent_socket);
            app.rearm_blocked(&qh, power_state_now());
        }
        if let Err(e) = conn.flush() {
            return connection_lost("Wayland flush failed", &e);
        }
        let Some(guard) = queue.prepare_read() else { continue };
        let mut pfds = [
            libc::pollfd { fd: conn.as_fd().as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: signal_fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: refusals.as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: raw(&alarm), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: raw(&uevents), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: saved.as_ref().map_or(-1, |w| w.fd.as_raw_fd()), events: libc::POLLIN, revents: 0 },
        ];
        let timeout = poll_timeout(app.any_idle(), app.any_blocked(), alarm.is_some(), uevents.is_some());
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), pfds.len() as libc::nfds_t, timeout) };
        if rc < 0 {
            continue; // EINTR: the signal pipe is readable on the next round
        }
        if pfds[1].revents & libc::POLLIN != 0 {
            return 0;
        }
        if let Some(a) = alarm.as_ref().filter(|_| pfds[3].revents != 0) {
            rearm_clock_jump_alarm(a);
        }
        if pfds[5].revents != 0 {
            saved = saved.filter(|w| {
                let alive = drain_watch(&w.fd) && pfds[5].revents & libc::POLLIN != 0;
                // The missing one is there: watch that one from the next round on.
                alive && w.missing.as_ref().map_or_else(|| settings.parent().is_some_and(Path::is_dir), |d| !d.is_dir())
            });
            if saved.as_ref().is_some_and(|w| w.missing.is_none()) {
                reload_plan(app, &mut active, &qh);
            }
        }
        if uevents.as_ref().filter(|_| pfds[4].revents != 0).is_some_and(drain_power_uevents) {
            // Let the driver finish updating every power_supply attribute.
            thread::sleep(Duration::from_millis(150));
        }
        if pfds[2].revents & libc::POLLIN != 0 {
            let mut buf = [0u8; 16];
            let n = refusals.read(&mut buf).unwrap_or(0);
            for stage in buf[..n].iter().filter_map(|&i| ALL.get(i as usize)) {
                app.on_refused(*stage);
            }
            app.arm(&qh);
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
    let timeouts = current_plan();

    // At login Hyprland starts this before it takes clients.
    let conn = match retry(100, Duration::from_millis(200), Connection::connect_to_env) {
        Ok(c) => c,
        Err(e) => {
            exit(connection_lost("cannot connect to Wayland", &e));
        }
    };
    let signal_fd = install_signal_pipe();
    let action_name = action.display().to_string();
    // Longer than the script's own wait for the lock screen (2.5 s plus queries).
    let (mut refusals, refused) = UnixStream::pair().unwrap_or_else(|e| {
        eprintln!("quickintosh-idled: no socket pair: {e}");
        exit(1)
    });
    let (actions, worker) = spawn_action_worker(action, Duration::from_secs(15), refused);

    // A previous instance that died while the screen was dimmed left this behind.
    if runtime_dir().join("mac-idle-prev-brightness").exists() {
        let _ = actions.send("undim");
    }

    let mut queue = conn.new_event_queue::<App>();
    let qh = queue.handle();
    let watches = timeouts.iter().copied().map(Watch::new).collect();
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
    eprintln!("quickintosh-idled: watching {} with {action_name}", describe(&timeouts));

    let code = event_loop(&conn, &mut queue, &mut app, signal_fd, &mut refusals);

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
    fn it_waits_for_the_compositor() {
        let mut calls = 0;
        let mut late = |ready| {
            calls += 1;
            if calls >= ready { Ok(calls) } else { Err(calls) }
        };
        assert_eq!(retry(5, Duration::ZERO, || late(3)), Ok(3));
        calls = 0;
        let mut never = || -> Result<(), i32> {
            calls += 1;
            Err(calls)
        };
        assert_eq!(retry(5, Duration::ZERO, &mut never), Err(5));
    }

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
    fn the_plan_comes_from_the_settings() {
        use Power::{Battery, Mains};
        let default = vec![(Stage::Dim, Battery, 180), (Stage::Lock, Battery, 300), (Stage::Sleep, Battery, 900)];
        // No file, a broken one, one from before these keys, and nonsense: auto-lock stays on.
        for text in [None, Some("{"), Some(r#"{"session":{"autoLock":false,"lockAfter":600}}"#), Some("[1]"),
                     Some(r#"{"session":{"batteryLock":"x","batteryDim":-5,"autoLock":"yes","powerSleep":null}}"#)] {
            assert_eq!(plan(None, text), default, "{text:?}");
        }
        assert_eq!(plan(Some("nonsense"), None), default);
        let text = r#"{"session":{"batteryDim":0,"batteryLock":120,"batterySleep":1e12,"autoLock":true,"lockAfter":1,"powerSleep":3600}}"#;
        assert_eq!(plan(None, Some(text)), [(Stage::Lock, Battery, 120), (Stage::Sleep, Battery, 86400),
                                            (Stage::Lock, Mains, SHORTEST), (Stage::Sleep, Mains, 3600)]);
        assert_eq!(plan(Some("lock=60"), Some(text))[0], (Stage::Lock, Battery, 60));
        let never = r#"{"session":{"batteryDim":0,"batteryLock":0,"batterySleep":0}}"#;
        assert_eq!(describe(&plan(None, Some(never))), "nothing");
    }

    #[test]
    fn a_new_plan_undoes_what_the_old_one_did() {
        let (mut app, rx) = test_app(&[Stage::Dim, Stage::Lock]);
        app.on_idled(0, false, 0.0);
        app.set_plan(&vec![(Stage::Lock, Power::Mains, 600)]);
        assert_eq!(rx.try_iter().collect::<Vec<_>>(), ["dim", "undim"]);
        assert_eq!(app.watches.iter().map(|w| (w.stage, w.on, w.secs)).collect::<Vec<_>>(), [(Stage::Lock, Power::Mains, 600)]);
        app.on_idled(0, false, 0.0);
        assert_eq!(rx.try_recv(), Ok("lock power"));
    }

    #[test]
    fn a_saved_settings_file_is_noticed() {
        let d = temp_dir("watch");
        assert!(watch_dir(&d.join("missing")).is_none());
        let fd = watch_dir(&d).unwrap();
        let ready = |fd: &OwnedFd| {
            let mut p = libc::pollfd { fd: fd.as_raw_fd(), events: libc::POLLIN, revents: 0 };
            unsafe { libc::poll(&mut p, 1, 200) == 1 }
        };
        assert!(!ready(&fd));
        fs::write(d.join("new"), "{}").unwrap();
        assert!(ready(&fd));
        assert!(drain_watch(&fd));
        fs::rename(d.join("new"), d.join("settings-preferences.json")).unwrap();
        assert!(ready(&fd));
        assert!(drain_watch(&fd));
        assert!(!ready(&fd));
        let old = d.with_extension("old");
        fs::rename(&d, &old).unwrap();
        assert!(ready(&fd));
        assert!(!drain_watch(&fd), "the directory of that name is another one now");
        let _ = fs::remove_dir_all(&old);
    }

    #[test]
    fn a_settings_directory_made_later_is_noticed() {
        let d = temp_dir("later");
        let (folder, core) = (d.join("quickintosh"), d.join("quickintosh/core"));
        let first = watch_settings(&core).unwrap();
        assert_eq!(first.missing.as_deref(), Some(folder.as_path()));
        let ready = |w: &SettingsWatch| {
            let mut p = libc::pollfd { fd: w.fd.as_raw_fd(), events: libc::POLLIN, revents: 0 };
            unsafe { libc::poll(&mut p, 1, 200) == 1 }
        };
        // A file written beside it is no reason to wake up.
        fs::write(d.join("other"), "").unwrap();
        assert!(ready(&first) && drain_watch(&first.fd));
        fs::write(d.join("other"), "more").unwrap();
        assert!(!ready(&first));
        fs::create_dir(&folder).unwrap();
        assert!(ready(&first) && folder.is_dir());
        let second = watch_settings(&core).unwrap();
        assert_eq!(second.missing.as_deref(), Some(core.as_path()));
        fs::create_dir(&core).unwrap();
        assert!(ready(&second));
        let last = watch_settings(&core).unwrap();
        assert!(last.missing.is_none() && !ready(&last));
        fs::write(core.join("settings-preferences.json"), "{}").unwrap();
        assert!(ready(&last));
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn huge_timeouts_do_not_overflow() {
        assert_eq!(parse_timeouts("dim=4294967295"), vec![(Stage::Dim, u32::MAX)]);
        assert_eq!(u32::MAX.saturating_mul(1000), u32::MAX);
        assert!(parse_timeouts("dim=-1,lock=99999999999").is_empty());
    }

    #[test]
    fn blocked_stages_run_nothing_and_undo_nothing() {
        assert_eq!(Phase::idled(Stage::Dim, Power::Battery, true), (Phase::Blocked, None));
        assert_eq!(Phase::Blocked.undo(Stage::Dim), None);
        assert_eq!(Phase::idled(Stage::Lock, Power::Battery, false), (Phase::Active, Some("lock")));
        assert_eq!(Phase::idled(Stage::Lock, Power::Mains, false), (Phase::Active, Some("lock power")));
        assert_eq!(Phase::Active.undo(Stage::Dim), Some("undim"));
        assert_eq!(Phase::Active.undo(Stage::Lock), Some("wake"));
        assert_eq!(Phase::Active.undo(Stage::Sleep), None);
        assert_eq!(Phase::Waiting.undo(Stage::Lock), None);
    }

    fn test_app(stages: &[Stage]) -> (App, std::sync::mpsc::Receiver<&'static str>) {
        let (actions, rx) = channel();
        let watches = stages
            .iter()
            .map(|&stage| Watch::new((stage, Power::Battery, 60)))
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
        let blocks = |rt: &Path, pw: &Path| ALL[2..4].iter().map(|s| power_state(rt, pw).blocks(s.1)).collect::<Vec<_>>();
        // [stages for battery, stages for mains power]
        assert_eq!(blocks(&rt, &pw), [false, true]);
        fs::write(pw.join("ACAD/online"), "1\n").unwrap();
        assert_eq!(blocks(&rt, &pw), [true, false]);
        fs::write(pw.join("ACAD/online"), "0\n").unwrap();
        fs::write(rt.join("quickintosh-caffeine"), "").unwrap();
        assert_eq!(blocks(&rt, &pw), [true, true]);
        assert_eq!(blocks(&d, &d.join("missing")), [false, true]);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn suspended_time_is_sane() {
        let a = suspended_secs();
        assert!(a > -1.0 && (suspended_secs() - a).abs() < 0.5);
    }

    fn script(dir: &Path, body: &str) -> PathBuf {
        let p = dir.join("action.sh");
        // Not written from here: a child that another test forks meanwhile holds the open file for a
        // moment, and running the script then fails with "Text file busy".
        let made = Command::new("sh")
            .args(["-c", "printf '#!/bin/sh\\n%s\\n' \"$2\" > \"$1\" && chmod 755 \"$1\"", "sh"])
            .arg(&p)
            .arg(body)
            .status();
        assert!(made.unwrap().success());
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
        let (tx, worker) = spawn_action_worker(script(&d, &body), Duration::from_secs(10), std::io::sink());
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
        let (tx, worker) = spawn_action_worker(script(&d, &body), Duration::from_millis(1000), std::io::sink());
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

    #[test]
    fn a_refused_stage_is_counted_again_and_not_undone() {
        let (mut app, rx) = test_app(&[Stage::Dim, Stage::Lock, Stage::Sleep]);
        for i in 0..3 {
            app.on_idled(i, false, 0.0);
        }
        assert_eq!(rx.try_iter().collect::<Vec<_>>(), ["dim", "lock", "sleep"]);
        // Music plays: dimmed and locked, but not suspended.
        app.on_refused((Stage::Sleep, Power::Mains));
        assert!(app.watches.iter().all(|w| w.phase == Phase::Active), "that was another stage");
        app.on_refused((Stage::Sleep, Power::Battery));
        assert_eq!(app.watches.iter().map(|w| w.phase).collect::<Vec<_>>(), [Phase::Active, Phase::Active, Phase::Waiting]);
        // A call refuses the dim: no "undim" may follow for it.
        app.on_refused((Stage::Dim, Power::Battery));
        app.disarm_all();
        assert_eq!(rx.try_iter().collect::<Vec<_>>(), ["wake"]);
        // The user is back before the answer: nothing changes.
        app.on_refused((Stage::Lock, Power::Battery));
        assert!(!app.any_idle() && rx.try_recv().is_err());
    }

    #[test]
    fn the_script_can_say_not_now() {
        let d = temp_dir("refuse");
        let (mut ours, theirs) = UnixStream::pair().unwrap();
        let body = "[ \"$QI_IDLE_RETRY\" = 1 ] || exit 0; case $1 in sleep|wake) exit 75 ;; lock) exit 1 ;; esac";
        let (tx, worker) = spawn_action_worker(script(&d, body), Duration::from_secs(10), theirs);
        for arg in ["dim", "lock", "wake", "sleep", "sleep power"] {
            tx.send(arg).unwrap();
        }
        drop(tx);
        worker.join().unwrap();
        // Only "sleep": 75 from "wake" has no stage, any other code is an ordinary failure.
        let mut got = Vec::new();
        ours.read_to_end(&mut got).unwrap();
        assert_eq!(got.iter().map(|&i| ALL[i as usize]).collect::<Vec<_>>(), [(Stage::Sleep, Power::Battery), (Stage::Sleep, Power::Mains)]);
        let _ = fs::remove_dir_all(&d);
    }

    #[test]
    fn the_loop_sleeps_as_long_as_events_allow() {
        assert_eq!(poll_timeout(false, false, true, false), -1);
        assert_eq!(poll_timeout(true, false, true, false), 120_000);
        assert_eq!(poll_timeout(true, true, true, true), 60_000);
        // Without the alarm or the uevents, as before.
        assert_eq!(poll_timeout(true, false, false, false), 10_000);
        assert_eq!(poll_timeout(true, true, true, false), 10_000);
        let a = open_clock_jump_alarm().unwrap();
        let mut p = libc::pollfd { fd: a.as_raw_fd(), events: libc::POLLIN, revents: 0 };
        assert_eq!(unsafe { libc::poll(&mut p, 1, 50) }, 0, "rings without a clock jump");
    }
}
