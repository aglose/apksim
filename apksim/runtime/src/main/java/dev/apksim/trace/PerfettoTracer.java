package dev.apksim.trace;

import dev.apksim.Answers;
import dev.apksim.NativeTrace;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.ReentrantLock;

/**
 * In-process Perfetto trace recorder for running apksim instances.
 *
 * <p>When tracing is off, {@link #enabled} is {@code false} and every hot-path hook returns after a single volatile
 * read. When active, events from {@code android.os.Trace}, {@code com.android.internal.dev.perfetto.sdk.PerfettoTrace},
 * native {@code ATrace_*}, {@code Host}/{@code HwRenderer}, and optional runnable-thread stack samples are buffered in
 * memory and serialized on stop as a standard {@code .perfetto-trace} protobuf via {@link PerfettoWriter}.
 */
public final class PerfettoTracer {
  /** Fast-path gate: single volatile read when tracing is off. */
  public static volatile boolean enabled;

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
  private static final AtomicLong NEXT_SESSION_ID = new AtomicLong(1);
  private static volatile ConcurrentHashMap<Long, Session> sdkSessions;

  private PerfettoTracer() {}

  private static ConcurrentHashMap<Long, Session> sdkSessions() {
    ConcurrentHashMap<Long, Session> m = sdkSessions;
    if (m == null) {
      LOCK.lock();
      try {
        m = sdkSessions;
        if (m == null) sdkSessions = m = new ConcurrentHashMap<>();
      } finally {
        LOCK.unlock();
      }
    }
    return m;
  }

  public static final class Arg {
    public static final int BOOL = 1;
    public static final int INT64 = 2;
    public static final int DOUBLE = 3;
    public static final int STRING = 4;

    final int kind;
    final String name;
    final boolean boolVal;
    final long longVal;
    final double doubleVal;
    final String strVal;

    public static Arg ofBool(String name, boolean v) { return new Arg(BOOL, name, v, 0, 0, null); }
    public static Arg ofInt64(String name, long v) { return new Arg(INT64, name, false, v, 0, null); }
    public static Arg ofDouble(String name, double v) { return new Arg(DOUBLE, name, false, 0, v, null); }
    public static Arg ofString(String name, String v) { return new Arg(STRING, name, false, 0, 0, v); }

    private Arg(int kind, String name, boolean boolVal, long longVal, double doubleVal, String strVal) {
      this.kind = kind;
      this.name = name != null ? name : "";
      this.boolVal = boolVal;
      this.longVal = longVal;
      this.doubleVal = doubleVal;
      this.strVal = strVal;
    }
  }

  static final class Event {
    final int kind;
    final long timestampNs;
    final long tid;
    final String trackName;
    final String category;
    final String name;
    final long longVal;
    final double doubleVal;
    final long flowId;
    final long terminatingFlowId;
    final List<Arg> args;
    final StackTraceElement[] stack;

    Event(int kind, long timestampNs, long tid, String trackName, String category, String name,
          long longVal, double doubleVal, long flowId, long terminatingFlowId,
          List<Arg> args, StackTraceElement[] stack) {
      this.kind = kind;
      this.timestampNs = timestampNs;
      this.tid = tid;
      this.trackName = trackName;
      this.category = category;
      this.name = name;
      this.longVal = longVal;
      this.doubleVal = doubleVal;
      this.flowId = flowId;
      this.terminatingFlowId = terminatingFlowId;
      this.args = args;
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

    Session(Path outFile, int maxEvents, int maxSamples) {
      this.outFile = outFile;
      this.startedNs = System.nanoTime();
      this.maxEvents = maxEvents;
      this.maxSamples = maxSamples;
    }

    void recordEvent(Event ev) {
      if (stopped) return;
      int n = eventCount.incrementAndGet();
      if (n > maxEvents) {
        eventCount.decrementAndGet();
        droppedEvents.incrementAndGet();
        return;
      }
      events.add(ev);
    }

    void recordSample(Event ev) {
      if (stopped) return;
      int n = sampleCount.incrementAndGet();
      if (n > maxSamples) {
        sampleCount.decrementAndGet();
        droppedSamples.incrementAndGet();
        return;
      }
      events.add(ev);
    }

    void noteThread(Thread t) {
      long id = t.threadId();
      threadNames.computeIfAbsent(id, k -> t.getName());
    }
  }

