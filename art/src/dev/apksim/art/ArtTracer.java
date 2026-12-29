package dev.apksim.art;

import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.ReentrantLock;

/**
 * In-process Perfetto trace recorder for the ART engine.
 *
 * <p>When tracing is off, {@link #enabled} is {@code false} and every hot-path hook returns after a single volatile
 * read. When active, captures {@code android.os.Trace}, native {@code ATrace_*}, ART frame/Choreographer/traversal/
 * looper slices, counters, and optional thread stack samples (preferring guest DEX frames) into standard
 * {@code .perfetto-trace} protobuf files via {@link ArtPerfettoWriter}.
 */
final class ArtTracer {
  static volatile boolean enabled;

  static final int KIND_SLICE_BEGIN = 1;
  static final int KIND_SLICE_END = 2;
  static final int KIND_INSTANT = 3;
  static final int KIND_COUNTER_INT = 4;
  static final int KIND_COUNTER_DOUBLE = 5;
  static final int KIND_SAMPLE = 6;

  private static final int DEFAULT_MAX_EVENTS = 500_000;
  private static final int DEFAULT_MAX_SAMPLES = 200_000;
  private static final int MAX_INTERNED_STACKS = 16_384;
  private static final ReentrantLock LOCK = new ReentrantLock();

  private static volatile Session active;

  private ArtTracer() {}

  static final class Event {
    final int kind;
    final long timestampNs;
    final long tid;
    final String trackName;
    final String category;
    final String name;
    final long longVal;
    final double doubleVal;
    final StackTraceElement[] stack;

    Event(int kind, long timestampNs, long tid, String trackName, String category, String name,
          long longVal, double doubleVal, StackTraceElement[] stack) {
      this.kind = kind;
      this.timestampNs = timestampNs;
      this.tid = tid;
      this.trackName = trackName;
      this.category = category;
      this.name = name;
      this.longVal = longVal;
      this.doubleVal = doubleVal;
      this.stack = stack;
    }
  }

  private static final class StackKey {
    final StackTraceElement[] frames;
    final int hash;
    StackKey(StackTraceElement[] frames) {
      this.frames = frames;
      this.hash = Arrays.hashCode(frames);
    }
    @Override public int hashCode() { return hash; }
    @Override public boolean equals(Object o) {
      return o instanceof StackKey other && other.hash == hash && Arrays.equals(frames, other.frames);
    }
  }

  private static final class Session {
    final Vm vm;
    final String processName;
    final Path outFile;
    final long startedNs;
    final int maxEvents;
    final int maxSamples;
    final ConcurrentLinkedQueue<Event> events = new ConcurrentLinkedQueue<>();
    final ConcurrentHashMap<Long, String> threadNames = new ConcurrentHashMap<>();
    final AtomicInteger eventCount = new AtomicInteger();
    final AtomicInteger sampleCount = new AtomicInteger();
    final AtomicInteger droppedEvents = new AtomicInteger();
    final AtomicInteger droppedSamples = new AtomicInteger();
    volatile boolean stopped;
    Thread samplerThread;

    Session(Vm vm, Path outFile, int maxEvents, int maxSamples) {
      this.vm = vm;
      this.processName = vm != null && vm.framework != null && vm.framework.context != null
          ? vm.framework.context.pkg : System.getProperty("apksim.package", "apksim");
      this.outFile = outFile;
      this.startedNs = System.nanoTime();
      this.maxEvents = maxEvents;
      this.maxSamples = maxSamples;
    }

    void recordEvent(Event ev) {
      if (stopped) return;
      if (eventCount.incrementAndGet() > maxEvents) {
        eventCount.decrementAndGet();
        droppedEvents.incrementAndGet();
        return;
      }
      events.add(ev);
    }

    void recordSample(Event ev) {
      if (stopped) return;
      if (sampleCount.incrementAndGet() > maxSamples) {
        sampleCount.decrementAndGet();
        droppedSamples.incrementAndGet();
        return;
      }
      events.add(ev);
    }

    @SuppressWarnings("deprecation")
    void noteThread(Thread t) {
      threadNames.computeIfAbsent(t.getId(), k -> t.getName());
    }
  }

  // ---- android.os.Trace platform handler ----

