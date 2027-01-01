package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * What Android's own libraries offer translated code: a guest-only C runtime. No guest syscall, path, library or
 * pointer reaches the host's OS services. bind() finds a function by name; each subject has its own class.
 */
final class ArmLibc {
  private final byte[][] actions = new byte[65][32]; // LP64 struct sigaction, guest registrations only
  private final ArmRuntime rt;
  private final ArmMemory mem;
  final ArmLooper looper;
  final ArmInput input;
  final ArmSync sync;
  private final ArmThreads threads;
  final ArmMaps maps;
  private final Map<Long, Integer> mappings = new ConcurrentHashMap<>();
  final ArmFiles files;
  final ArmSyscalls kernel;
  private final ArmStreams streams;
  private final ArmStrings text;
  final ArmTime time;
  final ArmAssets assets;
  private final ArmPosix posix;
  final ArmWindow windows;
  final Map<Long, NativeActivity> activities = new ConcurrentHashMap<>();
  private final ArmGl gl;
  private final ArmZlib zlib;
  final ArmBitmaps bitmaps;
  private final Map<String, Long> strings = new HashMap<>();
  private final Set<Long> locales = ConcurrentHashMap.newKeySet();
  private final Random random = new Random(1);
  private long abortMessage;

  ArmLibc(ArmRuntime rt) {
    this.rt = rt;
    mem = rt.mem;
    looper = new ArmLooper(rt);
    input = new ArmInput(mem, looper);
    sync = new ArmSync(rt);
    threads = new ArmThreads(rt);
    maps = new ArmMaps(mem);
    files = new ArmFiles(rt);
    looper.net.unix.tables(files::hold, looper::hold);
    kernel = new ArmSyscalls(rt, this);
    streams = new ArmStreams(rt);
    text = new ArmStrings(this, mem);
    time = new ArmTime(this, rt);
    assets = new ArmAssets(rt);
    windows = new ArmWindow(mem);
    gl = new ArmGl(rt, this);
    zlib = new ArmZlib(this, mem);
    posix = new ArmPosix(rt, this);
    bitmaps = new ArmBitmaps(rt);
    environment();
  }

  private void environment() { for (var pair : rt.vm.system.variables().entrySet()) environment.put(pair.getKey(), literal(pair.getValue())); }
  void variable(String name, String value) {
    if (value == null) environment.remove(name);
    else environment.put(name, literal(value));
    syncEnviron();
  }

  private long environCell;
  private synchronized void syncEnviron() {
    if (environCell == 0) return;
    Map<String, String> all = rt.vm.system.variables();
    long list = mem.allocate(8L * all.size() + 8), at = list;
    for (var pair : all.entrySet()) { mem.write(at, 8, literal(pair.getKey() + "=" + pair.getValue())); at += 8; }
    mem.write(at, 8, 0);
    mem.write(environCell, 8, list);
  }

  // The public signal text tables use Android's numbering, including a null slot at zero.
  private static final String[] SIGNAL_NAMES = {null,
      "HUP", "INT", "QUIT", "ILL", "TRAP", "ABRT", "BUS", "FPE", "KILL", "USR1", "SEGV", "USR2", "PIPE", "ALRM", "TERM",
      "STKFLT", "CHLD", "CONT", "STOP", "TSTP", "TTIN", "TTOU", "URG", "XCPU", "XFSZ", "VTALRM", "PROF", "WINCH", "IO", "PWR", "SYS"};
  private static final String[] SIGNAL_TEXT = {null,
      "Hangup", "Interrupt", "Quit", "Illegal instruction", "Trap", "Aborted", "Bus error", "Floating point exception",
      "Killed", "User signal 1", "Segmentation fault", "User signal 2", "Broken pipe", "Alarm clock", "Terminated", "Stack fault",
      "Child exited", "Continue", "Stopped (signal)", "Stopped", "Stopped (tty input)", "Stopped (tty output)",
      "Urgent I/O condition", "CPU time limit exceeded", "File size limit exceeded", "Virtual timer expired",
      "Profiling timer expired", "Window size changed", "I/O possible", "Power failure", "Bad system call"};

  /** Whether the name is a variable, whose import is its address and not a call. */
  boolean data(String name) {
    return switch (name) {
      case "sys_siglist", "sys_signame", "stdin", "stdout", "stderr", "__sF", "environ", "_ctype_", "timezone", "daylight", "tzname", "in6addr_any",
          "in6addr_loopback", "__progname", "__fe_dfl_env" -> true;
      default -> false;
    };
  }

  long dataSymbol(String name) {
    if (!data(name)) return 0;
    if (name.equals("__sF")) return streams.standard;
    if (name.equals("sys_siglist") || name.equals("sys_signame")) {
      String[] values = name.equals("sys_siglist") ? SIGNAL_TEXT : SIGNAL_NAMES;
      long table = mem.allocate(65 * 8);
      for (int i = 1; i < values.length; i++) mem.write(table + i * 8L, 8, literal(values[i]));
      return table;
    }
    if (name.startsWith("in6addr")) {
      long at = mem.allocate(16);
      if (name.endsWith("loopback")) mem.write(at + 15, 1, 1);
      return at;
    }
    long cell = mem.allocate(16);
    switch (name) {
      case "stdin" -> mem.write(cell, 8, streams.standard);
      case "stdout" -> mem.write(cell, 8, streams.standard + ArmStreams.SIZE);
      case "stderr" -> mem.write(cell, 8, streams.standard + 2 * ArmStreams.SIZE);
      case "environ" -> {
        environCell = cell;
        syncEnviron();
      }
      case "__fe_dfl_env" -> mem.write(cell, 8, 0); // FPCR and FPSR at process start
      case "_ctype_" -> mem.write(cell, 8, text.classes());
      case "__progname" -> mem.write(cell, 8, literal(rt.packageName()));
      case "tzname" -> { mem.write(cell, 8, literal(time.zone(false))); mem.write(cell + 8, 8, literal(time.zone(true))); }
      case "timezone" -> mem.write(cell, 8, -TimeZone.getDefault().getRawOffset() / 1000);
      case "daylight" -> mem.write(cell, 4, TimeZone.getDefault().useDaylightTime() ? 1 : 0);
      default -> throw new AssertionError(name);
    }
    return cell;
  }

  static final class RandomSource {
    static final java.security.SecureRandom source = new java.security.SecureRandom();
  }

  void errno(ArmCpu cpu, int error) { mem.write(cpu.tls + 96, 4, error); }
  private long fail(ArmCpu cpu, int error) { errno(cpu, error); return -1; }

  private long processRandom; // 16 bytes the kernel leaves for each process

  /** The kernel's auxiliary vector. 0 for a kind it does not have. */
  synchronized long auxiliary(int kind) {
    return switch (kind) {
      case 6 -> rt.host != null ? 16384 : 4096; // AT_PAGESZ
      case 11, 12, 13, 14 -> 10000; // AT_UID and its like
      case 16 -> 1 | 2 | 8 | 16 | 32 | 64 | 128 | 256; // FP, ASIMD, AES, PMULL, SHA1, SHA2, CRC32, atomics
      case 17 -> 100; // AT_CLKTCK
      case 25 -> {
        if (processRandom == 0) {
          byte[] bytes = new byte[16];
          RandomSource.source.nextBytes(bytes);
          processRandom = mem.allocate(16);
          mem.put(processRandom, bytes);
        }
        yield processRandom;
      }
      default -> 0;
    };
  }

  /** A kernel's answer as the C library gives it. */
  private long checked(ArmCpu cpu, long result) {
    if (result >= 0) return result;
    errno(cpu, (int) -result);
    return -1;
  }

  long syscall(long number, long[] x) {
    long a = x[0], b = x[1], c = x[2];
    return switch ((int) number) {
      case 123 -> affinity((int) a, b, c);
      case 124 -> { Thread.yield(); yield 0; }
      case 168 -> { // getcpu: as sched_getcpu, CPU 0 on the guest's only NUMA node
        try {
          if (a != 0) mem.write(a, 4, 0);
          if (b != 0) mem.write(b, 4, 0);
          yield 0;
        } catch (ArmMemory.Fault fault) { yield -14; }
      }
      case 172 -> ProcessHandle.current().pid();
      case 174, 175, 176, 177 -> 10000;
      case 178 -> rt.vm.threads.tid();
      case 215 -> maps.release(a, b) ? 0 : -22;
      case 222 -> (x[3] & 32) == 0 ? -38 : Math.max(-12, maps.map(a, b, (int) c, (int) x[3], null, 0));
      case 226 -> maps.protect(a, b, (int) c) ? 0 : -13;
      case 278 -> { // getrandom can return a short read
        if (b < 0 || (c & ~3L) != 0) yield -22;
        byte[] bytes = new byte[(int) Math.min(b, 65536)];
        RandomSource.source.nextBytes(bytes);
        mem.put(a, bytes);
        yield bytes.length;
      }
      default -> -38; // ENOSYS
    };
  }

  // Model the same contiguous CPUs as sysconf. Linux returns bytes written, libc returns zero
  // and clears the tail of a larger cpu_set_t. No host thread's actual affinity is queried.
  private long affinity(int pid, long length, long mask) {
    if (pid != 0 && pid != rt.vm.threads.tid() && pid != ProcessHandle.current().pid()) return -3;
    int count = Runtime.getRuntime().availableProcessors();
    int bytes = ((count + 63) / 64) * 8;
    if (length < bytes || (length & 7) != 0) return -22;
    if (mask == 0) return -14;
    byte[] bits = new byte[bytes];
    for (int i = 0; i < count; i++) bits[i / 8] |= 1 << (i % 8);
    mem.put(mask, bits);
    return bytes;
  }

