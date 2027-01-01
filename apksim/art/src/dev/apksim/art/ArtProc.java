package dev.apksim.art;

import java.lang.management.ManagementFactory;
import java.lang.management.ThreadMXBean;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * Virtual Linux {@code /proc}, {@code /sys/devices/system/cpu}, and {@code /system/bin/app_process64} files for ART.
 * Provides consistent process, thread, fd, memory, limits, io, and maps views for Java and NIO callers without exposing
 * host paths or host processes.
 */
final class ArtProc {
  static final String EXECUTABLE = "/system/bin/app_process64";
  private static final String CPU = "/sys/devices/system/cpu";
  private static final byte[] ELF_HEADER = new byte[64];
  static {
    ELF_HEADER[0] = 0x7f; ELF_HEADER[1] = 'E'; ELF_HEADER[2] = 'L'; ELF_HEADER[3] = 'F';
    ELF_HEADER[4] = 2; ELF_HEADER[5] = 1; ELF_HEADER[6] = 1; // 64-bit, little-endian, ELF v1
    ELF_HEADER[16] = 3; // ET_DYN
    ELF_HEADER[18] = (byte) 183; // EM_AARCH64
    ELF_HEADER[20] = 1;
  }

  private static final String[] PROC_SELF_ENTRIES = {
      "cmdline", "comm", "exe", "fd", "io", "limits", "maps", "smaps", "stat", "statm", "status", "task"
  };
  private static final String[] TASK_ENTRIES = {"comm", "stat", "status"};

  private ArtProc() {}

  private static String comm(String name) {
    if (name == null || name.isEmpty()) return "app";
    return name.length() <= 15 ? name : name.substring(name.length() - 15);
  }

  private static boolean isProcId(Vm vm, String segment) {
    int pid = Processes.pid();
    if (segment.equals("self") || segment.equals(String.valueOf(pid))) return true;
    int tid = parseTid(segment);
    return tid > 0 && vm.threads.findByTid(tid) != null;
  }

