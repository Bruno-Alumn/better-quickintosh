"""Which installed application a window belongs to, for windows whose class does not say it.

The rules that work for most windows are upstream's: AppCatalog (desktop file name, StartupWMClass,
executable) and ProcessIdentities (Flatpak id, Discord channels). This file adds what they miss:

  * One browser process owns the browser's windows and those of all its web apps, so an identity
    belongs to a window (process and class), never to a process.
  * The desktop file named like the class comes first, then StartupWMClass, then the executable. In
    upstream's single pass any launcher that runs `chromium --app-id=...` or `steam steam://...`
    could take the name of Chromium or Steam itself.
  * Electron apps started by a shared Electron report the class "electron": the path of the app
    says which one it is.
  * Games below Steam often report a class of their own: Steam's launcher process has the number.
"""
import re
import shlex
from pathlib import Path

from app_catalog import AppCatalog, identity
from app_identity import ProcessIdentities, discord_key

BROWSERS = ('brave', 'chrome', 'google-chrome', 'chromium', 'msedge', 'microsoft-edge', 'vivaldi', 'opera')
# Chromium names a web app's window "<browser>-<app id or address>-<profile>" on Wayland; its
# desktop file has that name too, or "crx_<app id>" as StartupWMClass. Same rule in AppIdentity.js.
WEB_APP = re.compile(r'(?:%s)-(.+)-(?:default|profile[ _]\d+)\Z' % '|'.join(BROWSERS), re.I)
CRX = re.compile(r'(?:crx_+)?([a-p]{32})\Z', re.I)
ELECTRON = re.compile(r'electron\d*\Z', re.I)
STEAM = re.compile(r'steam_app_\d+\Z', re.I)
STEAM_LAUNCH = re.compile(rb'(?:\A|\0)SteamLaunch\0AppId=(\d+)(?:\0|\Z)')
GENERIC_FOLDERS = {'', 'usr', 'lib', 'lib64', 'opt', 'bin', 'share', 'app', 'resources', 'home', 'electron', 'dist', 'build', 'src'}


def web_app(value):
    """The app id or address inside a Chromium web app's window class, or ''."""
    value = str(value or '')
    match = CRX.match(value) or WEB_APP.match(value)
    return match[1].lower() if match else ''


def plain_launch(command):
    """True for an Exec line that only starts its program: no web app, game or document."""
    return all(re.fullmatch(r'%[a-zA-Z]', part) for part in command[1:])


class Catalog(AppCatalog):
    """AppCatalog whose names go to the application with the best claim to them."""

    def refresh(self):
        before = self.aliases
        super().refresh()
        if self.aliases is not before and not self.system_catalog:
            self.repair()

    def _publish(self):
        # Upstream calls this at the end of a refresh, just before it writes the shared file.
        self.repair()
        super()._publish()

    def _entries(self):
        for path, (_, entry) in self.entry_cache.items():
            root = next((r for r in self.roots if Path(path).is_relative_to(r)), None)
            if root is not None:
                yield str(Path(path).relative_to(root)).replace('/', '-')[:-8], entry

    def repair(self):
        apps = {app['desktopId']: app for app in self.aliases.values()}
        by_key, by_class, by_program = {}, {}, {}
        for key, entry in self._entries():
            try:
                command = shlex.split(entry.get('Exec', ''))
                if entry.get('Type') != 'Application' or entry.getboolean('Hidden', False) \
                        or entry.getboolean('NoDisplay', False) or not command \
                        or discord_key(Path(command[0]).name + ' ' + entry.get('Name', '') + ' ' + key):
                    continue
            except ValueError:
                continue
            app = apps.get(key + '.desktop')
            program = identity(Path(command[0]).name)
            if app is None:
                # Every name it has was taken by others. Those others prove that the program is
                # installed; without them upstream had a reason to leave the entry out.
                if program not in self.aliases:
                    continue
                app = {'key': key, 'desktopId': key + '.desktop', 'name': entry.get('Name', key), 'icon': entry.get('Icon', ''),
                       'categories': [value for value in entry.get('Categories', '').split(';') if value]}
            by_key.setdefault(identity(key), app)
            wm_class = identity(entry.get('StartupWMClass', ''))
            if wm_class:
                by_class.setdefault(wm_class, app)
            if program in self.aliases and plain_launch(command):
                by_program.setdefault(program, app)
        self.aliases.update({**by_program, **by_class, **by_key})


class WindowIdentities:
    def __init__(self, proc=Path('/proc'), processes=None):
        self.proc = Path(proc)
        self.processes = processes or ProcessIdentities(proc)
        self.games = {}

    def _stat(self, pid):
        """(parent, start time) of a process."""
        text = (self.proc / str(pid) / 'stat').read_text()
        fields = text[text.rfind(')') + 2:].split()
        return int(fields[1]), fields[19]

    def steam_game(self, pid):
        """steam_app_<number> when Steam's launcher is an ancestor of the process, else ''."""
        try:
            pid = int(pid)
            parent, started = self._stat(pid)
            token = (pid, started)
            if token in self.games:
                return self.games[token]
            found = ''
            for _ in range(12):
                match = STEAM_LAUNCH.search((self.proc / str(pid) / 'cmdline').read_bytes())
                if match:
                    found = 'steam_app_' + match[1].decode()
                    break
                if parent <= 1:
                    break
                pid = parent
                parent, _ = self._stat(pid)
            if len(self.games) > 256:
                self.games.clear()
            self.games[token] = found
            return found
        except (OSError, ValueError, TypeError, IndexError):
            return ''

    def electron_app(self, pid, catalog):
        """The application whose folder a shared Electron was started with."""
        try:
            parts = (self.proc / str(int(pid)) / 'cmdline').read_bytes().split(b'\0')
        except (OSError, ValueError, TypeError):
            return {}
        for part in parts[1:]:
            path = part.decode(errors='replace')
            if not path.startswith('/'):
                continue
            for name in reversed(Path(path).parts):
                name = re.sub(r'\.asar\Z', '', name)
                if name.casefold() in GENERIC_FOLDERS or ELECTRON.match(name):
                    continue
                app = catalog.resolve(name)
                if app:
                    return app
            return {}
        return {}

    def identify_one(self, client, catalog):
        names = [str(client.get(field) or '') for field in ('class', 'initialClass')]
        for name in names:
            if web_app(name):
                # Never the browser's own identity, whoever the process belongs to.
                return self._row(catalog.resolve(name, 'crx_' + web_app(name), 'crx__' + web_app(name)))
        for name in names:
            if STEAM.match(name):
                # A Flatpak Steam is the sandbox its games run in; the game is what counts.
                return self._row(catalog.resolve(name))
        found = self.processes.identify([client], catalog).get(str(client.get('pid')))
        if found:
            return found
        if any(ELECTRON.match(name) for name in names):
            found = self._row(self.electron_app(client.get('pid'), catalog))
            if found:
                return found
        game = self.steam_game(client.get('pid'))
        return self._row(catalog.resolve(game)) if game else None

    @staticmethod
    def _row(app):
        return {'key': app['key'], 'name': app['name'], 'icon': app.get('icon', ''), 'desktopId': app['desktopId']} if app else None

    def identify(self, clients, catalog):
        """{client['id']: identity}. The id is the Dock's own name for process and class."""
        catalog.refresh()
        result = {}
        for client in clients if isinstance(clients, list) else []:
            if not isinstance(client, dict) or not isinstance(client.get('pid'), int) or client.get('id', '') in {'', *result}:
                continue
            found = self.identify_one(client, catalog)
            if found:
                result[client['id']] = found
        return result