  static int size(long value) {
    if (value < 0 || value > ArmMemory.LIMIT) throw new IllegalArgumentException("ARM64 invalid allocation or transfer length");
    return (int) value;
  }

  private long allocate(ArmCpu cpu, long size, long alignment) {
    if (size >= 0 && size <= ArmMemory.LIMIT) try { return mem.allocateAligned(size, alignment); }
    catch (IllegalArgumentException full) {} // over the guest's limit, as on a phone out of memory
    errno(cpu, 12);
    return 0;
  }

  long realloc(long old, long size) {
    if (old != 0) {
      long prior = mem.heap.size(old);
      if (prior < 0) throw new IllegalArgumentException("invalid ARM64 realloc");
      if (size <= prior && size >= prior / 2) return old;
      long address = mem.allocate(size);
      mem.copy(address, old, Math.min(prior, size));
      mem.heap.free(old);
      return address;
    }
    return mem.allocate(size);
  }

  synchronized long literal(String text) {
    return strings.computeIfAbsent(text, key -> {
      byte[] bytes = key.getBytes(StandardCharsets.UTF_8);
      long addr = mem.allocate(bytes.length + 1);
      mem.put(addr, bytes);
      return addr;
    });
  }

  static String errorText(int error) {
    return switch (error) {
      case 0 -> "Success";
      case 1 -> "Operation not permitted";
      case 2 -> "No such file or directory";
      case 3 -> "No such process";
      case 4 -> "Interrupted system call";
      case 5 -> "I/O error";
      case 9 -> "Bad file descriptor";
      case 11 -> "Try again";
      case 12 -> "Out of memory";
      case 13 -> "Permission denied";
      case 14 -> "Bad address";
      case 16 -> "Device or resource busy";
      case 17 -> "File exists";
      case 19 -> "No such device";
      case 20 -> "Not a directory";
      case 21 -> "Is a directory";
      case 22 -> "Invalid argument";
      case 24 -> "Too many open files";
      case 25 -> "Not a typewriter";
      case 28 -> "No space left on device";
      case 29 -> "Illegal seek";
      case 30 -> "Read-only file system";
      case 32 -> "Broken pipe";
      case 33 -> "Math argument out of domain of func";
      case 34 -> "Math result not representable";
      case 38 -> "Function not implemented";
      case 39 -> "Directory not empty";
      case 84 -> "Illegal byte sequence";
      case 97 -> "Address family not supported by protocol";
      case 98 -> "Address already in use";
      case 99 -> "Cannot assign requested address";
      case 88 -> "Socket operation on non-socket";
      case 89 -> "Destination address required";
      case 90 -> "Message too long";
      case 94 -> "Socket type not supported";
      case 95 -> "Operation not supported on transport endpoint";
      case 113 -> "No route to host";
      case 35 -> "Resource deadlock avoided";
      case 36 -> "File name too long";
      case 40 -> "Too many symbolic links encountered";
      case 61 -> "No data available";
      case 114 -> "Operation already in progress";
      case 101 -> "Network is unreachable";
      case 104 -> "Connection reset by peer";
      case 106 -> "Transport endpoint is already connected";
      case 107 -> "Transport endpoint is not connected";
      case 110 -> "Connection timed out";
      case 111 -> "Connection refused";
      case 115 -> "Operation now in progress";
      default -> "Unknown error " + error;
    };
  }

  /**
   * A system property as Java reads it (android.os.SystemProperties: --prop's and --build's, else the Build field's), so that
   * the two agree: Dart takes no ro.build.display.id for an error (issue 1672). The API level and the codename are asked
   * for by the NDK's own checks, anywhere, and the ABI is this processor's: neither runs the app's Java.
   */
  private String property(String key) {
    String configured = ArtProps.of(rt.vm).get(rt.vm, key);
    if (configured != null) return configured;
    return switch (key) {
      case "ro.build.version.sdk" -> "37";
      case "ro.build.version.codename" -> "REL";
      case "ro.product.cpu.abi", "ro.product.cpu.abilist", "ro.product.cpu.abilist64" -> "arm64-v8a";
      default -> {
        String value = (String) rt.vm.callStatic("Landroid/os/SystemProperties;", "get", "(Ljava/lang/String;)Ljava/lang/String;", key);
        yield value.isEmpty() || value.equals("unknown") ? null : value;
      }
    };
  }

  // -- Descriptors, whatever is behind them

  /** A Java pipe may block. Never wait while holding the guest file or descriptor table lock. */
  private long pipe(ArmCpu cpu, Descriptors.End end, long ptr, long length, boolean read) {
    if (length < 0) return fail(cpu, 22);
    int count = (int) Math.min(length, 65536);
    try {
      if (read && end instanceof Descriptors.Source source) {
        byte[] buffer = new byte[count];
        int n, depth = mem.idle.pause();
        try { n = source.read(buffer, 0, count); }
        finally { mem.idle.resume(depth); }
        if (n <= 0) return 0;
        mem.put(ptr, buffer, 0, n);
        return n;
      }
      if (!read && end instanceof Descriptors.Sink sink) {
        byte[] buffer = mem.get(ptr, count);
        int depth = mem.idle.pause();
        try { return sink.transfer(buffer, 0, count); }
        finally { mem.idle.resume(depth); }
      }
      return fail(cpu, 9);
    } catch (Descriptors.WouldBlock e) { return fail(cpu, 11); }
    catch (java.io.InterruptedIOException e) { return fail(cpu, 4); }
    catch (java.io.IOException e) { return fail(cpu, read ? 5 : 32); }
  }

  private long transfer(ArmCpu cpu, int fd, long ptr, long count, boolean read) {
    files.descriptors.reap(rt.vm);
    Descriptors.Fd guest = files.descriptors.get(fd);
    if (guest != null && guest.input != null) return pipe(cpu, guest.input, ptr, count, read);
    if (guest != null || files.regular(fd)) return files.transfer(cpu, fd, ptr, count, -1, read, false);
    if (looper.socket(fd)) return looper.net.transfer(cpu, fd, ptr, count, read);
    try { return looper.transfer(fd, ptr, count, read, cpu.tls); }
    finally { looper.net.unix.flush(); } // a read can pass descriptors that nobody received
  }

  long read(ArmCpu cpu, int fd, long to, long count) { return transfer(cpu, fd, to, count, true); }

  long write(ArmCpu cpu, int fd, long from, long count) {
    return transfer(cpu, fd, from, count, false);
  }

  long seek(ArmCpu cpu, int fd, long offset, int whence) { return files.call("lseek", cpu, fd, offset, whence); }
  long open(ArmCpu cpu, long path, int flags) { return files.call("open", cpu, path, flags, 0666); }

  long close(ArmCpu cpu, int fd) { return files.close(fd) || looper.close(fd) ? 0 : fail(cpu, 9); }

  /** What dup2 replaces, if it was open. */
  void closeQuietly(int fd) { if (!files.close(fd)) looper.close(fd); }

  /** readv, writev and their positioned forms. */
  private long vector(ArmCpu cpu, String name) {
    boolean read = name.contains("read"), positioned = name.startsWith("p");
    int fd = (int) cpu.x[0], count = (int) cpu.x[2];
    long list = cpu.x[1], at = cpu.x[3], done = 0;
    if (count < 0 || count > 1024) return fail(cpu, 22);
    for (int i = 0; i < count; i++) {
      long ptr = mem.read(list + 16L * i, 8), length = mem.read(list + 16L * i + 8, 8);
      if (length == 0) continue;
      long n = positioned ? files.transfer(cpu, fd, ptr, length, at + done, read, true) : read ? read(cpu, fd, ptr, length) : write(cpu, fd, ptr, length);
      if (n < 0) return done == 0 ? -1 : done;
      done += n;
      if (n < length) break;
    }
    return done;
  }

  private long copyFile(ArmCpu cpu, int out, int in, long offset, long count) { // sendfile
    long buffer = mem.allocate(65536), done = 0, at = offset == 0 ? -1 : mem.read(offset, 8);
    try {
      while (done < count) {
        long want = Math.min(65536, count - done);
        long n = at >= 0 ? files.transfer(cpu, in, buffer, want, at + done, true, true) : read(cpu, in, buffer, want);
        if (n < 0) return done == 0 ? -1 : done;
        if (n == 0) break;
        for (long sent = 0; sent < n;) {
          long k = write(cpu, out, buffer + sent, n - sent);
          if (k < 0) return done + sent == 0 ? -1 : done + sent;
          sent += k;
        }
        done += n;
      }
      if (at >= 0) mem.write(offset, 8, at + done);
      return done;
    } finally { mem.free(buffer); }
  }

  private void sort(long base, long count, long width, long compare, long extra) {
    int n = size(count), w = size(width);
    if (n <= 1 || w == 0) return;
    byte[] source = mem.get(base, size(count * width));
    Integer[] order = new Integer[n];
    for (int i = 0; i < n; i++) order[i] = i * w;
    // The array stays as it was until every comparison is done.
    Arrays.sort(order, (i, j) -> (int) rt.function(compare, base + i, base + j, extra));
    byte[] sorted = new byte[source.length];
    for (int i = 0; i < n; i++) System.arraycopy(source, order[i], sorted, i * w, w);
    mem.put(base, sorted);
  }

