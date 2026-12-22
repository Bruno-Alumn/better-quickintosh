"""Unit tests for the Python and CLI helpers. Run by tools/verify-offline.sh."""
import contextlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
SCRIPTS = REPO / "config/quickintosh/menubar.d/scripts"


def load(path):
    spec = importlib.util.spec_from_file_location(path.stem.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


rebase = load(REPO / "tools/rebase-store-paths.py")
bq = load(REPO / "tools/bq-input.py")
qml = load(REPO / "tools/lint-qml.py")
H = {c: c * 32 for c in "abcdefgh"}


def store(c, name):
    return f"/nix/store/{H[c]}-{name}"


class Rebase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)

    def run_it(self, text, existing, ref=None, closure=()):
        src, dst = self.dir / "src", self.dir / "dst"
        src.write_text(text, encoding="utf-8")
        args = ["x", str(src), str(dst)]
        if ref is not None:
            (self.dir / "ref").write_text(ref, encoding="utf-8")
            args += ["--ref", str(self.dir / "ref")]
        real = os.path.exists
        with mock.patch.object(rebase, "closure", lambda b: list(closure)), \
                mock.patch.object(rebase, "bundle_path", lambda: self.dir), \
                mock.patch.object(rebase.os.path, "exists",
                                  lambda p: p in existing if str(p).startswith("/nix/") else real(p)), \
                contextlib.redirect_stderr(io.StringIO()):
            rc = rebase.main(args)
        return rc, dst.read_text(encoding="utf-8") if dst.exists() else None

    def test_existing_paths_stay(self):
        text = f"é {store('a', 'x-1')}/bin"
        self.assertEqual(self.run_it(text, {store("a", "x-1")}), (0, text))

    def test_ref_maps_by_order(self):
        rc, out = self.run_it(f"{store('a', 'py')} {store('b', 'py')}", {store("c", "py"), store("d", "py")},
                              ref=f"{store('c', 'py')} {store('d', 'py')}")
        self.assertEqual((rc, out), (0, f"{store('c', 'py')} {store('d', 'py')}"))

    def test_rewrites_do_not_chain(self):
        # a -> b while b -> c: a must end as b, not as c.
        rc, out = self.run_it(f"{store('a', 'py')} {store('b', 'py')}", {store("c", "py")},
                              ref=f"{store('c', 'py')}")
        self.assertEqual((rc, out), (0, f"{store('c', 'py')} {store('c', 'py')}"))

    def test_closure_must_be_unambiguous(self):
        text = store("a", "x")
        self.assertEqual(self.run_it(text, {store("b", "x")}, closure=[store("b", "x")]), (0, store("b", "x")))
        (self.dir / "dst").unlink()
        two = [store("b", "x"), store("c", "x")]
        self.assertEqual(self.run_it(text, set(two), closure=two), (1, None))

    def test_ref_without_file(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(rebase.main(["x", "a", "b", "--ref"]), 2)

    def test_empty_cache_is_ignored(self):
        bundle = self.dir / "bundle"
        (self.dir / "qi-closure-bundle.txt").write_text("")
        done = subprocess.CompletedProcess([], 0, stdout=store("a", "x") + "\n")
        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": str(self.dir)}), \
                mock.patch.object(rebase.subprocess, "run", return_value=done) as run:
            self.assertEqual(rebase.closure(bundle), [store("a", "x")])
            self.assertEqual(rebase.closure(bundle), [store("a", "x")])
            self.assertEqual(run.call_count, 1)


class BqInput(unittest.TestCase):
    def test_parses_every_documented_action(self):
        lines = ["move 1 2", "click 1 2 right", "dclick 1 2", "down 1 2", "up 1 2", "scroll 1 2 -3", "", "sleep 5",
                 "key cmd+masculine Return", "hold cmd", "release cmd", "type Hola 12", "expect org.gnome.Nautilus"]
        self.assertEqual(len(bq.parse(lines)), 12)

    def test_rejects_bad_actions_before_running(self):
        for line in ("jump 1 2", "move 1", "move a b", "click 1 2 side", "key cmd+nope", "type a;b", "sleep -1",
                     "scroll 1 2 x", "hold", "sleep 1 2"):
            with self.subTest(line), self.assertRaises(SystemExit), mock.patch.object(bq, "Dev") as dev:
                bq.run(["move 1 1", line])
            dev.assert_not_called()

    def test_size_of_focused_rotated_monitor(self):
        mons = [{"width": 1920, "height": 1080, "scale": 1.2, "focused": False},
                {"width": 2560, "height": 1440, "scale": 2, "transform": 3, "focused": True}]
        self.assertEqual(bq.logical_size(mons), (720, 1280))
        with self.assertRaises(SystemExit):
            bq.logical_size([])

    def test_held_keys_are_released_on_error(self):
        with mock.patch.object(bq, "Dev") as dev:
            dev.return_value.move.side_effect = OSError
            with self.assertRaises(OSError):
                bq.run(["hold cmd", "move 1 1"])
            dev.return_value.key.assert_called_with(bq.KEYS["cmd"], False)
            dev.return_value.close.assert_called_once()


class LintQml(unittest.TestCase):
    def lines(self, text):
        return [line for line, _ in qml.lint(text)]

    def test_handler_named_properties(self):
        self.assertEqual(self.lines("property color accent\nreadonly property color onAccent: 'red'"), [2])
        self.assertEqual(self.lines("signal tap(int x)\nproperty var onTap: null"), [2])
        for fine in ("property color accent\nproperty alias onAccent: ink.value",  # what Theme.qml does
                     "readonly property bool onBattery: UPower.onBattery",
                     "property color accent\nproperty color onAccent",
                     "property color accent\n// property color onAccent: 1"):
            self.assertEqual(self.lines(fine), [], fine)

    def test_fractional_pixel_size(self):
        for bad in ("Text{\nfont.pixelSize:12.5;color:'red'}", "Text {\nfont.pixelSize: big ? 13 : 11.5\n}",
                    "Text {\nfont { bold: true; pixelSize: .5 }}", "Text {\nfont.pixelSize: root.h * 0.4\n}"):
            self.assertEqual(self.lines(bad), [2], bad)
        for fine in ("font.pixelSize: 12", "font.pixelSize: 12.0", "font.pixelSize: Math.round(12.5 * k)",
                     "font.pointSize: 9.5", "font.pixelSize:11;opacity:0.5", "// font.pixelSize: 12.5",
                     "text: 'font.pixelSize: 12.5'"):
            self.assertEqual(self.lines(fine), [], fine)

    def test_links_are_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "a.qml").write_text("Item {}\n")
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                self.assertEqual(qml.main(["x", tmp]), 0)
                (Path(tmp) / "services").symlink_to("/nix/store")
                self.assertEqual(qml.main(["x", tmp]), 1)
            self.assertIn("symbolic link", out.getvalue())


