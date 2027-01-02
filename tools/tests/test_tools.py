"""Unit tests for the Python and CLI helpers. Run by tools/verify-offline.sh."""
import contextlib
import datetime
import importlib.util
import io
import glob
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


class Sounds(unittest.TestCase):
    def test_every_sound_is_plain_pcm(self):
        # Qt's QSoundEffect refuses WAVE_FORMAT_EXTENSIBLE, which macOS tools like to write.
        for path in (REPO / "sounds").glob("*.wav"):
            data = path.read_bytes()
            at = data.index(b"fmt ") + 8
            self.assertEqual(data[at:at + 2], b"\1\0", path.name)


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

    def test_ref_with_a_newer_version(self):
        text = f"{store('a', 'python3-3.14.7-env')} {store('b', 'python3-3.14.7-env')}"
        c, d = store("c", "python3-3.14.10-env"), store("d", "python3-3.15.0-env")
        self.assertEqual(self.run_it(text, {c, d}, ref=f"{c} {d}"), (0, f"{c} {d}"))
        (self.dir / "dst").unlink()
        self.assertEqual(self.run_it(text, {c, d}, ref=c), (1, None))  # which one is it?
        self.assertEqual(self.run_it(text, {c}, ref=store("c", "python3-3.14.10")), (1, None))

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

    def test_a_property_set_twice(self):
        self.assertEqual(self.lines("Item {\n gray: true\n visible: a ? b : c\n gray: true\n}"), [4])
        self.assertEqual(self.lines("Item {\n font.bold: true; font.bold: false\n Item { font.bold: true }\n}"), [2])
        self.assertEqual(self.lines("Item {\n property var a: ({\n b: 1\n })\n Item {\n b: 1\n }\n Item {\n b: 1\n }\n}"), [])
        self.assertEqual(self.lines("Item {\n anchors {\n top: a\n top: b\n }\n}"), [4])
        self.assertEqual(self.lines("Item {\n x: a ?\n b : c\n y: a ?\n b : c\n}"), [])
        self.assertEqual(self.lines("var a = {\n b: 1,\n c: {\n b: 2 } }"), [])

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

    def test_a_handler_set_twice(self):
        self.assertEqual(self.lines("Item {\nComponent.onCompleted: a()\nItem {}\nComponent.onCompleted: { b() }\n}"), [4])
        self.assertEqual(self.lines("Item { id: a\nonTapped: b(); onTapped: c() }"), [2])
        for fine in ("Item {\nComponent.onCompleted: a()\nItem { Component.onCompleted: b() }\n}",
                     "Item {\nItem { onTapped: a() }\nItem { onTapped: a() }\n}",
                     "Item {\nonTapped: a()\n// onTapped: b()\nComponent.onCompleted: c()\nComponent.onDestruction: d()\n}"):
            self.assertEqual(self.lines(fine), [], fine)

    def test_a_property_that_hides_a_function(self):
        self.assertEqual(self.lines("Item {\nproperty var status: null\nfunction status(d) { return d }\n}"), [3])
        self.assertEqual(self.lines("Item {\nfunction status(d) { return d }\nproperty alias status: x.y\n}"), [2])
        for fine in ("Item {\nproperty var status\nItem { function status() {} }\n}",   # another object
                     "Item {\nItem { property int x: 1 }\nfunction x() {}\n}",
                     "Item {\nproperty var status\n// function status() {}\n}",
                     "Item {\nproperty var state2\nfunction refresh() { const status = 1 }\n}"):
            self.assertEqual(self.lines(fine), [], fine)

    def test_javascript_that_qt_does_not_have(self):
        for bad in ("Item {\nproperty var x: list.flatMap(a => a)\n}", "Item {\nfunction f() { cache[k] ||= [] }\n}",
                    "const a = 1\nconst b = text.replaceAll('a', 'b')", "Item {\nproperty var x: Object.fromEntries(y)\n}"):
            self.assertEqual(self.lines(bad), [2], bad)
        for fine in ("property var x: [].concat(...list.map(a => a))", "property bool x: a || b == c",
                     "property bool x: a ?? b", "// list.flatMap(a)", "text: 'a.flat() ||= b'"):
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
        self.stub("uname", "echo Linux\n")  # deploy.sh stops elsewhere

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
        player.symlink_to(self.stub("fake-playerctl", f'echo x >> {self.home}/asked\n'
                                    'printf "Paused\\tNobody\\tA browser tab\\nPlaying\\t%s\\t%s\\nPlaying\\tC\\tD\\n" '
                                    '"$(cat "$HOME/artist")" "$(cat "$HOME/title")"\n'))
        (self.home / "artist").write_text("A&B")
        (self.home / "title").write_text("ñ" * 58 + "&&&&<b>")
        out = self.run_it("bash", REPO / "hypr/lock-nowplaying.sh").stdout
        import xml.etree.ElementTree as ET
        text = ET.fromstring(out.strip()).text
        self.assertTrue(text.startswith("♫  A&B — ñ"), text)
        self.assertTrue(text.endswith("…"), text)
        self.assertEqual((self.home / "asked").read_text(), "x\n")  # one process per tick
        (self.home / "artist").write_text("")
        (self.home / "title").write_text("Only <title>")
        self.assertEqual(self.run_it("bash", REPO / "hypr/lock-nowplaying.sh").stdout,
                         '<span weight="medium">♫  Only &lt;title&gt;</span>\n')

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

    @unittest.skipIf(subprocess.run(["bash", "-c", "((BASH_VERSINFO[0] >= 4))"]).returncode, "the bash of macOS is too old")
    def test_cooler_boost_gives_the_mode_back(self):
        folder = self.home / ".config/quickintosh"
        cfg, state = folder / "fan-curve.json", self.home / "quickintosh-power-mode"
        (folder / "hypr").mkdir(exist_ok=True)
        for name in ("fan-control.sh", "fan-boost.sh", "power-profile.sh"):
            if not (folder / "hypr" / name).exists():
                (folder / "hypr" / name).symlink_to(REPO / "hypr" / name)

        def run(name, *args):
            out = self.run_it("bash", folder / "hypr" / name, *args)
            self.assertEqual(out.returncode, 0, out.stderr)
            return out.stdout.strip()

        def mode():
            data = json.loads(cfg.read_text())
            return data["mode"], data["manual_percent"]

        cfg.write_text('{"mode": "auto", "manual_percent": null, "ec": {"enabled": false}}')
        run("power-profile.sh", "set", "power-saver")
        for turn in ("toggle", "max"):
            run("fan-boost.sh", turn)
            run("fan-boost.sh", "max")  # twice is no other mode to go back to
            self.assertEqual(mode(), ("max", 100))
            run("fan-boost.sh", "off")
            self.assertEqual((mode(), run("power-profile.sh", "get")), (("silent", None), "power-saver"))
        run("fan-control.sh", "35")
        run("fan-boost.sh", "toggle")
        run("fan-boost.sh", "toggle")
        self.assertEqual(mode(), ("manual", 35))
        cfg.write_text('{"mode": "Quiet", "manual_percent": null, "curves": {"quiet": []}, "ec": {"enabled": false}}')
        run("fan-boost.sh", "max")
        run("fan-boost.sh", "off")
        self.assertEqual(mode(), ("Quiet", None), "a curve of one's own")
        # Another energy mode ends it: nothing is left to go back to.
        run("fan-boost.sh", "max")
        run("power-profile.sh", "set", "performance")
        run("fan-boost.sh", "off")
        self.assertEqual((mode(), "before_boost" in json.loads(cfg.read_text())), (("performance", None), False))
        # A configuration from before this was written down.
        cfg.write_text('{"mode": "max", "manual_percent": 100, "ec": {"enabled": false}}')
        run("fan-boost.sh", "off")
        self.assertEqual(mode(), ("auto", None))
        # The energy mode after a restart is the one in force.
        for fan, wanted in (("silent", "power-saver"), ("performance", "performance"), ("balanced", "balanced"), ("40", "balanced"), ("silent", "power-saver")):
            state.unlink(missing_ok=True)
            run("fan-control.sh", fan)
            self.assertEqual((run("power-profile.sh", "get"), state.read_text().strip()), (wanted, wanted))
        state.unlink()
        run("fan-boost.sh", "max")
        self.assertEqual(run("power-profile.sh", "get"), "power-saver")
        state.unlink()
        cfg.unlink()
        self.assertEqual(run("power-profile.sh", "get"), "balanced")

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

    def test_lock_shows_what_settings_says(self):
        settings = self.home / ".config/quickintosh"
        (settings / "core").mkdir()
        def lock(lockscreen, network=True):
            (settings / "shell-config.json").write_text(json.dumps({"lockscreen": lockscreen}))
            (settings / "core/settings-preferences.json").write_text(json.dumps({"profile": {"showLockNetwork": network}}))
            self.assertEqual(self.lock(f"cp {self.home}/quickintosh-lock-* {self.home}/seen/ 2>/dev/null; exit 0")[0].returncode, 0)
            found = {p.name.removeprefix("quickintosh-lock-"): p.read_text().replace("&apos;", "&#39;") for p in (self.home / "seen").iterdir()}
            for p in (self.home / "seen").iterdir():
                p.unlink()
            return {k: v for k, v in found.items() if k not in ("active", "screen.lock", "language")}
        (self.home / "seen").mkdir()
        self.assertEqual(lock({"showOwnerMessage": True, "ownerMessage": "Call <me> & \"Bo\"\n'now'"}, False),
                         {"message": "Call &lt;me&gt; &amp; &quot;Bo&quot; &#39;now&#39;\n", "no-network": ""})
        self.assertEqual(lock({"showOwnerMessage": False, "ownerMessage": "x", "showMediaPlayer": False}), {"no-player": ""})
        self.assertEqual(lock({}), {})

    def test_lock_clock_has_the_hours_of_the_menu_bar(self):
        own = self.home / ".config/hypr/hyprlock.conf"
        own.parent.mkdir(parents=True, exist_ok=True)
        stock = (REPO / "hypr/hyprlock.conf").read_text(encoding="utf-8")
        seen = self.home / "seen"
        def lock(clock, conf=stock, end="exit 0"):
            own.write_text(conf, encoding="utf-8")
            seen.write_text("")
            (self.home / ".config/quickintosh/shell-config.json").write_text(json.dumps({"topbar": clock}))
            runs = self.lock(f'echo "args $*" >> {seen}; [ -z "${{2:-}}" ] || cat "$2" >> {seen}; {end}')[1]
            self.assertFalse((self.home / "quickintosh-hyprlock.conf").exists())
            return seen.read_text(encoding="utf-8"), runs
        self.assertEqual([lock(c)[0] for c in ({}, {"clockFormat": "ddd d MMM HH:mm"}, {"clockFormat": 5})], ["args \n"] * 3)
        self.assertEqual(lock({"clockFormat": "h:mm AP"}, "general {\n}\n")[0], "args \n", "a clock of one's own stays")
        text = lock({"clockFormat": "ddd d MMM h:mm AP"})[0]
        self.assertTrue(text.startswith(f"args --config {self.home}/quickintosh-hyprlock.conf\n"), text[:200])
        changed = [(a, b) for a, b in zip(stock.splitlines(), text.splitlines()[1:], strict=True) if a != b]
        self.assertEqual(len(changed), 1)
        self.assertIn("$TIME", changed[0][0])
        command = re.fullmatch(r" *text = cmd\[update:2000\] (.*)", changed[0][1])[1]
        shown = subprocess.run(["sh", "-c", command], capture_output=True, text=True, check=True).stdout
        self.assertRegex(shown, r'^<span weight="bold" letter_spacing="-2560">([1-9]|1[0-2]):[0-5]\d</span>\n$')
        # After a crash: the file as it is.
        text, runs = lock({"clockFormat": "h:mm AP"}, end="exit 1")
        self.assertEqual((runs, text.count("args --config"), text.count("args \n")), (3, 1, 2))

    def test_lock_speaks_the_language_of_the_shell(self):
        own, seen = self.home / ".config/hypr/hyprlock.conf", self.home / "seen"
        own.parent.mkdir(parents=True, exist_ok=True)
        stock = (REPO / "hypr/hyprlock.conf").read_text(encoding="utf-8")
        own.write_text(stock, encoding="utf-8")
        def lock(language, system="en_US.UTF-8", **topbar):
            self.env.update(LANG=system, LC_ALL="", LC_MESSAGES="")
            seen.write_text("")
            (self.home / ".config/quickintosh/shell-config.json").write_text(json.dumps({"general": {"language": language}, "topbar": topbar}))
            self.lock(f'[ -z "${{2:-}}" ] || cat "$2" > {seen}; cat {self.home}/quickintosh-touchid-status > {self.home}/hint; exit 0')
            return seen.read_text(encoding="utf-8"), (self.home / "hint").read_text(encoding="utf-8"), (self.home / "quickintosh-lock-language").read_text().strip()
        english = '<span weight="medium">Touch ID or Enter Password</span>\n'
        self.assertEqual(lock("en", "es_ES.UTF-8"), ("", english, "en"))
        self.assertEqual(lock("", "de_DE.UTF-8"), ("", english, "en"))
        for language, system, want, password, again in (("es", "en_US.UTF-8", "es", "Introducir contraseña", "Inténtalo de nuevo"),
                                                        ("", "pt_BR.UTF-8", "pt", "Digite a senha", "Tente novamente")):
            text, hint, code = lock(language, system)
            changed = [b for a, b in zip(stock.splitlines(), text.splitlines(), strict=True) if a != b]
            self.assertEqual((code, len(changed)), (want, 3))
            self.assertIn(f">{password}</span>", changed[0])
            self.assertIn(f">{again} ($ATTEMPTS)</span>", changed[1])
            self.assertIn(hint.strip(), changed[2])
            self.assertNotEqual(hint, english)
        # With a 12-hour clock too.
        text = lock("es", clockFormat="h:mm AP")[0]
        self.assertEqual(len([a for a, b in zip(stock.splitlines(), text.splitlines(), strict=True) if a != b]), 4)

    def test_lock_ends_for_the_shell_at_once(self):
        """The shell waits for that file to go: before the steps that may take long."""
        flag = self.home / "quickintosh-lock-active"
        ambient = self.home / ".local/bin/quickintosh-ambientd"
        ambient.parent.mkdir(parents=True, exist_ok=True)
        ambient.write_text(f"#!/bin/sh\n[ -e {flag} ] && echo still > {self.home}/late || echo gone > {self.home}/late\n")
        ambient.chmod(0o755)
        self.assertEqual(self.lock(f"[ -e {flag} ] && echo up > {self.home}/up; exit 0")[0].returncode, 0)
        self.assertEqual(((self.home / "up").read_text(), (self.home / "late").read_text()), ("up\n", "gone\n"))

    def test_lock_wallpaper(self):
        config, link = self.home / ".config/quickintosh/shell-config.json", self.home / ".cache/quickintosh/lock-wallpaper"
        def lock(name, wait=None):
            path = self.home / name
            if not path.exists():  # a new time of change makes it another picture
                path.write_text("x")
            config.write_text(json.dumps({"wallpaper": {"path": str(path)}}))
            self.assertEqual(self.lock("exit 0")[0].returncode, 0)
            if wait:  # the picture is made beside the lock, for the next one
                end = time.monotonic() + 10
                while not list(link.parent.glob(wait)) and time.monotonic() < end:
                    time.sleep(.02)
                self.assertEqual(self.lock("exit 0")[0].returncode, 0)
            return Path(os.readlink(link))
        self.stub("timeout", 'shift 3; exec "$@"\n')
        self.stub("ffmpeg", f'echo run >> {self.home}/ffmpeg; for out; do :; done; echo png > "$out"\n')
        self.assertEqual(lock("A picture.JPG").name, "A picture.JPG")
        still = lock("a film.mp4", wait="lock-still-*.png")
        self.assertRegex(still.name, r"^lock-still-\d+\.png$")
        self.assertEqual(lock("a film.mp4"), still)
        self.assertEqual((self.home / "ffmpeg").read_text(), "run\n", "made once")
        self.stub("ffmpeg", f"echo run >> {self.home}/ffmpeg; exit 1\n")
        self.assertEqual(lock("broken.webm", wait="*.failed"), still, "the picture of before, never the video")
        self.assertEqual(lock("broken.webm"), still)
        self.assertEqual((self.home / "ffmpeg").read_text(), "run\nrun\n", "tried once")
        self.assertEqual([p.name for p in link.parent.glob("*.new")], [])
        # One that never ends keeps nobody waiting.
        self.stub("ffmpeg", f"echo $$ > {self.home}/pid; exec sleep 20\n")
        began = time.monotonic()
        self.assertEqual(lock("slow.webm"), still)
        self.assertLess(time.monotonic() - began, 5)
        while not (self.home / "pid").exists() and time.monotonic() - began < 10:
            time.sleep(.02)
        os.kill(int((self.home / "pid").read_text()), 9)
        # The picture that a lock shows stays until the next one has its own.
        gate = self.home / "gate"
        self.stub("ffmpeg", f'for out; do :; done; while [ ! -e {gate} ]; do sleep .05; done; echo png > "$out"\n')
        self.assertEqual(lock("next.mp4"), still)
        gate.touch()
        end = time.monotonic() + 10
        while len(list(link.parent.glob("lock-still-*.png"))) < 2 and time.monotonic() < end:
            time.sleep(.02)
        time.sleep(.1)
        self.assertTrue(link.exists())
        # The shell asks for the picture when the wallpaper changes. That locks nothing.
        self.stub("ffmpeg", 'for out; do :; done; echo png > "$out"\n')
        path = self.home / "new.heic"
        path.write_text("x")
        config.write_text(json.dumps({"wallpaper": {"path": str(path)}}))
        (self.home / "calls").write_text("")
        self.assertEqual(self.run_it("bash", REPO / "hypr/lock-screen.sh", "--picture").returncode, 0)
        self.assertEqual((self.home / "calls").read_text(), "")
        self.assertRegex(os.readlink(link), r"lock-still-\d+\.png$")
        self.assertNotEqual(Path(os.readlink(link)), still)
        self.assertIn('grep -q -e "= --picture"', (REPO / "overlay/shell.qml").read_text())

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
        shutil.copy(REPO / "tools/check-overlay-fit.py", repo / "tools/check-overlay-fit.py")
        for name, text in files.items():
            path = repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
            path.chmod(0o755 if name.endswith(".sh") else 0o644)
        # BSD install (macOS) has no -D.
        self.stub("install", 'mode=644\nwhile [ $# -gt 2 ]; do case "$1" in -*m*) mode="${1##*m}" ;; esac; shift; done\n'
                             'mkdir -p "$(dirname "$2")" && rm -f "$2" && cp "$1" "$2" && chmod "$mode" "$2"\n')
        return self.run_it("bash", repo / "tools/deploy.sh", target)

    def test_an_update_keeps_the_light_look_of_gtk(self):
        dark = {"gtk-3.0/gtk.css": '@import url("/theme/MacTahoe-Dark/gtk-3.0/gtk.css");\n',
                "gtk-3.0/settings.ini": "gtk-theme-name=MacTahoe-Dark\ngtk-icon-theme-name=MacTahoe-dark\ngtk-application-prefer-dark-theme=true\ngtk-font-name=New 10\n"}
        config = self.home / ".config"
        self.assertEqual(self.deploy("config", {f"config/{name}": text for name, text in dark.items()}).returncode, 0)
        self.assertEqual({name: (config / name).read_text() for name in dark}, dark)
        for name, text in dark.items():
            (config / name).write_text(text.replace("Tahoe-Dark", "Tahoe-Light").replace("New", "Old"))
        self.assertEqual(self.deploy("config", {f"config/{name}": text for name, text in dark.items()}).returncode, 0)
        self.assertEqual((config / "gtk-3.0/gtk.css").read_text(), dark["gtk-3.0/gtk.css"].replace("Dark", "Light"))
        self.assertEqual((config / "gtk-3.0/settings.ini").read_text(), "gtk-theme-name=MacTahoe-Light\ngtk-icon-theme-name=MacTahoe-light\ngtk-application-prefer-dark-theme=false\ngtk-font-name=New 10\n")

    def test_deploy_stays_off_the_mac(self):
        self.stub("uname", "echo Darwin\n")
        for target in ("all", "sounds"):
            out = self.deploy(target, {"sounds/a.wav": "x"})
            self.assertEqual(out.returncode, 2)
            self.assertIn("on the laptop", out.stderr)
        self.assertFalse((self.home / ".local").exists())
        self.assertEqual(self.deploy("version", {"VERSION": "1.0.0"}).returncode, 0)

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

    def test_overlay_that_does_not_fit_is_not_installed(self):
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        base = {
            "services/qmldir": "singleton Theme 1.0 Theme.qml\nsingleton Pads Pads.qml\n",
            "services/Theme.qml": "QtObject {}", "services/Pads.qml": "QtObject {}",
            "ui/Broken.qml": "import qs.gone.before\nItem {}",  # their own trouble
            "ui/Bar.qml": "import qs.services\n// Pads\nItem { color: Theme.x }",
        }
        for name, text in base.items():
            (live / name).parent.mkdir(parents=True, exist_ok=True)
            (live / name).write_text(text)

        def deploy(files):
            return self.deploy("overlay", files)
        # Pads is only a word in a comment: dropping it from the qmldir is fine.
        ours = {"overlay/services/qmldir": "singleton Theme 1.0 Theme.qml\n", "overlay/ui/New.qml": "import qs.services\nItem {}"}
        out = deploy(ours)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertTrue((live / "ui/New.qml").exists())
        for name, text, wanted in (
            ("ui/Pad.qml", "import qs.services\nItem { x: Pads.n }", "Pads is missing, used by ui/Pad.qml"),
            ("services/Theme.qml", None, "Theme is Theme.qml, which is not there"),
        ):
            (live / "services/qmldir").write_text(base["services/qmldir"])
            if text is None:
                (live / name).unlink()
                (live / "services/qmldir").write_text("singleton Pads Pads.qml\n")
                (live / "ui/Pad.qml").unlink()
            else:
                (live / name).write_text(text)
            out = deploy({**ours, "overlay/ui/New.qml": "newer"})
            self.assertEqual(out.returncode, 1, out.stdout)
            self.assertIn(wanted, out.stderr)
            self.assertNotEqual((live / "ui/New.qml").read_text(), "newer")
        self.env["DEPLOY_ANY_BASE"] = "1"
        self.assertEqual(deploy({**ours, "overlay/ui/New.qml": "newer"}).returncode, 0)
        self.assertEqual((live / "ui/New.qml").read_text(), "newer")
        fit = load(REPO / "tools/check-overlay-fit.py")
        with tempfile.TemporaryDirectory() as d:
            Path(d, "A.qml").write_text("import qs.nowhere.at.all\nItem {}")
            self.assertEqual(fit.check(self.home / "stubs", d), ["A.qml: imports qs.nowhere.at.all, which is not there"])
        # A new file beside a qmldir is a type only once the qmldir lists it.
        for old, listing, wanted in (
            ("// New {\nItem {}", "", []),
            ("Item { New { } }", "", ["ui/qmldir: New is missing, used by ui/Old.qml"]),
            ("Item { New { } }", "New New.qml\n", []),
        ):
            with tempfile.TemporaryDirectory() as d:
                folder = Path(d, "ui")
                folder.mkdir()
                (folder / "qmldir").write_text("Old Old.qml\n" + listing)
                (folder / "New.qml").write_text("Item {}")
                (folder / "Old.qml").write_text(old)
                self.assertEqual(fit.check(self.home / "stubs", d), wanted)

    def rerun(self, *args):
        return self.run_it("bash", self.home / "repo/tools/deploy.sh", *args)

    def updated_quickintosh(self):
        """A live tree made from an older Quickintosh than the installed one, and an overlay for the new one."""
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        bundle = self.home / "generation/2"
        for root, files in ((live, {"ui/Bar.qml": "old bar", "ui/Gone.qml": "old", "services/A.qml": "ours, before"}),
                            (bundle / "shell", {"ui/Bar.qml": "new bar", "services/A.qml": "upstream", "next/B.qml": "new"})):
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)
        (bundle / "shell/Link.qml").symlink_to("ui/Bar.qml")
        (bundle / "shell/ui").chmod(0o555)
        self.addCleanup((bundle / "shell/ui").chmod, 0o755)
        state = self.home / ".local/state/quickintosh-arch/installation.json"
        state.parent.mkdir(parents=True)
        state.write_text(json.dumps({"bundle": str(bundle)}))
        if not shutil.which("jq", path=self.env["PATH"]):
            self.stub("jq", f"echo {bundle}\n")
        return live, {"VERSION": "0.7.0\n", "overlay/services/A.qml": "import qs.next\nItem {}", "overlay/ui/New.qml": "Item {}"}

    @staticmethod
    def files_in(root):
        return {str(p.relative_to(root)): p.read_text() for p in root.rglob("*") if p.is_file()}

    def test_a_newer_quickintosh_gets_a_new_live_tree_and_rollback_the_old_one(self):
        live, ours = self.updated_quickintosh()
        self.assertEqual(self.deploy("overlay", {"VERSION": "0.6.2\n", "overlay/ui/Bar.qml": "our bar"}).returncode, 0)
        first = self.rerun("history").stdout.split()[0]
        (self.home / "repo/overlay/ui/Bar.qml").unlink()
        before = self.files_in(live)
        self.assertEqual(before["ui/Bar.qml"], "our bar")
        out = self.deploy("overlay", ours)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("built anew", out.stdout)
        after = {"ui/Bar.qml": "new bar", "Link.qml": "new bar", "next/B.qml": "new",
                 "services/A.qml": "import qs.next\nItem {}", "ui/New.qml": "Item {}"}
        self.assertEqual(self.files_in(live), after)
        self.assertEqual((self.home / "generation/2/shell/services/A.qml").read_text(), "upstream")
        # The next deploy finds a tree that fits, and leaves it.
        out = self.deploy("overlay", {**ours, "overlay/ui/New.qml": "Item { x: 1 }"})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertNotIn("built anew", out.stdout)
        self.assertEqual(self.rerun("rollback").returncode, 0)
        self.assertEqual(self.files_in(live), after)
        # Back over the switch, forward again, and all the way to before the first deploy.
        stamps = [line.split()[0] for line in self.rerun("history").stdout.splitlines()]
        out = self.rerun("rollback", stamps[2])
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(self.files_in(live), before)
        self.assertEqual(self.rerun("rollback").returncode, 0)
        self.assertEqual(self.files_in(live), after)
        self.assertEqual(self.rerun("rollback", first).returncode, 0)
        self.assertEqual(self.files_in(live), {**before, "ui/Bar.qml": "old bar"})
        self.assertEqual([p.name for p in live.parent.iterdir() if ".bq-" in p.name], [])

    QUICKINTOSH = (
        "#!/bin/bash\nexport QUICKINTOSH_BOOT_QS=/nix/store/q-shell/bin/qs\nif [ \"${1:-}\" = boot-screen ]; then\n"
        "  splash=(/nix/store/q-shell/bin/qs -p /nix/store/s-quickintosh-source-1/BootScreen.qml --no-duplicate)\nfi\n"
        "case \"${1:-}\" in\n  list|log)\n    exec /nix/store/q-shell/bin/qs -p /nix/store/s-quickintosh-source-1 \"$@\"\n    ;;\nesac\n"
        "exec /nix/store/q-shell/bin/qs -p /nix/store/s-quickintosh-source-1 \"$@\"\n")
    LAUNCHER = (
        "def main(name, data, bundle, host, env):\n    if name=='session':\n"
        "        command=graphics_command([str(bundle/'runtime/bin/start-hyprland'),'--path',\n"
        "                                  str(bundle/'runtime/bin/Hyprland'),'--'],data)\n"
        "        if data.get('platform') and Path(host+'kdeconnect-cli').is_file():\n            pass\n"
        "        agent=bundle/'runtime/libexec/polkit-gnome-authentication-agent-1'\n"
        "        if agent.is_file():subprocess.Popen([str(agent)],env=env,start_new_session=True)\n"
        "    target=bundle/'runtime/bin'/name\n")

    def test_what_starts_the_shell_is_made_from_the_installed_quickintosh(self):
        live, ours = self.updated_quickintosh()
        bundle, root = self.home / "generation/2", live.parent
        for name, text in (("runtime/bin/quickintosh", self.QUICKINTOSH), ("arch/launcher.py", self.LAUNCHER)):
            (bundle / name).parent.mkdir(parents=True, exist_ok=True)
            (bundle / name).write_text(text)
        (root / "launcher.py").write_text("old launcher")
        ours["tools/make-launchers.py"] = (REPO / "tools/make-launchers.py").read_text()
        out = self.deploy("overlay", ours)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        start, launcher = root / "bin/quickintosh-overlay", root / "launcher.py"
        self.assertTrue(os.access(start, os.X_OK) and os.access(launcher, os.X_OK))
        self.assertEqual(start.read_text().count(f'qs -p {live} "$@"'), 2)
        # Memory settings for the shell, not for each `list` and `log`.
        self.assertRegex(start.read_text(), r'esac\nexport MALLOC_CONF="\$\{MALLOC_CONF:-narenas:2,[^"]*"\nexec /nix/store/q-shell/bin/qs -p ')
        self.assertEqual(start.read_text().count("export MALLOC_CONF"), 1)
        for gone in ("BOOT_QS", "BootScreen", "/s-quickintosh-source"):
            self.assertNotIn(gone, start.read_text())
        for ours_now in ("hyprland-macos-scroll", "macos-polkit-agent", "bin/quickintosh-overlay", "no KDE Connect"):
            self.assertIn(ours_now, launcher.read_text())
        self.assertNotIn("launch:", self.rerun("overlay").stdout)
        self.assertEqual(self.rerun("rollback").returncode, 0)
        self.assertEqual((launcher.read_text(), start.exists()), ("old launcher", False))
        # An original that has changed is not guessed at, and neither file is written.
        (bundle / "arch/launcher.py").write_text(self.LAUNCHER.replace("kdeconnect-cli", "kdeconnectd"))
        out = self.rerun("overlay")
        self.assertEqual(out.returncode, 1, out.stdout)
        self.assertIn("KDE Connect: found 0 times", out.stderr)
        self.assertEqual((launcher.read_text(), start.exists()), ("old launcher", False))

    @unittest.skipIf(glob.glob("/nix/store/*-quickshell-wrapped-*/bin/quickshell"), "deploy.sh would ask the real Quickshell of this machine")
    def test_a_shell_that_does_not_start_in_a_new_tree_gets_the_old_tree_back(self):
        self.session()
        live, ours = self.updated_quickintosh()
        bundle = self.home / "generation/2"
        for name, text in (("runtime/bin/quickintosh", self.QUICKINTOSH), ("arch/launcher.py", self.LAUNCHER)):
            (bundle / name).parent.mkdir(parents=True, exist_ok=True)
            (bundle / name).write_text(text)
        (live.parent / "launcher.py").write_text("old launcher")
        ours["tools/make-launchers.py"] = (REPO / "tools/make-launchers.py").read_text()
        before = self.files_in(live)
        rice = self.home / ".local/share/quickintosh/bin/rice-shell"
        rice.write_text(f"#!/bin/sh\nn=$(cat {self.home}/n 2>/dev/null || echo 0); n=$((n + 1)); echo $n > {self.home}/n\n"
                        f"if [ -e {live}/next ]; then rm -f {self.home}/pid; else echo $n > {self.home}/pid; fi\n")
        rice.chmod(0o755)
        self.stub("pgrep", f'case "$*" in *--no-duplicate*) cat {self.home}/pid 2>/dev/null ;; *) exit 1 ;; esac\n')
        self.env.update(XDG_SEAT="seat0", DEPLOY_SHELL_WAIT="3")
        self.env.pop("SSH_CONNECTION", None)
        out = self.deploy("overlay", ours)
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("the previous files are back, and it runs", out.stderr)
        self.assertEqual(self.files_in(live), before)
        self.assertEqual((live.parent / "launcher.py").read_text(), "old launcher")
        self.assertFalse((live.parent / "bin/quickintosh-overlay").exists())

    def test_an_older_quickintosh_is_told_to_update_or_to_stay(self):
        live, ours = self.updated_quickintosh()
        shutil.rmtree(self.home / "generation/2/shell/next")
        before = self.files_in(live)
        out = self.deploy("overlay", ours)
        self.assertEqual(out.returncode, 1)
        self.assertIn("git checkout v0.6.2", out.stderr)
        self.assertEqual(self.files_in(live), before)

    def test_rollback_goes_back_and_forward(self):
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        live.mkdir(parents=True)
        (live / "A.qml").write_text("upstream")

        def now():
            return {p.name: p.read_text() for p in live.iterdir()}
        one = self.deploy("overlay", {"VERSION": "0.1.0\n", "overlay/A.qml": "one"})
        self.assertEqual(one.returncode, 0, one.stderr)
        self.assertIn("rollback", one.stdout)
        first = self.rerun("history").stdout.split()[0]
        two = self.deploy("overlay", {"VERSION": "0.2.0\n", "overlay/A.qml": "two", "overlay/B.qml": "new"})
        self.assertEqual(two.returncode, 0, two.stderr)
        self.assertIn("0.2.0 (no-git), overlay", self.rerun("version").stdout)
        self.assertEqual(now(), {"A.qml": "two", "B.qml": "new"})
        # The last deploy: the old file comes back, the added one goes, and so does the version.
        out = self.rerun("rollback")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("rollback: 2 files", out.stdout)
        self.assertEqual(now(), {"A.qml": "one"})
        self.assertIn("installed:     0.1.0 (no-git), overlay", self.rerun("version").stdout)
        # Again: undoes the rollback.
        self.assertEqual(self.rerun("rollback").returncode, 0)
        self.assertEqual(now(), {"A.qml": "two", "B.qml": "new"})
        # All the way, through everything in between.
        out = self.rerun("rollback", first)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(now(), {"A.qml": "upstream"})
        self.assertIn("installed:     unknown", self.rerun("version").stdout)
        self.assertEqual(len(self.rerun("history").stdout.splitlines()), 5)

    def test_rollback_changes_nothing_when_a_copy_is_missing(self):
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        live.mkdir(parents=True)
        for name in ("A.qml", "B.qml"):
            (live / name).write_text("old")
        self.deploy("overlay", {"overlay/A.qml": "new", "overlay/B.qml": "new"})
        next(self.home.glob(".local/state/better-quickintosh/backup/*/overlay/B.qml")).unlink()
        out = self.rerun("rollback")
        self.assertEqual(out.returncode, 1)
        self.assertIn("NOTHING was changed", out.stderr)
        self.assertEqual((live / "A.qml").read_text(), "new")
        out = self.rerun("rollback", "../../etc")
        self.assertEqual(out.returncode, 1)
        self.assertIn("no deploy '../../etc'", out.stderr)

    def test_rollback_reloads_hyprland(self):
        live = self.session()
        (live / "a.lua").write_text("-- old\n")
        self.assertEqual(self.deploy("hypr", {"hypr/a.lua": "-- new\n", "hypr/b.lua": "-- added\n"}).returncode, 0)
        out = self.rerun("rollback")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("hyprland: reloaded", out.stdout)
        self.assertEqual((live / "a.lua").read_text(), "-- old\n")
        self.assertFalse((live / "b.lua").exists())

    def test_a_rollback_to_a_config_with_errors_goes_forward_again(self):
        live = self.session()
        (live / "a.lua").write_text("-- old\n-- ERROR: a.lua:2: gone\n")
        self.assertEqual(self.deploy("hypr", {"hypr/a.lua": "-- new\n", "hypr/b.lua": "-- added\n"}).returncode, 0)
        out = self.rerun("rollback")
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("previous config restored", out.stderr)
        self.assertEqual([(live / n).read_text() for n in ("a.lua", "b.lua")], ["-- new\n", "-- added\n"])

    def test_a_store_path_that_is_not_here_is_a_failure(self):
        """Lua modules depend on each other: one that cannot be installed keeps the others out."""
        live = self.home / ".config/quickintosh/hypr"
        live.unlink()
        self.stub("md5sum", "cat >/dev/null\necho 0\n")
        self.stub("systemctl", "exit 0\n")
        path = "/nix/store/" + "a" * 32 + "-gone/bin/x\n"
        out = self.deploy("hypr", {"hypr/a.lua": "-- " + path, "hypr/b.lua": "-- new\n"})
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertFalse((live / "b.lua").exists())
        (self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom").mkdir(parents=True)
        for target, name in (("overlay", "overlay/A.qml"), ("units", "config/systemd-user/a.service"), ("config", "config/inputrc")):
            out = self.deploy(target, {name: path})
            self.assertEqual(out.returncode, 1, target + out.stdout + out.stderr)
            self.assertIn("SKIPPED (store path)", out.stdout)
            self.assertIn("incomplete", (self.home / ".local/state/better-quickintosh/installed").read_text())

    def test_finder_shortcut_goes_on_a_line_of_its_own(self):
        keys = self.home / ".config/nautilus/scripts-accels"
        keys.parent.mkdir(parents=True)
        keys.write_text("F4 Open Terminal")
        files = {"scripts/finder/Duplicate": "true\n", "scripts/hyprland-macos-scroll": "exit 0\n"}
        for _ in range(2):
            out = self.deploy("scripts", files)
            self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
            self.assertEqual(keys.read_text(), "F4 Open Terminal\n<Control><Alt>d Duplicate\n")

    def test_authorizing_a_key_leaves_the_last_one_whole(self):
        made = []
        for name in ("one", "two"):
            subprocess.run(["ssh-keygen", "-qt", "ed25519", "-N", "", "-C", name, "-f", self.home / name], check=True)
            made.append((self.home / f"{name}.pub").read_text().strip())
        keys = self.home / ".ssh/authorized_keys"
        keys.parent.mkdir(mode=0o700)
        keys.write_text(made[0])
        for _ in range(2):
            out = self.run_it("bash", REPO / "scripts/ssh-authorize-key", made[1])
            self.assertEqual(out.returncode, 0, out.stderr)
            self.assertEqual(keys.read_text().splitlines(), made)

    def test_authorizing_two_keys_of_which_one_is_known(self):
        made = []
        for name in ("one", "two"):
            subprocess.run(["ssh-keygen", "-qt", "ed25519", "-N", "", "-C", name, "-f", self.home / name], check=True)
            made.append((self.home / f"{name}.pub").read_text().strip())
        keys = self.home / ".ssh/authorized_keys"
        keys.parent.mkdir(mode=0o700)
        keys.write_text(made[0] + "\n")
        out = self.run_it("bash", REPO / "scripts/ssh-authorize-key", "\n".join(made))
        self.assertEqual((out.returncode, keys.read_text().splitlines()), (0, made), out.stderr)
        out = self.run_it("bash", REPO / "scripts/ssh-authorize-key", made[0] + "\ngarbage")
        self.assertEqual((out.returncode, keys.read_text().splitlines()), (1, made))

    def test_release_finds_one_private_address_among_many(self):
        self.env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null")
        src, here = self.home / "src.git", self.home / "here"
        self.git(self.home, "init", "-q", "--bare", "-b", "main", src)
        self.git(self.home, "clone", "-q", src, here)

        def commits(*mails):
            """All with the files that release.sh reads; the newest is the last."""
            tree = b"".join(b"M %s inline %s\ndata %d\n%s\n" % (mode, name, len(data), data) for mode, name, data in (
                (b"100644", b"VERSION", b"1.0.0\n"), (b"100644", b"CHANGELOG.md", b"## 1.0.0\n\nnews\n"),
                (b"100755", b"tools/verify-offline.sh", b"#!/bin/sh\n"),
                (b"100755", b"tools/release.sh", (REPO / "tools/release.sh").read_bytes())))
            stream = b"".join(b"commit refs/heads/main\ncommitter x <%s> %d +0000\ndata 1\nx\n%s%s\n" % (
                m.encode(), 1700000000 + i, b"from refs/heads/main^0\n" if i == 0 and seen else b"", tree if i == 0 else b"")
                for i, m in enumerate(mails))
            subprocess.run(["git", "-C", here, "fast-import", "--quiet"], input=stream, check=True, env=self.env)
            self.git(here, "reset", "-q", "--hard", "main")
            seen.append(1)
        seen = []
        fine = "1+x@users.noreply.github.com"
        commits(fine)
        self.git(here, "push", "-q", "origin", "main")
        check = lambda: self.run_it("bash", here / "tools/release.sh", "--check")
        self.assertIn("1.0.0 is ready", check().stdout)
        commits(*[fine] * 5)
        self.assertIn("1.0.0 is ready", check().stdout)
        commits(*["me@example.invalid"] * 3000)
        for _ in range(3):
            out = check()
            self.assertEqual(out.returncode, 1, out.stdout)
            self.assertIn("private e-mail", out.stderr)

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

    def test_deploy_all_builds_first_and_survives_a_missing_compiler(self):
        live = self.home / ".config/quickintosh/hypr"
        live.unlink()
        # Only what is named here exists: this machine may have a real cargo.
        self.env["PATH"] = f"{self.bin}:/usr/bin:/bin"
        self.stub("jq", "exit 1\n")
        self.stub("md5sum", "echo 0\n")
        for name in ("make", "cc", "pkg-config"):
            self.stub(name, f"echo {name} >> {self.home}/built\nexit 1\n")
        files = {"hypr/a.lua": "-- new\n", "overlay/A.qml": "new", "rust/x": "", "rust-ambientd/x": "",
                 "scripts/hyprland-macos-scroll": "exit 0\n", "config/systemd-user/a.service": "x\n"}
        self.stub("systemctl", "exit 0\n")
        self.stub("luac", "exit 0\n")
        # The C tests fail: nothing at all is installed.
        self.stub("cargo", "exit 0\n")
        self.assertNotEqual(self.deploy("all", files).returncode, 0)
        self.assertTrue((self.home / "built").exists())
        self.assertFalse((live / "a.lua").exists())
        self.assertFalse((self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom/A.qml").exists())
        if shutil.which("cargo", path="/usr/bin:/bin"):
            return
        # No Rust at all: the rest is still deployed, and the exit status says that something is missing.
        (self.bin / "cargo").unlink()
        self.stub("make", "exit 0\n")
        for name in ("macos-polkit-agent", "macos-keyring-prompter", "brightness-send"):
            files[f"build/{name}"] = name
        out = self.deploy("all", files)
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("rust: SKIPPED, cargo is not installed", out.stderr)
        self.assertEqual((live / "a.lua").read_text(), "-- new\n")
        self.assertEqual((self.home / ".local/bin/brightness-send").read_text(), "brightness-send")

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

    @unittest.skipIf(glob.glob("/nix/store/*-quickshell-wrapped-*/bin/quickshell"), "deploy.sh would ask the real Quickshell of this machine")
    def test_a_shell_that_does_not_start_gets_its_old_files_back(self):
        self.session()
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        live.mkdir(parents=True)
        (live / "A.qml").write_text("old")
        # Like Quickshell: no process is left when a file does not load.
        rice = self.home / ".local/share/quickintosh/bin/rice-shell"
        rice.write_text(f"""#!/bin/sh
n=$(cat {self.home}/n 2>/dev/null || echo 0); n=$((n + 1)); echo $n > {self.home}/n
if grep -q BROKEN {live}/*; then rm -f {self.home}/pid; else echo $n > {self.home}/pid; fi
""")
        rice.chmod(0o755)
        self.stub("pgrep", f'case "$*" in *--no-duplicate*) cat {self.home}/pid 2>/dev/null ;; *) exit 1 ;; esac\n')
        self.env.update(XDG_SEAT="seat0", DEPLOY_SHELL_WAIT="3")
        self.env.pop("SSH_CONNECTION", None)
        out = self.deploy("overlay", {"VERSION": "1.0.0", "overlay/A.qml": "good"})
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("shell: restarted", out.stdout)
        out = self.deploy("overlay", {"VERSION": "2.0.0", "overlay/A.qml": "BROKEN", "overlay/B.qml": "new"})
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("the previous files are back, and it runs", out.stderr)
        self.assertEqual({p.name: p.read_text() for p in live.iterdir()}, {"A.qml": "good"})
        self.assertIn("incomplete", self.rerun("version").stdout)
        # A shell that runs but is not restarted says nothing about the new files.
        rice.write_text("#!/bin/sh\nexit 1\n")
        out = self.deploy("overlay", {"overlay/A.qml": "newer"})
        self.assertEqual(out.returncode, 1)
        self.assertEqual((live / "A.qml").read_text(), "newer")

    def test_a_daemon_that_does_not_stay_up_gets_its_old_version_back(self):
        self.session()
        idled = self.home / ".local/bin/quickintosh-idled"
        idled.parent.mkdir(parents=True, exist_ok=True)
        idled.write_text("old")
        built = self.home / "target/release"
        built.mkdir(parents=True)
        for name in ("quickintosh-helperd", "quickintosh-ambientd", "sequoia-snap-rs", "tinycast-rs"):
            (built / name).write_text(name)
            (idled.parent / name).write_text(name)
        (built / "quickintosh-idled").write_text("BROKEN")
        self.env["CARGO_TARGET_DIR"] = str(built.parent)
        self.stub("cargo", "exit 0\n")
        self.stub("systemctl", f'echo "$*" >> {self.home}/ctl\ncase "$*" in\n'
                               f'*is-active*) ! grep -q BROKEN {idled} || ! grep -q " restart" {self.home}/ctl ;;\nesac\n')
        files = {"rust/x": "", "rust-ambientd/x": ""}
        out = self.deploy("rust", files)
        self.assertEqual(out.returncode, 1, out.stdout + out.stderr)
        self.assertIn("did NOT stay up", out.stdout)
        self.assertIn("quickintosh-idled is back on its previous version", out.stderr)
        self.assertEqual(idled.read_text(), "old")
        self.assertEqual((self.home / "ctl").read_text().count(" restart"), 2)
        (built / "quickintosh-idled").write_text("good")
        out = self.deploy("rust", files)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertEqual(idled.read_text(), "good")

    def test_new_supervision_counts_at_once(self):
        live = self.session()
        bin = self.home / ".local/bin"
        bin.mkdir(parents=True, exist_ok=True)
        for name in ("quickintosh-helperd", "quickintosh-ambientd"):
            (bin / name).write_text("#!/bin/sh\n")
            (bin / name).chmod(0o755)
        self.stub("pgrep", "exit 1\n")
        self.stub("pkill", "exit 1\n")
        self.stub("sleep", "exit 0\n")
        out = self.deploy("hypr", {"hypr/a.lua": "-- a\n"})
        self.assertNotIn("daemon", out.stdout)
        self.env["DEPLOY_NO_RESTART"] = "1"
        out = self.deploy("hypr", {"hypr/a.lua": "-- a\n", "hypr/keep-running.sh": "true\n"})
        self.assertIn("not restarted: quickintosh-helperd quickintosh-ambientd", out.stdout)
        del self.env["DEPLOY_NO_RESTART"]
        out = self.deploy("hypr", {"hypr/a.lua": "-- a\n", "hypr/keep-running.sh": "true #\n"})
        self.assertIn(f"hl.exec_cmd([==[{self.home}/.local/bin/quickintosh-helperd]==])", (self.home / "hyprctl.log").read_text().replace(f"{live}/keep-running.sh quickintosh", f"{self.home}/.local/bin/quickintosh"))
        self.assertIn("quickintosh-ambientd]==]", (self.home / "hyprctl.log").read_text())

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
        # An open Settings window and a question to the shell are no second shell.
        shell = str(self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom")
        self.smoke_process(210, ["/nix/store/x/bin/quickshell", "-p", shell + "/settings.qml", "--no-duplicate"])
        self.smoke_process(211, ["/nix/store/x/bin/quickshell", "-p", shell, "ipc", "call", "capture", "status"])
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
            (lambda: self.smoke_process(212, ["quickshell", "-p", str(home / ".local/share/quickintosh/overlay-quickintosh-source-custom")]),
             "Quickshell runs exactly once"),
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

    def idle(self, action, supplies, locked=0, args=()):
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
        self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", action, *args).returncode, 0)
        log = self.home / "bright"
        return log.read_text() if log.exists() else ""

    def test_idle_dims_and_restores_on_battery(self):
        self.assertIn("set 20%", self.idle("dim", {"BAT0": ("Battery", "0"), "ACAD": ("Mains", "0")}))
        self.assertIn("set 80%", self.idle("undim", {}))

    def test_idle_does_nothing_on_any_mains_adapter(self):
        self.assertEqual(self.idle("dim", {"ACAD": ("Mains", "1")}), "")

    def test_idle_stages_for_mains_power(self):
        # Unplugged in the last moment: not this stage's business any more.
        self.assertEqual(self.idle("dim", {"ACAD": ("Mains", "0")}, args=["power"]), "")
        self.assertIn("set 20%", self.idle("dim", {"ACAD": ("Mains", "1")}, args=["power"]))
        (self.home / "bright").unlink()
        (Path(self.env["XDG_RUNTIME_DIR"]) / "quickintosh-caffeine").touch()
        self.assertEqual(self.idle("dim", {}, args=["power"]), "")

    def test_idle_sleep_waits_for_music_and_calls(self):
        """Exit 75 = ask again later, only for an idled that said it will."""
        log = self.home / "suspends"
        self.stub("systemctl", f'echo "$*" >> {log}\n')
        player = self.home / ".local/share/quickintosh/bin/playerctl"
        player.parent.mkdir(parents=True)
        player.symlink_to(self.stub("fake-playerctl", 'cat "$HOME/players"\n'))
        self.stub("pactl", 'case "$*" in *sink-inputs) cat "$HOME/out.json" ;; *source-outputs) cat "$HOME/in.json" ;; esac\n')
        bat = self.home / "power/BAT0"
        bat.mkdir(parents=True)
        (bat / "type").write_text("Battery\n")
        self.env["QI_POWER_SUPPLY_DIR"] = str(bat.parent)

        def stream(pid, corked=False, mute=False, **props):
            return {"corked": corked, "mute": mute,
                    "properties": {"application.process.id": pid, **{k.replace("_", "."): v for k, v in props.items()}}}

        eq = {"corked": False, "mute": False, "properties": {"node.link-group": "filter-chain-1", "node.passive": "true"}}

        def sleep(players, out, rec, capacity=60, retry=True):
            (self.home / "players").write_text(players)
            (self.home / "out.json").write_text(json.dumps(out))
            (self.home / "in.json").write_text(json.dumps(rec))
            (bat / "capacity").write_text(f"{capacity}\n")
            log.unlink(missing_ok=True)
            self.env["QI_IDLE_RETRY"] = "1" if retry else ""
            rc = self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "sleep").returncode
            self.assertEqual(rc, 0 if log.exists() else 75)
            return log.exists()

        song, call = [eq, stream("7")], [stream("9")]
        self.assertFalse(sleep("Paused\nPlaying\n", song, []), "music")
        self.assertFalse(sleep("", call, call), "a call")
        self.assertTrue(sleep("Playing\n", song, [], retry=False), "an older idled")
        self.assertTrue(sleep("Playing\n", song, [], capacity=10), "a nearly empty battery")
        self.assertTrue(sleep("Playing\n", [eq], [eq]), "only the EQ")
        self.assertTrue(sleep("Playing\n", [stream("7", mute=True), stream("8", corked=True)], []), "muted or paused")
        self.assertTrue(sleep("Paused\n", song, []), "a silent stream left open")
        self.assertTrue(sleep("", song, [stream("7", stream_monitor="true"), stream("8")]), "a visualizer")
        # A call holds back dim and lock too; music does not.
        self.stub("brightnessctl", f'echo "$*" >> {self.home}/bright\necho "x,backlight,1,80%,100"\n')
        dim = lambda: self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "dim").returncode
        sleep("", call, call)
        self.assertEqual((dim(), (self.home / "bright").exists()), (75, False))
        self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "lock").returncode, 75)
        sleep("Playing\n", song, [])
        self.assertEqual((dim(), (self.home / "bright").exists()), (0, True))
        # logind refuses: a new idled asks again. Without hibernation: plain suspend.
        sleep("", [], [])
        self.stub("busctl", "echo 's \"yes\"'\n")
        self.stub("systemctl", f'echo "$*" >> {log}\n[ "$1" = suspend ]\n')
        for retry, want in (("1", 75), ("", 0)):
            self.env["QI_IDLE_RETRY"] = retry
            self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "sleep").returncode, want)
        self.stub("busctl", "echo 's \"na\"'\n")
        log.unlink()
        self.env["QI_IDLE_RETRY"] = "1"
        self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "sleep").returncode, 0)
        self.assertEqual(log.read_text(), "suspend-then-hibernate\nsuspend\n")
        (self.home / "out.json").write_text("not json")
        (self.home / "in.json").write_text("")
        self.assertEqual(self.run_it("sh", REPO / "hypr/battery-idle-action.sh", "sleep").returncode, 0)

    # --- devices found by looking (hypr/find-device.sh) --------------------------------------

    def tree(self, files):
        for name, value in files.items():
            path = self.home / "sys" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(value + "\n")
        self.env["QI_SYS"] = str(self.home / "sys")
        self.env["QI_DEV"] = str(self.home / "dev")

    def found(self, function, variable):
        shells = ["bash"] + (["dash"] if shutil.which("dash") else [])
        out = {self.run_it(sh, "-euc", f'. "{REPO}/hypr/find-device.sh"; {function}; echo "${variable}"').stdout.strip()
               for sh in shells}
        self.assertEqual(len(out), 1, out)
        return out.pop().replace(str(self.home), "")

    def camera(self, n, ids, index="0", virtual=False):
        base = f"devices/cam{n}/1-1:1.0"
        node = self.home / f"sys/class/video4linux/video{n}"
        self.tree({f"devices/cam{n}/idVendor": ids.split(":")[0], f"devices/cam{n}/idProduct": ids.split(":")[1],
                   f"{base}/x": "", f"class/video4linux/video{n}/index": index})
        if not virtual:
            (node / "device").symlink_to(self.home / "sys" / base)
        (self.home / "dev").mkdir(exist_ok=True)
        (self.home / f"dev/video{n}").write_text("")

    def test_devices_fall_back_to_the_names_of_the_laptop(self):
        self.tree({"x": ""})
        for function, variable, want in (("find_battery", "BATTERY", "/sys/class/power_supply/BAT0"),
                                         ("find_backlight", "BACKLIGHT", "intel_backlight"),
                                         ("find_camera", "CAMERA", "/dev/video0"),
                                         ("find_render_node", "RENDER_NODE", "/dev/dri/renderD128")):
            self.assertEqual(self.found(function, variable), want)

    def test_devices_are_found_by_what_they_are(self):
        power, light, drm = "class/power_supply/", "class/backlight/", "class/drm/"
        self.tree({power + "ACAD/type": "Mains", power + "BAT-mouse/type": "Battery", power + "BAT-mouse/scope": "Device",
                   power + "BAT1/type": "Battery", light + "acpi_video0/type": "firmware", light + "amdgpu_bl1/type": "raw",
                   drm + "renderD128/device/vendor": "0x10de", drm + "renderD129/device/vendor": "0x8086"})
        self.assertEqual(self.found("find_battery", "BATTERY"), "/sys/class/power_supply/BAT1")
        self.assertEqual(self.found("find_backlight", "BACKLIGHT"), "amdgpu_bl1")
        self.tree({light + "intel_backlight/type": "raw"})
        self.assertEqual(self.found("find_backlight", "BACKLIGHT"), "intel_backlight")
        self.assertEqual(self.found("find_render_node", "RENDER_NODE"), "/dev/dri/renderD129")
        self.camera(0, "0000:0000", virtual=True)
        self.camera(1, "046d:0825", index="1")
        self.camera(2, "046d:0825")
        self.assertEqual(self.found("find_camera", "CAMERA"), "/dev/video2")
        self.assertEqual(self.found("find_camera", "CAMERA_BUILTIN"), "0")
        self.camera(3, "05c8:03d3")
        self.assertEqual(self.found("find_camera", "CAMERA"), "/dev/video3")
        self.assertEqual(self.found("find_camera", "CAMERA_BUILTIN"), "1")

    def status(self, kind):
        return self.run_it("bash", REPO / "hypr/lock-status.sh", kind).stdout.strip().rsplit("/", 1 if "icon" in kind else 0)[-1]

    def test_lock_status_battery_and_wifi(self):
        self.tree({"x": ""})
        self.assertEqual([self.status(k) for k in ("pct", "bat-icon", "wifi-icon")], ["", "", "wifi-off.png"])
        bat = "class/power_supply/BAT1/"
        self.tree({bat + "type": "Battery", bat + "capacity": "64", bat + "status": "Discharging",
                   "class/net/wlan0/operstate": "down", "class/net/wlp1s0/operstate": "up"})
        self.assertEqual([self.status(k) for k in ("pct", "bat-icon", "wifi-icon")],
                         ['<span weight="medium">64%</span>', "battery-75.png", "wifi-on.png"])
        self.tree({bat + "status": "Charging"})
        self.assertEqual(self.status("bat-icon"), "battery-charging.png")

    def test_lock_status_hides_the_network(self):
        self.tree({"class/net/wlp1s0/operstate": "up"})
        (self.home / "quickintosh-lock-no-network").touch()
        self.assertEqual(self.status("wifi-icon"), "")

    def test_lock_status_names_the_active_layout(self):
        hyprctl = self.home / ".local/share/quickintosh/bin/hyprctl"
        hyprctl.parent.mkdir(parents=True)
        hyprctl.symlink_to(self.stub("fake-hyprctl", 'cat "$HOME/devices"\n'))
        label = '<span weight="semibold">%s</span>'
        for layout, index, name, want in (("es", 0, "Spanish", "ES"), ("es,us", 1, "English (US)", "US"),
                                          ("gb", 0, "English (UK)", "UK"), ("pt", "none", "Portuguese", "PT"),
                                          ("", 0, "Spanish", "ES"), ("", 0, "German", "DE"), ("", "none", "", "")):
            (self.home / "devices").write_text(
                '{"keyboards": [{"layout": "us", "active_layout_index": none, "active_keymap": "x", "main": false},\n'
                f'{{"layout": "{layout}", "active_layout_index": {index}, "active_keymap": "{name}", "main": true}}]}}')
            self.assertEqual(self.status("kb"), want and label % want, (layout, index, name))
        (self.home / "devices").write_text("")
        self.assertEqual(self.status("kb"), "", "no name rather than a wrong one")

    def test_lock_status_says_the_date_in_the_language_of_the_shell(self):
        today = datetime.date.today()
        shown = {}
        for language in ("", "en", "es", "pt"):
            (self.home / "quickintosh-lock-language").write_text(language + "\n")
            shown[language] = re.fullmatch(r'<span weight="semibold" letter_spacing="256">(.*)</span>', self.status("date"))[1]
        self.assertEqual(shown["en"], f"{today:%A}, {today:%B} {today.day}")
        self.assertEqual(shown[""], shown["en"])
        days = {"es": "lunes martes miércoles jueves viernes sábado domingo", "pt": "segunda-feira terça-feira quarta-feira quinta-feira sexta-feira sábado domingo"}
        for language, names in days.items():
            self.assertRegex(shown[language], rf"^{names.split()[today.weekday()]}, {today.day} de [a-zç]+$")

    def test_lock_screen_touch_id_label(self):
        """The command in hyprlock.conf, run the way hyprlock runs it: /bin/sh -c."""
        conf = (REPO / "hypr/hyprlock.conf").read_text(encoding="utf-8")
        (cmd,) = re.findall(r"text = cmd\[update:\d+\] (.*touchid-status.*)", conf)
        ready = '<span weight="medium">Touch ID or Enter Password</span>\n'
        out = self.run_it("/bin/sh", "-c", cmd)
        self.assertEqual((out.stdout, out.stderr), (ready, ""))
        (self.home / "quickintosh-touchid-status").write_text('<span weight="medium">Try Again</span>\n')
        self.assertEqual(self.run_it("/bin/sh", "-c", cmd).stdout, '<span weight="medium">Try Again</span>\n')

    def test_lock_screen_survives_a_localtime_that_is_no_link(self):
        zone = self.home / "zone"
        self.env.pop("TZ", None)
        for make, want in ((lambda: zone.symlink_to("/usr/share/zoneinfo/Europe/Madrid"), ""), (lambda: zone.write_text("x"), "UTC")):
            zone.unlink(missing_ok=True)
            make()
            self.env["QI_LOCALTIME"] = str(zone)
            out, runs, _ = self.lock(f'echo "${{TZ:-}}" > {self.home}/tz')
            self.assertEqual((out.returncode, runs, (self.home / "tz").read_text().strip()), (0, 1, want), out.stderr)

    def test_refresh_rate_uses_the_modes_of_the_panel(self):
        hyprctl = self.home / ".local/share/quickintosh/bin/hyprctl"
        hyprctl.parent.mkdir(parents=True)
        hyprctl.symlink_to(self.stub("fake-hyprctl", 'case "$1" in monitors) cat "$HOME/monitors" ;; *) echo "$2" >> "$HOME/evals" ;; esac\n'))

        def ask(hz, name="eDP-1", size=(1920, 1080), modes=("1920x1080@60.03Hz", "1920x1080@40.02Hz")):
            (self.home / "evals").write_text("")
            (self.home / "monitors").write_text(json.dumps([
                {"name": "DP-1", "width": 3840, "height": 2160, "x": 0, "y": 0, "scale": 1, "availableModes": ["3840x2160@60.00Hz"]},
                {"name": name, "width": size[0], "height": size[1], "x": 3840, "y": 0, "scale": 1.2, "transform": 0, "availableModes": modes}]))
            rc = self.run_it("bash", REPO / "hypr/power-profile.sh", hz).returncode
            lua = (self.home / "evals").read_text().strip()
            self.assertEqual(rc, 0 if lua else 1)
            return lua

        self.assertEqual(ask("40hz"), 'hl.monitor({ output = "eDP-1", mode = "1920x1080@40.02", position = "3840x0", scale = 1.2, transform = 0 })')
        self.assertIn('mode = "1920x1080@60.03"', ask("60hz"))
        self.assertIn('mode = "2880x1800@59.99"', ask("60hz", size=(2880, 1800), modes=["2880x1800@120.00Hz", "2880x1800@59.99Hz", "1920x1080@60.00Hz"]))
        self.assertEqual(ask("40hz", modes=["1920x1080@60.03Hz"]), "")
        self.assertEqual(ask("60hz", name="HDMI-A-1"), "")

    def test_webcam_preset_on_another_camera(self):
        self.camera(4, "046d:0825")
        self.tree({"x": ""})
        self.stub("notify-send", f'echo "$*" >> {self.home}/notes\n')
        # v4l2-ctl refuses everything when one control is unknown.
        self.stub("v4l2-ctl", f'case "$*" in *gamma*) exit 255 ;; esac\necho "$*" >> {self.home}/v4l\n')
        self.assertEqual(self.run_it("bash", REPO / "hypr/webcam-preset.sh", "studio").returncode, 0)
        calls = (self.home / "v4l").read_text().splitlines()
        self.assertEqual((len(calls), calls[0]), (10, f"-d {self.home}/dev/video4 -c power_line_frequency=1"))
        self.stub("v4l2-ctl", "exit 1\n")
        self.assertEqual(self.run_it("bash", REPO / "hypr/webcam-preset.sh", "studio").returncode, 1)
        self.assertIn("Not Changed", (self.home / "notes").read_text().splitlines()[-1])

    # --- tools/preflight.sh ------------------------------------------------------------------

    def git(self, where, *args):
        out = self.run_it("git", "-C", where, *args)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout.strip()

    def test_update(self):
        """The real update.sh and git, with stand-ins for the three scripts it runs."""
        self.env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null", UPDATE_SETTLE="0",
                        **{f"GIT_{who}_{what}": "x@example.invalid" for who in ("AUTHOR", "COMMITTER") for what in ("NAME", "EMAIL")})
        src, here = self.home / "src", self.home / "here"
        (src / "tools").mkdir(parents=True)
        (src / "plugin").mkdir()
        (src / "system").mkdir()
        shutil.copy(REPO / "tools/update.sh", src / "tools/update.sh")
        state = self.home / ".local/state/better-quickintosh"
        for name, body in {
            "preflight.sh": f"[ ! -e {self.home}/lacks ] || {{ echo 'FAIL  no cargo'; exit 1; }}\n",
            "smoke-live.sh": f"[ ! -e {self.home}/dies ] || exit 127\ncat {self.home}/ill 2>/dev/null\necho '1 passed, 0 failed, 0 skipped'\n[ ! -s {self.home}/ill ]\n",
            "deploy.sh": f"echo deploy >> {self.home}/log\n[ ! -e {self.home}/worse ] || echo 'FAIL  helperd pid 12' >> {self.home}/ill\n"
                         f"mkdir -p {state}\n"
                         f"printf 'all\\t%s\\t%s\\n' $(cat VERSION) $(git describe --always --exclude '*') > {state}/installed\n",
        }.items():
            (src / "tools" / name).write_text("#!/bin/bash\n" + body)
            (src / "tools" / name).chmod(0o755)

        def release(version, *files):
            (src / "VERSION").write_text(version + "\n")
            (src / "CHANGELOG.md").write_text(f"## {version} - today\n\nnews of {version}\n\n## 0.0.1 - then\n\nold\n")
            for f in files:
                (src / f).write_text(version)
            self.git(src, "add", "-A")
            self.git(src, "commit", "-qm", version)
            self.git(src, "tag", "v" + version)

        def update(*args):
            return self.run_it("bash", here / "tools/update.sh", *args)

        def deploys():
            log = self.home / "log"
            return len(log.read_text().splitlines()) if log.exists() else 0

        self.git(self.home, "init", "-qb", "main", src)
        release("0.9.0")
        self.git(self.home, "clone", "-q", src, here)
        (self.home / "ill").write_text("FAIL  fan at 40 %\n")
        out = update()
        self.assertEqual((out.returncode, deploys()), (0, 1), out.stdout + out.stderr)
        self.assertIn("1 older problems remain", out.stdout)
        self.assertIn("nothing to do", update().stdout)
        # 0.10 is newer than 0.9. A look changes nothing.
        release("0.10.0", "plugin/a", "system/b")
        old = self.git(here, "rev-parse", "HEAD")
        self.assertIn("v0.10.0 is available (installed: 0.9.0)", update("--check").stdout)
        self.assertEqual((self.git(here, "rev-parse", "HEAD"), deploys()), (old, 1))
        # Local changes and a machine that lacks something stop it before anything is installed.
        (here / "CHANGELOG.md").write_text("mine")
        out = update()
        self.assertEqual(out.returncode, 1)
        self.assertIn("local changes", out.stderr)
        self.git(here, "checkout", "-q", "CHANGELOG.md")
        (self.home / "lacks").touch()
        out = update()
        self.assertEqual((out.returncode, deploys()), (1, 1), out.stdout)
        self.assertIn("no cargo", out.stdout)
        # The next try still knows that 0.10.0 is not installed, and what changed since 0.9.0.
        out = update("--anyway")
        self.assertEqual((out.returncode, deploys()), (0, 2), out.stdout + out.stderr)
        for wanted in ("news of 0.10.0", "deploy.sh plugin", "apply-root-fixes.sh"):
            self.assertIn(wanted, out.stdout)
        self.assertNotIn("old", out.stdout.split("news of")[1].split("update:")[0])
        # Something is worse afterwards.
        (self.home / "lacks").unlink()
        (self.home / "worse").touch()
        release("0.11.0")
        out = update()
        self.assertEqual(out.returncode, 1)
        self.assertIn("    helperd pid N\n", out.stderr)
        self.assertNotIn("fan at", out.stderr)
        self.assertIn("deploy.sh rollback", out.stderr)
        # A health check that dies says nothing, which is not a good sign.
        (self.home / "worse").unlink()
        (self.home / "dies").touch()
        release("0.11.1")
        out = update()
        self.assertEqual(out.returncode, 1)
        self.assertIn("did not finish", out.stderr)
        # A checkout with its own history is left alone.
        self.git(here, "commit", "-q", "--allow-empty", "-m", "mine")
        release("0.12.0")
        out = update()
        self.assertEqual(out.returncode, 1)
        self.assertIn("commits of its own", out.stderr)

    def preflight(self):
        out = self.run_it("bash", REPO / "tools/preflight.sh")
        lines = out.stdout.splitlines()
        failed = [x[6:] for x in lines if x.startswith("FAIL  ")]
        self.assertEqual((out.returncode, out.stderr), (1 if failed else 0, ""), out.stdout)
        return failed, [x[6:] for x in lines if x.startswith("note  ")], out.stdout

    def test_preflight(self):
        self.smoke_laptop()
        root = self.home / "root"
        # Only what is named here exists: the machine running this may have wl-copy or playerctl.
        base = self.home / "base"
        base.mkdir()
        for name in ("bash", "sh", "sed", "grep", "awk", "cat", "tr", "head", "sort", "id", "dirname", "basename", "readlink", "ls"):
            (base / name).symlink_to(shutil.which(name))
        self.env.update(SMOKE_ROOT=str(root), QI_DEV=str(self.home / "dev"), PATH=f"{self.bin}:{base}")
        self.tree({"class/power_supply/BAT0/type": "Battery", "class/power_supply/BAT0/capacity": "80",
                   "class/power_supply/ADP1/type": "Mains", "class/thermal/thermal_zone5/type": "x86_pkg_temp"})
        self.camera(0, "05c8:03d3")
        for name in ("jq", "python3", "cmp", "install", "md5sum", "cargo", "make", "cc", "pkg-config", "notify-send", "pactl",
                     "wl-copy", "wl-paste", "brightnessctl", "playerctl", "wtype", "v4l2-ctl", "wf-recorder", "slurp"):
            self.stub(name, "exit 0\n")
        self.stub("python3", f'exec {sys.executable} "$@"\n')
        live = self.home / ".local/share/quickintosh/overlay-quickintosh-source-custom"
        # A Quickintosh that has everything the overlay counts on, then one that wants more than it has.
        shutil.copytree(REPO / "overlay", live)
        # Files of Quickintosh itself that ours name.
        fit = load(REPO / "tools/check-overlay-fit.py")
        for problem in fit.problems(fit.files(live)):
            where, what = problem.split(": ", 1)
            new = (live / where).parent / what.split(" is ")[1].split(",")[0] if " is " in what.split(",")[0] else \
                live / what.split("qs.")[1].split(",")[0].replace(".", "/") / "Any.qml"
            new.parent.mkdir(parents=True, exist_ok=True)
            new.touch()
        self.stub("tlp", 'echo "TLP 1.9.1"\n')
        self.stub("busctl", 'case "$*" in *GetDefaultDevice) echo \'o "/net/reactivated/Fprint/Device/0"\' ;;\n'
                            '*"/Device/0 net.reactivated.Fprint.Device ListEnrolledFingers s "*) echo \'as 1 "right-index-finger"\' ;; esac\n')
        helper = root / "usr/lib/polkit-1/polkit-agent-helper-1"
        helper.parent.mkdir(parents=True)
        helper.write_text("")
        helper.chmod(0o4755)
        (root / "etc").mkdir()
        (root / "etc/localtime").symlink_to("../usr/share/zoneinfo/Europe/Madrid")
        failed, notes, out = self.preflight()
        self.assertEqual((failed, [n for n in notes if "hyprlock" not in n]), ([], []), out)
        for text in ("the overlay fits the live shell directory", "Hyprland 0.57.2: the release", "battery BAT0 (80%)", "AC adapter ADP1", "backlight intel_backlight",
                     "(HP Wide Vision)", 'enrolled: "right-index-finger"', "TLP 1.9.1: needs the *_ON_BAT",
                     "polkit helper: setuid", "time zone Europe/Madrid", "x86_pkg_temp (thermal_zone5)"):
            self.assertIn(text, out)
        self.assertEqual(set((self.home / "hyprctl.log").read_text().splitlines()), {"version"})

        # Quickintosh was updated, the live directory not yet: a note. Then that one too: a FAIL.
        newer = self.home / "bundle/shell"
        shutil.copytree(live, newer)
        with open(newer / "services/qmldir", "a") as f:
            f.write("\nsingleton Pads Pads.qml\n")
        (newer / "services/Pads.qml").touch()
        (newer / "Game.qml").write_text("import qs.services\nItem { x: Pads.n }")
        state = self.home / ".local/state/quickintosh-arch"
        state.mkdir(parents=True, exist_ok=True)
        (state / "installation.json").write_text(json.dumps({"bundle": str(newer.parent)}, indent=1))
        failed, notes, out = self.preflight()
        self.assertEqual((failed, len([n for n in notes if "itself was updated" in n])), ([], 1), out)
        fits = self.home / "fits"
        shutil.copytree(live, fits)
        shutil.rmtree(live)
        shutil.copytree(newer, live)
        failed, notes, out = self.preflight()
        self.assertEqual([f.split(":")[0] for f in failed], ["the overlay does not fit the installed Quickintosh"], out)
        self.assertIn("Pads is missing, used by Game.qml", out)
        # Only the live directory is from another Quickintosh: a deploy builds it anew.
        shutil.rmtree(newer)
        shutil.copytree(fits, newer)
        failed, notes, out = self.preflight()
        self.assertEqual(failed, [], out)
        self.assertIn("deploy.sh builds it anew", out)
        shutil.rmtree(live)

        # The same machine with everything missing.
        self.stub("tlp", 'echo "TLP 1.11.0"\n')
        self.stub("busctl", 'case "$*" in *GetDefaultDevice) echo \'o "/net/reactivated/Fprint/Device/0"\' ;; '
                            '*) echo "Call failed: net.reactivated.Fprint.Error.NoEnrolledPrints" >&2; exit 1 ;; esac\n')
        helper.chmod(0o755)
        (root / "etc/localtime").unlink()
        (self.bin / "wl-copy").unlink()
        (self.bin / "playerctl").unlink()
        (self.home / "fake/version").write_text("Hyprland 0.58.0 built from branch x at commit y (z).\n")
        for d in ("power_supply", "backlight", "video4linux", "thermal", "powercap"):
            shutil.rmtree(self.home / "sys/class" / d)
        shutil.rmtree(self.home / "sys/devices/platform")
        (self.home / "dev/video0").unlink()
        failed, notes, out = self.preflight()
        self.assertEqual(failed, ["Hyprland is 0.58.0, this repo is written for 0.57.2", "the desktop runs: missing wl-copy", "polkit helper"], out)
        for text in ("no battery", "no AC adapter", "no backlight", "no camera", "no finger is enrolled", "playerctl is missing",
                     "/etc/localtime is not a link", "no x86_pkg_temp", "no Intel RAPL", "no hp-wmi fan"):
            self.assertEqual(len([n for n in notes if text in n]), 1, (text, out))
        self.assertIn("TLP 1.11.0: the *_ON_BAT names", out)

    # --- system/apply-root-fixes.sh, against a made-up root -----------------------------------

    def root_fixes(self, tlp=True):
        self.env["BQ_ROOT"] = str(self.home / "root")
        self.stub("id", "echo 0\n")
        for name in ("modprobe", "systemctl"):
            self.stub(name, "exit 1\n")
        if tlp:
            self.stub("tlp", f'echo "$*" >> {self.home}/tlp.log\n')
        return self.run_it("bash", REPO / "system/apply-root-fixes.sh")

    @unittest.skipIf(shutil.which("tlp"), "this machine has TLP")
    def test_root_fixes(self):
        etc = self.home / "root/etc"
        d = etc / "tlp.d"
        out = self.root_fixes(tlp=False)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn("SKIPPED: TLP is not installed", out.stdout)
        self.assertFalse(d.exists())
        # TLP, but no MX250: only the battery profile.
        out = self.root_fixes()
        self.assertIn("SKIPPED 02-mx250-runtimepm.conf: no NVIDIA card", out.stdout)
        self.assertEqual([p.name for p in d.iterdir()], ["01-battery.conf"])
        # The laptop: both, the old 02 saved, the PAM file replaced.
        vendor = self.home / "root/sys/bus/pci/devices/0000:02:00.0/vendor"
        vendor.parent.mkdir(parents=True)
        vendor.write_text("0x10de\n")
        (d / "02-mx250-runtimepm.conf").write_text("old\n")
        (etc / "pam.d").mkdir()
        shutil.copy(REPO / "system/etc/pam.d/system-auth", etc / "pam.d/system-auth")
        old_pam = "auth sufficient pam_fprintd.so max-tries=5 timeout=15\n" + "".join(
            f"{k} include system-auth\n" for k in ("auth", "account", "password", "session"))
        (etc / "pam.d/polkit-1").write_text(old_pam)
        out = self.root_fixes()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        for name in ("tlp.d/01-battery.conf", "tlp.d/02-mx250-runtimepm.conf", "pam.d/polkit-1"):
            self.assertEqual((etc / name).read_bytes(), (REPO / "system/etc" / name).read_bytes())
        saved = {p.name: p.read_text() for p in self.home.glob("root/root/better-quickintosh-backup/*/etc/*/*")}
        self.assertEqual(saved, {"02-mx250-runtimepm.conf": "old\n", "polkit-1": old_pam})
        self.assertEqual(list(etc.rglob("*.bq-new")), [])
        self.assertIn("already installed", self.root_fixes().stdout)

    def test_root_fixes_keep_the_old_file_when_the_disk_is_full(self):
        d = self.home / "root/etc/tlp.d"
        d.mkdir(parents=True)
        (d / "01-battery.conf").write_text("old\n")
        # What install does on a full disk: the target is there, cut short.
        self.stub("install", 'while [ $# -gt 1 ]; do shift; done; printf half > "$1"; exit 1\n')
        out = self.root_fixes()
        self.assertNotEqual(out.returncode, 0)
        self.assertIn("FAILED to write /etc/tlp.d/01-battery.conf; the old file is still in place", out.stderr)
        self.assertEqual({p.name: p.read_text() for p in d.iterdir()}, {"01-battery.conf": "old\n"})


