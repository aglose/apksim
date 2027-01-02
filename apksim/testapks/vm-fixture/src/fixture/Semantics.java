package fixture;

import fixture.other.Hidden;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Behaviour the interpreter and compiled code must share. build.sh runs this on the JVM and commits what it prints, so
 * the expected answers are not written by hand. once() has state which only a first run shows. run() repeats.
 */
public class Semantics {
  static StringBuilder log = new StringBuilder();
  static int say(String s) { log.append(s).append(' '); return s.length(); }

  // Initialization order: superclass, then superinterfaces with default methods, then the class itself.
  interface Plain { int A = say("plain"); }
  interface WithDefault { int B = say("default"); default int d() { return 1; } }
  static class Base { static { say("base"); } static int touch = 1; }
  static class Derived extends Base implements Plain, WithDefault { static { say("derived"); } static final int CONST = 5; static int field = 6; static void go() { say("go"); } }
  static class Broken { static int x; static { if (true) throw new IllegalStateException("broken"); } static void go() {} }
  static class First { static int a = Second.b + 1; }
  static class Second { static int b = First.a + 1; }
  static class Lazy { static { say("lazy"); } int f; }

  public static String once() {
    log = new StringBuilder();
    int c = Derived.CONST;
    say("constant" + c);
    Object[] none = new Derived[2];
    say("array" + none.length);
    say("inherited" + Derived.touch);
    Derived.go();
    say("iface" + Derived.A);
    say("" + First.a + Second.b);
    for (int i = 0; i < 2; i++) {
      try { if (i == 0) Broken.x++; else Broken.go(); say("no"); }
      catch (ExceptionInInitializerError e) { say("eiie:" + e.getCause().getMessage()); }
      catch (NoClassDefFoundError e) { say("ncdfe"); }
    }
    boolean maybe = none.length == 3;
    if (maybe) say("" + new Lazy().f);
    say(new Object() instanceof Lazy ? "yes" : "notlazy");
    say("" + new Lazy().f);
    return log.toString();
  }

  interface Left { default String name() { return "left"; } }
  interface Right { default String name() { return "right"; } }
  interface Lower extends Left { default String name() { return "lower+" + Left.super.name(); } }
  static class Both implements Left, Lower {}
  static class Pick implements Left, Right { public String name() { return Left.super.name() + Right.super.name(); } }
  static abstract class Top { abstract int f(); private int g() { return 1; } int callG() { return g(); } protected int h() { return 10; } }
  static class Mid extends Top { int f() { return 2; } int g() { return 3; } @Override protected int h() { return super.h() + 1; } }
  static class Low extends Mid { @Override protected int h() { return super.h() * 2; } @Override public String toString() { return "Low" + f() + g() + callG() + h(); } }
  static class Outsider extends Hidden { public String who() { return "outsider"; } }
  static class Insider extends Hidden.Wide { @Override public String who() { return "insider+" + super.who(); } }

  static void calls() {
    say(new Both().name()); say(new Pick().name()); say(new Low().toString());
    Hidden h = new Outsider(); say(h.ask()); h = new Insider(); say(h.ask()); h = new Hidden(); say(h.ask());
    say("" + wide(1, 2L, 3f, 4.0, (byte) 5, 'x', (short) 7, true, "s", 9L));
    say("" + sum(1, 2, 3, 4) + sum());
    Mid m = new Low(); Top t = m; say("" + t.f() + m.g());
    Left[] all = {new Both(), new Pick(), new Left() {}};
    for (int i = 0; i < 6; i++) say(all[i % 3].name());
  }
  static String wide(int a, long b, float c, double d, byte e, char f, short g, boolean h, String i, long j) {
    return "" + a + b + c + d + e + f + g + h + i + j;
  }
  static int sum(int... v) { int s = 0; for (int x : v) s += x; return s; }