class Cli(unittest.TestCase):
    """Run the scripts in a throwaway home."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.bin = self.home / "stubs"
        self.bin.mkdir()
        self.env = {"HOME": str(self.home), "XDG_RUNTIME_DIR": str(self.home), "LANG": "C.UTF-8",
                    "PATH": f"{self.bin}:{os.path.dirname(sys.executable)}:/usr/bin:/bin:/opt/homebrew/bin"}
        hypr = self.home / ".config/quickintosh/hypr"
        hypr.parent.mkdir(parents=True)
        hypr.symlink_to(REPO / "hypr")

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)
        return path

    def run_it(self, *cmd):
        return subprocess.run([str(c) for c in cmd], env=self.env, capture_output=True, text=True, timeout=20)

    def menubar(self, *args):
        return self.run_it("bash", REPO / "scripts/quickintosh-menubar", *args)

    def test_menubar_life_cycle(self):
        d = self.home / ".config/quickintosh/menubar.d"
        self.assertEqual(self.menubar("scaffold", "demo", 'A "quoted" \\ title').returncode, 0)
        made = d / "50-demo.json"
        self.assertEqual(json.loads(made.read_text())["title"], 'A "quoted" \\ title')
        self.assertNotEqual(self.menubar("scaffold", "demo").returncode, 0)  # no overwrite
        self.assertEqual(self.menubar("disable", "demo").returncode, 0)
        self.assertIs(json.loads(made.read_text())["enabled"], False)
        (d / "mixed.json").write_text('{"order": 1.5, "title": null}')
        (d / "broken.json").write_text("[1")
        out = self.menubar("list")
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual([line[:5] for line in out.stdout.splitlines()], ["[on ]", "[off]", "[bad]"])
        self.assertEqual(self.menubar("validate").returncode, 1)
        self.assertEqual(self.menubar("remove", "mixed").returncode, 0)
        self.assertEqual(self.menubar("remove", "demo").returncode, 0)
        self.assertFalse(made.exists())

    def test_menubar_refuses_bad_input(self):
        for args in (("scaffold", "../evil"), ("remove", "../menubar.d"), ("remove", "none"), ("open", "x")):
            self.assertEqual(self.menubar(*args).returncode, 1, args)
        self.assertEqual(self.menubar("bogus").returncode, 2)
        bad = self.home / "bad.json"
        bad.write_text('{"id": "x", "items": [{"command": "rm"}]}')
        self.assertEqual(self.menubar("add", bad).returncode, 1)
        self.assertFalse((self.home / ".config/quickintosh/menubar.d/bad.json").exists())

    def test_menus_are_valid_without_any_service(self):
        for cmd in (("bash", SCRIPTS / "audio-menu.sh"), ("bash", SCRIPTS / "display-menu.sh"),
                    (sys.executable, SCRIPTS / "tailclip-menu.py")):
            out = self.run_it(*cmd)
            self.assertEqual(out.returncode, 0, out.stderr)
            items = json.loads(out.stdout)
            self.assertEqual(items[0]["type"], "header")
            self.assertTrue(all(isinstance(i, dict) and "type" in i for i in items))

    def test_display_menu_describes_the_built_in_panel(self):
        hyprctl = self.home / ".local/share/quickintosh/bin/hyprctl"
        hyprctl.parent.mkdir(parents=True)
        mons = [{"name": "DP-1", "width": 3840, "height": 2160, "refreshRate": 144},
                {"name": "eDP-1", "width": 1920, "height": 1080, "refreshRate": 40.02}]
        hyprctl.symlink_to(self.stub("fake-hyprctl", f"echo '{json.dumps(mons)}'\n"))
        items = json.loads(self.run_it("bash", SCRIPTS / "display-menu.sh").stdout)
        self.assertEqual(items[0]["detail"], "1920×1080 · 40 Hz")
        self.assertEqual([i["label"] for i in items if i.get("checked")][:1], ["40 Hz (Battery Saver)"])

    def test_now_playing_is_valid_markup(self):
        player = self.home / ".local/share/quickintosh/bin/playerctl"
        player.parent.mkdir(parents=True)
        player.symlink_to(self.stub("fake-playerctl", 'case "$*" in status) echo Playing;; *artist) echo "A&B";; '
                                                      '*) echo "' + "ñ" * 58 + '&&&&<b>";; esac\n'))
        out = self.run_it("bash", REPO / "hypr/lock-nowplaying.sh").stdout
        import xml.etree.ElementTree as ET
        text = ET.fromstring(out.strip()).text
        self.assertTrue(text.startswith("♫  A&B — ñ"), text)
        self.assertTrue(text.endswith("…"), text)

    def test_fan_control(self):
        cfg = self.home / ".config/quickintosh/fan-curve.json"
        cfg.write_text('{"mode": "performance", "manual_percent": null, "ec": {"enabled": false}}')
        fan, boost = REPO / "hypr/fan-control.sh", REPO / "hypr/fan-boost.sh"
        self.assertEqual(self.run_it("bash", fan, "08").returncode, 0)
        self.assertEqual(json.loads(cfg.read_text())["manual_percent"], 8)
        for want in ("Max Boost", "Quiet Auto"):
            self.assertEqual(self.run_it("bash", boost, "toggle").returncode, 0)
            self.assertEqual(self.run_it("bash", boost, "status").stdout.strip(), want)
        self.assertEqual(self.run_it("bash", fan, "101").returncode, 1)
        self.assertEqual([p.name for p in cfg.parent.glob("fan-curve.json.*")], [])

    def lock(self, hyprlock, shell_locks=True, locked=True):
        """Run lock-screen.sh with a fake hyprlock. Returns (result, hyprlock runs, shell lock calls)."""
        log = self.home / "calls"
        log.write_text("")
        self.stub("pgrep", "exit 1\n")
        self.stub("logger", "exit 0\n")
        qi = self.home / ".local/share/quickintosh/bin"
        qi.mkdir(parents=True, exist_ok=True)
        helperd = self.home / ".local/bin/quickintosh-helperd"
        helperd.parent.mkdir(parents=True, exist_ok=True)
        for path, body in ((qi / "hyprctl", "exit 0"), (qi / "rice-shell", f'echo "shell $*" >> {log}'),
                           (qi / "quickintosh", f"echo {str(shell_locks).lower()}"),
                           (helperd, f"exit {0 if locked else 1}")):
            path.write_text(f"#!/bin/sh\n{body}\n")
            path.chmod(0o755)
        self.env["QI_HYPRLOCK"] = str(self.home / "none")
        if hyprlock is not None:
            self.env["QI_HYPRLOCK"] = str(self.stub("fake-hyprlock", f"echo hyprlock >> {log}\n{hyprlock}\n"))
        out = self.run_it("bash", REPO / "hypr/lock-screen.sh")
        calls = log.read_text().splitlines()
        self.assertFalse((self.home / "quickintosh-lock-active").exists())
        return out, calls.count("hyprlock"), calls.count("shell action lock")

    def test_lock_normal_unlock(self):
        out, runs, shell = self.lock("exit 0")
        self.assertEqual((out.returncode, runs, shell), (0, 1, 0), out.stderr)

    def test_lock_crash_loop_ends_in_the_shell_lock(self):
        out, runs, shell = self.lock("exit 1")
        self.assertEqual((out.returncode, runs, shell), (0, 3, 1), out.stderr)
        # Never locked: the desktop is visible, so hand over sooner.
        out, runs, shell = self.lock("kill -SEGV $$", locked=False)
        self.assertEqual((out.returncode, runs, shell), (0, 2, 1), out.stderr)

    def test_lock_recovers_from_one_crash(self):
        out, runs, shell = self.lock(f'[ "$(grep -c hyprlock {self.home}/calls)" -ge 2 ]')
        self.assertEqual((out.returncode, runs, shell), (0, 2, 0), out.stderr)

    def test_lock_without_hyprlock(self):
        out, runs, shell = self.lock(None)
        self.assertEqual((out.returncode, runs, shell), (0, 0, 1), out.stderr)

    def test_lock_failure_is_reported(self):
        out, runs, shell = self.lock("exit 1", shell_locks=False)
        self.assertEqual((out.returncode, runs, shell), (1, 3, 1))
        self.assertIn("did not start either", out.stderr)

    def test_lock_without_a_lock_file(self):
        self.stub("flock", "exit 1\n")  # what flock says about a descriptor that never opened
        self.env["XDG_RUNTIME_DIR"] = str(self.home / "missing")
        out, runs, _ = self.lock("exit 0")
        self.assertEqual((out.returncode, runs), (0, 1), out.stderr)

    def deploy(self, target, files):
        """Run deploy.sh from a small copy of the repo, without a Hyprland session."""
        repo = self.home / "repo"
        shutil.rmtree(repo, ignore_errors=True)
        (repo / "tools").mkdir(parents=True)
        shutil.copy(REPO / "tools/deploy.sh", repo / "tools/deploy.sh")
        for name, text in files.items():
            path = repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
            path.chmod(0o755 if name.endswith(".sh") else 0o644)
        # BSD install (macOS) has no -D.
        self.stub("install", 'mode=644\nwhile [ $# -gt 2 ]; do case "$1" in -*m*) mode="${1##*m}" ;; esac; shift; done\n'
                             'mkdir -p "$(dirname "$2")" && rm -f "$2" && cp "$1" "$2" && chmod "$mode" "$2"\n')
        return self.run_it("bash", repo / "tools/deploy.sh", target)

    def test_deploy_overlay_into_a_linked_directory(self):
        store = self.home / "store/services"
        store.mkdir(parents=True)
        (store / "Old.qml").write_text("old")
        (store / "Theme.qml").write_text("upstream")
        store.chmod(0o555)
        self.addCleanup(store.chmod, 0o755)
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        live.mkdir(parents=True)
        (live / "services").symlink_to(store)
        out = self.deploy("overlay", {"overlay/services/New.qml": "new", "overlay/services/Theme.qml": "ours"})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertFalse((live / "services").is_symlink())
        self.assertEqual({p.name: p.read_text() for p in (live / "services").iterdir()},
                         {"New.qml": "new", "Theme.qml": "ours", "Old.qml": "old"})
        self.assertEqual((store / "Theme.qml").read_text(), "upstream")
        saved = list(self.home.glob(".local/state/better-quickintosh/backup/*/overlay/services/Theme.qml"))
        self.assertEqual([p.read_text() for p in saved], ["upstream"])

    def test_deploy_hypr_checks_scripts_and_fixes_modes(self):
        live = self.home / ".config/quickintosh/hypr"
        live.unlink()
        live.mkdir()
        (live / "a.sh").write_text("true\n")
        out = self.deploy("hypr", {"hypr/a.sh": "true\n", "hypr/b.sh": "if\n"})
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("b.sh has a syntax error; NOTHING was installed", out.stderr)
        self.assertFalse(os.access(live / "a.sh", os.X_OK))
        out = self.deploy("hypr", {"hypr/a.sh": "true\n"})
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertTrue(os.access(live / "a.sh", os.X_OK))

    def test_deploy_stops_when_the_backup_fails(self):
        live = self.home / ".config/quickintosh/hypr"
        live.unlink()
        live.mkdir()
        (live / "a.sh").write_text("old\n")
        (live / "a.sh").chmod(0)  # cp can't read it
        self.addCleanup((live / "a.sh").chmod, 0o644)
        self.assertNotEqual(self.deploy("hypr", {"hypr/a.sh": "true\n"}).returncode, 0)
        (live / "a.sh").chmod(0o644)
        self.assertEqual((live / "a.sh").read_text(), "old\n")

    def idle(self, action, supplies, locked=0):
        self.stub("brightnessctl", f'echo "$*" >> {self.home}/bright\necho "x,backlight,1,80%,100"\n')
        self.stub("pgrep", "exit 1\n")
        helperd = self.home / ".local/bin/quickintosh-helperd"
        helperd.parent.mkdir(parents=True, exist_ok=True)
        if not helperd.exists():
            helperd.symlink_to(self.stub("fake-helperd", f"exit {0 if locked else 1}\n"))
        root = self.home / "power"
        for name, (kind, online) in supplies.items():
            (root / name).mkdir(parents=True, exist_ok=True)
            (root / name / "type").write_text(kind)
            (root / name / "online").write_text(online)
        self.env["QI_POWER_SUPPLY_DIR"] = str(root)
        self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", action).returncode, 0)
        log = self.home / "bright"
        return log.read_text() if log.exists() else ""

    def test_idle_dims_and_restores_on_battery(self):
        self.assertIn("set 20%", self.idle("dim", {"BAT0": ("Battery", "0"), "ACAD": ("Mains", "0")}))
        self.assertIn("set 80%", self.idle("undim", {}))

    def test_idle_does_nothing_on_any_mains_adapter(self):
        self.assertEqual(self.idle("dim", {"ACAD": ("Mains", "1")}), "")


if __name__ == "__main__":
    unittest.main()
