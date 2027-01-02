package dev.apksim.art;

import dev.apksim.video.ContainerWriter;
import dev.apksim.video.ScreenEncoder;
import java.awt.image.BufferedImage;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.channels.Channels;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.BooleanSupplier;
import static java.nio.charset.StandardCharsets.UTF_8;
import static java.nio.file.StandardOpenOption.*;

/**
 * {@code screenrecord} (foreground and {@code &}) and the virtual {@code /proc} files automation tools read.
 * Background recordings run on daemon threads with synthetic PIDs above any host PID; nothing ever signals a host process.
 */
final class AdbJobs {
  static final class Job {
    final long pid;
    final List<String> args;
    final double started;
    volatile boolean stop;
    final CountDownLatch done = new CountDownLatch(1);

    Job(long pid, List<String> args, double started) {
      this.pid = pid;
      this.args = args;
      this.started = started;
    }
  }

  private static final int FPS = 15;
  private final long bootedNanos = System.nanoTime()
      - Duration.between(ProcessHandle.current().info().startInstant().orElse(Instant.now()), Instant.now()).toNanos();
  private final String bootId = UUID.randomUUID().toString();
  private final Map<Long, Job> jobs = new ConcurrentSkipListMap<>();
  private final AtomicLong pids = new AtomicLong(5_000_000);
  private final AtomicInteger stopGeneration = new AtomicInteger();
  private final AtomicBoolean recording = new AtomicBoolean();

  static AdbJobs of(Vm vm) { return vm.state(AdbJobs.class, ignored -> new AdbJobs()); }

  Collection<Job> all() { return jobs.values(); }

  boolean has(long pid) { return jobs.containsKey(pid); }

  /** Ends a background recording as SIGINT does, keeping the movie. Returns whether that synthetic PID exists. */
  boolean stop(long pid) {
    Job job = jobs.get(pid);
    if (job != null) job.stop = true;
    return job != null;
  }

  /** Signals all foreground and background {@code screenrecord} sessions to finish and save their movie. */
  void pkillScreenrecord() {
    stopGeneration.incrementAndGet();
    for (Job job : jobs.values()) job.stop = true;
  }