  static class Mine extends RuntimeException { final int code; Mine(int code) { super("mine" + code); this.code = code; } }
  static int thrower(int kind, Object o, int[] a) {
    switch (kind) {
      case 0: return 1 / (kind);
      case 1: return ((String) o).length();
      case 2: return a[a.length];
      case 3: return new int[kind - 5].length;
      case 4: { Object[] s = new String[1]; s[0] = o; return 0; }
      case 5: throw new Mine(5);
      case 6: return ((int[]) null).length;
      case 7: return ((Low) null).f();
      case 8: { long z = kind - 8; return (int) (5L % z); }
      case 9: return a[-1];
      case 10: { Object n = null; synchronized (n) { return 1; } }
      case 11: throw null;
      case 12: { Mid[] s = new Low[1]; s[0] = new Mid(); return 0; }
      case 13: { Low l = null; l.toString(); return 0; }
      case 14: return Integer.parseInt("x");
      default: return kind;
    }
  }
  static void exceptions() {
    for (int i = 0; i < 16; i++) {
      int state = 0;
      try {
        state = 1;
        state += thrower(i, i == 1 ? (Object) i : new Object(), new int[2]);
        say("ok" + state);
      } catch (Mine e) { say(e.getMessage() + e.code + state); }
      catch (ArithmeticException | NullPointerException e) { say(e.getClass().getSimpleName() + state); }
      catch (IndexOutOfBoundsException e) { say("bounds" + state); }
      catch (RuntimeException e) { say(e.getClass().getName() + state); }
      finally { state += 100; say("f" + state); }
    }
    say("" + tryReturn() + nested());
  }
  @SuppressWarnings("finally")
  static int tryReturn() { int x = 1; try { x = 2; return x; } finally { x = 3; say("x" + x); } }
  static String nested() {
    String s = "";
    for (int i = 0; i < 4; i++) {
      try {
        try { if (i == 1) throw new Mine(i); if (i == 2) throw new IllegalArgumentException(); s += "a"; if (i == 3) continue; s += "b"; }
        catch (Mine e) { s += "m"; throw new IllegalStateException(e); }
        finally { s += "f"; }
      } catch (IllegalStateException e) { s += "c" + ((Mine) e.getCause()).code; }
      catch (RuntimeException e) { s += "r"; }
    }
    return s;
  }

  static int depth(int n) { return n == 0 ? 0 : 1 + depth(n - 1); }
  static int forever(int n) { return forever(n + 1) + 1; }
  static void deep() {
    say("" + depth(300));
    try { forever(0); say("no"); } catch (StackOverflowError e) { say("overflow"); }
  }

  static void numbers() {
    int[] ints = {0, 1, -1, 7, -13, 1 << 30, Integer.MAX_VALUE, Integer.MIN_VALUE};
    long h = 17;
    for (int a : ints) for (int b : ints) {
      h = h * 31 + (a + b); h = h * 31 + (a - b); h = h * 31 + a * b; if (b != 0) { h = h * 31 + a / b; h = h * 31 + a % b; }
      h = h * 31 + (a & b); h = h * 31 + (a | b); h = h * 31 + (a ^ b); h = h * 31 + (a << b); h = h * 31 + (a >> b); h = h * 31 + (a >>> b);
      h = h * 31 + (a < b ? 1 : a == b ? 2 : 3); h = h * 31 + (a >= b ? 1 : 0) + (a > b ? 4 : 0) + (a <= b ? 8 : 0) + (a != b ? 16 : 0);
      h = h * 31 + (byte) a + (char) b + (short) (a + b) + ~a + -b;
    }
    say(Long.toHexString(h));
    long[] longs = {0, 1, -1, 1L << 40, -(1L << 33) + 5, Long.MAX_VALUE, Long.MIN_VALUE, 0xffffffffL};
    for (long a : longs) for (long b : longs) {
      h = h * 31 + (a + b); h = h * 31 + (a - b); h = h * 31 + a * b; if (b != 0) { h = h * 31 + a / b; h = h * 31 + a % b; }
      h = h * 31 + (a & b); h = h * 31 + (a | b); h = h * 31 + (a ^ b); h = h * 31 + (a << (int) b); h = h * 31 + (a >> (int) b); h = h * 31 + (a >>> (int) b);
      h = h * 31 + (a < b ? 1 : a == b ? 2 : 3) + (int) a + -b + ~a;
      h = h * 31 + Float.floatToIntBits((float) a) + Double.doubleToLongBits((double) b);
    }
    say(Long.toHexString(h));
    float[] floats = {0f, -0f, 1.5f, -2.25f, Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.MAX_VALUE, Float.MIN_VALUE};
    for (float a : floats) for (float b : floats) {
      h = h * 31 + Float.floatToIntBits(a + b) + Float.floatToIntBits(a - b) + Float.floatToIntBits(a * b);
      h = h * 31 + Float.floatToIntBits(a / b) + Float.floatToIntBits(a % b) + (a < b ? 1 : 0) + (a > b ? 2 : 0) + (a == b ? 4 : 0) + (a <= b ? 8 : 0) + (a >= b ? 16 : 0);
      h = h * 31 + (int) a + (long) b + Double.doubleToLongBits((double) a) + Float.floatToIntBits(-a);
    }
    say(Long.toHexString(h));
    double[] doubles = {0, -0.0, 1.5, -2.25, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, Double.MAX_VALUE, 1e20};
    for (double a : doubles) for (double b : doubles) {
      h = h * 31 + Double.doubleToLongBits(a + b) + Double.doubleToLongBits(a - b) + Double.doubleToLongBits(a * b);
      h = h * 31 + Double.doubleToLongBits(a / b) + Double.doubleToLongBits(a % b) + (a < b ? 1 : 0) + (a > b ? 2 : 0) + (a == b ? 4 : 0) + (a <= b ? 8 : 0) + (a >= b ? 16 : 0);
      h = h * 31 + (int) a + (long) b + Float.floatToIntBits((float) a) + Double.doubleToLongBits(-a);
    }
    say(Long.toHexString(h));
    int lit = 100; lit = lit * 3 + 5; lit = 7 - lit; lit /= 4; lit %= 50; lit ^= 0x1234; lit <<= 3; lit >>= 1; lit >>>= 2; lit |= 5; lit &= 0x7ff; say("" + lit);
  }