  static Object call(Vm vm, String method, Object[] args) {
    return switch (method) {
      case "isEnabled()Z", "isTagEnabled(J)Z" -> enabled ? 1 : 0;
      case "beginSection(Ljava/lang/String;)V" -> {
        if (enabled) beginSection("app", args[0] == null ? "" : String.valueOf(args[0]));
        yield null;
      }
      case "traceBegin(JLjava/lang/String;)V" -> {
        if (enabled) beginSection("app", args[1] == null ? "" : String.valueOf(args[1]));
        yield null;
      }
      case "endSection()V", "traceEnd(J)V" -> {
        if (enabled) endSection("app");
        yield null;
      }
      case "beginAsyncSection(Ljava/lang/String;I)V" -> {
        if (enabled) beginAsyncSection(null, "app", String.valueOf(args[0]), (int) args[1]);
        yield null;
      }
      case "endAsyncSection(Ljava/lang/String;I)V" -> {
        if (enabled) endAsyncSection(null, "app", String.valueOf(args[0]), (int) args[1]);
        yield null;
      }
      case "asyncTraceBegin(JLjava/lang/String;I)V" -> {
        if (enabled) beginAsyncSection(null, "app", String.valueOf(args[1]), (int) args[2]);
        yield null;
      }
      case "asyncTraceEnd(JLjava/lang/String;I)V" -> {
        if (enabled) endAsyncSection(null, "app", String.valueOf(args[1]), (int) args[2]);
        yield null;
      }
      case "asyncTraceForTrackBegin(JLjava/lang/String;Ljava/lang/String;I)V" -> {
        if (enabled) beginAsyncSection(String.valueOf(args[1]), "app", String.valueOf(args[2]), (int) args[3]);
        yield null;
      }
      case "asyncTraceForTrackEnd(JLjava/lang/String;I)V" -> {
        if (enabled) endAsyncSection(String.valueOf(args[1]), "app", String.valueOf(args[1]), (int) args[2]);
        yield null;
      }
      case "setCounter(Ljava/lang/String;J)V" -> {
        if (enabled) counter("app", String.valueOf(args[0]), (long) args[1]);
        yield null;
      }
      case "traceCounter(JLjava/lang/String;I)V" -> {
        if (enabled) counter("app", String.valueOf(args[1]), (int) args[2]);
        yield null;
      }
      case "traceCounter(JLjava/lang/String;J)V" -> {
        if (enabled) counter("app", String.valueOf(args[1]), (long) args[2]);
        yield null;
      }
      case "instant(JLjava/lang/String;)V" -> {
        if (enabled) instant(null, "app", String.valueOf(args[1]));
        yield null;
      }
      case "instantForTrack(JLjava/lang/String;Ljava/lang/String;)V" -> {
        if (enabled) instant(String.valueOf(args[1]), "app", String.valueOf(args[2]));
        yield null;
      }
      case "setAppTracingAllowed(Z)V", "setTracingEnabled(ZI)V", "setTracingEnabled(Z)V" -> null;
      default -> Platform.MISSING;
    };
  }

  // ---- session lifecycle ----

  static String start(Vm vm, Path outFile, boolean samples, long sampleIntervalMs) {
    LOCK.lock();
    try {
      if (active != null) {
        return "error: already tracing to " + (active.outFile != null ? active.outFile : "(memory)")
            + " (stop it first)";
      }
      if (outFile != null) {
        Path parent = outFile.toAbsolutePath().getParent();
        if (parent != null) {
          try { Files.createDirectories(parent); }
          catch (IOException e) { return "error: cannot create directory for " + outFile + ": " + e.getMessage(); }
        }
      }
      int maxEvents = Integer.getInteger("apksim.trace.maxEvents", DEFAULT_MAX_EVENTS);
      int maxSamples = Integer.getInteger("apksim.trace.maxSamples", DEFAULT_MAX_SAMPLES);
      Session s = new Session(vm, outFile, Math.max(1000, maxEvents), Math.max(1000, maxSamples));
      active = s;
      enabled = true;
      if (samples) startSampler(s, Math.max(1L, sampleIntervalMs));
      return "tracing to " + (outFile != null ? outFile : "(memory)")
          + (samples ? " (stack samples every " + Math.max(1L, sampleIntervalMs) + " ms)" : "");
    } finally {
      LOCK.unlock();
    }
  }

  static String stop(Path overrideOut) {
    Session s;
    Path dest;
    LOCK.lock();
    try {
      s = active;
      if (s == null) return "error: not tracing";
      dest = overrideOut != null ? overrideOut : s.outFile;
      if (dest == null) return "error: no output file (pass a path to trace stop FILE)";
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
    } finally {
      LOCK.unlock();
    }
    return flushSessionToFile(s, dest);
  }

  static byte[] stopToBytes() throws IOException {
    Session s;
    LOCK.lock();
    try {
      s = active;
      if (s == null) return new byte[0];
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
    } finally {
      LOCK.unlock();
    }
    return serializeToBytes(s);
  }

