package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** Bionic file and directory descriptors and read-only streams backed by this VM's private GuestFiles. */
final class ArmFiles {
  // Guest process metadata only. Never inspect the host JVM's /proc entries.
  private static final byte[] EXECUTABLE = ArtProc.EXECUTABLE.getBytes(StandardCharsets.UTF_8);
  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final Map<Long, Directory> directories = new ConcurrentHashMap<>();
  private final Map<Integer, String> dirFds = new ConcurrentHashMap<>();
  /** Something to read that is not in GuestFiles: the APK, a system file or a device. */
  interface Source {
    long length(); // -1 for a device
    default int pollMask() { return DEFAULT_POLLMASK; }
    int read(long position, byte[] into, int offset, int count) throws java.io.IOException;
  }
  /** Keep the console on the open file description. A library can save it and put a pipe over 1 or 2. */
  private static final class Standard implements Source {
    final int fd;
    final StringBuilder line = new StringBuilder();
    Standard(int fd) { this.fd = fd; }
    public long length() { return -1; }
    public int read(long position, byte[] into, int offset, int count) { return 0; }
    void output(byte[] bytes) {
      line.append(new String(bytes, StandardCharsets.UTF_8));
      for (int end; (end = line.indexOf("\n")) >= 0; line.delete(0, end + 1))
        System.err.println((fd == 1 ? "[stdout] " : "[stderr] ") + line.substring(0, end));
    }
  }
  static final class Open {
    final Vm.Obj file;
    final Source source;
    volatile int flags;
    long position; // of a source
    Open(Vm.Obj file, Source source, int flags) { this.file = file; this.source = source; this.flags = flags; }
  }
  final ArmSystemFiles system;
  final ArmWalk walk;
  private final Map<Integer, Open> sources = new ConcurrentHashMap<>();
  final Descriptors descriptors;
  final FdNumbers numbers;

  private Open opened(int number) {
    Open source = sources.get(number);
    if (source != null) return source;
    Descriptors.Fd fd = descriptors.get(number);
    return fd == null ? null : fd.description;
  }

  private static final class Directory {
    final String path;
    final String[] names;
    int index, fd = -1;
    Directory(String path, String[] children) {
      this.path = path;
      names = new String[children.length + 2];
      names[0] = ".";
      names[1] = "..";
      System.arraycopy(children, 0, names, 2, children.length);
    }
  }

  // How far getdents64 has read a directory. An entry is of an earlier use of the number if its String is not the same one.
  private final Map<Integer, Directory> reading = new ConcurrentHashMap<>();

  /** getdents64: as many entries as fit. 0 at the end, a negative error otherwise. */
  long entries(int fd, long into, long size) {
    String path = dirFds.get(fd);
    if (path == null) return regular(fd) ? -20 : -9;
    Directory at = reading.get(fd);
    if (at == null || at.path != path) {
      String[] names = rt.vm.storage.walkChildren(path);
      if (names == null) return -2;
      reading.put(fd, at = new Directory(path, names));
    }
    long used = 0;
    for (; at.index < at.names.length; at.index++) {
      byte[] name = (at.names[at.index] + "\0").getBytes(StandardCharsets.UTF_8);
      int length = 19 + name.length + 7 & ~7;
      if (used + length > size) return used == 0 ? -22 : used;
      dirent(at, into + used, length, name);
      used += length;
    }
    return used;
  }

  // Linux dirent64 and bionic's dirent have the same header. The kernel packs records to
  // eight-byte boundaries while readdir returns a fixed-size buffer.
  private void dirent(Directory dir, long out, int length, byte[] name) {
    String base = dir.path, child = dir.names[dir.index];
    String path = switch (child) {
      case "." -> base;
      case ".." -> base.substring(0, Math.max(1, base.lastIndexOf('/')));
      default -> base.equals("/") ? "/" + child : base + "/" + child;
    };
    GuestFiles.Info info = rt.vm.storage.directoryEntry(path);
    long ino = info != null && info.id() != 0 ? info.id() : Integer.toUnsignedLong(path.hashCode());
    int type = dir.index < 2 ? 4 : info == null ? 0 : info.kind() >> 12;
    mem.fill(out, length, 0);
    mem.write(out, 8, ino == 0 ? 1 : ino);
    mem.write(out + 8, 8, dir.index + 1);
    mem.write(out + 16, 2, length);
    mem.write(out + 18, 1, type);
    mem.put(out + 19, name);
  }

  /** A path given to one of the *at functions. */
  private String at(int dir, long path) {
    String text = mem.string(path, 4096);
    if (text.startsWith("/") || dir == -100) return walk.resolve(text);
    String base = dirFds.get(dir);
    return base == null ? null : base.equals("/") ? "/" + text : base + "/" + text;
  }

  ArmFiles(ArmRuntime rt) {
    this.rt = rt;
    mem = rt.mem;
    system = new ArmSystemFiles(rt);
    walk = new ArmWalk(rt);
    numbers = FdNumbers.of(rt.vm);
    descriptors = Descriptors.of(rt.vm);
    for (int i = 0; i < 3; i++) sources.put(i, new Open(null, new Standard(i), i == 0 ? 0 : 1));
  }

