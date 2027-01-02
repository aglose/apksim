#!/usr/bin/env python3
"""Check result delivery and dialog focus in a running host, on the committed testapks/result-fixture/result-fixture.apk
(testapks/result-fixture/build.sh rebuilds it with an Android SDK).

APKSIM="docker run ... IMAGE" OUTDIR=DIR runs it in a container whose /work is DIR (CI's app part, scripts/ci-smoke.sh).
"""
from pathlib import Path
import difflib
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "testapks/result-fixture/result-fixture.apk"


def calls(late=("cover focus true", "cover focus false", "cover focus true", "cover check true")):
    """What the fixture logs."""
    expected = ["resume 0", "focus 0 true"]
    # An opaque activity stops its caller. A dialog and an immediate finish only pause it.
    for page, state in enumerate(("started", "started", "paused", "paused"), start=1):
        expected.extend([f"result {page} {state} data=true", f"resume {page}", f"destroy {page}", f"focus {page} true"])
    expected.extend(["nested 106 true", "destroy 6", "result 5 started data=true",
                     "resume 5", "destroy 5", "focus 5 true",
                     "dialogFocus true", "result 7 started data=true",
                     "resume 7", "destroy 7", "focus 7 true",
                     # Late: its dialog is made on another looper 500 ms after its stop, and apksim hides it there; Cover, which
                     # had the focus, has it back at its check (3 s). An engine that never gives it to the dialog says so in [late].
                     *late,
                     "resume 8",
                     # Two started in one go: the last one is on top, and both answer the one that started them, once it is
                     # started again.
                     "in front 2", "in front 1", "resume 8", "two answered 2 started 1 started",
                     # The same with no history: the last one covers the other, which is gone then.
                     "in front 4", "resume 8", "done"])
    return expected


ENDS = ["ending resumed lower", "ending resumed upper", "ends result 71 0", "ending resumed sub", "ends result 72 0",
        "ending resumed remove", "ends result 73 -1", "ending resumed over", "ends gone"]
# What is heard as an activity from before it was made again is called. The results are what that one has set, as on an API 37 emulator.
TURNED = [
    "-- finish", "Turn made", "Turn made again", "result 1 -1 old",
    "-- task", "Turn made", "Turn made again", "result 2 -1 old",
    "-- affinity", "Turn made", "Turn made again", "result 3 0",
    "-- up", "Turn made", "Turn made again", "Turn up true", "result 4 -1 old", "new intent",
    "-- back", "Turn made", "Turn made again", "result 5 -1 old",
    "-- start", "Turn made", "Turn made again", "Turn result 91 -1", "Turn is the new one", "result 6 7",
    "-- child", "Turn made", "Turn made again", "Turn result 92 0", "Turn is the new one", "result 7 7",
    "-- end", "Turn made", "Turn made again", "result 8 0", "done",
]
# Who hears of a result when a PendingIntent's IntentSender is started for one: nobody, when it starts two activities in one go. As an API 37 emulator has it.
SENT = [
    "one: went [1], heard 5 11", "one of several: went [1], heard 5 11", "two: went [1, 2]", "one, filled in: went [1 filled], heard 5 11",
    "one of several, filled in: went [1 filled], heard 5 11", "two, filled in: went [1, 2 filled]", "two, fixed and filled in: went [1, 2]",
    "two, new task: went [1, 2]", "one of several, once: went [1], refused, heard 5 11", "two, once: went [1, 2], refused",
    "two, cancelled: went [], refused", "two, no result: went [1, 2]", "sent done",
]
# navigateUpTo, by the flags of its intent (hexadecimal) and what else is special; see Client$Ups.
UPS = [
    "-- 0 ", "Parent made", "Leaf up true", "Parent made again", "Parent is back", "result 1 0",
    "-- 24000000 ", "Parent made", "Leaf up true", "Parent result 81 0", "Parent new intent", "Parent is back", "result 2 -1",
    "-- 4000000 ", "Parent made", "Leaf up true", "Parent made again", "Parent is back", "result 3 0",
    "-- 0 top", "TopParent made", "Leaf up true", "TopParent result 81 0", "TopParent result 0 0", "TopParent new intent", "TopParent is back", "result 4 -1",
    "-- 0 absent", "Parent made", "Leaf up false", "Mid result 82 -1 leaf", "Parent result 81 -1 mid", "Parent is back", "result 5 -1",
    "-- 24000000 direct", "Parent made", "Leaf up true", "Parent result 81 -1 leaf", "Parent new intent", "Parent is back", "result 6 -1",
    "-- 0 direct", "Parent made", "Leaf up true", "Parent made again", "Parent is back", "result 7 0",
    "-- 24000000 covered", "Parent made", "Leaf up true", "Parent result 81 0", "Parent new intent", "Parent is back", "result 8 -1",
    "-- 20000000 ", "Parent made", "Leaf up true", "Parent result 81 0", "Parent result 0 0", "Parent new intent", "Parent is back", "result 9 -1",
    "-- 0 task", "TaskParent made", "Leaf up true", "TaskParent result 81 0", "TaskParent new intent", "TaskParent is back", "result 10 -1",
    "-- 24000000 alias", "Parent made", "Leaf up false", "Mid result 82 -1 leaf", "Parent result 81 -1 mid", "Parent is back", "result 11 -1",
    "-- 24000000 named", "Parent made", "Leaf up true", "Parent result 81 0", "Parent new intent", "Parent is back", "result 12 -1",
    "-- 24000000 start", "Parent made", "Parent result 81 0", "Parent new intent", "Parent is back", "result 13 -1",
    "-- 4000000 start", "Parent made", "Parent made again", "Parent is back", "result 14 0", "done",
]

