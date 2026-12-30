#!/usr/bin/env python3
"""What happens to the user's files (notes, tasks, alarms, settings) when one is damaged, moved, not
readable or written by two programs: the shell's own services in a quickshell without a display.

    test_files.py TREE [TEST...]   TREE is a whole shell: upstream's with overlay/ laid over it

QS names the quickshell to use, otherwise `qs` or `quickshell` of the PATH."""
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = Path(__file__).resolve().parent
QS = os.environ.get("QS") or shutil.which("qs") or shutil.which("quickshell")
TREE = None
CORE = ".config/quickintosh/core"
CONFIG = ".config/quickintosh/shell-config.json"
SETTINGS = CORE + "/settings-preferences.json"
TASKS = ".local/state/quickintosh/tasks.json"
OLD_TASKS = ".cache/quickshell/spotlight_todos.json"


class Shell:
    count = 0

    def __init__(self, tree, home, ready=True):
        Shell.count += 1
        run = home.parent / f"run-{home.name}-{Shell.count}"
        run.mkdir(mode=0o700)
        self.file, self.log = tree / "files-test.qml", run / "log"
        self.env = {**os.environ, "HOME": str(home), "XDG_RUNTIME_DIR": str(run), "QT_QPA_PLATFORM": "offscreen", "LANG": "C.UTF-8",
                    "XDG_CACHE_HOME": str(home / ".cache"), "XDG_CONFIG_HOME": str(home / ".config"),
                    "XDG_STATE_HOME": str(home / ".local/state"), "XDG_DATA_HOME": str(home / ".local/share"), "QT_QUICK_BACKEND": "software"}
        for name in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS"):
            self.env.pop(name, None)
        with open(self.log, "wb") as log:
            self.process = subprocess.Popen([QS, "-p", str(self.file)], env=self.env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
        self.until(lambda state: state["ready"], 40)

    def call(self, *arguments):
        return subprocess.run([QS, "-p", str(self.file), "ipc", "call", "files", *arguments], env=self.env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=20)

    def until(self, holds, seconds=10):
        end, state = time.monotonic() + seconds, None
        while time.monotonic() < end and self.process.poll() is None:
            answer = self.call("state").stdout.strip()
            state = json.loads(answer) if answer.startswith("{") else None
            if state and holds(state):
                return state
            time.sleep(.03)
        raise AssertionError(f"did not happen in {seconds} s: {state}\n" + self.log.read_text(errors="replace")[-2500:])

    def end(self):
        self.process.send_signal(signal.SIGTERM)
        try:
            self.process.wait(5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()


class Files(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp(prefix="files-"))
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.home = self.folder / "home"
        for name in (CORE, ".local/state", ".cache/quickshell"):
            (self.home / name).mkdir(parents=True)

    def write(self, name, text):
        path = self.home / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def shell(self):
        shell = Shell(TREE, self.home)
        self.addCleanup(shell.end)
        return shell

    def wait(self, holds, seconds=8):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            try:
                if holds():
                    return
            except (OSError, ValueError, KeyError):
                pass
            time.sleep(.05)
        self.fail("did not happen in time")

    def json(self, name):
        return json.loads((self.home / name).read_text(encoding="utf-8"))

    def test_damaged_files_are_kept(self):
        half = {TASKS: '[{"id": 1, "text": "milk", "done"', CORE + "/notes.json": '{"list": [{"id": "n", "text": "plan',
                CORE + "/alarms.json": '{"list": [{"id": "a", "hour', SETTINGS: '{"lastPage": "sound", ', CONFIG: '{"dock": {"pinnedFiles": [{'}
        for name, text in half.items():
            self.write(name, text)
        shell = self.shell()
        shell.until(lambda state: all((self.home / (name + ".broken")).exists() for name in half))
        for kind in ("tasks", "notes", "alarms"):
            shell.call("add", kind, "new")
        self.wait(lambda: self.json(TASKS)[0]["text"] == "new" and self.json(CORE + "/notes.json")["list"] and self.json(CORE + "/alarms.json")["list"])
        for name, text in half.items():
            self.assertEqual((self.home / (name + ".broken")).read_text(), text, name)

    def test_an_earlier_copy_stays(self):
        self.write(TASKS, '[{"id": 1')
        self.write(TASKS + ".broken", "the good one")
        self.write(CORE + "/notes.json", "[]")  # JSON, but nothing that notes could come from
        latin = '{"list": [{"id": "a", "hour": 7, "minute": 5, "label": "caf\xe9"}]}'.encode("latin-1")
        (self.home / (CORE + "/alarms.json")).write_bytes(latin)
        self.shell().until(lambda state: state["alarms"] is not None and state["notes"] is not None)
        self.wait(lambda: (self.home / (CORE + "/notes.json.broken")).read_text() == "[]")
        self.wait(lambda: (self.home / (CORE + "/alarms.json.broken")).read_bytes() == latin)
        self.wait(lambda: (self.home / (TASKS + ".broken-2")).read_text() == '[{"id": 1')
        self.assertEqual((self.home / (TASKS + ".broken")).read_text(), "the good one")

    def test_tasks_move_out_of_the_cache(self):
        old = self.write(OLD_TASKS, '[{"id": 1, "text": "milk", "done": false}]')
        shell = self.shell()
        shell.until(lambda state: state["tasks"] == ["milk"])
        self.wait(lambda: self.json(TASKS)[0]["text"] == "milk")
        shell.call("add", "tasks", "bread")
        self.wait(lambda: len(self.json(TASKS)) == 2)
        self.assertEqual(len(json.loads(old.read_text())), 1, "left for an older version")
        shell.end()
        self.shell().until(lambda state: state["tasks"] == ["bread", "milk"])

    def test_files_that_cannot_be_read_are_left_alone(self):
        if os.getuid() == 0:
            self.skipTest("root reads everything")
        paths = [self.write(CONFIG, '{"dock": {"pinnedFiles": [{"path": "/x"}]}}'), self.write(TASKS, '[{"id": 1, "text": "milk"}]')]
        for path in paths:
            path.chmod(0o200)  # to be written, but not read: only the shell itself can hold back
        shell = self.shell()  # ready all the same: without it there is no desktop
        self.assertTrue(shell.until(lambda state: state["unreadable"]))
        shell.call("font", "2")
        shell.call("add", "tasks", "bread")
        shell.until(lambda state: state["files"] == [{"path": "2"}] and state["tasks"] == ["bread"])
        time.sleep(.6)
        for path in paths:
            path.chmod(0o600)
        self.assertIn("/x", paths[0].read_text())
        self.assertIn("milk", paths[1].read_text())

    def test_two_programs_change_the_settings_at_once(self):
        self.write(SETTINGS, '{"lastPage": "general", "servers": [], "notifications": {"duration": 5000}}')
        one, two = self.shell(), self.shell()
        for turn in range(4):
            first = subprocess.Popen([QS, "-p", str(one.file), "ipc", "call", "files", "duration", str(6000 + turn)], env=one.env, stdout=subprocess.DEVNULL)
            two.call("server", f"s{turn}")
            two.call("page", f"p{turn}")
            first.wait(20)
            holds = lambda state: (state["duration"], state["page"], state["servers"]) == (6000 + turn, f"p{turn}", [{"name": f"s{turn}"}])
            one.until(holds)
            two.until(holds)
        self.assertEqual(self.json(SETTINGS)["notifications"]["duration"], 6003)


    def test_two_programs_change_the_shell_config_at_once(self):
        self.write(CONFIG, '{"topbar": {"clockFormat": "HH:mm"}, "made": {"by": "a newer version"}}')  # the rest is missing: defaults
        one, two = self.shell(), self.shell()
        for turn in range(4):
            values = [("performance.maximumFps", 30 + turn), ("spotlight.favoriteIds", ["a", f"\U0001f600{turn}"]), ("wallpaper.folders", [f"/w{turn}"])]
            other = [("topbar.clockFormat", f"H:mm {turn}"), ("spotlight.indexing.excludePaths", [f"x{turn}"])]
            calls = [subprocess.Popen([QS, "-p", str(shell.file), "ipc", "call", "files", "option", name, json.dumps({"value": value})], env=shell.env, stdout=subprocess.DEVNULL)
                     for shell, changes in ((one, values), (two, other)) for name, value in changes]
            for call in calls:
                call.wait(20)
            holds = lambda state: (state["fps"], state["favorites"], state["folders"], state["format"], state["exclude"]) == (
                30 + turn, ["a", f"\U0001f600{turn}"], [f"/w{turn}"], f"H:mm {turn}", [f"x{turn}"])
            one.until(holds)
            two.until(holds)
        saved = self.json(CONFIG)
        self.assertEqual((saved["performance"]["maximumFps"], saved["topbar"]["clockFormat"], saved["spotlight"]["indexing"]["excludePaths"]), (33, "H:mm 3", ["x3"]))
        time.sleep(.5)
        before = (self.home / CONFIG).stat().st_mtime_ns
        time.sleep(1)
        self.assertEqual((self.home / CONFIG).stat().st_mtime_ns, before, "the two write the file again and again")

    def test_a_config_damaged_while_the_shell_runs(self):
        self.write(CONFIG, '{"topbar": {"clockFormat": "HH:mm"}}')
        shell = self.shell()
        time.sleep(.5)
        self.write(CONFIG, '{"topbar": {"clo')
        shell.call("option", "performance.maximumFps", '{"value": 42}')
        self.wait(lambda: self.json(CONFIG)["performance"]["maximumFps"] == 42 and self.json(CONFIG)["topbar"]["clockFormat"] == "HH:mm")
        self.assertEqual((self.home / (CONFIG + ".broken")).read_text(), '{"topbar": {"clo')

    def test_a_change_just_before_the_end_is_saved(self):
        self.write(CONFIG, "{}")
        shell = self.shell()
        slid = shell.call("slide")
        shell.end()
        # Failed once on GitHub (30 Dec 2026) with nothing written at all: say how the shell ended.
        self.assertEqual(self.json(CONFIG).get("dockAppearance", {}).get("height"), 60,
                         f"slide: {slid.returncode} {slid.stderr}, shell: {shell.process.returncode}\n" + shell.log.read_text(errors="replace")[-2500:])

    def test_an_option_with_a_new_name(self):
        self.write(SETTINGS, '{"inputOverrides": {"misc:vfr": false, "input:sensitivity": 0.5}}')
        self.shell()
        self.wait(lambda: self.json(SETTINGS)["inputOverrides"] == {"debug:vfr": False, "input:sensitivity": 0.5})


if __name__ == "__main__":
    if len(sys.argv) < 2 or not (Path(sys.argv[1]) / "shell.qml").exists():
        sys.exit(__doc__)
    if not QS:
        sys.exit("no quickshell: set QS")
    source = Path(sys.argv.pop(1)).resolve()
    with tempfile.TemporaryDirectory(prefix="files-tree-") as folder:
        TREE = Path(folder)
        # Only what these need: other services want a display.
        (TREE / "services").mkdir()
        for name in ("TasksState.qml", "NotesState.qml", "AlarmState.qml", "AlarmSchedule.js", "SettingsPreferences.qml", "ShellConfig.qml",
                     "DamagedFile.qml", "SavedJson.js", "I18n.qml", "BoundedRun.js"):
            shutil.copy(source / "services" / name, TREE / "services")
        shutil.copytree(source / "assets/i18n", TREE / "assets/i18n")
        shutil.copy(HERE / "files-test.qml", TREE)
        unittest.main(verbosity=2)