  static class All { boolean z = true; byte b = -5; char c = '\u1234'; short s = -300; int i = 1 << 30; long j = 1L << 50; float f = 1.25f; double d = -7.5; Object o = "o"; volatile long vj; volatile Object vo; volatile int vi;
    static boolean Z = true; static byte B = -5; static char C = 'q'; static short S = -300; static int I = 9; static long J = -1L << 50; static float F = 2.25f; static double D = 8.5; static Object O; static volatile int VI; static volatile Object VO; static volatile long VJ; }
  static class More extends All { int i = 3; Object p; int k = 4; String text() { return i + "/" + super.i + "/" + k + p; } }
  static void fields() {
    More a = new More();
    a.z = !a.z; a.b--; a.c++; a.s *= 200; a.i += 5; ((All) a).i -= 7; a.j ^= 3; a.f *= 2; a.d /= 3; a.o = null; a.vj += 5; a.vo = a; a.vi++;
    say("" + a.z + a.b + (int) a.c + a.s + a.text() + a.j + a.f + a.d + a.o + a.vj + (a.vo == a) + a.vi);
    All.Z = !All.Z; All.B--; All.C++; All.S++; All.I++; All.J++; All.F++; All.D++; All.O = a; All.VI++; All.VO = All.O; All.VJ--;
    say("" + All.Z + All.B + All.C + All.S + All.I + All.J + All.F + All.D + (All.VO == a) + All.VI + All.VJ);
    All.Z = true; All.B = -5; All.C = 'q'; All.S = -300; All.I = 9; All.J = -1L << 50; All.F = 2.25f; All.D = 8.5; All.VI = 0; All.VJ = 0;
  }

  static void arrays() {
    boolean[] z = {true, false}; byte[] b = {1, -2}; char[] c = {'a', 0xffff}; short[] s = {-1, 300}; int[] i = {1, 2, 3}; long[] j = {1L << 40, -1}; float[] f = {1.5f, 2}; double[] d = {0.5, 1e300}; String[] o = {"x", null};
    z[1] |= z[0]; b[0] = (byte) 200; c[0]++; s[1] = (short) 70000; i[2] *= i[1]; j[1]--; f[0] /= 4; d[1] *= -1; o[1] = o[0] + "y";
    say("" + z[1] + b[0] + (int) c[0] + (int) c[1] + s[1] + i[2] + j[1] + f[0] + d[1] + o[1]);
    int[][] grid = new int[3][4]; grid[1][2] = 5; int[][][] cube = new int[2][][]; say("" + grid[1][2] + grid.length + grid[2].length + (cube[1] == null));
    Object g = grid; Object names = o; Object lows = new Low[0][0];
    say("" + (g instanceof int[][]) + (g instanceof Object[]) + (g instanceof int[]) + (names instanceof Object[]) + (names instanceof Comparable[]) + (lows instanceof Mid[][]) + (lows instanceof Top[][]) + (lows instanceof Low[]) + (lows instanceof Object[]));
    Object[] mixed = {1, 2L, 3f, 4.0, 'c', true, null, "s", 0}; String all = ""; for (Object x : mixed) all += x + (x instanceof Number ? "n" : x == null ? "0" : "-"); say(all);
    int[] copy = i.clone(); copy[0] = 9; System.arraycopy(copy, 0, i, 1, 2); say("" + i[0] + i[1] + i[2] + copy.length);
    Mid[] mids = {new Low(), new Mid()}; Mid[] again = mids.clone(); say("" + (again[0] == mids[0]) + again.getClass().getSimpleName());
  }

