"""Private Spotlight clipboard store shared with the Island.

Only the watcher receives raw clipboard bytes. The UI exchanges JSON summaries
and opaque entry names. Never interpret copied text as markup or a command.
"""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote, urlsplit


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, name = tempfile.mkstemp(dir=path.parent, prefix='.clipboard-')
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        Path(name).replace(path)
    finally:
        Path(name).unlink(missing_ok=True)


def read_json(path):
    try:
        value = json.loads(path.read_text())
        if not isinstance(value, dict):
            raise ValueError('Invalid clipboard state')
        return value
    except FileNotFoundError:
        return {}


def candidates(directory):
    if not directory.exists() or directory.is_symlink():
        return []
    files = []
    for path in directory.iterdir():
        if path.suffix not in ('.png', '.txt') or path.is_symlink():
            continue
        try:
            info = path.stat()
            if path.is_file():
                files.append((info.st_mtime_ns, path, info.st_size))
        except FileNotFoundError:
            continue
    return sorted(files, reverse=True)


def history(directory, limit, cache, *, entries=None, details=False):
    directory = Path(os.path.expandvars(str(directory))).expanduser()
    try:
        old = read_json(cache)
    except (ValueError, OSError):
        old = {}
    entries = candidates(directory) if entries is None else entries
    seen, rows, new = set(), [], {}
    for modified, path, size in entries[:max(0, min(1000, int(limit)))]:
        key = str(path)
        fingerprint = [modified, size]
        entry = old.get(key)
        try:
            if not isinstance(entry, dict) or entry.get('version') != fingerprint:
                entry = {'version': fingerprint, 'digest': digest(path)}
            info = path.stat()
            if [info.st_mtime_ns, info.st_size] != fingerprint:
                continue
            new[key] = entry
            if entry['digest'] in seen:
                continue
            seen.add(entry['digest'])
            text = ''
            if path.suffix == '.txt':
                with path.open(encoding='utf-8', errors='replace') as stream:
                    text = stream.read(4096)
            if details:
                rows.append((path, modified, text))
            else:
                rows.append(('image' if path.suffix == '.png' else 'text', key,
                             ' '.join(text.split())[:80]))
        except OSError:
            continue
    if new != old:
        atomic(cache, json.dumps(new, separators=(',', ':')).encode())
    return rows


def active_window():
    try:
        window = json.loads(subprocess.check_output(
            ['hyprctl', 'activewindow', '-j'], timeout=1, stderr=subprocess.DEVNULL))
        return window if isinstance(window, dict) else {}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def paste(target):
    # Spotlight is a layer surface. Wait for its keyboard grab to go away
    # and address only the original client, never the new foreground window.
    if not re.fullmatch(r'0x[0-9a-fA-F]+', target) or int(target, 16) == 0:
        return False
    time.sleep(.25)
    window = active_window()
    if window.get('address') != target:
        return False
    terminal = re.search('kitty|foot|alacritty|wezterm|konsole|terminal|gnome.console|ghostty',
                         window.get('class', ''), re.I)
    mods = 'CTRL SHIFT' if terminal else 'CTRL'
    command = ';'.join('hl.dispatch(hl.dsp.send_key_state({mods="%s",key="V",state="%s",window="address:%s"}))'
                       % (mods, state, target) for state in ('down', 'up'))
    try:
        result = subprocess.run(['hyprctl', 'eval', command], capture_output=True,
                                text=True, timeout=2)
        return not result.returncode and 'error' not in (result.stdout + result.stderr).lower()
    except (OSError, subprocess.SubprocessError):
        return False


def initial_selection():
    # wl-paste reports the current selection once at startup, even when empty.
    # Never import something copied while recording was off, or undo a clear
    # on the next shell start. Only the watcher identity is written here.
    parent = os.getppid()
    started = Path(f'/proc/{parent}/stat').read_text().rsplit(')', 1)[1].split()[19]
    token = f'{parent}-{started}'
    marker = Path(os.environ['XDG_RUNTIME_DIR']) / 'quickintosh-clipboard-watcher'
    try:
        if marker.read_text() == token:
            return False
    except FileNotFoundError:
        pass
    atomic(marker, token.encode())
    return True


