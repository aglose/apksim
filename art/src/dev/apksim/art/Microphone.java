package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/**
 * Simulated microphone (`--mic off|synthetic|FILE.wav`) and AudioRecord PCM capture.
 * The host's microphone is never opened.
 */
final class Microphone {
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

  private static final Input SILENCE = (frame, rate) -> 0;
  private static final Input SYNTHETIC = (frame, rate) -> synthetic(frame);

  private volatile Input input = SILENCE;
  private volatile String name = "off";

  private Microphone(Vm vm) {
    String mode = vm.framework.context.identity.mic().mode();
    if (mode.equals("synthetic")) {
      set(SYNTHETIC, "synthetic");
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

  private void set(Input in, String as) {
    input = in;
    name = as;
  }

  private String loadHostFile(String path) {
    Path p = Path.of(path).toAbsolutePath();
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
    if (trimmed.isEmpty()) return "mic: " + name;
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

  final class Capture {
    private final int rate, channels;
    private final boolean floats;
    private boolean running;
    private int recording;
    private long startedAt, stoppedAt, frames, heardFrom;
    private Input heard;

    Capture(int rate, int channels, int encoding) {
      this.rate = rate;
      this.channels = channels;
      this.floats = encoding == 4; // ENCODING_PCM_FLOAT
    }

    synchronized void start() {
      if (running) return;
      running = true;
      recording++;
      startedAt = System.nanoTime();
      frames = heardFrom = 0;
      heard = null;
    }

    synchronized void stop() {
      if (!running) return;
      running = false;
      stoppedAt = System.nanoTime();
      notifyAll();
    }

    synchronized long frames() {
      return frames;
    }

    synchronized int read(ByteBuffer out, int bytes, boolean blocking) {
      int frameBytes = channels * (floats ? 4 : 2);
      int n = await(bytes / frameBytes, blocking);
      Input now = input;
      if (now != heard) {
        heard = now;
        heardFrom = frames;
      }
      for (int i = 0, at = 0; i < n; i++, frames++) {
        short s = now.at(frames - heardFrom, rate);
        for (int c = 0; c < channels; c++, at += floats ? 4 : 2) {
          if (floats) out.putFloat(at, s / 32768f);
          else out.putShort(at, s);
        }
      }
      return n * frameBytes;
    }

    private long ready() {
      if (startedAt == 0) return 0;
      long nanos = (running ? System.nanoTime() : stoppedAt) - startedAt;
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