# What is left of each chain of Client$Tasks, as an API 37 emulator has it.
TASKS = ["Plain Plain:1a left", "Plain Solo:1a left 0", "Plain Solo:0r left 1", "Plain Solo Plain:2a left 1", "Plain Solo Plain:0r left 1",
         "Plain Solo/r:1a left", "Plain Plain/d:1a left 0", "Plain Plain/d:0r left 1", "Plain Paper:1a left 0", "Plain Paper Plain:2a left 0",
         "Plain Plain/nm:1a left 0", "Plain Plain/nm:1r left 0", "Plain Plain/nm:0r left 1", "Plain Plain/nm Plain:1r left 0",
         "Plain Plain/n:1a left", "Plain Plain/n:0r left", "Plain None None:2a left 0", "Plain None None:0r left", "Plain None/n None/n:2a left 0",
         "Plain None/n Bare/n:2a left 0 1", "Plain None/n Bare:2a left 0", "Plain None/n Bare:1r left 0", "Plain Other/n Other:2a left 0",
         "Plain Other/n Plain:2a left 0 1", "Plain Other/n Plain/n:2a left 1", "Plain Other/n Plain/n:0r left 1",
         "Plain Other/n Plain/n Other/n:3a left 0 2", "Plain Single Plain:1r left 0", "Plain Single Plain:2a left 0 1",
         "Plain Single/r Plain:1r left 0 2", "Plain Alike:1a left", "Plain Alike Plain:0r left", "Other Plain/r Plain:2a left 0, 0 waiting heard 0",
         "Plain Plain Plain:0f left 1 2", "Plain Plain:1h left 2", "Plain Plain:1i left", "Plain Plain:1g left", "Plain Plain Plain:1g left 2",
         "Plain Plain Plain:1f left 0 2", "Plain Solo Plain/r:2a left 0", "Plain Paper/r:1a left", "Plain Solo/r Other:1r left 0 2",
         "Plain Paper Paper:1a left 0 2", "Solo Plain:0r left 1", "None Bare/n:0r left 1", "Plain Each:1a left 0", "Plain Each:0r left 1",
         "Plain Each Plain:1r left 0", "Plain Each Plain/n:2a left 1", "Plain Plain/nm Plain/n:2a left 0", "Plain Plain/nm Plain/n:0r left 1 2",
         "Plain Solo/r Plain:2a left 0 1", "Plain Solo/r Plain/n:2a left 0 1", "Plain Plain Plain/x:2a left", "Plain Plain/nm Plain/x:2a left 0",
         "Plain Paper Plain/x:2a left 0", "Plain Other Plain/x:2a left", "Other Plain/x Plain/n:2a left 1", "Plain Plain Plain/xr:2a left",
         "Plain Paper Plain/ns Plain:3a left 1", "Plain Paper Plain/s Plain:3a left 0", "Plain Plain Other/ns Plain:3a left 0 1 2",
         "Plain Plain/r Solo/w:2a left", "Plain Plain/r Paper/w:2a left", "Plain Plain Paper/w:2a left 0 1", "Plain Plain:1k left",
         "Plain Plain Plain:1k left 2",
         "Plain Plain/p:1a left", "Plain Other/p:1a left 0", "Plain Other/p:0r left 1", "Plain Solo Plain/p:2a left 1",
         "Plain Solo Plain/p:0r left 1", "Plain Solo Other/p:2a left 0 1", "Plain Paper Plain/p:2a left 1", "Plain None/p:1a left 0",
         "Plain Solo None/p:2a left 0 1", "Plain Alike/p:1a left", "Plain Each/p:1a left 0", "Plain Plain/nm Plain/p:2a left 0",
         "Plain Other/n Plain/p:2a left 1", "Plain Plain/l:1a left", "Plain Other/l:1a left 0", "Plain Other/l:0r left",
         "Plain Solo Plain/l:2a left 1", "Plain Solo Plain/l:0r left 1", "Plain Other/lr:1a left 0, 0 waiting heard 0",
         "Plain Solo Plain/lr:2a left 0", "Plain None/l:1a left 0", "Plain Plain/i Plain:2a left", "Plain Other/i Other:2a left 0",
         "Plain Other/i Plain:2a left 0 1", "Plain Plain/i Other:2a left 0 1", "Plain Solo Plain/i Other:3a left 0 1 2",
         "Plain Solo Plain/i Plain:3a left 1", "Plain None/i None:2a left 0", "Plain Plain/i Solo:2a left 0 1",
         "Plain Solo/i Plain:2a left 1", "Plain Plain/nb Plain:2a left", "Plain Other/nb Other:2a left 0",
         "Plain Other/nb Plain:2a left 0 1", "Plain Plain/nb Other:2a left 0 1", "Plain Solo Plain/nb Other:3a left 0 1 2",
         "Plain Solo Plain/nb Plain:3a left 1", "Plain None/nb None:2a left 0", "Plain Solo/nb Plain:2a left 1",
         "Plain Plain/j Plain:2a left", "Plain Plain/j Plain:0r left", "Plain Other/j Plain:2a left 0 1", "Plain Other/j Other:2a left 0",
         "Plain Other/nj Plain:2a left 0 1", "Plain Plain/nj Plain:2a left", "Plain Plain/j Other/n:2a left 0 1", "Plain Plain/j Solo:2a left 0 1",
         "Plain Solo/j Plain:2a left 1", "Plain Paper/j Plain:2a left 0", "Plain Single/j Plain:2a left 0 1", "Plain Each/j Plain:2a left 0",
         "Plain None/j None:2a left 0", "Plain Solo Plain/j Plain:3a left 1", "Plain Solo Plain/j Other:3a left 0 1 2",
         "Plain Plain/nm Plain/j Plain:3a left 0", "Plain Plain/o:1a left", "Plain Other/o:1a left 0, 0 waiting heard 0",
         "Plain Other/no:1a left 0, 0 waiting heard 0", "Plain Solo/o:1a left", "Plain Single/o:1a left 0, 0 waiting heard 0",
         "Plain Solo Plain/o:2a left 0", "Plain Plain:1t left",
         "Plain Plain:0q left", "Plain Plain:1q left 0", "Plain Solo Plain:2t left 1", "Plain Solo Plain:0q left 1",
         "Plain Plain Plain:2t left", "Plain Plain Plain:0q left",
         "tasks done"]

