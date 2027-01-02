#!/usr/bin/env python3
"""Runtime permission requests of a framework Fragment and of an activity are noticed and answered, once each.

A framework android.app.Fragment's requestPermissions (flutter_webrtc and older SDKs ask from one with no view) goes to
the system without Activity.requestPermissions, where apksim looked for requests: `permission` said "waiting: none" and
the app waited for ever. On a running test app (scripts/ci-smoke.sh starts one) this opens apksim://permissions
(PermissionsActivity) and checks what `permission` says is waiting and what each asker hears: a denied and an allowed
request, two at once (one after the other, in order), and requests a `recreate`, a `process-death` and a `restart`
interrupt: the first two reach the new instance, the last are gone; and one a `permission reset` or a `permission policy` meets is
asked again.
A permission allowed once is not asked for again. It ends on the app's start screen, permissions reset.

Usage: permission-request-check.py PORT
"""
import re, socket, sys, time

sock = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=60)
f = sock.makefile("rw")
failed = 0


def say(cmd):
    f.write(cmd + "\n")
    f.flush()
    return f.readline().strip()


def until(what, read, want):
    """[read] says [want] within ten seconds: a request is taken up, and an answer shown, by the app's next frames."""
    global failed
    end = time.monotonic() + 10
    while (got := read()) != want and time.monotonic() < end:
        time.sleep(0.1)
    failed += got != want
    print(("ok   " if got == want else "FAIL ") + what + ("" if got == want else f": wanted {want!r}, got {got!r}"))


def waiting(what, want):
    until(what, lambda: re.sub(r"^waiting: (.*?); granted: .*", r"\1", say("permission")), want)


def heard(what, who, want):
    until(what, lambda: next(iter(re.findall(rf'text="{who}: ([^"]*)"', say("nodes"))), None), want)


def ask(button):
    end = time.monotonic() + 10
    while not (answer := say("tap-text " + button)).startswith("tapped") and time.monotonic() < end:
        time.sleep(0.1)  # not found: the screen just opened is not laid out yet
    if not answer.startswith("tapped"):
        sys.exit(f"tap-text {button}: {answer}")


say("permission reset")
if (answer := say("open apksim://permissions")).startswith("error"):
    sys.exit(answer)
ask("Ask from fragment")
waiting("a fragment's request is noticed", "CAMERA")
say("permission deny")
heard("the fragment hears it was denied", "fragment", "CAMERA denied (request 7, instance 1)")
waiting("and it was asked once", "none")

# Each answer waited for differs from the one on screen: tap-text only queues the click, so an old answer would pass
# before it, and its request would come after the next `permission reset` and be taken for a later one.
say("permission grant CAMERA")
ask("Ask from fragment")
heard("a permission the app has is answered at once", "fragment", "CAMERA granted (request 7, instance 1)")
waiting("with nothing asked", "none")

say("permission reset")
ask("Ask from both")
waiting("of two requests, the first", "CAMERA")
say("permission deny")
heard("the fragment hears it was denied again", "fragment", "CAMERA denied (request 7, instance 1)")
waiting("then the activity's", "RECORD_AUDIO")
say("permission allow")
heard("the activity hears it was allowed", "activity", "RECORD_AUDIO granted (request 8, instance 1)")
waiting("and none is left", "none")

for command, instance in ("recreate", 2), ("process-death", 3):
    say("permission reset")
    ask("Ask from both")
    waiting(f"asked before {command}", "CAMERA")
    say(command)
    waiting(f"still waiting after {command}", "CAMERA")
    say("permission allow")
    heard(f"the new fragment hears after {command}", "fragment", f"CAMERA granted (request 7, instance {instance})")
    waiting("then the activity's", "RECORD_AUDIO")
    say("permission allow")
    heard(f"the new activity hears after {command}", "activity", f"RECORD_AUDIO granted (request 8, instance {instance})")

# Allowed by an answer, not by command as above: the app has it from then on.
say("recreate")
heard("a new fragment has heard nothing", "fragment", "nothing yet")
ask("Ask from fragment")
heard("a permission allowed when asked for is kept", "fragment", "CAMERA granted (request 7, instance 4)")
waiting("so nothing is asked", "none")

say("permission reset")
ask("Ask from both")
waiting("asked before a reset", "CAMERA")
say("permission reset")
waiting("a reset asks the one waiting again", "CAMERA")
say("permission allow")
waiting("then the one behind it", "RECORD_AUDIO")
say("permission deny")
heard("the activity hears it was denied", "activity", "RECORD_AUDIO denied (request 8, instance 4)")
waiting("and no more", "none")

say("permission reset")
ask("Ask from both")
waiting("asked before the policy changes", "CAMERA")
until("`permission policy grant` is how requests are answered now", lambda: say("permission policy grant"), "grant")
heard("the one waiting too, and the activity's after it", "activity", "RECORD_AUDIO granted (request 8, instance 4)")
waiting("so nothing is asked any more", "none")
until("a policy nobody knows is an error, and changes nothing", lambda: (say("permission policy never")[:5], say("permission policy")), ("usage", "grant"))
say("permission policy ask")

say("permission reset")
ask("Ask from both")
waiting("asked before restart", "CAMERA")
say("restart")
waiting("nothing waits after restart", "none")
say("permission reset")
print("permission requests: " + (f"{failed} failed" if failed else "all as on a device"))
sys.exit(1 if failed else 0)
