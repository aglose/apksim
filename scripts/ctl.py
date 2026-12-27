#!/usr/bin/env python3
"""Drives running apksim instances without knowing their ports, like `xcrun simctl`.

  ctl.py list                      running instances with a control port: PID, port, APK, device, owner
  ctl.py CMD [ARG...]              one command to the only running instance (e.g. ctl.py appearance dark)
  ctl.py @SEL CMD [ARG...]         to the instance whose PID, port or APK name contains SEL
  ctl.py @SEL claim                get a write lease (claim --force to take over)
  ctl.py @SEL --lease ID CMD       use that lease (claim release to give it up)
  ctl.py @SEL CMD ARG ';' CMD ...  several commands, separated by ';' ('wait MS' sleeps between them)

App data, like simctl's listapps / get_app_container / erase (no instance needed):
  ctl.py apps                      packages with data, and their data folders (default, instance-N)
  ctl.py container PKG             a package's data folder(s)
  ctl.py erase PKG                 deletes data for one exact package from 'apps' (refused while in use), with what
                                   each slot keeps of the device beside it (SLOT.device: /sdcard, Settings values)

Instances need --control PORT or --control auto. Commands are those of the control channel
(see docs/internals/control-commands.md).
"""
import fcntl, glob, os, re, shutil, socket, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))


def installed_state():
    """An installed release's state folder, as the launcher chooses it: ~/Library/Application Support/apksim on a Mac,
    $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere."""
    if sys.platform == "darwin":
        return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "apksim")
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"), "apksim")


# The launcher's state folder: work/ in a source checkout, the install's state folder for an installed release, or $APKSIM_HOME.
STATE = os.environ.get("APKSIM_HOME") or (
    installed_state() if os.path.exists(os.path.join(ROOT, "work", "release")) else os.path.join(ROOT, "work"))


