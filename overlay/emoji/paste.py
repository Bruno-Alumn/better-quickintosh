"""Copy chosen Unicode text, paste it only into the original focused window, and give the clipboard back.

    paste.py EMOJI WINDOW-ADDRESS
"""
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

SAVED = Path(os.environ.get('XDG_RUNTIME_DIR') or '/nonexistent') / 'quickintosh-emoji-clipboard'
SECRET = ('application/x-kde-passwordManagerHint', 'x-kde-passwordManagerHint', 'application/x-keepassxc')
PREFERRED = ('x-special/gnome-copied-files', 'text/uri-list', 'image/png', 'text/plain;charset=utf-8', 'text/plain', 'UTF8_STRING')


def read(*args):
    return subprocess.run(['wl-paste', *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=2).stdout


def copy(data, mime='text/plain;charset=utf-8'):
    subprocess.run(['wl-copy', '--type', mime], input=data, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=3)


def remember(value, turn):
    """Keep what is on the clipboard in SAVED, for `turn` to give back when it has pasted `value`. False if there
    is nothing that can be given back."""
    try:
        types = read('--list-types').decode().splitlines()
        # Copied again, a password would no longer say that it is one, and the history would keep it.
        mime = None if any(t in types for t in SECRET) else next((t for t in PREFERRED if t in types), None)
        data = read('--no-newline', '--type', mime) if mime else b''
        if data and SAVED.exists():
            _, emoji, old_mime, old = SAVED.read_bytes().split(b'\n', 3)
            if data == emoji:  # of the emoji before this one, which still waits to make room
                mime, data = old_mime.decode(), old
        SAVED.unlink(missing_ok=True)
        if not data:
            return False
        with os.fdopen(os.open(SAVED, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'wb') as out:
            out.write(b'\n'.join([turn.encode(), value.encode(), mime.encode(), data]))
        return True
    except (OSError, ValueError, subprocess.SubprocessError):
        return False


def give_back(turn):
    """Runs on its own after the paste. The application asks for the clipboard when it gets to it, so wait."""
    time.sleep(1)
    try:
        whose, emoji, mime, data = SAVED.read_bytes().split(b'\n', 3)
        if whose != turn.encode():
            return  # another emoji has come since, and its turn does this
        SAVED.unlink()
        if read('--no-newline') == emoji:  # nothing else was copied
            copy(data, mime.decode())
    except (OSError, ValueError, subprocess.SubprocessError):
        pass


def main(value, target):
    if not value or len(value) > 80 or '\n' in value:
        raise SystemExit('Invalid emoji')
    turn = str(os.getpid())
    saved = remember(value, turn)
    copy(value.encode())
    if not re.fullmatch(r'0x[0-9a-fA-F]+', target) or target == '0x0':
        SAVED.unlink(missing_ok=True)
        return
    time.sleep(.28)
    pasted = False
    try:
        active = json.loads(subprocess.check_output(['hyprctl', 'activewindow', '-j'], text=True, timeout=2))
        if active.get('address') == target:
            name = str(active.get('class', '')).lower()
            terminal = any(term in name for term in ['kitty', 'foot', 'alacritty', 'wezterm', 'konsole', 'terminal', 'org.gnome.console', 'ghostty'])
            command = ';'.join('hl.dispatch(hl.dsp.send_key_state({mods="%s",key="V",state="%s",window="address:%s"}))'
                               % ('CTRL SHIFT' if terminal else 'CTRL', state, target) for state in ['down', 'up'])
            result = subprocess.run(['hyprctl', 'eval', command], capture_output=True, text=True, timeout=2)
            pasted = not result.returncode and 'error' not in result.stdout.lower()
            if not pasted:
                print('Emoji copied; automatic paste unavailable: ' + result.stdout.strip(), file=sys.stderr)
    except (OSError, ValueError, subprocess.SubprocessError):
        print('Emoji copied; original window is unavailable', file=sys.stderr)
    if not saved:
        return
    if pasted:
        subprocess.Popen([sys.executable, __file__, '--give-back', turn], start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        SAVED.unlink(missing_ok=True)  # the emoji is on the clipboard for the user to paste


if __name__ == '__main__':
    if sys.argv[1] == '--give-back':
        give_back(sys.argv[2])
    else:
        main(*sys.argv[1:3])