# navigateUpTo in each way (Client$Ways): what is left, what the call answered, and what was heard, each with its result. Of an API 37 emulator.
WAYS = [
    "Plain Other/r:1uPlain left 2, true", "Plain Other/r:1uPlain/t left 2, true",
    "Plain Other/r:1uPlain/s left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Plain Other/r:1uPlain/ts left 0, true, 0 waiting heard 11, 0 new intent", "Plain Other/r None/r:2uPlain left 3, true",
    "Plain Other/r None/r:2uPlain/t left 3, true", "Plain Other/r None/r:2uPlain/s left 0, true, 0 waiting heard 0, 0 waiting heard 0, 0 new intent",
    "Plain Other/r None/r:2uPlain/ts left 0, true, 0 waiting heard 0, 0 new intent", "Plain Other/r None/r:1uPlain left 2 3, true",
    "Plain Other/r None/r:1uPlain/t left 3, true", "Plain Other/r None/r:1uPlain/s left 2 3, true",
    "Plain Other/r None/r:1uPlain/ts left 0, true, 0 waiting heard 11, 0 new intent",
    "Top Other/r:1uTop left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Top Other/r:1uTop/t left 0, true, 0 waiting heard 11, 0 new intent", "Top Other/r None/r:1uTop left 2 3, true",
    "Top Other/r None/r:1uTop/t left 0, true, 0 waiting heard 11, 0 new intent",
    "Alike Other/r:1uAlike left 0, true, 0 waiting heard 11, 0 new intent",
    "Alike Other/r None/r:1uAlike left 0, true, 0 waiting heard 11, 0 new intent",
    "Each Other/r:1uEach left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Each Other/r None/r:1uEach left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Plain Other/r:1uTop left 0, false, 0 waiting heard 11", "Plain Other/r None/r:1uTop left 0 2, false", "Plain Other/r:0uOther left 1, false",
    "Plain Plain Other/r:2uPlain left 0 3, true", "Plain Plain/r Plain/r:2uPlain/ts left 0 1, true, 1 waiting heard 12, 1 new intent",
    "Plain Other/n None/r:2uPlain left 0 1, false, 1 waiting heard 12", "Plain Solo Plain:2uPlain left 1 3, true",
    "Plain Solo Plain:2uPlain/ts left 0 1, true, 0 new intent", "Plain Solo Plain:2uSolo left 0 1, false",
    "Plain Plain Other/x:2uPlain left 3, true", "Other Plain/r None/r:2uPlain left 0 3, true",
    "Other Plain/r None/r:2uPlain/ts left 0 1, true, 1 waiting heard 12, 1 new intent", "Plain Other/r:1uPlain/n left 2, true",
    "Plain Other/r:1uPlain/nt left 2, true", "Plain Other/r:1uPlain/nm left 2, true", "Plain Other/r None/r:1uPlain/nc left 3, true",
    "Plain Other/r None/r:1uPlain/o left 0 2, true, 0 waiting heard 11, 0 new intent",
    "Paper Other/r:1uPaper left 0, true, 0 waiting heard 11, 0 new intent", "Solo Other/r:1uSolo left 0, true, 0 waiting heard 11, 0 new intent",
    "Plain Other/r:1vPlain left 2, true", "Plain Other/r None/r:2vPlain/ts left 0, true, 0 waiting heard 0, 0 new intent",
    "Plain Other/r:1uPlain/ns left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Plain Other/r:1uPlain/nts left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Top Other/r:1uTop/n left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Alike Other/r:1uAlike/n left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Alike Other/r:1uAlike/s left 0, true, 0 waiting heard 11, 0 new intent",
    "Alike Other/r:1uAlike/t left 0, true, 0 waiting heard 11, 0 new intent",
    "Solo Other/r:1uSolo/n left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent",
    "Each Other/r:1uEach/t left 0, true, 0 waiting heard 11, 0 waiting heard 0, 0 new intent", "Plain Other/r None/r:1uPlain/n left 2 3, true",
    "Plain Other/r None/r:1uPlain/nm left 2 3, true", "Paper Other/r None/r:1uPaper left 0, true, 0 waiting heard 11, 0 new intent",
    "Solo Other/r None/r:1uSolo left 0, true, 0 waiting heard 11, 0 new intent", "Plain Other/r Plain/r:1uPlain left 2 3, true",
    "Plain Other/r Plain/r:1uPlain/t left 3, true", "Plain Other/r Plain/r:1uPlain/s left 0 2, true, 2 new intent",
    "Plain Other/r Plain/r:1uPlain/ts left 0 2, true, 2 new intent", "Top Other/r Top/r:1uTop left 0 2, true, 2 new intent",
    "tasks done",
]


