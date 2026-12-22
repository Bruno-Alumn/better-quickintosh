"""Unit tests for the Python and CLI helpers. Run by tools/verify-offline.sh."""
import contextlib
import importlib.util
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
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
api = load(REPO / "tools/check-hypr-api.py")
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


class HyprApi(unittest.TestCase):
    """tools/check-hypr-api.py: what Hyprland 0.57.2 refuses or misreads must be reported, in
    every language the repo writes Lua in, and what the repo writes today must pass."""

    def found(self, name, text):
        checker = api.Checker()
        checker.check_file(Path(name), text)
        checker.quickshell_dispatch(Path(name), text)
        return [f"{line}: {message}" for _, line, message in sorted(set(checker.findings))]

    def refused(self, name, text, *wanted):
        got = self.found(name, text)
        self.assertEqual(len(got), len(wanted), f"{text}\n{got}")
        for message, want in zip(got, wanted):
            self.assertIn(want, message, text)

    def test_names(self):
        self.refused("a.lua", "hl.get_clients()", "no hl.get_clients")
        self.refused("a.lua", "hl.dispatch(hl.dsp.window.minimize())", "hl.dsp.window.minimize: no such dispatcher")
        self.refused("a.lua", "hl.dsp.movewindow('l')", "no such dispatcher")
        self.refused("a.lua", 'hl.on("window.focus", function() end)', 'hl.on("window.focus"): no such event')
        self.refused("a.qml", "Process { command: ['hyprctl', 'eval', 'hl.notify(\"x\")'] }", "no hl.notify")
        self.assertEqual(self.found("a.lua", """
            -- hl.get_focused_monitor() is not part of the API
            hl._ours = hl._ours or hl.bind
            local d = hl.dsp.window
            if hl.plugin.hyprglass then hl.plugin.hyprglass.enable() end
            hl.on("window.open", function(w) end)
            hl.notification.create({ text = "x" })
        """), [])
        self.assertEqual(self.found("a.rs", "    // hl.get_focused_monitor() is not part of Hyprland's Lua API."), [])

    def test_dispatcher_tables_in_every_host_language(self):
        # QML, single-quoted with a Lua string inside
        self.refused("a.qml", """dockRoot.dispatchLua('hl.dsp.window.float({ action = "set", window = "address:' + addr + '" })')""",
                     'action = "set" is not one of')
        # QML, double-quoted with escaped Lua strings
        self.refused("a.qml", r'''return "hl.dsp.send_shortcut({ mods = \"" + root.luaMods(mods) + "\" })"''', "'key' is required")
        self.refused("a.qml", r'''return "hl.dsp.send_shortcut({ key = \"" + key + "\" })"''', "'mods' is required")
        # Python, concatenated and as an f-string (doubled braces)
        self.refused("a.py", """dispatch('hl.dsp.window.move({workspace='+str(ws)+',window='+json.dumps('address:'+a)+',silent=true})')""",
                     "reads no field 'silent'")
        self.refused("a.py", """dispatch(f'hl.dsp.window.move({{workspace={ws},window={json.dumps("address:" + a)},silent=true}})')""",
                     "reads no field 'silent'")
        # Rust raw string, shell
        self.refused("a.rs", '''.args(["eval", r#"hl.dispatch(hl.dsp.dpms({ action = "wake" }))"#])''', 'action = "wake"')
        self.refused("a.sh", """hyprctl eval 'hl.dispatch(hl.dsp.window.alter_zorder({ mode = "front" }))'""", 'mode = "front"')
        # Lua
        self.refused("a.lua", "hl.dispatch(hl.dsp.window.move({ x = 1 }))", "needs one of")
        self.refused("a.lua", "hl.dispatch(hl.dsp.window.move({ x = 1, y = 2, workspace = '3' }))",
                     "'workspace' is not read together with x and y")
        self.refused("a.lua", "hl.dispatch(hl.dsp.focus({ workspace = 2, window = 'class:kitty' }))",
                     "'window' is not read together with workspace")
        self.refused("a.lua", "hl.dispatch(hl.dsp.window.tag({ window = w }))", "'tag' is required")
        self.refused("a.lua", "hl.dispatch(hl.dsp.exit(1))", "takes no argument")
        self.refused("a.lua", "hl.dispatch(hl.dsp.exec_cmd())", "needs an argument")
        self.refused("a.lua", "hl.dispatch(hl.dsp.exec_cmd({ cmd = 'kitty' }))", "takes no table")
        self.refused("a.lua", 'hl.dispatch(hl.dsp.window.tag("+x"))', "takes a table, not a string")
        self.assertEqual(self.found("a.lua", """
            hl.dispatch(hl.dsp.window.move({ x = 10, y = 20, exact = true, window = "address:0x1" }))
            hl.dispatch(hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = sel(w) }))
            hl.dispatch(hl.dsp.window.resize())
            hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = "x=y, (", window = "title:a, b=c)" }))
            hl.dispatch(hl.dsp.window.float({ action = on and "enable" or "disable" }))
            hl.bind("SUPER + Q", hl.dsp.window.close())
        """), [])

    def test_what_the_overlay_writes_passes(self):
        self.assertEqual(self.found("Dock.qml", r"""
            dockRoot.dispatchLua('hl.dsp.window.move({ workspace = ' + wsId + ', window = "address:' + a + '", follow = false })')
            dockRoot.dispatchLua('hl.dsp.window.tag({ tag = "-quickintosh-hidden", window = "address:' + a + '" })')
            dockRoot.dispatchLua('hl.dsp.window.close({window='+JSON.stringify('address:'+inst.address)+'})')
            dockRoot.dispatchLua('hl.dsp.exec_cmd(' + JSON.stringify(cmd) + ')')
            Hyprland.dispatch('hl.dsp.window.alter_zorder({ mode = "top", window = "address:' + a + '" })')
            Quickshell.execDetached(["hyprctl","eval","hl.dispatch(hl.dsp.dpms({ action = \"disable\" }))"])
            var lua = "hl.config({ decoration = { active_opacity = " + a + ", blur = " + root._luaTable(flat) + " } })\n"
                + "hl.window_rule({ name = \"q-@TS@\", match = { class = \".*\" }, opacity = \"" + a + " override\" })\n"
            cmd = "hyprshutdown -t 'Logging out...' || hyprctl dispatch 'hl.dsp.exit()'"
            console.warn("Theme: hyprctl responded: " + out)
        """), [])
        self.assertEqual(self.found("backend.py", """
def dispatch(expression):subprocess.run(['hyprctl','eval','hl.dispatch('+expression+')'],check=True)
dispatch('hl.dsp.workspace.toggle_special('+json.dumps(short,ensure_ascii=False)+')')
dispatch(f'hl.dsp.window.move({{workspace={active_ws},window={json.dumps("address:" + oaddr)},follow=false}})')
checks={k:shutil.which(k) for k in ['Hyprland','hyprctl','quickintosh','rice-shell']}
out = subprocess.run([shutil.which("hyprctl") or "hyprctl", "monitors", "-j"])
command: ['hyprctl','-j','hyprglass','status']
        """), [])

    def test_config_and_rule_tables(self):
        self.refused("a.lua", "hl.config({ general = { gap_inner = 4 } })", "unknown config key 'general.gap_inner'")
        self.refused("a.qml", 'var lua = "hl.config({ decoration = { blurr = " + t + " } })"', "unknown config key 'decoration.blurr'")
        self.refused("a.lua", 'hl.window_rule({ match = { klass = "kitty" }, floating = true })',
                     "no 'floating' here", "unknown match property 'klass'")
        self.refused("a.lua", 'hl.layer_rule({ match = { namespace = "x" }, blurr = true })', "no 'blurr' here")
        self.refused("a.lua", 'hl.monitor({ output = "eDP-1", resolution = "1920x1080" })', "no 'resolution' here")
        self.refused("a.lua", 'hl.bind("SUPER + A", function() end, { repeat_ = true })', "no bind option 'repeat_'")
        self.assertEqual(self.found("a.lua", """
            hl.config({ general = { gaps_in = 4, ["col.active_border"] = c }, plugin = { anything = { goes = 1 } }, input = tbl })
            hl.window_rule({ name = "x", match = { class = "^a$", title = "b" }, float = true, opacity = "1.0 1.0", tag = "+t" })
            hl.gesture({ fingers = 3, direction = "up", action = function() end })
        """), [])

    def test_object_fields(self):
        self.refused("a.lua", "for _, w in ipairs(hl.get_windows()) do\n    if w.minimized then return w.class end\nend",
                     "2: a window has no field 'minimized'")
        self.refused("a.lua", 'hl.on("window.open", function(win)\n    print(win.workspace.monitor.resolution)\nend)',
                     "a monitor has no field 'resolution'")
        self.refused("a.lua", "local m = hl.get_active_monitor()\nreturn m.w", "a monitor has no field 'w'")
        self.refused("a.lua", "return hl.get_active_workspace().windows_count", "a workspace has no field 'windows_count'")
        self.refused("a.qml", """command:['hyprctl','eval','for _,w in ipairs(hl.get_windows()) do if w.name=="x" then end end']""",
                     "a window has no field 'name'")
        self.assertEqual(self.found("a.lua", """
local function f()
    local w = hl.get_active_window()
    if not w or w.fullscreen > 0 then return w.workspace.name, w.monitor.active_workspace.id, w.at.x end
    local m = hl.get_monitor_at_cursor()
    for _, l in ipairs(hl.get_layers()) do print(l.namespace, l.keyboard_interactivity, l.monitor.name) end
end
local w = { nothing = 1 }
return w.nothing
        """), [])

    def test_hyprctl(self):
        self.refused("a.sh", "hyprctl dispatch workspace 2\n", "write the dispatcher as Lua")
        self.refused("a.sh", "hyprctl keyword general:gaps_in 4\n", "hyprctl keyword: Hyprland 0.57.2 has no such command")
        self.refused("a.sh", '"$HYPRCTL" setprop address:0x1 alpha 1\n', "hyprctl setprop")
        self.refused("a.sh", "hyprctl --batch 'reload ; configerror'\n", "hyprctl configerror:")
        self.refused("a.py", 'subprocess.run(["hyprctl", "keyword", "x", "1"])', "hyprctl keyword")
        self.refused("a.rs", 'Command::new("hyprctl").arg("activewindows").output()', "hyprctl activewindows")
        self.refused("a.rs", 'Command::new("hyprctl")\n    .args(["-j", "window"])', "hyprctl window:")
        self.refused("a.qml", "Hyprland.dispatch('workspace 2')", "this must be Lua")
        self.refused("a.sh", "hyprctl getoption general:gap_inner\n", "unknown option")
        self.refused("README.md", "Run `hyprctl keyword x 1` to set it.\n", "hyprctl keyword")
        self.refused("README.md", "Run `hyprctl dispatch workspace 2` to go there.\n", "write the dispatcher as Lua")
        self.assertEqual(self.found("README.md", "Every `hyprctl eval` and `hyprctl dispatch` empties the list.\n"), [])
        self.assertEqual(self.found("a.sh", "n=`hyprctl dispatch 'hl.dsp.exit()'` || true\n"), [])
        self.assertEqual(self.found("a.sh", """
# hyprctl is the client; hyprctl against the session
hyprctl -j monitors | jq .
"$HYPRCTL" --batch 'reload ; configerrors'
hyprctl dispatch 'hl.dsp.exit()'
hyprctl eval "hl.exec_cmd([==[$1]==])"
hyprctl getoption general:gaps_in
hyprctl hyprsunset temperature 4000
hyprctl setcursor MacTahoe-cursors 31
echo "hyprctl eval: $out" >&2
        """), [])
        self.assertEqual(self.found("README.md", "hyprctl talks to the compositor; hyprctl itself is fine.\n"), [])

    def test_the_record_holds_together(self):
        self.assertEqual(api.VERSION, "0.57.2")
        for name, spec in api.DISPATCHERS.items():
            fields = set(spec.get("fields", {}))
            used = set(spec.get("required", [])) | set(spec.get("enums", {})) | set(spec.get("runtime_enums", {}))
            for form in spec.get("forms", []):
                used |= set(form["needs"]) | set(form.get("also", []))
            self.assertLessEqual(used, fields, name)
        self.assertGreater(len(api.CONFIG), 300)
        self.assertGreater(len(api.API["keysyms"].split()), 2000)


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

    def paste_plain(self, target, wtype=True, active="kitty"):
        """Run paste-plain-text.sh; returns what was typed and what Hyprland was asked to do."""
        log = self.home / "calls"
        log.write_text("")
        self.stub("wl-paste", 'case "$*" in *--list-types*) echo text/html; echo text/plain ;; *) printf "<b>x</b>" ;; esac\n')
        self.stub("wl-copy", f"cat > {self.home}/clipboard\n")
        self.stub("wtype", f'echo "wtype $*" >> {log}\n' if wtype else "exit 1\n")
        self.stub("jq", f"echo {active}\n")
        qi = self.home / ".local/share/quickintosh/bin"
        qi.mkdir(parents=True, exist_ok=True)
        (qi / "hyprctl").write_text(f'#!/bin/sh\necho "hyprctl $*" >> {log}\n')
        (qi / "hyprctl").chmod(0o755)
        out = self.run_it("bash", REPO / "hypr/paste-plain-text.sh", *([target] if target else []))
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual((self.home / "clipboard").read_text(), "<b>x</b>")
        return [line for line in log.read_text().splitlines() if "activewindow" not in line]

    def test_paste_plain_text_types_what_the_keyboard_owner_takes(self):
        ctrl_v, ctrl_shift_v = ["wtype -M ctrl -k v -m ctrl"], ["wtype -M ctrl -M shift -k v -m shift -m ctrl"]
        self.assertEqual(self.paste_plain("terminal"), ctrl_shift_v)
        self.assertEqual(self.paste_plain("window"), ctrl_v)
        # A panel in front of a terminal: the panel has the keyboard, and takes Ctrl+V.
        self.assertEqual(self.paste_plain("panel"), ctrl_v)
        # Run by hand: the active window decides.
        self.assertEqual(self.paste_plain(None), ctrl_shift_v)
        self.assertEqual(self.paste_plain(None, active="firefox"), ctrl_v)

    def test_paste_plain_text_without_wtype_names_no_window_for_a_panel(self):
        (call,) = self.paste_plain("panel", wtype=False)
        self.assertIn('hl.dsp.send_shortcut({ mods = "CTRL", key = "v" })', call)
        self.assertNotIn("window", call)
        (call,) = self.paste_plain("terminal", wtype=False)
        self.assertIn('mods = "CTRL + SHIFT", key = "v", window = "address:" .. w.address', call)
        for lua in (self.paste_plain("panel", wtype=False) + self.paste_plain("window", wtype=False)):
            checker = api.Checker()
            checker.check_file(Path("paste.sh"), lua)
            self.assertEqual(checker.findings, [])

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

    def session(self):
        """A Hyprland that keeps its error list the way 0.57.2 does: a reload fills it, every eval
        and dispatch empties it. A line `-- ERROR: text` in an installed Lua file is an error."""
        live = self.home / ".config/quickintosh/hypr"
        live.unlink()
        live.mkdir()
        (self.home / "hypr/sig").mkdir(parents=True)
        (self.home / "hypr/sig/.socket.sock").write_text("")
        qi = self.home / ".local/share/quickintosh/bin"
        qi.mkdir(parents=True)
        (qi / "hyprctl").write_text(r"""#!/bin/sh
echo "$*" >> "$HOME/hyprctl.log"
load() { cat "$HOME"/.config/quickintosh/hypr/*.lua 2>/dev/null | sed -n 's/^-- ERROR: //p' > "$HOME/errors"; }
case "$1" in
    version) echo "Hyprland 0.57.2" ;;
    eval|dispatch) : > "$HOME/errors"; echo ok ;;
    reload) load; echo ok ;;
    configerrors) : > "$HOME/errors" ;;  # by now the shell has sent a dispatch
    --batch) [ "$2" = "reload ; configerrors" ] || { echo "unknown request"; exit 1; }
        load; printf 'ok\n\n\n'; cat "$HOME/errors" ;;
    *) echo "unknown request"; exit 1 ;;
esac
""")
        (qi / "hyprctl").chmod(0o755)
        return live

    def test_deploy_hypr_puts_the_old_config_back_when_the_new_one_has_errors(self):
        live = self.session()
        (live / "a.lua").write_text("-- old\n")
        out = self.deploy("hypr", {"hypr/a.lua": "-- new\n", "hypr/b.lua": "-- new file\n"})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("hyprland: reloaded", out.stdout)
        self.assertEqual((live / "a.lua").read_text(), "-- new\n")
        out = self.deploy("hypr", {"hypr/a.lua": "-- newer\n-- ERROR: a.lua:2: attempt to call a nil value\n",
                                   "hypr/b.lua": "-- new file\n", "hypr/c.lua": "-- another\n"})
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("a.lua:2: attempt to call a nil value", out.stderr)
        self.assertIn("previous config restored", out.stderr)
        self.assertEqual((live / "a.lua").read_text(), "-- new\n")
        self.assertFalse((live / "c.lua").exists())
        # The session ends on the restored files, with nothing left of the broken ones.
        self.assertEqual((self.home / "hyprctl.log").read_text().splitlines()[-1], "--batch reload ; configerrors")
        self.assertEqual((self.home / "errors").read_text(), "")

    def test_deploy_hypr_accepts_the_errors_the_old_config_had(self):
        live = self.session()
        (live / "a.lua").write_text("-- old\n-- ERROR: a.lua:2: unknown config key 'plugin.x'\n")
        same = "-- new\n\n-- ERROR: a.lua:3: unknown config key 'plugin.x'\n"
        out = self.deploy("hypr", {"hypr/a.lua": same})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("errors that were there before:\na.lua:3: unknown config key 'plugin.x'", out.stdout)
        self.assertEqual((live / "a.lua").read_text(), same)
        self.assertEqual((self.home / "errors").read_text(), "a.lua:3: unknown config key 'plugin.x'\n")
        # One more error than before is refused, and nothing changed is not a failure.
        out = self.deploy("hypr", {"hypr/a.lua": same + "-- ERROR: a.lua:4: no such dispatcher\n"})
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertEqual((live / "a.lua").read_text(), same)
        out = self.deploy("hypr", {"hypr/a.lua": same})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("none of them from this deploy", out.stdout)

    def test_deploy_hypr_goes_back_when_hyprland_does_not_answer_the_reload(self):
        live = self.session()
        (live / "a.lua").write_text("-- old\n")
        hyprctl = self.home / ".local/share/quickintosh/bin/hyprctl"
        hyprctl.write_text(hyprctl.read_text().replace("    --batch)", "    --batch) exit 1 ;;\n    --never)"))
        out = self.deploy("hypr", {"hypr/a.lua": "-- new\n"})
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("reload FAILED", out.stderr)
        self.assertEqual((live / "a.lua").read_text(), "-- old\n")
        self.assertEqual((self.home / "hyprctl.log").read_text().splitlines()[-1], "reload")

    # --- tools/smoke-live.sh, against a made-up laptop -------------------------------------

    DAEMONS = ("quickintosh-helperd", "quickintosh-ambientd", "sequoia-snap-rs", "tinycast-rs", "hyprsunset")
    SESSION = "0::/user.slice/user-1000.slice/session-2.scope\n"

    def smoke_process(self, pid, argv, cgroup=None):
        d = self.home / "proc" / str(pid)
        d.mkdir(parents=True)
        (d / "cmdline").write_bytes(b"\0".join(a.encode() for a in argv) + b"\0")
        (d / "cgroup").write_text(cgroup or self.SESSION)

    def smoke_socket(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        here = os.getcwd()
        os.chdir(path.parent)  # a socket path may be at most ~100 bytes
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
            s.bind(path.name)
            s.close()
        finally:
            os.chdir(here)

    def smoke_laptop(self):
        """A healthy session: every check of smoke-live.sh passes on it."""
        home, rt, sys_ = self.home, self.home / "run", self.home / "sys"
        self.env.update(XDG_RUNTIME_DIR=str(rt), SMOKE_PROC=str(home / "proc"), SMOKE_SYS=str(sys_), SMOKE_STRICT="1")
        self.env.pop("HYPRLAND_INSTANCE_SIGNATURE", None)
        rt.mkdir(mode=0o700)
        fake = home / "fake"
        fake.mkdir()
        source = (REPO / "plugin/macos-topbar-ceiling/macos_topbar_ceiling.cpp").read_text(encoding="utf-8")
        version = re.search(r'return \{"macos-topbar-ceiling",.*"([0-9][0-9.]*)"\};', source).group(1)
        (fake / "version").write_text("Hyprland 0.57.2 built from branch v0.57.2-b at commit abc (x).\nTag: v0.57.2, commits: 1\n")
        (fake / "errors").write_text("")
        (fake / "binds").write_text("bind\n\tflags: \n\tkey: Q\n\n" * 150)
        (fake / "plugins").write_text(f"\nPlugin macos-topbar-ceiling by Quickintosh:\n\tHandle: 55\n\tVersion: {version}\n\tDescription: x\n")
        qi = home / ".local/share/quickintosh/bin"
        qi.mkdir(parents=True)
        (qi / "hyprctl").write_text('''#!/bin/sh
echo "$*" >> "$HOME/hyprctl.log"
case "$*" in
    version) cat "$HOME/fake/version" ;;
    configerrors) cat "$HOME/fake/errors" ;;
    binds) cat "$HOME/fake/binds" ;;
    "getoption misc:allow_session_lock_restore") printf 'int: 1\\nset: true\\n' ;;
    "plugin list") cat "$HOME/fake/plugins" ;;
    "--batch reload ; configerrors") printf 'ok\\n\\n\\n'; cat "$HOME/fake/errors" ;;
    *) echo "unknown request"; exit 1 ;;
esac
''')
        (qi / "hyprctl").chmod(0o755)
        sig = rt / "hypr" / "abc_1_2"
        sig.mkdir(parents=True)
        (sig / ".socket.sock").write_text("")
        (sig / "hyprland.lock").write_text("100\nwayland-1\n")
        self.smoke_process(100, ["Hyprland"])
        overlay = str(home / ".local/share/quickintosh/overlay-quickintosh-source-custom")
        self.smoke_process(200, ["/nix/store/x/bin/quickshell", "-p", overlay, "--no-duplicate"])
        for i, name in enumerate(self.DAEMONS):
            self.smoke_process(300 + i, [str(home / ".local/bin" / name)])
        self.smoke_process(400, [str(home / ".local/bin/quickintosh-idled")],
                           "0::/user.slice/user-1000.slice/user@1000.service/app.slice/quickintosh-idled.service\n")
        self.smoke_process(500, ["sshd: someone"], "0::/user.slice/user-1000.slice/session-9.scope\n")
        for name in ("quickintosh-brightness.sock", "quickintosh-ambient/cmd.sock", "hypr/abc_1_2/.hyprsunset.sock"):
            self.smoke_socket(rt / name)
        (rt / "quickintosh-ipc").mkdir()
        for d in ("quickintosh-ipc", "quickintosh-ambient"):
            (rt / d).chmod(0o700)
        for name in ("quickintosh-helperd.lock", "quickintosh-fan-state.json", "quickintosh-ambient/state.json", "quickintosh-idled.lock"):
            (rt / name).write_text("{}")
        for name, value in (("class/powercap/intel-rapl:0/constraint_0_power_limit_uw", "22000000"),
                            ("class/powercap/intel-rapl:0/constraint_1_power_limit_uw", "30000000"),
                            ("devices/platform/hp-wmi/hwmon/hwmon7/pwm1_enable", "2"),
                            ("class/backlight/intel_backlight/brightness", "12000"),
                            ("class/backlight/intel_backlight/max_brightness", "24000")):
            (sys_ / name).parent.mkdir(parents=True, exist_ok=True)
            (sys_ / name).write_text(value + "\n")
        self.stub("systemctl", 'case "$*" in *is-active*) echo active ;; esac\n')
        self.stub("loginctl", f'echo "$*" >> {home}/loginctl.log\nprintf "Type=wayland\\nSeat=seat0\\nRemote=no\\n"\n')
        self.stub("busctl", 'echo \'o "/net/reactivated/Fprint/Device/0"\'\n')
        step = home / ".local/bin/brightness-send"
        step.parent.mkdir(parents=True, exist_ok=True)
        f = sys_ / "class/backlight/intel_backlight/brightness"
        step.write_text(f'#!/bin/sh\necho "$1" >> {home}/steps\necho $(( $(cat {f}) + ($1) * 900 )) > {f}\n')
        step.chmod(0o755)

    def smoke(self, *args):
        out = self.run_it("bash", REPO / "tools/smoke-live.sh", *args)
        failed = [line[6:] for line in out.stdout.splitlines() if line.startswith("FAIL  ")]
        self.assertEqual(out.returncode, 1 if failed else 0, out.stdout + out.stderr)
        self.assertNotIn("SKIP", out.stdout)
        self.assertEqual(out.stderr, "")
        return failed, out.stdout

    def test_smoke_passes_on_a_healthy_session_and_changes_nothing(self):
        self.smoke_laptop()
        failed, out = self.smoke()
        self.assertEqual(failed, [], out)
        self.assertIn("0 failed, 0 skipped", out)
        for name in self.DAEMONS + ("Quickshell",):
            self.assertIn(f"ok    {name} runs exactly once, in the graphical session", out)
        self.assertEqual((self.home / "loginctl.log").read_text(), "show-session 2 -p Type -p Seat -p Remote\n")
        # Looking only: no reload, no dispatch, no eval, no brightness step.
        asked = set((self.home / "hyprctl.log").read_text().splitlines())
        self.assertEqual(asked, {"version", "configerrors", "binds", "getoption misc:allow_session_lock_restore", "plugin list"})
        self.assertFalse((self.home / "steps").exists())
        self.assertEqual(self.run_it("bash", REPO / "tools/smoke-live.sh", "--help").returncode, 2)

    def test_smoke_reports_each_thing_that_is_wrong(self):
        home = self.home
        rt, sys_, fake = home / "run", home / "sys", home / "fake"
        rapl = sys_ / "class/powercap/intel-rapl:0/constraint_0_power_limit_uw"
        other = "0::/user.slice/user-1000.slice/session-9.scope\n"
        breakages = [
            (lambda: self.smoke_process(310, [str(home / ".local/bin/quickintosh-helperd")]), "quickintosh-helperd runs exactly once"),
            (lambda: shutil.rmtree(home / "proc/304"), "hyprsunset runs exactly once"),
            (lambda: self.smoke_process(311, ["hyprsunset"]), "hyprsunset runs exactly once"),
            (lambda: (home / "proc/303/cgroup").write_text(other), "tinycast-rs runs in the graphical session"),
            (lambda: (home / "proc/200/cgroup").write_text(other), "Quickshell runs in the graphical session"),
            (lambda: shutil.rmtree(home / "proc/200"), "Quickshell runs exactly once"),
            (lambda: [(home / f"proc/{pid}/cgroup").write_text("0::/user.slice/user-1000.slice/user@1000.service/x.service\n")
                      for pid in (100, 200, 300, 301, 302, 303, 304)], "the compositor runs in a login session"),
            (lambda: self.stub("loginctl", 'printf "Type=tty\\nSeat=\\nRemote=yes\\n"\n'), "the compositor's login session 2"),
            (lambda: (fake / "errors").write_text("hyprland.lua:39: unknown config key 'plugin.x'\n"), "config errors"),
            (lambda: (fake / "binds").write_text("bind\n\n" * 3), "key bindings"),
            (lambda: (fake / "plugins").write_text("no plugins loaded\n"), "plugin macos-topbar-ceiling"),
            (lambda: (fake / "plugins").write_text("\nPlugin macos-topbar-ceiling by Q:\n\tHandle: 1\n\tVersion: 0.0.1\n"), "plugin macos-topbar-ceiling"),
            (lambda: (fake / "version").write_text("Hyprland 0.58.0 built from branch x at commit y (z).\n"), "Hyprland version"),
            (lambda: (rt / "quickintosh-brightness.sock").unlink(), "brightness socket of helperd"),
            (lambda: (rt / "quickintosh-ipc").chmod(0o755), "Tinycast IPC directory"),
            (lambda: (rt / "quickintosh-ambient/state.json").chmod(0o666), "ambientd state"),
            (lambda: rapl.write_text("28000000\n"), "RAPL long-term limit (PL1)"),
            (lambda: rapl.write_text("\n"), "RAPL long-term limit (PL1)"),
            (lambda: (sys_ / "devices/platform/hp-wmi/hwmon/hwmon7/pwm1_enable").write_text("1\n"), "fan mode"),
            (lambda: (sys_ / "module/ec_sys/parameters").mkdir(parents=True) or
             (sys_ / "module/ec_sys/parameters/write_support").write_text("Y\n"), "EC write access"),
            (lambda: self.stub("busctl", 'echo "Call failed: The name is not activatable" >&2; exit 1\n'), "fprintd"),
            (lambda: self.stub("systemctl", 'case "$*" in *idled*) echo inactive; exit 3 ;; *is-active*) echo active ;; esac\n'),
             "quickintosh-idled.service"),
            (lambda: self.stub("systemctl", 'case "$*" in *list-units*) echo "quickintosh-x.service loaded failed failed X" ;; *) echo active ;; esac\n'),
             "failed user units"),
        ]
        for i, (break_it, wanted) in enumerate(breakages):
            shutil.rmtree(home)
            home.mkdir()
            self.bin.mkdir()
            self.smoke_laptop()
            break_it()
            failed, out = self.smoke()
            self.assertEqual(failed, [wanted], f"breakage {i}\n{out}")

    def test_smoke_without_a_session(self):
        self.smoke_laptop()
        (self.home / "fake/version").unlink()
        failed, out = self.smoke()
        self.assertEqual(failed[0], "Hyprland session", out)
        self.assertIn("Quickshell runs in the graphical session", failed)

    def test_smoke_active_reloads_and_steps_the_backlight_back(self):
        self.smoke_laptop()
        light = self.home / "sys/class/backlight/intel_backlight/brightness"
        failed, out = self.smoke("--active")
        self.assertEqual(failed, [], out)
        self.assertIn("--batch reload ; configerrors", (self.home / "hyprctl.log").read_text())
        self.assertEqual(((self.home / "steps").read_text().split(), light.read_text().strip()), (["+1", "-1"], "12000"))
        # At full brightness: down first, then back up.
        (self.home / "steps").unlink()
        light.write_text("24000\n")
        failed, out = self.smoke("--active")
        self.assertEqual((failed, (self.home / "steps").read_text().split(), light.read_text().strip()), ([], ["-1", "+1"], "24000"), out)
        # A reload that brings errors, and a helperd that does not react.
        (self.home / "fake/errors").write_text("macos-keys.lua:5: attempt to call a nil value\n")
        (self.home / ".local/bin/brightness-send").write_text("#!/bin/sh\nexit 0\n")
        failed, out = self.smoke("--active")
        self.assertEqual(failed, ["config errors after a reload", "brightness step"], out)
        self.assertIn("attempt to call a nil value", out)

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


class Brightness(unittest.TestCase):
    """overlay/tools/brightness.py: a polled read inside the cache window must not write the
    file back. quickintosh-helperd publishes key presses without the lock, and a rewrite of the
    older value would undo one."""

    TOOL = REPO / "overlay/tools/brightness.py"

    def get(self, runtime):
        env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime))
        return subprocess.run([sys.executable, str(self.TOOL), "get"], env=env, capture_output=True, text=True, timeout=20)

    def publish(self, runtime, **extra):
        state = Path(runtime) / "quickintosh-brightness"
        state.mkdir(mode=0o700)
        value = {"available": True, "value": 55.5, "backend": "backlight", "at": time.time(), **extra}
        (state / "value.json").write_text(json.dumps(value) + "\n")
        return state / "value.json", value

    def test_a_cached_get_leaves_the_file_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache, published = self.publish(tmp)
            before = (cache.stat().st_ino, cache.stat().st_mtime_ns, cache.read_bytes())
            time.sleep(0.05)
            result = self.get(tmp)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout), published)
            self.assertEqual((cache.stat().st_ino, cache.stat().st_mtime_ns, cache.read_bytes()), before)

    def test_the_automatic_flag_survives_a_cached_get(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, ambient = self.publish(tmp, automatic=True)
            self.assertEqual(json.loads(self.get(tmp).stdout), ambient)


if __name__ == "__main__":
    unittest.main()
