package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.LinkedBlockingQueue;

/** android.os.FileObserver: tells an app what happens to its files, on a thread of its own, in order. */
final class FileWatch {
  static final String TYPE = "Landroid/os/FileObserver;";
  static final int ACCESS = 1, MODIFY = 2, ATTRIB = 4, CLOSE_WRITE = 8, CLOSE_NOWRITE = 0x10, OPEN = 0x20, MOVED_FROM = 0x40, MOVED_TO = 0x80,
      CREATE = 0x100, DELETE = 0x200, DELETE_SELF = 0x400, MOVE_SELF = 0x800, ALL = 0xfff;

  private static final class Watch {
    final List<String> paths = new ArrayList<>();
    List<String> live = List.of(); // the paths that were there at the start, which is what a phone follows
    final int mask;
    Watch(int mask) { this.mask = mask; }
  }
  private record Event(Obj observer, int kind, String name) {}

  private final Vm vm;
  private final List<Obj> active = new CopyOnWriteArrayList<>();
  private final LinkedBlockingQueue<Event> queue = new LinkedBlockingQueue<>();
  final List<GuestWatch> services = new CopyOnWriteArrayList<>(); // java.nio's
  private Event last;
  private boolean running;
  private FileWatch(Vm vm) { this.vm = vm; }

  static FileWatch of(Vm vm) {
    FileWatch all = vm.state(FileWatch.class, FileWatch::new);
    vm.storage.watch = all;
    return all;
  }

  static Object invoke(Vm vm, Obj self, String method, Object[] a) {
    if (method.startsWith("<init>(")) {
      Watch w = new Watch(a.length > 1 ? (int) a[1] : ALL);
      if (method.startsWith("<init>(Ljava/util/List;")) for (Object o : (List<?>) Interpreter.identity(a[0])) w.paths.add(path(vm, o));
      else w.paths.add(path(vm, a[0]));
      self.data = w;
      return null;
    }
    FileWatch all = of(vm);
    switch (method) {
      case "startWatching()V" -> all.start(self);
      case "stopWatching()V", "finalize()V" -> all.active.removeIf(o -> o == self);
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static String path(Vm vm, Object o) {
    if (o == null) throw new Vm.Thrown(new NullPointerException("path"));
    return GuestFiles.real(o instanceof String s ? s : vm.storage.pathOf(o));
  }

  private synchronized void start(Obj self) {
    if (active.stream().anyMatch(o -> o == self)) return;
    Watch w = (Watch) self.data;
    w.live = w.paths.stream().filter(vm.storage::present).toList();
    active.add(self);
    if (running) return;
    running = true;
    Obj t = vm.allocate("Ljava/lang/Thread;");
    vm.call(t, "<init>", "(Ljava/lang/Runnable;Ljava/lang/String;)V", Loopers.task(this::run), "FileObserver");
    vm.call(t, "setDaemon", "(Z)V", 1);
    vm.call(t, "start", "()V");
  }

  private void run() {
    try {
      while (true) {
        Event e = queue.take();
        synchronized (queue) { if (last == e) last = null; }
        if (active.contains(e.observer)) vm.call(e.observer, "onEvent", "(ILjava/lang/String;)V", e.kind, e.name);
      }
    } catch (InterruptedException e) { /* the app ends */ }
  }

  /** Called with the file system locked, so events keep the order of what happened. */
  void on(int kind, String path) {
    for (GuestWatch service : services) service.on(kind, path);
    if (active.isEmpty()) return;
    int slash = path.lastIndexOf('/');
    String folder = slash <= 0 ? "/" : path.substring(0, slash);
    for (Obj o : active) {
      Watch w = (Watch) o.data;
      for (String p : w.live) {
        String name;
        int seen = kind;
        if (p.equals(path)) {
          name = null;
          if (kind == CREATE || kind == MOVED_TO) continue;
          if (kind == DELETE) seen = DELETE_SELF;
          if (kind == MOVED_FROM) seen = MOVE_SELF;
        } else if (p.equals(folder)) name = path.substring(slash + 1);
        else continue;
        if ((w.mask & seen) == 0) continue;
        Event e = new Event(o, seen, name);
        synchronized (queue) {
          if (last != null && last.observer == o && last.kind == seen && java.util.Objects.equals(last.name, name)) continue; // not read yet
          queue.add(last = e);
        }
      }
    }
  }
}