def capture():
    if os.getenv('CLIPBOARD_STATE', 'data') != 'data':
        return None
    data = sys.stdin.buffer.read()
    if not data:
        return None
    window = active_window()
    types = subprocess.check_output(['wl-paste', '--list-types'], timeout=2).decode().splitlines()
    if any(t in types for t in ('application/x-kde-passwordManagerHint',
                                'x-kde-passwordManagerHint', 'application/x-keepassxc')):
        return None
    # A single selection can advertise text, HTML, PNG and file URIs.
    # Request the preferred representation once, with no added newline.
    order = ['x-special/gnome-copied-files', 'text/uri-list', 'image/png', 'text/plain;charset=utf-8', 'text/plain', 'UTF8_STRING']
    if any(t.startswith(('text/rtf', 'application/rtf', 'text/richtext', 'application/x-openoffice')) for t in types):
        order.append(order.pop(2)) # cells of a sheet or a paragraph, with a picture of it as well
    mime = next((t for t in order if t in types), None)
    if not mime:
        return None
    if len(types) > 1:
        data = subprocess.check_output(['wl-paste', '-n', '-t', mime], timeout=5)
    if mime == 'x-special/gnome-copied-files':
        data = data.partition(b'\n')[2]
        mime = 'text/uri-list'
    if mime == 'image/png' and not data.startswith(b'\x89PNG\r\n\x1a\n'):
        return None
    if mime != 'image/png':
        data.decode('utf-8')
    return (data, mime, window.get('class', '')) if data else None


