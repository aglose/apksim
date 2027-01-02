package dev.apksim.art;

import java.io.IOException;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.LinkedBlockingDeque;
import java.util.concurrent.TimeUnit;

/** A java.nio.file.WatchService over the app's own files, fed by the file system as FileObserver is ({@link FileWatch}). */
final class GuestWatch implements WatchService {
  private static final int LIMIT = 512; // events of a key that nobody reads, then it says OVERFLOW, as the JDK's does

  private final Vm vm;
  private final Map<String, Key> keys = new HashMap<>();
  private final LinkedBlockingDeque<Key> ready = new LinkedBlockingDeque<>();
  private final Key closing = new Key(null, null, Set.of());
  private volatile boolean closed;

  GuestWatch(Vm vm) {
    this.vm = vm;
    FileWatch.of(vm).services.add(this);
  }

  private record Event(WatchEvent.Kind<Object> kind, Object context, int count) implements WatchEvent<Object> {}

  final class Key implements WatchKey {
    private final Path folder;
    private final String path;
    private Set<WatchEvent.Kind<?>> kinds;
    private List<WatchEvent<?>> events = new ArrayList<>();
    private boolean valid = true, signalled;

    Key(Path folder, String path, Set<WatchEvent.Kind<?>> kinds) {
      this.folder = folder;
      this.path = path;
      this.kinds = kinds;
    }

    @SuppressWarnings("unchecked")
    private synchronized void add(WatchEvent.Kind<?> kind, Object context) {
      if (!valid || kind != StandardWatchEventKinds.OVERFLOW && !kinds.contains(kind)) return;
      int n = events.size();
      if (n > 0) {
        WatchEvent<?> last = events.get(n - 1);
        if (last.kind() == StandardWatchEventKinds.OVERFLOW || last.kind() == kind && Objects.equals(last.context(), context)) {
          events.set(n - 1, new Event((WatchEvent.Kind<Object>) last.kind(), last.context(), last.count() + 1));
          return;
        }
        if (n >= LIMIT) {
          events.clear();
          kind = StandardWatchEventKinds.OVERFLOW;
          context = null;
        }
      }
      events.add(new Event((WatchEvent.Kind<Object>) kind, context, 1));
      signal();
    }
    private void signal() {
      if (signalled) return;
      signalled = true;
      ready.add(this);
    }
    private synchronized void gone() {
      valid = false;
      signal();
    }

    @Override public synchronized boolean isValid() { return valid && !closed; }
    @Override public synchronized List<WatchEvent<?>> pollEvents() {
      List<WatchEvent<?>> all = events;
      events = new ArrayList<>();
      return all;
    }
    @Override public synchronized boolean reset() {
      if (signalled && isValid()) {
        signalled = false;
        if (!events.isEmpty()) signal();
      }
      return isValid();
    }
    @Override public void cancel() {
      synchronized (keys) { keys.remove(path, this); }
      synchronized (this) { valid = false; }
    }
    @Override public Watchable watchable() { return folder; }
  }

  Key register(Path folder, String path, WatchEvent.Kind<?>[] wanted, WatchEvent.Modifier[] how) throws IOException {
    Set<WatchEvent.Kind<?>> kinds = new HashSet<>();
    for (WatchEvent.Kind<?> kind : wanted) {
      Objects.requireNonNull(kind);
      if (kind == StandardWatchEventKinds.ENTRY_CREATE || kind == StandardWatchEventKinds.ENTRY_DELETE || kind == StandardWatchEventKinds.ENTRY_MODIFY) kinds.add(kind);
      else if (kind != StandardWatchEventKinds.OVERFLOW) throw new UnsupportedOperationException(kind.name());
    }
    if (kinds.isEmpty()) throw new IllegalArgumentException("No events to register");
    for (WatchEvent.Modifier m : how) Objects.requireNonNull(m);
    GuestFiles.Info info = vm.storage.info(path);
    if (info == null) throw new NoSuchFileException(folder.toString());
    if (!info.folder()) throw new NotDirectoryException(folder.toString());
    synchronized (keys) {
      if (closed) throw new ClosedWatchServiceException();
      Key had = keys.get(path);
      if (had != null) {
        synchronized (had) { had.kinds = kinds; }
        return had;
      }
      Key made = new Key(folder, path, kinds);
      keys.put(path, made);
      return made;
    }
  }

  /** Called with the file system locked. */
  void on(int kind, String path) {
    int slash = path.lastIndexOf('/');
    Key in, self = null;
    synchronized (keys) {
      in = keys.get(slash <= 0 ? "/" : path.substring(0, slash));
      if (kind == FileWatch.DELETE || kind == FileWatch.MOVED_FROM) self = keys.remove(path);
    }
    if (self != null) self.gone();
    WatchEvent.Kind<?> told = switch (kind) {
      case FileWatch.CREATE, FileWatch.MOVED_TO -> StandardWatchEventKinds.ENTRY_CREATE;
      case FileWatch.DELETE, FileWatch.MOVED_FROM -> StandardWatchEventKinds.ENTRY_DELETE;
      case FileWatch.MODIFY, FileWatch.ATTRIB -> StandardWatchEventKinds.ENTRY_MODIFY;
      default -> null;
    };
    if (in != null && told != null) in.add(told, in.folder.getFileSystem().getPath(path.substring(slash + 1)));
  }

  private void check() { if (closed) throw new ClosedWatchServiceException(); }

  private Key taken(Key key) {
    if (key == closing) ready.add(key); // for the next one that waits
    check();
    return key;
  }
  @Override public WatchKey poll() {
    check();
    return taken(ready.poll());
  }
  @Override public WatchKey poll(long timeout, TimeUnit unit) throws InterruptedException {
    check();
    return taken(ready.poll(timeout, unit));
  }
  @Override public WatchKey take() throws InterruptedException {
    check();
    return taken(ready.take());
  }
  @Override public void close() {
    synchronized (keys) {
      if (closed) return;
      closed = true;
      keys.clear();
    }
    FileWatch.of(vm).services.remove(this);
    ready.clear();
    ready.add(closing);
  }
}