  private long map(ArmCpu cpu) { // mmap
    long[] x = cpu.x;
    long a = x[0], b = x[1];
    int prot = (int) x[2], flags = (int) x[3];
    long result = -1;
    if ((flags & 32) != 0) { // MAP_ANONYMOUS
      if ((flags & 3) != 0) result = maps.map(a, b, prot, flags, null, 0);
    } else {
      Descriptors.SharedBlock sb = files.sharedBlock((int) x[4]);
      if (sb != null) {
        if ((flags & 3) == 0 || b <= 0 || x[5] < 0 || (x[5] & 4095) != 0 || b > sb.size() - x[5]) return fail(cpu, 22);
        int may = sb.protection(); // setProtect limits future maps, never the ones already made
        if ((prot & ~may) != 0) return fail(cpu, 1);
        if ((flags & 3) == 1 && mem.host == null) {
          if ((flags & 16) != 0) return fail(cpu, 22); // an array alias cannot replace an arbitrary address
          result = mem.mapShared(sb.bytes, (int) x[5], (int) b, ArmMaps.readable(prot), may);
          if (result == -1) return fail(cpu, 12);
          mappings.put(result, (int) b);
          return result;
        }
        if ((flags & 3) == 1 && a == 0 && x[5] == 0) {
          result = mem.allocateShared(sb.bytes);
          mappings.put(result, (int) b);
          return result;
        }
        result = maps.map(a, b, 3, flags, null, 0);
        if (result == -1) return fail(cpu, 12);
        mem.put(result, Arrays.copyOfRange(sb.bytes, (int) x[5], (int) (x[5] + b)));
        if (prot != 3 && !maps.protect(result, b, prot)) { maps.release(result, b); return fail(cpu, 1); }
        return result;
      }
      Vm.Obj file = files.descriptor((int) x[4]);
      if (file == null && !files.regular((int) x[4])) return fail(cpu, 9);
      GuestFiles.Entry entry = file != null && file.data instanceof GuestFiles.Cursor cursor
          ? rt.vm.storage.status(cursor.path, file) : null;
      if ((flags & 3) == 1 && (prot & 2) != 0) {
        // Alias the guest file itself, including when the requested view starts part way in.
        if (mem.host == null && entry != null && entry.size() <= GuestFiles.LIMIT) {
          if (b <= 0 || x[5] < 0 || (x[5] & 4095) != 0 || b > entry.size() - x[5]
              || entry.size() > ArmMemory.LIMIT) return fail(cpu, 22);
          GuestFiles.Node backing = rt.vm.storage.pin(file, (int) entry.size());
          if (backing == null) return fail(cpu, 22);
          try {
            result = maps.share(a, b, prot, flags, entry, x[5], backing);
            return result < 0 ? fail(cpu, 22) : result;
          } finally {
            if (result < 0) backing.unpin();
          }
        }
        byte[] bytes = file != null && a == 0 && x[5] == 0 && b > 0 && b <= GuestFiles.LIMIT ? rt.vm.storage.sharedBytes(file, (int) b) : null;
        if (bytes != null) {
          result = mem.allocateShared(bytes);
          mappings.put(result, (int) b);
          return result;
        }
      } else {
        ArmMemory.Backing later = x[5] >= 0 && (x[5] & 4095) == 0 && b >= 4 * ArmMemory.PAGE ? files.fixed((int) x[4]) : null;
        byte[] bytes = later != null ? null : files.contents((int) x[4], x[5], b);
        // A concurrent maps reader must see the final protection, never the temporary write access.
        synchronized (maps) {
          if (bytes != null || later != null) result = maps.map(a, b, 3, flags, entry, x[5]);
          if (result != -1) {
            if (later != null) mem.load(result, b, later, x[5]);
            else mem.put(result, bytes);
            if (prot != 3 && !maps.protect(result, b, prot)) { maps.release(result, b); result = -1; }
          }
        }
      }
    }
    return result == -1 ? fail(cpu, (flags & 32) != 0 ? 12 : 22) : result;
  }

  private RuntimeException abort(ArmCpu cpu, String cause) {
    String message = abortMessage == 0 ? "" : ": " + mem.string(abortMessage, 4096);
    return new IllegalStateException("ARM64 " + cause + message + rt.elf.backtrace(cpu));
  }

  /** The struct sigaction of a signal. */
  byte[] registered(int signal) { synchronized (actions) { return actions[signal].clone(); } }

  /** A signal the guest sends itself. Without a handler, those that end a process do so here too. */
  private long raise(ArmCpu cpu, ArmRuntime.State s, int signal) {
    if (signal == 0) return 0;
    if (signal < 0 || signal >= actions.length) return fail(cpu, 22);
    if ((s.signalMask & 1L << signal - 1) != 0) return checked(cpu, -rt.signals.send(s.threadId, signal, null));
    if (cpu.handler) {
      rt.signals.raise(cpu, signal);
      return 0;
    }
    long handler;
    int flags;
    synchronized (actions) {
      var action = java.nio.ByteBuffer.wrap(actions[signal]).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      flags = action.getInt(0);
      handler = action.getLong(8);
    }
    if (ArmSignals.ignored(signal, handler)) return 0;
    if (handler == 0) throw abort(cpu, "signal " + signal);
    long info = mem.allocate(128 + 4560);
    try {
      mem.write(info, 4, signal);
      rt.signalHandler(handler, flags, signal, (flags & 4) != 0 ? info : 0, (flags & 4) != 0 ? info + 128 : 0);
    } finally { mem.free(info); }
    return 0;
  }

  private long mask(ArmCpu cpu, ArmRuntime.State s, String name) { // sigprocmask, pthread_sigmask
    // Bionic uses a per-thread, 64-bit mask.
    int how = (int) cpu.x[0];
    long b = cpu.x[1], c = cpu.x[2];
    if (b != 0 && (how < 0 || how > 2)) return name.startsWith("pthread_") ? 22 : fail(cpu, 22);
    long mask = b == 0 ? 0 : mem.read(b, 8) & ~ArmSignals.NEVER;
    if (c != 0) mem.write(c, 8, s.signalMask);
    if (b == 0) return 0;
    if (how == 0) s.signalMask |= mask;
    else if (how == 1) s.signalMask &= ~mask;
    else s.signalMask = mask;
    return 0;
  }

  private long action(ArmCpu cpu, long next, long previous, boolean simple) { // sigaction, signal
    int sig = (int) cpu.x[0];
    if (sig <= 0 || sig >= actions.length || (next != 0 || simple) && (sig == 9 || sig == 19)) return fail(cpu, 22);
    // No host handlers: raise() and ArmSignals deliver what guest threads send.
    synchronized (actions) {
      if (simple) {
        var old = java.nio.ByteBuffer.wrap(actions[sig]).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        long handler = old.getLong(8);
        old.putInt(0, 0).putLong(8, next);
        if (sig == 11 && next >>> 1 != 0) mem.blocks.precise = true;
        return handler;
      }
      byte[] bytes = next == 0 ? null : mem.get(next, 32);
      if (previous != 0) mem.put(previous, actions[sig]);
      if (bytes != null) {
        actions[sig] = bytes;
        if (sig == 11 && mem.read(next + 8, 8) >>> 1 != 0) mem.blocks.precise = true;
      }
    }
    return 0;
  }

  private long log(int priority, long tag, String text) {
    String name = priority <= 2 ? "v" : priority == 3 ? "d" : priority == 4 ? "i" : priority == 5 ? "w" : "e";
    rt.vm.callStatic("Landroid/util/Log;", name, "(Ljava/lang/String;Ljava/lang/String;)I", tag == 0 ? "" : mem.string(tag, 256), text);
    return 1;
  }

  private long limits(ArmCpu cpu, int pid, int resource, long set, long old) {
    if (pid != 0 && pid != ProcessHandle.current().pid()) return fail(cpu, 1);
    if (resource < 0 || resource >= ArtProc.LIMITS.size()) return fail(cpu, 22);
    ArtProc.Limit pair = ArtProc.LIMITS.get(resource);
    try {
      // Read both inputs before touching the output, which can be the same struct.
      if (set != 0) {
        long soft = mem.read(set, 8), hard = mem.read(set + 8, 8);
        if (Long.compareUnsigned(soft, hard) > 0) return fail(cpu, 22);
        // The VM's resource limits are fixed.
        if (soft != pair.soft() || hard != pair.hard()) return fail(cpu, 1);
      }
      if (old != 0) {
        mem.put(old, java.nio.ByteBuffer.allocate(16).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            .putLong(pair.soft()).putLong(pair.hard()).array());
      }
      return 0;
    } catch (ArmMemory.Fault fault) { return fail(cpu, 14); }
  }

  static long configuration(int key) { // sysconf
    return switch (key) {
      case 0x00 -> 131072; // _SC_ARG_MAX
      case 0x06 -> 100;    // _SC_CLK_TCK
      case 0x0b -> FdNumbers.LIMIT;  // _SC_OPEN_MAX
      case 0x27, 0x28 -> 4096; // page size
      case 0x01, 0x02, 0x03 -> 99; // _SC_BC_BASE_MAX, DIM and SCALE
      case 0x04 -> 1000;   // _SC_BC_STRING_MAX
      case 0x05 -> ArtProc.LIMITS.get(6).soft(); // _SC_CHILD_MAX
      case 0x07 -> 2;      // _SC_COLL_WEIGHTS_MAX
      case 0x08 -> 32;     // _SC_EXPR_NEST_MAX
      case 0x09 -> 2048;   // _SC_LINE_MAX
      case 0x0a -> 65536;  // _SC_NGROUPS_MAX
      case 0x0c -> 128;    // _SC_PASS_MAX
      // POSIX options this C library has: job control, saved ids, the version, fsync, mappings, locks, protection, real
      // time signals, semaphores, synchronized I/O, timers, threads and their attributes.
      case 0x17, 0x18 -> 1;
      case 0x19, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, 0x41, 0x42, 0x43, 0x45, 0x46, 0x4f, 0x50, 0x51, 0x52, 0x53, 0x55 -> 200809;
      case 0x1a -> 255;    // _SC_RE_DUP_MAX
      case 0x1b -> 20;     // _SC_STREAM_MAX
      case 0x1c -> 6;      // _SC_TZNAME_MAX
      case 0x26 -> 1024;   // _SC_IOV_MAX
      case 0x47, 0x48 -> 1024; // getgrgid's and getpwuid's buffers
      case 0x49 -> 256;    // _SC_LOGIN_NAME_MAX
      case 0x4a -> 4;      // _SC_THREAD_DESTRUCTOR_ITERATIONS
      case 0x4b -> 128;    // _SC_THREAD_KEYS_MAX
      case 0x4c -> 16384;  // _SC_THREAD_STACK_MIN
      case 0x4d -> 2048;   // _SC_THREAD_THREADS_MAX
      case 0x4e -> 32;     // _SC_TTY_NAME_MAX
      case 0x60, 0x61 -> Runtime.getRuntime().availableProcessors();
      case 0x62 -> 7600 * 256;
      case 0x63 -> 3800 * 256;
      case 0x94 -> 64;     // L1 data cache line
      default -> -1;
    };
  }