  /** Starts tracing from launch properties ({@code --trace FILE}, {@code --trace-samples}). */
  public static void startFromProperties(java.util.function.Function<String, Path> pathResolver) {
    String out = System.getProperty("apksim.trace");
    if (out == null || out.isEmpty()) return;
    boolean samples = Boolean.getBoolean("apksim.trace.samples");
    long sampleMs = Math.max(1L, Long.getLong("apksim.trace.samplesMs", 5L));
    Path path = pathResolver.apply(out);
    start(path, samples, sampleMs);
  }

  /** Starts a new tracing session. Refuses if a session is already active. */
  public static String start(Path outFile, boolean samples, long sampleIntervalMs) {
    LOCK.lock();
    try {
      if (active != null) {
        return Answers.failed("error: already tracing to " + (active.outFile != null ? active.outFile : "(memory)")
            + " (stop it first)");
      }
      if (outFile != null) {
        Path parent = outFile.toAbsolutePath().getParent();
        if (parent != null) {
          try {
            Files.createDirectories(parent);
          } catch (IOException e) {
            return Answers.failed("error: cannot create directory for " + outFile + ": " + e.getMessage());
          }
        }
      }
      int maxEvents = Integer.getInteger("apksim.trace.maxEvents", DEFAULT_MAX_EVENTS);
      int maxSamples = Integer.getInteger("apksim.trace.maxSamples", DEFAULT_MAX_SAMPLES);
      Session s = new Session(outFile, Math.max(1000, maxEvents), Math.max(1000, maxSamples));
      active = s;
      enabled = true;
      NativeTrace.setEnabled(true);
      if (samples) {
        startSampler(s, Math.max(1L, sampleIntervalMs));
      }
      return "tracing to " + (outFile != null ? outFile : "(memory)")
          + (samples ? " (stack samples every " + Math.max(1L, sampleIntervalMs) + " ms)" : "");
    } finally {
      LOCK.unlock();
    }
  }

  /** Starts an in-memory session for {@code PerfettoTrace.native_start_session}. */
  public static long startSdkSession() {
    LOCK.lock();
    try {
      int maxEvents = Integer.getInteger("apksim.trace.maxEvents", DEFAULT_MAX_EVENTS);
      int maxSamples = Integer.getInteger("apksim.trace.maxSamples", DEFAULT_MAX_SAMPLES);
      Session s = new Session(null, Math.max(1000, maxEvents), Math.max(1000, maxSamples));
      long handle = NEXT_SESSION_ID.getAndIncrement();
      sdkSessions().put(handle, s);
      if (active == null) {
        active = s;
        enabled = true;
        NativeTrace.setEnabled(true);
      }
      return handle;
    } finally {
      LOCK.unlock();
    }
  }

  /** Stops an SDK session and returns the serialized {@code .perfetto-trace} bytes. */
  public static byte[] stopSdkSession(long handle) {
    Session s;
    LOCK.lock();
    try {
      ConcurrentHashMap<Long, Session> m = sdkSessions;
      s = m != null ? m.remove(handle) : null;
      if (s == null) return new byte[0];
      stopSampler(s);
      s.stopped = true;
      if (active == s) {
        active = null;
        enabled = false;
        NativeTrace.setEnabled(false);
      }
    } finally {
      LOCK.unlock();
    }
    try {
      return serializeToBytes(s);
    } catch (IOException e) {
      return new byte[0];
    }
  }

  /** Stops the active session and writes the {@code .perfetto-trace} file. */
  public static String stop(Path overrideOut) {
    Session s;
    Path dest;
    LOCK.lock();
    try {
      s = active;
      if (s == null) return Answers.failed("error: not tracing");
      dest = overrideOut != null ? overrideOut : s.outFile;
      if (dest == null) return Answers.failed("error: no output file (pass a path to trace stop FILE)");
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
      NativeTrace.setEnabled(false);
    } finally {
      LOCK.unlock();
    }
    return flushSessionToFile(s, dest);
  }

  /** Stops the active session and returns the serialized bytes without writing to disk. */
  public static byte[] stopToBytes() throws IOException {
    Session s;
    LOCK.lock();
    try {
      s = active;
      if (s == null) return new byte[0];
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
      NativeTrace.setEnabled(false);
    } finally {
      LOCK.unlock();
    }
    return serializeToBytes(s);
  }

