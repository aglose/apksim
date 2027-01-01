package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * Linux inotify over GuestFiles for translated ARM64 code. Instances live on ArmLooper descriptors so
 * read, poll, epoll, ioctl(FIONREAD), fcntl and close all follow Linux's semantics identically on macOS and Linux.
 */
final class ArmInotify implements GuestFiles.InotifyHook {
  static final int IN_ACCESS = 0x1, IN_MODIFY = 0x2, IN_ATTRIB = 0x4, IN_CLOSE_WRITE = 0x8,
      IN_CLOSE_NOWRITE = 0x10, IN_OPEN = 0x20, IN_MOVED_FROM = 0x40, IN_MOVED_TO = 0x80,
      IN_CREATE = 0x100, IN_DELETE = 0x200, IN_DELETE_SELF = 0x400, IN_MOVE_SELF = 0x800;
  static final int IN_ALL_EVENTS = 0xfff;
  static final int IN_Q_OVERFLOW = 0x4000, IN_IGNORED = 0x8000;
  static final int IN_ONLYDIR = 0x0100_0000, IN_MASK_ADD = 0x2000_0000, IN_ISDIR = 0x4000_0000, IN_ONESHOT = 0x8000_0000;
  static final int IN_NONBLOCK = 0x800, IN_CLOEXEC = 0x80000;
  private static final int MAX_QUEUED_EVENTS = 16384;

  static final class Event {
    final int wd, mask, cookie;
    final byte[] name; // padded to multiple of 16 bytes, or empty

    Event(int wd, int mask, int cookie, String filename) {
      this.wd = wd;
      this.mask = mask;
      this.cookie = cookie;
      if (filename == null || filename.isEmpty()) {
        name = new byte[0];
      } else {
        byte[] raw = filename.getBytes(StandardCharsets.UTF_8);
        int padded = (raw.length + 1 + 15) & ~15;
        name = Arrays.copyOf(raw, padded);
      }
    }

    int size() { return 16 + name.length; }
  }

  private static final class Watch {
    final int wd;
    final long nodeId;
    String path; // current canonical path of the watched node
    final boolean dir;
    int mask;
    boolean oneshot;

    Watch(int wd, long nodeId, String path, boolean dir, int mask, boolean oneshot) {
      this.wd = wd;
      this.nodeId = nodeId;
      this.path = path;
      this.dir = dir;
      this.mask = mask;
      this.oneshot = oneshot;
    }
  }

  final class Instance {
    int refs = 1; // numbers, and messages in flight
    boolean nonblocking;
    boolean cloexec;
    int nextWd = 1;
    int arrived;
    int queuedBytes;
    boolean overflowed;
    final Map<Integer, Watch> byWd = new LinkedHashMap<>();
    final Map<Long, Watch> byNode = new HashMap<>();
    final ArrayDeque<Event> queue = new ArrayDeque<>();

    Instance(boolean nonblocking, boolean cloexec) {
      this.nonblocking = nonblocking;
      this.cloexec = cloexec;
    }

    void enqueue(int wd, int mask, int cookie, String filename) {
      if (mask != IN_Q_OVERFLOW && queue.size() >= MAX_QUEUED_EVENTS) {
        if (!overflowed) {
          overflowed = true;
          Event ov = new Event(-1, IN_Q_OVERFLOW, 0, null);
          queue.addLast(ov);
          queuedBytes += ov.size();
          arrived++;
        }
        return;
      }
      Event e = new Event(wd, mask, cookie, filename);
      queue.addLast(e);
      queuedBytes += e.size();
      arrived++;
    }
  }

  private final ArmRuntime rt;
  private final ArmLooper looper;
  private final Map<Integer, Instance> instances = new HashMap<>();
  private final Set<Instance> open = new LinkedHashSet<>(); // also those that only a message holds: they still watch
  private int nextCookie = 1;

  ArmInotify(ArmRuntime rt, ArmLooper looper) {
    this.rt = rt;
    this.looper = looper;
  }

  /** Called with ArmLooper's monitor held. */
  long init(int flags, long tls) {
    if ((flags & ~(IN_NONBLOCK | IN_CLOEXEC)) != 0) return looper.error(tls, 22);
    if (open.size() >= 128) return looper.error(tls, 24);
    int fd = looper.newFd();
    Instance inst = new Instance((flags & IN_NONBLOCK) != 0, (flags & IN_CLOEXEC) != 0);
    instances.put(fd, inst);
    open.add(inst);
    rt.vm.storage.inotify = this;
    return fd;
  }