  long call(String name, ArmCpu cpu, ArmRuntime.State state) {
    ArmImport f = bind(name);
    if (f == null) throw new UnsupportedOperationException("ARM64 unsupported import " + name);
    return f.call(cpu, state);
  }

  /** The function, or null if this Android does not have it. */
  ArmImport bind(String name) {
    ArmImport f = own(name);
    if (f == null) f = text.bind(name);
    if (f == null) f = sync.bind(name);
    if (f == null) f = streams.bind(name);
    if (f == null) f = ArmMath.bind(name);
    if (f == null) f = time.bind(name);
    if (f == null) f = ArmJump.bind(name);
    if (f == null) f = input.bind(name);
    if (f == null) f = looper.frames.bind(name);
    if (f == null) f = gl.bind(name);
    if (f == null) f = zlib.bind(name);
    if (f == null) f = zlib.bindFile(name);
    if (f == null) f = bitmaps.bind(name);
    if (f == null && name.startsWith("AConfiguration_")) f = ArmConfiguration.bind(name, mem, assets);
    if (f == null) f = posix.bind(name);
    return f;
  }

  /** Whether the function works on the caller's memory and threads alone, by the classes that have it. */
  boolean pure(String name) {
    return text.bind(name) != null || sync.has(name) || ArmMath.bind(name) != null || ArmJump.is(name) || zlib.bind(name) != null;
  }

  private ArmImport own(String name) {
    ArmMemory m = mem;
    return switch (name) {
      case "malloc" -> (cpu, s) -> allocate(cpu, cpu.x[0], 16);
      case "calloc" -> (cpu, s) -> {
        long bytes = Math.multiplyHigh(cpu.x[0], cpu.x[1]) != 0 ? -1 : cpu.x[0] * cpu.x[1];
        return allocate(cpu, bytes, 16);
      };
      case "realloc" -> (cpu, s) -> {
        if (cpu.x[0] != 0 && cpu.x[1] == 0) { m.heap.free(cpu.x[0]); return 0; }
        if (cpu.x[1] >= 0 && cpu.x[1] <= ArmMemory.LIMIT) try { return realloc(cpu.x[0], cpu.x[1]); }
        catch (IllegalArgumentException full) { if (cpu.x[0] != 0 && m.heap.size(cpu.x[0]) < 0) throw full; }
        errno(cpu, 12);
        return 0;
      };
      case "reallocarray" -> (cpu, s) -> realloc(cpu.x[0], size(Math.multiplyExact(cpu.x[1], cpu.x[2])));
      case "free", "cfree", "sdallocx" -> (cpu, s) -> { m.heap.free(cpu.x[0]); return 0; };
      case "malloc_usable_size" -> (cpu, s) -> cpu.x[0] == 0 ? 0 : m.heap.size(cpu.x[0]);
      case "posix_memalign" -> (cpu, s) -> {
        long align = cpu.x[1];
        if (align < 8 || (align & align - 1) != 0) return 22;
        if (cpu.x[2] < 0 || cpu.x[2] > ArmMemory.LIMIT) return 12;
        try { m.write(cpu.x[0], 8, m.allocateAligned(cpu.x[2], align)); }
        catch (IllegalArgumentException unavailable) { return 12; }
        return 0;
      };
      case "memalign", "aligned_alloc" -> (cpu, s) -> allocate(cpu, cpu.x[1], Math.max(16, Long.highestOneBit(cpu.x[0])));
      case "valloc" -> (cpu, s) -> allocate(cpu, cpu.x[0], 4096);
      case "mallopt", "malloc_trim" -> (cpu, s) -> 1; // tuning of another allocator
      case "mmap", "mmap64" -> (cpu, s) -> map(cpu);
      case "mremap" -> (cpu, s) -> checked(cpu, (cpu.x[3] & ~1L) != 0 ? -22 : maps.resize(cpu.x[0], cpu.x[1], cpu.x[2], (cpu.x[3] & 1) != 0));
      case "mprotect" -> (cpu, s) -> maps.protect(cpu.x[0], cpu.x[1], (int) cpu.x[2]) ? 0 : fail(cpu, 13);
      case "madvise", "posix_madvise" -> (cpu, s) -> {
        // Only DONTNEED and FREE change what the guest can see. The rest is advice to a pager this VM has not.
        int advice = (int) cpu.x[2];
        if (advice == 4 || advice == 8 && name.equals("madvise")) maps.drop(cpu.x[0], cpu.x[1]);
        return 0;
      };
      case "munmap" -> (cpu, s) -> {
        if (mappings.remove(cpu.x[0]) != null) { m.free(cpu.x[0]); return 0; }
        return maps.release(cpu.x[0], cpu.x[1]) ? 0 : fail(cpu, 22);
      };
      case "msync" -> (cpu, s) -> (cpu.x[0] & 4095) != 0 || (cpu.x[2] & 5) == 5 ? fail(cpu, 22) : 0;
      case "mlock", "munlock" -> (cpu, s) -> 0; // shared mappings are the file, and nothing is paged out
      case "mincore" -> (cpu, s) -> {
        long at = cpu.x[0], pages = cpu.x[1] + 4095 >>> 12;
        if ((at & 4095) != 0) return fail(cpu, 22);
        for (long i = 0; i < pages; i++) if (!m.mapped(at + (i << 12))) return fail(cpu, 12);
        for (long i = 0; i < pages; i++) m.write(cpu.x[2] + i, 1, 1); // nothing is paged out
        return 0;
      };
      case "sysinfo" -> (cpu, s) -> {
        long at = cpu.x[0], total = 7600L << 20, free = 3800L << 20; // as /proc/meminfo
        m.put(at, new byte[112]);
        m.write(at, 8, java.lang.management.ManagementFactory.getRuntimeMXBean().getUptime() / 1000 + 60);
        m.write(at + 32, 8, total);
        m.write(at + 40, 8, free);
        m.write(at + 80, 2, 400); // processes
        m.write(at + 104, 4, 1);
        return 0;
      };

      case "qsort" -> (cpu, s) -> { sort(cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3], 0); return 0; };
      case "qsort_r" -> (cpu, s) -> { sort(cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3], cpu.x[4]); return 0; };
      case "bsearch" -> (cpu, s) -> {
        long key = cpu.x[0], base = cpu.x[1], low = 0, high = cpu.x[2] - 1, width = cpu.x[3], compare = cpu.x[4];
        while (low <= high) {
          long mid = low + high >>> 1, at = base + mid * width;
          int r = (int) rt.function(compare, key, at);
          if (r == 0) return at;
          if (r < 0) high = mid - 1; else low = mid + 1;
        }
        return 0;
      };
      case "abs" -> (cpu, s) -> Math.abs((int) cpu.x[0]);
      case "labs", "llabs", "imaxabs" -> (cpu, s) -> Math.abs(cpu.x[0]);
      case "div" -> (cpu, s) -> ((int) cpu.x[0] / (int) cpu.x[1]) & 0xffffffffL | (long) ((int) cpu.x[0] % (int) cpu.x[1]) << 32;
      case "ldiv", "lldiv", "imaxdiv" -> (cpu, s) -> {
        long a = cpu.x[0], b = cpu.x[1];
        cpu.x[1] = a % b;
        return a / b;
      };
      case "rand", "random", "lrand48" -> (cpu, s) -> { synchronized (random) { return random.nextInt() & 0x7fffffff; } };
      case "srand", "srandom", "srand48" -> (cpu, s) -> { synchronized (random) { random.setSeed(cpu.x[0]); } return 0; };
      case "drand48" -> (cpu, s) -> { synchronized (random) { return ArmMath.result(cpu, random.nextDouble(), false); } };
      case "rand_r" -> (cpu, s) -> {
        long next = m.read(cpu.x[0], 4) * 1103515245 + 12345;
        m.write(cpu.x[0], 4, next);
        return next >>> 1 & 0x7fffffff;
      };
      case "arc4random" -> (cpu, s) -> RandomSource.source.nextInt() & 0xffffffffL;
      case "arc4random_uniform" -> (cpu, s) -> Integer.compareUnsigned((int) cpu.x[0], 2) < 0 ? 0 : RandomSource.source.nextLong(cpu.x[0] & 0xffffffffL);
      case "arc4random_buf", "getrandom", "getentropy" -> (cpu, s) -> {
        byte[] bytes = new byte[size(cpu.x[1])];
        RandomSource.source.nextBytes(bytes);
        m.put(cpu.x[0], bytes);
        return name.equals("getrandom") ? bytes.length : 0;
      };