  /**
   * Flushes an active {@code --trace} session on process exit (normal quit, crash, ANR/timeout, {@code System.exit},
   * {@code quit fast}, {@code adb emu kill}). Uses a bounded {@code tryLock} so crash/halt paths never hang.
   */
  public static void stopOnExit() {
    if (active == null) return;
    boolean locked;
    try {
      locked = LOCK.tryLock(500, TimeUnit.MILLISECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return;
    }
    if (!locked) return;
    Session s;
    try {
      s = active;
      if (s == null || s.outFile == null) return;
      stopSampler(s);
      s.stopped = true;
      active = null;
      enabled = false;
      NativeTrace.setEnabled(false);
    } finally {
      LOCK.unlock();
    }
    String msg = flushSessionToFile(s, s.outFile);
    System.err.println("[apksim] " + msg);
  }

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
      // Fall back to a writable temp path inside the sandbox so the captured trace is not lost.
      Path fallback = Path.of(System.getProperty("java.io.tmpdir"),
          "apksim-trace-fallback-" + ProcessHandle.current().pid() + ".perfetto-trace");
      try {
        long bytes = writeToFile(s, fallback);
        return Answers.failed("error: cannot write trace " + dest + " (" + e.getMessage() + "); "
            + formatSaved(fallback, evCount, samp, dropEv, dropSamp, bytes, durMs));
      } catch (IOException e2) {
        return Answers.failed("error: cannot write trace " + dest + ": " + e.getMessage());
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

  /** Status line for the {@code trace} control command. */
  public static String status() {
    Session s = active;
    if (s == null) return "trace off";
    long durMs = (System.nanoTime() - s.startedNs) / 1_000_000L;
    int total = s.eventCount.get() + s.sampleCount.get();
    return "tracing to " + (s.outFile != null ? s.outFile : "(memory)")
        + " (" + total + " events"
        + (s.sampleCount.get() > 0 ? ", " + s.sampleCount.get() + " samples" : "")
        + ", " + durMs + " ms)";
  }

  /** Handles the {@code trace} control command. */
  public static String command(String[] a, java.util.function.Function<String, Path> pathResolver) {
    if (a.length == 1 || a[1].equals("status")) return status();
    switch (a[1]) {
      case "start" -> {
        String file = null;
        boolean samples = false;
        long sampleMs = 5L;
        for (int i = 2; i < a.length; i++) {
          String arg = a[i];
          if (arg.equals("--samples")) {
            samples = true;
            if (i + 1 < a.length && a[i + 1].matches("[0-9]+")) {
              sampleMs = Long.parseLong(a[++i]);
            }
          } else if (arg.startsWith("--samples=")) {
            samples = true;
            sampleMs = Long.parseLong(arg.substring("--samples=".length()));
          } else if (file == null) {
            file = arg;
          } else {
            return Answers.failed("error: usage: trace [status | start [FILE] [--samples [MS]] | stop [FILE]]");
          }
        }
        Path p = file != null
            ? pathResolver.apply(file)
            : Path.of(System.getProperty("java.io.tmpdir"), "trace.perfetto-trace");
        return start(p, samples, sampleMs);
      }
      case "stop" -> {
        Path p = a.length > 2 ? pathResolver.apply(a[2]) : null;
        return stop(p);
      }
      default -> {
        return Answers.failed("error: usage: trace [status | start [FILE] [--samples [MS]] | stop [FILE]]");
      }
    }
  }

  // --- Event recording hooks (called from ShadowSimTrace, ShadowSimPerfettoTrace, NativeTrace, Host, HwRenderer) ---

  public static void beginSection(String category, String name) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    s.noteThread(t);
    s.recordEvent(new Event(KIND_SLICE_BEGIN, System.nanoTime(), t.threadId(), null,
        category, name != null ? name : "", 0L, 0.0, 0L, 0L, null, null));
  }

  public static void endSection(String category) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    s.noteThread(t);
    s.recordEvent(new Event(KIND_SLICE_END, System.nanoTime(), t.threadId(), null,
        category, null, 0L, 0.0, 0L, 0L, null, null));
  }