  static void stopOnExit() {
    if (active == null) return;
    boolean locked;
    try { locked = LOCK.tryLock(500, TimeUnit.MILLISECONDS); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); return; }
    if (!locked) return;
    Session s;
    try {
      s = active;
      if (s == null || s.outFile == null) return;
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
    } finally {
      LOCK.unlock();
    }
    System.err.println("[apksim] " + flushSessionToFile(s, s.outFile));
  }

  static String status() {
    Session s = active;
    if (s == null) return "trace off";
    long durMs = (System.nanoTime() - s.startedNs) / 1_000_000L;
    int total = s.eventCount.get() + s.sampleCount.get();
    return "tracing to " + (s.outFile != null ? s.outFile : "(memory)")
        + " (" + total + " events"
        + (s.sampleCount.get() > 0 ? ", " + s.sampleCount.get() + " samples" : "")
        + ", " + durMs + " ms)";
  }

  static String command(Vm vm, String arg) {
    String trimmed = arg == null ? "" : arg.strip();
    if (trimmed.isEmpty() || trimmed.equals("status")) return status();
    String[] a = trimmed.split("\\s+");
    return switch (a[0]) {
      case "start" -> {
        String file = null;
        boolean samples = false;
        long sampleMs = 5L;
        for (int i = 1; i < a.length; i++) {
          String tok = a[i];
          if (tok.equals("--samples")) {
            samples = true;
            if (i + 1 < a.length && a[i + 1].matches("[0-9]+")) sampleMs = Long.parseLong(a[++i]);
          } else if (tok.startsWith("--samples=")) {
            samples = true;
            String v = tok.substring("--samples=".length());
            if (!v.matches("[0-9]+")) yield "error: usage: trace [status | start [FILE] [--samples [MS]] | stop [FILE]]";
            sampleMs = Long.parseLong(v);
          } else if (file == null) {
            file = tok;
          } else {
            yield "error: usage: trace [status | start [FILE] [--samples [MS]] | stop [FILE]]";
          }
        }
        Path p = file != null ? Path.of(file).toAbsolutePath()
            : Path.of(System.getProperty("java.io.tmpdir"), "trace.perfetto-trace");
        yield start(vm, p, samples, sampleMs);
      }
      case "stop" -> {
        Path p = a.length > 1 ? Path.of(a[1]).toAbsolutePath() : null;
        yield stop(p);
      }
      default -> "error: usage: trace [status | start [FILE] [--samples [MS]] | stop [FILE]]";
    };
  }

  // ---- event hooks ----

  @SuppressWarnings("deprecation")
  static void beginSection(String category, String name) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    s.noteThread(t);
    s.recordEvent(new Event(KIND_SLICE_BEGIN, System.nanoTime(), t.getId(), null,
        category, name != null ? name : "", 0L, 0.0, null));
  }

  @SuppressWarnings("deprecation")
  static void endSection(String category) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    s.noteThread(t);
    s.recordEvent(new Event(KIND_SLICE_END, System.nanoTime(), t.getId(), null,
        category, null, 0L, 0.0, null));
  }

  @SuppressWarnings("deprecation")
  static void beginAsyncSection(String trackName, String category, String name, int cookie) {
    Session s = active;
    if (s == null) return;
    String track = asyncTrackKey(trackName, name, cookie);
    s.recordEvent(new Event(KIND_SLICE_BEGIN, System.nanoTime(), Thread.currentThread().getId(), track,
        category, name != null ? name : "", 0L, 0.0, null));
  }

  @SuppressWarnings("deprecation")
  static void endAsyncSection(String trackName, String category, String name, int cookie) {
    Session s = active;
    if (s == null) return;
    String track = asyncTrackKey(trackName, name, cookie);
    s.recordEvent(new Event(KIND_SLICE_END, System.nanoTime(), Thread.currentThread().getId(), track,
        category, null, 0L, 0.0, null));
  }

  @SuppressWarnings("deprecation")
  static void instant(String trackName, String category, String name) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    if (trackName == null) s.noteThread(t);
    s.recordEvent(new Event(KIND_INSTANT, System.nanoTime(), t.getId(), trackName,
        category, name != null ? name : "", 0L, 0.0, null));
  }

  @SuppressWarnings("deprecation")
  static void counter(String category, String name, long value) {
    Session s = active;
    if (s == null) return;
    s.recordEvent(new Event(KIND_COUNTER_INT, System.nanoTime(), Thread.currentThread().getId(), null,
        category, name != null ? name : "counter", value, 0.0, null));
  }

  private static String asyncTrackKey(String trackName, String name, int cookie) {
    if (trackName != null && !trackName.isEmpty()) return trackName + " #" + cookie;
    return (name != null && !name.isEmpty() ? name : "async") + " #" + cookie;
  }

  // ---- stack sampler ----

  @SuppressWarnings("deprecation")
  private static void startSampler(Session s, long intervalMs) {
    boolean allThreads = Boolean.getBoolean("apksim.trace.sampleAllThreads");
    Thread t = new Thread(() -> {
      Map<StackKey, StackTraceElement[]> interned = new HashMap<>(512);
      while (!s.stopped) {
        long now = System.nanoTime();
        Map<Thread, StackTraceElement[]> all = Thread.getAllStackTraces();
        for (Map.Entry<Thread, StackTraceElement[]> e : all.entrySet()) {
          Thread th = e.getKey();
          if (th == Thread.currentThread()) continue;
          if (!allThreads && th.getState() != Thread.State.RUNNABLE) continue;
          StackTraceElement[] guest = s.vm != null ? s.vm.stack.trace(th) : null;
          StackTraceElement[] st = guest != null && guest.length > 0 ? guest : e.getValue();
          if (st == null || st.length == 0) continue;
          StackKey key = new StackKey(st);
          StackTraceElement[] canon = interned.get(key);
          if (canon != null) st = canon;
          else if (interned.size() < MAX_INTERNED_STACKS) interned.put(key, st);
          s.noteThread(th);
          s.recordSample(new Event(KIND_SAMPLE, now, th.getId(), null, null, null, 0L, 0.0, st));
        }
        try { Thread.sleep(intervalMs); }
        catch (InterruptedException ex) { return; }
      }
    }, "apksim-art-trace-sampler");
    t.setDaemon(true);
    s.samplerThread = t;
    t.start();
  }

  private static void stopSampler(Session s) {
    Thread t = s.samplerThread;
    if (t != null) {
      s.stopped = true;
      t.interrupt();
      try { t.join(500); }
      catch (InterruptedException ignored) { Thread.currentThread().interrupt(); }
      s.samplerThread = null;
    }
  }

  // ---- serialization ----

  private static String flushSessionToFile(Session s, Path dest) {
    int evCount = s.eventCount.get();
    int samp = s.sampleCount.get();
    int dropEv = s.droppedEvents.get();
    int dropSamp = s.droppedSamples.get();
    long durMs = (System.nanoTime() - s.startedNs) / 1_000_000L;
    try {
      long bytes = writeToFile(s, dest);
      return formatSaved(dest, evCount, samp, dropEv, dropSamp, bytes, durMs);
    } catch (IOException e) {
      Path fallback = Path.of(System.getProperty("java.io.tmpdir"),
          "apksim-trace-fallback-" + ProcessHandle.current().pid() + ".perfetto-trace");
      try {
        long bytes = writeToFile(s, fallback);
        return "error: cannot write trace " + dest + " (" + e.getMessage() + "); "
            + formatSaved(fallback, evCount, samp, dropEv, dropSamp, bytes, durMs);
      } catch (IOException e2) {
        return "error: cannot write trace " + dest + ": " + e.getMessage();
      }
    }
  }

  private static String formatSaved(Path dest, int evCount, int samp, int dropEv, int dropSamp, long bytes, long durMs) {
    int total = evCount + samp;
    int drop = dropEv + dropSamp;
    return "trace saved to " + dest + " (" + total + " events"
        + (samp > 0 ? ", " + samp + " samples" : "")
        + (drop > 0 ? ", " + drop + " dropped" : "")
        + ", " + bytes + " bytes, " + durMs + " ms)";
  }

  private static long writeToFile(Session s, Path dest) throws IOException {
    Path parent = dest.toAbsolutePath().getParent();
    if (parent != null) Files.createDirectories(parent);
    Path tmp = dest.resolveSibling(dest.getFileName() + ".apksim-tmp");
    try {
      try (OutputStream os = new BufferedOutputStream(Files.newOutputStream(tmp), 65536)) {
        serialize(s, os);
      }
      long size = Files.size(tmp);
      Files.move(tmp, dest, StandardCopyOption.REPLACE_EXISTING);
      return size;
    } catch (IOException e) {
      Files.deleteIfExists(tmp);
      throw e;
    }
  }

  private static byte[] serializeToBytes(Session s) throws IOException {
    ByteArrayOutputStream baos = new ByteArrayOutputStream(8192);
    serialize(s, baos);
    return baos.toByteArray();
  }

  private static void serialize(Session s, OutputStream os) throws IOException {
    List<Event> list = new ArrayList<>(s.events);
    list.sort(Comparator.comparingLong(e -> e.timestampNs));
    Map<Long, String> threads = new HashMap<>(s.threadNames);
    int pid = (int) ProcessHandle.current().pid();
    new ArtPerfettoWriter(os, pid, s.processName).writeAll(list, threads);
  }
}
