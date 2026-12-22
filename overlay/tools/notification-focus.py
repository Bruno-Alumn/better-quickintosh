"""Focus, restore, and raise a notification sender window cleanly in Hyprland."""
import json, re, subprocess, sys
from pathlib import Path

SPECIALS = {'special', 'public', 'left', 'right'}


def query(kind):
    return json.loads(subprocess.check_output(['hyprctl', kind, '-j'], text=True, timeout=4))


def dispatch(expression):
    subprocess.run(
        ['hyprctl', 'eval', 'hl.dispatch(' + expression + ')'],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        timeout=5,
    )


def toggle(name):
    if name in SPECIALS:
        subprocess.run(
            ['bash', str(Path(__file__).with_name('notification-special-toggle.sh')), name],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=6,
        )
    else:
        dispatch('hl.dsp.workspace.toggle_special(' + json.dumps(name) + ')')


def normalize_address(address):
    if not isinstance(address, str):
        raise ValueError('Invalid window address')
    raw = address[2:] if address.lower().startswith('0x') else address
    if not re.fullmatch(r'[0-9a-fA-F]+', raw):
        raise ValueError('Invalid window address')
    return '0x' + raw.lower()


def focus_window(address):
    address = normalize_address(address)
    clients = query('clients')
    client = next((c for c in clients if normalize_address(c.get('address', '')) == address), None)
    if client is None:
        raise ValueError('The notification sender window has closed')

    # Finder's normal restore path also understands legacy hidden workspaces.
    helpers = Path(__file__).resolve().parent.parent / 'tahoedock'
    if (helpers / 'finder_windows.py').exists():
        sys.path.insert(0, str(helpers))
        from finder_windows import restore_window
        if restore_window(client):
            client = next(c for c in query('clients') if normalize_address(c.get('address', '')) == address)

    monitors = query('monitors')
    focused = next((m for m in monitors if m.get('focused')), monitors[0] if monitors else {})
    active_ws = int((focused.get('activeWorkspace') or {}).get('id') or 1)
    workspace = client.get('workspace') or {}
    name = workspace.get('name', '')
    wid = int(workspace.get('id') or 0)

    if name == 'special:desktop_reveal':
        subprocess.run(
            ['hyprctl', 'eval', f'if MACOS_REVEAL and MACOS_REVEAL.is_active() then MACOS_REVEAL.exit({json.dumps(address)}) end'],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=4,
        )
        return

    # Only minimized/hidden windows are brought back to the active workspace.
    # Every special workspace has a negative id, so `wid < 0` would also pull
    # windows out of scratchpads (special:public/left/right).
    if name.startswith('special:minimized') or name.startswith('special:hidden_') or (wid < 0 and not name.startswith('special:')):
        def has_hidden_tag(c):
            return any(t in ('quickintosh-hidden', 'quickintosh-hidden*') for t in (c.get('tags') or []))
        if has_hidden_tag(client):
            cls = client.get('class') or client.get('initialClass') or ''
            if cls:
                for other in clients:
                    oaddr = normalize_address(other.get('address', '')) if other.get('address') else ''
                    if oaddr and oaddr != address and (other.get('class') or other.get('initialClass') or '') == cls and has_hidden_tag(other):
                        ows = int((other.get('workspace') or {}).get('id') or 0)
                        if ows < 0:
                            dispatch(f'hl.dsp.window.move({{workspace={active_ws},window={json.dumps("address:" + oaddr)},follow=false}})')
                        dispatch(f'hl.dsp.window.tag({{tag="-quickintosh-hidden",window={json.dumps("address:" + oaddr)}}})')
        dispatch(f'hl.dsp.window.tag({{tag="-quickintosh-hidden",window={json.dumps("address:" + address)}}})')
        dispatch(f'hl.dsp.window.move({{workspace={active_ws},window={json.dumps("address:" + address)},follow=false}})')
        wid = active_ws
    elif name.startswith('special:'):
        if not any((m.get('specialWorkspace') or {}).get('name') == name for m in monitors):
            toggle(name.split(':', 1)[1])
    else:
        outgoing = (focused.get('specialWorkspace') or {}).get('name', '')
        if outgoing.startswith('special:'):
            toggle(outgoing.split(':', 1)[1])
        if wid > 0 and active_ws != wid:
            dispatch(f'hl.dsp.focus({{workspace={wid}}})')

    dispatch('hl.dsp.focus({window=' + json.dumps('address:' + address) + '})')
    dispatch('hl.dsp.window.alter_zorder({mode="top",window=' + json.dumps('address:' + address) + '})')


if __name__ == '__main__':
    try:
        if len(sys.argv) != 2:
            raise ValueError('Expected a window address')
        focus_window(sys.argv[1])
    except (ValueError, OSError, subprocess.SubprocessError, StopIteration) as error:
        print('Notification navigation: ' + str(error), file=sys.stderr)
        sys.exit(1)