      case "__errno" -> (cpu, s) -> cpu.tls + 96;
      case "__get_h_errno" -> (cpu, s) -> cpu.tls + 100; // resolver errors have their own per-thread int
      case "__stack_chk_fail" -> (cpu, s) -> { throw new IllegalArgumentException("ARM64 stack protector failure" + rt.elf.backtrace(cpu)); };
      case "abort" -> (cpu, s) -> { throw abort(cpu, "abort"); };
      case "android_set_abort_message" -> (cpu, s) -> { abortMessage = cpu.x[0] == 0 ? 0 : literal(m.string(cpu.x[0], 4096)); return 0; };
      case "__assert2" -> (cpu, s) -> { throw abort(cpu, "assertion \"" + m.string(cpu.x[3], 4096) + "\" at " + m.string(cpu.x[0], 1024) + ":" + (int) cpu.x[1]); };
      case "__assert" -> (cpu, s) -> { throw abort(cpu, "assertion \"" + m.string(cpu.x[2], 4096) + "\" at " + m.string(cpu.x[0], 1024) + ":" + (int) cpu.x[1]); };
      case "exit", "_exit", "_Exit", "quick_exit" -> (cpu, s) -> {
        rt.vm.callStatic("Ljava/lang/System;", "exit", "(I)V", (int) cpu.x[0]);
        throw new java.util.concurrent.CancellationException("the guest process has exited");
      };
      // Static destructors and fork handlers run when a process ends or forks. Neither happens inside this VM.
      case "__cxa_atexit", "__cxa_finalize", "__register_atfork", "atexit", "pthread_atfork", "at_quick_exit" -> (cpu, s) -> 0;
      case "execve", "execvp", "execv", "execl", "execlp", "execle", "execvpe" -> (cpu, s) -> {
        // Preserve guest lookup errors for explicit paths. Even an existing file never runs.
        if (cpu.x[0] == 0) return fail(cpu, 14);
        if ((name.equals("execvp") || name.equals("execlp") || name.equals("execvpe"))
            && !m.string(cpu.x[0], 4096).contains("/")) return fail(cpu, 13);
        return files.call("access", cpu, cpu.x[0], 0, 0) < 0 ? -1 : fail(cpu, 13);
      };
      case "fork", "vfork", "posix_spawn", "posix_spawnp" -> (cpu, s) ->
          name.startsWith("posix") ? 13 : fail(cpu, 13); // no other process is allowed
      case "waitpid", "wait", "wait4", "waitid" -> (cpu, s) -> fail(cpu, 10); // ECHILD
      case "system" -> (cpu, s) -> cpu.x[0] == 0 ? 0 : fail(cpu, 13);

      case "getenv", "secure_getenv" -> (cpu, s) -> { Long value = environment.get(m.string(cpu.x[0], 4096)); return value == null ? 0 : value; };
      case "setenv" -> (cpu, s) -> {
        if (cpu.x[0] == 0 || cpu.x[1] == 0) return fail(cpu, 22);
        String key = m.string(cpu.x[0], 4096);
        if (key.isEmpty() || key.contains("=")) return fail(cpu, 22);
        if ((int) cpu.x[2] != 0 || !environment.containsKey(key)) {
          String value = m.string(cpu.x[1], 65536);
          rt.vm.system.changed(key, value);
          variable(key, value);
        }
        return 0;
      };
      case "putenv" -> (cpu, s) -> {
        if (cpu.x[0] == 0) return fail(cpu, 22);
        String pair = m.string(cpu.x[0], 65536);
        int at = pair.indexOf('=');
        String key = at < 0 ? pair : pair.substring(0, at);
        if (key.isEmpty()) return fail(cpu, 22);
        rt.vm.system.changed(key, at < 0 ? null : pair.substring(at + 1));
        if (at < 0) environment.remove(key); else environment.put(key, cpu.x[0] + pair.substring(0, at + 1).getBytes(StandardCharsets.UTF_8).length);
        syncEnviron();
        return 0;
      };
      case "unsetenv" -> (cpu, s) -> {
        if (cpu.x[0] == 0) return fail(cpu, 22);
        String key = m.string(cpu.x[0], 4096);
        if (key.isEmpty() || key.contains("=")) return fail(cpu, 22);
        rt.vm.system.changed(key, null);
        variable(key, null);
        return 0;
      };

      case "sched_yield" -> (cpu, s) -> { Thread.yield(); return 0; };
      case "sched_getaffinity" -> (cpu, s) -> {
        long used = affinity((int) cpu.x[0], cpu.x[1], cpu.x[2]);
        if (used < 0) return fail(cpu, (int) -used);
        if (used < cpu.x[1]) m.fill(cpu.x[2] + used, cpu.x[1] - used, 0);
        return 0;
      };
      case "sched_setaffinity" -> (cpu, s) -> 0; // a hint to a scheduler that is the host's own
      case "__sched_cpucount" -> (cpu, s) -> {
        int n = 0;
        for (long i = 0; i < cpu.x[0]; i++) n += Long.bitCount(m.read(cpu.x[1] + i, 1));
        return n;
      };
      case "sched_get_priority_max", "sched_get_priority_min" -> (cpu, s) -> (int) cpu.x[0] == 1 || (int) cpu.x[0] == 2 ? name.endsWith("max") ? 99 : 1 : 0;
      case "sched_getcpu" -> (cpu, s) -> 0;
      case "sched_getscheduler", "sched_setscheduler", "sched_getparam", "sched_setparam", "sched_rr_get_interval" ->
          (cpu, s) -> {
            int tid = (int) cpu.x[0];
            if (tid < 0) return fail(cpu, 22);
            if (tid != 0 && tid != s.tid && rt.vm.threads.findByTid(tid) == null) return fail(cpu, 3);
            // Guest threads have the normal scheduling policy and priority zero.
            if (name.equals("sched_getscheduler")) return 0;
            boolean policy = name.equals("sched_setscheduler");
            if (policy && (int) cpu.x[1] != 0) return fail(cpu, 1);
            long arg = cpu.x[policy ? 2 : 1];
            if (arg == 0) return fail(cpu, 22);
            if (name.equals("sched_getparam")) m.write(arg, 4, 0);
            else if (name.equals("sched_rr_get_interval")) looper.putTime(arg, 0);
            else if (m.read(arg, 4) != 0) return fail(cpu, 22);
            return 0;
          };
      case "getpid", "getpgrp", "getpgid", "getsid" -> (cpu, s) -> ProcessHandle.current().pid();
      case "getppid" -> (cpu, s) -> 1;
      case "gettid" -> (cpu, s) -> s.tid;
      // setfsuid and setfsgid return the previous ID even if refused. The guest identity never changes.
      case "getuid", "getgid", "geteuid", "getegid", "setfsuid", "setfsgid" -> (cpu, s) -> 10000;
      case "setuid", "setgid", "seteuid", "setegid" -> (cpu, s) -> (int) cpu.x[0] == 10000 ? 0 : fail(cpu, 1);
      case "setgroups", "setpgid", "setsid", "chroot", "mount", "umount2" -> (cpu, s) -> fail(cpu, 1);
      // Android lets an app set the nice value of its threads. It is recorded, and the host's scheduler left alone.
      case "getpriority" -> (cpu, s) -> ((GuestThreads.State) rt.vm.threads.current().data).nice;
      case "setpriority" -> (cpu, s) -> {
        if ((int) cpu.x[0] != 0 || (int) cpu.x[1] != 0 && (int) cpu.x[1] != s.tid) return fail(cpu, 3);
        ((GuestThreads.State) rt.vm.threads.current().data).nice = Math.max(-20, Math.min(19, (int) cpu.x[2]));
        return 0;
      };
      case "nice" -> (cpu, s) -> (int) cpu.x[0] >= 0 ? 0 : fail(cpu, 1);
      case "umask" -> (cpu, s) -> 077;
      case "getrlimit", "getrlimit64" -> (cpu, s) -> cpu.x[1] == 0 ? fail(cpu, 14) : limits(cpu, 0, (int) cpu.x[0], 0, cpu.x[1]);
      case "setrlimit", "setrlimit64" -> (cpu, s) -> cpu.x[1] == 0 ? fail(cpu, 14) : limits(cpu, 0, (int) cpu.x[0], cpu.x[1], 0);
      case "prlimit", "prlimit64" -> (cpu, s) -> limits(cpu, (int) cpu.x[0], (int) cpu.x[1], cpu.x[2], cpu.x[3]);
      case "getrusage" -> (cpu, s) -> {
        m.fill(cpu.x[1], 144, 0);
        long us = Stats.cpuMillis() * 1000;
        m.write(cpu.x[1], 8, us / 1_000_000);
        m.write(cpu.x[1] + 8, 8, us % 1_000_000);
        m.write(cpu.x[1] + 32, 8, m.used() / 1024);
        return 0;
      };
      case "uname" -> (cpu, s) -> {
        String[] fields = {"Linux", "localhost", "6.6.0-android15", "#1 SMP PREEMPT", "aarch64", "(none)"};
        m.fill(cpu.x[0], 65 * 6, 0);
        for (int i = 0; i < 6; i++) m.put(cpu.x[0] + 65L * i, fields[i].getBytes(StandardCharsets.UTF_8));
        return 0;
      };
      case "sysconf" -> (cpu, s) -> { long r = configuration((int) cpu.x[0]); return r < 0 ? fail(cpu, 22) : r; };
      case "pathconf", "fpathconf" -> (cpu, s) -> switch ((int) cpu.x[1]) {
        case 2, 3, 4 -> 255; // _PC_MAX_CANON, _PC_MAX_INPUT, _PC_NAME_MAX
        case 5 -> 4096; // _PC_PATH_MAX
        default -> fail(cpu, 22);
      };
      case "getpagesize" -> (cpu, s) -> 4096;
      case "getauxval" -> (cpu, s) -> auxiliary((int) cpu.x[0]);
      case "syscall" -> (cpu, s) -> {
        long number = cpu.x[0];
        System.arraycopy(cpu.x, 1, cpu.x, 0, 7);
        return checked(cpu, kernel.call(cpu, s, number));
      };
      case "prctl" -> (cpu, s) -> {
        GuestThreads.State thread = (GuestThreads.State) rt.vm.threads.current().data;
        int option = (int) cpu.x[0];
        if (option == 16) { // PR_GET_NAME
          byte[] bytes = Arrays.copyOf(thread.name.getBytes(StandardCharsets.UTF_8), 16);
          bytes[15] = 0;
          m.put(cpu.x[1], bytes);
          return 0;
        }
        if (option == 15) { // PR_SET_NAME
          byte[] bytes = m.get(cpu.x[1], (int) m.find(cpu.x[1], 0, 15));
          thread.name = new String(bytes, StandardCharsets.UTF_8);
          return 0;
        }
        if (option == 3) return 1; // PR_GET_DUMPABLE
        // Names for mappings, dumps, ptracers and timer slack: nothing here reads them.
        if (option == 0x53564d41 || option == 4 || option == 0x59616d61 || option == 29) return 0;
        return fail(cpu, 22);
      };
      case "ptrace" -> (cpu, s) -> fail(cpu, 1);