  static Object choose(int n) { return n == 0 ? null : n == 1 ? "one" : (Object) Integer.valueOf(n); }
  static void flow() {
    String s = "";
    for (int i = 0; i < 5; i++) {
      Object o = choose(i);
      if (o == null) s += "n"; else if (o instanceof String) s += o; else s += (Integer) o + 1;
      Object last = null; int zero = 0; while (zero < 3) { if (last == null) last = o; else last = null; zero++; } s += last == null ? "N" : "O";
      switch (i) { case 0: s += "0"; case 1: s += "1"; break; case 1000: s += "k"; break; case -5: s += "-"; break; default: s += "d"; }
      switch (i == 3 ? "three" : "other") { case "three": s += "T"; break; case "other": s += "t"; break; }
    }
    say(s);
    outer: for (int i = 0; ; i++) for (int j = 0; j < 4; j++) { if (j == 2) continue outer; if (i == 3) break outer; if (i + j == 3) { say("" + i + j); } }
    int x = 0; do { x += 3; } while (x < 20); say("" + x);
    Object a = null, b = null; say("" + (a == b) + (a == log) + (log == log));
  }

  static class Pair { final Object a; final int b; Pair(Object a, int b) { this.a = a; this.b = b; } @Override public boolean equals(Object o) { return o instanceof Pair && ((Pair) o).a.equals(a) && ((Pair) o).b == b; } @Override public int hashCode() { return a.hashCode() * 31 + b; } @Override public String toString() { return a + ":" + b; } }
  static void library() {
    Map<Object, Object> map = new HashMap<>();
    for (int i = 0; i < 6; i++) map.put(new Pair("k" + i % 3, i % 2), i);
    say("" + map.size() + map.get(new Pair("k1", 1)) + map.get(new Pair("k1", 0)) + map.containsKey(new Pair("k9", 0)));
    List<Integer> list = new ArrayList<>(); for (int i = 0; i < 5; i++) list.add(i * i); list.remove(Integer.valueOf(4)); list.remove(0); say(list.toString() + list.indexOf(16));
    StringBuilder b = new StringBuilder(); b.append(1).append('c').append(2L).append(1.5f).append(2.5).append(true).append(new Pair("p", 1)).append((Object) null).append(new char[]{'h', 'i'}); b.setLength(b.length() - 1); b.insert(0, "<").reverse(); say(b.toString());
    say("" + "hello".charAt(1) + "hello".indexOf("l") + "hello".substring(2, 4) + "a,b".split(",").length + "Hello".toLowerCase().hashCode() + "x".compareTo("z") + String.valueOf(3.0f) + "abc".contains("bc") + " t ".trim());
    say("" + Math.max(3, 9) + Math.abs(-2.5) + Math.min(1L, 2L) + (int) Math.floor(-1.5) + Math.round(2.5f) + Math.sqrt(16) + Math.floorMod(-3, 5));
    try { "abc".charAt(5); say("no"); } catch (StringIndexOutOfBoundsException e) { say("sioobe"); }
    try { list.get(50); say("no"); } catch (IndexOutOfBoundsException e) { say("ioobe"); }
    try { list.iterator().remove(); say("no"); } catch (IllegalStateException e) { say("ise"); }
    Integer big = 1000, same = 1000; Integer small = 100, cached = 100; say("" + big.equals(same) + (small == cached) + big.compareTo(small) + (big + small));
    Long l = 5L; Character ch = 'z'; Boolean t = true; Float fl = 1f; Double db = 2.0; say("" + l + ch + t + fl + db + l.hashCode() + db.intValue());
  }

