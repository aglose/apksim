#!/bin/bash
# Rebuilds fixture.dex from src/ with R8 (release mode), as a minified app's code is built, and fixture-d8-debug.dex
# with D8 (debug): see src/fixture/Checks.java and scripts/check-translator.sh. The .dex files are committed so the
# check needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 11 -nowarn -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
javac --release 11 -nowarn -d "$OUT/multiclasses" $(find "$HERE/src-multi" -name "*.java") "$HERE/src/android/os/SystemClock.java"
java -cp "$HERE/../../work/lib/*" "$HERE/RetargetSuper.java" "$OUT/classes"
java -cp "$HERE/../../work/lib/*" "$HERE/RetargetSuper.java" "$OUT/multiclasses"
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
# The multi-DEX fixture: the superclass and its interface in classes2.dex, the class calling through them in classes.dex.
# So are React Native's renamed clock and its caller (scripts/TimerClockCacheCheck.java uses them too); fixture.Gone,
# another clock it calls, is in neither.
(cd "$OUT/multiclasses" && jar cf "$OUT/lib.jar" fixture/MultiLib*.class fixture/MultiClock.class android \
  && jar cf "$OUT/multi.jar" fixture/MultiImpl*.class fixture/MultiTimers.class com)
mkdir -p "$OUT/m1" "$OUT/m2"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --classpath "$OUT/lib.jar" --output "$OUT/m1" "$OUT/multi.jar"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/m2" "$OUT/lib.jar"
cp "$OUT/m1/classes.dex" "$HERE/multidex/classes.dex"
cp "$OUT/m2/classes.dex" "$HERE/multidex/classes2.dex"
mkdir -p "$OUT/dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --pg-conf "$HERE/rules.pro" --output "$OUT/dex" "$OUT/in.jar"
cp "$OUT/dex/classes.dex" "$HERE/fixture.dex"
# The same code through D8 in debug mode, as a debug app or test APK dexes its libraries: paths share one return inside
# a try range (the shape of AndroidX's LocationManagerCompat), which R8 and D8's release mode duplicate.
mkdir -p "$OUT/d8"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/d8" "$OUT/in.jar"
cp "$OUT/d8/classes.dex" "$HERE/fixture-d8-debug.dex"
echo "wrote fixture.dex (R8) and fixture-d8-debug.dex (D8 debug), build-tools $(basename "$BT")"