class Store:
    def __init__(self, home):
        self.folder = home/'.cache/quickshell/spotlight_clip'
        self.meta = home/'.local/state/quickintosh/island-shelf/clipboard-meta.json'
        self.index = home/'.cache/quickintosh/performance/clipboard-index.json'
        self.config = home/'.config/quickintosh/shell-config.json'

    def execute(self, action, key='', payload=None):
        self.meta.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        with self.meta.with_suffix('.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                self.items = read_json(self.meta)
                if not all(isinstance(item, dict) for item in self.items.values()):
                    raise ValueError('Invalid clipboard metadata')
            except ValueError:
                # What was pinned is not known any more. Set aside, or nothing is ever recorded again; an entry
                # without a record is not removed for its age.
                kept = (self.meta.with_suffix('.broken' + (f'-{n}' if n > 1 else '')) for n in range(1, 100))
                self.meta.replace(next((path for path in kept if not path.exists()), self.meta.with_suffix('.broken')))
                self.items = {}
            before = json.dumps(self.items)
            self.options = read_json(self.config).get('spotlight', {}).get('clipboard', {})
            result = self.run(action, key, payload)
            after = json.dumps(self.items)
            if before != after or action in ('remove', 'clear'):
                atomic(self.meta, after.encode())
            return result

    def run(self, action, key, payload):
        if self.folder.is_symlink():
            raise ValueError('Invalid store')
        if action in ('copy', 'paste', 'remove'):
            path = self.folder / key
            if not key or path.name != key or path.suffix not in ('.txt', '.png') or path.is_symlink() or not path.is_file():
                raise ValueError('Invalid entry')
            if action == 'remove':
                path.unlink()
                self.items.pop(str(path), None)
                self.index.unlink(missing_ok=True)
                return
            mime = ('image/png' if path.suffix == '.png' else 'text/uri-list'
                    if self.items.get(str(path), {}).get('files') else 'text/plain;charset=utf-8')
            self.items.setdefault(str(path), {})['restoreUntil'] = time.time() + 3
            with path.open('rb') as stream:
                subprocess.run(['wl-copy', '--type', mime], stdin=stream, check=True,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
            return
        if action == 'store':
            if not payload or not self.options.get('enabled', True):
                return
            data, mime, source = payload
            image = mime == 'image/png'
            if not self.options.get('enableImage' if image else 'enableText', True):
                return
            name = hashlib.sha1(data).hexdigest() + ('.png' if image else '.txt')
            path = self.folder / name
            # Restoring a legacy file must not create a second, unpinned
            # entry with a new filename and the wrong source application.
            for key, metadata in self.items.items():
                previous = Path(key)
                if (metadata.get('restoreUntil', 0) >= time.time() and previous.parent == self.folder
                        and previous.suffix == path.suffix and not previous.is_symlink()
                        and previous.is_file() and previous.stat().st_size == len(data)
                        and previous.read_bytes() == data):
                    path = previous
                    break
            self.folder.mkdir(mode=0o700, parents=True, exist_ok=True)
            self.folder.chmod(0o700)
            entry = self.items.setdefault(str(path), {})
            if path.is_symlink():
                raise ValueError('Invalid entry')
            if path.is_file():
                path.touch()
            else:
                atomic(path, data)
            if entry.pop('restoreUntil', 0) < time.time():
                entry['sourceApp'] = source[:120]
            entry.update(files=mime == 'text/uri-list', recorded=True)
            if entry['files'] and data.startswith(b'file:///'):
                path_uri = urlsplit(data.splitlines()[0].decode())
                entry['directory'] = Path(unquote(path_uri.path)).is_dir()
            entry.pop('hidden', None)
        limit = max(1, min(1000, int(self.options.get('maxEntries', 60))))
        minutes = self.options.get('retentionMinutes', 480)
        cutoff = time.time_ns() - (minutes if minutes in (30, 480, 10080) else 480) * 60_000_000_000
        visible = []
        count = 0
        for stamp, path, size in candidates(self.folder):
            entry = self.items.get(str(path), {})
            saved = entry.get('pinned') or entry.get('favorite')
            # Legacy entries are kept on disk during migration. Explicit clear
            # and capacity eviction still apply, including legacy files.
            if saved and action == 'clear':
                entry['hidden'] = True
                continue
            if not saved and (action == 'clear' or stamp < cutoff or count >= limit):
                if action == 'clear' or entry.get('recorded') or (action == 'store' and count >= limit):
                    path.unlink(missing_ok=True)
                    self.items.pop(str(path), None)
                continue
            if entry.get('hidden'):
                continue
            if not saved:
                count += 1
            if self.options.get('enableImage' if path.suffix == '.png' else 'enableText', True):
                visible.append((stamp, path, size))
        if action == 'clear':
            self.index.unlink(missing_ok=True)
        if action == 'list':
            if not self.options.get('enabled', True):
                return []
            return [self.summary(*row) for row in history(self.folder, len(visible), self.index,
                                                        entries=visible, details=True)]

    def summary(self, path, stamp, raw):
        entry = self.items.get(str(path), {})
        kind = 'image' if path.suffix == '.png' else 'text'
        title, domain, icon = ' '.join(raw.split()), '', ''
        try:
            if entry.get('files'):
                paths = [unquote(urlsplit(line).path) for line in raw.splitlines() if line.startswith('file:')]
                if paths:
                    kind, title = 'file', ', '.join(Path(p).name or '/' for p in paths)
                    if paths[0].endswith('/') or entry.get('directory'):
                        icon = 'folder'
                    elif paths[0].lower().endswith(('.png', '.jpg', '.jpeg', '.webp', '.gif', '.avif')):
                        icon = 'image'
            if entry.get('files') and kind == 'text' and title.startswith(('https://', 'http://')) and ' ' not in title:
                domain = urlsplit(title).hostname or ''
                if domain:
                    kind = 'url'
        except ValueError:
            pass
        return dict(id=path.name, type=kind, preview=title, domain=domain, fileIcon=icon,
                    copied=stamp//1_000_000, sourceApp=entry.get('sourceApp', ''),
                    image=path.as_uri() if kind == 'image' else '')


if __name__ == '__main__':
    os.umask(0o077)
    action = sys.argv[1]
    try:
        if action == 'store' and initial_selection():
            sys.exit(0)
        if action == 'target':
            print(active_window().get('address', ''))
        else:
            payload = capture() if action == 'store' else None
            value = Store(Path.home()).execute(action, sys.argv[2] if len(sys.argv) > 2 else '', payload)
            if action == 'list':
                print(json.dumps(value, ensure_ascii=False))
            elif action == 'store' and payload:
                print('changed', flush=True)
            elif action == 'paste' and not paste(sys.argv[3]):
                sys.exit(2)
    except (OSError, ValueError, TypeError, subprocess.SubprocessError):
        sys.exit(1)
