"""Rank applications outside the GUI thread, only while a consumer is visible."""
import json
import os
import re
import socket
import time

TICKS = os.sysconf("SC_CLK_TCK")
PAGE_KB = os.sysconf("SC_PAGE_SIZE") // 1024
EXCLUDE = re.compile(r"ps|awk|bash|sh|sleep|grep|cut|nproc|readlink|basename|cat|sort|head|find|dirname|mktemp|"
                     # The desktop itself: not something to quit.
                     r"Hyprland|quickshell")

# A process that is no app is worth a line only when it keeps a CPU this busy, in percent.
BACKGROUND = 10


def windows():
    """The app of each process with a window, by process id."""
    path = "{}/hypr/{}/.socket.sock".format(os.environ.get("XDG_RUNTIME_DIR", ""),
                                            os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", ""))
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(1)
            s.connect(path)
            s.sendall(b"j/clients")
            reply = b"".join(iter(lambda: s.recv(65536), b""))
        return {str(c["pid"]): c["class"] for c in json.loads(reply) if c.get("class")}
    except (OSError, ValueError, KeyError, TypeError):
        return {}


def owner(pid, parents, apps):
    """The app a process works for: its own window's, else that of the nearest parent with one."""
    seen = set()
    while pid in parents and pid not in seen:
        if pid in apps:
            return apps[pid]
        seen.add(pid)
        pid = parents[pid]
    return None


def snapshot(proc="/proc", apps=None):
    """Name, CPU time, memory and whether it belongs to an app, of each process."""
    rows = {}
    parents = {}
    for pid in os.listdir(proc):
        if not pid.isdigit():
            continue
        path = f"{proc}/{pid}"
        try:
            with open(path + "/stat", errors="replace") as f:
                comm, _, rest = f.read().rpartition(") ")
            fields = rest.split()
            # A PID may already have been reused between samples.
            key = (path, fields[19])
            parents[pid] = fields[1]
            ticks = int(fields[11]) + int(fields[12])
            rss = int(fields[21]) * PAGE_KB
            if rss <= 0:
                continue
            name = comm.partition("(")[2]
            try:
                name = os.path.basename(os.readlink(path + "/exe"))
            except OSError:
                pass
            name = name.removeprefix(".").removesuffix("-wrapped").removesuffix(".wrapped")
            rows[key] = (name, ticks, rss)
        except (OSError, ValueError, IndexError):
            continue
    result = {}
    for key, (name, ticks, rss) in rows.items():
        app = owner(os.path.basename(key[0]), parents, apps or {})
        if app or name and not EXCLUDE.fullmatch(name):
            result[key] = (app or name, ticks, rss, bool(app))
    return result


def memory(path):
    for filename, keys in (("smaps_rollup", ("Pss:", "SwapPss:")), ("status", ("VmRSS:", "VmSwap:"))):
        try:
            with open(path + "/" + filename, errors="replace") as f:
                values = {line.split()[0]: int(line.split()[1]) for line in f if line.startswith(keys)}
            return tuple(values.get(k, 0) for k in keys)
        except (OSError, ValueError, IndexError):
            continue
    return 0, 0


def rank(before, current, elapsed, cache=None):
    groups = {}
    for key, (name, ticks, rss, app) in current.items():
        group = groups.setdefault((name, app), [0, 0, []])
        old = before.get(key)
        if old and (old[0], old[3]) == (name, app):
            group[0] += max(0, ticks - old[1])
        group[1] += rss
        group[2].append((key, rss))
    best = []
    # Significant energy means CPU time: an idle application is not listed.
    share = {group: values[0] * 100 / (TICKS * elapsed) for group, values in groups.items()}
    busy = sorted((group for group in groups if share[group] > (.3 if group[1] else BACKGROUND)),
                  key=lambda group: (-share[group], -groups[group][1]))
    for group in busy[:3]:
        name, app = group
        cpu, paths = share[group], groups[group][2]
        pss = swap = 0
        for key, resident in paths:
            # Reading smaps_rollup walks page tables under the process mmap lock.
            # Bound its cadence even while the three-second CPU feed is visible.
            cached = cache.get(key) if cache is not None else None
            now = time.monotonic()
            if cached and now - cached[0] < 30 and abs(resident-cached[1]) < max(8192, resident*.05):
                used, swapped = cached[2]
            else:
                used, swapped = memory(key[0])
                if cache is not None:
                    cache[key] = now, resident, (used, swapped)
            pss += used
            swap += swapped
        best.append(dict(name=name, app=app, cpu=cpu, rssMb=pss/1024, swap=swap/1024))
    return best


def main():
    os.nice(10)
    cache = {}
    previous = snapshot(apps=windows())
    start = time.monotonic()
    time.sleep(.6)
    while True:
        current = snapshot(apps=windows())
        now = time.monotonic()
        for stale in cache.keys() - current.keys():
            del cache[stale]
        print(json.dumps(rank(previous, current, now-start, cache)), flush=True)
        previous, start = current, now
        time.sleep(max(.1, 3 - (time.monotonic()-now)))


if __name__ == "__main__":
    main()