  long addWatch(int fd, String rawPath, int mask, long tls) {
    if ((mask & IN_ALL_EVENTS) == 0) return looper.error(tls, 22);
    Instance inst;
    synchronized (looper) {
      inst = instances.get(fd);
      if (inst == null) {
        boolean open = looper.known(fd) || rt.libc.files.regular(fd) || rt.libc.files.directory(fd);
        return looper.error(tls, open ? 22 : 9); // EINVAL if open non-inotify fd, else EBADF
      }
    }
    GuestFiles.WatchTarget target = rt.vm.storage.resolveForWatch(rawPath);
    if (target.errno() != 0) return looper.error(tls, target.errno());
    if ((mask & IN_ONLYDIR) != 0 && !target.dir()) return looper.error(tls, 20); // ENOTDIR
    boolean add = (mask & IN_MASK_ADD) != 0;
    boolean oneshot = (mask & IN_ONESHOT) != 0;
    int events = mask & IN_ALL_EVENTS;
    synchronized (looper) {
      if (instances.get(fd) != inst) return looper.error(tls, 9);
      Watch existing = inst.byNode.get(target.id());
      if (existing != null) {
        existing.path = target.path();
        existing.mask = add ? (existing.mask | events) : events;
        existing.oneshot = oneshot;
        return existing.wd;
      }
      int wd = inst.nextWd++;
      Watch w = new Watch(wd, target.id(), target.path(), target.dir(), events, oneshot);
      inst.byWd.put(wd, w);
      inst.byNode.put(target.id(), w);
      return wd;
    }
  }

  long rmWatch(int fd, int wd, long tls) {
    synchronized (looper) {
      Instance inst = instances.get(fd);
      if (inst == null) {
        boolean open = looper.known(fd) || rt.libc.files.regular(fd) || rt.libc.files.directory(fd);
        return looper.error(tls, open ? 22 : 9);
      }
      Watch w = inst.byWd.remove(wd);
      if (w == null) return looper.error(tls, 22);
      inst.byNode.remove(w.nodeId);
      inst.enqueue(wd, IN_IGNORED, 0, null);
      looper.notifyAll();
      return 0;
    }
  }

  boolean contains(int fd) { return instances.containsKey(fd); }

  int ready(int fd) {
    Instance inst = instances.get(fd);
    return inst != null && !inst.queue.isEmpty() ? 1 : 0;
  }

  int available(int fd) {
    Instance inst = instances.get(fd);
    return inst == null ? -1 : inst.queuedBytes;
  }

  int arrived(int fd) {
    Instance inst = instances.get(fd);
    return inst == null ? 0 : inst.arrived;
  }

  long read(int fd, long ptr, long length, long tls) {
    Instance inst = instances.get(fd);
    if (inst == null) return looper.error(tls, 9);
    while (inst.queue.isEmpty()) {
      if (inst.nonblocking) return looper.error(tls, 11);
      if (!looper.pause(Long.MAX_VALUE)) return looper.error(tls, 4);
      if (instances.get(fd) != inst) return looper.error(tls, 9);
    }
    Event first = inst.queue.peekFirst();
    if (length < first.size()) return looper.error(tls, 22); // EINVAL: buffer too small for one event
    long written = 0;
    while (!inst.queue.isEmpty()) {
      Event e = inst.queue.peekFirst();
      if (written + e.size() > length) break;
      inst.queue.removeFirst();
      inst.queuedBytes -= e.size();
      if (inst.queue.isEmpty()) inst.overflowed = false;
      rt.mem.write(ptr + written, 4, e.wd);
      rt.mem.write(ptr + written + 4, 4, e.mask);
      rt.mem.write(ptr + written + 8, 4, e.cookie);
      rt.mem.write(ptr + written + 12, 4, e.name.length);
      if (e.name.length > 0) rt.mem.put(ptr + written + 16, e.name);
      written += e.size();
    }
    return written;
  }

  long fcntl(int fd, long cmd, long arg, long tls) {
    Instance inst = instances.get(fd);
    if (inst == null) return looper.error(tls, 9);
    if (cmd == 1) return inst.cloexec ? 1 : 0;
    if (cmd == 2) { inst.cloexec = (arg & 1) != 0; return 0; }
    if (cmd == 3) return inst.nonblocking ? IN_NONBLOCK : 0;
    if (cmd == 4) { inst.nonblocking = (arg & IN_NONBLOCK) != 0; return 0; }
    return looper.error(tls, 22);
  }

  boolean close(int fd) {
    Instance inst = instances.remove(fd);
    if (inst == null) return false;
    release(inst);
    return true;
  }

  /** One more reference, for a message in flight. Null if the number is no inotify. */
  Instance share(int fd) {
    Instance inst = instances.get(fd);
    if (inst != null) inst.refs++;
    return inst;
  }

  /** Another number for an instance. */
  void install(int fd, Instance inst) {
    inst.refs++;
    instances.put(fd, inst);
  }

  void duplicate(int from, int to) { install(to, instances.get(from)); }

