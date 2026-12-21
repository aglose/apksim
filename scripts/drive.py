#!/usr/bin/env python3
"""Drives a running instance over its --control port. Usage: drive.py PORT 'cmd' ['cmd' ...] ; 'wait MS' sleeps.
APKSIM_CONTROL_TOKEN_FILE names the token file of an instance started with --control-token-file."""
import os, socket, sys, time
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
def shown_command(cmd):
    """Redacts command payloads (typed text, autofill values, secrets) the way Host.java logs them."""
    stripped = cmd.lstrip()
    parts = stripped.split()
    if not parts:
        return cmd
    verb = parts[0]
    if verb == "type":
        text = stripped[5:] if stripped.startswith("type ") else ""
        return f"type ({len(text)} characters)"
    if verb == "type64":
        return f"type64 ({len(parts[1]) if len(parts) > 1 else 0} Base64 characters)"
    if verb == "autofill" and len(parts) > 2 and parts[1] == "fill":
        return f"autofill fill ({len(stripped.split(None, 2)[2])} characters)"
    if verb == "devpush" and len(parts) > 1:
        rest = stripped.split(None, 2)[2] if len(parts) > 2 else ""
        return f"devpush {parts[1]} ({len(rest)} characters)"
    if verb == "system" and len(parts) > 2 and parts[1] in ("deliver", "result", "bind", "broadcast"):
        return f"{' '.join(parts[:-1])} ({len(parts[-1])} characters)"
    if verb == "clipboard" and len(parts) > 2 and parts[1] == "set":
        return f"clipboard set ({len(stripped.split(None, 2)[2])} characters)"
    if verb == "auth" and len(parts) > 1:
        return f"auth ({len(stripped.split(None, 1)[1])} characters)"
    return cmd


for cmd in sys.argv[2:]:
    if cmd.startswith("wait ") and cmd.split()[1].isdigit():  # not `wait until`, an instance command
        time.sleep(int(cmd.split()[1]) / 1000); continue
    # Allow the full 60 s condition wait plus time for the reply.
    s.settimeout(65 if cmd.split()[:2] == ["wait", "until"] else 30)
    f.write(cmd + "\n"); f.flush()
    print(shown_command(cmd), "->", f.readline().strip())
