package dev.apksim;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * `screenrecord ... &` from adb, which goes on after the shell that began it, as on a device: tools start it so, find
 * it by its process id, and end it with `kill -2`. It is a thread here, so its id is made up (above any the Mac gives a
 * process) and only this class knows it: nothing ever signals a host process. Also the few /proc files such tools read.
 */
final class ShellJobs {
  static final class Job {
    final long pid;
    final List<String> args;
    private final double started = uptimeSeconds();
    private volatile boolean stop;

    Job(long pid, List<String> args) {
      this.pid = pid;
      this.args = args;
    }
  }

  private static final long BOOTED_NANOS = System.nanoTime()
      - Duration.between(ProcessHandle.current().info().startInstant().orElse(Instant.now()), Instant.now()).toNanos();
  private static final String BOOT_ID = java.util.UUID.randomUUID().toString();
  private static final Map<Long, Job> JOBS = new ConcurrentSkipListMap<>();
  private static final AtomicLong PIDS = new AtomicLong(5_000_000);

  private ShellJobs() {}

  static Iterable<Job> all() {
    return JOBS.values();
  }

  /** Begins it, with what it prints going to the file `output` (or nowhere), and returns its process id. */
  static long record(List<String> args, String output, String cwd) {
    Job job = new Job(PIDS.incrementAndGet(), List.copyOf(args));
    JOBS.put(job.pid, job);
    Thread t = new Thread(() -> {
      try (OutputStream out = open(output, cwd)) {
        AdbShell shell = new AdbShell(out, java.io.InputStream.nullInputStream(), () -> job.stop);
        try {
          shell.in(cwd).screenrecord(job.args.subList(1, job.args.size()));
        } catch (Exception e) {
          out.write(("screenrecord: " + e + "\n").getBytes(StandardCharsets.UTF_8));
        }
      } catch (IOException e) {
        System.err.println("[apksim] adb screenrecord: " + e);
      } finally {
        JOBS.remove(job.pid);
      }
    }, "apksim-adb-screenrecord");
    t.setDaemon(true);
    t.start();
    return job.pid;
  }

  private static OutputStream open(String file, String cwd) throws IOException {
    Path p = file == null || file.equals("/dev/null") ? null : AdbShell.Paths.host(file, cwd);
    return p == null ? OutputStream.nullOutputStream() : Files.newOutputStream(p);
  }

  /** Ends it as Ctrl-C does, keeping the movie. Returns whether there is one of that id. */
  static boolean stop(long pid) {
    Job job = JOBS.get(pid);
    if (job != null) job.stop = true;
    return job != null;
  }

  static boolean has(long pid) {
    return JOBS.containsKey(pid);
  }

  private static double uptimeSeconds() {
    return (System.nanoTime() - BOOTED_NANOS) / 1e9;
  }

  /** Whether `path` is /proc or a process's folder in it. */
  static boolean isProcDir(String path, boolean appStopped) {
    if (path.equals("/proc") || path.equals("/proc/self")) return true;
    if (!path.matches("/proc/[0-9]{1,18}")) return false;
    long pid = Long.parseLong(path.substring(6));
    return has(pid) || !appStopped && pid == ProcessHandle.current().pid();
  }

  /** The /proc file's bytes, or null when it is not one of those served. */
  static byte[] proc(String path, boolean appStopped) {
    String text = switch (path) {
      case "/proc/uptime" -> String.format(java.util.Locale.ROOT, "%.2f 0.00\n", uptimeSeconds());
      case "/proc/sys/kernel/random/boot_id" -> BOOT_ID + "\n";
      case "/proc/mounts" -> "/dev/block/dm-0 /data f2fs rw 0 0\n/dev/fuse /storage/emulated fuse rw 0 0\n";
      default -> process(path, appStopped);
    };
    return text == null ? null : text.getBytes(StandardCharsets.UTF_8);
  }

  private static String process(String path, boolean appStopped) {
    if (!path.matches("/proc/[0-9]{1,18}/(cmdline|stat)")) return null;
    long pid = Long.parseLong(path.split("/")[2]);
    Job job = JOBS.get(pid);
    if (job == null && (appStopped || pid != ProcessHandle.current().pid())) return null;
    String name = job == null ? AdbShell.pkg() : "screenrecord";
    if (path.endsWith("cmdline")) return (job == null ? name : String.join("\0", job.args)) + "\0";
    // proc(5): state is field 3 and the start time, in hundredths of a second since boot, field 22.
    long start = job == null ? 0 : (long) (job.started * 100);
    return pid + " (" + name.substring(Math.max(0, name.length() - 15)) + ") S 1" + " 0".repeat(17) + " " + start + " 0 0\n";
  }
}
