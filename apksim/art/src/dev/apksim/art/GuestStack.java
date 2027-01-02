package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.PrintWriter;
import java.lang.ref.WeakReference;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Stack traces in the app's terms. The host's own trace of an exception has every frame in order: a compiled method
 * shows as its generated class, an interpreted one only as the interpreter. Each thread therefore keeps the methods
 * it is interpreting, and an exception a copy of that list. Nothing is worked out until somebody reads the trace.
 */
final class GuestStack {
  static final class Frames {
    /** The registers of deeper calls or of larger methods are made for the call. */
    static final int POOLED = 512, LARGEST = 256;
    private static final long[] ZERO = new long[LARGEST];
    private static final Object[] NULL = new Object[LARGEST];
    DexMethod[] methods = new DexMethod[64];
    int depth;
    /**
     * Words for what the interpreter calls from each depth, all 0 and null between calls. A call made two arrays
     * before, a quarter of what a launch allocated. The frame at a depth waits for its callee, so nobody else can want these.
     */
    private final long[][] longs = new long[POOLED][];
    private final Object[][] refs = new Object[POOLED][];

    long[] longs(int at, int size) {
      long[] have = longs[at];
      return have != null && have.length >= size ? have : (longs[at] = new long[size + 7 & -8]);
    }
    Object[] refs(int at, int size) {
      Object[] have = refs[at];
      return have != null && have.length >= size ? have : (refs[at] = new Object[size + 7 & -8]);
    }
    /** For tests: nothing of a call is left once it is over. */
    boolean clean() {
      for (long[] p : longs) if (p != null) for (long v : p) if (v != 0) return false;
      for (Object[] r : refs) if (r != null) for (Object v : r) if (v != null) return false;
      return depth == 0;
    }
    /** After the call. References would keep what they name in memory. */
    static void clear(long[] p, Object[] r, int size) {
      System.arraycopy(ZERO, 0, p, 0, size);
      System.arraycopy(NULL, 0, r, 0, size);
    }
  }

  private static final DexMethod[] NONE = {}, ENGINE = {}, SET = {};
  private static final String INTERPRETER = Interpreter.class.getName(), HOST_CODE = HostCode.class.getName();
  private static final Set<String> REFLECTION = Set.of("java.lang.reflect.Method", "java.lang.reflect.Constructor");
  private final Map<Thread, Frames> threads = Collections.synchronizedMap(new WeakHashMap<>());
  // Weak: a thread that outlives this guest, as a test run's main thread does, would keep it by its frames. The map above has them.
  private final ThreadLocal<WeakReference<Frames>> current = ThreadLocal.withInitial(() -> {
    Frames made = new Frames();
    threads.put(Thread.currentThread(), made);
    return new WeakReference<>(made);
  });
  /** The frames of the thread that asked last, usually the main one: a thread local is slow in C1's code, for every call. */
  private record Recent(Thread thread, Frames frames) {}
  private Recent recent;
  Frames current() {
    Thread now = Thread.currentThread();
    Recent r = recent;
    if (r == null || r.thread != now) recent = r = new Recent(now, current.get().get());
    return r.frames;
  }

  /** A compiled method (null where the interpreter's own frame stands for it), with those written into it. A frame's line number is one more than an index into them, or 0. */
  private record Compiled(DexMethod method, DexMethod[] inlined, char[] from) {}
  /** A method in place of its call, and the number of the one that calls it there. */
  record Inlined(DexMethod method, int from) {}
  /** By the address in the name of its class, as an app has thousands of these. */
  private final Map<Long, Compiled> compiled = new ConcurrentHashMap<>();
  private static final String CODE = GuestStack.class.getPackageName() + ".Compiled/0x";
  /** The code of a trace's frame, or null. Frames of other classes are most of a trace. */
  private Compiled compiled(String name) {
    return name.startsWith(CODE) ? compiled.get(Long.parseLong(name, CODE.length(), name.length(), 16)) : null;
  }
  // JDK exceptions compare by identity. A guest object keeps its own copy.
  private static final String FRAMES = "\0frames"; // in Obj.fields, which only android.* types use
  private static void keep(Obj o, DexMethod[] frames) {
    synchronized (o) {
      if (o.fields == null) o.fields = new HashMap<>();
      o.fields.put(FRAMES, frames);
    }
  }
  private final Map<Throwable, DexMethod[]> noted = Collections.synchronizedMap(new WeakHashMap<>());

