package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

/** The calls below android.system.Os (art/kit), on the guest's files, pipes and process. A negative number is an error's. */
final class GuestOs {
  static final String OS = "Landroid/system/Os;";
  private static final String S = "Ljava/lang/String;", FD = "Ljava/io/FileDescriptor;";
  private static final int PERM = 1, NOENT = 2, SRCH = 3, INTR = 4, IO = 5, BIG = 7, BADF = 9, AGAIN = 11, ACCES = 13, EXIST = 17, NOTDIR = 20, ISDIR = 21, INVAL = 22,
      MFILE = 24, FBIG = 27, NOSPC = 28, SPIPE = 29, PIPE = 32, RANGE = 34, NAMETOOLONG = 36, NOTEMPTY = 39, LOOP = 40,
      NODATA = 61, OPNOTSUPP = 95;
  private static final int WRONLY = 1, RDWR = 2, CREAT = 0100, EXCL = 0200, TRUNC = 01000, APPEND = 02000, NONBLOCK = 04000, DIRECTORY = 040000, NOFOLLOW = 0100000;
  private static final int F_DUPFD = 0, F_GETFD = 1, F_SETFD = 2, F_GETFL = 3, F_SETFL = 4, F_DUPFD_CLOEXEC = 1030, F_GET_SEALS = 1034;
  private int mask = 077;
  private final java.util.Map<Object, Boolean> cloexecFlags = java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());

  /** An open folder, which can be asked about and synced but not read. */
  private static final class Folder implements Descriptors.End {
    final String path;
    private boolean open = true;
    Folder(String path) { this.path = path; }
    @Override public boolean open() { return open; }
    @Override public int available() { return 0; }
    @Override public Descriptors.End copy() { return new Folder(path); }
    @Override public void close() { open = false; }
  }

  private static int number(IOException e) {
    String m = String.valueOf(e.getMessage());
    if (e instanceof Descriptors.WouldBlock) return -AGAIN;
    if (e instanceof java.io.InterruptedIOException) return -INTR;
    if (m.contains("ENOSPC")) return -NOSPC;
    if (m.contains("EPIPE")) return -PIPE;
    if (m.contains("ENOENT")) return -NOENT;
    if (m.contains("EACCES")) return -ACCES;
    if (m.contains("EISDIR")) return -ISDIR;
    if (m.contains("Closed")) return -BADF;
    return -IO;
  }

  /** Arguments by word: a long takes two places. */
  static Object call(Vm vm, String key, Object[] a) {
    GuestFiles files = vm.storage;
    try {
      return switch (key) {
        case "open(" + S + "II" + FD + ")I" -> open(vm, (String) a[0], (int) a[1], (int) a[2], (Obj) a[3]);
        case "make(" + S + "I)I" -> {
          String path = (String) a[0];
          int refused = fresh(files, path);
          if (refused != 0) yield refused;
          if (!files.create(path, true)) yield -ACCES;
          files.mode(path, (int) a[1] & ~of(vm).mask);
          yield 0;
        }
        case "delete(" + S + ")I" -> {
          GuestFiles.Info i = files.info((String) a[0]);
          if (i == null) yield -NOENT;
          if (files.remove((String) a[0])) yield 0;
          yield !files.mayWrite((String) a[0]) ? -ACCES : -NOTEMPTY;
        }
        case "move(" + S + S + ")I" -> {
          String from = (String) a[0], to = (String) a[1];
          GuestFiles.Info source = files.info(from), target = files.info(to);
          if (source == null) yield -NOENT;
          if (files.move(from, to)) yield 0;
          if (!files.mayWrite(from) || !files.mayWrite(to)) yield -ACCES;
          if (target != null) yield source.folder() != target.folder() ? target.folder() ? -ISDIR : -NOTDIR : -NOTEMPTY;
          yield GuestFiles.real(to).startsWith(GuestFiles.real(from) + "/") ? -INVAL : -NOENT;
        }
        case "allowed(" + S + "I)I" -> {
          GuestFiles.Info i = files.info((String) a[0]);
          if (i == null) yield -NOENT;
          int wanted = (int) a[1], has = i.own() ? i.mode() >> 6 : i.mode();
          yield (wanted & ~has & 7) == 0 ? 0 : -ACCES;
        }
        case "permissions(" + S + FD + "I)I" -> {
          if (a[1] != null) {
            Object fd = open(a[1]);
            if (fd == null) yield -BADF;
            if (fd instanceof Folder f) yield files.mode(f.path, (int) a[2]) ? 0 : -PERM;
            yield fd instanceof GuestFiles.Cursor c && files.mode(c, (int) a[2]) ? 0 : -PERM;
          }
          yield files.info((String) a[0]) == null ? -NOENT : files.mode((String) a[0], (int) a[2]) ? 0 : -PERM;
        }
        case "attribute(" + S + S + S + "[BI[Ljava/lang/Object;)I" ->
            attribute(files, (String) a[0], (String) a[1], true, null, (String) a[2], (byte[]) a[3], (int) a[4], (Object[]) a[5]);
        case "status(" + S + FD + "[JZ)I" -> status(vm, (String) a[0], a[1], (long[]) a[2], (int) a[3] != 0);
        case "doSymlink(" + S + S + ")I" -> files.symlink((String) a[0], (String) a[1]);
        case "doMkfifo(" + S + "I)I" -> files.mkfifo((String) a[0], (int) a[1] & ~of(vm).mask);
        case "transfer(" + FD + "[BIIJZ)I" -> transfer(vm, a[0], (byte[]) a[1], (int) a[2], (int) a[3], (long) a[4], (int) a[6] != 0);
        case "seek(" + FD + "JI)J" -> {
          Object fd = open(a[0]);
          if (fd == null) yield (long) -BADF;
          if (!(fd instanceof GuestFiles.Cursor c)) yield (long) -SPIPE;
          synchronized (c.lock()) {
            long from = switch ((int) a[3]) { case 0 -> 0; case 1 -> c.place[0]; case 2 -> c.size(); default -> Long.MIN_VALUE; };
            long next = from + (long) a[1];
            if (from < 0 || next < 0 || next > Integer.MAX_VALUE) yield (long) -INVAL;
            c.place[0] = (int) next;
            yield next;
          }
        }
        case "resize(" + FD + "JZ)I" -> {
          Object fd = open(a[0]);
          if (fd == null) yield -BADF;
          if (!(fd instanceof GuestFiles.Cursor c) || !c.write) yield (int) a[3] != 0 ? -BADF : -INVAL;
          long size = (long) a[1];
          if (size < 0) yield -INVAL;
          synchronized (c.lock()) {
            if ((int) a[3] != 0 && size <= c.size()) yield 0;
            if (size > GuestFiles.LIMIT) yield (int) a[3] != 0 ? -NOSPC : -FBIG;
            int at = c.place[0]; // ftruncate leaves the position alone
            c.resize(size);
            c.place[0] = at;
          }
          yield 0;
        }
        case "state(" + FD + "I)I" -> state(open(a[0]), (int) a[1]);
        case "copy(" + FD + FD + ")I" -> {
          Object fd = openOf(a[0]);
          if (fd == null) yield -BADF;
          ((Obj) a[1]).data = fd instanceof GuestFiles.Cursor c ? files.cursor(c) : fd instanceof Descriptors.End end ? end.copy() : fd;
          yield 0;
        }
        case "doDup2(" + FD + "I)" + FD -> {
          int number = (int) a[1];
          if (number < 0 || number >= FdNumbers.LIMIT) yield null;
          Object fd = openOf(a[0]);
          if (fd == null) yield null;
          Object src = a[0] instanceof Descriptors.Handle h ? h.owner : fd;
          Descriptors.Fd dup = Descriptors.of(vm).registerJavaDup(vm, src, number, 0, false);
          yield dup == null ? null : dup.handle();
        }
        case "fcntl(" + FD + "II)I" -> fcntl(vm, a[0], (int) a[1], (int) a[2]);
        case "doMmap(JJII" + FD + "J)J" -> GuestMemory.of(vm).mmap(vm, (long) a[0], (long) a[2], (int) a[4], (int) a[5], a[6], (long) a[7]);
        case "doMunmap(JJ)I" -> GuestMemory.of(vm).munmap((long) a[0], (long) a[2]);
        case "doMsync(JJI)I" -> GuestMemory.of(vm).msync((long) a[0], (long) a[2], (int) a[4]);
        case "doMlock(JJ)I" -> GuestMemory.of(vm).mlock((long) a[0], (long) a[2]);
        case "doMunlock(JJ)I" -> GuestMemory.of(vm).munlock((long) a[0], (long) a[2]);
        case "doMincore(JJ[B)I" -> GuestMemory.of(vm).mincore((long) a[0], (long) a[2], (byte[]) a[4]);
        case "pipe(" + FD + FD + ")I" -> {
          Descriptors.End[] ends = Descriptors.pipe();
          ((Obj) a[0]).data = ends[0];
          ((Obj) a[1]).data = ends[1];
          yield 0;
        }
        case "memory(" + FD + ")I" -> { ((Obj) a[0]).data = files.unnamed(); yield 0; }
        case "end(" + FD + ")I" -> {
          if (a[0] instanceof Descriptors.Handle h) yield Descriptors.close(vm, h.owner) ? 0 : -BADF;
          Object fd = openOf(a[0]);
          if (fd == null) yield -BADF;
          // Standard descriptors stay valid for the lifetime of the JVM process.
          if (fd instanceof String) yield 0;
          if (fd instanceof java.io.Closeable c) c.close();
          ((Obj) a[0]).data = "";
          yield 0;
        }
        case "flags(" + FD + ")I" -> {
          Object fd = openOf(a[0]);
          if (fd == null) yield -BADF;
          if (fd instanceof GuestFiles.Cursor c) yield (c.status.enabled ? APPEND : 0) | (c.write ? c.read ? RDWR : WRONLY : 0);
          if (fd instanceof Descriptors.Source source) yield source.nonblocking() ? NONBLOCK : 0;
          if (fd instanceof Descriptors.Sink sink) yield WRONLY | (sink.nonblocking() ? NONBLOCK : 0);
          if (fd instanceof Descriptors.Duplex duplex) yield RDWR | (duplex.nonblocking() ? NONBLOCK : 0);
          if (fd instanceof Descriptors.SharedBlock) yield RDWR;
          yield "out".equals(fd) || "err".equals(fd) ? WRONLY : 0;
        }
        case "setFlags(" + FD + "I)I" -> {
          Object fd = openOf(a[0]);
          if (fd == null) yield -BADF;
          int flags = (int) a[1];
          if (fd instanceof Descriptors.Source source) source.nonblocking((flags & NONBLOCK) != 0);
          else if (fd instanceof Descriptors.Sink sink) sink.nonblocking((flags & NONBLOCK) != 0);
          else if (fd instanceof Descriptors.Duplex duplex) duplex.nonblocking((flags & NONBLOCK) != 0);
          else if (fd instanceof GuestFiles.Cursor c) c.status.enabled = (flags & APPEND) != 0;
          else yield -INVAL;
          yield 0;
        }
        case "link(" + S + ")" + S -> {
          String raw = (String) a[0];
          String sym = files.readlink(raw);
          if (sym != null) yield sym;
          String link = GuestFiles.real(raw);
          if (!link.matches("/proc/(self|" + Processes.pid() + ")/fd/\\d{1,9}")) yield null;
          Descriptors.Fd fd = Descriptors.of(vm).get(Integer.parseInt(link.substring(link.lastIndexOf('/') + 1)));
          yield fd == null ? null : fd.path;
        }
        case "configuration(I)J" -> ArmLibc.configuration((int) a[0]);
        case "variable(" + S + S + "Z)" + S -> {
          if ((int) a[2] != 0) vm.system.variable((String) a[0], (String) a[1]);
          yield vm.system.variable((String) a[0]);
        }
        case "variables()[" + S -> vm.system.variables().entrySet().stream().map(e -> e.getKey() + "=" + e.getValue()).toArray(String[]::new);
        case "names()[" + S -> new String[]{"Linux", "localhost", "6.6.0-android15", "#1 SMP PREEMPT", vm.natives.abi().equals("arm64-v8a") ? "aarch64" : "x86_64"};
        case "signal(II)I" -> {
          int pid = (int) a[0], signal = (int) a[1];
          if (signal < 0 || signal > 64) yield -INVAL;
          if (pid != Processes.pid() && pid != 0) yield pid == 1 ? -PERM : -SRCH;
          if (signal == 0) yield 0;
          if (signal != 9 && signal != 15 && signal != 6) throw new UnsupportedOperationException("android.system.Os.kill with signal " + signal);
          vm.call(vm.runtime, "halt", "(I)V", 128 + signal);
          yield 0;
        }
        case "getpid()I" -> Processes.pid();
        case "gettid()I" -> vm.threads.tid();
        case "getuid()I" -> Processes.UID;
        case "mask(I)V" -> { of(vm).mask = (int) a[0]; yield null; }
        default -> throw new UnsupportedOperationException(OS + "." + key);
      };
    } catch (IOException e) {
      int error = number(e);
      return key.endsWith("J") ? (Object) (long) error : (Object) error;
    }
  }

  private static GuestOs of(Vm vm) { return vm.state(GuestOs.class, v -> new GuestOs()); }

  /** What the descriptor stands for, or null when it is closed. */
  static Object openOf(Object fd) {
    if (fd instanceof Descriptors.Handle h) {
      if (h.owner.closed) return null;
      if (h.owner.file != null && h.owner.file.data instanceof GuestFiles.Cursor c) return c.open() ? c : null;
      if (h.owner.input != null) return h.owner.input.open() ? h.owner.input : null;
    }
    Object data = fd == null ? null : ((Obj) fd).data;
    if (data instanceof GuestFiles.Cursor c) return c.open() ? c : null;
    if (data instanceof Descriptors.End e) return e.open() ? e : null;
    return "in".equals(data) || "out".equals(data) || "err".equals(data) ? data : null;
  }

  private static Object open(Object fd) { return openOf(fd); }

  private static int fcntl(Vm vm, Object descriptor, int command, int arg) throws IOException {
    Object fd = openOf(descriptor);
    if (fd == null) return -BADF;
    switch (command) {
      case F_DUPFD, F_DUPFD_CLOEXEC -> {
        if (arg < 0 || arg >= FdNumbers.LIMIT) return -INVAL;
        Object src = descriptor instanceof Descriptors.Handle h ? h.owner : fd;
        Descriptors.Fd dup = Descriptors.of(vm).registerJavaDup(vm, src, -1, arg, command == F_DUPFD_CLOEXEC);
        return dup == null ? -BADF : dup.number;
      }
      case F_GETFD -> {
        if (descriptor instanceof Descriptors.Handle h) return h.owner.cloexec ? 1 : 0;
        return Boolean.TRUE.equals(of(vm).cloexecFlags.get(descriptor)) ? 1 : 0;
      }
      case F_SETFD -> {
        boolean ce = (arg & 1) != 0;
        if (descriptor instanceof Descriptors.Handle h) {
          h.owner.cloexec = ce;
          FdNumbers numbers = FdNumbers.of(vm);
          if (numbers.cloexec(h.owner.number) != null) numbers.cloexec(h.owner.number, ce); // native code asks there
          if (h.owner.description != null) {
            h.owner.description.flags = (h.owner.description.flags & ~0x80000) | (ce ? 0x80000 : 0);
          }
        } else {
          of(vm).cloexecFlags.put(descriptor, ce);
        }
        return 0;
      }
      case F_GET_SEALS -> {
        if (fd instanceof Descriptors.SharedBlock sb) return sb.seals();
        return -INVAL;
      }
      default -> { return -INVAL; }
    }
  }

  private static int fresh(GuestFiles files, String path) {
    if (files.lstatInfo(path) != null) return -EXIST;
    String real = GuestFiles.real(path);
    GuestFiles.Info parent = files.info(real.lastIndexOf('/') <= 0 ? "/" : real.substring(0, real.lastIndexOf('/')));
    return parent == null ? -NOENT : !parent.folder() ? -NOTDIR : files.mayWrite(path) ? 0 : -ACCES;
  }

  private static int open(Vm vm, String path, int flags, int mode, Obj into) throws IOException {
    GuestFiles files = vm.storage;
    int access = flags & 3;
    boolean create = (flags & CREAT) != 0;
    boolean excl = (flags & EXCL) != 0;
    boolean nofollow = (flags & NOFOLLOW) != 0;
    if (nofollow || (create && excl)) {
      GuestFiles.Resolved check = files.resolvePath(path, false);
      if (check.errno() != 0 && check.errno() != NOENT) return -check.errno();
      if (check.errno() == 0 && check.node() != null) {
        if (create && excl) return -EXIST;
        if (nofollow && check.node().target != null) return -LOOP;
      }
    }
    GuestFiles.Resolved resolved = files.resolvePath(path, true);
    if (resolved.errno() != 0 && resolved.errno() != NOENT) return -resolved.errno();
    GuestFiles.Info info = resolved.node() == null ? null : files.info(resolved.path(), false);
    if (info == null) {
      if (!create) return -NOENT;
      int refused = fresh(files, resolved.path());
      if (refused != 0) return refused;
      if (!files.create(resolved.path(), false)) return -ACCES;
    } else if (create && excl) return -EXIST;
    else if (info.folder()) {
      if (access != 0 || create) return -ISDIR;
      into.data = new Folder(resolved.path());
      return 0;
    } else if ((flags & DIRECTORY) != 0) return -NOTDIR;
    if (resolved.node() != null && resolved.node().fifo) {
      Descriptors.Pipe pipe = resolved.node().fifoPipe();
      into.data = access == WRONLY ? new Descriptors.Sink(pipe)
          : access == RDWR ? new Descriptors.Duplex(pipe)
          : new Descriptors.Source(pipe);
      return 0;
    }
    // The mode of a new file says nothing about this first descriptor.
    GuestFiles.Cursor c = files.cursor(resolved.path(), access != 0, (flags & APPEND) != 0, access != 0 && (flags & TRUNC) != 0);
    if (info == null) files.mode(resolved.path(), mode & ~of(vm).mask);
    c.read = access != WRONLY;
    into.data = c;
    return 0;
  }

  /** The same per-node user attributes as the guest NIO view. The simulator reserves user.apksim.*. */
  static int attribute(GuestFiles files, String op, String path, boolean follow, GuestFiles.Cursor cursor,
                       String name, byte[] value, int flags, Object[] out) {
    synchronized (files) {
      GuestFiles.Node node;
      if (cursor != null) {
        // A descriptor still refers to the same node after rename, unlink or path reuse.
        node = cursor.node();
        if (node == null) return -BADF;
        path = cursor.path;
      } else {
        GuestFiles.Resolved resolved = files.resolvePath(path, follow);
        if (resolved.errno() != 0) return -resolved.errno();
        node = resolved.node();
        if (node == null) return -NOENT;
        path = resolved.path();
      }
      if (!files.localAttributes(path)) return -OPNOTSUPP;
      if (op.equals("listxattr")) {
        out[0] = files.listAttrs(node).stream().filter(n -> !n.startsWith("apksim."))
            .map(n -> "user." + n).toArray(String[]::new);
        return 0;
      }
      boolean get = op.equals("getxattr"), set = op.equals("setxattr");
      if (!get && !set && !op.equals("removexattr")) return -INVAL;
      if ((flags & ~3) != 0) return -INVAL;
      if (name.isEmpty() || name.getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 255) return -RANGE;
      if (name.startsWith("user.apksim.")) return set ? -PERM : -NODATA;
      if (name.startsWith("trusted.") || name.startsWith("security.")) return get ? -NODATA : -PERM;
      if (!name.startsWith("user.")) return -OPNOTSUPP;
      String key = name.substring(5);
      if (key.isEmpty() || key.indexOf(0) >= 0) return -INVAL;
      GuestFiles.Info info = files.describe(path, node);
      if (!info.folder() && info.kind() != 0100000) return get ? -NODATA : -PERM;
      if (get) {
        if ((info.mode() & (info.own() ? 0400 : 0004)) == 0) return -ACCES;
        out[0] = files.getAttr(node, key);
        return out[0] == null ? -NODATA : 0;
      }
      if (!info.own() || path != null && !files.mayWrite(path) || (info.mode() & 0200) == 0) return -ACCES;
      boolean present = files.getAttr(node, key) != null;
      if (!present && (!set || (flags & 2) != 0)) return -NODATA;
      if (present && (flags & 1) != 0) return -EXIST;
      if (set && value.length > GuestFiles.MAX_XATTR_VALUE) return -BIG;
      return files.setAttr(node, key, set ? value : null) ? 0 : -NOSPC;
    }
  }

  private static int status(Vm vm, String path, Object descriptor, long[] out, boolean follow) {
    GuestFiles files = vm.storage;
    GuestFiles.Info i;
    if (descriptor == null) {
      if (path == null) return -BADF;
      GuestFiles.Resolved r = files.resolvePath(path, follow);
      if (r.errno() != 0) return -r.errno();
      if (r.node() == null) return -NOENT;
      i = files.info(r.path(), false);
      if (i == null) return -NOENT;
    } else {
      Object fd = openOf(descriptor);
      if (fd == null) return -BADF;
      if (fd instanceof GuestFiles.Cursor c) i = files.info(c);
      else if (fd instanceof Folder f) i = files.info(f.path);
      else if (fd instanceof GuestFiles.DeviceInput device) i = files.info(device.path);
      else if (fd instanceof Descriptors.SharedBlock sb) {
        out[0] = 64768;
        out[1] = Integer.toUnsignedLong(System.identityHashCode(sb.region)) | 1L;
        out[2] = 0100600;
        out[3] = Processes.UID;
        out[4] = sb.size();
        out[8] = 1;
        return 0;
      } else {
        out[2] = (fd instanceof String ? 0020000 : 0010000) | 0600; // a character device or a pipe
        out[3] = Processes.UID;
        out[8] = 1;
        return 0;
      }
      if (i == null) return -BADF;
    }
    out[0] = 64768;
    out[1] = i.id();
    out[2] = i.kind() | i.mode();
    out[3] = i.own() ? Processes.uid(vm) : 0;
    out[4] = i.folder() ? 4096 : i.size();
    out[5] = i.modified(); // reads leave no mark, as with noatime
    out[6] = i.modified();
    out[7] = Math.max(i.modified(), i.created());
    if (out.length > 8) out[8] = i.links();
    return 0;
  }

  private static int transfer(Vm vm, Object descriptor, byte[] b, int at, int count, long position, boolean write) throws IOException {
    Object fd = open(descriptor);
    if (fd == null) return -BADF;
    if (fd instanceof Folder) return write ? -BADF : -ISDIR;
    if (fd instanceof GuestFiles.Cursor c) {
      if (write ? !c.write : !c.read) return -BADF;
      if (count == 0) return 0;
      if (position > Integer.MAX_VALUE - (long) count) return write ? -FBIG : 0;
      if (write) {
        if (position < 0) c.output.write(b, at, count);
        else c.write((int) position, b, at, count);
        return count;
      }
      return Math.max(0, position < 0 ? c.input.read(b, at, count) : c.read((int) position, b, at, count));
    }
    if (position >= 0) return -SPIPE;
    if (write) {
      if (fd instanceof Descriptors.Sink sink) return sink.transfer(b, at, count);
      if (fd instanceof Descriptors.Duplex duplex) return duplex.sink.transfer(b, at, count);
      OutputStream out = fd instanceof OutputStream o ? o : "out".equals(fd) ? vm.system.out : "err".equals(fd) ? vm.system.err : null;
      if (out == null) return -BADF;
      out.write(b, at, count);
      return count;
    }
    if (fd instanceof Descriptors.Duplex duplex) return Math.max(0, duplex.source.read(b, at, count));
    InputStream in = fd instanceof InputStream i ? i : "in".equals(fd) ? vm.system.in : null;
    return in == null ? -BADF : Math.max(0, in.read(b, at, count));
  }

  /** Which of the poll events are true now. */
  private static int state(Object fd, int events) {
    final int in = 1, out = 4, error = 8, hangup = 16;
    if (fd == null) return -BADF;
    if (events == 0 && !(fd instanceof Descriptors.End)) return 0;
    if (fd instanceof Descriptors.Source s) return s.available() > 0 ? events & in : s.ended() ? hangup : 0;
    if (fd instanceof Descriptors.Sink s) return s.available() < 0 ? error : s.available() > 0 ? events & out : 0;
    if (fd instanceof Descriptors.Duplex d) {
      int mask = 0;
      if (d.source.available() > 0) mask |= events & in;
      if (d.sink.available() > 0) mask |= events & out;
      return mask;
    }
    return events & (in | out);
  }
}