      case "sigaction", "sigaction64" -> (cpu, s) -> action(cpu, cpu.x[1], cpu.x[2], false);
      case "signal", "bsd_signal", "sysv_signal" -> (cpu, s) -> action(cpu, cpu.x[1], 0, true);
      case "sigfillset", "sigemptyset" -> (cpu, s) -> { m.write(cpu.x[0], 8, name.equals("sigfillset") ? -1L : 0L); return 0; };
      case "sigaddset", "sigdelset", "sigismember" -> (cpu, s) -> {
        if (cpu.x[1] < 1 || cpu.x[1] > 64) return fail(cpu, 22);
        long set = m.read(cpu.x[0], 8), bit = 1L << (cpu.x[1] - 1);
        if (name.equals("sigismember")) return (set & bit) != 0 ? 1 : 0;
        m.write(cpu.x[0], 8, name.equals("sigaddset") ? set | bit : set & ~bit);
        return 0;
      };
      case "sigprocmask", "sigprocmask64", "pthread_sigmask", "pthread_sigmask64" -> (cpu, s) -> mask(cpu, s, name);
      case "sigaltstack" -> (cpu, s) -> {
        long set = cpu.x[0], old = cpu.x[1], sp = 0, size = 0;
        boolean active = rt.host == null && s.onSignalStack(cpu.x[31]);
        if (set != 0) { // Read and validate before writing old, which can be the same stack_t.
          if (active) return fail(cpu, 1); // EPERM: the stack is in use
          int flags = (int) m.read(set + 8, 4);
          if ((flags & ~3) != 0) return fail(cpu, 22); // SS_ONSTACK | SS_DISABLE
          if ((flags & 2) == 0) {
            size = m.read(set + 16, 8);
            if (Long.compareUnsigned(size, 5120) < 0) return fail(cpu, 12); // Android ARM64 MINSIGSTKSZ
            sp = m.read(set, 8);
          }
        }
        if (old != 0) {
          m.write(old, 8, s.signalStack[0]);
          m.write(old + 8, 4, active ? 1 : s.signalStack[1]);
          m.write(old + 16, 8, s.signalStack[2]);
        }
        if (set != 0) {
          s.signalStack[0] = sp;
          s.signalStack[1] = sp == 0 ? 2 : 0;
          s.signalStack[2] = sp == 0 ? 0 : size;
        }
        return 0;
      };
      case "raise" -> (cpu, s) -> raise(cpu, s, (int) cpu.x[0]);
      case "kill" -> (cpu, s) -> (int) cpu.x[0] == ProcessHandle.current().pid() ? raise(cpu, s, (int) cpu.x[1]) : fail(cpu, 1);
      case "tgkill" -> (cpu, s) -> (int) cpu.x[1] == s.tid ? raise(cpu, s, (int) cpu.x[2]) : checked(cpu, -rt.signals.send(0, (int) cpu.x[1], (int) cpu.x[2]));
      case "pthread_kill" -> (cpu, s) -> {
        int signal = (int) cpu.x[1];
        if (signal < 0 || signal > 64) return 22;
        if (cpu.x[0] == s.threadId && signal != 0 && (s.signalMask & 1L << signal - 1) == 0) return raise(cpu, s, signal);
        return rt.signals.send(cpu.x[0], signal, null);
      };
      case "pthread_sigqueue" -> (cpu, s) -> rt.signals.send(cpu.x[0], (int) cpu.x[1], new ArmSignals.ThreadEvent(-1, cpu.x[2]));
      case "sigpending" -> (cpu, s) -> { m.write(cpu.x[0], 8, s.inbox.pending & s.signalMask); return 0; };
      case "sigwait", "sigwait64" -> (cpu, s) -> {
        int result = rt.signals.await(s, m.read(cpu.x[0], 8), 0, 0);
        if (result < 0) return -result;
        m.write(cpu.x[1], 4, result);
        return 0;
      };
      case "sigwaitinfo", "sigwaitinfo64", "sigtimedwait", "sigtimedwait64" -> (cpu, s) -> checked(cpu,
          rt.signals.await(s, m.read(cpu.x[0], 8), cpu.x[1], name.startsWith("sigtimed") ? cpu.x[2] : 0));
      case "sigsuspend", "sigsuspend64" -> (cpu, s) -> { rt.signals.suspend(cpu, m.read(cpu.x[0], 8)); return fail(cpu, 4); };
      case "__libc_current_sigrtmin" -> (cpu, s) -> ArmSignals.RT_MIN;
      case "__libc_current_sigrtmax" -> (cpu, s) -> 64;

      case "pthread_self" -> (cpu, s) -> s.threadId;
      case "pthread_equal" -> (cpu, s) -> cpu.x[0] == cpu.x[1] ? 1 : 0;
      case "pthread_rwlock_init", "pthread_rwlock_destroy", "pthread_rwlock_unlock", "pthread_rwlock_rdlock", "pthread_rwlock_wrlock",
          "pthread_rwlock_tryrdlock", "pthread_rwlock_trywrlock", "pthread_rwlock_timedrdlock", "pthread_rwlock_timedwrlock" ->
          (cpu, s) -> threads.rwlock(name, cpu.x[0], cpu.x[1]);
      case "pthread_attr_init", "pthread_attr_destroy", "pthread_attr_setstacksize", "pthread_attr_getstacksize", "pthread_attr_setdetachstate", "pthread_attr_getdetachstate",
          "pthread_getattr_np", "pthread_attr_getstack", "pthread_attr_setstack", "pthread_attr_getguardsize", "pthread_attr_setschedpolicy",
          "pthread_attr_setschedparam", "pthread_attr_setscope", "pthread_create", "pthread_join", "pthread_detach", "pthread_exit",
          "pthread_gettid_np", "pthread_setname_np", "pthread_getname_np", "pthread_getschedparam", "pthread_setschedparam",
          "pthread_getcpuclockid", "sem_init", "sem_wait", "sem_trywait", "sem_timedwait", "sem_timedwait_monotonic_np",
          "sem_clockwait", "sem_post", "sem_destroy", "sem_getvalue" ->
          (cpu, s) -> threads.call(name, cpu.x, s);

