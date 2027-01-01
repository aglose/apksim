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

  private static ArmFiles.Source device(String path) {
    boolean random = path.equals("/dev/random") || path.equals("/dev/urandom");
    return new ArmFiles.Source() {
      public long length() { return -1; }
      public int pollMask() {
        // Once the guest random generator is ready, /dev/random only signals IN and RDNORM.
        return path.equals("/dev/random") ? 1 | 64 : ArmFiles.DEFAULT_POLLMASK;
      }
      public int read(long position, byte[] into, int offset, int count) {
        if (random) {
          byte[] bytes = new byte[count];
          ArmLibc.RandomSource.source.nextBytes(bytes);
          System.arraycopy(bytes, 0, into, offset, count);
        } else if (path.equals("/dev/null")) return 0;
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

  private java.nio.file.Path installedBase() {
    var base = rt.vm.resources.apk();
    return base == null ? rt.elf.apk() : base;
  }

  private ArmFiles.Source installed() {
    return new ArmFiles.Source() {
      private RandomAccessFile file() throws IOException {
        synchronized (ArmSystemFiles.this) {
          if (apk == null) apk = new RandomAccessFile(installedBase().toFile(), "r");
          return apk;
        }
      }
      public long length() { return installedBase().toFile().length(); }
      public int read(long position, byte[] into, int offset, int count) throws IOException {
        synchronized (ArmSystemFiles.this) {
          file().seek(position);
          return apk.read(into, offset, count);
        }
      }
    };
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
    if (path.startsWith("/sys/") || path.equals("/proc/cpuinfo")) {
      byte[] data = ArtProc.read(rt.vm, path);
      return data == null ? null : made(() -> data);
    }
    if (path.startsWith("/proc/" + ProcessHandle.current().pid() + "/")) path = "/proc/self" + path.substring(path.indexOf('/', 6));
    return switch (path) {
      case "/dev/null", "/dev/zero", "/dev/urandom", "/dev/random" -> device(path);
      case "/proc/meminfo" -> text(this::meminfo);
      case "/proc/self/maps" -> text(() -> ArtProc.maps(rt.vm, false));
      case "/proc/self/smaps" -> text(() -> ArtProc.maps(rt.vm, true));
      case "/proc/self/cmdline" -> text(() -> rt.packageName() + "\0");
      case "/proc/self/status" -> text(this::status);
      case "/proc/self/auxv" -> auxiliary();
      case "/proc/self/cgroup" -> text(() -> "0::/\n");
      default -> path.equals(rt.vm.framework.context.sourceDir()) ? installed() : rt.fonts.open(path);
    };
  }
}