  public static void beginAsyncSection(String trackName, String category, String name, int cookie) {
    Session s = active;
    if (s == null) return;
    String track = asyncTrackKey(trackName, name, cookie);
    s.recordEvent(new Event(KIND_SLICE_BEGIN, System.nanoTime(), Thread.currentThread().threadId(), track,
        category, name != null ? name : "", 0L, 0.0, 0L, 0L, null, null));
  }

  public static void endAsyncSection(String trackName, String category, String name, int cookie) {
    Session s = active;
    if (s == null) return;
    String track = asyncTrackKey(trackName, name, cookie);
    s.recordEvent(new Event(KIND_SLICE_END, System.nanoTime(), Thread.currentThread().threadId(), track,
        category, null, 0L, 0.0, 0L, 0L, null, null));
  }

  public static void instant(String trackName, String category, String name) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    if (trackName == null) s.noteThread(t);
    s.recordEvent(new Event(KIND_INSTANT, System.nanoTime(), t.threadId(), trackName,
        category, name != null ? name : "", 0L, 0.0, 0L, 0L, null, null));
  }

  public static void counter(String category, String name, long value) {
    Session s = active;
    if (s == null) return;
    s.recordEvent(new Event(KIND_COUNTER_INT, System.nanoTime(), Thread.currentThread().threadId(), null,
        category, name != null ? name : "counter", value, 0.0, 0L, 0L, null, null));
  }

  public static void counterDouble(String category, String name, double value) {
    Session s = active;
    if (s == null) return;
    s.recordEvent(new Event(KIND_COUNTER_DOUBLE, System.nanoTime(), Thread.currentThread().threadId(), null,
        category, name != null ? name : "counter", 0L, value, 0L, 0L, null, null));
  }

  public static void emitTrackEvent(
      int type,
      String trackName,
      String category,
      String name,
      long longVal,
      double doubleVal,
      boolean hasLong,
      boolean hasDouble,
      long flowId,
      long terminatingFlowId,
      List<Arg> args) {
    Session s = active;
    if (s == null) return;
    Thread t = Thread.currentThread();
    if (trackName == null) s.noteThread(t);
    int kind = switch (type) {
      case PerfettoWriter.TYPE_SLICE_BEGIN -> KIND_SLICE_BEGIN;
      case PerfettoWriter.TYPE_SLICE_END -> KIND_SLICE_END;
      case PerfettoWriter.TYPE_INSTANT -> KIND_INSTANT;
      case PerfettoWriter.TYPE_COUNTER -> hasDouble ? KIND_COUNTER_DOUBLE : KIND_COUNTER_INT;
      default -> KIND_INSTANT;
    };
    s.recordEvent(new Event(kind, System.nanoTime(), t.threadId(), trackName,
        category, name, longVal, doubleVal, flowId, terminatingFlowId, args, null));
  }

  private static String asyncTrackKey(String trackName, String name, int cookie) {
    if (trackName != null && !trackName.isEmpty()) {
      return trackName + " #" + cookie;
    }
    return (name != null && !name.isEmpty() ? name : "async") + " #" + cookie;
  }

  // --- Stack Sampler (runnable threads by default; stacks interned to bound heap) ---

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
          StackTraceElement[] st = e.getValue();
          if (st == null || st.length == 0) continue;
          StackKey key = new StackKey(st);
          StackTraceElement[] canon = interned.get(key);
          if (canon != null) {
            st = canon;
          } else if (interned.size() < MAX_INTERNED_STACKS) {
            interned.put(key, st);
          }
          s.noteThread(th);
          s.recordSample(new Event(KIND_SAMPLE, now, th.threadId(), null, null, null,
              0L, 0.0, 0L, 0L, null, st));
        }
        try {
          Thread.sleep(intervalMs);
        } catch (InterruptedException ex) {
          return;
        }
      }
    }, "apksim-trace-sampler");
    t.setDaemon(true);
    s.samplerThread = t;
    t.start();
  }

  private static void stopSampler(Session s) {
    Thread t = s.samplerThread;
    if (t != null) {
      s.stopped = true;
      t.interrupt();
      try {
        t.join(500);
      } catch (InterruptedException ignored) {
        Thread.currentThread().interrupt();
      }
      s.samplerThread = null;
    }
  }

  // --- Serialization ---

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
    String pkg = System.getProperty("apksim.package");
    if (pkg == null || pkg.isEmpty()) pkg = "apksim";
    new PerfettoWriter(os, pid, pkg).writeAll(list, threads);
  }
}