  // Library calls with guest objects on either side. Each site runs often enough to get its direct code.
  static class Grown extends ArrayList<Object> { int adds; @Override public boolean add(Object o) { adds++; return super.add(o); } }
  static class Registry extends HashMap<String, Object> { @Override public Object get(Object key) { Object v = super.get(key); return v == null ? "none:" + key : v; } }
  enum Shade { DARK, LIGHT { @Override int level() { return 9; } }; int level() { return ordinal(); } }
  static class Backwards implements java.util.Comparator<Object> { public int compare(Object a, Object b) { return b.toString().compareTo(a.toString()); } }
  static void collections() {
    Grown grown = new Grown(); grown.add("a"); grown.add(new Pair("b", 2)); grown.add(null); grown.remove("a");
    say("" + grown.adds + grown.size() + grown.contains(new Pair("b", 2)) + grown.indexOf(null) + grown.isEmpty() + grown.equals(grown) + grown.equals("x"));
    List<Object> copy = new ArrayList<>(grown); copy.addAll(grown); copy.add(0, 7); say("" + copy + copy.size() + copy.get(0).equals(7) + copy.contains(7L));
    Registry registry = new Registry(); registry.put("k", 5); registry.put("n", null); Map<String, Object> view = registry;
    say("" + view.get("k") + view.get("z") + view.get("n") + view.size() + view.containsKey("n") + view.remove("k") + view.getOrDefault("q", 3));
    java.util.TreeMap<Object, Object> sorted = new java.util.TreeMap<>(new Backwards()); sorted.put("a", 1); sorted.put("c", new Pair("v", 1)); sorted.put("b", 'q');
    StringBuilder b = new StringBuilder(); for (Map.Entry<Object, Object> e : sorted.entrySet()) b.append(e.getKey()).append('=').append(e.getValue()).append(',');
    java.util.Iterator<Object> it = sorted.values().iterator(); it.next(); it.remove(); say(b.toString() + sorted.size() + sorted.firstKey());
    try { it = sorted.values().iterator(); while (true) it.next(); } catch (java.util.NoSuchElementException e) { say("nse"); }
    try { java.util.Collections.emptyList().add(null); say("no"); } catch (UnsupportedOperationException e) { say("uoe"); }
    try { ((String) null).length(); say("no"); } catch (NullPointerException e) { say("npe"); }
    try { "a".compareTo(null); say("no"); } catch (NullPointerException e) { say("npe"); }
    try { new ArrayList<Object>(-1); say("no"); } catch (IllegalArgumentException e) { say("iae"); }
    java.util.ArrayDeque<Object> queue = new java.util.ArrayDeque<>(); queue.addLast(1); queue.push('x'); queue.offer(new int[]{4}); say("" + queue.pop() + queue.poll() + ((int[]) queue.peekFirst())[0] + queue.size());
    say("" + Shade.LIGHT.ordinal() + Shade.LIGHT.level() + Shade.DARK.level() + Shade.valueOf("DARK").name() + (Shade.LIGHT.getClass() == Shade.class) + (new Pair("", 0).getClass() == Pair.class) + "s".getClass().getName());
    java.util.concurrent.atomic.AtomicReference<Object> ref = new java.util.concurrent.atomic.AtomicReference<>(b); Object seen = ref.get(); say("" + (seen == b) + ref.compareAndSet(seen, "n") + ref.compareAndSet(b, "m") + ref.get());
    java.util.concurrent.atomic.AtomicInteger count = new java.util.concurrent.atomic.AtomicInteger(3); say("" + count.incrementAndGet() + count.getAndAdd(5) + count.compareAndSet(9, 1) + count);
    Object[] from = {"p", new Pair("q", 1), 3, null}; Object[] to = new Object[4]; System.arraycopy(from, 0, to, 1, 3); System.arraycopy(to, 0, to, 1, 3); say("" + to[0] + to[1] + to[2] + to[3]);
    String[] narrow = new String[2]; try { System.arraycopy(from, 0, narrow, 0, 2); say("no"); } catch (ArrayStoreException e) { say("ase" + narrow[0]); }
    Pair[] pairs = new Pair[2]; try { System.arraycopy(from, 0, pairs, 0, 2); say("no"); } catch (ArrayStoreException e) { say("ase" + pairs[0]); }
    try { System.arraycopy(from, 3, to, 0, 2); say("no"); } catch (IndexOutOfBoundsException e) { say("aioobe"); }
    Object plain = new Outsider(); say("" + plain.equals(plain) + plain.equals("x") + (plain.hashCode() == System.identityHashCode(plain)) + "s".equals((Object) "s") + ((Object) "s").equals(null) + ((Object) "ab").hashCode() + ((Object) 5).equals(5));
    say("" + Float.compare(-0f, 0f) + Float.isNaN(Float.NaN) + Double.compare(1, 2) + Math.max(-0f, 0f) + Integer.toHexString(-1) + Long.numberOfTrailingZeros(8) + Character.isDigit('4') + (char) Character.toUpperCase('q') + Byte.toString((byte) -3) + (short) Short.reverseBytes((short) 1) + Integer.parseInt("-12") + Double.parseDouble("1e3"));
    CharSequence text = b; b.setLength(3); say("" + text.length() + text.charAt(0) + text.subSequence(1, 3) + "xa=y".contains(text.subSequence(0, 2)) + "end".concat("s") + String.join("-", "a", "b") + "b".equalsIgnoreCase("B"));
  }