  boolean close(int fd) {
    if (sources.remove(fd) == null && dirFds.remove(fd) == null) return Descriptors.close(rt.vm, fd);
    reading.remove(fd);
    numbers.free(fd);
    return true;
  }

  boolean regular(int fd) { return opened(fd) != null || sharedBlock(fd) != null; }
  boolean directory(int fd) { return dirFds.containsKey(fd); }

  static final int DEFAULT_POLLMASK = 1 | 4 | 64 | 256; // IN, OUT, RDNORM, WRNORM
  int poll(int fd, int wanted) {
    Open open = opened(fd);
    if (open == null && sharedBlock(fd) == null && !directory(fd)) return 32; // POLLNVAL
    return wanted & (open != null && open.source != null ? open.source.pollMask() : DEFAULT_POLLMASK);
  }

  /** dup, dup2 to a number, and F_DUPFD from a number on, of a file. -1 if it is not one. */
  long duplicate(int fd, int to, int from) {
    Descriptors.Fd guest = descriptors.get(fd);
    if (guest != null && guest.host == null) {
      if (to == fd) return fd;
      if (to >= FdNumbers.LIMIT || from >= FdNumbers.LIMIT) return -1;
      if (to >= 0) rt.libc.closeQuietly(to);
      return descriptors.duplicateNative(guest, to, from);
    }
    Open open = sources.get(fd);
    String dir = dirFds.get(fd);
    if (open == null && dir == null) return -1;
    if (to == fd) return fd;
    if (to < 0) to = numbers.take(from);
    else { rt.libc.closeQuietly(to); numbers.claim(to); }
    if (open != null) sources.put(to, open);
    else dirFds.put(to, dir);
    return to;
  }

  /** The open file, device or directory of a number, for a Unix domain message. Null if it is none of these. */
  ArmUnix.Held hold(int fd) {
    Descriptors.Fd guest = descriptors.get(fd);
    if (guest != null) return descriptors.hold(rt.vm, guest);
    Open open = sources.get(fd);
    String dir = dirFds.get(fd);
    if (open == null && dir == null) return null;
    return new ArmUnix.Held() {
      @Override public int install(boolean cloexec) {
        if (sources.size() >= 4096 || dirFds.size() >= 4096) return -24;
        int number = numbers.take();
        if (open != null) sources.put(number, open);
        else dirFds.put(number, dir);
        numbers.cloexec(number, cloexec);
        return number;
      }
      @Override public void drop() { } // these have nothing to close
    };
  }

  private long add(Open open) {
    if (sources.size() >= 4096) return -24;
    int fd = numbers.take();
    sources.put(fd, open);
    return fd;
  }

  Vm.Obj descriptor(int fd) {
    Open open = opened(fd);
    return open == null ? null : open.file;
  }

  long error(ArmCpu cpu, int errno) {
    mem.write(cpu.tls + 96, 4, errno);
    return -1;
  }

  // Keep the VM's storage lock from seek through restore. No other reader can
  // observe the temporary offset, including one sharing a ParcelFileDescriptor.
  private long transfer(String name, ArmCpu cpu) {
    long offset = cpu.x[3];
    boolean positioned = name.startsWith("p") || name.startsWith("__p"), read = name.contains("read");
    if (name.startsWith("__") && Long.compareUnsigned(cpu.x[2], positioned ? cpu.x[4] : offset) > 0)
      throw new IllegalArgumentException("ARM64 transfer exceeds buffer");
    return transfer(cpu, (int) cpu.x[0], cpu.x[1], cpu.x[2], positioned ? offset : -1, read, positioned);
  }

  long transfer(ArmCpu cpu, int fd, long ptr, long length, long offset, boolean read, boolean positioned) {
    if (length < 0 || positioned && offset < 0) return error(cpu, 22);
    synchronized (rt.vm.storage) {
      Open open = opened(fd);
      if (open != null && (open.flags & 3) == (read ? 1 : 0)) return error(cpu, 9);
      if (open != null && open.source != null) {
        if (!read) {
          if (open.source instanceof Standard console) console.output(mem.get(ptr, ArmLibc.size(length)));
          return length; // other writable devices discard the bytes
        }
        long from = positioned ? offset : open.position;
        byte[] buf = new byte[(int) Math.min(length, 1 << 20)];
        int n;
        try { n = open.source.read(from, buf, 0, buf.length); } catch (java.io.IOException e) { return error(cpu, 5); }
        if (n <= 0) return 0;
        mem.put(ptr, buf, 0, n);
        if (!positioned) open.position += n;
        return n;
      }
      Vm.Obj file = open == null ? null : open.file;
      if (file == null) return dirFds.containsKey(fd) ? error(cpu, 21) : error(cpu, 9);
      if (length == 0) return 0;
      if (positioned && offset > GuestFiles.LIMIT) return read ? 0 : error(cpu, 28);
      if (!read && length > GuestFiles.LIMIT) return error(cpu, 28);
      int count = (int) Math.min(length, GuestFiles.LIMIT);
      try {
        long prior = positioned ? (long) rt.vm.call(file, "getFilePointer", "()J") : 0;
        if (positioned) rt.vm.call(file, "seek", "(J)V", offset);
        try {
          if (read) {
            byte[] buf = new byte[count];
            int n = (int) rt.vm.call(file, "read", "([BII)I", buf, 0, count);
            if (n < 0) return 0;
            mem.put(ptr, n == count ? buf : Arrays.copyOf(buf, n));
            return n;
          }
          rt.vm.call(file, "write", "([BII)V", mem.get(ptr, count), 0, count);
          return count;
        } finally {
          if (positioned) rt.vm.call(file, "seek", "(J)V", prior);
        }
      } catch (Vm.Thrown e) { return error(cpu, read ? 5 : 28); }
    }
  }