def check(command, cwd, env, expected, limit=45):
    result = subprocess.run(command, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=limit)
    if result.returncode:
        raise SystemExit(result.stdout[-4000:])
    actual = re.findall(r"^I/ResultCheck: (.+)$", result.stdout, re.MULTILINE)
    if actual != expected:
        raise SystemExit("\n".join(difflib.unified_diff(expected, actual, "expected", "actual", lineterm="")))


def peered(launcher, apk, cwd, env):
    """Another app's answer that comes while one of the app's own waits: it is not the first one the activity hears of."""
    peer = ROOT / "testapks/process-fixture/process-fixture.apk"
    process = subprocess.Popen(launcher + ["--no-autofill", "--no-network", "--control", "auto", "--peer", str(peer),
                                           "--activity", "dev.apksim.resultfixture.Client$Peered", apk],
                               cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    killer = threading.Timer(60, process.kill)
    killer.start()
    port, log, heard = None, [], []
    try:
        for line in process.stdout:
            log.append(line)
            if m := re.search(r"\[apksim\] control port (\d+)", line):
                port = m[1]
            elif m := re.match(r"\[apksim\] system: start (\d+) ", line):
                subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, "settle", f"system result {m[1]} -1 -", "settle", "back"],
                               check=True, stdout=subprocess.DEVNULL)
            elif m := re.match(r"I/ResultCheck: peered result (\d+)", line):
                heard.append(int(m[1]))
                if len(heard) == 2:
                    break
    finally:
        if port and process.poll() is None:
            subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, "quit"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        process.stdout.close()
        try:
            process.wait(20)
        except subprocess.TimeoutExpired:
            process.kill()
        killer.cancel()
    if heard != [61, 62]:
        raise SystemExit("".join(log[-40:]) + f"peered: results {heard}, not [61, 62]")