  static int counter;
  static synchronized int locked(int fail) { counter++; if (fail == 1) throw new Mine(1); return Thread.holdsLock(Semantics.class) ? 1 : 0; }
  synchronized boolean owned() { return Thread.holdsLock(this); }
  static void locks() {
    counter = 0; int held = 0;
    for (int i = 0; i < 4; i++) try { held += locked(i & 1); } catch (Mine e) { held += Thread.holdsLock(Semantics.class) ? 100 : 10; }
    Object lock = new Object(); String s = "" + held + counter;
    synchronized (lock) { synchronized (lock) { s += Thread.holdsLock(lock); } s += Thread.holdsLock(lock); } s += Thread.holdsLock(lock);
    try { synchronized (lock) { throw new Mine(2); } } catch (Mine e) { s += Thread.holdsLock(lock); }
    try { lock.notify(); s += "no"; } catch (IllegalMonitorStateException e) { s += "imse"; }
    Semantics me = new Semantics(); say(s + me.owned() + Thread.holdsLock(me));
  }

  // Methods small enough to be written in place of their calls, on null receivers too, and the atomics.
  static final class Tiny {
    private int i; private long j; private float f; private Object o; private byte b; volatile int v; private static Object shared = "shared";
    volatile Object ref; volatile int n; volatile long l; volatile String only = "a";
    int i() { return i; } long j() { return j; } float f() { return f; } Object o() { return o; } byte b() { return b; } int v() { return v; }
    void i(int x) { i = x; } void j(long skipped, long x) { j = x; } void f(double skipped, float x) { f = x; } void o(Object x) { o = x; } void b(byte x) { b = x; } void self(Tiny x) { o = x; }
    void nothing() {} int five() { return 5; } int large() { return 1234; } int high() { return 0x7f000000; } Object none() { return null; }
    static Object shared() { return shared; } static int minus() { return -1; } static void drop() {}
    void me() { o = this; }
  }
  static final class Counter extends java.util.concurrent.atomic.AtomicInteger {
    Counter(int n) { super(n); } @Override public String toString() { return "counter" + get(); }
  }
  static final java.util.concurrent.atomic.AtomicReferenceFieldUpdater<Tiny, Object> REF = java.util.concurrent.atomic.AtomicReferenceFieldUpdater.newUpdater(Tiny.class, Object.class, "ref");
  static final java.util.concurrent.atomic.AtomicReferenceFieldUpdater<Tiny, String> ONLY = java.util.concurrent.atomic.AtomicReferenceFieldUpdater.newUpdater(Tiny.class, String.class, "only");
  static final java.util.concurrent.atomic.AtomicIntegerFieldUpdater<Tiny> N = java.util.concurrent.atomic.AtomicIntegerFieldUpdater.newUpdater(Tiny.class, "n");
  static final java.util.concurrent.atomic.AtomicLongFieldUpdater<Tiny> L = java.util.concurrent.atomic.AtomicLongFieldUpdater.newUpdater(Tiny.class, "l");
  @SuppressWarnings({"unchecked", "rawtypes"})
  static void tiny() {
    Tiny t = new Tiny(), none = null;
    t.i(7); t.j(1L, 1L << 40); t.f(2.0, 1.5f); t.o("o"); t.b((byte) 300); t.v = 3; t.nothing(); t.i(); Tiny.drop();
    say("" + t.i() + t.j() + t.f() + t.o() + t.b() + t.v() + t.five() + t.large() + t.high() + t.none() + Tiny.shared() + Tiny.minus());
    t.self(t); say("" + (t.o() == t)); t.self(null); say("" + t.o()); t.me(); say("" + (t.o() == t));
    for (int k = 0; k < 5; k++)
      try { switch (k) { case 0: none.i(); break; case 1: none.nothing(); break; case 2: none.five(); break; case 3: none.o("x"); break; default: none.me(); } say("no"); }
      catch (NullPointerException e) { say("npe" + k); }
    Counter c = new Counter(4); int got = c.get(); c.set(got + 2); say("" + got + c.get() + c.incrementAndGet() + c.compareAndSet(7, 9) + c.compareAndSet(7, 8) + c.addAndGet(5) + c.getAndIncrement() + c.intValue() + c);
    REF.set(t, "x"); REF.lazySet(t, t); say("" + (REF.get(t) == t) + REF.compareAndSet(t, "y", "z") + REF.compareAndSet(t, t, "z") + REF.get(t) + t.ref + REF.getAndSet(t, null) + REF.get(t));
    N.set(t, 5); say("" + N.get(t) + N.compareAndSet(t, 4, 1) + N.compareAndSet(t, 5, 6) + N.incrementAndGet(t) + N.getAndAdd(t, 3) + t.n);
    L.lazySet(t, 1L << 33); say("" + L.get(t) + L.compareAndSet(t, 0L, 1L) + L.compareAndSet(t, 1L << 33, -1L) + L.decrementAndGet(t) + t.l);
    try { ((java.util.concurrent.atomic.AtomicReferenceFieldUpdater) REF).get("not one"); say("no"); } catch (ClassCastException e) { say("cce"); }
    try { ((java.util.concurrent.atomic.AtomicReferenceFieldUpdater) ONLY).set(t, 5); say("no"); } catch (ClassCastException e) { say("cce" + t.only); }
    Enum dark = Shade.DARK, light = Shade.LIGHT; say("" + (dark.compareTo(light) > 0) + (light.compareTo(dark) < 0) + Shade.LIGHT.compareTo(Shade.LIGHT) + dark.name() + Shade.LIGHT.name());
    try { Shade.DARK.compareTo(null); say("no"); } catch (NullPointerException e) { say("npe"); }
    Object number = 1000, big = 1000L, word = "w", yes = true, ch = 'c';
    say("" + number.equals(1000) + number.equals(big) + big.equals(1000L) + word.equals("w") + word.equals(null) + yes.equals(true) + ch.equals('c') + ch.equals(99) + number.hashCode() + big.hashCode() + word.hashCode() + yes.hashCode() + ch.hashCode());
    Thread now = Thread.currentThread(); say("" + (now == Thread.currentThread()) + (now.getId() == Thread.currentThread().getId()));
  }