def instances():
    found = []
    for f in glob.glob(os.path.join(STATE, "tmp", "*", "control.port")):
        pid = int(os.path.basename(os.path.dirname(f)))
        try:
            os.kill(pid, 0)
        except OSError:
            continue
        port = int(open(f).read().strip())
        info = os.path.join(os.path.dirname(f), "launch.info")
        owner = ""
        if os.path.exists(info):
            # Written by the instance: one from a standby has no APK on its command line.
            kv = dict(l.split("=", 1) for l in open(info).read().splitlines() if "=" in l)
            owner = kv.get("owner", "")
            apk, device = os.path.basename(kv.get("apk", "?")), kv.get("device", "phone")
        else:
            cmd = subprocess.run(["ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True).stdout.split()
            apk = os.path.basename(cmd[-1]) if cmd else "?"
            device = next((a.split("=", 1)[1] for a in cmd if a.startswith("-Dapksim.device=")), "phone")
        found.append((pid, port, apk, device, owner))
    return sorted(found)


DATA = os.path.join(STATE, "cache", "data")


def in_use(slot):
    """Each running instance holds a lock on its data folder (Storage.dataDir)."""
    try:
        with open(os.path.join(slot, ".lock"), "a") as f:
            fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.lockf(f, fcntl.LOCK_UN)
        return False
    except OSError:
        return True


def slot_names(pkg_dir):
    """A package's data slots; SLOT.device beside each is that slot's /sdcard and settings (SlotDevice), not a slot."""
    return sorted(s for s in os.listdir(pkg_dir) if not s.endswith(".device"))


def is_erase_target(pkg):
    """Match ApkCache.manifestPackage and check the stored spelling even on a case-insensitive volume."""
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+", pkg):
        return False
    if os.path.islink(os.path.dirname(DATA)) or os.path.islink(DATA):
        return False
    try:
        with os.scandir(DATA) as entries:
            return any(e.name == pkg and e.is_dir(follow_symlinks=False) for e in entries)
    except OSError:
        return False


def data_command(argv):
    if argv[0] == "apps":
        for pkg in sorted(os.listdir(DATA)) if os.path.isdir(DATA) else []:
            slots = slot_names(os.path.join(DATA, pkg))
            print(f"{pkg:48} {', '.join(slots)}")
        return 0
    if len(argv) < 2 or (argv[0] == "erase" and len(argv) != 2):
        print(f"usage: ctl.py {argv[0]} PKG", file=sys.stderr)
        return 2
    if argv[0] == "erase" and not is_erase_target(argv[1]):
        print("erase requires an exact package name from 'ctl.py apps' and refuses symbolic links", file=sys.stderr)
        return 1
    pkg_dir = os.path.join(DATA, argv[1])
    if not os.path.isdir(pkg_dir):
        print(f"no data for {argv[1]}", file=sys.stderr)
        return 1
    slots = [os.path.join(pkg_dir, s) for s in slot_names(pkg_dir)]
    if argv[0] == "container":
        print("\n".join(slots))
        return 0
    # Check every slot before in_use can create even the first .lock.
    if any(os.path.islink(s) or os.path.islink(os.path.join(s, ".lock")) for s in slots):
        print("refusing to erase through a linked slot or lock", file=sys.stderr)
        return 1
    busy = [s for s in slots if in_use(s)]
    if busy:
        print(f"in use by a running instance: {', '.join(busy)}; quit it first", file=sys.stderr)
        return 1
    shutil.rmtree(pkg_dir)
    print(f"erased {pkg_dir}")
    return 0


# Keys that type something, or (Shift, Alt) tell what the next one types: the instance's log hides the same (CommandLog.java).
TYPING_KEYS = set("""SPACE COMMA PERIOD GRAVE MINUS EQUALS LEFT_BRACKET RIGHT_BRACKET BACKSLASH SEMICOLON APOSTROPHE SLASH AT PLUS
    STAR POUND SHIFT_LEFT SHIFT_RIGHT ALT_LEFT ALT_RIGHT SYM EXPLORER ENVELOPE""".split())


def types(name):
    """Whether `key NAME` types: a letter, a digit, a symbol (by its name, or by itself, which is no key's name)."""
    if len(name) == 1:  # before upper(), which makes two letters of some
        return True
    name = name.upper()
    return name in TYPING_KEYS or name.startswith("NUMPAD_") and name != "NUMPAD_ENTER"


def shown_command(cmd):
    """Redacts command payloads (typed text, autofill values, secrets) the way the instance's log does (CommandLog.java)."""
    stripped = cmd.lstrip()
    parts = stripped.split()
    if not parts:
        return cmd
    verb = parts[0]
    if verb == "checked" and len(parts) > 1:
        return "checked " + shown_command(stripped[len(verb) + 1:])
    if verb == "type":
        text = stripped[5:] if stripped.startswith("type ") else ""
        return f"type ({len(text)} characters)"
    if verb in ("type64", "replace64"):
        return f"{verb} ({len(parts[1]) if len(parts) > 1 else 0} Base64 characters)"
    if verb == "key" and len(parts) > 1 and types(parts[1]) and not {"ctrl", "meta"} & set(parts[2:]):
        return f"key ({([n for n in parts[2:] if n.isdigit()] or ['1'])[-1]} characters)"
    if verb == "autofill" and len(parts) > 2 and parts[1] == "fill":
        return f"autofill fill ({len(stripped.split(None, 2)[2])} characters)"
    if verb == "notifications" and len(parts) > 2 and parts[1] == "reply":
        # The notification forgotten: what stands in its place is the text (CommandLog.replyText).
        if len(parts) == 3 or not re.fullmatch(r"last|\+?\d+|b64:.*|.*\|.*", parts[2]):
            return f"notifications reply ({len(stripped.split(None, 2)[2])} characters)"
        return f"notifications reply {parts[2]} ({len(stripped.split(None, 3)[3])} characters)"
    if verb == "devpush" and len(parts) > 1:
        rest = stripped.split(None, 2)[2] if len(parts) > 2 else ""
        return f"devpush {parts[1]} ({len(rest)} characters)"
    if verb == "plugin" and len(parts) > 2:
        return f"plugin {parts[1]} ({len(stripped.split(None, 2)[2])} characters)"
    if verb == "system" and len(parts) > 3 and parts[1] == "bound":
        return f"system bound {parts[2]} (endpoint hidden)"
    if verb == "system" and len(parts) > 2 and parts[1] in ("deliver", "result", "bind", "broadcast"):
        return f"{' '.join(parts[:-1])} ({len(parts[-1])} characters)"
    if verb == "clipboard" and len(parts) > 2 and parts[1] == "set":
        return f"clipboard set ({len(stripped.split(None, 2)[2])} characters)"
    if verb == "auth" and len(parts) > 1:
        return f"auth ({len(stripped.split(None, 1)[1])} characters)"
    return cmd


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    if argv[0] in ("apps", "container", "erase"):
        return data_command(argv)
    live = instances()
    if argv[0] == "list":
        for pid, port, apk, device, owner in live:
            print(f"{pid:>7}  port {port:<6} {device:<9} {apk}" + (f"  [{owner}]" if owner else ""))
        return 0
    sel = None
    if argv[0].startswith("@"):
        sel, argv = argv[0][1:], argv[1:]
    match = [i for i in live if sel is None or sel in (str(i[0]), str(i[1])) or sel in i[2]]
    if len(match) != 1:
        print(f"{len(match)} instances match; use ctl.py list and @PID", file=sys.stderr)
        return 2
    port = match[0][1]
    lease = argv[:1] == ["--lease"]
    if lease:
        if len(argv) < 3 or len(argv[1].split()) != 1 or not argv[1].isascii() or not argv[1].isprintable():
            print("usage: ctl.py [@SEL] --lease ID CMD", file=sys.stderr)
            return 2
        lease_id, argv = argv[1], argv[2:]
    cmds = [c.strip() for c in " ".join(argv).split(";") if c.strip()]
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.settimeout(60)
    f = s.makefile("rw")
    if lease:
        f.write("claim use " + lease_id + "\n")
        f.flush()
        reply = f.readline().strip()
        if reply != "ok":
            print(reply or "control connection closed", file=sys.stderr)
            return 1
    for cmd in cmds:
        words = cmd.removeprefix("checked ").split()
        if words[:1] == ["wait"] and words[1:] and words[1].isdigit():  # not `wait until`, an instance command
            time.sleep(int(words[1]) / 1000)
            continue
        # Allow the full 60 s condition wait plus time for the reply.
        s.settimeout(65 if words[:2] == ["wait", "until"] else 60)
        f.write(cmd + "\n")
        f.flush()
        reply = f.readline().strip()
        print(reply if len(cmds) == 1 else f"{shown_command(cmd)} -> {reply}")
        if reply.removeprefix("failed ").startswith("error:") and ("write lease" in reply or words[:1] == ["claim"]):
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
