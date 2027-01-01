package dev.apksim;

import android.media.AudioFormat;
import dev.apksim.video.ShadowSimMediaRecorder;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * The simulated microphone (`--mic off|synthetic|live|FILE.wav`, -Dapksim.mic; issue 1013). With anything but {@code off} the
 * device declares android.hardware.microphone (SystemFeatures), AudioManager lists a built-in microphone (AudioDevices)
 * and AudioRecord ({@link ShadowSimAudioRecord}) and MediaRecorder hear the input at the pace of a real one: a pattern of whole numbers a
 * test can compute, a WAV file, or what a program sends ({@link MicFeed}; {@code live} is silence until then). Off (the
 * default) changes nothing. The `mic` command switches the input while the app runs. The host's microphone is never opened.
 */
public final class Microphone {
  private Microphone() {}

  static final String FEATURE = "android.hardware.microphone";
  private static final long MAX_BYTES = 256L << 20;

  /** What is in front of the microphone: one channel, asked for at the recorder's rate. */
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

  /** Apart, as every launch asks {@link #present} and most have no microphone. */
  private static final class Now {
    static final Input SILENCE = (frame, rate) -> 0;
    static final Input SYNTHETIC = (frame, rate) -> synthetic(frame);
    static volatile Source source = new Source(SILENCE, System.nanoTime());
    static volatile String name = "off";
    static final MicFeed FEED = new MicFeed();
  }

  private static final String NONE = "error: no microphone (launch with --mic synthetic, live or FILE.wav)";

  /** The launch's choice: whether the device has a microphone at all. */
  public static boolean present() {
    String v = System.getProperty("apksim.mic");
    return v != null && !v.isEmpty() && !v.equals("off");
  }

  /** Puts the launch's input in front of the microphone, also before each test of a run. */
  static void install() {
    if (!present()) return;
    ShadowSimMediaRecorder.appEnds(null);  // those that the last test left running
    String v = System.getProperty("apksim.mic");
    String error = null;
    if (v.equals("synthetic")) set(Now.SYNTHETIC, "synthetic");
    else if (v.equals("live")) set(Now.SILENCE, "live");
    else error = file(v);
    if (error == null) return;
    System.err.println("[apksim] mic: " + error.substring("error: ".length()) + "; it hears silence");
    set(Now.SILENCE, "off");
  }

  /** `mic [synthetic|file PATH|off]`: what the microphone hears, or (alone) its state. */
  static String command(String[] a) {
    if (!present()) return Answers.failed(NONE);
    switch (a.length > 1 ? a[1] : "") {
      case "" -> {
        return state();
      }
      case "synthetic" -> set(Now.SYNTHETIC, "synthetic");
      case "off" -> set(Now.SILENCE, "off");
      case "file" -> {
        if (a.length < 3) return Answers.failed("usage: mic file PATH");
        String error = file(String.join(" ", java.util.Arrays.copyOfRange(a, 2, a.length)));
        if (error != null) return error;
      }
      default -> {
        return Answers.failed("usage: mic [synthetic|file PATH|off]");
      }
    }
    return state();
  }

  private static String state() {
    return "mic: " + Now.name + (Now.FEED.heard() ? ", but hears what a program sends (micwatch)" : "");
  }

  /** `micwatch`: this connection feeds the microphone until it ends. False when the device has none. */
  static boolean serve(BufferedReader in, PrintWriter out) {
    if (!present()) {
      out.println(NONE);
      return false;
    }
    Now.FEED.serve(in::readLine, out);
    return true;
  }

  private static synchronized void set(Input in, String as) {
    Source next = new Source(in, System.nanoTime());
    Now.source.next = next;
    Now.source = next;
    Now.name = as;
  }

  private static String file(String path) {
    Path p = Storage.absolute(path);
    try {
      if (!Files.isRegularFile(p) || !Files.isReadable(p)) return Answers.failed("error: " + p + " is missing, or the sandbox cannot read it");
      if (Files.size(p) > MAX_BYTES) return Answers.failed("error: " + p + " is larger than 256 MB");
      Wav wav = Wav.parse(Files.readAllBytes(p));
      set(wav, "file " + p + " (" + wav.samples.length + " frames at " + wav.rate + " Hz)");
      return null;
    } catch (IOException e) {
      return Answers.failed("error: " + p + ": " + e.getMessage());
    }
  }

  /**
   * The pattern: two triangle waves whose periods (32 and 53 frames) share no factor, so it repeats only every 1696
   * frames and a shifted, inverted or resampled copy differs. Whole numbers, so the same on every host. The test app's
   * AudioRecordProbeTest computes it for itself.
   */
  static short synthetic(long frame) {
    return (short) (triangle(frame, 32, 9000) + triangle(frame, 53, 5000));
  }