  private static int parseTid(String s) {
    if (s.isEmpty() || s.length() > 10) return -1;
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c < '0' || c > '9') return -1;
    }
    try { return Integer.parseInt(s); } catch (NumberFormatException e) { return -1; }
  }

  /** Resolves /proc/self and /proc/thread-self prefixes (without following final symlink /exe or /fd/N). */
  static String resolvePrefix(Vm vm, String path) {
    int pid = Processes.pid();
    if (path.equals("/proc/self")) return "/proc/" + pid;
    if (path.startsWith("/proc/self/")) return "/proc/" + pid + path.substring("/proc/self".length());
    if (path.equals("/proc/thread-self")) return "/proc/" + pid + "/task/" + vm.threads.tid();
    if (path.startsWith("/proc/thread-self/")) return "/proc/" + pid + "/task/" + vm.threads.tid() + path.substring("/proc/thread-self".length());
    return path;
  }

  /** Returns the symlink target if path is a virtual symlink in /proc, else null. */
  static String readlink(Vm vm, String path) {
    int pid = Processes.pid();
    if (path.equals("/proc/self")) return String.valueOf(pid);
    if (path.equals("/proc/thread-self")) return pid + "/task/" + vm.threads.tid();
    String p = resolvePrefix(vm, path);
    if (!p.startsWith("/proc/")) return null;
    String rest = p.substring(6);
    int slash = rest.indexOf('/');
    if (slash < 0) return null;
    String idSeg = rest.substring(0, slash);
    if (!isProcId(vm, idSeg)) return null;
    String sub = rest.substring(slash + 1);
    if (sub.equals("exe")) return EXECUTABLE;
    if (sub.startsWith("fd/")) {
      int num = parseTid(sub.substring(3));
      if (num < 0) return null;
      Descriptors.Fd fd = Descriptors.of(vm).get(num);
      if (fd == null) {
        ArmRuntime arm = vm.natives.started();
        if (arm == null) return null;
        synchronized (arm.libc.looper) {
          ArmLooper.Pipe pipe = arm.libc.looper.pipe(num);
          if (pipe != null && pipe.mode != 2) {
            // Both ends and every dup refer to the same pipe, even after one end closes.
            return "pipe:[" + System.identityHashCode(pipe.mode == 1 ? pipe.peer : pipe) + "]";
          }
          Object socket = pipe != null ? pipe : arm.libc.looper.net.sockets.get(num);
          return socket == null ? null : "socket:[" + System.identityHashCode(socket) + "]";
        }
      }
      if (fd.closed) return null;
      if (fd.file != null && fd.file.data instanceof GuestFiles.Cursor cursor) {
        synchronized (vm.storage) {
          GuestFiles.Node node = cursor.node();
          if (node != null) {
            String name = node.currentPath == null ? fd.path : node.currentPath;
            return node.links == 0 ? name + " (deleted)" : name;
          }
        }
      }
      if (fd.input != null) return "pipe:[" + num + "]";
      if (fd.socket != null) return "socket:[" + num + "]";
      return fd.path;
    }
    return null;
  }

  private static int cpuIndex(String dir) {
    if (!dir.startsWith(CPU + "/cpu")) return -1;
    String suffix = dir.substring((CPU + "/cpu").length());
    if (suffix.length() > 1 && suffix.charAt(0) == '0') return -1;
    int index = parseTid(suffix);
    return index < Runtime.getRuntime().availableProcessors() ? index : -1;
  }

  private static String cpuList(int count) { return count == 1 ? "0\n" : "0-" + (count - 1) + "\n"; }

  // One package, one thread per core. Linux has both the original sibling names and the newer aliases.
  private static Map<String, String> topology(int cpu) {
    String own = cpu + "\n", all = cpuList(Runtime.getRuntime().availableProcessors());
    return Map.of("physical_package_id", "0\n", "core_id", own, "core_siblings_list", all,
        "package_cpus_list", all, "thread_siblings_list", own, "core_cpus_list", own);
  }

  private static int topologyCpu(String dir) {
    return dir.endsWith("/topology") ? cpuIndex(dir.substring(0, dir.length() - "/topology".length())) : -1;
  }

  /** Returns true if path is a virtual directory in /proc, /sys, or /system/bin. */
  static boolean isDir(Vm vm, String path) {
    if (path.equals("/proc") || path.equals("/system/bin")) return true;
    if (path.equals("/sys") || path.equals("/sys/devices") || path.equals("/sys/devices/system")
        || path.equals(CPU) || cpuIndex(path) >= 0 || topologyCpu(path) >= 0) return true;
    if (ArtSysfs.of(vm).isDir(path)) return true;
    String p = resolvePrefix(vm, path);
    if (!p.startsWith("/proc/")) return false;
    String rest = p.substring(6);
    int slash = rest.indexOf('/');
    if (slash < 0) return isProcId(vm, rest);
    String idSeg = rest.substring(0, slash);
    if (!isProcId(vm, idSeg)) return false;
    String sub = rest.substring(slash + 1);
    if (sub.equals("fd") || sub.equals("task")) return true;
    if (sub.startsWith("task/")) {
      String tidSeg = sub.substring(5);
      if (tidSeg.indexOf('/') >= 0) return false;
      int tid = parseTid(tidSeg);
      return tid > 0 && vm.threads.findByTid(tid) != null;
    }
    return false;
  }

  /** Lists entries of a virtual directory, or null if not a virtual directory. */
  static String[] list(Vm vm, String path) {
    int pid = Processes.pid();
    if (path.equals("/proc")) return new String[]{"self", String.valueOf(pid), "meminfo", "cpuinfo", "uptime"};
    if (path.equals("/system/bin")) return new String[]{"app_process64"};
    if (path.equals("/sys") || path.startsWith("/sys/")) {
      Set<String> names = new TreeSet<>(ArtSysfs.of(vm).children(path));
      if (path.equals("/sys")) names.add("devices");
      else if (path.equals("/sys/devices")) names.add("system");
      else if (path.equals("/sys/devices/system")) names.add("cpu");
      else if (path.equals(CPU)) {
        int cores = Runtime.getRuntime().availableProcessors();
        for (int i = 0; i < cores; i++) names.add("cpu" + i);
        Collections.addAll(names, "possible", "present", "online", "offline", "kernel_max");
      } else if (cpuIndex(path) >= 0) names.add("topology");
      else {
        int cpu = topologyCpu(path);
        if (cpu >= 0) names.addAll(topology(cpu).keySet());
      }
      return names.isEmpty() && !isDir(vm, path) ? null : names.toArray(new String[0]);
    }
    String p = resolvePrefix(vm, path);
    if (!p.startsWith("/proc/")) return null;
    String rest = p.substring(6);
    int slash = rest.indexOf('/');
    if (slash < 0) return isProcId(vm, rest) ? PROC_SELF_ENTRIES.clone() : null;
    String idSeg = rest.substring(0, slash);
    if (!isProcId(vm, idSeg)) return null;
    String sub = rest.substring(slash + 1);
    if (sub.equals("fd")) {
      int[] fds = Descriptors.of(vm).openFileFds();
      String[] out = new String[fds.length];
      for (int i = 0; i < fds.length; i++) out[i] = Integer.toString(fds[i]);
      return out;
    }
    if (sub.equals("task")) {
      List<Vm.Obj> live = vm.threads.liveThreads();
      String[] out = new String[live.size()];
      for (int i = 0; i < live.size(); i++) out[i] = Integer.toString(vm.threads.tidOf(live.get(i)));
      return out;
    }
    if (sub.startsWith("task/")) {
      String tidSeg = sub.substring(5);
      if (tidSeg.indexOf('/') < 0) {
        int tid = parseTid(tidSeg);
        if (tid > 0 && vm.threads.findByTid(tid) != null) return TASK_ENTRIES.clone();
      }
    }
    return null;
  }

  /** Returns the bytes of a virtual file, or null if absent (or a directory / fd symlink). */
  static byte[] read(Vm vm, String path) {
    if (path.equals(EXECUTABLE)) return ELF_HEADER.clone();
    if (path.startsWith("/sys/")) {
      byte[] custom = ArtSysfs.of(vm).bytes(path);
      if (custom != null) return custom;
      int cores = Runtime.getRuntime().availableProcessors();
      String value = switch (path) {
        case CPU + "/possible", CPU + "/present", CPU + "/online" -> cpuList(cores);
        case CPU + "/offline" -> "\n";
        case CPU + "/kernel_max" -> (cores - 1) + "\n";
        default -> {
          int slash = path.lastIndexOf('/');
          int cpu = topologyCpu(path.substring(0, slash));
          yield cpu < 0 ? null : topology(cpu).get(path.substring(slash + 1));
        }
      };
      return value == null ? null : value.getBytes(StandardCharsets.UTF_8);
    }
    if (path.equals("/proc/meminfo")) return meminfo().getBytes(StandardCharsets.UTF_8);
    if (path.equals("/proc/cpuinfo")) return cpuinfo().getBytes(StandardCharsets.UTF_8);
    if (path.equals("/proc/uptime")) {
      double sec = Math.max(1.0, (System.currentTimeMillis() - Processes.of(vm).started() + 11000L) / 1000.0);
      return String.format(Locale.ROOT, "%.2f %.2f%n", sec, sec).replace("\r", "").getBytes(StandardCharsets.UTF_8);
    }
    String p = resolvePrefix(vm, path);
    if (!p.startsWith("/proc/")) return null;
    String rest = p.substring(6);
    int slash = rest.indexOf('/');
    if (slash < 0) return null;
    String idSeg = rest.substring(0, slash);
    if (!isProcId(vm, idSeg)) return null;
    int pid = Processes.pid();
    int id = parseTid(idSeg);
    String sub = rest.substring(slash + 1);
    if (sub.equals("exe")) return ELF_HEADER.clone();
    if (sub.startsWith("task/")) {
      String tail = sub.substring(5);
      int ts = tail.indexOf('/');
      if (ts < 0) return null;
      int tid = parseTid(tail.substring(0, ts));
      GuestThreads.State st = tid > 0 ? vm.threads.findByTid(tid) : null;
      if (st == null) return null;
      String file = tail.substring(ts + 1);
      return threadFile(vm, pid, tid, st, file, false);
    }
    if (id != pid) {
      GuestThreads.State st = vm.threads.findByTid(id);
      if (st == null) return null;
      byte[] tf = threadFile(vm, pid, id, st, sub, true);
      if (tf != null) return tf;
    }
    String process = Processes.name(vm);
    return switch (sub) {
      case "cmdline" -> (process + "\0").getBytes(StandardCharsets.UTF_8);
      case "comm" -> (comm(process) + "\n").getBytes(StandardCharsets.UTF_8);
      case "stat" -> procStat(vm, pid, comm(process), processCpuTicks(), Processes.of(vm).started() / 10L).getBytes(StandardCharsets.UTF_8);
      case "status" -> procStatus(vm, pid, pid, comm(process)).getBytes(StandardCharsets.UTF_8);
      case "statm" -> statm().getBytes(StandardCharsets.UTF_8);
      case "limits" -> limits().getBytes(StandardCharsets.UTF_8);
      case "io" -> io().getBytes(StandardCharsets.UTF_8);
      case "maps" -> maps(vm, false).getBytes(StandardCharsets.UTF_8);
      case "smaps" -> maps(vm, true).getBytes(StandardCharsets.UTF_8);
      default -> null;
    };
  }

  private static byte[] threadFile(Vm vm, int pid, int tid, GuestThreads.State st, String file, boolean procLevel) {
    String name = tid == pid ? comm(Processes.name(vm)) : comm(st.name);
    return switch (file) {
      case "comm" -> (name + "\n").getBytes(StandardCharsets.UTF_8);
      case "stat" -> procStat(vm, tid, name, procLevel ? processCpuTicks() : threadCpuNanos(st) / 10_000_000L,
          tid == pid ? Processes.of(vm).started() / 10L : 0L).getBytes(StandardCharsets.UTF_8);
      case "status" -> procStatus(vm, pid, tid, name).getBytes(StandardCharsets.UTF_8);
      default -> null;
    };
  }

  private static long processCpuTicks() {
    long ms = ProcessHandle.current().info().totalCpuDuration().map(java.time.Duration::toMillis).orElse(0L);
    return ms / 10L;
  }

  @SuppressWarnings("deprecation")
  static long threadCpuNanos(GuestThreads.State st) {
    Thread h = st.host;
    if (h == null) return 0L;
    ThreadMXBean mx = ManagementFactory.getThreadMXBean();
    if (!mx.isThreadCpuTimeSupported()) return 0L;
    long ns = mx.getThreadCpuTime(h.getId());
    return Math.max(0, ns);
  }

  private static long rssKb() {
    long used = (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) / 1024L;
    return Math.max(8192L, used);
  }

  private static long vsizeKb(long rssKb) {
    return Math.max(rssKb * 2L, rssKb + 65536L);
  }

  private static String procStat(Vm vm, int id, String comm, long cpuTicks, long startTicks) {
    long rss = rssKb();
    long vsize = vsizeKb(rss) * 1024L;
    long rssPages = rss * 1024L / 4096L;
    int threads = Math.max(2, vm.threads.liveThreads().size());
    // 52 fields total: id, (comm), then 50 space-separated fields (state .. exit_code).
    // Fields 14 (utime) and 15 (stime) are positions 11 and 12 after "(comm) ".
    // Field 22 (starttime) is position 19 after "(comm) ".
    return String.format(Locale.ROOT,
        "%d (%s) R 1 %d %d 0 0 0 0 0 0 0 %d 0 0 0 20 0 %d 0 %d %d %d"
            + " 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n",
        id, comm, id, id, cpuTicks, threads, startTicks, vsize, rssPages);
  }

  private static String procStatus(Vm vm, int tgid, int tid, String name) {
    long rss = rssKb();
    long vsize = vsizeKb(rss);
    int uid = Processes.uid(vm);
    int threads = Math.max(2, vm.threads.liveThreads().size());
    return String.format(Locale.ROOT,
        "Name:\t%s\nState:\tR (running)\nTgid:\t%d\nPid:\t%d\nPPid:\t1\nTracerPid:\t0\n"
            + "Uid:\t%d\t%d\t%d\t%d\nGid:\t%d\t%d\t%d\t%d\n"
            + "VmPeak:\t%8d kB\nVmSize:\t%8d kB\nVmRSS:\t%8d kB\nThreads:\t%d\n",
        name, tgid, tid, uid, uid, uid, uid, uid, uid, uid, uid, vsize, vsize, rss, threads);
  }

  private static String statm() {
    long rss = rssKb();
    long vsize = vsizeKb(rss);
    long vsizePages = vsize * 1024L / 4096L;
    long rssPages = rss * 1024L / 4096L;
    long shared = rssPages / 4L;
    return String.format(Locale.ROOT, "%d %d %d 1 0 %d 0\n", vsizePages, rssPages, shared, rssPages);
  }

  private static String meminfo() {
    long total = 7600L * 1024L;
    long free = Math.max(432L * 1024L, 4600L * 1024L - (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()) / 1024L);
    return String.format(Locale.ROOT,
        "MemTotal:%16d kB\nMemFree:%17d kB\nMemAvailable:%12d kB\nBuffers:%17d kB\nCached:%18d kB\nSwapTotal:%15d kB\nSwapFree:%16d kB\n",
        total, free, free, 4096L, 1024L * 1024L, 0L, 0L);
  }

  private static String cpuinfo() {
    int cores = Runtime.getRuntime().availableProcessors();
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < cores; i++) {
      out.append("processor\t: ").append(i)
          .append("\nBogoMIPS\t: 38.40\nFeatures\t: fp asimd aes pmull sha1 sha2 crc32 atomics\n")
          .append("CPU implementer\t: 0x41\nCPU architecture: 8\nCPU variant\t: 0x1\nCPU part\t: 0xd0b\nCPU revision\t: 0\n\n");
    }
    return out.toString();
  }

  // Linux resource numbers are the indices here. Native getrlimit and /proc share the table.
  record Limit(String name, long soft, long hard, String unit) {
    private static String value(long n) { return n == -1 ? "unlimited" : Long.toString(n); }
  }
  static final List<Limit> LIMITS = List.of(
      new Limit("Max cpu time", -1, -1, "seconds"),
      new Limit("Max file size", -1, -1, "bytes"),
      new Limit("Max data size", -1, -1, "bytes"),
      new Limit("Max stack size", 8L << 20, -1, "bytes"),
      new Limit("Max core file size", 0, -1, "bytes"),
      new Limit("Max resident set", -1, -1, "bytes"),
      new Limit("Max processes", 4096, 4096, "processes"),
      new Limit("Max open files", FdNumbers.LIMIT, FdNumbers.LIMIT, "files"),
      new Limit("Max locked memory", 65536, 65536, "bytes"),
      new Limit("Max address space", -1, -1, "bytes"),
      new Limit("Max file locks", -1, -1, "locks"),
      new Limit("Max pending signals", 4096, 4096, "signals"),
      new Limit("Max msgqueue size", 819200, 819200, "bytes"),
      new Limit("Max nice priority", 0, 0, ""),
      new Limit("Max realtime priority", 0, 0, ""),
      new Limit("Max realtime timeout", -1, -1, "us"));

  private static String limits() {
    StringBuilder sb = new StringBuilder("Limit                     Soft Limit           Hard Limit           Units     \n");
    for (Limit r : LIMITS)
      sb.append(String.format(Locale.ROOT, "%-26s%-21s%-21s%-10s\n", r.name, Limit.value(r.soft), Limit.value(r.hard), r.unit));
    return sb.toString();
  }

  private static String io() {
    return "rchar: 0\nwchar: 0\nsyscr: 0\nsyscw: 0\nread_bytes: 0\nwrite_bytes: 0\ncancelled_write_bytes: 0\n";
  }

  static String maps(Vm vm, boolean smaps) {
    StringBuilder out = new StringBuilder();
    ArmRuntime arm = vm.natives.started();
    String elfMaps = arm != null ? arm.elf.maps(vm.storage) + arm.libc.maps.snapshot() : "";
    if (!elfMaps.isEmpty()) {
      List<String> lines = new ArrayList<>();
      for (String line : elfMaps.split("\n")) if (!line.isEmpty()) lines.add(line);
      lines.sort(Comparator.comparingLong(ArtProc::mapStart));
      for (String line : lines) {
        out.append(line).append('\n');
        if (smaps) appendSmapMetrics(out, line);
      }
    } else {
      String line = "70000000-70010000 r-xp 00000000 00:00 0 /system/bin/app_process64";
      out.append(line).append('\n');
      if (smaps) appendSmapMetrics(out, line);
    }
    return out.toString();
  }

  private static long mapStart(String line) {
    int dash = line.indexOf('-');
    return dash > 0 ? Long.parseUnsignedLong(line.substring(0, dash), 16) : 0L;
  }

  private static void appendSmapMetrics(StringBuilder out, String line) {
    int dash = line.indexOf('-'), sp = line.indexOf(' ');
    long kb = 4;
    if (dash > 0 && sp > dash) {
      long start = Long.parseUnsignedLong(line.substring(0, dash), 16);
      long end = Long.parseUnsignedLong(line.substring(dash + 1, sp), 16);
      kb = Math.max(4, (end - start) / 1024L);
    }
    // Keep virtual size for an inaccessible reservation, which need not have any pages behind it.
    long resident = line.startsWith("---", sp + 1) ? 0 : kb;
    out.append(String.format(Locale.ROOT, "Size:           %8d kB\nRss:            %8d kB\nPss:            %8d kB\nReferenced:     %8d kB\n", kb, resident, resident, resident));
  }
}
