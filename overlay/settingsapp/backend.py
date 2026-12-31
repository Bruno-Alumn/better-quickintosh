"""Linux capabilities behind Quickintosh Settings. No arbitrary command execution."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import configparser
import base64
import datetime
import fcntl
import json
import os
import platform
import pwd
import re
import shutil
import subprocess
import tempfile
import sys
import threading
import time
import xml.etree.ElementTree as ET
from functools import lru_cache
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
import system_updates
import printing

HOME = Path.home()
STATE = Path(os.environ.get('XDG_STATE_HOME', HOME / '.local/state')) / 'quickintosh/settings'
PREFERENCES = HOME / '.config/quickintosh/core/settings-preferences.json'
OUTPUT = threading.Lock()
import compositor_policy
INPUTS = {
    'input:sensitivity': ('number', -1, 1),
    'input:accel_profile': ('choice', ['flat', 'adaptive']),
    'input:natural_scroll': ('bool',),
    'input:scroll_factor': ('number', .1, 3),
    'input:repeat_rate': ('int', 10, 100),
    'input:repeat_delay': ('int', 100, 1000),
    'input:kb_layout': ('text',), 'input:kb_variant': ('text',),
    'input:touchpad:natural_scroll': ('bool',),
    'input:touchpad:tap-to-click': ('bool',),
    'input:touchpad:disable_while_typing': ('bool',),
    'input:touchpad:clickfinger_behavior': ('bool',),
    'input:touchpad:scroll_factor': ('number', .1, 3),
    'cursor:inactive_timeout': ('number', 0, 120),
}
INPUTS.update(compositor_policy.OPTIONS | compositor_policy.HYPRIMATE_OPTIONS | compositor_policy.GLASS_OPTIONS)



def run(args, timeout=8, check=True):
    result = subprocess.run(args, encoding='utf-8', errors='replace', capture_output=True, timeout=timeout, env=dict(os.environ, LC_ALL='C.UTF-8'))
    if check and result.returncode:
        raise RuntimeError((result.stderr or result.stdout or 'The service is unavailable.').strip()[:800])
    return result.stdout.strip()


def read(path, default=''):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return default


def read_json(path, default=None):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return {} if default is None else default


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(f'.{os.getpid()}.{threading.get_ident()}.tmp')
    temporary.write_text(json.dumps(data, ensure_ascii=True))
    temporary.chmod(0o600)
    temporary.replace(path)


def remember_file(path):
    """Keep rice-specific changes to user services reversible on rice exit."""
    path = Path(path)
    if not path.is_relative_to(HOME):
        raise ValueError('Settings may only override user configuration files.')
    record = read_json(STATE/'files.json')
    key = str(path)
    if key not in record:
        record[key] = {'link': os.readlink(path)} if path.is_symlink() else {'data': base64.b64encode(path.read_bytes()).decode(), 'mode':path.stat().st_mode & 0o777} if path.exists() else None
        write_json(STATE/'files.json', record)


def file_snapshot(path):
    return {'link': os.readlink(path)} if path.is_symlink() else {'data': base64.b64encode(path.read_bytes()).decode(), 'mode':path.stat().st_mode & 0o777} if path.exists() else None


def put_snapshot(path, saved):
    path.unlink(missing_ok=True)
    if saved is None:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    if 'link' in saved:
        path.symlink_to(saved['link'])
    else:
        path.write_bytes(base64.b64decode(saved['data']))
        path.chmod(saved.get('mode', 0o600))


def restore_files():
    previous = read_json(STATE/'files.json')
    if not previous:
        return
    desired = read_json(STATE/'file-preferences.json')
    for name, saved in previous.items():
        path = Path(name)
        if not path.is_relative_to(HOME):
            continue
        desired[name] = file_snapshot(path)
        put_snapshot(path, saved)
    write_json(STATE/'file-preferences.json', desired)
    (STATE/'files.json').unlink(missing_ok=True)


def activate_files():
    active = read_json(STATE/'files.json')
    for name, saved in read_json(STATE/'file-preferences.json').items():
        path = Path(name)
        if not path.is_relative_to(HOME) or name in active:
            continue
        remember_file(path)
        put_snapshot(path, saved)


def split_nm(line):
    fields, current, escaped = [], '', False
    for char in line:
        if escaped:
            current += char
            escaped = False
        elif char == '\\':
            escaped = True
        elif char == ':':
            fields.append(current)
            current = ''
        else:
            current += char
    return fields + [current]


def system_info():
    release = {}
    for line in read('/etc/os-release').splitlines():
        if '=' in line:
            key, value = line.split('=', 1)
            release[key] = value.strip('"')
    cpu = next((line.split(':', 1)[1].strip() for line in read('/proc/cpuinfo').splitlines() if line.startswith('model name')), platform.machine())
    mem = next((int(line.split()[1]) * 1024 for line in read('/proc/meminfo').splitlines() if line.startswith('MemTotal:')), 0)
    me = pwd.getpwuid(os.getuid())
    return dict(hostname=platform.node(), os=release.get('PRETTY_NAME', 'Linux'), kernel=platform.release(),
                cpu=cpu, memory=mem, architecture=platform.machine(),
                model=read('/sys/devices/virtual/dmi/id/product_name'),
                vendor=read('/sys/devices/virtual/dmi/id/sys_vendor'),
                user=me.pw_name, fullName=me.pw_gecos.split(',')[0] or me.pw_name,
                home=me.pw_dir, uid=me.pw_uid,
                avatar=str(HOME / '.face') if (HOME / '.face').is_file() else '',
                generation=str(Path('/run/current-system').resolve()),
                capabilities={key: bool(shutil.which(command)) for key, command in {'steam':'steam', 'passwords': 'seahorse', 'backups': 'pika-backup', 'networkEditor': 'nm-connection-editor', 'scanner': 'simple-scan'}.items()},
                uptime=float(read('/proc/uptime', '0').split()[0]))


def storage_info():
    total, used, free = shutil.disk_usage('/')
    return dict(total=total, used=used, free=free, reserved=total-used-free, location='/', folders=[])


def network_info():
    devices = []
    for line in run(['nmcli', '-t', '-f', 'DEVICE,TYPE,STATE,CONNECTION', 'device']).splitlines():
        fields = split_nm(line)
        if len(fields) == 4:
            devices.append(dict(zip(['device', 'type', 'state', 'connection'], fields)))
    profiles = []
    for line in run(['nmcli', '-t', '-f', 'UUID,NAME,TYPE,DEVICE', 'connection', 'show']).splitlines():
        fields = split_nm(line)
        if len(fields) == 4:
            profiles.append(dict(zip(['uuid', 'name', 'type', 'device'], fields)))
    return dict(devices=devices, profiles=profiles, hostname=platform.node())


def input_values(keys):
    # One IPC round trip per chunk. Unknown options emit plain text; successful
    # results are compact JSON objects with their own option names.
    values = {}
    keys = sorted(set(keys) & INPUTS.keys())
    for start in range(0, len(keys), 48):
        commands = ' ; '.join('getoption ' + key for key in keys[start:start + 48])
        try:
            response = run(['hyprctl', '-j', '--batch', commands])
        except RuntimeError:
            continue
        for line in response.splitlines():
            if not line.lstrip().startswith('{'):
                continue
            try:
                data = json.loads(line)
                key = data.get('option')
                if key not in INPUTS:
                    continue
                value = next((data[n] for n in ('bool', 'int', 'float', 'str', 'css') if n in data), None)
                if value == '[[EMPTY]]':
                    value = ''
                values[key] = bool(value) if INPUTS[key][0] == 'bool' and value is not None else '' if value == '[[EMPTY]]' else value
            except ValueError:
                continue
    return values


@lru_cache(maxsize=1)
def keyboard_layouts():
    paths = [Path(os.environ.get('QUICKINTOSH_XKB_RULES', '/nix/store/4vij9dvkfsdglc3mng0ib3fflam2j9k9-xkeyboard-config-2.48/share/X11/xkb/rules/evdev.xml')),
             Path('/run/current-system/sw/share/X11/xkb/rules/evdev.xml')]
    for path in paths:
        try:
            tree = ET.parse(path)
            return [dict(id=layout.findtext('configItem/name'), label=layout.findtext('configItem/description'),
                         variants=[dict(id='', label='Default')] + [dict(id=v.findtext('configItem/name'), label=v.findtext('configItem/description')) for v in layout.findall('variantList/variant')])
                    for layout in tree.findall('layoutList/layout')]
        except (OSError, ET.ParseError):
            continue
    return []


def input_info():
    return dict(layouts=keyboard_layouts(), values=input_values(key for key in INPUTS if key.startswith(('input:', 'cursor:'))), devices=json.loads(run(['hyprctl', 'devices', '-j'])))


def set_defaults(gio, app, types):
    previous = {mime: gio.AppInfo.get_default_for_type(mime, False) for mime in types}
    try:
        for mime in types:
            if not app.set_as_default_for_type(mime):
                raise ValueError('Could not set default application.')
        for mime in types:
            actual = gio.AppInfo.get_default_for_type(mime, False)
            if not actual or actual.get_id() != app.get_id():
                raise ValueError('Could not verify default application.')
    except Exception:
        for mime, old in previous.items():
            if old:
                old.set_as_default_for_type(mime)
        raise


def browser_png(icon, desktop_id, roots):
    """Resolve installed PNG artwork even when the Qt theme returns an icon provider URL."""
    if hasattr(icon, 'get_file'):
        path = icon.get_file().get_path()
        if path and path.lower().endswith('.png') and Path(path).is_file():
            return Path(path).as_uri()
    names = list(icon.get_names()) if hasattr(icon, 'get_names') else []
    names.append(desktop_id.removesuffix('.desktop'))
    for name in dict.fromkeys(names):
        if not name or '/' in name:
            continue
        filename = name.removesuffix('.png') + '.png'
        for base in roots:
            for size in (48, 64, 128, 256, 512, 96, 32, 24, 16):
                path = base / 'icons/hicolor' / f'{size}x{size}' / 'apps' / filename
                if path.is_file():
                    return path.as_uri()
            path = base / 'pixmaps' / filename
            if path.is_file():
                return path.as_uri()
    return ''


def applications():
    from gi.repository import Gio, GLib
    roots = list(dict.fromkeys(Path(d) for d in (GLib.get_user_data_dir(), *GLib.get_system_data_dirs(), '/usr/share') if os.path.isabs(d)))
    handlers = [{a.get_id() for a in Gio.AppInfo.get_all_for_type('x-scheme-handler/' + scheme)}
                for scheme in ('http', 'https')]
    browsers = handlers[0] & handlers[1]
    apps = []
    for entry in Gio.AppInfo.get_all():
        ident = entry.get_id()
        if not ident or not entry.should_show():
            continue
        icon = entry.get_icon()
        app = dict(id=ident, name=entry.get_display_name(), browser=ident in browsers,
                   icon=icon.to_string() if icon else '')
        if app['browser']:
            app['iconPng'] = browser_png(icon, ident, roots)
        apps.append(app)
    types = ['x-scheme-handler/http', 'x-scheme-handler/mailto', 'text/plain', 'application/pdf', 'image/png', 'video/mp4', 'audio/mpeg']
    defaults = {}
    for mime in types:
        app = Gio.AppInfo.get_default_for_type(mime, False)
        defaults[mime] = app.get_id() if app else ''
    secure = Gio.AppInfo.get_default_for_type('x-scheme-handler/https', False)
    if not secure or secure.get_id() != defaults['x-scheme-handler/http']:
        defaults['x-scheme-handler/http'] = ''
    return dict(apps=sorted(apps, key=lambda a: a['name'].casefold()), defaults=defaults)


def audio_info():
    nodes = json.loads(run(['pw-dump']))
    outputs, inputs = [], []
    for node in nodes:
        props = node.get('info', {}).get('props', {})
        media = props.get('media.class', '')
        if media in {'Audio/Sink', 'Audio/Source'}:
            (outputs if media == 'Audio/Sink' else inputs).append(dict(id=node['id'], name=props.get('node.description', props.get('node.name', 'Audio device'))))
    defaults = {}
    for kind, token in [('output', '@DEFAULT_AUDIO_SINK@'), ('input', '@DEFAULT_AUDIO_SOURCE@')]:
        text = run(['wpctl', 'get-volume', token], check=False)
        value = re.search(r'Volume:\s*([0-9.]+)', text)
        info = run(['wpctl', 'inspect', token], check=False)
        identity = re.search(r'^id (\d+)', info)
        defaults[kind] = dict(id=int(identity[1]) if identity else 0, volume=float(value[1]) if value else 0,
                              muted='MUTED' in text, available=value is not None)
    return dict(outputs=outputs, inputs=inputs, **defaults)


SHORTCUT_MODIFIERS = [(64, 'Super'), (4, 'Ctrl'), (8, 'Alt'), (1, 'Shift')]


def keyboard_profile_path():
    return shortcut_path().with_name('keyboard-profile')


def keyboard_profile():
    return 'legacy' if read(keyboard_profile_path()).strip() == 'legacy' else 'macos'


def reload_shortcuts(check=True, *, retry=False):
    command = ['hyprctl', 'eval', 'assert(hl._quickintoshReloadBindings, "missing shortcut bridge")()']
    for attempt in range(2):
        try:
            result = run(command, check=check)
            if check and result.strip().lower() != 'ok':
                raise RuntimeError(result)
            return 'ok'
        except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
            print(f'Quickintosh shortcut reload: {exc}', file=sys.stderr)
            if not check:
                return
            if 'missing shortcut bridge' in str(exc):
                raise RuntimeError('The shortcut service is unavailable. Sign out and back in to reconnect.') from exc
            if retry and not attempt:
                time.sleep(.15)
                continue
            raise RuntimeError('Could not apply shortcuts. Check the Hyprland connection and try again.') from exc


def set_keyboard_profile(profile):
    if profile not in ('macos', 'legacy'):
        raise ValueError('Unknown keyboard shortcut profile.')
    path = keyboard_profile_path()
    previous = path.read_bytes() if path.exists() else None
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as target:
        target.write((profile+'\n').encode())
        temporary = Path(target.name)
    temporary.replace(path)
    try:
        reload_shortcuts(retry=True)
    except Exception:
        if previous is None:
            path.unlink(missing_ok=True)
        else:
            path.write_bytes(previous)
        reload_shortcuts(check=False)
        raise
    return shortcuts_info()


def shortcut_path():
    return Path(os.environ.get('XDG_CONFIG_HOME', HOME / '.config')) / 'quickintosh/core/shortcuts.tsv'


def shortcut_overrides():
    return dict(line.split('\t', 1) for line in read(shortcut_path()).splitlines() if '\t' in line)


EDITABLE_LUA_SHORTCUTS = {
    'Spotlight', 'Launchpad', 'Clipboard history', 'Emoji picker', 'Command runner',
    'Control center', 'Toggle bar', 'Toggle dock', 'Open shell settings', 'Session menu',
    'Lock screen', 'Shell AI assistant', 'Toggle shell game mode', 'Toggle keep awake',
    'Shell profiles', 'Activate notch item', 'Notch information', 'Wallpaper panel',
    'Toggle dark mode', 'Toggle night light', 'Turn off monitors', 'Edit desktop widgets',
    'Screenshot menu (freeze, select: Copy/Save/Editor/OCR/Lens)', 'Capture / Quickshot',
    'OCR (region selector)', 'Fullscreen markup/annotation',
    'Capture display under pointer (save + clipboard)', 'Toggle do not disturb',
    'Volume up', 'Volume down', 'Mute audio', 'Brightness up', 'Brightness down',
    'Notification center',
}


def shortcut_defaults():
    config = Path(os.environ.get('XDG_CONFIG_HOME', HOME / '.config'))
    directory = config / ('quickintosh/hypr' if os.environ.get('QUICKINTOSH_ISOLATED') == '1' else 'hypr')
    path = directory / 'quickintosh-shortcut-defaults.tsv'
    # Preserve a trailing tab for actions with no assigned default.
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return {}
    return dict(line.split('\t', 1) for line in lines if '\t' in line)


def editable_shortcut(bind, defaults=None):
    allowed = set(shortcut_defaults() if defaults is None else defaults) | EDITABLE_LUA_SHORTCUTS
    return (bind.get('description') in allowed
            and not bind.get('submap') and not bind.get('mouse') and not bind.get('release'))


def shortcuts_info():
    binds = json.loads(run(['hyprctl', 'binds', '-j']))
    rows = []
    defaults, overrides = shortcut_defaults(), shortcut_overrides()
    counts = {}
    for binding in binds:
        name = binding.get('description')
        counts[name] = counts.get(name, 0) + 1
    for bind in binds:
        if not bind.get('description'):
            continue
        mask = int(bind.get('modmask', 0))
        mods = [name for bit, name in SHORTCUT_MODIFIERS if mask & bit]
        key = bind.get('key') or f"code:{bind.get('keycode', 0)}"
        rows.append(dict(name=bind['description'], key='+'.join(mods + [str(key)]),
                         editable=counts[bind['description']]==1 and editable_shortcut(bind, defaults), customized=bind['description'] in overrides,
                         default=defaults.get(bind['description'],'')))
    for name in defaults.keys() - counts.keys():
        rows.append(dict(name=name, key='', editable=True, customized=name in overrides, default=defaults[name]))
    return dict(items=sorted(rows, key=lambda row: (not row['editable'], row['name'].casefold())),
                customized=bool(shortcut_overrides()), profile=keyboard_profile())


def shortcut_signature(chord):
    parts = [part.strip() for part in str(chord).split('+')]
    key = parts.pop()
    aliases = {name.casefold(): (bit, name.upper()) for bit, name in SHORTCUT_MODIFIERS}
    if not re.fullmatch(r'(?:[a-zA-Z0-9_]{1,48}|code:[1-9][0-9]{0,2})', key) or any(part.casefold() not in aliases for part in parts):
        raise ValueError('Use a shortcut such as Super+Shift+S.')
    mods = {aliases[part.casefold()] for part in parts}
    equivalent = {'enter':'return', 'esc':'escape', 'pageup':'prior', 'pagedown':'next', 'space':'space'}
    return sum(bit for bit, _ in mods), equivalent.get(key.casefold(), key.casefold()), mods, key


def check_shortcut_conflicts(label, chord, binds, restoring=None):
    mask, key, _, _ = shortcut_signature(chord)
    for bind in binds:
        other = bind.get('description', '')
        if other == label:
            continue
        if restoring and other in restoring:
            if not restoring[other]:  # An unassigned default releases its chord.
                continue
            other_mask, other_key, _, _ = shortcut_signature(restoring[other])
        else:
            other_mask = bind.get('modmask', 0)
            existing = bind.get('key') or f"code:{bind.get('keycode', 0)}"
            aliases = {'enter':'return','esc':'escape','pageup':'prior','pagedown':'next'}
            other_key = aliases.get(str(existing).casefold(),str(existing).casefold())
        if other_mask == mask and other_key == key:
            raise ValueError('Already used by ' + (other or 'another shortcut') + '.')


def save_shortcut(args):
    path = shortcut_path()
    previous = shortcut_overrides()
    desired = dict(previous)
    if args.get('reset'):
        label = args.get('label')
        if label:
            if label not in shortcut_defaults() and label not in EDITABLE_LUA_SHORTCUTS:
                raise ValueError('Unknown shortcut.')
            desired.pop(label, None)
        else:
            desired.clear()
    else:
        label = args['label']
        binds = json.loads(run(['hyprctl', 'binds', '-j']))
        defaults = shortcut_defaults()
        matches = [b for b in binds if b.get('description') == label]
        if (matches or label not in defaults) and (len(matches) != 1 or not editable_shortcut(matches[0], defaults)):
            raise ValueError('This shortcut is managed by the Hyprland configuration.')
        mask, key_normalized, mods, key = shortcut_signature(args['value'])
        # A letter or Return alone would no longer be typed anywhere.
        if not mask & ~1 and re.fullmatch(r'[a-z0-9]|kp_.*|code:.*|space|return|tab|backspace|delete|insert|home|end|prior|next|left|right|up|down|escape|plus|minus|equal|slash|backslash|comma|period|semicolon|apostrophe|bracketleft|bracketright|grave|asterisk', key_normalized):
            raise ValueError('Add a modifier key, such as Super.')
        swap = args.get('swap')
        if swap:
            peers = [b for b in binds if b.get('description') == swap]
            if not matches or swap == label or len(peers) != 1 or not editable_shortcut(peers[0], defaults):
                raise ValueError('Shortcut cannot be swapped.')
            peer = peers[0]
            current = matches[0]
            if (mask, key_normalized) != (peer['modmask'], peer.get('key', '').casefold()):
                raise ValueError('Shortcut changed. Try again.')
            parts = [name.upper() for bit, name in SHORTCUT_MODIFIERS if current['modmask'] & bit]
            old = ' + '.join(parts + [current.get('key') or f"code:{current['keycode']}"])
            exchange = {label: args['value'], swap: old}
            check_shortcut_conflicts(swap, old, binds, exchange)
            check_shortcut_conflicts(label, args['value'], binds, exchange)
            desired[swap] = old
        else:
            check_shortcut_conflicts(label, args['value'], binds)
        desired[label] = ' + '.join([name for _, name in sorted(mods, reverse=True)] + [key])

    if args.get('reset'):
        binds = json.loads(run(['hyprctl', 'binds', '-j']))
        defaults = shortcut_defaults()
        restoring = {label: defaults[label] for label in previous if label not in desired and label in defaults}
        for label, chord in restoring.items():
            if not chord:
                continue
            check_shortcut_conflicts(label, chord, binds, restoring)

    def write(entries):
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as target:
            for label, key in sorted(entries.items()):
                target.write(f'{label}\t{key}\n')
            temporary = target.name
        os.replace(temporary, path)

    write(desired)
    try:
        reload_shortcuts()
    except Exception:
        write(previous)
        reload_shortcuts(check=False)
        raise
    return shortcuts_info()


def audio_devices(kind):
    devices = json.loads(run(['pactl','-f','json','list',kind]))
    for device in devices:  # a list for sinks and sources, by name for cards
        if isinstance(device.get('ports'), list):
            device['ports'] = {port['name']: port for port in device['ports']}
    return devices


SYSTEM_AUTOSTART = Path('/etc/xdg/autostart')


def login_items():
    result = []
    system = SYSTEM_AUTOSTART
    personal = HOME / '.config/autostart'
    paths = {p.name: p for d in [system, personal] if d.exists() for p in d.glob('*.desktop')}
    for name, path in paths.items():
        conf = configparser.ConfigParser(interpolation=None, strict=False)
        try:
            conf.read(path)
            entry = conf['Desktop Entry']
            enabled = entry.get('Hidden', 'false').lower() != 'true' and entry.get('X-GNOME-Autostart-enabled', 'true').lower() != 'false'
            # A part of the system, not an application. One that was turned on or off here stays in the list.
            changed_here = path.parent == personal and (system / name).exists()
            if enabled and not changed_here and entry.get('NoDisplay', 'false').lower() == 'true':
                continue
            result.append(dict(id=name, name=entry.get('Name', name), icon=entry.get('Icon', ''), enabled=enabled,
                               description=entry.get('Comment', ''), system=path.parent == system))
        except (configparser.Error, KeyError, UnicodeError, OSError):
            continue
    return dict(items=sorted(result, key=lambda a: a['name'].casefold()))


def privacy_info():
    nodes = json.loads(run(['pw-dump']))
    streams = []
    for node in nodes:
        props = node.get('info', {}).get('props', {})
        media = props.get('media.class', '')
        if media.startswith('Stream/'):
            streams.append(dict(name=props.get('application.name', props.get('node.name', 'Application')),
                                media=media, id=node.get('id')))
    flatpaks = []
    if shutil.which('flatpak'):
        for line in run(['flatpak', 'list', '--app', '--columns=application,name'], check=False).splitlines():
            parts = line.split('\t')
            if len(parts) >= 2:
                flatpaks.append(dict(id=parts[0], name=parts[1]))
    return dict(streams=streams, cameras=[p.name for p in Path('/dev').glob('video*')], flatpaks=flatpaks,
                secretManager=bool(shutil.which('seahorse')), backupManager=bool(shutil.which('pika-backup')))


def users_info():
    # NSS enumeration can be incomplete even when direct UID lookup succeeds.
    current_uid = os.getuid()
    accounts = {u.pw_uid: u for u in pwd.getpwall()
                if 1000 <= u.pw_uid < 65534 and Path(u.pw_shell).name not in {'nologin', 'false'}}
    current = pwd.getpwuid(current_uid)
    accounts[current_uid] = current
    return dict(users=[dict(name=u.pw_name, fullName=u.pw_gecos.split(',')[0], uid=u.pw_uid, home=u.pw_dir,
                           current=u.pw_uid == current_uid) for u in sorted(accounts.values(), key=lambda u: u.pw_uid)],
                declarative=Path('/etc/passwd').is_symlink())


def datetime_info():
    values = {}
    for line in run(['timedatectl', 'show', '--property=Timezone', '--property=NTP', '--property=NTPSynchronized'], check=False).splitlines():
        if '=' in line:
            key, value = line.split('=', 1)
            values[key] = value
    values['date'] = datetime.datetime.now().isoformat(timespec='seconds')
    values['locale'] = os.environ.get('LANG', '')
    return values


def updates_info():
    generations = []
    for p in sorted(Path('/nix/var/nix/profiles').glob('system-*-link'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        generations.append(dict(name=p.name, path=str(p.resolve()), date=datetime.datetime.fromtimestamp(p.lstat().st_mtime).isoformat(timespec='minutes')))
    return dict(system_updates.status(), generations=generations)


def check_updates():
    return system_updates.check()


def permissions(app):
    allowed = {a['id'] for a in privacy_info()['flatpaks']}
    if app not in allowed:
        raise ValueError('Application is not installed.')
    conf = configparser.ConfigParser(interpolation=None, strict=False)
    conf.read_string(run(['flatpak', 'info', '--show-permissions', app]))
    context = dict(conf['Context']) if conf.has_section('Context') else {}
    override = configparser.ConfigParser(interpolation=None, strict=False)
    text = run(['flatpak', 'override', '--user', '--show', app], check=False)
    if text:
        override.read_string(text)
        if override.has_section('Context'):
            for key, tokens in override['Context'].items():
                original=context.get(key, '').split(';')
                changes=tokens.split(';')
                names={token.lstrip('!').split(':',1)[0] for token in changes if token}
                context[key]=';'.join([token for token in original if token and token.lstrip('!').split(':',1)[0] not in names]+[token for token in changes if token])
    def granted(key, wanted, broader=()):
        tokens = context.get(key, '').split(';')
        def named(token):return token.split(':', 1)[0]
        positives = {named(token) for token in tokens if token and not token.startswith('!')}
        negatives = {named(token[1:]) for token in tokens if token.startswith('!')}
        return wanted not in negatives and bool(({wanted} | set(broader)) & positives)
    return dict(app=app, context=context, grants=dict(network=granted('shared','network'),
                home=granted('filesystems','home',('host',)),
                downloads=granted('filesystems','xdg-download',('home','host'))))


def allow_home_again(override):
    """Take back what turning the Home Folder off wrote: what the app itself asks for, maybe all files, holds again."""
    try:
        override = override.resolve()
        lines = override.read_text(encoding='utf-8').splitlines(keepends=True)
    except (OSError, RuntimeError, UnicodeDecodeError):
        return False
    # Only that line: the rest of the file, comments too, may be somebody's own.
    group, result, found = '', [], False
    for line in lines:
        if line.lstrip().startswith('['):
            group = line.strip()
        key, _, value = line.partition('=')
        tokens = [token.strip() for token in value.split(';') if token.strip()]
        if group == '[Context]' and key.strip() == 'filesystems' and '!home' in tokens:
            found = True
            kept = [token for token in tokens if token not in ('!home', '!host')]
            if not kept:
                continue
            line = 'filesystems='+';'.join(kept)+';\n'
        result.append(line)
    if found:
        temporary = override.with_name(f'{override.name}.{os.getpid()}.{threading.get_ident()}.tmp')
        try:
            temporary.touch(mode=0o600)
            temporary.write_text(''.join(result), encoding='utf-8')
            shutil.copymode(override, temporary)
            temporary.replace(override)
        finally:
            temporary.unlink(missing_ok=True)
    return found


def validate_input(key, value):
    if key not in INPUTS:
        raise ValueError('Unsupported input setting.')
    spec = INPUTS[key]
    if key in {'general:gaps_in','general:gaps_out'} and isinstance(value,str) and re.fullmatch(r'[0-9 ]{1,40}',value) and 1 <= len(value.split()) <= 4 and all(0 <= int(n) <= spec[2] for n in value.split()):
        return value
    if spec[0] == 'plugin-color':
        if not ((isinstance(value, int) and not isinstance(value, bool) and 0 <= value <= 0xffffffff)
                or (isinstance(value, str) and re.fullmatch(r'(?:#|0x)?[0-9a-fA-F]{8}', value))):
            raise ValueError('Enter eight hexadecimal ARGB digits.')
    elif spec[0] == 'plugin-set':
        if not isinstance(value, str) or not set(value.replace(',', ' ').split()) <= set(spec[1]) | {'all'}:
            raise ValueError('Unsupported animation sides.')
    elif spec[0] == 'plugin-text':
        if not isinstance(value, str) or len(value) > 4096 or any(ord(c) < 32 for c in value):
            raise ValueError('Invalid animation setting.')
    elif spec[0] == 'bool':
        if not isinstance(value, bool):
            raise ValueError('A boolean value is required.')
    elif spec[0] in {'int', 'number'}:
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not spec[1] <= value <= spec[2]:
            raise ValueError('Value is outside the supported range.')
        if spec[0] == 'int' and int(value) != value:
            raise ValueError('A whole number is required.')
    elif spec[0] == 'choice' and value not in spec[1]:
        raise ValueError('Unsupported choice.')
    elif spec[0] == 'text' and (not isinstance(value, str) or not re.fullmatch(r'[a-zA-Z0-9_,:()+-]{0,120}', value)):
        raise ValueError('Unsupported keyboard layout or variant.')
    return value


def lua(value):
    if isinstance(value, dict):
        return '{' + ','.join('['+json.dumps(k)+']='+lua(v) for k, v in value.items()) + '}'
    if isinstance(value, bool):
        return 'true' if value else 'false'
    return json.dumps(value, ensure_ascii=False)


def apply_options(values):
    tree = {}
    for key, value in values.items():
        validate_input(key, value)
        parts = key.replace('tap-to-click', 'tap_to_click').split(':')
        branch = tree
        for part in parts[:-1]:
            branch = branch.setdefault(part, {})
        branch[parts[-1]] = compositor_policy.option_value(key,value)
    if tree:
        result = run(['hyprctl', 'eval', 'hl.config('+lua(tree)+')'])
        if 'error' in result.lower():
            raise RuntimeError(result)


def runtime(values=None, restore=False):
    native = {key.removeprefix(compositor_policy.NATIVE_PREFIX): value for key, value in (values or {}).items() if key.startswith(compositor_policy.NATIVE_PREFIX)}
    glass_profiles = {key: value for key, value in (values or {}).items() if key.startswith(compositor_policy.native_glass.PREFIX)}
    native_windows = {key: value for key, value in (values or {}).items() if key.startswith(compositor_policy.WINDOW_PREFIX)}
    values = {key: value for key, value in (values or {}).items() if not key.startswith((compositor_policy.NATIVE_PREFIX,compositor_policy.WINDOW_PREFIX,compositor_policy.native_glass.PREFIX))}
    STATE.mkdir(parents=True, exist_ok=True)
    with (STATE/'runtime.lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        # The session supervisor also restores files after start-hyprland exits.
        # Its environment has no compositor. Leave per-instance state untouched.
        if restore and not os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'):
            restore_files()
            return
        # One saved option that does not work any more must not take all the others along.
        failures = []
        def attempt(apply, *args):
            try:
                return apply(*args)
            except (ValueError, KeyError, TypeError, RuntimeError, OSError, subprocess.SubprocessError) as error:
                if restore:
                    raise
                failures.append(str(error))
        attempt(compositor_policy.native_glass.apply, sys.modules[__name__], glass_profiles, restore)
        attempt(compositor_policy.apply_native_workspace, sys.modules[__name__], native, restore)
        attempt(compositor_policy.apply_native_windows, sys.modules[__name__], native_windows, restore)
        path = STATE/'runtime.json'
        instance = os.environ.get('HYPRLAND_INSTANCE_SIGNATURE', '')
        record = read_json(path)
        if record.get('instance') != instance:
            record = dict(instance=instance, original={}, applied={})
        if restore:
            compositor_policy.apply_rules(sys.modules[__name__],restore=True)
            live_plugins = input_values(key for key in record['original'] if key.startswith('plugin:'))
            apply_options({key: value for key, value in record['original'].items() if not key.startswith('plugin:') or live_plugins.get(key) is not None})
            path.unlink(missing_ok=True)
            restore_files()
            return
        activate_files()
        import cursor_settings
        attempt(cursor_settings.apply, values or {})
        values = compositor_policy.current_values({k:v for k,v in (values or {}).items() if not k.startswith('qi-cursor:')})
        def report():
            if failures:
                raise ValueError(' '.join(dict.fromkeys(failures)))
        if not values and not record['applied']:
            return report()
        values = {key: value for key, value in values.items() if attempt(lambda: (validate_input(key, value), True))}
        current = input_values(set(values) | set(record['applied']))
        values = {key: value for key, value in values.items() if not key.startswith('plugin:') or current.get(key) is not None}
        for key in list(values):
            if key not in current or current[key] is None:
                failures.append('This setting is unavailable on your compositor: '+key)
                del values[key]
            elif key not in record['original']:
                record['original'][key] = current[key]
        removed = {k: record['original'][k] for k in record['applied'] if k not in values and current.get(k) is not None}
        write_json(path, record)  # Save restoration data before changing anything.
        try:
            desired = dict(removed, **values)
            changes = {key: value for key, value in desired.items() if not compositor_policy.equivalent(key, current.get(key), value)}
            apply_options(changes)
            record['applied'] = values
            write_json(path, record)
        except Exception:
            apply_options({k: current[k] for k in values if k in current})
            raise
        report()


def usage_tick(app, seconds):
    if not isinstance(app, str) or len(app) > 200 or not 0 < seconds <= 120:
        raise ValueError('Invalid usage sample.')
    path = STATE/'usage.json'
    data = read_json(path)
    day = datetime.date.today().isoformat()
    values = data.setdefault(day, {})
    values[app] = round(values.get(app, 0)+seconds, 1)
    for old in sorted(data)[:-30]:
        del data[old]
    write_json(path, data)
    return data


def route_streams(args):
    nodes = {row['id']:row['info']['props'] for row in json.loads(run(['pw-dump']))
             if row['type'].endswith(':Node') and row.get('info')}
    target = args['target']
    direction = 'Sink' if args['output'] else 'Source'
    kind = 'Stream/Output/Audio' if args['output'] else 'Stream/Input/Audio'
    device = nodes.get(target, {})
    if target and (device.get('media.class') not in ('Audio/'+direction, 'Audio/'+direction+'/Virtual')
                   or str(device.get('object.serial')) != str(args['serial'])):
        raise ValueError('Device unavailable')
    for stream in args['streams']:
        props = nodes.get(stream['id'], {})
        if props.get('media.class') != kind or str(props.get('object.serial')) != str(stream['serial']):
            raise ValueError('Stream unavailable')
    for stream in args['streams']:
        run(['pw-metadata', '-n', 'default', '--', str(stream['id']), 'target.object',
             str(device['object.serial']) if target else '-1', 'Spa:Id'])
    return dict(target=target)


def activity_preferences():
    return read_json(PREFERENCES).get('activity', {})


def query(page, args=None):
    if page in {'cloud','cloud-auth'}:
        from cloud import query as cloud_query
        return cloud_query(args)

    if page == "native-glass": return compositor_policy.native_glass.query(sys.modules[__name__])
    if page == "compositor": return compositor_policy.query(sys.modules[__name__])
    handlers = dict(system=system_info, storage=storage_info, network=network_info, input=input_info,
                    apps=applications, login=login_items, privacy=privacy_info, printers=printing.info,
                    users=users_info, datetime=datetime_info, updates=updates_info, audio=audio_info, shortcuts=shortcuts_info,
                    **{'update-check': check_updates},
                    usage=lambda: read_json(STATE/'usage.json'))
    if page == 'audio-advanced':
        return {kind:audio_devices(kind) for kind in ('cards','sinks','sources')}
    if page == 'activity-details':
        from activity import ActivityStore
        sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'tahoedock'))
        from app_catalog import AppCatalog
        if not hasattr(query,'activityCatalog'):query.activityCatalog=AppCatalog()
        catalog=query.activityCatalog;catalog.refresh()
        request=args or {};store=ActivityStore(STATE);prefs=activity_preferences()
        report=store.summary(request,prefs,catalog)
        periods=[report]
        if request.get('includePeriods'):
            periods += [store.summary(dict(request,days=days),prefs,catalog) for days in (1,7,30) if days!=len(report['days'])]
        for period in periods:
            for row in period['apps']:
                identity=catalog.resolve(row['app'])
                row.update(name=identity.get('name',row['app']),icon=identity.get('icon',''))
        if len(periods)>1:report['periodReports']=[period for period in periods if period is not report]
        return report
    if page == 'main':
        return json.loads(run([os.environ.get('QUICKINTOSH_CLI','quickintosh'), 'ipc', 'call', 'rice', 'state']))
    if page == 'permissions':
        return permissions(args['app'])
    if page not in handlers:
        raise ValueError('Unknown settings page.')
    return handlers[page]()


def action(name, args):
    active = read(Path(os.environ.get('RICE_SHELL_STATE_DIR',str(Path(os.environ.get('XDG_STATE_HOME', HOME/'.local/state'))/'nixos-rice')))/'active-shell')
    if name != 'runtime-restore' and active != 'quickintosh':
        raise RuntimeError('Select Quickintosh before applying these settings. Other desktop profiles are unchanged.')
    if name == 'quickintosh-update':
        return system_updates.start(args.get('action'))
    if name == 'quickintosh-update-auto':
        return system_updates.configure(args.get('enabled'))
    if name.startswith('cloud-'):
        from cloud import action as cloud_action
        return cloud_action(name,args)
    if name == 'game-mode':
        enabled = args.get('enabled')
        if not isinstance(enabled, bool):
            raise ValueError('Game Mode must be on or off.')
        cli = os.environ.get('QUICKINTOSH_CLI', 'quickintosh')
        current = json.loads(run([cli, 'ipc', 'call', 'rice', 'state']))
        if bool(current.get('gameMode')) != enabled:
            run([cli, 'ipc', 'call', 'rice', 'gameMode'])
        return json.loads(run([cli, 'ipc', 'call', 'rice', 'state']))
    if name == 'shortcut-save':
        return save_shortcut(args)
    if name == 'window-mode':
        mode=args.get('mode')
        if mode not in ('macos','tiled','canvas','scrolling'):
            raise ValueError('Unknown window mode.')
        directory=HOME/'.local/state/infinite-desktop'
        directory.mkdir(parents=True,exist_ok=True)
        scripts=Path(os.environ.get('QUICKINTOSH_BIN',str(HOME/'.local/share/quickintosh/bin'))).parent/'scripts'
        if not (scripts/'infinite-desktop-toggle.sh').is_file():scripts=HOME/'scripts'
        run([str(scripts/'infinite-desktop-toggle.sh'),mode],timeout=20)
        return {'mode':mode}
    if name == 'keyboard-profile':
        return set_keyboard_profile(args.get('profile'))
    if name == 'compositor-rules':
        return compositor_policy.save_rules(sys.modules[__name__],args.get('rules',[]))
    if name == 'runtime':
        runtime(args.get('values', {}))
        compositor_policy.apply_rules(sys.modules[__name__])
    elif name == 'runtime-restore':
        runtime(restore=True)
    elif name in {'activity-sample','activity-clear','activity-export','activity-privacy'}:
        from activity import ActivityStore
        store=ActivityStore(STATE);prefs=activity_preferences()
        if name=='activity-sample':return store.sample(args,prefs)
        if name=='activity-clear':return store.clear()
        if name=='activity-export':return store.export(args,prefs)
        return store.privacy(prefs)
    elif name == 'usage-tick':
        return usage_tick(args['app'], float(args['seconds']))
    elif name == 'usage-clear':
        (STATE/'usage.json').unlink(missing_ok=True)
    elif name == 'default-app':
        from gi.repository import Gio
        allowed = applications()
        if args['mime'] not in allowed['defaults'] or args['app'] not in {a['id'] for a in allowed['apps']}:
            raise ValueError('Invalid application association.')
        app = Gio.DesktopAppInfo.new(args['app'])
        if not app:
            raise ValueError('Application is no longer installed.')
        types = [args['mime']]
        if args['mime'] == 'x-scheme-handler/http':
            if not any(a['id'] == args['app'] and a['browser'] for a in allowed['apps']):
                raise ValueError('Browser must support HTTP and HTTPS.')
            types.append('x-scheme-handler/https')
        set_defaults(Gio, app, types)
        return dict(mime=args['mime'],app=args['app'])
    elif name == 'audio-route':
        return route_streams(args)
    elif name == 'audio-option':
        kind = args['kind']
        command, field = {'cards':('set-card-profile','profiles'), 'sinks':('set-sink-port','ports'),
                          'sources':('set-source-port','ports')}[kind]
        devices = audio_devices(kind)
        device = next(d for d in devices if d['name'] == args['name'])
        if args['option'] not in device[field]:
            raise ValueError('Device option unavailable')
        run(['pactl', command, device['name'], args['option']])
        return {}
    elif name in {'audio-volume', 'audio-mute', 'audio-default'}:
        audio = audio_info()
        if name == 'audio-default':
            if args['id'] not in {n['id'] for n in audio['outputs']+audio['inputs']}:
                raise ValueError('Unknown audio device.')
            command=['wpctl', 'set-default', str(args['id'])]
        else:
            if args['target'] not in {'input', 'output'}:
                raise ValueError('Unknown audio target.')
            token = '@DEFAULT_AUDIO_SINK@' if args['target'] == 'output' else '@DEFAULT_AUDIO_SOURCE@'
            if name == 'audio-volume':
                value = args['value']
                if isinstance(value, bool) or not isinstance(value, (float, int)) or not 0 <= value <= 1.5:
                    raise ValueError('Volume is outside the supported range.')
                command=['wpctl', 'set-volume', token, str(value)]
            else:
                if not isinstance(args['value'], bool):
                    raise ValueError('Invalid mute state.')
                command=['wpctl', 'set-mute', token, '1' if args['value'] else '0']
        run([os.environ.get('QUICKINTOSH_CLI','quickintosh'),'ipc','call','audioFeedback','manual'],check=False)
        run(command)
    elif name in {'network-up', 'network-down'}:
        if args['uuid'] not in {p['uuid'] for p in network_info()['profiles']}:
            raise ValueError('Unknown network profile.')
        try:
            run(['nmcli', 'connection', 'up' if name.endswith('-up') else 'down', 'uuid', args['uuid']], timeout=45)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError('The network did not respond. Check the connection and try again.') from exc
    elif name == 'login-toggle':
        item = next((i for i in login_items()['items'] if i['id'] == args['id']), None)
        if not item:
            raise ValueError('Unknown login item.')
        target = HOME/'.config/autostart'/item['id']
        remember_file(target)
        source = target if target.exists() else SYSTEM_AUTOSTART/item['id']
        conf = configparser.ConfigParser(interpolation=None, strict=False)
        conf.optionxform = str
        conf.read(source)
        conf['Desktop Entry']['Hidden'] = 'false' if args['enabled'] else 'true'
        conf['Desktop Entry']['X-GNOME-Autostart-enabled'] = 'true' if args['enabled'] else 'false'
        import io
        buffer = io.StringIO()
        conf.write(buffer)
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_symlink():
            target.unlink()
        target.write_text(buffer.getvalue())
    elif name.startswith('printer-') or name == 'scanner-search':
        try:
            return printing.action(name,args,remember_file)
        except (OSError,subprocess.TimeoutExpired) as exc:
            raise RuntimeError('The device did not respond. Check the connection and try again.') from exc
    elif name == 'flatpak-permission':
        permissions(args['app'])
        choices = {'network': ('--share=network', '--unshare=network'),
                   'home': ('--filesystem=home', '--nofilesystem=home'),
                   'downloads': ('--filesystem=xdg-download', '--nofilesystem=xdg-download')}
        if args['permission'] not in choices or not isinstance(args['enabled'], bool):
            raise ValueError('Unsupported permission.')
        override=HOME/'.local/share/flatpak/overrides'/args['app']
        remember_file(override)
        if args['permission']=='home' and args['enabled'] and allow_home_again(override) and permissions(args['app'])['grants']['home']:
            return {}
        flags=[choices[args['permission']][0 if args['enabled'] else 1]]
        if args['permission']=='home' and not args['enabled']:
            flags.append('--nofilesystem=host')
        run(['flatpak', 'override', '--user', *flags, args['app']])
    elif name == 'open-server':
        url = str(args['url'])
        parsed = urlsplit(url)
        if parsed.scheme not in {'sftp', 'smb', 'dav', 'davs', 'ftp'} or not parsed.hostname or parsed.password:
            raise ValueError('Use a server address without an embedded password.')
        subprocess.Popen(['quickintosh-finder', url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    else:
        raise ValueError('Unknown settings action.')
    return {}


def emit(value):
    with OUTPUT:
        print(json.dumps(value, ensure_ascii=True), flush=True)


def worker():
    pool = ThreadPoolExecutor(max_workers=3)
    changes = ThreadPoolExecutor(max_workers=1)
    networks = ThreadPoolExecutor(max_workers=2)  # one that does not answer takes 45 s
    def handle(request):
        try:
            kind = request['kind']
            result = query(request['name'], request.get('args', {})) if kind == 'query' else action(request['name'], request.get('args', {}))
            if kind == 'action' and request['name']=='runtime':write_json(STATE/'runtime-status.json',dict(error=''))
            emit(dict(type='result', token=request.get('token', 0), name=request['name'], kind=kind, data=result))
        except Exception as error:
            if request.get('name')=='runtime':write_json(STATE/'runtime-status.json',dict(error=str(error)))
            emit(dict(type='error', token=request.get('token', 0), name=request.get('name', ''), message=str(error)))
    emit(dict(type='ready', ownerPid=os.getppid()))
    for line in sys.stdin:
        try:
            request = json.loads(line)
            if request.get('kind') not in {'query', 'action'}:
                raise ValueError('Invalid request.')
            (pool if request['kind'] == 'query' else networks if request['name'] in {'network-up', 'network-down'} else changes).submit(handle, request)
        except Exception as error:
            emit(dict(type='error', message=str(error)))
    import cloud
    if cloud._MANAGER is not None:cloud._MANAGER.close()
    pool.shutdown(wait=False, cancel_futures=True)
    changes.shutdown(wait=False, cancel_futures=True)
    networks.shutdown(wait=False, cancel_futures=True)


if __name__ == '__main__':
    if '--restore' in sys.argv:
        runtime(restore=True)
    elif '--worker' in sys.argv:
        worker()
    else:
        print(json.dumps(query(sys.argv[1]), ensure_ascii=True))