class FinderDuplicate(unittest.TestCase):
    """scripts/finder/Duplicate names copies as a Mac does and never overwrites."""

    def test_names(self):
        with tempfile.TemporaryDirectory() as d:
            for name in ("a.txt", "x.tar.gz", "b b"):
                Path(d, name).write_text(name)
            Path(d, "f.d").mkdir()
            Path(d, "f.d/in").write_text("in")
            paths = "".join(f"{d}/{n}\n" for n in ("a.txt", "x.tar.gz", "b b", "f.d", "gone"))
            for _ in range(2):
                subprocess.run([REPO / "scripts/finder/Duplicate"], check=True,
                               env={**os.environ, "NAUTILUS_SCRIPT_SELECTED_FILE_PATHS": paths})
            self.assertEqual(sorted(os.listdir(d)), sorted([
                "a.txt", "a copy.txt", "a copy 2.txt", "x.tar.gz", "x copy.tar.gz", "x copy 2.tar.gz",
                "b b", "b b copy", "b b copy 2", "f.d", "f.d copy", "f.d copy 2"]))
            self.assertEqual(Path(d, "a copy 2.txt").read_text(), "a.txt")
            self.assertEqual(Path(d, "f.d copy/in").read_text(), "in")

    def test_half_a_copy_does_not_stay(self):
        with tempfile.TemporaryDirectory() as d, tempfile.TemporaryDirectory() as tools:
            Path(d, "a.txt").write_text("whole")
            for name, text in (("cp", 'for o; do :; done; printf wh > "$o"; exit 1'), ("notify-send", f'echo "$*" > {tools}/said')):
                Path(tools, name).write_text(f"#!/bin/sh\n{text}\n")
                Path(tools, name).chmod(0o755)
            subprocess.run([REPO / "scripts/finder/Duplicate"], check=True, env={
                **os.environ, "PATH": f"{tools}:{os.environ['PATH']}", "NAUTILUS_SCRIPT_SELECTED_FILE_PATHS": f"{d}/a.txt\n"})
            Path(tools, "cp").write_text('#!/bin/sh\nfor o; do :; done; printf wh > "$o"; kill -TERM $PPID; sleep .2\n')
            subprocess.run([REPO / "scripts/finder/Duplicate"], env={
                **os.environ, "PATH": f"{tools}:{os.environ['PATH']}", "NAUTILUS_SCRIPT_SELECTED_FILE_PATHS": f"{d}/a.txt\n"})
            self.assertEqual((os.listdir(d), Path(tools, "said").read_text().strip()), (["a.txt"], "-a Finder -- Could not duplicate a.txt"))