  /** One of the system's files, which never change. */
  ArmMemory.Backing fixed(int fd) {
    Open open = opened(fd);
    Source source = open == null ? null : open.source;
    if (source == null || source.length() <= 0) return null;
    return (position, into) -> {
      long left = source.length() - position;
      for (int at = 0, n; at < Math.min(into.length, left); at += n)
        if ((n = source.read(position + at, into, at, (int) Math.min(into.length - at, left - at))) <= 0) throw new java.io.EOFException("system file");
    };
  }

  /** Up to {@code length} bytes of a readable descriptor from {@code offset}, for a private mapping. */
  byte[] contents(int fd, long offset, long length) {
    if (offset < 0 || (offset & 4095) != 0 || length <= 0) return null;
    synchronized (rt.vm.storage) {
      Open open = opened(fd);
      if (open != null && open.source != null) try {
        long left = open.source.length() - offset;
        byte[] out = new byte[(int) Math.max(0, Math.min(left, Math.min(length, ArmMemory.LIMIT)))];
        for (int at = 0, n; at < out.length; at += n)
          if ((n = open.source.read(offset + at, out, at, out.length - at)) <= 0) return null;
        return out;
      } catch (java.io.IOException e) { return null; }
      Vm.Obj file = open == null ? null : open.file;
      if (file == null || (open.flags & 3) == 1) return null;
      try {
        long prior = (long) rt.vm.call(file, "getFilePointer", "()J");
        long left = (long) rt.vm.call(file, "length", "()J") - offset;
        byte[] out = new byte[(int) Math.max(0, Math.min(left, Math.min(length, ArmMemory.LIMIT)))];
        rt.vm.call(file, "seek", "(J)V", offset);
        try {
          for (int at = 0, n; at < out.length; at += n) {
            n = (int) rt.vm.call(file, "read", "([BII)I", out, at, out.length - at);
            if (n <= 0) return null;
          }
        } finally { rt.vm.call(file, "seek", "(J)V", prior); }
        return out;
      } catch (Vm.Thrown e) { return null; }
    }
  }

  // The twelve xattr calls differ in how they identify a node and where they put the buffer.
  // GuestOs owns the namespace, permissions and create/replace checks for both Java and libc.
  long attribute(String function, ArmCpu cpu) {
    try { return attribute(function, cpu, cpu.x); }
    catch (ArmMemory.Fault fault) { return error(cpu, 14); }
  }

  private long attribute(String function, ArmCpu cpu, long[] x) {
    boolean byFd = function.startsWith("f");
    boolean link = function.startsWith("l") && !function.equals("listxattr");
    String op = byFd || link ? function.substring(1) : function;
    String path = null, name = null;
    GuestFiles.Cursor cursor = null;
    if (byFd) {
      Vm.Obj file = descriptor((int) x[0]);
      if (file != null && file.data instanceof GuestFiles.Cursor c) cursor = c;
      else if ((path = dirFds.get((int) x[0])) == null) return error(cpu, regular((int) x[0]) ? 95 : 9);
    } else {
      long length = mem.find(x[0], 0, 4096);
      if (length == 4096) return error(cpu, 36);
      path = walk.resolve(new String(mem.get(x[0], (int) length), StandardCharsets.UTF_8));
    }
    boolean list = op.equals("listxattr"), set = op.equals("setxattr");
    if (!list) {
      long length = mem.find(x[1], 0, 256);
      if (length == 0 || length == 256) return error(cpu, 34);
      name = new String(mem.get(x[1], (int) length), StandardCharsets.UTF_8);
    }
    long buffer = x[list ? 1 : 2], size = x[list ? 2 : 3];
    byte[] value = null;
    if (set) {
      if (Long.compareUnsigned(size, 65536) > 0) return error(cpu, 7);
      if (size != 0 && buffer == 0) return error(cpu, 14);
      value = mem.get(buffer, (int) size);
    }
    Object[] out = new Object[1];
    int result = GuestOs.attribute(rt.vm.storage, op, path, !link, cursor, name, value, set ? (int) x[4] : 0, out);
    if (result < 0) return error(cpu, -result);
    if (set || op.equals("removexattr")) return 0;
    if (list) {
      var names = new java.io.ByteArrayOutputStream();
      for (String key : (String[]) out[0]) {
        byte[] bytes = key.getBytes(StandardCharsets.UTF_8);
        if (names.size() + bytes.length + 1 > 65536) return error(cpu, 7);
        names.writeBytes(bytes);
        names.write(0);
      }
      value = names.toByteArray();
    } else value = (byte[]) out[0];
    if (size == 0 || value.length == 0) return value.length;
    if (Long.compareUnsigned(size, value.length) < 0) return error(cpu, 34);
    if (buffer == 0) return error(cpu, 14);
    mem.put(buffer, value);
    return value.length;
  }