  public static String run() {
    log = new StringBuilder();
    calls(); exceptions(); deep(); numbers(); fields(); arrays(); flow(); library(); collections(); locks(); tiny(); small(); sites();
    return log.toString();
  }

  // Methods small enough that the engine writes them where they are called. Neither a stack trace nor a register shows it.
  static class Cell {
    int n; long wide; Object ref; Cell next;
    int get() { return n; }
    Cell put(int v) { n = v; return this; }
    long add(long by, double scale) { wide += by; return (long) (wide * scale); }
    int choose(int k) { if (k > 2) return k * 2; if (k < 0) return -k; return n; }
    int depth() { return next == null ? 0 : 1 + next.depth(); }
    int twice(int k) { return choose(k) + choose(-k); }
    Object swap(Object v) { Object old = ref; ref = v; return old; }
    synchronized int locked(int k) { n += k; return n; }
    int guarded(int k) { synchronized (this) { return n - k; } }
    int through() { return next.get() + inner(); }
    int inner() { return next.next.choose(1); }
    void fail(int k) { failing(k); }
    void failing(int k) { if (k == 1) throw new Mine(k); if (k == 2) next.put(1); if (k == 3) ref = ((int[]) ref)[k]; }
  }
  static String names(Throwable t) {
    StringBuilder s = new StringBuilder(t.getClass().getSimpleName());
    for (StackTraceElement e : t.getStackTrace()) {
      s.append('<').append(e.getMethodName());
      if (e.getMethodName().equals("small")) break;
    }
    return s.toString();
  }
  static int loop(Cell c) {
    int total = 0;
    for (int i = 0; i < 300; i++) {
      total += c.put(i).get() + c.twice(i & 7) + (int) c.add(i, 0.5);
      if (c.swap(i) instanceof Integer) total ^= i;
    }
    return total;
  }
  static int divided(int k) { return 100 / k; }
  // Asked of the exception's own type, often enough for the call to get code of its own.
  static String thrower() {
    String last = "";
    for (int i = 0; i < 300; i++) {
      try { divided(0); }
      catch (ArithmeticException e) { last = e.getStackTrace()[0].getMethodName() + " " + e.getStackTrace()[1].getMethodName(); }
    }
    return last;
  }
  static int caught(Cell c, int k) {
    int state = k * 10;
    try { state++; c.fail(k); state++; return state; }
    catch (Mine e) { return state + 100; }
    catch (NullPointerException e) { return state + 200; }
  }
  static void small() {
    Cell c = new Cell(), d = new Cell();
    say("" + loop(c) + "/" + c.wide + "/" + c.depth());
    c.next = d;
    say("" + c.depth() + c.locked(3) + c.guarded(1));
    for (int k = 0; k < 4; k++) {
      c.next = null; c.ref = new int[2];
      say("" + caught(c, k == 3 ? 0 : k));
      try { c.fail(k); say("fine"); } catch (RuntimeException e) { say(names(e)); }
    }
    c.next = d;
    try { c.through(); say("no"); } catch (NullPointerException e) { say(names(e)); }
    Cell none = null;
    try { none.put(1); say("no"); } catch (NullPointerException e) { say(names(e)); }
    try { say("" + none.get()); } catch (NullPointerException e) { say(names(e)); }
    say(names(where()));
    say(thrower());
  }
  static Throwable where() { return here(); }
  static Throwable here() { return new Mine(0); }

