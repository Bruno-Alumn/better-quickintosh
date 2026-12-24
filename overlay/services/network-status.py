"""Everything the shell shows about network devices, from one look at NetworkManager.

Prints one JSON object:
  radio     Wi-Fi is switched on
  adapter   there is a Wi-Fi device
  links     physical Ethernet interfaces, connected ones first
  wifi      the Wi-Fi device that matters most, or null
  ethernet  {device, connection} of the active wired connection, or null
  primary   'ethernet', 'wifi' or 'offline': the physical link that carries the default route
"""
import json
import os
import re
import subprocess
from pathlib import Path

FIELDS = ('GENERAL.DEVICE,GENERAL.TYPE,GENERAL.STATE,GENERAL.CONNECTION,GENERAL.CON-UUID,'
          'GENERAL.IP4-CONNECTIVITY,GENERAL.IP6-CONNECTIVITY,GENERAL.HWADDR,WIRED-PROPERTIES.CARRIER,'
          'IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP4.ROUTE,IP6.ADDRESS,IP6.DNS,IP6.ROUTE')
DEFAULT_ROUTE = re.compile(r'dst = (?:0\.0\.0\.0/0|::/0),.*?\bmt = (\d+)')


def blocks(text):
    """One dict of lists per device of `nmcli -t -e no device show`."""
    for block in re.split(r'^GENERAL\.DEVICE:', text, flags=re.M)[1:]:
        name, *lines = block.splitlines()
        fields = {'GENERAL.DEVICE': [name]}
        for line in lines:
            key, _, value = line.partition(':')
            if value and value != '--':
                fields.setdefault(key.split('[')[0], []).append(value)
        yield fields


def metric(fields):
    """Lowest metric of the device's default routes in the main table, or None."""
    found = [DEFAULT_ROUTE.search(route) for key in ('IP4.ROUTE', 'IP6.ROUTE')
             for route in fields.get(key, []) if 'table=' not in route.replace(' ', '')]
    return min((int(m.group(1)) for m in found if m), default=None)


def snapshot(devices, radio, net=Path('/sys/class/net')):
    links, wireless, routes = [], [], []
    ethernet = None
    for fields in blocks(devices):
        def get(key):
            return ', '.join(fields.get(key, []))
        name, kind = get('GENERAL.DEVICE'), get('GENERAL.TYPE')
        if kind not in ('ethernet', 'wifi'):
            continue
        state = int((get('GENERAL.STATE').split() or ['0'])[0])
        connected = state == 100
        busy = 40 <= state <= 90 or state == 110
        connectivity = [get('GENERAL.IP4-CONNECTIVITY')[:1], get('GENERAL.IP6-CONNECTIVITY')[:1]]
        limited = connected and '4' not in connectivity and any(c in ('1', '2', '3') for c in connectivity)
        # "connected (externally)": made by something else, such as a container's veth pair.
        own = connected and 'external' not in get('GENERAL.STATE')
        if own:
            routes.append((metric(fields), kind))
        if kind == 'wifi':
            wireless.append(dict(device=name, connected=connected, failed=state == 120, busy=busy, limited=limited))
            continue
        if own and ethernet is None:
            ethernet = dict(device=name, connection=get('GENERAL.CONNECTION'))
        if not (net / name / 'device').exists():
            continue
        try:
            speed = int((net / name / 'speed').read_text())
        except (OSError, ValueError):
            speed = 0
        links.append(dict(device=name, profile=get('GENERAL.CONNECTION'), uuid=get('GENERAL.CON-UUID'),
                          carrier=get('WIRED-PROPERTIES.CARRIER') == 'on', connected=connected, busy=busy,
                          managed=state >= 30, limited=limited, failed=state == 120,
                          mac=get('GENERAL.HWADDR'), ip=get('IP4.ADDRESS'), ipv6=get('IP6.ADDRESS'),
                          gateway=get('IP4.GATEWAY'),
                          dns=', '.join(filter(None, [get('IP4.DNS'), get('IP6.DNS')])),
                          speed=f'{speed} Mbps' if speed > 0 else ''))
    links.sort(key=lambda d: (not d['connected'], not d['carrier'], d['device']))
    wireless.sort(key=lambda d: (not d['connected'], not d['busy'], not d['failed'], d['device']))
    # A VPN's default route is on neither kind; then name the link below it.
    routed = min(((m, kind) for m, kind in routes if m is not None), default=None)
    kinds = [kind for _, kind in routes]
    primary = routed[1] if routed else next((k for k in ('ethernet', 'wifi') if k in kinds), 'offline')
    return dict(radio=radio.strip() == 'enabled', adapter=bool(wireless), links=links,
                wifi=wireless[0] if wireless else None, ethernet=ethernet, primary=primary)


def main():
    env = dict(os.environ, LC_ALL='C', LANGUAGE='')
    commands = (['nmcli', '-t', '-e', 'no', '-f', FIELDS, 'device', 'show'], ['nmcli', 'radio', 'wifi'])
    texts = []
    try:
        running = [subprocess.Popen(c, env=env, encoding='utf-8', errors='replace', stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                   for c in commands]
    except OSError:  # no NetworkManager here
        running = []
    for process in running:
        try:
            texts.append(process.communicate(timeout=6)[0])
        except subprocess.TimeoutExpired:
            process.kill()
            process.communicate()
            # NetworkManager hangs: say nothing, which keeps what is shown.
            raise SystemExit(1)
    print(json.dumps(snapshot(*(texts or ['', '']))))


if __name__ == '__main__':
    main()