mkdir -p "$OUT/stack-trace/classes" "$OUT/stack-trace/dex"
javac --release 11 -d "$OUT/stack-trace/classes" "$HERE/stack-trace/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/stack-trace/dex" "$OUT/stack-trace/classes"/fixture/*.class
cp "$OUT/stack-trace/dex/classes.dex" "$HERE/stack-trace.dex"

# One straight-line block, with invoke/move-result pairs across the chunk boundaries. Generate the
# repetition here so the source stays small. Each increment must see the previous write.
mkdir -p "$OUT/long"
{
  echo 'package fixture; public class Checks {'
  echo '  static int inc(int n) { return n + 1; }'
  echo '  static void update(int[] a) {'
  for ((i=0; i<6000; i++)); do echo '    a[0] = inc(a[0]);'; done
  echo '  }'
  echo '  public static String run() { int[] a = {0}; update(a); return a[0] == 6000 ? "" : "wrong sum: " + a[0]; }'
  echo '}'
} > "$OUT/Checks.java"
javac --release 8 -nowarn -g:none -d "$OUT/long" "$OUT/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/long" "$OUT/long/fixture/Checks.class"
cp "$OUT/long/classes.dex" "$HERE/long-block.dex"

# Calls with 40 arguments: 3 DEX code units each, over 200 bytes of JVM code in a chunk of a split method, so chunks of
# the usual size are over the JVM's limit too. In a static initializer, and in two overloads, whose chunks must not
# share names (issue 1047): their array is in different registers, so either one's code fails for the other.
mkdir -p "$OUT/wide"
{
  # Constants up to 5 are one byte for javac, which has the 64 KB limit too. Each counts by its position.
  sum="p0"; params="int p0"; args="0"; want=0
  for ((i=1; i<40; i++)); do sum+=" + $i * p$i"; params+=", int p$i"; args+=", $((i % 6))"; want=$((want + i * (i % 6))); done
  want=$((want * 1000))
  calls() { for ((i=0; i<1000; i++)); do echo "    add(a, $args);"; done; }
  echo 'package fixture; public class Checks {'
  echo "  static final int WANT = $want;"
  echo '  static final int[] INIT;'
  echo '  static { int[] a = {0};'; calls; echo '    INIT = a; }'
  echo "  static void add(int[] a, $params) { a[0] += $sum; }"
  echo '  static void fill(int[] a) {'; calls; echo '  }'
  echo '  static void fill(int more, int[] a) {'; calls; echo '    a[0] += more; }'
  echo '  static String check(String what, int got, int want) { return got == want ? "" : what + ": " + got + ", not " + want + "\n"; }'
  echo '  public static String run() {'
  echo '    int[] one = {0}, two = {0}; fill(one); fill(7, two);'
  echo '    return check("static initializer", INIT[0], WANT) + check("fill(int[])", one[0], WANT) + check("fill(int, int[])", two[0], WANT + 7);'
  echo '  }'
  echo '}'
} > "$OUT/wide/Checks.java"
javac --release 8 -nowarn -g:none -d "$OUT/wide" "$OUT/wide/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/wide" "$OUT/wide/fixture/Checks.class"
cp "$OUT/wide/classes.dex" "$HERE/wide-calls.dex"

# Oversized methods with synchronized blocks (issue 1094): a lock is held by one JVM method, and a chunk is one, so
# neither a chunk border inside a synchronized block nor a block larger than a chunk may lose it. Every call in here
# checks who holds the locks a and b. Passing on the method's own parameters keeps the DEX code small, and two array
# stores make its JVM code larger than javac's, which has the same limit. A class per shape, so each fails by itself; built with D8 (debug) and with R8.
mkdir -p "$OUT/monitors/src/fixture" "$OUT/monitors/classes" "$OUT/monitors/d8" "$OUT/monitors/r8"
(
  cd "$OUT/monitors/src/fixture"
  sum="p0"; params="Object a, Object b, int[] n, int p0"; pass="a, b, n, p0"; args="0"; want=0
  for ((i=1; i<10; i++)); do
    sum+=" + $i * p$i"; params+=", int p$i"; pass+=", p$i"; args+=", $((i % 6))"; want=$((want + i * (i % 6)))
  done
  calls() { for ((k=0; k<$1; k++)); do echo "    n[0] = n[1] = Checks.$2($pass);"; done; } # COUNT HELD: none, a, b or both.
  {
    echo 'package fixture; public class Checks {'
    echo "  static final int EACH = $want;"
    echo '  static final java.util.concurrent.atomic.AtomicInteger wrong = new java.util.concurrent.atomic.AtomicInteger();'
    for held in "none false false" "a true false" "both true true"; do
      read -r name a b <<< "$held"
      echo "  static int $name($params) { check(a, $a); check(b, $b); return n[0] + $sum; }"
    done
    echo '  private static void check(Object lock, boolean held) { if (lock != null && Thread.holdsLock(lock) != held) wrong.incrementAndGet(); }'
    cat <<'JAVA'
  static void fail(boolean now) { if (now) throw new IllegalStateException("thrown inside"); }
  static int line() { return new Throwable().getStackTrace()[1].getLineNumber(); }
  /** Another thread can take the lock: nothing holds it once too often. */
  static boolean released(Object lock) throws Exception {
    if (Thread.holdsLock(lock)) return false;
    Thread t = new Thread(() -> { synchronized (lock) { lock.notifyAll(); } });
    t.setDaemon(true);
    t.start();
    t.join(5000);
    return !t.isAlive();
  }
  static String calls(String what, int[] n, int want) { return n[0] == want * EACH ? "" : what + ": " + n[0] / (double) EACH + " calls, not " + want + "\n"; }
  interface Body { void run() throws Exception; }
  /** Four threads at once: the unguarded sum is exact only if the locks exclude them. */
  static void contend(int times, Body body) throws Exception {
    Throwable[] failure = {null};
    Thread[] ts = new Thread[4];
    for (int t = 0; t < ts.length; t++) {
      ts[t] = new Thread(() -> { try { for (int i = 0; i < times; i++) body.run(); } catch (Throwable e) { failure[0] = e; } });
      ts[t].start();
    }
    for (Thread t : ts) t.join();
    if (failure[0] != null) throw new Exception("in a contending thread", failure[0]);
  }
  interface Case { String run() throws Exception; }
  private static String check(String name, Case c) {
    String failures;
    wrong.set(0);
    try {
      failures = c.run();
    } catch (Throwable e) {
      failures = e + (e.getCause() != null ? ", from " + e.getCause() : "") + "\n";
    }
    if (wrong.get() > 0) failures += wrong.get() + " calls with a lock wrongly held or not held\n";
    return failures.isEmpty() ? "" : name + ": " + failures;
  }
  public static String run() {
    return check("many blocks", () -> Many.check()) + check("a block larger than a chunk", () -> Long.check())
        + check("nested blocks", () -> Nested.check()) + check("exceptions inside", () -> Throws.check())
        + check("a null lock", () -> Null.check()) + check("synchronized methods", () -> Methods.check());
  }
}
JAVA
  } > Checks.java
  {
    echo 'package fixture; class Many {'
    echo '  static void many(int times, '"$params"') { for (int i = 0; i < times; i++) {'
    for ((r=0; r<40; r++)); do
      echo '    synchronized (a) {'; calls 30 a; echo "    if (n[0] < 0) { n[0] = $r; continue; }"; calls 10 a; echo '    }'
      calls 5 none
    done
    cat <<'JAVA'
  } }