class EnergyUsage(unittest.TestCase):
    """overlay/tools/energy-usage/sample-processes.py: the battery menu lists apps, not processes."""

    def setUp(self):
        self.tool = load(REPO / "overlay/tools/energy-usage/sample-processes.py")
        self.proc = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.proc)

    def process(self, pid, parent, name, ticks):
        (self.proc / str(pid)).mkdir(exist_ok=True)
        fields = ["S", str(parent)] + ["0"] * 9 + [str(ticks), "0"] + ["0"] * 6 + ["7", "0", "100"]
        (self.proc / str(pid) / "stat").write_text(f"{pid} ({name}) " + " ".join(fields))

    def usage(self, busy, apps):
        """The ranking after one second in which each process took so many percent of a CPU."""
        shell = {10: (1, "quickshell"), 20: (10, "editor"), 21: (20, "bash"), 22: (21, "python3.14"), 30: (10, "files")}
        for pid, (parent, name) in shell.items():
            self.process(pid, parent, name, 0)
        before = self.tool.snapshot(str(self.proc), apps)
        for pid, (parent, name) in shell.items():
            self.process(pid, parent, name, busy.get(pid, 0) * self.tool.TICKS // 100)
        rows = self.tool.rank(before, self.tool.snapshot(str(self.proc), apps), 1)
        return [(row["name"], row["app"], round(row["cpu"])) for row in rows]

    def test_what_an_app_started_counts_for_it(self):
        apps = {"20": "org.example.Editor", "30": "org.example.Files"}
        self.assertEqual(self.usage({20: 2, 21: 1, 22: 5, 30: 3}, apps),
                         [("org.example.Editor", True, 8), ("org.example.Files", True, 3)])

    def test_other_processes_only_when_very_busy(self):
        self.assertEqual(self.usage({10: 6, 22: 9}, {}), [])
        self.assertEqual(self.usage({10: 60, 22: 80, 30: 2}, {"30": "org.example.Files"}),
                         [("python3.14", False, 80), ("org.example.Files", True, 2)])

    def test_no_compositor(self):
        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": str(self.proc), "HYPRLAND_INSTANCE_SIGNATURE": "x"}):
            self.assertEqual(self.tool.windows(), {})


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
