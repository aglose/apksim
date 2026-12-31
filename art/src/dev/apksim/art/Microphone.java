package dev.apksim.art;

import dev.apksim.MicFeed;
import dev.apksim.video.MacCodecs;
import java.io.IOException;
import java.io.InputStream;
import java.io.PrintWriter;
import java.io.Reader;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Simulated microphone (`--mic off|synthetic|live|FILE.wav`) and AudioRecord PCM capture. A program's own sound comes
 * over `micwatch` ({@link MicFeed}); `live` is silence until then.
 * The host's microphone is never opened.
 */
final class Microphone implements AutoCloseable {
  static final String FEATURE = "android.hardware.microphone";
  private static final long MAX_BYTES = 256L << 20;
  private static final int SETUP_INVALID_FORMAT = -18, SETUP_NATIVE_INIT_FAILED = -20;

  record Options(String mode) {
    Options {
      if (mode == null || mode.isEmpty()) mode = "off";
    }

    void appendTo(List<String> args) {
      if (!mode.equals("off")) {
        args.add("--mic");
        args.add(mode);
      }
    }
  }

  private interface Input {
    short at(long frame, int rate);
  }

  /** An input, and when it was put in front of the microphone. Leads to the [next] one, for a recorder that is still behind. */
  private static final class Source {
    final Input input;
    final long since;
    volatile Source next;

    Source(Input input, long since) {
      this.input = input;
      this.since = since;
    }

    /** This one and those after it until now, apart from what comes later: a stopped recorder would keep every WAV file to come. */
    Source untilNow() {
      Source first = new Source(input, since), last = first;
      for (Source s = next; s != null; s = s.next) last = last.next = new Source(s.input, s.since);
      return first;
    }
  }

  private static final Input SILENCE = (frame, rate) -> 0;
  private static final Input SYNTHETIC = (frame, rate) -> synthetic(frame);

  private volatile Source source = new Source(SILENCE, System.nanoTime());
  private volatile String name = "off";
  private final MicFeed feed = new MicFeed();
  private final CopyOnWriteArrayList<Socket> programs = new CopyOnWriteArrayList<>();  // on `micwatch`
  private volatile boolean closed;

  private Microphone(Vm vm) {
    String mode = vm.framework.context.identity.mic().mode();
    if (mode.equals("synthetic")) {
      set(SYNTHETIC, "synthetic");
    } else if (mode.equals("live")) {
      set(SILENCE, "live");
    } else if (!mode.equals("off")) {
      String error = loadHostFile(mode);
      if (error != null) {
        System.err.println("[apksim] mic: " + error.substring("error: ".length()) + "; it hears silence");
        set(SILENCE, "off");
      }
    }
  }

  static Microphone of(Vm vm) {
    return vm.state(Microphone.class, Microphone::new);
  }

  /** `micwatch`: the connection feeds the microphone until it ends, or the app does. */
  void serve(Socket socket, Reader in, PrintWriter out) {
    programs.add(socket);
    try {
      if (closed) out.println("error: micwatch: the app is restarting");
      else feed.serve(() -> Control.read(in), out);
    } finally {
      programs.remove(socket);
    }
  }

  @Override public void close() {
    closed = true;
    for (Socket program : programs) {
      try { program.close(); } catch (IOException ignored) {}
    }
  }