  // Return the error directly for posix_fallocate, without touching errno.
  int allocate(int fd, long offset, long length, boolean keepSize) {
    if (offset < 0 || length <= 0) return 22;
    Open open = opened(fd);
    if (open == null) {
      synchronized (rt.libc.looper) {
        ArmLooper.Pipe pipe = rt.libc.looper.pipe(fd);
        if (pipe != null && pipe.mode == 1) return 29; // ESPIPE
      }
      return 9;
    }
    if ((open.flags & 3) == 0) return 9;
    if (open.file == null || !(open.file.data instanceof GuestFiles.Cursor cursor)) return 19; // ENODEV
    if (offset > Long.MAX_VALUE - length) return 27;
    long end = offset + length;
    if (end > GuestFiles.LIMIT) return 28;
    return cursor.allocate(end, keepSize);
  }

  long addUnnamed(ArmCpu cpu, int flags) {
    synchronized (rt.vm.storage) {
      if (descriptors.nativeFull()) return error(cpu, 24);
      Vm.Obj file = rt.vm.allocate("Ljava/io/RandomAccessFile;");
      file.data = rt.vm.storage.unnamed();
      int number = descriptors.addNative(file, flags);
      if (number >= 0) return number;
      ((GuestFiles.Cursor) file.data).close();
      return error(cpu, 24);
    }
  }

  long addShared(ArmCpu cpu, Descriptors.SharedRegion region, int flags) {
    Vm.Obj pfd = Descriptors.wrapShared(rt.vm, region);
    Descriptors.Fd fd = (Descriptors.Fd) pfd.data;
    fd.cloexec = (flags & 0x80000) != 0;
    return fd.number;
  }

  Descriptors.SharedBlock sharedBlock(int number) {
    Descriptors.Fd fd = descriptors.get(number);
    if (fd != null && !fd.closed && fd.input instanceof Descriptors.SharedBlock sb && sb.open()) return sb;
    return null;
  }

  private long open(ArmCpu cpu, Vm.Obj path, int flags) {
    int mode = flags & 3;
    // O_CREAT, O_EXCL, O_NOCTTY, O_TRUNC, O_APPEND, O_NONBLOCK, O_SYNC, O_LARGEFILE, O_NOFOLLOW, O_CLOEXEC.
    if (mode == 3 || (flags & ~0x1a9fc3) != 0 || mode == 0 && (flags & 512) != 0) return error(cpu, 22);
    synchronized (rt.vm.storage) {
      if (descriptors.nativeFull()) return error(cpu, 24);
      boolean exists = (int) rt.vm.call(path, "exists", "()Z") != 0;
      if (exists && (flags & 192) == 192) return error(cpu, 17);
      if (!exists && (flags & 64) == 0) return error(cpu, 2);
      Vm.Obj file = rt.vm.allocate("Ljava/io/RandomAccessFile;");
      try {
        if (!exists && mode == 0) rt.vm.call(path, "createNewFile", "()Z");
        file.data = rt.vm.storage.descriptor(rt.vm.storage.pathOf(path), mode != 1, mode != 0,
            (flags & 0x400) != 0, (flags & 512) != 0, 0);
      } catch (Vm.Thrown | java.io.IOException e) { return error(cpu, 13); }
      int number = descriptors.addNative(file, flags);
      if (number >= 0) return number;
      ((GuestFiles.Cursor) file.data).close();
      return error(cpu, 24);
    }
  }

  long call(String name, ArmCpu cpu) { return call(name, cpu, cpu.x[0], cpu.x[1], cpu.x[2]); }

