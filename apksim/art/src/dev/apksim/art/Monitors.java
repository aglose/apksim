package dev.apksim.art;

import java.util.IdentityHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.Condition;
import java.util.concurrent.locks.ReentrantLock;

/**
 * Guest monitors. Guest objects and Class objects keep theirs. For strings, library objects and arrays there is one
 * identity table per VM: a contender takes a reference before blocking. Waiters keep theirs while the condition
 * releases the lock, so all participants always find the same monitor.
 */
final class Monitors {
  static final class Monitor extends ReentrantLock {
    private Condition changed;
    private int references; // of one in the table
    /** Only its owner asks. */
    Condition changed() { return changed != null ? changed : (changed = newCondition()); }
  }

  private final IdentityHashMap<Object, Monitor> locks = new IdentityHashMap<>();

  void enter(Object object) {
    Monitor m;
    if (object instanceof Vm.Obj o) {
      if ((m = o.monitor) == null) synchronized (o) {
        if ((m = o.monitor) == null) o.monitor = m = new Monitor();
      }
    } else if (object instanceof Vm.Type t) {
      if ((m = t.monitor) == null) synchronized (t) {
        if ((m = t.monitor) == null) t.monitor = m = new Monitor();
      }
    } else synchronized (locks) {
      m = locks.computeIfAbsent(object, k -> new Monitor());
      m.references++;
    }
    m.lock();
  }

  private Monitor find(Object object) {
    if (object instanceof Vm.Obj o) return o.monitor;
    if (object instanceof Vm.Type t) return t.monitor;
    synchronized (locks) { return locks.get(object); }
  }

  private Monitor owned(Object object) {
    Monitor m = find(object);
    if (m == null || !m.isHeldByCurrentThread()) throw new IllegalMonitorStateException();
    return m;
  }

  void exit(Object object) {
    Monitor m = owned(object);
    m.unlock();
    if (object instanceof Vm.Obj || object instanceof Vm.Type) return;
    synchronized (locks) {
      if (--m.references == 0) locks.remove(object);
    }
  }

  boolean holds(Object object) {
    Monitor m = find(object);
    return m != null && m.isHeldByCurrentThread();
  }

  static boolean handles(String key) {
    int end = key.indexOf('(');
    return handles(key.substring(0, end), key.substring(end));
  }

  static boolean handles(String name, String descriptor) {
    return switch (name) {
      case "notify", "notifyAll" -> descriptor.equals("()V");
      case "wait" -> descriptor.equals("()V") || descriptor.equals("(J)V") || descriptor.equals("(JI)V");
      default -> false;
    };
  }

  Object invoke(Object receiver, String key, Object[] words) {
    try {
      Monitor m = owned(Interpreter.identity(receiver));
      switch (key) {
        case "notify()V" -> m.changed().signal();
        case "notifyAll()V" -> m.changed().signalAll();
        default -> {
          long ms = words.length > 1 ? (long) words[1] : 0;
          int ns = words.length > 3 ? (int) words[3] : 0;
          if (ms < 0 || ns < 0 || ns > 999999) throw new IllegalArgumentException("invalid wait timeout");
          if (ms == 0 && ns == 0) m.changed().await();
          else m.changed().awaitNanos(Math.min(Long.MAX_VALUE - ns, TimeUnit.MILLISECONDS.toNanos(ms)) + ns);
        }
      }
      return null;
    } catch (InterruptedException | IllegalArgumentException | IllegalMonitorStateException e) {
      throw new Vm.Thrown(e);
    }
  }
}
