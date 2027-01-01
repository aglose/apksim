package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Map;

/** Less common functions of the C library and libandroid, most of them in terms of the common ones. */
final class ArmPosix {
  private static final int EPERM = 1, EBADF = 9, EINVAL = 22, ENOTTY = 25, ENOSYS = 38, ENOTSUP = 95;
  /** The same function under another name. What a checked form adds, the size of the buffer, comes last. */
  private static final Map<String, String> SAME = new HashMap<>();
  static {
    for (String pair : ("__getcwd_chk getcwd __memchr_chk memchr __mempcpy_chk mempcpy __memrchr_chk memrchr __ppoll_chk ppoll __ppoll64_chk ppoll "
        + "ppoll64 ppoll __pwrite64_chk pwrite64 __readlinkat_chk readlinkat __umask_chk umask fallocate64 fallocate "
        + "posix_fallocate64 posix_fallocate fstatvfs64 fstatvfs sigaddset64 sigaddset sigemptyset64 sigemptyset sigfillset64 sigfillset "
        + "sigismember64 sigismember sigpending64 sigpending").replaceAll("(\\S+ \\S+) ", "$1\n").split("\n")) {
      String[] names = pair.split(" ");
      SAME.put(names[0], names[1]);
    }
  }

  private final ArmRuntime rt;
  private final ArmLibc libc;
  private final ArmMemory mem;
  private final Map<Long, ArrayDeque<String>> folders = new HashMap<>();
  private long passwords, group;
  private record Table(long base, int slots, Table previous) {}
  private Table table;
  private int used; // entries in the newest table only

  ArmPosix(ArmRuntime rt, ArmLibc libc) { this.rt = rt; this.libc = libc; mem = rt.mem; }

  /** Another function of the library, called from inside one. */
  private long library(String name, ArmCpu cpu, ArmRuntime.State s, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return libc.bind(name).call(cpu, s);
  }

  private static long fail(ArmMemory mem, ArmCpu cpu, int error) {
    mem.write(cpu.tls + 96, 4, error);
    return -1;
  }

