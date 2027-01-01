package faults;

import java.lang.reflect.InvocationTargetException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.TreeSet;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.FutureTask;

/**
 * What a phone does when something ends or is missing. FaultsTest compares each answer with faults.txt, which build.sh
 * writes by running this on a JVM. MissingLib and MissingFace are compiled and then left out, on the JVM and in the DEX.
 */
public class Faults {
  static final int BIG = Integer.parseInt("2147483647");
  static volatile Object sink;

  /** A signal that waits up to three seconds, so that a deadlock is an answer and not a hang. */
  static class Signal {
    private boolean set;
    synchronized void set() { set = true; notifyAll(); }
    synchronized String await() {
      long end = System.nanoTime() + 3_000_000_000L;
      try { while (!set && System.nanoTime() < end) wait(100); } catch (InterruptedException e) { return "interrupted"; }
      return set ? "ok" : "BLOCKED";
    }
  }

  // Virtual and super calls check no initialization, so the worker runs while the initializer waits for it.
  static class Virtual extends Thread {
    final Signal done = new Signal();
    static final String result;
    static { Virtual v = new Virtual(); v.start(); result = v.done.await(); }
    void work() { done.set(); }
    @Override public void run() { work(); }
  }

  static class Quiet extends Thread { @Override public void run() { if (sink == this) throw new IllegalStateException(); } }
  static class Super extends Quiet {
    final Signal done = new Signal();
    static final String result;
    static { Super s = new Super(); s.start(); result = s.done.await(); }
    @Override public void run() { super.run(); done.set(); }
  }

  /** A static call does check: this thread has to wait for the initializer. */
  static class Static {
    static final List<String> order = new ArrayList<>();
    static { new Thread(() -> { touch(); }).start(); try { Thread.sleep(100); } catch (InterruptedException e) {} synchronized (Faults.class) { order.add("initialized"); } }
    static void touch() { synchronized (Faults.class) { order.add("used"); Faults.class.notifyAll(); } }
  }

  static String initializers() throws InterruptedException {
    String s = Virtual.result + " " + Super.result;
    synchronized (Faults.class) {
      // The class is initialized under this lock: its other thread is held back by the initializer, not by us.
      s += " " + Static.order.size();
      long end = System.nanoTime() + 3_000_000_000L;
      while (Static.order.size() < 2 && System.nanoTime() < end) Faults.class.wait(100);
      return s + Static.order;
    }
  }

  static String array(int kind) {
    try {
      switch (kind) {
        case 0: sink = new long[BIG]; break;
        case 1: sink = new Object[BIG]; break;
        case 2: sink = new int[BIG][]; break;
        default: sink = new ArrayList<Object>(BIG);
      }
      return "made";
    } catch (OutOfMemoryError e) { return "caught"; }
  }

  static void allocate(StringBuilder s) { try { sink = new long[BIG]; } finally { s.append("finally "); } }

  static String memory() {
    StringBuilder s = new StringBuilder();
    for (int i = 0; i < 4; i++) s.append(array(i)).append(' ');
    try { allocate(s); } catch (Throwable t) { s.append(t instanceof OutOfMemoryError); }
    return s.toString();
  }

  static class Child extends MissingLib { int v() { return 1; } }
  static class Grandchild extends Child {}
  static class Face implements MissingFace { int v() { return 2; } }
  interface Wide extends MissingFace {}
  static class Deep implements Wide { int v() { return 3; } }
  static class Present { static int n = 4; }

  static String construct(int kind) {
    try {
      switch (kind) {
        case 0: return "" + new Child().v();
        case 1: return "" + new Grandchild().v();
        case 2: return "" + new Face().v();
        case 3: return "" + new Deep().v();
        default: return "" + Present.n;
      }
    } catch (LinkageError e) { return e.getClass().getSimpleName(); }
  }

  static String find(String name, boolean init) {
    try { return Class.forName("faults.Faults$" + name, init, Faults.class.getClassLoader()).getSimpleName(); }
    catch (Throwable t) { return t.getClass().getSimpleName(); }
  }