  /** The last reference ends its watches. */
  void release(Instance inst) {
    if (--inst.refs > 0) return;
    open.remove(inst);
    if (open.isEmpty() && rt.vm.storage.inotify == this) rt.vm.storage.inotify = null;
  }

  // ---- GuestFiles.InotifyHook callbacks (invoked while GuestFiles lock is held) ----

  private static String parentOf(String path) {
    int slash = path.lastIndexOf('/');
    return slash <= 0 ? "/" : path.substring(0, slash);
  }

  private static String baseOf(String path) {
    int slash = path.lastIndexOf('/');
    return slash < 0 ? path : path.substring(slash + 1);
  }

  private void fire(Instance inst, Watch w, int eventMask, int cookie, String filename) {
    if ((w.mask & eventMask) == 0) return;
    inst.enqueue(w.wd, eventMask, cookie, filename);
    if (w.oneshot) {
      inst.byWd.remove(w.wd);
      inst.byNode.remove(w.nodeId);
      inst.enqueue(w.wd, IN_IGNORED, 0, null);
    }
  }

  @Override public void onDeleteSelf(long nodeId) {
    synchronized (looper) {
      boolean woke = false;
      for (Instance inst : open) {
        for (Watch w : new ArrayList<>(inst.byWd.values())) {
          if (inst.byWd.get(w.wd) != w || w.nodeId != nodeId) continue;
          if ((w.mask & IN_DELETE_SELF) != 0) inst.enqueue(w.wd, IN_DELETE_SELF, 0, null);
          inst.byWd.remove(w.wd);
          inst.byNode.remove(w.nodeId);
          inst.enqueue(w.wd, IN_IGNORED, 0, null);
          woke = true;
        }
      }
      if (woke) looper.notifyAll();
    }
  }

  @Override public void onEvent(int kind, String path, long nodeId, boolean dir) {
    if (path == null) return;
    String parent = parentOf(path), name = baseOf(path);
    int dirBit = dir ? IN_ISDIR : 0;
    synchronized (looper) {
      boolean woke = false;
      for (Instance inst : open) {
        // Snapshot watches because ONESHOT or DELETE_SELF can remove a watch during iteration.
        for (Watch w : new ArrayList<>(inst.byWd.values())) {
          if (inst.byWd.get(w.wd) != w) continue;
          if (w.nodeId == nodeId) {
            if (kind == IN_DELETE) {
              if ((w.mask & IN_DELETE_SELF) != 0) inst.enqueue(w.wd, IN_DELETE_SELF, 0, null);
              inst.byWd.remove(w.wd);
              inst.byNode.remove(w.nodeId);
              inst.enqueue(w.wd, IN_IGNORED, 0, null);
              woke = true;
            } else if (kind == IN_MODIFY || kind == IN_CLOSE_WRITE || kind == IN_ATTRIB || kind == IN_OPEN || kind == IN_CLOSE_NOWRITE) {
              fire(inst, w, kind, 0, null);
              woke = true;
            }
          } else if (w.dir && w.path.equals(parent)) {
            fire(inst, w, kind | dirBit, 0, name);
            woke = true;
          }
        }
      }
      if (woke) looper.notifyAll();
    }
  }

  @Override public void onMove(String fromPath, String toPath, long nodeId, boolean dir) {
    String fromParent = parentOf(fromPath), fromName = baseOf(fromPath);
    String toParent = parentOf(toPath), toName = baseOf(toPath);
    int dirBit = dir ? IN_ISDIR : 0;
    synchronized (looper) {
      int cookie = nextCookie++;
      if (nextCookie == 0) nextCookie = 1;
      boolean woke = false;
      for (Instance inst : open) {
        List<Watch> snapshot = new ArrayList<>(inst.byWd.values());
        // Linux always queues IN_MOVED_FROM before IN_MOVED_TO so listeners see the matching cookie in order.
        for (Watch w : snapshot) {
          if (inst.byWd.get(w.wd) != w) continue;
          if (w.dir && w.path.equals(fromParent)) {
            fire(inst, w, IN_MOVED_FROM | dirBit, cookie, fromName);
            woke = true;
          }
        }
        for (Watch w : snapshot) {
          if (inst.byWd.get(w.wd) != w) continue;
          if (w.dir && w.path.equals(toParent)) {
            fire(inst, w, IN_MOVED_TO | dirBit, cookie, toName);
            woke = true;
          }
        }
        for (Watch w : snapshot) {
          if (inst.byWd.get(w.wd) != w) continue;
          if (w.nodeId == nodeId) {
            w.path = toPath;
            fire(inst, w, IN_MOVE_SELF, 0, null);
            woke = true;
          } else if (w.dir && w.path.startsWith(fromPath + "/")) {
            w.path = toPath + w.path.substring(fromPath.length());
          }
        }
      }
      if (woke) looper.notifyAll();
    }
  }
}