  /** Runs interpreted code as a frame of the calling thread. */
  Object interpret(Vm vm, DexMethod m, long[] p, Object[] r) { return interpret(current(), vm, m, p, r); }
  static Object interpret(Frames f, Vm vm, DexMethod m, long[] p, Object[] r) {
    int depth = f.depth;
    if (depth == f.methods.length) f.methods = Arrays.copyOf(f.methods, depth * 2);
    f.methods[depth] = m;
    f.depth = depth + 1;
    try { return Interpreter.interpret(vm, m, p, r); }
    finally { f.depth = depth; }
  }

  void compiled(Class<?> code, DexMethod m, List<Inlined> inlined) {
    DexMethod[] methods = new DexMethod[inlined.size()];
    char[] from = new char[methods.length];
    for (int i = 0; i < methods.length; i++) {
      methods[i] = inlined.get(i).method;
      from[i] = (char) inlined.get(i).from;
    }
    String name = code.getName();
    compiled.put(Long.parseLong(name, CODE.length(), name.length(), 16), new Compiled(m, methods, from));
  }

  private DexMethod[] now() {
    Frames f = current();
    return f.depth == 0 ? NONE : Arrays.copyOf(f.methods, f.depth);
  }

  /** Called where an exception is made, or first seen, before any guest frame has gone. */
  void note(Object thrown) {
    if (thrown instanceof Obj o) { if (o.fields == null || !o.fields.containsKey(FRAMES)) keep(o, now()); }
    else if (thrown instanceof Throwable t && !(t instanceof Vm.Thrown)) noted.computeIfAbsent(t, k -> now());
  }

  /** Called where the engine's own failure leaves the guest: what calls it may pass on, wrap or keep any exception. */
  void failed(Throwable own) { if (!(own instanceof HostPeer)) noted.putIfAbsent(own, ENGINE); }

  /** Whether an exception that left the guest is the engine's own failure, or null for one that did not come from there. */
  Boolean failure(Throwable t) {
    if (t instanceof HostPeer) return false;
    DexMethod[] frames = noted.get(t);
    return frames == null ? null : frames == ENGINE;
  }

  /** Whether guest code was running where it was noted. */
  boolean inApp(Throwable noted) {
    DexMethod[] interpreted = this.noted.get(noted);
    if (interpreted != null && interpreted.length != 0) return true;
    for (StackTraceElement e : noted.getStackTrace()) if (compiled(e.getClassName()) != null) return true;
    return false;
  }

  /** A trace that the app set (SET), or had filled in again, takes the place of the one that was noted. */
  private void renew(Object thrown, DexMethod[] frames) {
    if (thrown instanceof Obj o) keep(o, frames);
    else noted.put((Throwable) thrown, frames);
  }

  private static StackTraceElement element(DexMethod m) {
    return new StackTraceElement(binary(m.owner.type), m.key.name, m.owner.source(), -1);
  }
  private static String binary(String type) { type = GuestDex.original(type); return type.substring(1, type.length() - 1).replace('/', '.'); }

  /** One frame of a trace, and its method where that is the app's or the kit's. */
  record Frame(StackTraceElement element, DexMethod method) {
    Frame(DexMethod m) { this(GuestStack.element(m), m); }
  }

  private StackTraceElement[] merge(StackTraceElement[] host, DexMethod[] interpreted) {
    return frames(host, interpreted).stream().map(Frame::element).toArray(StackTraceElement[]::new);
  }