      case "read", "__read_chk" -> (cpu, s) -> {
        if (name.startsWith("__") && Long.compareUnsigned(cpu.x[2], cpu.x[3]) > 0) throw new IllegalArgumentException("ARM64 transfer exceeds buffer");
        return files.directory((int) cpu.x[0]) ? fail(cpu, 21) : read(cpu, (int) cpu.x[0], cpu.x[1], cpu.x[2]);
      };
      case "write", "__write_chk" -> (cpu, s) -> {
        if (name.startsWith("__") && Long.compareUnsigned(cpu.x[2], cpu.x[3]) > 0) throw new IllegalArgumentException("ARM64 transfer exceeds buffer");
        return write(cpu, (int) cpu.x[0], cpu.x[1], cpu.x[2]);
      };
      case "readv", "writev", "preadv", "pwritev", "preadv64", "pwritev64" -> (cpu, s) -> vector(cpu, name);
      case "sendfile", "sendfile64" -> (cpu, s) -> copyFile(cpu, (int) cpu.x[0], (int) cpu.x[1], cpu.x[2], cpu.x[3]);
      case "memfd_create" -> (cpu, s) -> {
        if (cpu.x[0] == 0) return fail(cpu, 14);
        String title = m.string(cpu.x[0], 256);
        if (title.length() > 249) return fail(cpu, 22);
        if ((cpu.x[1] & ~7L) != 0) return fail(cpu, 22);
        int flags = 2 | ((cpu.x[1] & 1) != 0 ? 0x80000 : 0);
        return files.addUnnamed(cpu, flags);
      };
      case "ASharedMemory_create" -> (cpu, s) -> {
        long size = cpu.x[1];
        if (size == 0) return -22; // libandroid returns -EINVAL directly for an empty region
        if (size < 0 || size > (256L << 20)) return fail(cpu, 22);
        return files.addShared(cpu, new Descriptors.SharedRegion((int) size), 0x80002);
      };
      case "ASharedMemory_getSize" -> (cpu, s) -> {
        Descriptors.SharedBlock sb = files.sharedBlock((int) cpu.x[0]);
        return sb == null ? 0 : sb.size();
      };
      case "ASharedMemory_setProt" -> (cpu, s) -> {
        Descriptors.SharedBlock sb = files.sharedBlock((int) cpu.x[0]);
        if (sb == null) return fail(cpu, 22);
        int prot = (int) cpu.x[1];
        if (!sb.setProtect(prot)) return fail(cpu, 22);
        return 0;
      };
      case "ASharedMemory_dupFromJava" -> (cpu, s) -> {
        Object obj = s.refs.ref(cpu.x[1]);
        if (!(obj instanceof Vm.Obj memory) || !memory.type.equals("Landroid/os/SharedMemory;")) return -1;
        Object pfd;
        try { pfd = rt.vm.call(memory, "getFdDup", "()Landroid/os/ParcelFileDescriptor;"); }
        catch (Vm.Thrown t) { return -1; }
        if (!(pfd instanceof Vm.Obj o) || !(o.data instanceof Descriptors.Fd fd)) return -1;
        if (!(fd.input instanceof Descriptors.SharedBlock)) {
          Descriptors.close(rt.vm, fd);
          return -1;
        }
        return (int) rt.vm.call(o, "detachFd", "()I");
      };
      case "copy_file_range", "splice", "close_range" -> (cpu, s) -> fail(cpu, 38); // newer than what callers can rely on
      case "close" -> (cpu, s) -> close(cpu, (int) cpu.x[0]);
      case "dup", "dup2", "dup3" -> (cpu, s) -> {
        int from = (int) cpu.x[0], to = name.equals("dup") ? -1 : (int) cpu.x[1];
        if (!name.equals("dup") && (to < 0 || to >= FdNumbers.LIMIT)) return fail(cpu, 9);
        if (name.equals("dup3")) {
          if (from == to || (cpu.x[2] & ~0x80000L) != 0) return fail(cpu, 22);
        }
        long fd = files.duplicate(from, to, 0);
        if (fd >= 0) return fd;
        return looper.duplicate(from, to, 0, cpu.tls, name.equals("dup3") && cpu.x[2] != 0);
      };
      case "fcntl", "fcntl64" -> (cpu, s) -> {
        int fd = (int) cpu.x[0];
        Boolean cloexec = files.numbers.cloexec(fd);
        if (cloexec != null && cpu.x[1] == 1) return cloexec ? 1 : 0;
        if (cloexec != null && cpu.x[1] == 2) { files.numbers.cloexec(fd, (cpu.x[2] & 1) != 0); return 0; }
        if ((cpu.x[1] == 0 || cpu.x[1] == 1030) && (files.regular(fd) || files.directory(fd))) return files.duplicate(fd, -1, Math.max(0, (int) cpu.x[2]));
        if (files.directory(fd)) return cpu.x[1] == 1 ? 1 : 0;
        return files.regular(fd) ? files.call("fcntl", cpu) : looper.call("fcntl", cpu.x, cpu.tls);
      };
      case "ioctl" -> (cpu, s) -> {
        int fd = (int) cpu.x[0], request = (int) cpu.x[1];
        if (request == 0x5451 || request == 0x5450) { // FIOCLEX / FIONCLEX (ignores 3rd argument)
          long val = request == 0x5451 ? 1 : 0;
          if (files.numbers.cloexec(fd) != null) { files.numbers.cloexec(fd, val == 1); return 0; }
          if (files.regular(fd)) return files.call("fcntl", cpu, fd, 2, val);
          if (files.directory(fd)) return 0;
          return looper.call("fcntl", new long[]{fd, 2, val}, cpu.tls);
        }
        if (request == 0x5421) { // FIONBIO
          long on = m.read(cpu.x[2], 4) == 0 ? 0 : 0x800;
          return looper.call("fcntl", new long[]{fd, 4, on}, cpu.tls);
        }
        if (request == 0x541b && !files.regular(fd)) { // FIONREAD
          int n = looper.available(fd);
          if (n < 0) return fail(cpu, 9);
          m.write(cpu.x[2], 4, n);
          return 0;
        }
        if (request == 0x8933) { // SIOCGIFINDEX
          if (!looper.socket(fd) && !looper.known(fd)) return fail(cpu, 9);
          String ifname = m.string(cpu.x[2], 16);
          if ("lo".equals(ifname)) { m.write(cpu.x[2] + 16, 4, 1); return 0; }
          return fail(cpu, 19); // ENODEV
        }
        return fail(cpu, 25); // ENOTTY
      };
      case "isatty" -> (cpu, s) -> fail(cpu, 25) + 1;
      case "ftruncate", "ftruncate64" -> (cpu, s) -> {
        Vm.Obj file = files.descriptor((int) cpu.x[0]);
        if (file == null) return fail(cpu, 9);
        try {
          rt.vm.call(file, "setLength", "(J)V", cpu.x[1]);
          return 0;
        } catch (Vm.Thrown ignored) { return fail(cpu, 22); }
      };
      case "fts_open", "fts_read", "fts_children", "fts_set", "fts_close", "ftw", "ftw64", "nftw", "nftw64",
          "glob", "globfree" -> (cpu, s) -> files.walk.call(name, cpu);
      case "getcwd" -> (cpu, s) -> {
        long a = cpu.x[0], b = cpu.x[1];
        if (a != 0 && b == 0) { errno(cpu, 22); return 0; }
        byte[] path = (files.walk.cwd + "\0").getBytes(StandardCharsets.UTF_8);
        if (b != 0 && b < path.length) { errno(cpu, 34); return 0; }
        long result = a == 0 ? m.allocate(b == 0 ? path.length : size(b)) : a;
        m.put(result, path);
        return result;
      };
      case "chdir", "fchdir" -> (cpu, s) -> fail(cpu, 13);
      case "access" -> (cpu, s) -> {
        // Only model existence of the guest process and the calling thread's proc entries.
        String path = m.string(cpu.x[0], 4096);
        if (cpu.x[1] == 0 && (path.equals("/proc/self") || path.equals("/proc/self/task")
            || path.equals("/proc/self/task/" + rt.vm.threads.tid()))) return 0;
        return files.call(name, cpu);
      };
      case "basename", "dirname" -> (cpu, s) -> {
        String path = cpu.x[0] == 0 ? "" : m.string(cpu.x[0], 4096);
        while (path.length() > 1 && path.endsWith("/")) path = path.substring(0, path.length() - 1);
        int at = path.lastIndexOf('/');
        if (name.equals("basename")) return literal(path.isEmpty() ? "." : path.equals("/") ? path : path.substring(at + 1));
        return literal(at < 0 ? "." : at == 0 ? "/" : path.substring(0, at));
      };
      // Android LP64 has identical stat layouts.
      case "stat64" -> (cpu, s) -> files.call("stat", cpu);
      case "fstat64" -> (cpu, s) -> files.call("fstat", cpu);
      case "open64" -> (cpu, s) -> files.call("open", cpu);
      case "openat64" -> (cpu, s) -> files.call("openat", cpu);
      case "creat" -> (cpu, s) -> files.call("open", cpu, cpu.x[0], 0x241, cpu.x[1]);
      case "lstat", "lstat64", "readlink", "__readlink_chk", "readlinkat", "mkdir", "unlink", "rmdir", "utimes", "fchmod", "fchown",
          "pread", "pread64", "pwrite", "pwrite64", "__pread_chk", "__pread64_chk", "__pwrite_chk", "fsync", "fdatasync",
          "fstatat", "fstatat64", "__open_2", "open", "fstat", "stat", "__openat_2", "openat", "mkdirat", "faccessat",
          "opendir", "fdopendir", "readdir", "readdir64", "rewinddir", "closedir", "dirfd", "lseek", "lseek64", "rename", "renameat",
          "remove", "unlinkat", "realpath", "chmod", "fchmodat", "chown", "lchown", "link", "symlink", "symlinkat", "utimensat",
          "futimens", "utime", "truncate", "mkstemp", "mkstemps", "mkostemp", "statvfs", "fstatvfs", "statvfs64", "statfs",
          "statfs64", "fstatfs", "fstatfs64", "flock", "posix_fadvise", "posix_fadvise64" -> (cpu, s) -> files.call(name, cpu);

      case "ALooper_pollOnce" -> (cpu, s) -> looper.poll((int) cpu.x[0], cpu.tls, cpu.x[1], cpu.x[2], cpu.x[3]);
      case "ALooper_forThread", "ALooper_prepare", "ALooper_acquire", "ALooper_release", "ALooper_wake", "ALooper_addFd",
          "ALooper_removeFd", "socketpair", "eventfd", "epoll_create", "epoll_create1", "epoll_ctl", "epoll_wait", "epoll_pwait",
          "pipe", "pipe2", "poll", "ppoll", "__poll_chk", "timerfd_create", "timerfd_settime",
          "timerfd_gettime" -> (cpu, s) -> looper.call(name, cpu.x, cpu.tls);
      case "android_getaddrinfofornetwork" -> (cpu, s) -> looper.net.lookup(cpu.x[1], cpu.x[2], cpu.x[3], cpu.x[4]);
      case "android_res_nquery", "android_res_nsend", "android_res_nresult", "android_res_cancel" ->
          (cpu, s) -> ArmDns.call(rt, name, cpu.x);
      case "socket", "bind", "listen", "accept", "accept4", "connect", "getsockname", "getpeername", "shutdown", "setsockopt",
          "getsockopt", "send", "sendto", "sendmsg", "sendmmsg", "recv", "recvfrom", "__recvfrom_chk", "recvmsg", "recvmmsg",
          "getaddrinfo", "freeaddrinfo", "getnameinfo", "gai_strerror", "getifaddrs", "freeifaddrs", "gethostname",
          "if_nametoindex", "if_indextoname", "inet_pton", "inet_ntop", "inet_aton", "inet_addr", "inet_ntoa" ->
          (cpu, s) -> looper.net.call(name, cpu);
      case "eventfd_read" -> (cpu, s) -> read(cpu, (int) cpu.x[0], cpu.x[1], 8) == 8 ? 0 : -1;
      case "eventfd_write" -> (cpu, s) -> {
        long at = m.allocate(8);
        try { m.write(at, 8, cpu.x[1]); return write(cpu, (int) cpu.x[0], at, 8) == 8 ? 0 : -1; } finally { m.free(at); }
      };

