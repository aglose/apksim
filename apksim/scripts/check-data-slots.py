#!/usr/bin/env python3
"""Check slot prediction and allocation on the built jar with another process holding the first slots."""
import fcntl
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROBE = """
package dev.apksim;
import java.io.IOException;
import java.nio.file.Path;

class SlotCheck {
  public static void main(String[] args) throws Exception {
    Path root = Path.of(args[0], "cache");
    String pkg = "dev.apksim.localefixture";
    Path expected = args[1].isEmpty() ? null : root.resolve("data").resolve(pkg).resolve(args[1]);
    Path peek = Storage.peekDataDir(root, pkg);
    Path taken;
    try {
      taken = Storage.dataDir(root, pkg);
    } catch (IOException e) {
      if (expected != null || !e.getMessage().contains(args[2])) throw e;
      taken = null;
    }
    if (!java.util.Objects.equals(peek, expected) || !java.util.Objects.equals(taken, expected))
      throw new AssertionError("expected " + expected + ", predicted " + peek + ", took " + taken);
  }
}
"""


def check(tmp):
    jdk = subprocess.check_output(["bash", "-c", 'ROOT=$PWD; source scripts/jdk.sh; echo "$JDK"'],
                                  cwd=ROOT, text=True).strip()
    cp = f"{ROOT}/work/apksim.jar:{ROOT}/work/runtime/lib/*"
    src = tmp / "SlotCheck.java"
    src.write_text(PROBE)
    subprocess.run([f"{jdk}/bin/javac", "-cp", cp, "-d", tmp, src], check=True)

    def slot(expected, name=None, kept=None, error="not one of this launch"):
        opts = [] if name is None else [f"-Dapksim.dataSlots={name}"]
        if kept is not None:
            opts.append(f"-Dapksim.restart=slot={kept}")
        subprocess.run([f"{jdk}/bin/java", "-cp", f"{tmp}:{cp}", *opts, "dev.apksim.SlotCheck",
                        tmp, expected, error], check=True, timeout=20)

    data = tmp / "cache/data/dev.apksim.localefixture"
    slot("default")
    slot("serve-0", "serve")
    slot("instance2-0", "instance2")
    slot("default-0", "default")
    slot("default", kept="default")
    slot("instance-1", kept="instance-1")
    slot("serve-0", "serve", "serve-0")
    slot("beam-2", "beam", "beam-2")
    slot("", "Instance", error="bad --data-slots")

    # FileChannel.tryLock needs a lock held by another process. With instance-0 busy, the old launcher
    # and runtime accepted --fresh and emptied both halves of an ordinary instance-1.
    (data / "instance-0").mkdir()
    (data / "instance-1.device").mkdir()
    markers = [data / folder / "sentinel" for folder in ("instance-1", "instance-1.device")]
    for marker in markers:
        marker.write_bytes(b"saved")
    with (data / "instance-0/.lock").open("w") as named:
        fcntl.lockf(named, fcntl.LOCK_EX | fcntl.LOCK_NB)
        env = dict(os.environ, HOME=str(tmp), APKSIM_HOME=str(tmp), APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1",
                   APKSIM_DEVICE_PROFILE="", APKSIM_APK_AOT="0")
        p = subprocess.run([ROOT / "apksim", "--headless", "--no-network", "--no-autofill",
                            "--data-slots", "instance", "--fresh", ROOT / "testapks/locale-fixture/locale-fixture.apk"],
                           env=env, capture_output=True, text=True, timeout=30)
        changed = [str(m) for m in markers if not m.is_file() or m.read_bytes() != b"saved"]
        if changed:
            raise SystemExit(f"--data-slots instance --fresh changed {changed}")
        if p.returncode != 2 or "reserved" not in p.stderr:
            raise SystemExit(f"expected the launcher to refuse instance, got {p.returncode} {p.stderr}")
        slot("", "instance", error="reserved")
        slot("", "instance", "instance-1", "reserved")
    with (data / "default/.lock").open("w") as ordinary, (data / "serve-0/.lock").open("w") as served:
        for lock in (ordinary, served):
            fcntl.lockf(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        slot("instance-1")
        slot("serve-1", "serve")
        slot("", "instance", error="reserved")
    slot("", kept="instance-0")
    slot("", kept="instance-01")
    slot("", "serve", "serve-0.device")
    slot("", "serve", "instance-1")
    slot("", kept="serve-0")


with tempfile.TemporaryDirectory() as folder:
    check(Path(folder))
print("data slots: ok")