  private final java.util.Set<Recording> recordings = java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());

  private synchronized void set(Input in, String as) {
    for (Recording r : recordings) r.turn(in);
    Source next = new Source(in, System.nanoTime());
    source.next = next;
    source = next;
    name = as;
  }

  private String loadHostFile(String path) {
    Path p = Standby.path(path);
    try {
      if (!Files.isRegularFile(p) || !Files.isReadable(p))
        return "error: " + p + " is missing, or the sandbox cannot read it";
      if (Files.size(p) > MAX_BYTES) return "error: " + p + " is larger than 256 MB";
      try (InputStream in = Files.newInputStream(p)) {
        return file(p.toString(), in);
      }
    } catch (IOException e) {
      return "error: " + p + ": " + e.getMessage();
    }
  }

  String file(String path, InputStream in) {
    try {
      byte[] bytes = in.readNBytes((int) Math.min(Integer.MAX_VALUE - 8, MAX_BYTES + 1));
      if (bytes.length > MAX_BYTES) return "error: " + path + " is larger than 256 MB";
      Wav wav = Wav.parse(bytes);
      set(wav, "file " + path + " (" + wav.samples.length + " frames at " + wav.rate + " Hz)");
      return null;
    } catch (IOException e) {
      return "error: " + path + ": " + e.getMessage();
    }
  }

  String command(String arg) {
    String trimmed = arg == null ? "" : arg.trim();
    if (trimmed.isEmpty()) return "mic: " + name + (feed.heard() ? ", but hears what a program sends (micwatch)" : "");
    if (trimmed.equals("synthetic")) {
      set(SYNTHETIC, "synthetic");
      return "mic: " + name;
    }
    if (trimmed.equals("off")) {
      set(SILENCE, "off");
      return "mic: " + name;
    }
    if (trimmed.equals("file")) return "error: usage: mic file PATH";
    if (trimmed.startsWith("file ")) {
      String path = trimmed.substring(5).trim();
      if (path.isEmpty()) return "error: usage: mic file PATH";
      String error = loadHostFile(path);
      return error != null ? error : "mic: " + name;
    }
    return "error: usage: mic [synthetic|file PATH|off]";
  }

  /**
   * Two triangle waves whose periods (32 and 53 frames) share no factor, matching AudioRecordProbeTest.
   */
  static short synthetic(long frame) {
    return (short) (triangle(frame, 32, 9000) + triangle(frame, 53, 5000));
  }

  private static int triangle(long frame, int period, int amplitude) {
    int half = period / 2, phase = (int) (frame % period);
    int up = phase <= half ? phase : period - phase;
    return up * 2 * amplitude / half - amplitude;
  }

  private record Wav(short[] samples, int rate) implements Input {
    static Wav parse(byte[] file) throws IOException {
      ByteBuffer b = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN);
      if (file.length < 12 || b.getInt(0) != 0x46464952 || b.getInt(8) != 0x45564157)
        throw new IOException("not a WAV file");
      int channels = 0, rate = 0;
      for (long at = 12; at + 8 <= file.length; ) {
        int id = b.getInt((int) at), start = (int) at + 8;
        long size = Integer.toUnsignedLong(b.getInt((int) at + 4));
        if (id == 0x20746d66 && size >= 16 && start + 16 <= file.length) { // "fmt "
          int format = b.getShort(start) & 0xffff, bits = b.getShort(start + 14);
          channels = b.getShort(start + 2) & 0xffff;
          rate = b.getInt(start + 4);
          if ((format != 1 && format != 0xfffe) || bits != 16) throw new IOException("not 16-bit PCM");
          if (channels < 1 || rate < 1) throw new IOException("a bad WAV header");
        } else if (id == 0x61746164) { // "data"
          if (channels == 0) throw new IOException("a WAV file without a format");
          short[] out = new short[(int) (Math.min(size, file.length - start) / (2L * channels))];
          for (int i = 0; i < out.length; i++) {
            int sum = 0;
            for (int c = 0; c < channels; c++) sum += b.getShort(start + (i * channels + c) * 2);
            out[i] = (short) (sum / channels);
          }
          return new Wav(out, rate);
        }
        at = start + size + (size & 1);
      }
      throw new IOException("a WAV file without sound");
    }

    @Override
    public short at(long frame, int to) {
      if (to == rate) return frame < samples.length ? samples[(int) frame] : 0;
      double at = frame * (double) rate / to;
      long i = (long) at;
      if (i >= samples.length) return 0;
      int a = samples[(int) i], z = i + 1 < samples.length ? samples[(int) i + 1] : 0;
      return (short) Math.round(a + (z - a) * (at - i));
    }
  }

  private record Turn(long at, Input to) {}

  /** Synthetic and WAV inputs are deterministic. Consume each interval up to a source change,
   * pause or stop, even if the guest main looper was blocked for the entire recording. */
  private final class Recording {
    final MacCodecs encoder;
    final int channels, rate;
    /** What it hears from [origin] on, then what it turns to at later frames: those that a program is behind with are captured later. */
    Input input = source.input;
    final java.util.ArrayDeque<Turn> turns = new java.util.ArrayDeque<>();
    long frames, origin;
    long began; // where the recording's time 0 lies, as if it had not paused
    boolean paused, drained, measured;
    int peak;

    Recording(int rate, int channels, int bitrate) {
      this.channels = channels;
      this.rate = rate;
      encoder = MacCodecs.open("audio/mp4a-latm", true, 0, 0, bitrate > 0 ? bitrate : 64000 * channels,
          0, 0, 0, 0, rate, channels, false, null, null, 0, false);
      encoder.poll(); // MediaRecorder has already supplied the AudioSpecificConfig to the muxer.
      began = System.nanoTime();
    }

    /** What was heard until now. */
    void catchUp() {
      if (!paused) capture((System.nanoTime() - began) / 1000, false);
    }

    /** The loudest sample since the last call; the first call only begins to measure, as Android's does. */
    int maxAmplitude() {
      catchUp();
      int loudest = measured ? peak : 0;
      measured = true;
      peak = 0;
      return loudest;
    }

    /** The microphone hears [to] from now on. */
    void turn(Input to) {
      long at = frames;
      if (!paused) {
        long us = (System.nanoTime() - began) / 1000;
        capture(us, false);
        at = Math.max(frames, us * rate / 1_000_000);
      }
      while (!turns.isEmpty() && turns.peekLast().at >= at) turns.removeLast(); // never heard, as when paused
      turns.add(new Turn(at, to));
    }

    private short hear(long frame) {
      while (!turns.isEmpty() && turns.peek().at <= frame) {
        origin = turns.peek().at;
        input = turns.poll().to;
      }
      return input.at(frame - origin, rate);
    }

    /** Up to [us] of the recording, as far as real time has come. Unless that is [all], what a program may still send is left for later. */
    void capture(long us, boolean all) {
      long now = System.nanoTime();
      record(Math.min(us, ((all ? now : feed.until(now)) - began) / 1000) * rate / 1_000_000, true);
      // Android's clock may have skipped ahead. No program spoke then.
      if (all) record(us * rate / 1_000_000, false);
    }

    private void record(long end, boolean real) {
      while (frames < end) {
        int count = (int) Math.min(1024, end - frames);
        ByteBuffer pcm = ByteBuffer.allocate(count * channels * 2).order(ByteOrder.LITTLE_ENDIAN);
        short[] sound = new short[count];
        for (int i = 0; i < count; i++) sound[i] = hear(frames + i);
        if (real) feed.over(sound, count, began, frames, rate);
        else if (feed.heard()) java.util.Arrays.fill(sound, (short) 0);
        for (short sample : sound) {
          peak = Math.max(peak, Math.min(Math.abs(sample), Short.MAX_VALUE));
          for (int c = 0; c < channels; c++) pcm.putShort(sample);
        }
        encoder.queue(pcm.array(), frames * 1_000_000 / rate, 0);
        frames += count;
      }
    }

    byte[] next(boolean end) {
      if (end && !drained) {
        encoder.queue(new byte[0], frames * 1_000_000 / rate, 4);
        drained = true;
      }
      MacCodecs.Packet packet = encoder.poll();
      return packet == null || packet.bytes().length == 0 ? null : packet.bytes();
    }
  }

  synchronized Object recorder(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    Recording r = (Recording) self.data;
    try {
      switch (key) {
        case "microphoneRefused()Z" -> {
          return !vm.framework.context.identity.mic().mode().equals("off")
              && vm.framework.context.permission("android.permission.RECORD_AUDIO") != 0 ? 1 : 0;
        }
        case "beginMic(III)Z" -> {
          if (!vm.framework.context.identity.audio().equals("off")
              && vm.framework.context.permission("android.permission.RECORD_AUDIO") == 0
              && (int) a[1] <= 48000 && MacCodecs.supported("audio/mp4a-latm", true)) {
            r = new Recording((int) a[1], (int) a[2], (int) a[3]);
            recordings.add(r);
            feed.recording(r, true);
            self.data = r;
            return 1;
          }
          return 0;
        }
        case "captureMic(JZ)V" -> {
          if (r != null) {
            if (r.paused) r.began = System.nanoTime() - (long) a[1] * 1000;
            else r.capture((long) a[1], (int) a[3] != 0);
            r.paused = (int) a[3] != 0;
          }
        }
        case "nextAac(Z)[B" -> { return r == null ? null : r.next((int) a[1] != 0); }
        case "maxAmplitude()I" -> { return r == null ? 0 : r.maxAmplitude(); }
        case "closeMic()V" -> {
          if (r != null) {
            recordings.remove(r);
            feed.recording(r, false);
            r.encoder.close();
            self.data = null;
          }
        }
        default -> throw new UnsupportedOperationException(key);
      }
    } catch (IllegalArgumentException | IllegalStateException error) { throw new Vm.Thrown(error); }
    return null;
  }

  final class Capture {
    private final int rate, channels;
    private final boolean floats;
    private boolean running;
    private int recording;
    private long startedAt, stoppedAt, frames, heardFrom;
    private Source heard;

    Capture(int rate, int channels, int encoding) {
      this.rate = rate;
      this.channels = channels;
      this.floats = encoding == 4; // ENCODING_PCM_FLOAT
    }

    synchronized void start() {
      if (running) return;
      running = true;
      feed.recording(this, true);
      recording++;
      startedAt = System.nanoTime();
      frames = heardFrom = 0;
      heard = source;
    }

    synchronized void stop() {
      if (!running) return;
      running = false;
      feed.recording(this, false);
      stoppedAt = System.nanoTime();
      heard = heard.untilNow();
      notifyAll();
    }

    synchronized long frames() {
      return frames;
    }

    synchronized int read(ByteBuffer out, int bytes, boolean blocking) {
      int frameBytes = channels * (floats ? 4 : 2);
      int n = await(bytes / frameBytes, blocking);
      short[] sound = new short[n];
      for (int i = 0; i < n; i++) {
        long f = frames + i;
        // Each switch from when it was made, which a read may be behind.
        for (Source next; (next = heard.next) != null && (next.since - startedAt) / 1000 * rate / 1_000_000 <= f; heardFrom = f) heard = next;
        sound[i] = heard.input.at(f - heardFrom, rate);
      }
      feed.over(sound, n, startedAt, frames, rate);
      frames += n;
      for (int i = 0, at = 0; i < n; i++) {
        short s = sound[i];
        for (int c = 0; c < channels; c++, at += floats ? 4 : 2) {
          if (floats) out.putFloat(at, s / 32768f);
          else out.putShort(at, s);
        }
      }
      return n * frameBytes;
    }

    private long ready() {
      if (startedAt == 0) return 0;
      // Once stopped it awaits no late piece.
      long nanos = (running ? feed.until(System.nanoTime()) : stoppedAt) - startedAt;
      return nanos / 1_000_000_000L * rate + nanos % 1_000_000_000L * rate / 1_000_000_000L - frames;
    }

    private int await(int want, boolean blocking) {
      int mine = recording;
      boolean interrupted = false;
      while (blocking && running && recording == mine && ready() < want) {
        try {
          wait(Math.max(1, (want - ready()) * 1000 / rate));
        } catch (InterruptedException e) {
          interrupted = true;
        }
      }
      if (interrupted) Thread.currentThread().interrupt();
      return recording != mine ? 0 : (int) Math.max(0, Math.min(want, ready()));
    }
  }

  static Object call(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    String name = key.substring(0, key.indexOf('('));
    switch (name) {
      case "nativeInit" -> {
        if (vm.framework.context.permission("android.permission.RECORD_AUDIO") != 0)
          return SETUP_NATIVE_INIT_FAILED;
        int rate = (int) a[1], channels = (int) a[2], encoding = (int) a[3];
        if (encoding != 2 && encoding != 4) return SETUP_INVALID_FORMAT;
        self.data = of(vm).new Capture(rate, channels, encoding);
        return 0;
      }
      case "nativeStart" -> {
        if (self.data instanceof Capture c) c.start();
        return null;
      }
      case "nativeStop" -> {
        if (self.data instanceof Capture c) c.stop();
        return null;
      }
      case "nativeRelease" -> {
        if (self.data instanceof Capture c) c.stop();
        self.data = null;
        return null;
      }
      case "nativeFrames" -> {
        return self.data instanceof Capture c ? c.frames() : 0L;
      }
      case "nativeReadBytes" -> {
        if (!(self.data instanceof Capture c)) return 0;
        byte[] out = (byte[]) a[1];
        int offset = (int) a[2], size = (int) a[3];
        boolean blocking = (int) a[4] != 0;
        return c.read(ByteBuffer.wrap(out, offset, size).slice().order(ByteOrder.LITTLE_ENDIAN), size, blocking);
      }
      case "nativeReadShorts" -> {
        if (!(self.data instanceof Capture c)) return 0;
        short[] out = (short[]) a[1];
        int offset = (int) a[2], size = (int) a[3];
        boolean blocking = (int) a[4] != 0;
        ByteBuffer b = ByteBuffer.allocate(size * 2).order(ByteOrder.LITTLE_ENDIAN);
        int n = c.read(b, size * 2, blocking) / 2;
        b.asShortBuffer().get(out, offset, n);
        return n;
      }
      case "nativeReadFloats" -> {
        if (!(self.data instanceof Capture c)) return 0;
        float[] out = (float[]) a[1];
        int offset = (int) a[2], size = (int) a[3];
        boolean blocking = (int) a[4] != 0;
        ByteBuffer b = ByteBuffer.allocate(size * 4).order(ByteOrder.LITTLE_ENDIAN);
        int n = c.read(b, size * 4, blocking) / 4;
        b.asFloatBuffer().get(out, offset, n);
        return n;
      }
      case "nativeReadBuffer" -> {
        if (!(self.data instanceof Capture c)) return 0;
        ByteBuffer orig = (ByteBuffer) a[1];
        int size = (int) a[2];
        boolean blocking = (int) a[3] != 0;
        if (!orig.isDirect()) return 0;
        ByteBuffer dup = orig.duplicate().order(ByteOrder.LITTLE_ENDIAN);
        dup.clear();
        return c.read(dup, Math.min(size, dup.capacity()), blocking);
      }
      default -> throw new UnsupportedOperationException("AudioRecord." + key);
    }
  }
}