      case "ANativeActivity_finish", "ANativeActivity_setWindowFlags", "ANativeActivity_setWindowFormat",
          "ANativeActivity_showSoftInput", "ANativeActivity_hideSoftInput" -> (cpu, s) -> {
        NativeActivity activity = activities.get(cpu.x[0]);
        if (activity != null) activity.post(name, (int) cpu.x[1], (int) cpu.x[2]);
        return 0;
      };
      case "ANativeWindow_toSurface", "ANativeWindow_fromSurface", "ANativeWindow_acquire", "ANativeWindow_release", "ANativeWindow_getWidth",
          "ANativeWindow_getHeight", "ANativeWindow_getFormat", "ANativeWindow_setBuffersGeometry", "ANativeWindow_lock",
          "ANativeWindow_unlockAndPost" -> (cpu, s) -> windows.call(name, cpu.x, s);
      case "AAssetManager_fromJava", "AAssetManager_open", "AAsset_getLength", "AAsset_getLength64", "AAsset_getBuffer",
          "AAsset_isAllocated", "AAsset_close", "AAsset_read" -> (cpu, s) -> assets.call(name, cpu.x, s);

      case "__android_log_write", "__android_log_buf_write" -> (cpu, s) -> {
        int at = name.contains("buf") ? 1 : 0;
        return log((int) cpu.x[at], cpu.x[at + 1], m.string(cpu.x[at + 2], 65536));
      };
      case "__android_log_print" -> (cpu, s) -> log((int) cpu.x[0], cpu.x[1],
          new String(ArmFormat.print(m, cpu.x[2], new ArmArgs(cpu, 3), 0), StandardCharsets.UTF_8));
      case "__android_log_vprint" -> (cpu, s) -> log((int) cpu.x[0], cpu.x[1],
          new String(ArmFormat.print(m, cpu.x[2], new ArmArgs(m, cpu.x[3]), 0), StandardCharsets.UTF_8));
      case "__android_log_assert" -> (cpu, s) -> {
        String why = cpu.x[2] == 0 ? m.string(cpu.x[0], 4096) : new String(ArmFormat.print(m, cpu.x[2], new ArmArgs(cpu, 3), 0), StandardCharsets.UTF_8);
        log(7, cpu.x[1], why);
        throw abort(cpu, "log assertion: " + why);
      };
      case "__android_log_is_loggable" -> (cpu, s) -> ArtProps.of(rt.vm).isLoggable(
          cpu.x[1] == 0 ? null : m.string(cpu.x[1], 4096), (int) cpu.x[0], (int) cpu.x[2]) ? 1 : 0;
      case "openlog", "closelog" -> (cpu, s) -> 0;
      case "syslog" -> (cpu, s) -> { log(5 - Math.min(3, ((int) cpu.x[0] & 7) / 2) + 1, 0, new String(ArmFormat.print(m, cpu.x[1], new ArmArgs(cpu, 2), 0), StandardCharsets.UTF_8)); return 0; };

      case "android_get_device_api_level" -> (cpu, s) -> 37;
      case "android_get_application_target_sdk_version" -> (cpu, s) -> rt.vm.framework.manifest.targetSdk();
      case "android_getCpuFamily" -> (cpu, s) -> 4;
      case "__system_property_find" -> (cpu, s) -> {
        String key = m.string(cpu.x[0], 256);
        return property(key) == null ? 0 : literal(key);
      };
      case "__system_property_read_callback" -> (cpu, s) -> {
        String key = m.string(cpu.x[0], 256), value = property(key);
        if (value == null || cpu.x[0] != literal(key)) throw new IllegalArgumentException("invalid ARM64 property");
        rt.function(cpu.x[1], cpu.x[2], cpu.x[0], literal(value), (long) value.getBytes(StandardCharsets.UTF_8).length << 24);
        return 0;
      };
      case "__system_property_read" -> (cpu, s) -> {
        String key = m.string(cpu.x[0], 256), value = property(key);
        if (value == null) return 0;
        if (cpu.x[1] != 0) m.put(cpu.x[1], (key + "\0").getBytes(StandardCharsets.US_ASCII));
        byte[] bytes = (value + "\0").getBytes(StandardCharsets.UTF_8);
        if (cpu.x[2] != 0) m.put(cpu.x[2], bytes);
        return bytes.length - 1;
      };
      case "__system_property_get" -> (cpu, s) -> {
        String value = property(m.string(cpu.x[0], 256));
        byte[] bytes = ((value == null ? "" : value) + "\0").getBytes(StandardCharsets.UTF_8);
        m.put(cpu.x[1], bytes);
        return bytes.length - 1;
      };

      case "strsignal" -> (cpu, s) -> {
        int n = (int) cpu.x[0];
        return literal(n > 0 && n < SIGNAL_TEXT.length ? SIGNAL_TEXT[n]
            : n >= 32 && n <= 64 ? "Real-time signal " + (n - 32) : "Unknown signal " + n);
      };
      case "__ctype_get_mb_cur_max" -> (cpu, s) -> s.locale == -1 ? 4 : m.read(s.locale, 4);
      case "newlocale" -> (cpu, s) -> {
        String locale = m.string(cpu.x[1], 256);
        if (!Set.of("", "C", "POSIX", "C.UTF-8", "en_US.UTF-8").contains(locale)) { errno(cpu, 2); return 0; }
        long handle = locales.contains(cpu.x[2]) ? cpu.x[2] : m.allocate(8);
        m.write(handle, 4, locale.equals("C") || locale.equals("POSIX") ? 1 : 4);
        locales.add(handle);
        return handle;
      };
      case "duplocale" -> (cpu, s) -> {
        long copy = m.allocate(8);
        m.write(copy, 4, cpu.x[0] == -1 ? 4 : m.read(cpu.x[0], 4));
        locales.add(copy);
        return copy;
      };
      case "uselocale" -> (cpu, s) -> {
        long old = s.locale;
        if (cpu.x[0] != 0) {
          if (cpu.x[0] != -1 && !locales.contains(cpu.x[0])) { errno(cpu, 22); return 0; }
          s.locale = cpu.x[0];
        }
        return old;
      };
      case "freelocale" -> (cpu, s) -> { if (locales.remove(cpu.x[0])) m.free(cpu.x[0]); return 0; };
      case "setlocale" -> (cpu, s) -> {
        String locale = cpu.x[1] == 0 ? "" : m.string(cpu.x[1], 256);
        return Set.of("", "C", "POSIX", "C.UTF-8", "en_US.UTF-8").contains(locale) ? literal("C.UTF-8") : 0;
      };
      case "localeconv" -> (cpu, s) -> { // struct lconv of the C locale
        synchronized (this) {
          if (convention == 0) {
            convention = m.allocate(96);
            for (int i = 0; i < 10; i++) m.write(convention + 8L * i, 8, literal(i == 0 ? "." : ""));
            m.fill(convention + 80, 14, 255); // CHAR_MAX for Android arm64 (unsigned char)
          }
          return convention;
        }
      };

      case "dlopen", "android_dlopen_ext" -> (cpu, s) -> {
        if (cpu.x[0] == 0) return -2; // global lookup handle
        String path = m.string(cpu.x[0], 1024);
        String file = path.substring(path.lastIndexOf('/') + 1);
        try {
          if (ArmElf.systemLibrary(file)) return rt.elf.systemHandle(file);
          if (s.child == null) return rt.elf.loadFile(file, path.equals(file), (int) cpu.x[1]);
          GuestDexNative.Entry entry = s.child.entry(s.child.resolve(path));
          return rt.elf.loadChild(s.child, entry, (cpu.x[1] & 4) != 0); // RTLD_NOLOAD
        }
        catch (UnsatisfiedLinkError e) {
          s.dlerror = literal("dlopen failed: library \"" + file + "\" not found");
          return 0;
        }
      };
      // As in the native shim, the version is ignored. Both lookups see only guest symbols.
      case "dlsym", "dlvsym" -> (cpu, s) -> {
        String symbol = m.string(cpu.x[1], 4096);
        long handle = cpu.x[0];
        long found = rt.elf.isSystem(handle) ? 0
            : handle == -1 ? rt.elf.symbolNext(cpu.x[30], symbol, s.child)
            : rt.elf.symbol(handle == -2 ? 0 : handle, symbol, s.child);
        if (found == 0 && (rt.elf.isSystem(handle) || handle == -2 || handle == -1 || handle == 0)) found = rt.system(symbol);
        if (found == 0) s.dlerror = literal("undefined symbol: " + symbol);
        return found;
      };
      case "dlclose" -> (cpu, s) -> 0;
      case "dlerror" -> (cpu, s) -> { long error = s.dlerror; s.dlerror = 0; return error; };
      case "dladdr" -> (cpu, s) -> rt.elf.describe(cpu.x[0], cpu.x[1], rt);
      case "dl_iterate_phdr" -> (cpu, s) -> rt.elf.iterate(cpu.x[0], cpu.x[1], rt, this);
      case "__apksim_tlsdesc" -> (cpu, s) -> m.read(cpu.x[0] + 8, 8);
      default -> null;
    };
  }

  private final Map<String, Long> environment = new ConcurrentHashMap<>();
  private long convention;
}
