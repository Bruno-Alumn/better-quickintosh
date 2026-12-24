#!/usr/bin/env python3
"""capture.py: ask Hyprland for a picture of a window that does not exist, as a shell does for a window that has just
closed. Prints "failed" if it is told so, or the error it is disconnected with."""
import os
import socket
import struct
import sys

server = socket.socket(socket.AF_UNIX)
server.settimeout(5)
server.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))
DISPLAY, REGISTRY, SYNC, MANAGER, FRAME, LAST = 1, 2, 3, 4, 5, 6


def send(target, opcode, body=b""):
    server.sendall(struct.pack("=II", target, (8 + len(body)) << 16 | opcode) + body)


def text(value):
    raw = value.encode() + b"\0"
    return struct.pack("=I", len(raw)) + raw.ljust((len(raw) + 3) // 4 * 4, b"\0")


def read(size):
    data = b""
    while len(data) < size:
        more = server.recv(size - len(data))
        if not more:
            sys.exit("disconnected")
        data += more
    return data


def events(until):
    """Everything up to the answer to the sync `until`."""
    while True:
        target, word = struct.unpack("=II", read(8))
        body = read((word >> 16) - 8)
        if target == DISPLAY and word & 0xFFFF == 0:
            size = struct.unpack_from("=I", body, 8)[0]
            sys.exit("disconnected: " + body[12:12 + size - 1].decode())
        if target == until:
            return
        yield target, word & 0xFFFF, body


send(DISPLAY, 1, struct.pack("=I", REGISTRY))
send(DISPLAY, 0, struct.pack("=I", SYNC))
INTERFACE = "hyprland_toplevel_export_manager_v1"
name = None
for target, opcode, body in events(SYNC):
    if target == REGISTRY and opcode == 0:
        number, size = struct.unpack_from("=II", body)
        if body[8:8 + size - 1].decode() == INTERFACE:
            name = number
if name is None:
    sys.exit(f"no {INTERFACE}")
send(REGISTRY, 0, struct.pack("=I", name) + text(INTERFACE) + struct.pack("=II", 2, MANAGER))
send(MANAGER, 0, struct.pack("=IiI", FRAME, 0, 1))  # capture_toplevel: no window has the handle 1
send(FRAME, 1)  # destroy, without waiting for the answer
send(DISPLAY, 0, struct.pack("=I", LAST))
FAILED = 4
print("failed" if any(target == FRAME and opcode == FAILED for target, opcode, _ in events(LAST)) else "no answer")
