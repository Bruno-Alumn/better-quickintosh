"""Tests for the Dock's worker and its window matching. Run by tools/verify-offline.sh.

The worker imports modules that belong to upstream Quickintosh and are not in this repo. Small
stand-ins replace them here; to run against the real ones, point QI_UPSTREAM_TAHOEDOCK at the
`tahoedock` directory of an installed or cloned Quickintosh.
"""
import configparser
import ctypes
import importlib
import json
import os
import shlex
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import types
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[2]
DOCK = REPO / "overlay/tahoedock"
UPSTREAM = os.environ.get("QI_UPSTREAM_TAHOEDOCK")
APP = "abcdefghijklmnopabcdefghijklmnop"


def stand_ins():
    """app_catalog and app_identity reduced to the behaviour window_identity.py builds on."""
    def identity(value):
        value = str(value or "").strip().casefold()
        return value[:-8] if value.endswith(".desktop") else value

    class AppCatalog:
        def __init__(self, roots=None):
            self.roots = [Path(p) / "applications" for p in roots or []]
            self.system_catalog = roots is None
            self.aliases, self.entry_cache, self.signature = {}, {}, None

        def refresh(self):
            if self.signature:
                return
            self.signature, aliases, seen = True, {}, set()
            for root in self.roots:
                for path in sorted(root.rglob("*.desktop")):
                    if path.name in seen:
                        continue
                    seen.add(path.name)
                    parser = configparser.ConfigParser(interpolation=None, strict=False)
                    parser.read(path)
                    entry = parser["Desktop Entry"]
                    self.entry_cache[str(path)] = (0, entry)
                    command = shlex.split(entry.get("Exec", ""))
                    if entry.getboolean("NoDisplay", False) or not command:
                        continue
                    app = {"key": path.stem, "desktopId": path.name, "name": entry.get("Name"), "icon": entry.get("Icon", "")}
                    for name in (path.stem, entry.get("StartupWMClass", ""), Path(command[0]).name):
                        if name:
                            aliases.setdefault(identity(name), app)
            self.aliases = aliases

        def resolve(self, *values):
            self.refresh()
            return next((self.aliases[identity(v)] for v in values if identity(v) in self.aliases), {})

    class ProcessIdentities:
        def __init__(self, proc="/proc"):
            pass

        def identify(self, clients, catalog):
            found = {}
            for client in clients:
                app = catalog.resolve(client.get("class"), client.get("initialClass"))
                if app:
                    found[str(client["pid"])] = {k: app[k] for k in ("key", "name", "icon", "desktopId")}
            return found

    catalog, processes = types.ModuleType("app_catalog"), types.ModuleType("app_identity")
    catalog.AppCatalog, catalog.identity = AppCatalog, identity
    processes.ProcessIdentities, processes.discord_key = ProcessIdentities, lambda value: ""
    return {"app_catalog": catalog, "app_identity": processes}


def load(*names, **modules):
    """Import modules of the Dock's worker with the given stand-ins, and forget them again."""
    folders = [str(DOCK)] + ([UPSTREAM] if UPSTREAM else [])
    fakes = {**({} if UPSTREAM else stand_ins()), **modules}
    with mock.patch.dict(sys.modules, fakes), mock.patch.object(sys, "path", folders + sys.path), \
            mock.patch.object(sys, "dont_write_bytecode", True):  # deploy.sh copies every file of overlay/
        return [importlib.import_module(name) for name in names]


[identity] = load("window_identity")


