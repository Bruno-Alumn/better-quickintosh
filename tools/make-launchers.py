#!/usr/bin/env python3
"""Write the two programs that start our shell, made from those of the installed Quickintosh.

    make-launchers.py BUNDLE OVERLAY_TREE OUTDIR

OUTDIR/quickintosh-overlay  the bundle's `quickintosh`, which starts the shell in OVERLAY_TREE and
                            shows no boot picture
OUTDIR/launcher.py          the bundle's launcher, which starts quickintosh-overlay, our Hyprland wrapper
                            (scrolling) and our password dialog, and leaves KDE Connect alone

Both name programs of one Quickintosh, so a copy of them is wrong after its next update: they are made
again by every deploy. Each change must find its place in the original; otherwise nothing is written
and the exit status is 1.
"""
import re
import sys
from pathlib import Path


MALLOC = "narenas:2,background_thread:true,dirty_decay_ms:3000,muzzy_decay_ms:0"


class Moved(Exception):
    """The original is no longer what a change was written for."""


def swap(text, old, new, what, count=1):
    if text.count(old) != count:
        raise Moved(f"{what}: found {text.count(old)} times, not {count}")
    return text.replace(old, new)


def swap_re(text, pattern, new, what, count=1):
    text, n = re.subn(pattern, lambda m: m.expand(new), text, flags=re.M)
    if n != count:
        raise Moved(f"{what}: found {n} times, not {count}")
    return text


def overlay(text, tree):
    if re.search(r"[^A-Za-z0-9_./+-]", tree):
        raise Moved(f"the path of the shell directory has characters a shell would read: {tree}")
    text = swap_re(text, r"^export QUICKINTOSH_BOOT_QS=.*\n", "", "the program of the boot picture")
    # Who comes first still decides between "login" and "restart"; only the picture is left out.
    text = swap_re(text, r"^( *)splash=\(.*BootScreen\.qml.*\)$", r"\1splash=(true)", "the boot picture")
    # The shell has some 60 threads, and jemalloc keeps freed memory apart for four times as many arenas as
    # there are processors, up to ten seconds each. Apps inherit it; those that bring a jemalloc of their own mostly read
    # another variable, and for the rest it only means fewer arenas.
    text = swap_re(text, r"^(exec /\S+/bin/qs -p )", rf'export MALLOC_CONF="${{MALLOC_CONF:-{MALLOC}}}"\n\1', "the start of the shell")
    # Running the shell, and asking about it (`list`, `log`).
    return swap_re(text, r'^( *exec /\S+/bin/qs -p )/nix/store/\S+-quickintosh-source-\S+( "\$@")$',
                   rf"\g<1>{tree}\g<2>", "the shell directory", 2)


def launcher(text):
    text = swap(text, "        command=graphics_command([str(bundle/'runtime/bin/start-hyprland'),'--path',\n"
                      "                                  str(bundle/'runtime/bin/Hyprland'),",
                "        hypr_wrapper=HOME/'.local/lib/libinput-macos/hyprland-macos-scroll'\n"
                "        hypr_bin=str(hypr_wrapper) if os.access(hypr_wrapper,os.X_OK) else str(bundle/'runtime/bin/Hyprland')\n"
                "        command=graphics_command([str(bundle/'runtime/bin/start-hyprland'),'--path',\n"
                "                                  hypr_bin,", "the start of Hyprland")
    # TailClip and LocalSend do its work here.
    text = swap(text, "        if data.get('platform') and Path(host+'kdeconnect-cli').is_file():\n",
                "        if False:  # Better Quickintosh: no KDE Connect\n", "KDE Connect")
    text = swap(text, "        agent=bundle/'runtime/libexec/polkit-gnome-authentication-agent-1'\n"
                      "        if agent.is_file():subprocess.Popen([str(agent)],env=env,start_new_session=True)\n",
                "        agent=HOME/'.local/bin/macos-polkit-agent'\n"
                "        agent_env={k:v for k,v in env.items() if k not in ('LD_LIBRARY_PATH','LD_PRELOAD')}\n"
                "        if not os.access(agent,os.X_OK):\n"
                "            agent,agent_env=bundle/'runtime/libexec/polkit-gnome-authentication-agent-1',env\n"
                "        if agent.is_file():subprocess.Popen([str(agent)],env=agent_env,start_new_session=True)\n",
                "the password dialog")
    text = swap(text, "    target=bundle/'runtime/bin'/name\n",
                "    target=bundle/'runtime/bin'/name\n"
                "    if name=='quickintosh' and os.access(ROOT/'bin/quickintosh-overlay',os.X_OK):\n"
                "        target=ROOT/'bin/quickintosh-overlay'\n", "the program behind a command")
    compile(text, "launcher.py", "exec")
    return text


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    bundle, tree, out = Path(argv[0]), argv[1], Path(argv[2])
    try:
        made = {"quickintosh-overlay": overlay((bundle / "runtime/bin/quickintosh").read_text(encoding="utf-8"), tree),
                "launcher.py": launcher((bundle / "arch/launcher.py").read_text(encoding="utf-8"))}
    except (Moved, OSError, SyntaxError) as error:
        print(f"make-launchers: {error}", file=sys.stderr)
        return 1
    for name, text in made.items():
        (out / name).write_text(text, encoding="utf-8")
        (out / name).chmod(0o755)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
