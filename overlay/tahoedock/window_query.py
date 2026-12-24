"""The Dock's window list, asked for inside its worker instead of with new processes.

The list used to be read by starting four processes for every window event and every ten seconds.
The worker already runs and knows how to add the minimized windows, so it only has to talk to
Hyprland's request socket, as Hyprland's own client does.
"""
import json
import os
import socket
import threading
from pathlib import Path

import finder_windows
import window_state

CLIENT_FIELDS = ('address', 'pid', 'class', 'initialClass', 'title', 'initialTitle', 'workspace', 'size', 'floating', 'pinned', 'tags', 'focusHistoryID')
ACTIVE_FIELDS = ('address', 'pid', 'class', 'initialClass', 'title', 'initialTitle', 'fullscreen', 'monitor')
_hyprctl = finder_windows.command


def socket_path():
    runtime, instance = os.environ.get('XDG_RUNTIME_DIR'), os.environ.get('HYPRLAND_INSTANCE_SIGNATURE')
    if not runtime or not instance:
        raise OSError('No Hyprland session in the environment')
    return str(Path(runtime) / 'hypr' / instance / '.socket.sock')


def request(text, timeout=2):
    """One request to Hyprland; it answers and closes the connection."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(timeout)
        connection.connect(socket_path())
        connection.sendall(text.encode())
        reply = bytearray()
        while chunk := connection.recv(65536):
            reply += chunk
    return reply.decode(errors='replace')


def command(*args):
    """finder_windows.command without a process for the plain queries, with hyprctl as the fallback."""
    if len(args) == 2 and args[1] == '-j' and args[0] in ('clients', 'activewindow'):
        try:
            reply = request('j/' + args[0])
            json.loads(reply)
            return reply
        except (OSError, ValueError):
            pass
    return _hyprctl(*args)


def pick(source, fields):
    return {field: source[field] for field in fields if field in source}


def snapshot():
    finder_windows.command = command
    clients = [pick(client, CLIENT_FIELDS) for client in window_state.client_inventory()]
    return {'clients': clients, 'active': pick(json.loads(command('activewindow', '-j')), ACTIVE_FIELDS)}


class WindowFeed:
    """Answers refresh requests on its own thread, so a slow file operation never holds up the Dock.

    Requests that arrive during a query are answered by one more query. An answer that says
    nothing new is not sent, unless the request asks for it.
    """

    def __init__(self, emit, query=snapshot):
        self.emit, self.query = emit, query
        self.wanted = threading.Event()
        self.last = None
        threading.Thread(target=self.run, daemon=True).start()

    def refresh(self, full=False):
        if full:
            self.last = None
        self.wanted.set()

    def run(self):
        while True:
            self.wanted.wait()
            self.wanted.clear()
            self.step()

    def step(self):
        try:
            found = self.query()
        except Exception:
            # The Dock asks hyprctl itself then, as it does while there is no worker.
            self.last = None
            self.emit('windows', failed=True)
            return
        if found != self.last:
            self.last = found
            self.emit('windows', **found)