  private static int triangle(long frame, int period, int amplitude) {
    int half = period / 2, phase = (int) (frame % period);
    int up = phase <= half ? phase : period - phase;
    return up * 2 * amplitude / half - amplitude;
  }

  /** A 16-bit PCM WAV file, its channels mixed into one. It is heard once; then there is silence. */
  private record Wav(short[] samples, int rate) implements Input {
    static Wav parse(byte[] file) throws IOException {
      ByteBuffer b = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN);
      if (file.length < 12 || b.getInt(0) != 0x46464952 || b.getInt(8) != 0x45564157) throw new IOException("not a WAV file");
      int channels = 0, rate = 0;
      for (long at = 12; at + 8 <= file.length; ) {
        int id = b.getInt((int) at), start = (int) at + 8;
        long size = Integer.toUnsignedLong(b.getInt((int) at + 4));
        if (id == 0x20746d66 && size >= 16 && start + 16 <= file.length) {  // "fmt "
          int format = b.getShort(start) & 0xffff, bits = b.getShort(start + 14);
          channels = b.getShort(start + 2) & 0xffff;
          rate = b.getInt(start + 4);
          if (format != 1 && format != 0xfffe || bits != 16) throw new IOException("not 16-bit PCM");
          if (channels < 1 || rate < 1) throw new IOException("a bad WAV header");
        } else if (id == 0x61746164) {  // "data"
          if (channels == 0) throw new IOException("a WAV file without a format");
          // A recorder that streams its output leaves a size that is too large.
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

  /**
   * One recorder's hearing. A frame is there once it would have been heard, counted from startRecording() in real
   * time, and none is lost: an app that reads late gets everything, where a device's buffer would have run over. Each
   * startRecording() hears the input from its beginning, and a recording during which the input is switched hears
   * the new one's beginning from then on, also when it is read later. What a
   * program sends has no beginning: it is heard as it comes, over the input, which goes on under it.
   */
  public static final class Capture {
    private final int rate;
    private final int channels;
    private final boolean floats;
    private boolean running;
    private int recording;  // which startRecording() this is: a read is of the one it began in
    private long startedAt;
    private long stoppedAt;
    private long frames;  // read since startRecording()
    private Source heard;
    private long heardFrom;  // the frame at which [heard] began

    public Capture(int rate, int channels, int encoding) {
      this.rate = rate;
      this.channels = channels;
      floats = encoding == AudioFormat.ENCODING_PCM_FLOAT;
    }

    /** The frame that is heard now, counted from start(). */
    public synchronized long now() {
      long nanos = System.nanoTime() - startedAt;
      return nanos / 1_000_000_000L * rate + nanos % 1_000_000_000L * rate / 1_000_000_000L;
    }

    public synchronized void start() {
      if (running) return;
      running = true;
      Now.FEED.recording(this, true);
      recording++;
      startedAt = System.nanoTime();
      frames = heardFrom = 0;
      heard = Now.source;
    }

    /** Ends a blocked read too, with what there was. */
    public synchronized void stop() {
      if (!running) return;
      running = false;
      Now.FEED.recording(this, false);
      stoppedAt = System.nanoTime();
      heard = heard.untilNow();
      notifyAll();
    }

    /** Fills [out] from its first byte with whole frames: how many bytes it got. */
    public synchronized int read(ByteBuffer out, int bytes, boolean blocking) {
      int frameBytes = channels * (floats ? 4 : 2);
      int n = await(bytes / frameBytes, blocking);
      short[] sound = new short[n];
      for (int i = 0; i < n; i++) {
        long f = frames + i;
        // Each switch from when it was made, which a read may be behind.
        for (Source next; (next = heard.next) != null && (next.since - startedAt) / 1000 * rate / 1_000_000 <= f; heardFrom = f) heard = next;
        sound[i] = heard.input.at(f - heardFrom, rate);
      }
      Now.FEED.over(sound, n, startedAt, frames, rate);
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
      long nanos = (running ? Now.FEED.until(System.nanoTime()) : stoppedAt) - startedAt;
      return nanos / 1_000_000_000L * rate + nanos % 1_000_000_000L * rate / 1_000_000_000L - frames;
    }

    /** How many of [want] frames there are, once all are when [blocking]. None when another recording began meanwhile. */
    private int await(int want, boolean blocking) {
      int mine = recording;
      boolean interrupted = false;
      while (blocking && running && recording == mine && ready() < want) {
        try {
          wait(Math.max(1, (want - ready()) * 1000 / rate));
        } catch (InterruptedException e) {
          interrupted = true;  // a device's read does not end for it
        }
      }
      if (interrupted) Thread.currentThread().interrupt();
      return recording != mine ? 0 : (int) Math.max(0, Math.min(want, ready()));
    }
  }
}