  long call(String name, ArmCpu cpu, long a, long b, long c) {
    descriptors.reap(rt.vm);
    long[] x = cpu.x;
    switch (name) {
      case "pread": case "pread64": case "pwrite": case "pwrite64":
      case "read": case "__read_chk": case "write": case "__write_chk": case "__pread_chk": case "__pread64_chk": case "__pwrite_chk":
        return transfer(name, cpu);
      case "fsync": case "fdatasync":
        // Guest storage is already synchronous, with no persistent backing.
        return descriptor((int) a) != null || dirFds.containsKey((int) a) ? 0 : error(cpu, 9);
      case "fchmod": case "fchown":
        // The guest has one UID/GID and fixed permissions. Reject requests to change them.
        if (descriptor((int) a) == null) return error(cpu, 9);
        if (name.equals("fchmod")) return (b & 07777) == 0600 ? 0 : error(cpu, 1);
        return ((int) b == -1 || b == 10000) && ((int) c == -1 || c == 10000) ? 0 : error(cpu, 1);
      case "fcntl": {
        Descriptors.SharedBlock sb = sharedBlock((int) a);
        if (sb != null) {
          Descriptors.Fd fd = descriptors.get((int) a);
          if (b == 1) return fd.cloexec ? 1 : 0;
          if (b == 2) { fd.cloexec = (c & 1) != 0; return 0; }
          if (b == 3) return 2;
          if (b == 1034) return sb.seals();
          return error(cpu, 22);
        }
        Open open = opened((int) a);
        if (open == null) return error(cpu, 9);
        if (b == 1) return (open.flags & 0x80000) == 0 ? 0 : 1;
        if (b == 2) { open.flags = open.flags & ~0x80000 | ((c & 1) != 0 ? 0x80000 : 0); return 0; }
        if (b == 1034) return error(cpu, 22); // F_GET_SEALS on non-memfd
        if (b == 3) {
          if (open.file == null) return open.flags & 0xc03;
          // A stream and its dup can have separate Open wrappers around the same file status.
          return (open.flags & 0x803) | (((GuestFiles.Cursor) open.file.data).status.enabled ? 0x400 : 0);
        }
        if (b == 4) {
          synchronized (rt.vm.storage) {
            open.flags = open.flags & ~0xc00 | (int) c & 0xc00;
            if (open.file != null) ((GuestFiles.Cursor) open.file.data).status.enabled = (c & 0x400) != 0;
          }
          return 0;
        }
        // POSIX record locks are per process. No other process shares this VM's files.
        if (b == 5) { mem.write(c, 2, 2); return 0; } // F_GETLK: F_UNLCK
        if (b == 6 || b == 7) {
          long type = mem.read(c, 2);
          if (type > 2) return error(cpu, 22);
          return (open.flags & 3) == (type == 0 ? 1 : type == 1 ? 0 : -1) ? error(cpu, 9) : 0;
        }
        return error(cpu, 22);
      }
      case "utimes": {
        Vm.Obj file = rt.vm.storage.file(at(-100, a));
        if ((int) rt.vm.call(file, "exists", "()Z") == 0) return error(cpu, 2);
        long mtime = System.currentTimeMillis();
        if (b != 0) {
          long sec = mem.read(b + 16, 8), us = mem.read(b + 24, 8);
          if (sec < 0 || sec > (Long.MAX_VALUE - 999) / 1000 || us < 0 || us >= 1000000) return error(cpu, 22);
          mtime = sec * 1000 + us / 1000;
        }
        return (int) rt.vm.call(file, "setLastModified", "(J)Z", mtime) != 0 ? 0 : error(cpu, 13);
      }
      case "readlink": case "__readlink_chk": case "readlinkat": {
        int dirfd = -100;
        if (name.equals("readlinkat")) { dirfd = (int) a; a = b; b = c; c = x[3]; }
        if (name.equals("__readlink_chk") && Long.compareUnsigned(c, x[3]) > 0)
          throw new IllegalArgumentException("ARM64 readlink exceeds buffer");
        if (c <= 0) { mem.write(cpu.tls + 96, 4, 22); return -1; }
        String path;
        try { path = at(dirfd, a); }
        catch (ArmMemory.Fault fault) { return error(cpu, 14); }
        if (path == null) return error(cpu, 9);
        String target = rt.vm.storage.readlink(path);
        if (target == null) {
          boolean exists = (int) rt.vm.call(rt.vm.storage.file(path), "exists", "()Z") != 0;
          mem.write(cpu.tls + 96, 4, exists ? 22 : 2);
          return -1;
        }
        byte[] bytes = target.getBytes(java.nio.charset.StandardCharsets.UTF_8);
        int n = (int) Math.min(c, bytes.length);
        try { mem.put(b, bytes, 0, n); } // readlink does not include NUL
        catch (ArmMemory.Fault fault) { return error(cpu, 14); }
        return n;
      }
      case "lstat": case "lstat64": case "fstatat": case "fstatat64": case "fstat": case "stat": {
        String path;
        if (name.startsWith("fstatat")) {
          path = at((int) a, b);
          if (path == null) return error(cpu, 9);
          b = c;
        } else path = name.equals("fstat") ? dirFds.get((int) a) : at(-100, a);
        Open open = path == null ? opened((int) a) : null;
        Source source = open != null ? open.source : path == null ? null : system.open(path);
        if (source != null) {
          long size = Math.max(0, source.length());
          mem.put(b, new byte[128]);
          mem.write(b + 8, 8, source.length() < 0 ? 1 : path == null ? 2 : Integer.toUnsignedLong(path.hashCode()));
          mem.write(b + 16, 4, source.length() < 0 ? 0020666 : 0100644);
          mem.write(b + 20, 4, 1);
          mem.write(b + 48, 8, size);
          mem.write(b + 56, 4, 4096);
          mem.write(b + 64, 8, (size + 511) / 512);
          return 0;
        }
        if ("/proc/self/exe".equals(path) && (name.startsWith("lstat") ||
            name.startsWith("fstatat") && (x[3] & 0x100) != 0)) {
          mem.put(b, new byte[128]);
          mem.write(b + 8, 8, Integer.toUnsignedLong(path.hashCode()));
          mem.write(b + 16, 4, 0120777);
          mem.write(b + 20, 4, 1);
          mem.write(b + 48, 8, EXECUTABLE.length);
          return 0;
        }
        Vm.Obj handle = open == null ? null : open.file;
        if (path == null && handle == null) {
          Descriptors.SharedBlock sb = sharedBlock((int) a);
          if (sb != null) {
            mem.fill(b, 128, 0);
            mem.write(b + 8, 8, Integer.toUnsignedLong(System.identityHashCode(sb.region)) | 1L);
            mem.write(b + 16, 4, 0100600);
            mem.write(b + 20, 4, 1);
            mem.write(b + 48, 8, sb.size());
            mem.write(b + 56, 4, 4096);
            return 0;
          }
          long inode = rt.libc.looper.socketInode((int) a);
          if (inode == 0) return error(cpu, 9);
          mem.fill(b, 128, 0);
          mem.write(b + 8, 8, inode);
          mem.write(b + 16, 4, 0140777); // S_IFSOCK
          mem.write(b + 20, 4, 1);
          return 0;
        }
        if (path != null) {
          boolean follow = !name.startsWith("lstat") && !(name.startsWith("fstatat") && (x[3] & 0x100) != 0);
          GuestFiles.Resolved r = rt.vm.storage.resolveAt(path, follow);
          if (r.errno() != 0) return error(cpu, r.errno());
          walk.stat(b, r);
        } else {
          GuestFiles.Entry entry = rt.vm.storage.status(null, handle);
          if (entry == null) return error(cpu, 9);
          walk.stat(b, entry.id() != 0 ? entry.id() : Integer.toUnsignedLong(~(int) a), 0100600, 1, entry.size(), entry.modified(), entry.allocated());
        }
        return 0;
      }
      case "__open_2": case "open": case "__openat_2": case "openat": case "mkdirat": case "mkdir": case "faccessat": case "access": {
        if (name.equals("open") || name.equals("__open_2") || name.equals("mkdir") || name.equals("access")) { c = b; b = a; a = -100; }
        String path;
        try { path = at((int) a, b); }
        catch (ArmMemory.Fault fault) { return error(cpu, 14); }
        if (path == null) return error(cpu, 9);
        Source source = name.startsWith("mkdir") ? null : system.open(path);
        if (source != null) {
          if (name.endsWith("ccess") || name.equals("faccessat")) return (c & 3) == 0 || (c & 1) == 0 && source.length() < 0 ? 0 : error(cpu, 13);
          if ((c & 3) != 0 && source.length() >= 0) return error(cpu, 13);
          return add(new Open(null, source, (int) c));
        }
        if (name.startsWith("mkdir")) {
          if (rt.vm.storage.mkdirAt(path)) return 0;
          GuestFiles.Resolved r = rt.vm.storage.resolveAt(path, false);
          return error(cpu, r.errno() == 0 ? 17 : r.errno() == 2 ? 13 : r.errno());
        }
        GuestFiles.Resolved target = rt.vm.storage.resolveAt(path, true);
        boolean exists = target.errno() == 0;
        boolean dir = exists && target.node().folder();
        if (name.equals("access") || name.equals("faccessat")) {
          if (!exists) return error(cpu, target.errno());
          if ((c & ~7) != 0) return error(cpu, 22);
          return rt.vm.storage.may(target.path(), target.node(), (int) c) ? 0 : error(cpu, 13);
        }
        if (!dir && (c & 0x4000) == 0) {
          if (path.length() > 4096) return error(cpu, 36);
          boolean nofollow = (c & 0x8000) != 0; // arm64 O_NOFOLLOW
          boolean exclCreate = (c & 192) == 192; // O_CREAT | O_EXCL
          if (nofollow || exclCreate) {
            GuestFiles.Resolved linkCheck = rt.vm.storage.resolvePath(path, false);
            if (linkCheck.errno() == 36 || linkCheck.errno() == 20 || linkCheck.errno() == 40) return error(cpu, linkCheck.errno());
            if (linkCheck.errno() == 0 && linkCheck.node() != null) {
              if (exclCreate) return error(cpu, 17); // EEXIST (including dangling symlinks)
              if (nofollow && linkCheck.node().target != null) return error(cpu, 40); // ELOOP
            }
          }
          if (target.errno() == 36 || target.errno() == 20 || target.errno() == 40) return error(cpu, target.errno());
          // A proc link to a pipe names a guest endpoint, not a path in the storage tree.
          if (exists && target.path().startsWith("/proc/") && target.node().symlink()
              && target.node().target.startsWith("pipe:[")) {
            int fd = Integer.parseInt(target.path().substring(target.path().lastIndexOf('/') + 1));
            ArmLooper looper = rt.libc.looper;
            synchronized (looper) {
              ArmLooper.Pipe pipe = looper.pipe(fd);
              if (pipe == null || pipe.mode == 2) return error(cpu, 2);
              if (pipe.mode != (c & 3)) return error(cpu, 13);
              return looper.duplicate(fd, -1, 0, cpu.tls);
            }
          }
          return open(cpu, rt.vm.storage.file(path), (int) c);
        }
        if (!dir) return error(cpu, exists ? 20 : 2);
        if ((c & 3) != 0) return error(cpu, 21);
        if (dirFds.size() >= 4096) { mem.write(cpu.tls + 96, 4, 24); return -1; }
        int fd = numbers.take();
        dirFds.put(fd, target.path());
        return fd;
      }
      case "opendir": case "fdopendir": {
        String path = name.equals("opendir") ? at(-100, a) : dirFds.get((int) a);
        if (path == null) { mem.write(cpu.tls + 96, 4, 9); return 0; }
        if (name.equals("opendir")) {
          GuestFiles.Resolved r = rt.vm.storage.resolveAt(path, true);
          if (r.errno() != 0) { error(cpu, r.errno()); return 0; }
          path = r.path();
        }
        String[] names = rt.vm.storage.walkChildren(path);
        if (names == null) { mem.write(cpu.tls + 96, 4, 2); return 0; }
        if (directories.size() >= 1024) { mem.write(cpu.tls + 96, 4, 24); return 0; }
        long handle = mem.allocate(304);
        Directory opened = new Directory(path, names);
        if (name.equals("fdopendir")) opened.fd = (int) a;
        directories.put(handle, opened);
        return handle;
      }
      case "readdir": case "readdir64": {
        Directory it = directories.get(a);
        if (it == null) { mem.write(cpu.tls + 96, 4, 9); return 0; }
        if (it.index >= it.names.length) return 0;
        byte[] text = (it.names[it.index] + "\0").getBytes(StandardCharsets.UTF_8);
        if (text.length > 256) { mem.write(cpu.tls + 96, 4, 36); return 0; }
        dirent(it, a, 280, text);
        it.index++;
        return a;
      }
      case "rewinddir": {
        Directory dir = directories.get(a);
        if (dir == null) { mem.write(cpu.tls + 96, 4, 9); return -1; }
        dir.index = 0;
        return 0;
      }
      case "closedir":
        Directory closing = directories.remove(a);
        if (closing == null) { mem.write(cpu.tls + 96, 4, 9); return -1; }
        if (closing.fd >= 0 && dirFds.remove(closing.fd) != null) {
          reading.remove(closing.fd);
          numbers.free(closing.fd);
        }
        mem.free(a);
        return 0;
      case "lseek": case "lseek64": {
        Open open = opened((int) a);
        Vm.Obj file = open == null ? null : open.file;
        if (file == null && (open == null || open.source == null)) {
          String dir = dirFds.get((int) a);
          if (dir != null && b == 0 && c == 0) { reading.remove((int) a); return 0; }
          if (rt.libc.looper.known((int) a)) return error(cpu, 29);
          return error(cpu, dir != null ? 22 : 9);
        }
        if (open != null && open.source != null && open.source.length() < 0) return 0;
        synchronized (rt.vm.storage) {
          long size = file == null ? open.source.length() : (long) rt.vm.call(file, "length", "()J");
          // Guest files are dense. The only implicit hole begins at EOF.
          if ((c == 3 || c == 4) && (b < 0 || b >= size)) return error(cpu, 6); // ENXIO
          long at = switch ((int) c) {
            case 0 -> b;
            case 1 -> b + (file == null ? open.position : (long) rt.vm.call(file, "getFilePointer", "()J"));
            case 2 -> b + size;
            case 3 -> b; // SEEK_DATA
            case 4 -> size; // SEEK_HOLE
            default -> -1;
          };
          if (at < 0) return error(cpu, 22);
          if (file == null) open.position = at; else rt.vm.call(file, "seek", "(J)V", at);
          return at;
        }
      }
      case "rename": case "renameat": {
        String from = name.equals("rename") ? at(-100, a) : at((int) a, b);
        String to = name.equals("rename") ? at(-100, b) : at((int) c, x[3]);
        if (from == null || to == null) return error(cpu, 9);
        Vm.Obj file = rt.vm.storage.file(from);
        if ((int) rt.vm.call(file, "exists", "()Z") == 0) return error(cpu, 2);
        return (int) rt.vm.call(file, "renameTo", "(Ljava/io/File;)Z", rt.vm.storage.file(to)) != 0 ? 0 : error(cpu, 13);
      }
      case "remove": case "unlink": case "rmdir": case "unlinkat": {
        String path = name.equals("unlinkat") ? at((int) a, b) : at(-100, a);
        if (path == null) return error(cpu, 9);
        GuestFiles.Resolved r = rt.vm.storage.resolveAt(path, false);
        if (r.errno() != 0) return error(cpu, r.errno());
        boolean dir = r.node().folder();
        boolean removeDir = name.equals("rmdir") || name.equals("unlinkat") && (c & 0x200) != 0;
        if (!name.equals("remove") && dir != removeDir) return error(cpu, dir ? 21 : 20);
        return rt.vm.storage.removeAt(path) ? 0 : error(cpu, dir ? 39 : 13);
      }
      case "realpath": {
        String path = at(-100, a);
        if (system.open(path) == null) {
          Vm.Obj file = rt.vm.storage.file(path);
          if ((int) rt.vm.call(file, "exists", "()Z") == 0) { error(cpu, 2); return 0; }
          path = (String) rt.vm.call(file, "getCanonicalPath", "()Ljava/lang/String;");
        }
        byte[] text = (path + "\0").getBytes(StandardCharsets.UTF_8);
        long out = b == 0 ? mem.allocate(text.length) : b;
        mem.put(out, text);
        return out;
      }
      case "chmod": case "fchmodat": {
        String path = name.equals("chmod") ? at(-100, a) : at((int) a, b);
        int mode = (int) (name.equals("chmod") ? b : c);
        if (path == null) return error(cpu, 9);
        if (rt.vm.storage.info(path) == null) return error(cpu, 2);
        return rt.vm.storage.mode(path, mode) ? 0 : error(cpu, 1);
      }
      case "chown": case "lchown": return error(cpu, 1);
      case "link": return error(cpu, 13); // as SELinux answers an app
      case "symlink": case "symlinkat": {
        String target = mem.string(a, 4096);
        String linkPath = name.equals("symlink") ? at(-100, b) : at((int) b, c);
        if (linkPath == null) return error(cpu, 9);
        int rc = rt.vm.storage.symlink(target, linkPath);
        return rc == 0 ? 0 : error(cpu, -rc);
      }
      case "utimensat": case "futimens": case "utime": {
        String path = name.equals("utimensat") ? at((int) a, b) : name.equals("utime") ? at(-100, a) : null;
        long times = name.equals("utimensat") ? c : b, millis = System.currentTimeMillis();
        if (times != 0) {
          long at = name.equals("utime") ? times + 8 : times + 16, sec = mem.read(at, 8), ns = name.equals("utime") ? 0 : mem.read(at + 8, 8);
          if (ns == 0x3ffffffeL) return 0; // UTIME_OMIT
          if (ns != 0x3fffffffL) millis = sec * 1000 + ns / 1_000_000;
        }
        if (name.equals("futimens")) {
          Vm.Obj f = descriptor((int) a);
          if (f == null) return regular((int) a) ? 0 : error(cpu, 9);
          if (f.data instanceof GuestFiles.Cursor cur && cur.node() != null) {
            synchronized (rt.vm.storage) { cur.node().modified = millis; }
          }
          return 0;
        }
        if (path == null) return error(cpu, 9);
        Vm.Obj file = rt.vm.storage.file(path);
        return (int) rt.vm.call(file, "exists", "()Z") == 0 ? error(cpu, 2)
            : (int) rt.vm.call(file, "setLastModified", "(J)Z", millis) != 0 ? 0 : error(cpu, 13);
      }
      case "truncate": {
        long fd = open(cpu, rt.vm.storage.file(at(-100, a)), 1);
        if (fd < 0) return -1;
        try { rt.vm.call(opened((int) fd).file, "setLength", "(J)V", b); return 0; }
        catch (Vm.Thrown e) { return error(cpu, 22); }
        finally { close((int) fd); }
      }
      case "mkstemp": case "mkstemps": case "mkostemp": {
        int length = (int) mem.find(a, 0, 4096);
        if (length == 4096) return error(cpu, 36);
        int suffix = name.equals("mkstemps") ? (int) b : 0;
        if (suffix < 0 || suffix > length - 6) return error(cpu, 22);
        int at = length - suffix - 6; // The suffix length counts bytes, including in UTF-8 names.
        byte[] template = mem.get(a, length);
        for (int i = at; i < at + 6; i++) if (template[i] != 'X') return error(cpu, 22);
        int flags = name.equals("mkostemp") ? (int) b & ~3 : 0;
        for (int i = 0; i < 100; i++) {
          byte[] digits = Integer.toString(60_466_176 + (int) (Math.random() * 0x3fffffff), 36).getBytes(StandardCharsets.US_ASCII);
          System.arraycopy(digits, 0, template, at, 6);
          Vm.Obj file = rt.vm.storage.file(new String(template, StandardCharsets.UTF_8));
          long fd = open(cpu, file, 0xc2 | flags); // O_RDWR | O_CREAT | O_EXCL
          if (fd >= 0) mem.put(a + at, digits);
          else if (mem.read(cpu.tls + 96, 4) == 17) continue;
          return fd;
        }
        return error(cpu, 17);
      }
      case "statvfs": case "fstatvfs": case "statvfs64": case "statfs": case "statfs64": case "fstatfs": case "fstatfs64": {
        if (name.startsWith("f")) {
          int fd = (int) a;
          if (!regular(fd) && !dirFds.containsKey(fd) && sharedBlock(fd) == null) return error(cpu, 9);
        } else {
          String path = at(-100, a);
          if (system.open(path) == null && rt.vm.storage.info(path) == null) return error(cpu, 2);
        }
        long blocks = DeviceStorage.BLOCKS, free = rt.vm.storage.freeBlocks();
        boolean vfs = name.contains("vfs");
        mem.put(b, new byte[vfs ? 112 : 120]);
        long[] words = vfs ? new long[]{4096, 4096, blocks, free, free, 1 << 20, 1 << 19, 1 << 19, 0, 0, 255}
            : new long[]{0xf2f52010L, 4096, blocks, free, free, 1 << 20, 1 << 19, 0, 255, 4096};
        for (int i = 0; i < words.length; i++) mem.write(b + 8L * i, 8, words[i]);
        return 0;
      }
      case "dirfd": {
        Directory dir = directories.get(a);
        if (dir == null) return error(cpu, 9);
        if (dir.fd < 0) dirFds.put(dir.fd = numbers.take(), dir.path);
        return dir.fd;
      }
      case "flock": case "posix_fadvise": case "posix_fadvise64": // no other process shares these files, and all are in memory
        return regular((int) a) || dirFds.containsKey((int) a) ? 0 : error(cpu, 9);
      default: throw new UnsupportedOperationException("ARM64 file import " + name);
    }
  }
}