class Matching(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.proc = self.root / "proc"
        # Upstream leaves out applications whose program is not installed.
        patch = mock.patch("shutil.which", lambda name: name)
        patch.start()
        self.addCleanup(patch.stop)

    def app(self, key, command, home=False, **more):
        folder = self.root / ("home" if home else "system") / "applications"
        folder.mkdir(parents=True, exist_ok=True)
        fields = {"Type": "Application", "Name": key.title(), "Icon": key, "Exec": command, **more}
        (folder / f"{key}.desktop").write_text("[Desktop Entry]\n" + "".join(f"{k}={v}\n" for k, v in fields.items()))

    def process(self, pid, *command, parent=1):
        folder = self.proc / str(pid)
        folder.mkdir(parents=True)
        (folder / "stat").write_text(f"{pid} (a) b) S {parent} " + " ".join(["0"] * 17) + f" {pid}00 0\n")
        (folder / "cmdline").write_bytes(b"".join(part.encode() + b"\0" for part in command))
        (folder / "exe").symlink_to(command[0])

    def match(self, *windows):
        catalog = identity.Catalog([self.root / "home", self.root / "system"])
        clients = [{"id": f"{pid}|{cls}", "pid": pid, "class": cls, "initialClass": cls} for pid, cls in windows]
        found = identity.WindowIdentities(self.proc).identify(clients, catalog)
        return [found.get(client["id"], {}).get("desktopId") for client in clients]

    def test_browser_and_its_web_apps_share_one_process(self):
        self.app("brave-browser", "/usr/bin/brave %U")
        self.app(f"brave-{APP}-Default", f"/usr/bin/brave --app-id={APP}", home=True, StartupWMClass=f"crx_{APP}")
        web = f"brave-{APP}-Default"
        self.assertEqual(self.match((7, "brave-browser"), (7, web)), ["brave-browser.desktop", web + ".desktop"])
        self.assertEqual(self.match((7, web), (7, "brave-browser")), [web + ".desktop", "brave-browser.desktop"])
        # The profile in the window's class differs from the one in the file name: the app id decides.
        self.assertEqual(self.match((7, f"brave-{APP}-Profile_1"), (7, f"crx_{APP}")), [web + ".desktop"] * 2)

    def test_web_app_without_a_desktop_file_is_not_its_browser(self):
        self.app("chromium", "chromium %U")
        self.assertEqual(self.match((7, "chrome-web.whatsapp.com__-Default")), [None])

    def test_launcher_does_not_take_the_name_of_the_program_it_runs(self):
        self.app(f"chrome-{APP}-Default", f"/usr/bin/chromium --app-id={APP}", home=True)
        self.app("Portal 2", "steam steam://rungameid/620", home=True)
        self.app("chromium", "/usr/bin/chromium %U", StartupWMClass="chromium")
        self.app("steam", "/usr/bin/steam %U")
        self.assertEqual(self.match((7, "chromium"), (8, "steam"), (9, "Steam")),
                         ["chromium.desktop", "steam.desktop", "steam.desktop"])

    def test_program_name_prefers_the_plain_launcher(self):
        self.app("a-private", "/opt/firefox --private-window %u")
        self.app("org.mozilla.firefox", "/opt/firefox %u")
        self.assertEqual(self.match((7, "firefox")), ["org.mozilla.firefox.desktop"])

    def test_hidden_entry_stays_hidden(self):
        self.app("helper", "helper", NoDisplay="true")
        self.assertEqual(self.match((7, "helper")), [None])

    def test_class_in_another_case_and_startup_class(self):
        self.app("jetbrains-idea-0b1c", "/home/x/idea/bin/idea %u", StartupWMClass="jetbrains-idea")
        self.app("com.spotify.Client", "spotify %U", StartupWMClass="spotify")
        self.assertEqual(self.match((7, "jetbrains-idea"), (8, "Spotify")),
                         ["jetbrains-idea-0b1c.desktop", "com.spotify.Client.desktop"])

    def test_shared_electron(self):
        self.app("obsidian", "/usr/bin/obsidian %U")
        self.process(7, "/usr/lib/electron37/electron", "--flag", "/usr/lib/obsidian/app.asar")
        self.process(8, "/usr/lib/electron37/electron", "/usr/lib/unknown/app.asar")
        self.process(9, "/usr/lib/electron37/electron")
        self.assertEqual(self.match((7, "electron"), (8, "electron"), (9, "Electron"), (10, "electron")),
                         ["obsidian.desktop", None, None, None])

    def test_steam_game_with_its_own_class(self):
        self.app("steam_app_620", "steam steam://rungameid/620")
        self.process(5, "/usr/bin/reaper", "SteamLaunch", "AppId=620", "--", "game.sh")
        self.process(6, "/bin/sh", "game.sh", parent=5)
        self.process(7, "/games/portal2_linux", parent=6)
        self.process(8, "/usr/bin/other")
        self.assertEqual(self.match((7, "portal2_linux"), (8, "other"), (9, "gone")), ["steam_app_620.desktop", None, None])

    def test_bad_input(self):
        self.assertEqual(identity.WindowIdentities(self.proc).identify([None, {}, {"id": "x"}, {"id": "y", "pid": "z"}],
                                                                       identity.Catalog([self.root])), {})


class PinnedMatching(unittest.TestCase):
    """AppIdentity.js, run by node: the rules that put a window below a pinned icon."""
    CASES = [
        ("kitty", "kitty", True), ("com.mitchellh.ghostty", "ghostty", True), ("Brave-browser", "brave", True),
        ("org.gnome.nautilus", "nautilus", True), ("gimp-3.0", "gimp", True), ("jetbrains-idea", "idea", True),
        ("google-chrome", "google-chrome-stable", True), ("electron37", "electron", True),
        ("obsidian", "obs", False), ("opencode", "code", False), ("", "kitty", False),
        (f"brave-{APP}-default", "brave", False), (f"brave-{APP}-default", f"brave-{APP}-Default", True),
        ("chrome-web.whatsapp.com__-default", "chrome", False), (f"crx_{APP}", "x", False),
        ("steam_app_620", "steam", False), ("steam_app_620", "steam_app_62", False), ("steam", "steam", True),
        ("discord-canary", "discord", False), ("com.discordapp.discord", "discord", True),
        ("settings-app", "org.quickintosh.settings", True), ("org.gnome.settings", "settings-app", False),
    ]

    @unittest.skipUnless(shutil.which("node"), "needs node")
    def test_same(self):
        script = (DOCK / "AppIdentity.js").read_text().replace(".pragma library", "") + """
            const cases=JSON.parse(process.argv[1]);
            console.log(JSON.stringify([cases.map(c=>[same(c[0],c[1]),same(c[1],c[0])]),
                webApp('brave-web.whatsapp.com__send-Default'),webApp('brave-browser'),webApp('chromium')]))"""
        out = subprocess.run(["node", "-e", script, json.dumps(self.CASES)], capture_output=True, text=True, check=True).stdout
        results, web, browser, plain = json.loads(out)
        for (a, b, expected), got in zip(self.CASES, results):
            self.assertEqual(got, [expected, expected], (a, b))
        self.assertEqual(web, {"browser": "brave-browser", "name": "web.whatsapp.com"})
        self.assertEqual([browser, plain], [None, None])


class Queries(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir="/tmp")  # a socket path must be short
        self.addCleanup(temp.cleanup)
        self.calls = []
        finder, state = types.ModuleType("finder_windows"), types.ModuleType("window_state")
        finder.command = lambda *args: self.calls.append(args) or ('{"address":"0x9"}' if args[0] == "activewindow" else "[]")
        state.client_inventory = lambda: json.loads(finder.command("clients", "-j")) + [{"address": "shell-minimized:a", "extra": 1}]
        [self.module] = load("window_query", finder_windows=finder, window_state=state)
        self.addCleanup(sys.modules.pop, "window_query", None)
        folder = Path(temp.name) / "hypr/sig"
        folder.mkdir(parents=True)
        self.path = folder / ".socket.sock"
        patch = mock.patch.dict(os.environ, XDG_RUNTIME_DIR=temp.name, HYPRLAND_INSTANCE_SIGNATURE="sig")
        patch.start()
        self.addCleanup(patch.stop)

    def serve(self, replies):
        server = socket.socket(socket.AF_UNIX)
        server.bind(str(self.path))
        server.listen()
        self.addCleanup(server.close)

        def run():
            for reply in replies:
                connection, _ = server.accept()
                self.calls.append(connection.recv(100).decode())
                for start in range(0, len(reply), 5000):
                    connection.sendall(reply[start:start + 5000])
                connection.close()
        threading.Thread(target=run, daemon=True).start()

    def test_socket_answers_without_a_process(self):
        title = "é" * 40000
        self.serve([json.dumps([{"address": "0x1", "title": title, "at": [0, 0]}], ensure_ascii=False).encode(), b'{"address":"0x1","monitor":1}'])
        found = self.module.snapshot()
        self.assertEqual(found, {"clients": [{"address": "0x1", "title": title}, {"address": "shell-minimized:a"}],
                                 "active": {"address": "0x1", "monitor": 1}})
        self.assertEqual(self.calls, ["j/clients", "j/activewindow"])

    def test_hyprctl_when_the_socket_is_missing_or_answers_nonsense(self):
        self.assertEqual(self.module.snapshot()["active"], {"address": "0x9"})
        self.serve([b"unknown request", b""])
        self.calls.clear()
        self.assertEqual(self.module.snapshot()["active"], {"address": "0x9"})
        self.assertEqual([c for c in self.calls if isinstance(c, tuple)], [("clients", "-j"), ("activewindow", "-j")])

    def test_feed_sends_only_what_changed(self):
        sent, answers = [], [{"clients": [], "active": {}}, {"clients": [], "active": {}}, OSError(), {"clients": [], "active": {}}]

        def query():
            answer = answers.pop(0)
            if isinstance(answer, Exception):
                raise answer
            return answer
        with mock.patch.object(self.module.threading, "Thread"):
            feed = self.module.WindowFeed(lambda kind, **data: sent.append((kind, data)), query)
        for _ in range(4):
            feed.step()
        same = ("windows", {"clients": [], "active": {}})
        self.assertEqual(sent, [same, ("windows", {"failed": True}), same])

    def test_feed_answers_on_its_own_thread(self):
        got = threading.Event()
        feed = self.module.WindowFeed(lambda kind, **data: got.set(), lambda: {"clients": [], "active": {}})
        feed.refresh()
        self.assertTrue(got.wait(5))
        got.clear()
        feed.refresh(full=True)
        self.assertTrue(got.wait(5))


class Worker(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        patch = mock.patch.dict(os.environ, HOME=temp.name, XDG_CONFIG_HOME=temp.name + "/.config", XDG_DATA_HOME=temp.name + "/.local/share")
        patch.start()
        self.addCleanup(patch.stop)
        pil = types.ModuleType("PIL")
        pil.Image, pil.ImageOps = types.SimpleNamespace(DecompressionBombError=ValueError), None
        fakes = {name: types.ModuleType(name) for name in ("finder_windows", "window_state")}
        fakes["finder_windows"].command = None
        [self.backend] = load("backend", PIL=pil, **fakes)
        for name in ("backend", "window_query"):
            self.addCleanup(sys.modules.pop, name, None)
        self.sent = []
        self.backend.emit = lambda kind, **data: self.sent.append((kind, data))

    def test_a_name_that_is_not_utf8_does_not_empty_the_stack(self):
        folder = self.home / "Downloads"
        folder.mkdir()
        (folder / "ok.txt").write_text("x")
        odd = folder / os.fsdecode(b"caf\xe9.txt")
        info = os.stat(folder / "ok.txt")
        self.assertTrue(self.backend.thumbnail_path(odd, info).name.endswith(".png"))
        try:
            odd.write_text("x")
        except OSError:
            return  # macOS refuses such names; the laptop's file systems do not
        self.assertEqual(len(self.backend.listfiles(str(folder), "name")), 2)

    def test_a_long_folder_says_how_much_there_is(self):
        folder = self.home / "Many"
        folder.mkdir()
        for n in range(130):
            (folder / f"{n:03}.txt").write_text("")
        (folder / ".hidden").write_text("")
        items, total = self.backend.listed(str(folder), "name")
        self.assertEqual((len(items), items[0]["name"], total), (100, "000.txt", 130))
        self.assertEqual(len(self.backend.listfiles(str(folder), "name", limit=3)), 3)

    def test_recent_files_say_how_many_there_are(self):
        now = time.time()
        files = [self.home / f"{n:03}.txt" for n in range(131)]
        for path in files[:130]:
            path.write_text("")
        journal = {str(path): now - n for n, path in enumerate(files)}
        with mock.patch.object(self.backend, "journal", lambda: journal), \
             mock.patch.object(self.backend, "recent_policy", lambda: {"clearBefore": 0, "paths": {str(files[1]): now, str(files[129]): now}}):
            items, total = self.backend.listed("recent", "modified")
        # One was deleted, and two were removed from the list: one shown, one beyond the first hundred.
        self.assertEqual((len(items), [i["name"] for i in items[:2]], total), (100, ["000.txt", "002.txt"], 128))

    def test_recent_files_are_sorted_as_their_menu_says(self):
        now, sizes = time.time(), {"b.txt": 1, "A.png": 3, "c.txt": 2}
        for name, size in sizes.items():
            (self.home / name).write_text("x" * size)
        (self.home / "folder").mkdir()
        used = {str(self.home / name): now - n for n, name in enumerate(["b.txt", "folder", "c.txt", "A.png"])}
        with mock.patch.object(self.backend, "journal", lambda: used):
            order = {sort: [i["name"] for i in self.backend.listed("recent", sort)[0]] for sort in ("modified", "name", "kind", "size")}
        self.assertEqual(order["modified"], ["b.txt", "folder", "c.txt", "A.png"], "the one used last is first")
        self.assertEqual(order["name"], ["A.png", "b.txt", "c.txt", "folder"])
        self.assertEqual(order["kind"], ["folder", "A.png", "b.txt", "c.txt"])
        self.assertEqual([name for name in order["size"] if name in sizes], ["A.png", "c.txt", "b.txt"])

    def test_folders_have_the_name_of_the_system(self):
        config = self.home / ".config/user-dirs.dirs"
        config.parent.mkdir(parents=True, exist_ok=True)
        asked = lambda: [str(self.backend.user_folder(key, name)) for key, name in (("DOWNLOAD", "Downloads"), ("DESKTOP", "Desktop"))]
        home = str(self.home)
        self.assertEqual(asked(), [home + "/Downloads", home + "/Desktop"], "without the file")
        config.write_text('# XDG_DOWNLOAD_DIR="$HOME/Old"\nXDG_DESKTOP_DIR="$HOME/Escritorio"\nXDG_DOWNLOAD_DIR="/mnt/data/My downloads"\n')
        self.assertEqual(asked(), ["/mnt/data/My downloads", home + "/Escritorio"])
        config.write_text('XDG_DOWNLOAD_DIR="$HOME/Téléchargements"\nXDG_DESKTOP_DIR="relative"\n')
        self.assertEqual(asked(), [home + "/Téléchargements", home + "/Desktop"])

    def test_thumbnail_names_are_unchanged(self):
        import hashlib
        path = self.home / "é.png"
        path.write_text("x")
        info = path.stat()
        old = hashlib.sha256((str(path) + str(info.st_mtime_ns) + str(info.st_size)).encode()).hexdigest()
        self.assertEqual(self.backend.thumbnail_path(path).stem, old)

    def test_emptied_is_reported_even_when_it_fails(self):
        with mock.patch.object(self.backend.subprocess, "run", side_effect=OSError("no gio")):
            self.backend.empty_trash()
        self.assertEqual([kind for kind, _ in self.sent], ["error", "emptied", "trash"])

    def watcher(self, batches):
        """A Watcher fed with inotify records instead of a kernel."""
        watcher = self.backend.Watcher.__new__(self.backend.Watcher)
        numbers = {}  # one for each folder, whatever name it goes by
        watcher.libc = types.SimpleNamespace(inotify_add_watch=lambda fd, path, mask: numbers.setdefault(os.stat(path).st_ino, len(numbers) + 1))
        watcher.fd, watcher.paths, watcher.explicit, watcher.drives, watcher.stop = -1, {}, set(), set(), False
        data = [b"".join(struct.pack("iIII", wd, mask, 0, 16) + name.ljust(16, b"\0") for wd, mask, name in batch) for batch in batches]
        reads = mock.patch.object(self.backend.os, "read", side_effect=data + [OSError()])
        reads.start()
        self.addCleanup(reads.stop)
        return watcher

    def test_a_folder_that_went_away_is_watched_again(self):
        drive = self.home / "drive"
        drive.mkdir()
        watcher = self.watcher([[(1, 0x2000, b""), (1, 0x8000, b"")]])
        self.assertTrue(watcher.add(drive))
        self.assertFalse(watcher.add(drive))
        watcher.watch()
        self.assertEqual(self.sent, [("changed", {"folder": str(drive)})])
        self.assertEqual(watcher.again(), [str(drive)])
        self.assertEqual(watcher.again(), [])

    def test_downloads_linked_to_a_drive(self):
        drive, link = self.home / "drive", self.home / "linked"
        drive.mkdir()
        link.symlink_to(drive)
        watcher = self.watcher([[(1, 0x100, b"new")]])
        watcher.add(link)
        watcher.watch_drives([drive], [])
        watcher.watch()
        self.assertEqual(self.sent, [("changed", {"folder": str(link)})])

    def test_a_drive_pulled_out_while_in_use(self):
        drive = self.home / "drive"
        drive.mkdir()
        watcher = self.watcher([[(1, 0x100, b"old")], [(2, 0x100, b"new")]])
        watcher.add(drive)
        drive.rename(self.home / "still open")
        drive.mkdir()
        self.assertEqual(watcher.again(), [str(drive)])
        watcher.watch()
        self.assertEqual(self.sent, [("changed", {"folder": str(drive)})])

    def test_trash_count_follows_the_folder(self):
        share, trash = self.home / ".local/share", self.home / ".local/share/Trash"
        share.mkdir(parents=True, exist_ok=True)
        watcher = self.watcher([[(1, 0x100, b"Trash")], [(2, 0x100, b"a"), (2, 0x100, b"b")]])
        watcher.add(share, recent_only=True)
        for name in ("files", "info"):
            (trash / name).mkdir(parents=True)
        (trash / "files/a").write_text("x")
        watcher.watch()
        self.assertEqual([data for kind, data in self.sent if kind == "trash"], [{"count": 1}] * 2)

    def test_user_folder_edge_cases_and_case_insensitive_kind_sort(self):
        cfg = self.home / ".config/user-dirs.dirs"
        cfg.parent.mkdir(parents=True, exist_ok=True)
        # Repeated definitions: last valid wins; "/" and "$HOME/" are rejected.
        cfg.write_text('XDG_DOWNLOAD_DIR="$HOME/First"\nXDG_DOWNLOAD_DIR="$HOME/Descargas"\n')
        self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / "Descargas")
        cfg.write_text('XDG_DOWNLOAD_DIR="/"\n')
        self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / "Downloads")
        cfg.write_text('XDG_DOWNLOAD_DIR="$HOME/"\n')
        self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / "Downloads")
        cfg.write_text('XDG_DOWNLOAD_DIR="$HOME//DoubleSlash"\n')
        self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / "DoubleSlash")
        cfg.write_text('XDG_DOWNLOAD_DIR="$HOME/My \\"Downloads\\""\n')
        self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / 'My "Downloads"')
        # Custom absolute XDG_CONFIG_HOME is respected; relative XDG_CONFIG_HOME falls back to $HOME/.config.
        alt = self.home / "alt-cfg"
        alt.mkdir()
        (alt / "user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/CustomDL"\n')
        with mock.patch.dict(os.environ, XDG_CONFIG_HOME=str(alt)):
            self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / "CustomDL")
        with mock.patch.dict(os.environ, XDG_CONFIG_HOME="relative/cfg"):
            self.assertEqual(self.backend.user_folder("DOWNLOAD", "Downloads"), self.home / 'My "Downloads"')
        # BY_KIND sorts extensions case-insensitively.
        items = [{"name": n, "directory": False} for n in ("b.PNG", "a.jpg", "c.png")]
        self.assertEqual([i["name"] for i in sorted(items, key=self.backend.BY_KIND)], ["a.jpg", "b.PNG", "c.png"])


if __name__ == "__main__":
    unittest.main()