  // One call site, receivers of every kind: the engine remembers there what each kind reaches.
  static class Negative extends ArrayList<Object> { @Override public int size() { return -super.size(); } }
  static class Same extends ArrayList<Object> {}
  static class Text implements CharSequence {
    public int length() { return 7; } public char charAt(int i) { return 'q'; }
    public CharSequence subSequence(int a, int b) { return "sub"; }
    @Override public String toString() { return "Text"; } @Override public int hashCode() { return 5; } @Override public boolean equals(Object o) { return o instanceof CharSequence; }
  }
  static int size(java.util.Collection<Object> c) { c.add("x"); return c.size(); }
  static String length(CharSequence s) { return s.length() + "" + s.charAt(1) + s.subSequence(0, 2); }
  static String object(Object o, Object p) { return o.equals(p) + "" + (o.hashCode() == p.hashCode()) + (o.toString() == null) + o.getClass().getSimpleName(); }
  static void sites() {
    for (int round = 0; round < 3; round++) {
      List<java.util.Collection<Object>> all = new ArrayList<>();
      all.add(new ArrayList<>()); all.add(new Negative()); all.add(new Same()); all.add(new java.util.LinkedList<>()); all.add(new java.util.HashSet<>());
      all.add(new java.util.ArrayDeque<>()); all.add(new java.util.TreeSet<>()); all.add(new java.util.concurrent.CopyOnWriteArrayList<>());
      all.add(new java.util.Vector<>()); all.add(new java.util.LinkedHashSet<>()); all.add(java.util.Collections.synchronizedList(new Negative())); all.add(null);
      int sum = 0;
      for (java.util.Collection<Object> c : all) {
        try { sum = sum * 3 + size(c); } catch (NullPointerException e) { sum += 1000; }
      }
      say("" + sum);
      CharSequence[] texts = {"abc", new StringBuilder("defg"), new Text(), new String("hijkl"), new StringBuffer("mno"), java.nio.CharBuffer.wrap("pqr")};
      for (CharSequence s : texts) say(length(s));
      Object[] things = {"abc", new Text(), 5, 5L, new int[1], new String[0], new Negative(), new Same(), Text.class, java.util.concurrent.TimeUnit.DAYS, new StringBuilder(), 'c'};
      for (Object o : things) say(object(o, "abc") + object(o, o));
    }
  }

  // Shape.sides() has one body when loop's code is made, and a second one in the middle of it.
  static class Shape { int sides() { return 3; } int more() { return sides() + 1; } }
  static class Square extends Shape { @Override int sides() { return 4; } }
  static class Star extends Square { @Override int sides() { return 10; } @Override int more() { return 1; } }
  // In methods of their own: compiling one that makes a Square loads the class.
  static Shape square() { return new Square(); }
  static Shape star() { return new Star(); }
  static Shape later(int i) { return i < 6000 ? new Shape() : i < 9000 ? square() : star(); }
  static int ask(Shape s) { return s.sides() * 100 + s.more(); }
  public static String late() {
    long total = 0;
    int last = 0, changes = 0;
    for (int i = 0; i < 12000; i++) {
      Shape s = later(i);
      int now = ask(s) + s.sides();
      if (now != last) { changes++; last = now; total = total * 31 + i; }
      total += now;
    }
    return total + " " + changes;
  }

  // Four threads on one synchronized counter and one volatile handover.
  static int shared; static volatile boolean done; static int payload;
  static synchronized void bump() { shared++; }
  public static String threads() throws InterruptedException {
    shared = 0; done = false; payload = 0;
    long[] ids = new long[2]; Thread other = new Thread(() -> { for (int i = 0; i < 200; i++) ids[0] = Thread.currentThread().getId(); }); ids[1] = other.getId(); other.start(); other.join();
    if (ids[0] != ids[1] || ids[0] == Thread.currentThread().getId()) return "wrong thread id";
    Thread[] all = new Thread[4];
    for (int i = 0; i < 4; i++) { all[i] = new Thread(() -> { for (int n = 0; n < 5000; n++) bump(); }); all[i].start(); }
    int[] seen = {0};
    Thread reader = new Thread(() -> { while (!done) { } seen[0] = payload; });
    reader.start(); payload = 42; done = true;
    for (Thread t : all) t.join();
    reader.join();
    return shared + " " + seen[0];
  }

  public static void main(String[] args) throws Exception {
    System.out.println(once()); System.out.println(run()); System.out.println(threads()); System.out.println(late());
  }
}