JAVA
    cat <<JAVA
  static void many(Object lock, int[] n, int times) { many(times, lock, null, n, $args); }
JAVA
    cat <<'JAVA'
  static String check() throws Exception {
    Object lock = new Object();
    int[] n = {0, 0};
    many(lock, n, 3);
    String failures = Checks.calls("alone", n, 3 * 40 * 45);
    if (!Checks.released(lock)) failures += "still locked\n";
    return failures;
  }
}
JAVA
  } > Many.java
  {
    echo 'package fixture; class Long {'
    echo "  static void fill($params) { synchronized (a) {"; calls 1800 a; echo '  } }'
    echo "  static void fill(Object lock, int[] n) { fill(lock, null, n, $args); }"
    cat <<'JAVA'
  static String check() throws Exception {
    Object lock = new Object();
    int[] n = {0, 0};
    fill(lock, n);
    String failures = Checks.calls("alone", n, 1800);
    n[0] = 0;
    Checks.contend(50, () -> fill(lock, n));
    failures += Checks.calls("four threads", n, 360000);
    if (!Checks.released(lock)) failures += "still locked\n";
    return failures;
  }
}
JAVA
  } > Long.java
  {
    echo 'package fixture; class Nested {'
    echo "  static void fill($params) throws Exception { synchronized (a) {"
    calls 300 a; echo '    synchronized (b) {'; calls 450 both
    echo '    synchronized (a) {'; calls 200 both; echo '    a.wait(1);'; calls 100 both; echo '    }'
    calls 200 both; echo '    }'; calls 350 a; echo '    }'; calls 200 none; echo '  }'
    echo "  static void fill(Object outer, Object inner, int[] n) throws Exception { fill(outer, inner, n, $args); }"
    cat <<'JAVA'
  static String check() throws Exception {
    Object outer = new Object(), inner = new Object();
    int[] n = {0, 0};
    fill(outer, inner, n);
    return Checks.calls("alone", n, 1800) + (Checks.released(outer) && Checks.released(inner) ? "" : "still locked\n");
  }
}
JAVA
  } > Nested.java
  {
    echo 'package fixture; class Throws {'
    echo "  static void out(boolean fail, $params) { synchronized (a) {"
    calls 900 a; echo '    Checks.fail(fail);'; calls 900 a; echo '  } }'
    echo "  static void caught(boolean fail, $params) { synchronized (a) {"; calls 200 a
    echo '    try { synchronized (b) {'; calls 700 both; echo '    Checks.fail(fail);'; calls 500 both; echo '    } }'
    echo '    catch (IllegalStateException e) {'; calls 200 a; echo '    }'
    calls 200 a; echo '  } }'
    echo "  static void out(Object lock, int[] n, boolean fail) { out(fail, lock, null, n, $args); }"
    echo "  static void caught(Object outer, Object lock, int[] n, boolean fail) { caught(fail, outer, lock, n, $args); }"
    cat <<'JAVA'
  static String check() throws Exception {
    Object outer = new Object(), lock = new Object();
    String failures = "";
    int[] n = {0, 0};
    try {
      out(lock, n, true);
      failures += "nothing thrown\n";
    } catch (IllegalStateException e) {
      if (!"thrown inside".equals(e.getMessage())) failures += e + "\n";
    }
    failures += Checks.calls("thrown out", n, 900);
    n[0] = 0;
    out(lock, n, false);
    failures += Checks.calls("not thrown", n, 1800);
    n[0] = 0;
    caught(outer, lock, n, true);
    failures += Checks.calls("caught", n, 1300);
    n[0] = 0;
    caught(outer, lock, n, false);
    failures += Checks.calls("nothing to catch", n, 1600);
    return failures + (Checks.released(outer) && Checks.released(lock) ? "" : "still locked\n");
  }
}
JAVA
  } > Throws.java
  {
    echo 'package fixture; class Null {'
    echo "  static String fill($params) { int line = 0; try { synchronized (a) {"; calls 900 a
    echo '    line = Checks.line();' # Translated only with -Dapksim.debugInfo=true (check-translator.sh's second run).
    echo '    synchronized (b) {'; calls 1 both; echo '    } } }'
    echo '    catch (NullPointerException e) {'; calls 900 none
    echo '    int at = e.getStackTrace()[0].getLineNumber();'
    echo '    if (line <= 0) return Boolean.getBoolean("apksim.debugInfo") ? "no line numbers\n" : "";'
    echo '    return at == line + 1 ? "" : "thrown at line " + at + ", not " + (line + 1) + "\n"; }'
    echo '    return "nothing thrown\n"; }'
    echo "  static String fill(Object lock, int[] n) { return fill(lock, null, n, $args); }"
    cat <<'JAVA'
  static String check() throws Exception {
    Object lock = new Object();
    int[] n = {0, 0};
    return fill(lock, n) + Checks.calls("caught", n, 1800) + (Checks.released(lock) ? "" : "still locked\n");
  }
}
JAVA
  } > Null.java
  {
    echo 'package fixture; class Methods {'
    echo "  static synchronized long total(int stop, $params) {"
    for ((r=1; r<=10; r++)); do calls 180 a; echo "    if (stop == $r) return n[0] * 10000000000L;"; done
    echo '    return -1; }'
    echo "  synchronized String text(int stop, $params) {"
    for ((r=1; r<=10; r++)); do calls 180 a; echo "    if (stop == $r) return \"stopped at $r\";"; done
    echo '    return null; }'
    echo "  static long total(int[] n, int stop) { return total(stop, Methods.class, null, n, $args); }"
    echo "  String text(int[] n, int stop) { return text(stop, this, null, n, $args); }"
    cat <<'JAVA'
  static String check() throws Exception {
    String failures = "";
    int[] n = {0, 0};
    long got = total(n, 7);
    if (got != 1260L * Checks.EACH * 10000000000L) failures += "static method returned " + got + "\n";
    if (total(n, 11) != -1) failures += "static method did not reach its end\n";
    failures += Checks.calls("static method", n, 3060);
    Methods m = new Methods();
    n[0] = 0;
    if (!"stopped at 4".equals(m.text(n, 4))) failures += "wrong text\n";
    if (m.text(n, 11) != null) failures += "method did not reach its end\n";
    failures += Checks.calls("method", n, 2520);
    n[0] = 0;
    Checks.contend(20, () -> m.text(n, 5));
    failures += Checks.calls("four threads", n, 72000);
    return failures + (Checks.released(m) && Checks.released(Methods.class) ? "" : "still locked\n");
  }
}
JAVA
  } > Methods.java
)
javac --release 11 -nowarn -g:source,lines -d "$OUT/monitors/classes" "$OUT"/monitors/src/fixture/*.java
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/monitors/d8" "$OUT"/monitors/classes/fixture/*.class
cp "$OUT/monitors/d8/classes.dex" "$HERE/monitors-d8-debug.dex"
(cd "$OUT/monitors/classes" && jar cf "$OUT/monitors/in.jar" .)
{ cat "$HERE/rules.pro"; echo '-keepattributes SourceFile,LineNumberTable'; } > "$OUT/monitors/rules.pro"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --pg-conf "$OUT/monitors/rules.pro" --output "$OUT/monitors/r8" "$OUT/monitors/in.jar"
cp "$OUT/monitors/r8/classes.dex" "$HERE/monitors-r8.dex"
# Enum field names no longer match the names in the constructor: D8 debug (with ASM-rewritten names for the enum's
# own <init>) and a genuine R8 release build where R8 renames fields, omits sput-object for unreferenced constants,
# and spills registers past v15 across 24 constants.
mkdir -p "$OUT/enumx/classes" "$OUT/enumx/dex" "$OUT/enumx/r8-classes" "$OUT/enumx/release"
javac --release 8 -nowarn -d "$OUT/enumx/classes" "$HERE/enum-name/Checks.java"
java -cp "$HERE/../../work/lib/*" "$HERE/enum-name/Names.java" "$OUT/enumx/classes/fixture/Checks"\$Mode.class
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/enumx/dex" "$OUT/enumx/classes"/fixture/*.class
cp "$OUT/enumx/dex/classes.dex" "$HERE/enum-name.dex"
javac --release 8 -nowarn -d "$OUT/enumx/r8-classes" "$HERE/enum-name/r8/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --pg-conf "$HERE/enum-name/rules.pro" --output "$OUT/enumx/release" "$OUT/enumx/r8-classes"/fixture/*.class
cp "$OUT/enumx/release/classes.dex" "$HERE/enum-name-r8.dex"

# Byte Buddy advice methods that write their parameters (advice/fixture/Checks.java), dexed by D8 as a debug test APK's
# libraries are (MockK's agent, Mockito's inline maker). With local variables (-g), as a library jar has them: D8 then
# keeps a write to a parameter that is not read again. Reuse.java is dexed with --release, as a minified or release test
# APK's libraries are: D8 then reuses a dead parameter's register. The last D8 merges the two, their code unchanged.
mkdir -p "$OUT/advice/classes" "$OUT/advice/debug" "$OUT/advice/release" "$OUT/advice/dex"
javac --release 11 -nowarn -g -d "$OUT/advice/classes" $(find "$HERE/advice" -name "*.java")
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --classpath "$OUT/advice/classes" --output "$OUT/advice/debug" \
  $(find "$OUT/advice/classes" -name "*.class" -not -name "Reuse*")
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --classpath "$OUT/advice/classes" --output "$OUT/advice/release" $(find "$OUT/advice/classes" -name "Reuse*.class")
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/advice/dex" "$OUT/advice/debug/classes.dex" "$OUT/advice/release/classes.dex"
cp "$OUT/advice/dex/classes.dex" "$HERE/advice.dex"

# Empty constructors removed while their invoke-direct remains.
mkdir -p "$OUT/elided/classes" "$OUT/elided/dex"
javac --release 8 -nowarn -d "$OUT/elided/classes" "$HERE/elided-init/Checks.java"
java -cp "$HERE/../../work/lib/*" "$HERE/elided-init/Strip.java" "$OUT/elided/classes/fixture/Checks"\${Base,Leaf,Child,Args,Worker}.class
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/elided/dex" "$OUT/elided/classes"/fixture/*.class
cp "$OUT/elided/dex/classes.dex" "$HERE/elided-init.dex"

# Nested public/protected types and @interfaces whose DEX class_def lacks ACC_PUBLIC while dalvik.annotation.InnerClass keeps it.
mkdir -p "$OUT/innerpub/classes" "$OUT/innerpub/dex"
javac --release 11 -nowarn -d "$OUT/innerpub/classes" "$HERE/inner-public/Outer.java" "$HERE/inner-public/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/innerpub/dex" $(find "$OUT/innerpub/classes" -name "*.class")
java "$HERE/inner-public/StripPublic.java" "$OUT/innerpub/dex/classes.dex" \
  'Lfixture/other/Outer$InnerAnnot;' 'Lfixture/other/Outer$PublicNested;' 'Lfixture/other/Outer$ProtectedNested;'
cp "$OUT/innerpub/dex/classes.dex" "$HERE/inner-public.dex"

# Single-block self-loop: spin(int) has one DEX basic block ending in goto 0, so liveness must not skip block 0.
mkdir -p "$OUT/selfloop/classes" "$OUT/selfloop/dex"
javac --release 11 -nowarn -g:none -d "$OUT/selfloop/classes" "$HERE/self-loop/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/selfloop/dex" "$OUT/selfloop/classes"/fixture/*.class
cp "$OUT/selfloop/dex/classes.dex" "$HERE/self-loop.dex"

# Large fill-array-data (4000 vs 4001 ints, crossing the 4000-element chunk boundary) where the array register is
# overwritten from a static field and dead after fill-array-data. Direct store elision must not drop the store when
# multiple chunks load the register, or chunk 2 writes into the caller's original p0 array.
mkdir -p "$OUT/fillarray/classes" "$OUT/fillarray/dex"
{
  echo 'package fixture;'
  echo 'import java.util.Arrays;'
  echo 'public final class Checks {'
  echo '  static int[] target4000;'
  echo '  static int[] target4001;'
  for n in 4000 4001; do
    echo "  static void fill$n(int[] p0) {"
    printf '    target%d = new int[] {' "$n"
    for ((i=1; i<=n; i++)); do
      if ((i > 1)); then printf ','; fi
      if ((i % 20 == 1)); then printf '\n      '; fi
      printf '%d' "$i"
    done
    echo ' };'
    echo '  }'
  done
  cat <<'JAVA'
  private static String verify(String name, int[] input, int[] target, int n) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < n; i++) {
      if (input[i] != -1) {
        out.append(name).append(": input[").append(i).append("] corrupted to ").append(input[i]).append('\n');
        break;
      }
    }
    for (int i = 0; i < n; i++) {
      if (target[i] != i + 1) {
        out.append(name).append(": target[").append(i).append("] expected ").append(i + 1)
            .append(", got ").append(target[i]).append('\n');
        break;
      }
    }
    return out.toString();
  }
  public static String run() {
    int[] in4000 = new int[4000];
    int[] in4001 = new int[4001];
    Arrays.fill(in4000, -1);
    Arrays.fill(in4001, -1);
    target4000 = new int[4000];
    target4001 = new int[4001];
    fill4000(in4000);
    fill4001(in4001);
    return verify("fill4000", in4000, target4000, 4000) + verify("fill4001", in4001, target4001, 4001);
  }
}
JAVA
} > "$OUT/fillarray/Checks.java"
javac --release 11 -nowarn -g:none -d "$OUT/fillarray/classes" "$OUT/fillarray/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/fillarray/dex" "$OUT/fillarray/classes"/fixture/*.class
java "$HERE/fill-array-data/PatchFill.java" "$OUT/fillarray/dex/classes.dex"
cp "$OUT/fillarray/dex/classes.dex" "$HERE/fill-array-data.dex"

# Android's limit-bounded ArrayList and Vector iterators (dev.apksim.ArtListIterators).
mkdir -p "$OUT/listitr/classes" "$OUT/listitr/dex"
javac --release 11 -nowarn -d "$OUT/listitr/classes" "$HERE/list-iterators/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/listitr/dex" $(find "$OUT/listitr/classes" -name "*.class")
cp "$OUT/listitr/dex/classes.dex" "$HERE/list-iterators.dex"

# LSPosed's AndroidHiddenApiBypass, as an app has it: answered by dev.apksim.dex.HiddenApis.
mkdir -p "$OUT/hiddenapis/classes" "$OUT/hiddenapis/dex"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/hiddenapis/classes" "$HERE/hidden-apis/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/hiddenapis/dex" $(find "$OUT/hiddenapis/classes" -name "*.class")
cp "$OUT/hiddenapis/dex/classes.dex" "$HERE/hidden-apis.dex"

# Methods without code (issue 1836). Android takes a native <clinit> or <init> in DEX files below version 037, which
# --min-api 21 writes. The second file is the test APK's: a library has the code of its native ones (DexLoadingTest).
mkdir -p "$OUT/nocode/classes" "$OUT/nocode/dex" "$OUT/nocode/init"
for name in LongFallsOff LongJumpsOff; do
  # Calls with 40 arguments, as in wide-calls.dex: over the JVM's limit from little DEX code.
  {
    params="int[] calls"; args="calls"
    for ((i=1; i<40; i++)); do params+=", int p$i"; args+=", $((i % 6))"; done
    echo "package fixture; final class $name {"
    echo '  static final int CALLS = 1000;'
    echo "  static void call($params) { calls[0]++; }"
    echo '  static void odd(int[] calls) {'; for ((i=0; i<1000; i++)); do echo "    call($args);"; done; echo '  }'
    echo '}'
  } > "$OUT/nocode/$name.java"
done
javac --release 8 -nowarn -g:none -d "$OUT/nocode/classes" "$HERE/no-code/Checks.java" "$OUT/nocode"/Long*.java
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 21 --lib "$ANDROID_JAR" \
  --output "$OUT/nocode/dex" "$OUT/nocode/classes"/fixture/*.class
java "$HERE/no-code/Patch.java" "$OUT/nocode/dex/classes.dex" 'NativeInit.<clinit>=native' 'NativeFace.<clinit>=native' \
  'NativeNew.<init>=native' 'AbstractInit.<clinit>=abstract' Unmarked.odd=none FallsOff.odd=open JumpsOff.odd=jump \
  LongFallsOff.odd=open LongJumpsOff.odd=jump
cp "$OUT/nocode/dex/classes.dex" "$HERE/no-code.dex"
javac --release 8 -nowarn -d "$OUT/nocode/init" "$HERE/no-code/init/NativeInit.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 21 --lib "$ANDROID_JAR" \
  --output "$OUT/nocode/init" "$OUT/nocode/init"/fixture/*.class
java "$HERE/no-code/Patch.java" "$OUT/nocode/init/classes.dex" 'Registered.<clinit>=native' 'Exported.<clinit>=native' \
  'Face.<clinit>=native' 'Made.<init>=native'
cp "$OUT/nocode/init/classes.dex" "$HERE/../composeapp/app/src/androidTest/assets/native-init.dex"
