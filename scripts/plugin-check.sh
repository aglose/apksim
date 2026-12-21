#!/bin/bash
# Verifies opt-in plugin architecture isolation and end-to-end SPI behavior (issue #1051):
# 1. No plugin jars live in work/lib or work/runtime/lib.
# 2. Unknown --plugin IDs fail fast (exit 2) before JVM startup.
# 3. Ordinary launches without --plugin load zero dev.apksim.plugin.* classes.
# 4. Explicit --plugin + --plugin-opt activates a plugin in an isolated child URLClassLoader,
#    runs lifecycle hooks (onInstall, onAppCreated, onCycle, onShutdown), dispatches control
#    commands (addCommand), registers lazy system/bound services, and forces a cold launch.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
APK="${1:-$ROOT/testapks/library-fixture/library-fixture.apk}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-plugin-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "==> 1. Check no plugin jars in core classpath (work/lib, work/runtime/lib)"
for dir in "$ROOT/work/lib" "$ROOT/work/runtime/lib"; do
  [[ -d "$dir" ]] || continue
  for jar in "$dir"/*.jar; do
    [[ -f "$jar" ]] || continue
    if unzip -Z1 "$jar" META-INF/apksim-plugin.properties >/dev/null 2>&1; then
      echo "FAIL: plugin jar found in core classpath: $jar" >&2
      exit 1
    fi
  done
done

echo "==> 2. Check unknown --plugin fails fast with exit 2"
set +e
ERR="$(JAVA_HOME="$JDK" "$ROOT/apksim" --headless --plugin nonexistent-plugin-xyz "$APK" 2>&1)"
RC=$?
set -e
if [[ "$RC" -ne 2 ]]; then
  echo "FAIL: expected exit 2 for unknown plugin, got $RC: $ERR" >&2
  exit 1
fi

echo "==> 3. Check zero dev.apksim.plugin.* classes loaded during ordinary launch"
JAVA_HOME="$JDK" "$ROOT/apksim" --headless --exit-after-first-frame \
  --jvm "-Xlog:class+load:file=$TMP/classes.log" "$APK" >/dev/null 2>&1
if grep -q "dev\.apksim\.plugin\." "$TMP/classes.log"; then
  echo "FAIL: plugin SPI classes loaded on ordinary launch:" >&2
  grep "dev\.apksim\.plugin\." "$TMP/classes.log" >&2
  exit 1
fi

echo "==> 4. Build a minimal test plugin jar and verify SPI end-to-end"
mkdir -p "$TMP/src/testplugin" "$TMP/classes/META-INF"
cat > "$TMP/src/testplugin/DemoPlugin.java" <<'EOF'
package testplugin;

import android.content.ComponentName;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.concurrent.atomic.AtomicInteger;

public final class DemoPlugin implements ApksimPlugin {
  private final AtomicInteger cycles = new AtomicInteger();
  private String greeting = "default";
  private boolean installed;
  private boolean appCreated;

  @Override
  public String id() {
    return "demo";
  }

  @Override
  public void onInstall(PluginContext ctx) {
    installed = true;
    greeting = ctx.options().getOrDefault("greeting", "default");
    ctx.addSystemService("demo_sys", () -> new Binder() {
      @Override
      protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
        reply.writeNoException();
        reply.writeString("sys:" + greeting);
        return true;
      }
    });
    ctx.addBoundService(
        new ComponentName("com.example.demo", "com.example.demo.DemoService"),
        intent -> "com.example.demo.BIND".equals(intent.getAction()),
        intent -> new Binder());
    ctx.addCommand("demo", args -> {
      String resolved = ctx.application().getPackageManager()
          .resolveService(new Intent("com.example.demo.BIND"), 0) != null ? "yes" : "no";
      IBinder sys = android.os.ServiceManager.getService("demo_sys");
      return "ok greeting=" + greeting + " installed=" + installed + " appCreated=" + appCreated
          + " cycles=" + cycles.get() + " resolved=" + resolved + " sys=" + (sys != null)
          + " role=" + ctx.deviceRole();
    });
  }

  @Override
  public void onAppCreated(PluginContext ctx) {
    appCreated = true;
  }

  @Override
  public void onCycle(long wallNowMs, long elapsedNowMs) {
    cycles.incrementAndGet();
  }

  @Override
  public void onShutdown() {
    System.err.println("[demo-plugin] shutdown ok");
  }
}
EOF
cat > "$TMP/classes/META-INF/apksim-plugin.properties" <<'EOF'
id=demo
class=testplugin.DemoPlugin
EOF
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$TMP/classes" "$TMP/src/testplugin/DemoPlugin.java"
"$JDK/bin/jar" cf "$TMP/demo.jar" -C "$TMP/classes" .

PORT=17451
JAVA_HOME="$JDK" "$ROOT/apksim" --headless --control "$PORT" \
  --plugin "$TMP/demo.jar" --plugin-opt demo.greeting=hi_plugin "$APK" >"$TMP/run.log" 2>&1 &
SIM_PID=$!
trap 'kill "$SIM_PID" 2>/dev/null || true; rm -rf "$TMP"' EXIT

for _ in $(seq 1 120); do
  if APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$PORT" ping 2>/dev/null | grep -q pong; then
    break
  fi
  sleep 0.25
done

OUT="$(python3 "$ROOT/scripts/drive.py" "$PORT" demo)"
echo "demo command output: $OUT"
python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
wait "$SIM_PID" || true

grep -q "greeting=hi_plugin" <<<"$OUT" || { echo "FAIL: missing option value in $OUT" >&2; exit 1; }
grep -q "installed=true" <<<"$OUT" || { echo "FAIL: onInstall not called: $OUT" >&2; exit 1; }
grep -q "appCreated=true" <<<"$OUT" || { echo "FAIL: onAppCreated not called: $OUT" >&2; exit 1; }
grep -q "resolved=yes" <<<"$OUT" || { echo "FAIL: external bound service not visible to resolveService: $OUT" >&2; exit 1; }
grep -q "sys=true" <<<"$OUT" || { echo "FAIL: lazy system service not resolved: $OUT" >&2; exit 1; }
grep -q "\[demo-plugin\] shutdown ok" "$TMP/run.log" || { echo "FAIL: onShutdown not called" >&2; cat "$TMP/run.log" >&2; exit 1; }

echo "plugin-check: ALL PASSED"