  static String libraries() {
    StringBuilder s = new StringBuilder();
    for (int n = 0; n < 2; n++) for (int i = 0; i < 5; i++) s.append(construct(i)).append(' ');
    for (String c : new String[]{"Child", "Grandchild", "Face", "Wide", "Deep", "Present", "None"}) s.append(find(c, true)).append(' ').append(find(c, false)).append(' ');
    return s.toString();
  }

  static String ended() throws InterruptedException {
    Thread t = new Thread(() -> { try { Thread.sleep(200); } catch (InterruptedException e) {} });
    t.start();
    long start = System.nanoTime();
    synchronized (t) {
      while (t.isAlive()) {
        t.wait(3000);
        if (System.nanoTime() - start > 2_500_000_000L) return "NOT NOTIFIED";
      }
    }
    return "ok " + t.getState() + t.isAlive() + (t.getThreadGroup() == null);
  }

  static class Broken {
    static { if (BIG > 0) throw new IllegalStateException("broken"); }
    static int call() { return 1; }
  }
  static class BrokenToo extends Exception {
    static final int n = Integer.parseInt("none");
    BrokenToo() {}
  }
  static class Called {
    final String text;
    Called(String text) { this.text = text; if (text != null) text.charAt(9); }
    int length(int add) { return text.length() + add; }
    static int divide(int by) { return BIG / by; }
  }

  /** What a call by reflection throws, and the methods at the top of the traces. */
  static String invoke(String type, String name, Object receiver, Object... args) {
    try {
      Class<?> c = Class.forName("faults.Faults$" + type, false, Faults.class.getClassLoader());
      Class<?>[] params = type.equals("Called") ? new Class<?>[]{name == null ? String.class : int.class} : new Class<?>[0];
      return "" + (name == null ? c.getDeclaredConstructor(params).newInstance(args) : c.getDeclaredMethod(name, params).invoke(receiver, args));
    } catch (InvocationTargetException e) { return "wrapped " + e.getCause().getClass().getSimpleName() + traced(e.getCause()); }
    catch (Throwable t) { return t.getClass().getSimpleName() + (t instanceof LinkageError ? " of " + t.getCause().getClass().getSimpleName() : "") + traced(t); }
  }

  private static String traced(Throwable t) {
    StringBuilder s = new StringBuilder("(");
    for (StackTraceElement e : t.getStackTrace()) if (e.getClassName().startsWith("faults.")) {
      s.append(e.getMethodName());
      if (e.getMethodName().equals("invoke")) break;
      s.append(' ');
    }
    return s.append(')').toString();
  }

  static String reflection() {
    Called none = new Called(null);
    return String.join(" | ",
        invoke("Called", "length", none, 1), invoke("Called", "divide", null, 0), invoke("Called", null, null, "short"), // its own
        invoke("Called", "length", null, 1), invoke("Called", "length", "text", 1), // no such receiver
        invoke("Called", "length", none, "1"), invoke("Called", "length", none, (Object) null), invoke("Called", null, null, 1), // nor argument
        invoke("Called", "length", none), invoke("Called", "length", none, 1, 2), invoke("Called", null, null),
        invoke("Broken", "call", null), invoke("Broken", "call", null), invoke("BrokenToo", null, null), invoke("BrokenToo", null, null));
  }

  /** A call that Java code makes for the app, and may wrap or keep what it throws. Only FaultsTest asks, for a call of its own. */
  static String inside(int how, Runnable call) {
    try {
      switch (how) {
        case 0: Arrays.asList(1).forEach(one -> call.run()); break;
        case 1: new TreeSet<Object>((a, b) -> { call.run(); return 0; }).add(1); break;
        case 2: FutureTask<Object> task = new FutureTask<>(call, null); task.run(); task.get(); break;
        case 3: CompletableFuture.runAsync(call).join(); break;
        default: CompletableFuture.runAsync(call).handle((none, thrown) -> none).join();
      }
      return "kept";
    } catch (Throwable t) { return t.getClass().getSimpleName() + (t.getCause() == null ? "" : " of " + t.getCause().getClass().getSimpleName()); }
  }

  public static String run(int part) throws Exception {
    switch (part) {
      case 0: return initializers();
      case 1: return memory();
      case 2: return libraries();
      case 3: return ended();
      default: return reflection();
    }
  }

  public static void main(String[] args) throws Exception { for (int i = 0; i < 5; i++) System.out.println(run(i)); }
}
