package dev.apksim.art;

import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.function.Supplier;

/** The files of Android itself that native code reads: devices, /proc and /sys entries, and the installed APK. */
final class ArmSystemFiles {
  private final ArmRuntime rt;
  private RandomAccessFile apk;

  ArmSystemFiles(ArmRuntime rt) { this.rt = rt; }

  private static ArmFiles.Source device(boolean zero, boolean random) {
    return new ArmFiles.Source() {
      public long length() { return -1; }
      public int read(long position, byte[] into, int offset, int count) {
        if (random) {
          byte[] bytes = new byte[count];
          ArmLibc.RandomSource.source.nextBytes(bytes);
          System.arraycopy(bytes, 0, into, offset, count);
        } else if (!zero) return 0;
        else java.util.Arrays.fill(into, offset, offset + count, (byte) 0);
        return count;
      }
    };
  }

  private static ArmFiles.Source text(Supplier<String> text) { return made(() -> text.get().getBytes(StandardCharsets.UTF_8)); }

  private static ArmFiles.Source made(Supplier<byte[]> content) {
    return new ArmFiles.Source() {
      private byte[] bytes;
      private byte[] bytes() { return bytes == null ? bytes = content.get() : bytes; }
      public long length() { return bytes().length; }
      public int read(long position, byte[] into, int offset, int count) {
        int n = (int) Math.min(count, bytes().length - position);
        if (n <= 0) return 0;
        System.arraycopy(bytes, (int) position, into, offset, n);
        return n;
      }
    };
  }

  private ArmFiles.Source installed() {
    return new ArmFiles.Source() {
      private RandomAccessFile file() throws IOException {
        synchronized (ArmSystemFiles.this) {
          if (apk == null) apk = new RandomAccessFile(rt.elf.apk().toFile(), "r");
          return apk;
        }
      }
      public long length() { return rt.elf.apk().toFile().length(); }
      public int read(long position, byte[] into, int offset, int count) throws IOException {
        synchronized (ArmSystemFiles.this) {
          file().seek(position);
          return apk.read(into, offset, count);
        }
      }
    };
  }

  private static String cpus() { return "0-" + (Runtime.getRuntime().availableProcessors() - 1) + "\n"; }

  private String cpuinfo() {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < Runtime.getRuntime().availableProcessors(); i++)
      out.append("processor\t: ").append(i).append("\nBogoMIPS\t: 38.40\nFeatures\t: fp asimd aes pmull sha1 sha2 crc32 atomics\n")
          .append("CPU implementer\t: 0x41\nCPU architecture: 8\nCPU variant\t: 0x1\nCPU part\t: 0xd0b\nCPU revision\t: 0\n\n");
    return out.toString();
  }

  private String meminfo() {
    long total = 7600L << 10, free = 3800L << 10;
    return "MemTotal:       %8d kB\nMemFree:        %8d kB\nMemAvailable:   %8d kB\nBuffers:        %8d kB\nCached:         %8d kB\nSwapTotal:      %8d kB\nSwapFree:       %8d kB\n"
        .formatted(total, free, free, 4096, 1 << 20, 0, 0);
  }

  private ArmFiles.Source auxiliary() {
    int[] kinds = {6, 11, 12, 13, 14, 16, 17, 23, 25, 0};
    java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(16 * kinds.length).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    for (int kind : kinds) b.putLong(kind).putLong(rt.libc.auxiliary(kind));
    return made(b::array);
  }

  private String status() {
    int pid = (int) ProcessHandle.current().pid();
    long kb = rt.mem.used() / 1024;
    return "Name:\t%s\nState:\tR (running)\nTgid:\t%d\nPid:\t%d\nPPid:\t1\nTracerPid:\t0\nUid:\t10000\t10000\t10000\t10000\nGid:\t10000\t10000\t10000\t10000\nVmPeak:\t%8d kB\nVmSize:\t%8d kB\nVmRSS:\t%8d kB\nThreads:\t%d\n"
        .formatted(rt.packageName(), pid, pid, kb, kb, kb, Thread.activeCount());
  }

  ArmFiles.Source open(String path) {
    if (path.startsWith("/sys/")) {
      String sysfs = ArtSysfs.of(rt.vm).text(path);
      if (sysfs != null) return text(() -> sysfs);
    }
    if (path.startsWith("/proc/" + ProcessHandle.current().pid() + "/")) path = "/proc/self" + path.substring(path.indexOf('/', 6));
    return switch (path) {
      case "/dev/null" -> device(false, false);
      case "/dev/zero" -> device(true, false);
      case "/dev/urandom", "/dev/random" -> device(false, true);
      case "/proc/cpuinfo" -> text(this::cpuinfo);
      case "/proc/meminfo" -> text(this::meminfo);
      case "/proc/self/maps" -> text(rt.elf::maps);
      case "/proc/self/cmdline" -> text(() -> rt.packageName() + "\0");
      case "/proc/self/status" -> text(this::status);
      case "/proc/self/auxv" -> auxiliary();
      case "/proc/self/cgroup" -> text(() -> "0::/\n");
      case "/sys/devices/system/cpu/possible", "/sys/devices/system/cpu/present", "/sys/devices/system/cpu/online" ->
          text(ArmSystemFiles::cpus);
      default -> path.equals(rt.vm.framework.context.sourceDir()) ? installed() : rt.fonts.open(path);
    };
  }
}
