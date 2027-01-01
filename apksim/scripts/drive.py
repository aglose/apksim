#!/usr/bin/env python3
"""Drives a running instance over its --control port. Usage: drive.py PORT 'cmd' ['cmd' ...] ; 'wait MS' sleeps.
APKSIM_CONTROL_TOKEN_FILE names the token file of an instance started with --control-token-file."""
import os, re, socket, sys, time
port = int(sys.argv[1])
tries = max(1, int(os.environ.get("APKSIM_DRIVE_TRIES", "400")))
for i in range(tries):
    try:
        s = socket.create_connection(("127.0.0.1", port), timeout=1); break
    except OSError:
        if i + 1 < tries:
            time.sleep(0.05)
else:
    sys.exit(f"drive.py: nothing is listening on 127.0.0.1:{port} (is the instance running?)")
f = s.makefile("rw")
s.settimeout(30)
token_file = os.environ.get("APKSIM_CONTROL_TOKEN_FILE")  # an instance started with --control-token-file
if token_file:
    f.write("auth " + open(token_file).read().strip() + "\n"); f.flush()
    if f.readline().strip() != "ok":
        sys.exit("drive.py: the instance refused the token in " + token_file)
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


for cmd in sys.argv[2:]:
    words = cmd.removeprefix("checked ").split()
    if words[:1] == ["wait"] and words[1:] and words[1].isdigit():  # not `wait until`, an instance command
        time.sleep(int(words[1]) / 1000); continue
    # Allow the full 60 s condition wait plus time for the reply.
    s.settimeout(65 if words[:2] == ["wait", "until"] else 30)
    f.write(cmd + "\n"); f.flush()
    print(shown_command(cmd), "->", f.readline().strip())