  /** Stops all running background jobs when the adb server shuts down. */
  void close() {
    pkillScreenrecord();
    for (Job job : List.copyOf(jobs.values())) {
      try { job.done.await(3, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
    }
  }

  double uptimeSeconds() { return Math.max(0.0, (System.nanoTime() - bootedNanos) / 1e9); }

  /** The running app's processes by id (empty while force-stopped), this one first. */
  static Map<Integer, String> processes(Vm vm) {
    Map<Integer, String> out = new LinkedHashMap<>();
    if (vm.framework.stopped) return out;
    ArtProcesses all = vm.processes;
    out.put(Processes.pid(), all == null ? vm.framework.context.pkg : all.processName());
    if (all != null) out.putAll(new TreeMap<>(all.pids()));
    return out;
  }

  /** Whether {@code path} is {@code /proc}, {@code /proc/self}, or a live guest/job process directory. */
  boolean isProcDir(Vm vm, String path) {
    if (path.equals("/proc") || path.equals("/proc/self")) return true;
    if (!path.matches("/proc/[0-9]{1,18}")) return false;
    long pid = Long.parseLong(path.substring(6));
    if (has(pid)) return true;
    return pid <= Integer.MAX_VALUE && processes(vm).containsKey((int) pid);
  }

  /** The virtual {@code /proc} file's bytes, or null when {@code path} is not a served {@code /proc} file. */
  byte[] proc(Vm vm, String path) {
    String text = switch (path) {
      case "/proc/uptime" -> String.format(Locale.ROOT, "%.2f 0.00\n", uptimeSeconds());
      case "/proc/sys/kernel/random/boot_id" -> bootId + "\n";
      case "/proc/mounts" -> "/dev/block/dm-0 /data f2fs rw 0 0\n/dev/fuse /storage/emulated fuse rw 0 0\n";
      default -> processFile(vm, path);
    };
    return text == null ? null : text.getBytes(UTF_8);
  }

  private String processFile(Vm vm, String path) {
    if (!path.matches("/proc/[0-9]{1,18}/(cmdline|stat)")) return null;
    long pid = Long.parseLong(path.split("/")[2]);
    Job job = jobs.get(pid);
    String name = job != null ? "screenrecord" : pid <= Integer.MAX_VALUE ? processes(vm).get((int) pid) : null;
    if (name == null) return null;
    if (path.endsWith("cmdline")) return (job == null ? name : String.join("\0", job.args)) + "\0";
    // proc(5): state is field 3 and the start time, in hundredths of a second since boot, field 22.
    long start = job == null ? 0 : (long) (job.started * 100);
    String comm = name.substring(Math.max(0, name.length() - 15));
    return pid + " (" + comm + ") S 1" + " 0".repeat(17) + " " + start + " 0 0\n";
  }

  /** Starts a background {@code screenrecord ... &} job, returning its synthetic PID. */
  long startRecord(AdbShell origin, List<String> args, String redirectOut, String redirectErr) {
    Job job = new Job(pids.incrementAndGet(), List.copyOf(args), uptimeSeconds());
    jobs.put(job.pid, job);
    String logTarget = redirectErr != null ? redirectErr : redirectOut;
    Thread t = new Thread(() -> {
      try {
        AdbShell worker = origin.detached();
        try {
          record(worker, job.args.subList(1, job.args.size()), () -> job.stop, null);
        } catch (AdbTools.Exit e) {
          writeLog(worker, logTarget, (e.out != null ? e.out : e.getMessage() + "\n"));
        } catch (IOException | RuntimeException e) {
          writeLog(worker, logTarget, "screenrecord: " + e.getMessage() + "\n");
        }
      } finally {
        jobs.remove(job.pid);
        job.done.countDown();
      }
    }, "apksim-art-screenrecord");
    t.setDaemon(true);
    t.start();
    return job.pid;
  }

  private static void writeLog(AdbShell shell, String target, String text) {
    if (target == null || target.equals("/dev/null") || text == null || text.isEmpty()) return;
    try { shell.writeRedirect(target, text.getBytes(UTF_8), false); }
    catch (IOException ignored) {}
  }

  /**
   * {@code screenrecord [--time-limit N] [--size WxH] [--bit-rate BPS] [--verbose] FILE}.
   * Records frames until {@code --time-limit} (default and cap 180 s), client disconnect, Ctrl-C, {@code kill},
   * {@code pkill -f screenrecord}, or a display rotation/resize. Writes H.264 MP4 when a native H.264 encoder is
   * available and the path ends in {@code .mp4}, else Motion-JPEG AVI via {@link ArtMovie}.
   */
  void record(AdbShell shell, List<String> opts, BooleanSupplier stopped, InputStream keys) throws IOException {
    int generation = stopGeneration.get();
    List<String> a = new ArrayList<>(opts);
    long limit = 180;
    String file = null;
    for (int i = 0; i < a.size(); i++) {
      String o = a.get(i);
      if (o.startsWith("--") && o.indexOf('=') > 0) {
        a.set(i, o.substring(0, o.indexOf('=')));
        a.add(i + 1, o.substring(o.indexOf('=') + 1));
        o = a.get(i);
      }
      switch (o) {
        case "--time-limit" -> {
          try { limit = Long.parseLong(i + 1 < a.size() ? a.get(++i) : ""); }
          catch (NumberFormatException e) { throw new AdbTools.Exit(2, "Error: --time-limit needs a whole number of seconds"); }
        }
        case "--size", "--bit-rate", "--display-id", "--output-format" -> {
          if (++i >= a.size()) throw new AdbTools.Exit(2, "Usage: screenrecord [--time-limit N] [--size WxH] [--bit-rate BPS] FILE");
        }
        case "--verbose", "--bugreport", "--show-frame-time", "--rotate", "--help" -> {}
        default -> {
          if (o.startsWith("-")) throw new AdbTools.Exit(2, "Unknown option " + o);
          file = o;
        }
      }
    }
    if (file == null) throw new AdbTools.Exit(2, "Usage: screenrecord [--time-limit N] [--size WxH] [--bit-rate BPS] FILE");
    if (limit < 1 || limit > 180) throw new AdbTools.Exit(2, "Time limit must be 1 to 180 seconds");
    if (shell.vm().threads.isMain()) throw new AdbTools.Exit(1, "screenrecord: cannot run on the app's main thread");

    AdbSync.Location initialDest;
    try { initialDest = shell.location(file); }
    catch (IOException outside) { throw new AdbTools.Exit(1, "Unable to open '" + file + "': Read-only file system"); }
    GuestFiles.Info existing = initialDest.info();
    if (existing != null && existing.folder()) throw new AdbTools.Exit(1, "Unable to open '" + file + "': Is a directory");

    if (!recording.compareAndSet(false, true)) throw new AdbTools.Exit(1, "screenrecord: already recording");
    try {
      boolean mp4 = file.toLowerCase(Locale.ROOT).endsWith(".mp4") && ScreenEncoder.works();
      try (FileChannel channel = FileChannel.open(Files.createTempFile("apksim-art-screenrecord-", ".tmp"),
          READ, WRITE, DELETE_ON_CLOSE, LinkOption.NOFOLLOW_LINKS)) {
        if (mp4) recordMp4(shell, channel, limit, generation, stopped, keys);
        else recordAvi(shell, channel, limit, generation, stopped, keys);
        channel.position(0);
        // Re-resolve in case am force-stop replaced the guest VM while recording.
        AdbSync.Location dest = shell.location(file);
        shell.saveStream(dest, Channels.newInputStream(channel));
      }
    } finally {
      recording.set(false);
    }
  }

  private void recordAvi(AdbShell shell, FileChannel channel, long limitSeconds, int generation,
      BooleanSupplier stopped, InputStream keys) throws IOException {
    BufferedImage first = shell.captureImage();
    int w = first.getWidth(), h = first.getHeight();
    long startNs = System.nanoTime();
    long endNs = startNs + limitSeconds * 1_000_000_000L;
    long stepNs = 1_000_000_000L / FPS;
    ArtMovie movie = new ArtMovie(channel, w, h, FPS);
    int lastFrame = shell.vm().framework.frames();
    movie.frame(first, 0);
    long lastCaptureNs = startNs;
    while (!isStopping(shell, generation, stopped, endNs, keys)) {
      sleepSlice(33);
      long now = System.nanoTime();
      if (now - lastCaptureNs < stepNs) continue;
      int currentFrame = shell.vm().framework.frames();
      if (currentFrame == lastFrame) continue;
      BufferedImage img = shell.captureImage();
      if (img.getWidth() != w || img.getHeight() != h) break; // rotation/resize ends the movie cleanly
      lastFrame = currentFrame;
      lastCaptureNs = now;
      movie.frame(img, (now - startNs) / 1_000_000L);
    }
    long elapsedMs = Math.max(1000L / FPS, (System.nanoTime() - startNs) / 1_000_000L);
    int currentFrame = shell.vm().framework.frames();
    if (currentFrame != lastFrame && !shell.closed) {
      try {
        BufferedImage img = shell.captureImage();
        if (img.getWidth() == w && img.getHeight() == h) movie.frame(img, elapsedMs, true);
      } catch (IOException ignored) {}
    }
    movie.hold(elapsedMs);
    movie.finish();
  }

  private void recordMp4(AdbShell shell, FileChannel channel, long limitSeconds, int generation,
      BooleanSupplier stopped, InputStream keys) throws IOException {
    BufferedImage first = shell.captureImage();
    int w = first.getWidth() & ~1, h = first.getHeight() & ~1;
    int kbps = (int) Math.max(300, Math.min(6000, (long) w * h * FPS / 8000));
    ScreenEncoder encoder = ScreenEncoder.open(w, h, kbps);
    if (encoder == null) {
      recordAvi(shell, channel, limitSeconds, generation, stopped, keys);
      return;
    }
    ContainerWriter.Output out = new ContainerWriter.Output() {
      @Override public void setLength(long size) throws IOException { channel.truncate(size); }
      @Override public void seek(long at) throws IOException { channel.position(at); }
      @Override public void write(byte[] block) throws IOException {
        ByteBuffer buf = ByteBuffer.wrap(block);
        while (buf.hasRemaining()) channel.write(buf);
      }
      @Override public void close() {}
    };
    ContainerWriter writer = new ContainerWriter(out, false);
    int track = writer.add("video/avc", encoder.width(), encoder.height(), new byte[0][]);
    writer.start(0, null);
    long startNs = System.nanoTime();
    long endNs = startNs + limitSeconds * 1_000_000_000L;
    long stepNs = 1_000_000_000L / FPS;
    byte[] bgra = toBgra(first, encoder.width(), encoder.height());
    int lastFrame = shell.vm().framework.frames();
    boolean csdSent = false;
    long tick = 0;
    try (encoder) {
      while (true) {
        long ptsUs = tick * 1_000_000L / FPS;
        boolean key = tick == 0 || tick % (FPS * 2) == 0;
        byte[] au = encoder.encode(bgra, encoder.width() * 4, ptsUs, key);
        if (au != null && au.length > 1) {
          byte[] payload = Arrays.copyOfRange(au, 1, au.length);
          if (!csdSent) {
            writer.write(track, payload, 0, 2);
            csdSent = true;
          }
          writer.write(track, payload, ptsUs, au[0] == 1 ? 1 : 0);
        }
        tick++;
        if (isStopping(shell, generation, stopped, endNs, keys)) break;
        long nextNs = startNs + tick * stepNs;
        while (System.nanoTime() < nextNs && !isStopping(shell, generation, stopped, endNs, keys)) {
          sleepSlice(Math.min(33, Math.max(1, (nextNs - System.nanoTime()) / 1_000_000L)));
        }
        if (isStopping(shell, generation, stopped, endNs, keys)) break;
        int currentFrame = shell.vm().framework.frames();
        if (currentFrame != lastFrame) {
          BufferedImage img = shell.captureImage();
          if ((img.getWidth() & ~1) != encoder.width() || (img.getHeight() & ~1) != encoder.height()) break;
          bgra = toBgra(img, encoder.width(), encoder.height());
          lastFrame = currentFrame;
        }
      }
      writer.write(track, new byte[0], tick * 1_000_000L / FPS, 4);
      writer.stop();
    }
  }

  private static byte[] toBgra(BufferedImage img, int w, int h) {
    int[] argb = new int[w * h];
    img.getRGB(0, 0, w, h, argb, 0, w);
    byte[] out = new byte[w * h * 4];
    for (int i = 0, o = 0; i < argb.length; i++) {
      int p = argb[i];
      out[o++] = (byte) p;
      out[o++] = (byte) (p >> 8);
      out[o++] = (byte) (p >> 16);
      out[o++] = (byte) (p >>> 24);
    }
    return out;
  }

  private boolean isStopping(AdbShell shell, int generation, BooleanSupplier stopped, long endNs, InputStream keys) {
    if (shell.closed || generation != stopGeneration.get() || System.nanoTime() >= endNs
        || stopped != null && stopped.getAsBoolean()) return true;
    if (keys != null) {
      try {
        while (keys.available() > 0) {
          int b = keys.read();
          if (b < 0 || b == 0x03) return true;
        }
      } catch (IOException ignored) { return true; }
    }
    return false;
  }

  private static void sleepSlice(long ms) {
    try { Thread.sleep(ms); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
  }
}