  ArmImport bind(String name) {
    String same = SAME.get(name);
    if (same != null) return libc.bind(same);
    return switch (name) {
      case "select", "pselect", "pselect64" -> (cpu, s) -> select(cpu, s, !name.equals("select"));
      case "process_vm_readv", "process_vm_writev" -> rt.host != null ? null : (cpu, s) -> {
        long n = processVm(rt, cpu, s, name.equals("process_vm_writev"));
        return n < 0 ? fail(mem, cpu, (int) -n) : n;
      };
      case "__sendto_chk" -> (cpu, s) -> {
        long[] x = cpu.x;
        if (Long.compareUnsigned(x[2], x[3]) > 0) throw new IllegalArgumentException("ARM64 transfer exceeds buffer");
        return library("sendto", cpu, s, x[0], x[1], x[2], x[4], x[5], x[6]);
      };
      case "__FD_SET_chk", "__FD_CLR_chk", "__FD_ISSET_chk" -> (cpu, s) -> {
        int fd = (int) cpu.x[0];
        if (fd < 0 || fd >= 1024 || cpu.x[2] < 128) throw new IllegalArgumentException(name + ": file descriptor " + fd + " outside the set");
        long at = cpu.x[1] + (fd >> 3), old = mem.read(at, 1), bit = 1L << (fd & 7);
        if (name.equals("__FD_ISSET_chk")) return (old & bit) != 0 ? 1 : 0;
        mem.write(at, 1, name.equals("__FD_SET_chk") ? old | bit : old & ~bit);
        return 0;
      };
      case "__cmsg_nxthdr" -> (cpu, s) -> {
        long end = mem.read(cpu.x[0] + 32, 8) + mem.read(cpu.x[0] + 40, 8), next = cpu.x[1] + (mem.read(cpu.x[1], 8) + 7 & ~7);
        return next + 16 > end || next + (mem.read(next, 8) + 7 & ~7) > end ? 0 : next;
      };
      case "ctime", "asctime" -> {
        long text = mem.allocate(64); // the one buffer that all calls share
        yield (cpu, s) -> library(name + "_r", cpu, s, cpu.x[0], text);
      }

      case "fallocate" -> (cpu, s) -> {
        int mode = (int) cpu.x[1];
        if (mode != 0 && mode != 1) return fail(mem, cpu, ENOTSUP);
        int error = libc.files.allocate((int) cpu.x[0], cpu.x[2], cpu.x[3], mode == 1);
        return error == 0 ? 0 : fail(mem, cpu, error);
      };
      case "posix_fallocate" -> (cpu, s) -> libc.files.allocate((int) cpu.x[0], cpu.x[1], cpu.x[2], false);
      case "mkdtemp" -> (cpu, s) -> {
        long at = cpu.x[0];
        String template = mem.string(at, 4096);
        if (!template.endsWith("XXXXXX")) { fail(mem, cpu, EINVAL); return 0; }
        String stem = template.substring(0, template.length() - 6);
        while (true) { // from 36 to the fifth on, a number has the six digits that the template leaves room for
          mem.put(at, (stem + Integer.toString(60_466_176 + (int) (Math.random() * 0x3fffffff), 36)).getBytes(StandardCharsets.UTF_8));
          if (library("mkdir", cpu, s, at, 0700) == 0) return at;
          if (mem.read(cpu.tls + 96, 4) != 17) return 0;
        }
      };
      case "getxattr", "lgetxattr", "fgetxattr", "setxattr", "lsetxattr", "fsetxattr", "listxattr", "llistxattr", "flistxattr",
          "removexattr", "lremovexattr", "fremovexattr" -> (cpu, s) -> libc.files.attribute(name, cpu);
      case "inotify_init" -> (cpu, s) -> { synchronized (libc.looper) { return libc.looper.inotify.init(0, cpu.tls); } };
      case "inotify_init1" -> (cpu, s) -> { synchronized (libc.looper) { return libc.looper.inotify.init((int) cpu.x[0], cpu.tls); } };
      case "inotify_add_watch" -> (cpu, s) -> libc.looper.inotify.addWatch((int) cpu.x[0], mem.string(cpu.x[1], 4096), (int) cpu.x[2], cpu.tls);
      case "inotify_rm_watch" -> (cpu, s) -> libc.looper.inotify.rmWatch((int) cpu.x[0], (int) cpu.x[1], cpu.tls);

      // Natively run code keeps its signals in the C library, where this queue does not see them.
      case "signalfd", "signalfd64" -> rt.host != null ? null : (cpu, s) -> {
        synchronized (libc.looper) { return rt.signals.descriptors.open((int) cpu.x[0], cpu.x[1], (int) cpu.x[2], cpu.tls); }
      };

      case "tcgetattr", "tcsetattr", "tcgetpgrp", "tcsetpgrp", "unlockpt", "grantpt" -> (cpu, s) -> {
        int fd = (int) cpu.x[0];
        boolean valid = fd >= 0 && (fd <= 2 || libc.files.regular(fd) || libc.files.directory(fd) || libc.looper.known(fd));
        return fail(mem, cpu, valid ? ENOTTY : EBADF);
      };
      case "ptsname_r" -> (cpu, s) -> { fail(mem, cpu, ENOTTY); return ENOTTY; };
      case "setreuid", "setregid", "setresuid", "setresgid" -> (cpu, s) -> {
        for (int i = 0; i < (name.contains("setres") ? 3 : 2); i++) if ((int) cpu.x[i] != -1 && (int) cpu.x[i] != 10000) return fail(mem, cpu, EPERM);
        return 0;
      };
      case "getresuid", "getresgid" -> (cpu, s) -> {
        try {
          for (int i = 0; i < 3; i++) mem.write(cpu.x[i], 4, 10000);
        } catch (ArmMemory.Fault badAddress) { return fail(mem, cpu, 14); }
        return 0;
      };
      case "getgrgid" -> (cpu, s) -> group((int) cpu.x[0]);
      case "hcreate", "hsearch", "hdestroy" -> (cpu, s) -> search(name, cpu);
      case "getpwuid" -> (cpu, s) -> {
        synchronized (this) { if (passwords == 0) passwords = mem.allocate(256); }
        return user((int) cpu.x[0], passwords, passwords + 64, 192) == 0 ? passwords : 0;
      };
      case "getpwuid_r" -> (cpu, s) -> {
        int error = user((int) cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3]);
        mem.write(cpu.x[4], 8, error == 0 ? cpu.x[1] : 0);
        return error < 0 ? 0 : error;
      };
      case "res_search", "res_query" -> (cpu, s) -> -1; // no resolver that answers with raw records

      case "pthread_attr_getschedparam" -> (cpu, s) -> { mem.write(cpu.x[1], 4, 0); return 0; }; // SCHED_NORMAL has one priority
      case "pthread_attr_getschedpolicy" -> (cpu, s) -> { mem.write(cpu.x[1], 4, 0); return 0; };
      case "pthread_barrier_init" -> (cpu, s) -> {
        if ((int) cpu.x[2] <= 0) return EINVAL;
        mem.write(cpu.x[0], 8, cpu.x[2] & 0xffffffffL);
        mem.write(cpu.x[0] + 8, 8, 0);
        return 0;
      };
      case "pthread_barrier_destroy" -> (cpu, s) -> mem.read(cpu.x[0] + 4, 4) != 0 ? 16 : 0;
      case "pthread_barrier_wait" -> (cpu, s) -> barrier(cpu.x[0]);

      case "mbstowcs" -> (cpu, s) -> {
        int[] points = mem.string(cpu.x[1], 1 << 20).codePoints().toArray();
        for (int i = 0; cpu.x[0] != 0 && i <= points.length && i < cpu.x[2]; i++) mem.write(cpu.x[0] + 4L * i, 4, i < points.length ? points[i] : 0);
        return cpu.x[0] == 0 ? points.length : Math.min(points.length, cpu.x[2]);
      };
      case "wcstombs" -> (cpu, s) -> {
        long to = cpu.x[0], n = 0, limit = to == 0 ? Long.MAX_VALUE : cpu.x[2];
        for (long at = cpu.x[1]; ; at += 4) {
          int c = (int) mem.read(at, 4);
          if (!Character.isValidCodePoint(c) || c >= 0xd800 && c < 0xe000) return fail(mem, cpu, 84);
          byte[] bytes = Character.toString(c).getBytes(StandardCharsets.UTF_8);
          if (n + bytes.length > limit) return n;
          if (to != 0) mem.put(to + n, bytes);
          if (c == 0) return n;
          n += bytes.length;
        }
      };

      case "ATrace_isEnabled" -> (cpu, s) -> ArtTracer.enabled ? 1 : 0;
      case "ATrace_beginSection" -> (cpu, s) -> {
        if (ArtTracer.enabled && cpu.x[0] != 0) ArtTracer.beginSection("native", mem.string(cpu.x[0], 512));
        return 0;
      };
      case "ATrace_endSection" -> (cpu, s) -> {
        if (ArtTracer.enabled) ArtTracer.endSection("native");
        return 0;
      };
      case "ATrace_beginAsyncSection" -> (cpu, s) -> {
        if (ArtTracer.enabled && cpu.x[0] != 0) ArtTracer.beginAsyncSection(null, "native", mem.string(cpu.x[0], 512), (int) cpu.x[1]);
        return 0;
      };
      case "ATrace_endAsyncSection" -> (cpu, s) -> {
        if (ArtTracer.enabled && cpu.x[0] != 0) ArtTracer.endAsyncSection(null, "native", mem.string(cpu.x[0], 512), (int) cpu.x[1]);
        return 0;
      };
      case "ATrace_setCounter" -> (cpu, s) -> {
        if (ArtTracer.enabled && cpu.x[0] != 0) ArtTracer.counter("native", mem.string(cpu.x[0], 512), cpu.x[1]);
        return 0;
      };
      case "AAsset_seek", "AAsset_seek64", "AAsset_getRemainingLength", "AAsset_getRemainingLength64" -> (cpu, s) -> libc.assets.call(name, cpu.x, s);
      case "AAsset_openFileDescriptor", "AAsset_openFileDescriptor64" -> (cpu, s) -> {
        long asset = cpu.x[0], start = cpu.x[1], size = cpu.x[2];
        if (!libc.assets.isStored(asset)) return -1;
        long length = library("AAsset_getLength64", cpu, s, asset), title = mem.allocate(8);
        mem.write(title, 8, 0x7465737361L); // "asset"
        long fd = library("memfd_create", cpu, s, title, 0);
        mem.free(title);
        if (fd < 0) return -1;
        for (long done = 0; done < length; ) done += library("write", cpu, s, fd, asset + done, Math.min(length - done, 1 << 20));
        library("lseek", cpu, s, fd, 0, 0);
        mem.write(start, 8, 0);
        mem.write(size, 8, length);
        return fd;
      };
      case "AAssetManager_openDir" -> (cpu, s) -> {
        ArrayDeque<String> files = libc.assets.files(cpu.x[0], mem.string(cpu.x[1], 4096));
        long dir = mem.allocate(4096);
        synchronized (folders) { folders.put(dir, files); }
        return dir;
      };
      case "AAssetDir_getNextFileName", "AAssetDir_rewind", "AAssetDir_close" -> (cpu, s) -> {
        synchronized (folders) {
          ArrayDeque<String> files = folders.get(cpu.x[0]); // a null marks where it began
          if (files == null) throw new IllegalArgumentException("invalid ARM64 asset folder");
          if (name.endsWith("close")) { folders.remove(cpu.x[0]); mem.free(cpu.x[0]); return 0; }
          if (name.endsWith("rewind")) { while (!files.peekLast().isEmpty()) files.addLast(files.removeFirst()); return 0; }
          String file = files.peekFirst();
          if (file.isEmpty()) return 0;
          files.addLast(files.removeFirst());
          mem.put(cpu.x[0], (file + "\0").getBytes(StandardCharsets.UTF_8));
          return cpu.x[0];
        }
      };
      default -> null;
    };
  }

  /** Both vector lists describe this interpreter's own guest arrays. Never use a native address. */
  static long processVm(ArmRuntime rt, ArmCpu cpu, ArmRuntime.State state, boolean write) {
    long[] x = cpu.x;
    if (rt.host != null || x[0] != rt.libc.call("getpid", cpu, state)) return -EPERM;
    if (x[5] != 0 || x[2] < 0 || x[2] > 1024 || x[4] < 0 || x[4] > 1024) return -EINVAL;
    if (x[2] == 0 || x[4] == 0) return 0;
    ArmMemory mem = rt.mem;
    long done = 0;
    try {
      // Snapshot the two LP64 iovec arrays before writing, even if an output covers the descriptors.
      long[] local = vectors(mem, x[1], (int) x[2]), remote = vectors(mem, x[3], (int) x[4]);
      if (local == null || remote == null) return -EINVAL;
      long[] from = write ? local : remote, to = write ? remote : local;
      byte[] bytes = new byte[4096];
      for (int i = 0, j = 0; i < from.length && j < to.length;) {
        if (from[i + 1] == 0) { i += 2; continue; }
        if (to[j + 1] == 0) { j += 2; continue; }
        // Report bytes already transferred if either side reaches an inaccessible guest page.
        long left = Math.min(from[i + 1], to[j + 1]);
        int n = (int) Math.min(left, 4096 - Math.max(from[i] & 4095, to[j] & 4095));
        mem.get(from[i], bytes, 0, n);
        mem.put(to[j], bytes, 0, n);
        from[i] += n;
        from[i + 1] -= n;
        to[j] += n;
        to[j + 1] -= n;
        done += n;
      }
      return done;
    } catch (ArmMemory.Fault inaccessible) { return done == 0 ? -14 : done; }
  }

  private static long[] vectors(ArmMemory mem, long address, int count) {
    long[] pairs = new long[2 * count];
    long total = 0;
    for (int i = 0; i < pairs.length; i += 2, address += 16) {
      pairs[i] = mem.read(address, 8);
      long size = mem.read(address + 8, 8);
      if (size < 0 || size > Long.MAX_VALUE - total) return null;
      total += size;
      pairs[i + 1] = size;
    }
    return pairs;
  }

  /** As poll sees it. The time left is written back, as Linux does for select. */
  private long select(ArmCpu cpu, ArmRuntime.State s, boolean precise) {
    int count = (int) cpu.x[0];
    long[] sets = {cpu.x[1], cpu.x[2], cpu.x[3]};
    long time = cpu.x[4], begin = System.nanoTime();
    if (count < 0 || count > 1024) return fail(mem, cpu, EINVAL);
    long left = time == 0 ? -1 : mem.read(time, 8) * 1_000_000_000L + mem.read(time + 8, 8) * (precise ? 1 : 1000);
    if (time != 0 && left < 0) return fail(mem, cpu, EINVAL);
    long list = mem.allocate(8L * count + 16), when = list + 8L * count;
    try {
      int n = 0;
      for (int fd = 0; fd < count; fd++) {
        int events = 0;
        for (int i = 0; i < 3; i++) if (sets[i] != 0 && (mem.read(sets[i] + (fd >> 3), 1) >> (fd & 7) & 1) != 0) events |= new int[]{1, 4, 2}[i];
        if (events == 0) continue;
        mem.write(list + 8L * n, 4, fd);
        mem.write(list + 8L * n++ + 4, 4, events);
      }
      if (time != 0) { mem.write(when, 8, left / 1_000_000_000); mem.write(when + 8, 8, left % 1_000_000_000); }
      if (library("ppoll", cpu, s, list, n, time == 0 ? 0 : when, 0) < 0) return -1;
      for (int i = 0; i < n; i++) if ((mem.read(list + 8L * i + 6, 2) & 32) != 0) return fail(mem, cpu, EBADF);
      for (long set : sets) if (set != 0) for (int i = 0; i < count; i += 64) mem.write(set + i / 8, 8, 0);
      int found = 0;
      for (int k = 0; k < n; k++) {
        int fd = (int) mem.read(list + 8L * k, 4), wanted = (int) mem.read(list + 8L * k + 4, 2), got = (int) mem.read(list + 8L * k + 6, 2);
        for (int i = 0; i < 3; i++) {
          if ((wanted & new int[]{1, 4, 2}[i]) == 0 || (got & new int[]{1 | 8 | 16, 4 | 8, 2}[i]) == 0) continue;
          mem.write(sets[i] + (fd >> 3), 1, mem.read(sets[i] + (fd >> 3), 1) | 1L << (fd & 7));
          found++;
        }
      }
      if (time != 0 && !precise) {
        long rest = Math.max(0, left - (System.nanoTime() - begin)) / 1000;
        mem.write(time, 8, rest / 1_000_000);
        mem.write(time + 8, 8, rest % 1_000_000);
      }
      return found;
    } finally { mem.free(list); }
  }

  /** Bionic treats nel as a hint. Add a larger guest allocation at half occupancy, keeping
   * previous ENTRY addresses valid. The guest heap bounds the total across all allocations. */
  private boolean growTable(ArmCpu cpu) {
    int slots = table == null ? 16 : table.slots * 2;
    if (slots > ArmMemory.LIMIT / 32) { libc.errno(cpu, 12); return false; }
    try { table = new Table(mem.allocate(16L * slots), slots, table); }
    catch (IllegalArgumentException full) { libc.errno(cpu, 12); return false; }
    used = 0;
    return true;
  }

  /** One hash table per guest. Keys and data stay owned by the caller. */
  private synchronized long search(String name, ArmCpu cpu) {
    if (name.equals("hdestroy")) {
      while (table != null) {
        mem.free(table.base);
        table = table.previous;
      }
      return 0;
    }
    if (name.equals("hcreate")) {
      if (table != null) { libc.errno(cpu, EINVAL); return 0; }
      return growTable(cpu) ? 1 : 0;
    }
    if (table == null) { libc.errno(cpu, EINVAL); return 0; }
    // AArch64 passes ENTRY by value in x0 and x1. Compare the bytes, including non-UTF-8 keys.
    long key = cpu.x[0], length = mem.find(key, 0, 8 << 20);
    if (length == 8 << 20) { libc.errno(cpu, EINVAL); return 0; }
    int hash = java.util.Arrays.hashCode(mem.get(key, (int) length));
    long vacant = 0;
    for (Table t = table; t != null; t = t.previous) {
      for (int i = 0; i < t.slots; i++) {
        long entry = t.base + 16L * ((hash + i) & (t.slots - 1)), old = mem.read(entry, 8);
        if (old == 0) {
          if (t == table) vacant = entry;
          break;
        }
        if (mem.find(old, 0, length + 1) == length && mem.compare(old, key, length) == 0) return entry;
      }
    }
    if ((int) cpu.x[2] == 0) { libc.errno(cpu, 3); return 0; } // FIND, ESRCH
    if (used >= table.slots / 2 || vacant == 0) {
      if (!growTable(cpu)) return 0;
      vacant = table.base + 16L * (hash & (table.slots - 1));
    }
    mem.write(vacant, 8, key);
    mem.write(vacant + 8, 8, cpu.x[1]);
    used++;
    return vacant;
  }

  private static String account(int id) {
    int app = id % 100000;
    return id == 0 ? "root" : id == 1000 ? "system" : id == 2000 ? "shell" : id >= 0 && app >= 10000 && app < 20000 ? "u" + id / 100000 + "_a" + (app - 10000) : null;
  }

  /** struct group, followed by its null-terminated list of members. */
  private synchronized long group(int id) {
    String name = account(id);
    if (name == null) return 0;
    if (group == 0) group = mem.allocate(80);
    long text = group + 48;
    mem.put(text, (name + "\0").getBytes(StandardCharsets.UTF_8));
    mem.write(group, 8, text);
    mem.write(group + 8, 8, text + name.length());
    mem.write(group + 16, 4, id);
    mem.write(group + 24, 8, group + 32);
    mem.write(group + 32, 8, text);
    mem.write(group + 40, 8, 0);
    return group;
  }

  /** struct passwd. 0, an error number, or -1 for a user that a phone does not have. */
  private int user(int id, long at, long text, long size) {
    String name = account(id);
    if (name == null) return -1;
    byte[] all = ("\0" + name + "\0" + (id >= 10000 ? "/data" : "/") + "\0/bin/sh\0").getBytes(StandardCharsets.UTF_8);
    if (all.length > size) return 34;
    mem.put(text, all);
    long folder = text + name.length() + 2, shell = folder + (id >= 10000 ? 6 : 2);
    long[] fields = {text + 1, text, (long) id << 32 | id & 0xffffffffL, text, folder, shell};
    for (int i = 0; i < fields.length; i++) mem.write(at + 8L * i, 8, fields[i]);
    return 0;
  }

  /** The number of threads, those that wait and the round, of which each wakes the ones before. */
  private long barrier(long at) {
    int round;
    synchronized (this) {
      round = (int) mem.read(at + 8, 4);
      long waiting = mem.read(at + 4, 4) + 1;
      if (waiting == mem.read(at, 4)) {
        mem.write(at + 4, 4, 0);
        mem.write(at + 8, 4, round + 1);
      } else {
        mem.write(at + 4, 4, waiting);
        round = ~round;
      }
    }
    if (round >= 0) { libc.sync.wake(at + 8, Integer.MAX_VALUE, -1); return -1; } // PTHREAD_BARRIER_SERIAL_THREAD
    while ((int) mem.acquire(at + 8, 4) == ~round) libc.sync.await(at + 8, ~round, Long.MAX_VALUE, -1);
    return 0;
  }
}