  private List<Frame> frames(StackTraceElement[] host, DexMethod[] interpreted) {
    List<Frame> out = new ArrayList<>();
    int next = interpreted.length;
    for (StackTraceElement e : host) {
      if (e.getClassName().equals(INTERPRETER)) {
        if (e.getMethodName().equals("interpret") && next > 0) out.add(new Frame(interpreted[--next]));
        continue;
      }
      if (e.getClassName().startsWith("jdk.internal.reflect.")) continue;
      if (e.getClassName().equals(HOST_CODE)) { // the engine's own use of reflection, which called what is above
        while (!out.isEmpty() && REFLECTION.contains(out.get(out.size() - 1).element.getClassName())) out.remove(out.size() - 1);
        continue;
      }
      Compiled m = compiled(e.getClassName());
      if (m != null) {
        for (int at = e.getLineNumber(); at > 0 && at <= m.inlined.length; at = m.from[at - 1]) out.add(new Frame(m.inlined[at - 1]));
        if (m.method != null) out.add(new Frame(m.method));
      }
      else if (!e.getClassName().startsWith("dev.apksim.") && !e.getClassName().startsWith("java.lang.invoke.")) out.add(new Frame(e, null));
    }
    return out;
  }

  /**
   * An unsupported call names the guest methods that led to it, as suppressed exceptions. The first interpreted method that it
   * leaves says so for all, and the end of the app or the engine where there is none (null).
   */
  void where(Throwable e, DexMethod left) {
    if (!(e instanceof UnsupportedOperationException) || e.getSuppressed().length != 0) return;
    DexMethod[] running = now();
    int next = running.length;
    boolean first = left != null;
    for (StackTraceElement at : e.getStackTrace()) {
      if (at.getClassName().equals(INTERPRETER) && at.getMethodName().equals("interpret")) {
        if (first) in(e, left); // it is no longer among them
        else if (next > 0) in(e, running[--next]);
        first = false;
        continue;
      }
      Compiled m = compiled(at.getClassName());
      if (m == null) continue;
      for (int i = at.getLineNumber(); i > 0 && i <= m.inlined.length; i = m.from[i - 1]) in(e, m.inlined[i - 1]);
      if (m.method != null) in(e, m.method);
    }
    if (first) in(e, left);
  }
  private static void in(Throwable e, DexMethod m) { e.addSuppressed(new IllegalStateException("in " + m)); }

  /** Throwable.getStackTrace(). */
  StackTraceElement[] trace(Object thrown) {
    Throwable host = host(thrown);
    if (host == null) return new StackTraceElement[0];
    DexMethod[] interpreted = thrown instanceof Obj o ? o.fields == null ? null : (DexMethod[]) o.fields.get(FRAMES) : noted.get(host);
    StackTraceElement[] all = host.getStackTrace();
    if (interpreted == SET) return all; // in the app's terms already, and its package may be one of ours
    // The exception's own methods (its constructors, fillInStackTrace) are not part of a trace, as in ART's FetchStackTraceVisitor.
    StackTraceElement[] own = merge(all, interpreted == null ? NONE : interpreted);
    int from = 0;
    while (from < own.length && own(thrown, host, own[from].getClassName())) from++;
    return from == 0 ? own : Arrays.copyOfRange(own, from, own.length);
  }
  private static boolean own(Object thrown, Throwable host, String name) {
    for (Class<?> c = host.getClass(); c != Object.class; c = c.getSuperclass()) if (c.getName().equals(name)) return true;
    DexClass c = thrown instanceof Inst i ? i.cls : null;
    for (; c != null; c = c.superclass()) if (binary(c.type).equals(name)) return true;
    return false;
  }

  private static Throwable host(Object thrown) {
    return thrown instanceof Throwable t ? t : thrown instanceof Obj o && o.data instanceof Throwable t ? t : null;
  }

  /** Thread.getStackTrace(). Another thread's is a sample, as it always is. */
  StackTraceElement[] trace(Thread thread) {
    List<StackTraceElement> out = new ArrayList<>();
    if (thread == Thread.currentThread()) {
      out.add(new StackTraceElement("dalvik.system.VMStack", "getThreadStackTrace", "VMStack.java", -2));
      out.add(new StackTraceElement("java.lang.Thread", "getStackTrace", "Thread.java", -1));
      Collections.addAll(out, merge(new Throwable().getStackTrace(), now()));
    } else {
      Frames f = threads.get(thread);
      int depth = f == null ? 0 : f.depth;
      DexMethod[] methods = f == null ? NONE : f.methods;
      Collections.addAll(out, merge(thread.getStackTrace(), depth == 0 ? NONE : Arrays.copyOf(methods, Math.min(depth, methods.length))));
      out.removeIf(Objects::isNull);
    }
    return out.toArray(StackTraceElement[]::new);
  }