def main():
    env = dict(os.environ, APKSIM_NO_PIN="1", APKSIM_STANDBY="0", APKSIM_LOGCAT="1")
    if os.environ.get("APKSIM"):
        outdir = Path(os.environ["OUTDIR"])
        shutil.copy(FIXTURE, outdir / "result-fixture.apk")
        launcher, apk, cwd = shlex.split(os.environ["APKSIM"]), "result-fixture.apk", None
    else:
        shutil.copy(FIXTURE, ROOT / "work/result-fixture.apk")
        launcher, apk, cwd = ["./apksim", "--headless"], "work/result-fixture.apk", ROOT
    check(launcher + ["--no-autofill", "--no-network", apk], cwd, env, calls())
    # What waits for an activity comes before the intent it is started again with, and with two starts in one go of which
    # nothing takes the second, that one's cancel waits as the other's result does. startActivities opens the last on top.
    # One of no history is gone from under the last of its starts, also when the first ended itself.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Again", apk], cwd, env,
          ["again result 41 -1", "again new intent", "in front 5", "again result 43 started 0", "again result 42 started -1",
           "in front 7", "in front 6", "in front 8", "done"])
    # Every start is of the intent as it was then, whatever the app does with its object after the call: two starts with one
    # object, for a result, from a fragment, from the application's context, startActivities. Then one of no history under two
    # starts, of which the first is see-through and of no history too: both are gone from under the last.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Same", apk], cwd, env,
          ["twin 22 []", "in front 21 [a, b]", "in front 23", "same result 51 -1", "in front 24", "same fragment result 52 -1",
           "in front 25", "in front 26", "in front 27", "done"])
    # finishAffinity ends those below of its affinity, which hear of no result and do not come up, and what one of them had set
    # as its result is not sent. finishActivity ends what was started, without its result. finishAndRemoveTask sends its result, and the root's ends all.
    # Started through an alias, which has its activity's affinity.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.EndsAlias", apk], cwd, env, ENDS)
    # The same calls where a device has the activities in several tasks: each keeps to its own.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Tasks", apk], cwd, env, TASKS, limit=180)  # 24 s on a Mac
    # navigateUpTo ends the caller, whose result is sent, and those between, whose is not. A standard parent is made again, unless the
    # intent has SINGLE_TOP. One that is not below (or was started by another name, an alias's) is not found, and only the caller ends.
    # A start with CLEAR_TOP sends no result of those it ends, either.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Ups", apk], cwd, env, UPS)
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Ways", apk], cwd, env, WAYS, limit=180)  # 20 s on a Mac
    # A call of an activity from before it was made again is one of the activity in its place, and so is a finish() in the onDestroy of that.
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Turned", apk], cwd, env, TURNED)
    check(launcher + ["--no-autofill", "--no-network", "--activity", "dev.apksim.resultfixture.Client$Sent", apk], cwd, env, SENT)
    if not os.environ.get("APKSIM"):  # its control port is not to be reached in a container
        peered(launcher, apk, cwd, env)
    print("Activity results: finish-time data and callback order passed, including dialog focus, nested finish, two starts at once, "
          "a start of a running activity, intents used again after a start, the ways to end several activities, in one task and in several, the way up, what a start with CLEAR_TOP ends, calls of an activity that was made again, and who hears of a PendingIntent's result.")


if __name__ == "__main__":
    main()