  /** What a StackWalker shows: the calling thread's frames from the one that asked. */
  List<Frame> walk() { return frames(new Throwable().getStackTrace(), now()); }

  /** What a test ended with: as the app sees it, or with the engine's frames where the failure is its own. */
  void report(Vm vm, Vm.Thrown t, PrintWriter out) {
    Throwable end = vm.uncaught(t);
    if (end == t) print(vm, t.value, out);
    else end.printStackTrace(out);
  }

  /** Throwable.printStackTrace(). */
  void print(Vm vm, Object thrown, PrintWriter out) {
    print(vm, thrown, out, "", "", new StackTraceElement[0], Collections.newSetFromMap(new IdentityHashMap<>()));
    out.flush();
  }

  private void print(Vm vm, Object thrown, PrintWriter out, String prefix, String caption, StackTraceElement[] outer, Set<Object> seen) {
    String text = vm.text(thrown);
    if (!seen.add(thrown)) { out.println(prefix + caption + "[CIRCULAR REFERENCE: " + text + "]"); return; }
    StackTraceElement[] trace = (StackTraceElement[]) vm.bridge.toHost(
        vm.call(thrown, "getStackTrace", "()[Ljava/lang/StackTraceElement;"), StackTraceElement[].class);
    int own = trace.length, shared = outer.length;
    while (own > 0 && shared > 0 && trace[own - 1].equals(outer[shared - 1])) { own--; shared--; }
    out.println(prefix + caption + text);
    for (int i = 0; i < own; i++) out.println(prefix + "\tat " + trace[i]);
    if (own < trace.length) out.println(prefix + "\t... " + (trace.length - own) + " more");
    for (Object s : (Object[]) vm.call(thrown, "getSuppressed", "()[Ljava/lang/Throwable;"))
      print(vm, vm.bridge.toGuest(s), out, prefix + "\t", "Suppressed: ", trace, seen);
    Object cause = vm.call(thrown, "getCause", "()Ljava/lang/Throwable;");
    if (cause != null) print(vm, cause, out, prefix, "Caused by: ", trace, seen);
  }

  static void install(HostHooks.Table t) {
    String throwable = "Ljava/lang/Throwable;", trace = "[Ljava/lang/StackTraceElement;";
    t.on(throwable, "getStackTrace()" + trace, (vm, self, a) -> vm.stack.trace(self));
    Core.Op set = Core.library(Throwable.class, throwable, "setStackTrace", "(" + trace + ")V");
    Core.Op fill = Core.library(Throwable.class, throwable, "fillInStackTrace", "()" + throwable);
    t.on(throwable, "setStackTrace(" + trace + ")V", (vm, self, a) -> { set.call(vm, self, a); vm.stack.renew(self, SET); return null; });
    t.on(throwable, "fillInStackTrace()" + throwable, (vm, self, a) -> { Object same = fill.call(vm, self, a); vm.stack.renew(self, vm.stack.now()); return same; });
    t.on(throwable, "printStackTrace()V", (vm, self, a) -> { vm.stack.print(vm, self, new PrintWriter(vm.system.err)); return null; });
    t.on(throwable, "printStackTrace(Ljava/io/PrintStream;)V", (vm, self, a) -> {
      vm.stack.print(vm, self, new PrintWriter((java.io.PrintStream) vm.bridge.toHost(a[0], java.io.PrintStream.class))); return null; });
    t.on(throwable, "printStackTrace(Ljava/io/PrintWriter;)V", (vm, self, a) -> {
      vm.stack.print(vm, self, (PrintWriter) vm.bridge.toHost(a[0], PrintWriter.class)); return null; });
  }
}
