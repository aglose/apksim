package dev.apksim;

import dev.apksim.video.VideoEncoder;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * The screen as a stream of frames, for `apksim serve` (a control connection that sent `stream`): JPEG, or H.264 when
 * asked for and an encoder exists here ({@link Engine#open}). The raster thread hands over each presented frame (BGRA,
 * as Skia lays it out here); one encoder thread encodes the latest one, skipping frames that match the last one
 * encoded, and each subscriber's own thread writes what it has not sent yet. A JPEG subscriber gets the newest frame,
 * so a slow reader gets fewer frames, never older ones. An H.264 subscriber gets every frame from its first keyframe on
 * (each depends on the one before); one that falls behind drops to the next keyframe, which it then asks for. It may
 * also ask for one itself (a `key` line: its viewer's decoder lost its place). Nothing is copied or encoded while no
 * one subscribes, and the last one to go takes the buffers and the encoder thread with it.
 *
 * <p>For a subscriber that asked with `bars` (apksim serve and beam), the system bars are laid over each frame as it is
 * encoded ({@link StreamBars}); one capture feeds every subscriber, so the others of that instance see them too.
 *
 * <p>Wire format, per frame: int32 length of what follows, then int32 width, int32 height, int64 the present time in
 * epoch microseconds, int32 encode time in microseconds, and the JPEG; for H.264, a byte (1 for a keyframe, else 0)
 * and the access unit in Annex B, or, only for a subscriber that asked with `still`, 2 and a PNG of the settled screen
 * ({@link Stills}). Big-endian. A `viewport W H` line (the size the tab shows the stream at) makes the
 * frames smaller than the device's (see {@link #setViewport}); the header's width and height are then the frame's own
 * in their lower 16 bits and the device's in their upper 16 ({@link #sized}).
 */
public final class FrameStream {
  /** What the stream needs of the engine it runs in: both engines use this class, and this has no Android type. */
  public interface Engine {
    /** Whether `stream ... CODEC` (h264 or vp9) gets that codec here: an encoder that opened and encoded a test frame. */
    boolean works(String codec);

    /** An encoder of BGRA frames, or null where there is none for this size. */
    VideoEncoder open(String codec, int w, int h, int kbps);

    /** Encodes w x h BGRA pixels. The encoder thread's own: it keeps what it can use again until {@link Pictures#close}. */
    Pictures pictures();

    /** A lossless PNG of opaque w x h BGRA pixels. */
    void png(byte[] bgra, int w, int h, java.io.OutputStream out) throws IOException;

    /** Whether the screen is round: what is outside its circle is black. */
    boolean round();

    /** Draws a frame at once, from any thread, so that a still screen is sent too. */
    void redraw();

    /** A stream began, or the last one ended (closing the window then hides it). Called with the stream's lock held. */
    void streaming(boolean now);

    /** The first stream with bars began: they are drawn again even if nothing changed. */
    void barsWanted();

    /** The calling thread gives way to the others, where the machine can do that for one thread. */
    default void lowerPriority() {}
  }

  /** JPEG frames, one after another. */
  public interface Pictures extends AutoCloseable {
    void jpeg(byte[] bgra, int w, int h, int quality, java.io.OutputStream out) throws IOException;

    @Override
    void close();
  }

  /** The system bars for a width x height display: the strip along its top and the one along its bottom, premultiplied
   * BGRA (null: that bar is not drawn). */
  public record Overlay(int width, int height, byte[] top, byte[] bottom) {}

  /** Set by the engine before anything asks for a stream. */
  public static volatile Engine engine;


  private static final CopyOnWriteArrayList<Subscriber> SUBSCRIBERS = new CopyOnWriteArrayList<>();
  private static final Object LOCK = new Object();
  /** H.264 frames a subscriber may have waiting before it drops them and waits for a keyframe. */
  private static final int MAX_QUEUED = 30;
  /** After motion stops, the last frame is encoded again this often (up to {@link #REFINES} times), to sharpen it. */
  private static final long REFINE_MS = 120;
  private static final int REFINES = 2;
  private static byte[] latest;  // raw pixels of the newest frame, guarded by LOCK
  private static int latestW;
  private static int latestH;
  private static long latestMicros;
  private static boolean fresh;
  private static boolean keyWanted;  // guarded by LOCK
  /**
   * `pace MS` from the serve relay (a tab that decodes slower than the app draws): at most one new frame is encoded per
   * this many ns, the newest at that time, so the H.264 stream stays a valid chain at a lower rate instead of dropping to
   * keyframes. 0: every frame. Each H.264 subscriber has its own request; this is the slowest of them, worked out again
   * when one asks, joins or leaves (recomputePace), and 0 while a JPEG subscriber is attached (one capture feeds both
   * codecs, and a JPEG viewer needs no pacing). Guarded by LOCK.
   */
  private static long paceNanos;
  private static long lastNewNanos;  // when the last new frame (not a refinement or repeat) was encoded
  private static Thread encoder;

  private FrameStream() {}

  public static boolean active() {
    return !SUBSCRIBERS.isEmpty();
  }

  /** Whether a subscriber asked for the system bars in its frames: DeviceControls draws them, and their buttons act. */
  public static boolean drawsBars() {
    for (Subscriber s : SUBSCRIBERS) if (s.bars) return true;
    return false;
  }

  private static Overlay bars;  // guarded by LOCK
  private static boolean barsChanged;  // guarded by LOCK: the screen is to be sent again with them

  /** The bars changed (shown, hidden, their color, the clock): the current screen goes out again, even if still. */
  public static void setBars(Overlay o) {
    synchronized (LOCK) {
      if (SUBSCRIBERS.isEmpty()) return;  // the last one went while they were drawn
      bars = o;
      barsChanged = true;
      wake = true;
      LOCK.notifyAll();
    }
  }

  /** Whether `stream ... h264` gets H.264 here: an encoder that opened and encoded a test frame. */
  static boolean h264Available() {
    return engine.works("h264");
  }

  /** Whether `stream ... vp9` gets VP9 here (Linux libvpx). */
  static boolean vp9Available() {
    return engine.works("vp9");
  }

  /**
   * Picks the first supported video codec from a comma-separated list (e.g. {@code "vp9,h264"}), else {@code "jpeg"}.
   * Because FrameStream runs a single video encoder at a time, an already-active video subscriber pins the codec: a
   * second subscriber that accepts the active codec joins it, otherwise it falls back to {@code "jpeg"}.
   */
  public static String pickCodec(String requested) {
    if (requested == null || requested.isEmpty()) return "jpeg";
    String active = activeVideoCodec();
    if (active != null) {
      for (String part : requested.split(",")) {
        if (active.equals(part.trim())) return active;
      }
      return "jpeg";
    }
    for (String part : requested.split(",")) {
      String c = part.trim();
      if ("vp9".equals(c) && vp9Available()) return "vp9";
      if ("h264".equals(c) && h264Available()) return "h264";
    }
    return "jpeg";
  }

  /** Whether the home or lock screen stands for the app. Guarded by LOCK. */
  private static boolean hidden;

  /** The app went to the background, or came back: hidden, none of its own frames is sent. */
  public static void hidden(boolean now) {
    synchronized (LOCK) {
      hidden = now;
    }
  }

  /**
   * From the raster thread: the frame of the app just presented. One drawn while it is hidden is not for a stream: a
   * screenshot's, or one that was under way as it went.
   */
  public static void frame(ByteBuffer pixels, int w, int h) {
    publish(pixels, w, h, false);
  }

  /** The same, as ints of premultiplied ARGB. The caller may reuse them once this returns. */
  public static void frame(int[] argb, int w, int h) {
    publish(argb, w, h, false);
  }

  /** What is shown for a hidden app, as ints of premultiplied ARGB. */
  public static void placeholder(int[] argb, int w, int h) {
    publish(argb, w, h, true);
  }

  /** What is shown for a hidden app: the home or lock screen. */
  public static void placeholder(ByteBuffer pixels, int w, int h) {
    publish(pixels, w, h, true);
  }

  private static void publish(ByteBuffer pixels, int w, int h, boolean placeholder) {
    if (pixels.remaining() != w * h * 4) return;
    publish(w, h, placeholder, to -> pixels.duplicate().get(to));
  }

  private static void publish(int[] argb, int w, int h, boolean placeholder) {
    if (argb.length < w * h) return;
    publish(w, h, placeholder, to -> ByteBuffer.wrap(to).order(java.nio.ByteOrder.LITTLE_ENDIAN).asIntBuffer().put(argb, 0, w * h));
  }

  private static void publish(int w, int h, boolean placeholder, java.util.function.Consumer<byte[]> copy) {
    if (SUBSCRIBERS.isEmpty()) return;
    long micros = epochMicros();
    synchronized (LOCK) {
      if (hidden != placeholder) return;
      if (SUBSCRIBERS.isEmpty()) return;  // the last one went meanwhile: nothing is kept for the next
      if (latest == null || latest.length != w * h * 4) latest = new byte[w * h * 4];
      copy.accept(latest);
      if (engine.round()) roundMask(latest, w, h);
      latestW = w;
      latestH = h;
      latestMicros = micros;
      fresh = true;
      LOCK.notifyAll();
    }
  }

  /** A watch's screen is round: everything outside the inscribed circle is black (alpha 0), for the client to show as a circle. */
  static void roundMask(byte[] bgra, int w, int h) {
    double r = Math.min(w, h) / 2.0, cx = w / 2.0, cy = h / 2.0;
    for (int y = 0; y < h; y++) {
      double dy = y + 0.5 - cy;
      double half = r * r - dy * dy;
      int x0 = half <= 0 ? w : (int) Math.ceil(cx - Math.sqrt(half) - 0.5);
      int x1 = half <= 0 ? w : (int) Math.floor(cx + Math.sqrt(half) - 0.5);
      int row = y * w * 4;
      if (x0 > w) x0 = w;
      if (x0 > 0) java.util.Arrays.fill(bgra, row, row + Math.min(x0, w) * 4, (byte) 0);
      if (x1 < w - 1) java.util.Arrays.fill(bgra, row + Math.max(x1 + 1, 0) * 4, row + w * 4, (byte) 0);
    }
  }

  private static void setPace(Subscriber s, String ms) {
    try {
      long v = Math.max(0, Math.min(1000, Long.parseLong(ms.trim())));
      synchronized (LOCK) {
        s.paceNanos = v * 1_000_000;
        recomputePace();
        LOCK.notifyAll();
      }
    } catch (NumberFormatException e) {
      // ignored
    }
  }

  /**
   * `bitrate KBPS` from the serve relay: updates the H.264 target bit rate in place on the next frame (no keyframe).
   * 0 resets this subscriber's request to its initial bit rate.
   */
  private static void setBitrate(Subscriber s, String arg) {
    try {
      int v = Integer.parseInt(arg.trim());
      int clamped = v <= 0 ? s.initialKbps : Math.max(100, Math.min(100_000, v));
      synchronized (LOCK) {
        s.bitrateKbps = clamped;
        recomputeBitrate();
      }
    } catch (NumberFormatException e) {
      // ignored
    }
  }

  /**
   * `viewport W H` from the serve relay (issue 499): the size, in device pixels, at which the tab shows the stream.
   * Frames are scaled down by a whole factor before encoding when it is about half the device's size or less (see
   * {@link #target}); `viewport 0 0` or a larger size goes back to full resolution. Frames carry their own size in the
   * header and the device's beside it ({@link #sized}), and the device's pixels stay the touch coordinates.
   */
  private static void setViewport(Subscriber s, String args) {
    try {
      String[] v = args.trim().split(" +");
      if (v.length != 2) return;
      int w = Math.max(0, Math.min(16384, Integer.parseInt(v[0])));
      int h = Math.max(0, Math.min(16384, Integer.parseInt(v[1])));
      synchronized (LOCK) {
        if (s.viewW == w && s.viewH == h) return;
        s.viewW = w;
        s.viewH = h;
        s.needsFrame = true;  // a new size needs a frame (H.264: a keyframe, as the encoder is reopened)
        wake = true;
        LOCK.notifyAll();
      }
    } catch (NumberFormatException e) {
      // ignored
    }
  }

  /**
   * Called with LOCK held: how to encode a w x h frame, as {width, height, k}: k 1 for as it is, else the frame divided
   * by k (see {@link #scaleBgra}). k is the largest whole factor that still shows the frame at no less than the largest
   * viewport asked for (5% slack: a display shown at 0.505 of its size is k = 2), so a frame is scaled only when shown at
   * about half size or less, and never up; between half and full size it stays full (a fractional resample costs the
   * encoder about what it saves). Any subscriber without a viewport gets full size.
   */
  private static int[] target(int w, int h) {
    int vw = 0, vh = 0;
    for (Subscriber s : SUBSCRIBERS) {
      if (s.viewW <= 0 || s.viewH <= 0) return new int[] {w, h, 1};  // one wants everything
      vw = Math.max(vw, s.viewW);
      vh = Math.max(vh, s.viewH);
    }
    if (vw <= 0) return new int[] {w, h, 1};
    double f = Math.min((double) vw / w, (double) vh / h);
    int k = (int) Math.min(16, Math.floor(1.05 / f));
    if (k < 2 || w / k < 2 || h / k < 2) return new int[] {w, h, 1};
    return new int[] {w / k & ~1, h / k & ~1, k};
  }

  private static final java.lang.invoke.VarHandle PIXEL =
      java.lang.invoke.MethodHandles.byteArrayViewVarHandle(int[].class, java.nio.ByteOrder.LITTLE_ENDIAN);

  /**
   * Downscale of BGRA pixels by a whole factor k (2-16): each output pixel is the mean of a k x k block, its four
   * channels summed two to an int (16 bits a lane: k * k * 255 fits). The output is tw x th; source pixels past tw * k
   * or th * k (at most k + 1 of them, as the size is made even) are left out. ~0.8 ms for a phone's frame at k = 2,
   * close to a plain read of it; a resample to any size, a sum per output column, took 3-4 ms, about what encoding the
   * smaller frame saves. Encoder thread only.
   */
  static void scaleBgra(byte[] src, int w, int h, byte[] dst, int tw, int th, int k) {
    int stride = w * 4, half = k * k / 2, add = half | half << 16;
    int shift = Integer.numberOfTrailingZeros(k * k);
    boolean pow2 = Integer.bitCount(k) == 1;
    for (int y = 0; y < th; y++) {
      int row = y * k * stride, o = y * tw * 4;
      if (k == 2) {
        for (int x = 0, r0 = row, r1 = row + stride; x < tw; x++, r0 += 8, r1 += 8, o += 4) {
          int p0 = (int) PIXEL.get(src, r0), p1 = (int) PIXEL.get(src, r0 + 4);
          int p2 = (int) PIXEL.get(src, r1), p3 = (int) PIXEL.get(src, r1 + 4);
          int lo = (p0 & 0x00FF00FF) + (p1 & 0x00FF00FF) + (p2 & 0x00FF00FF) + (p3 & 0x00FF00FF) + 0x00020002;
          int hi = (p0 >>> 8 & 0x00FF00FF) + (p1 >>> 8 & 0x00FF00FF) + (p2 >>> 8 & 0x00FF00FF) + (p3 >>> 8 & 0x00FF00FF)
              + 0x00020002;
          PIXEL.set(dst, o, (lo >>> 2 & 0x00FF00FF) | (hi << 6 & 0xFF00FF00));
        }
        continue;
      }
      for (int x = 0; x < tw; x++, o += 4) {
        int lo = add, hi = add;
        for (int yy = 0, r = row + x * k * 4; yy < k; yy++, r += stride) {
          for (int xx = 0, i = r; xx < k; xx++, i += 4) {
            int p = (int) PIXEL.get(src, i);
            lo += p & 0x00FF00FF;
            hi += p >>> 8 & 0x00FF00FF;
          }
        }
        int n = k * k;
        int b = pow2 ? (lo & 0xFFFF) >>> shift : (lo & 0xFFFF) / n, r = pow2 ? lo >>> 16 >>> shift : (lo >>> 16) / n;
        int g = pow2 ? (hi & 0xFFFF) >>> shift : (hi & 0xFFFF) / n, al = pow2 ? hi >>> 16 >>> shift : (hi >>> 16) / n;
        PIXEL.set(dst, o, b | g << 8 | r << 16 | al << 24);
      }
    }
  }

  /** Called with LOCK held. */
  private static void recomputePace() {
    long pace = 0;
    for (Subscriber s : SUBSCRIBERS) {
      if (!s.video()) {
        pace = 0;
        break;
      }
      pace = Math.max(pace, s.paceNanos);
    }
    paceNanos = pace;
  }

  /** Called with LOCK held: the lowest video bitrate across current subscribers. */
  private static void recomputeBitrate() {
    int min = 0;
    for (Subscriber s : SUBSCRIBERS) {
      if (s.video() && s.bitrateKbps > 0) min = min == 0 ? s.bitrateKbps : Math.min(min, s.bitrateKbps);
    }
    if (min > 0) kbps = min;
  }

  private static long epochMicros() {
    java.time.Instant now = java.time.Instant.now();
    return now.getEpochSecond() * 1_000_000L + now.getNano() / 1000;
  }

  /** A keyframe next, for every H.264 subscriber (one sent even if the screen is still). */
  private static void wantKey() {
    synchronized (LOCK) {
      keyWanted = true;
      LOCK.notifyAll();
    }
  }

  /**
   * `stream [QUALITY] [CODEC [KBPS] [still]] [bars]`: this connection becomes a stream of frames until it closes: JPEG,
   * or the first supported video codec from CODEC (e.g. `h264`, `vp9`, `vp9,h264`); the answer names the chosen codec
   * when one was asked. With `bars`, the system bars are drawn into the frames. With `still` (video only), a settled
   * screen is sent once more as a lossless PNG.
   */
  public static void serve(String[] args, java.io.InputStream in, OutputStream out, java.io.PrintWriter answers)
      throws InterruptedException {
    boolean bars = args.length > 1 && args[args.length - 1].equals("bars");
    if (bars) args = Arrays.copyOf(args, args.length - 1);
    boolean still = args.length > 4 && args[args.length - 1].equals("still");
    if (still) args = Arrays.copyOf(args, args.length - 1);
    String asked = args.length > 2 ? args[2] : null;
    String chosen = asked == null ? "jpeg" : pickCodec(asked);
    int quality = args.length > 1 ? Integer.parseInt(args[1]) : 80;
    int kbps = args.length > 3 ? Integer.parseInt(args[3]) : 4000;
    answers.println(asked != null ? "ok stream " + chosen : "ok stream");
    serve(in, out, quality, chosen, kbps, bars, still);
  }

  /**
   * Streams frames to this connection until it closes. Runs on the connection's own thread; asks the Host to draw a
   * frame at once (`redraw`), so a still screen is sent too. With h264 (only when {@link #h264Available}), the stream
   * is H.264 at about kbps kilobits a second. With bars, the system bars are drawn into the frames.
   */
  private static void serve(java.io.InputStream in, OutputStream out, int quality, String codec, int kbps, boolean bars,
      boolean still) throws InterruptedException {
    boolean video = !"jpeg".equals(codec);
    int initKbps = video ? Math.max(100, Math.min(100_000, kbps)) : 0;
    Subscriber s = new Subscriber(new DataOutputStream(new java.io.BufferedOutputStream(out, 1 << 16)), codec, bars,
        video && still, initKbps);
    // The reader sends nothing more but `key` lines (video: a keyframe, please): its end of the stream is how a still
    // screen learns it went away.
    Thread eof = new Thread(() -> {
      try {
        StringBuilder line = new StringBuilder();
        for (int c; (c = in.read()) >= 0; ) {
          if (c != '\n') {
            if (line.length() < 64) line.append((char) c);
            continue;
          }
          String cmd = line.toString().trim();
          if (video && cmd.equals("key")) s.askKey();
          else if (video && cmd.startsWith("pace ")) setPace(s, cmd.substring(5));
          else if (video && cmd.startsWith("bitrate ")) setBitrate(s, cmd.substring(8));
          else if (cmd.startsWith("viewport ")) setViewport(s, cmd.substring(9));
          line.setLength(0);
        }
      } catch (IOException e) {
        // closed
      }
      s.close();
    }, "apksim-frame-stream-eof");
    eof.setDaemon(true);
    eof.start();
    synchronized (LOCK) {
      FrameStream.quality = Math.max(10, Math.min(100, quality));
      // A first stream with bars: they are drawn afresh at the next tick (the overlay kept may be an old one's).
      if (bars && !drawsBars()) engine.barsWanted();
      s.era = era;
      SUBSCRIBERS.add(s);
      startEncoder();
      recomputePace();
      recomputeBitrate();
      engine.streaming(true);
      // The new subscriber needs the current screen even if it does not change (s.needsFrame): the last frame is
      // encoded again for it, and the redraw below covers a first subscriber, before any frame was kept.
      wake = true;
      LOCK.notifyAll();
    }
    engine.redraw();
    try {
      s.run();
    } finally {
      synchronized (LOCK) {
        int[] before = lastW > 0 ? target(lastW, lastH) : null;
        boolean hadBars = drawsBars();
        SUBSCRIBERS.remove(s);
        // One that asked for the most (or for everything) went: the rest get the screen again at their own size. The
        // last that asked for bars went: the rest get it again without them.
        if (before != null && !Arrays.equals(before, target(lastW, lastH)) || hadBars && !drawsBars()) {
          for (Subscriber o : SUBSCRIBERS) o.needsFrame = true;
        }
        // The screen may be another by the time the next one comes: it starts from its own redraw.
        if (SUBSCRIBERS.isEmpty()) forget();
        recomputePace();  // its pace goes with it
        recomputeBitrate();
        if (s.still && !wantsStill()) Stills.release();
        engine.streaming(!SUBSCRIBERS.isEmpty());
        wake = true;  // the encoder lets go of an H.264 encoder no one needs any more, or ends
        LOCK.notifyAll();
      }
    }
  }

  private static boolean wake;  // guarded by LOCK: a subscriber came or went
  /** H.264 encodes that failed in a row; past {@link #MAX_FAILURES} the H.264 subscribers are ended. */
  private static int failures;
  private static final int MAX_FAILURES = 5;
  private static final long RETRY_MS = 200;
  /** A frame the video encoder skipped (its bit rate was used up) is encoded again after this, if no newer one comes. */
  private static final long SKIPPED_MS = 50;
  /** With nothing but skipped frames for this long, a new encoder starts at a keyframe: the picture must not stay old. */
  private static final long MAX_SKIPPED_MS = 1000;
  /** Refinements skipped since the last new frame, before the picture is left as sharp as it is (3 s of them). */
  private static final int MAX_SKIPPED_REFINES = 25;

  private static int quality = 80;
  private static int kbps = 4000;
  private static byte[] lastEncoded;  // raw pixels of the last frame encoded, guarded by LOCK
  private static int lastW;
  private static int lastH;

  /** Counts the times the last subscriber went: a frame taken before one is not for those who come after it. */
  private static int era;  // guarded by LOCK

  /** Called with LOCK held: no frame is kept (a phone's is 6 MB, twice). */
  private static void forget() {
    era++;
    latest = lastEncoded = null;
    lastW = lastH = 0;
    fresh = false;
    bars = null;
  }

  /** Called with LOCK held. */
  private static void startEncoder() {
    if (encoder != null) return;
    encoder = new Thread(FrameStream::encodeLoop, "apksim-frame-stream");
    encoder.setDaemon(true);
    encoder.start();
  }

  private static void encodeLoop() {
    Pictures pictures = null;
    ByteArrayOutputStream jpeg = new ByteArrayOutputStream(1 << 20);
    VideoEncoder video = null;
    String videoCodec = null;
    int videoKbps = 0;
    byte[] raw = null;
    byte[] scaled = null;  // raw divided by a whole factor, for a viewport of half the display or less
    byte[] underTop = null;  // the app's pixels under the bars while they are laid over raw (reused: no garbage a frame)
    byte[] underBottom = null;
    int refines = REFINES;  // H.264 re-encodes of a still screen done since the last new frame
    // When the next refinement and the next retry are due (System.nanoTime): set by the encode that calls for them,
    // and kept across frames that bring nothing new, so redraws of an unchanged screen do not put them off.
    long refineAt = 0;
    long retryAt = 0;
    // The tabs still show the frame before the last one encoded, as the encoder skipped it (not a refinement).
    boolean skipped = false;
    boolean owedKey = false;  // and a keyframe was asked for with it
    long skippedSince = 0;
    int skippedRefines = 0;
    while (true) {
      int w;
      int h;
      long micros;
      int q;
      int rate;
      boolean key;
      boolean refine = false;
      boolean retry = false;
      boolean again = false;  // the last frame, which the encoder skipped
      boolean repeat;
      boolean needy;
      int taken;
      boolean redraw;  // the bars changed
      Overlay over;
      int ew;
      int eh;
      int ek;
      synchronized (LOCK) {
        while (true) {
          if (SUBSCRIBERS.isEmpty()) {
            // The thread ends, and its buffers with it: the next subscriber starts another.
            forget();
            keyWanted = wake = barsChanged = false;
            failures = 0;
            if (video != null) video.close();
            if (pictures != null) pictures.close();
            encoder = null;
            return;
          }
          // A frame presented again with the same pixels counts as none (unless someone still needs a frame): it
          // must not hold off a refinement or retry that is due.
          if (fresh && !keyWanted && !wake && latest != null && lastEncoded != null && latestW == lastW
              && latestH == lastH && !anyNeedsFrame() && Arrays.equals(lastEncoded, latest)) {
            fresh = false;
          }
          long nowNs = System.nanoTime();
          long paceDue = fresh && !keyWanted && !wake && paceNanos > 0 ? lastNewNanos + paceNanos : 0;
          boolean paced = paceDue > nowNs;
          if ((fresh || keyWanted || wake) && !paced) break;
          // No H.264 subscriber left: its encoder (native buffers, a VideoToolbox session) goes now, not at the
          // next frame, which a still screen may never present.
          if (!hasCodec(true)) {
            skipped = owedKey = false;
            if (video != null) {
              video.close();
              video = null;
              videoCodec = null;
            }
          }
          try {
            // H.264 only: after a failed encode, the last frame again as a keyframe, a few times at most.
            boolean canRetry = failures > 0 && lastEncoded != null && hasCodec(true);
            // H.264 only: once frames stop, the last one encoded again, for the detail the bit rate left out.
            // Not before a newer frame that `pace` holds back: that one replaces it.
            boolean canAgain = skipped && !paced && !canRetry && lastEncoded != null && hasCodec(true);
            boolean canRefine = !canAgain && !fresh && video != null && refines < REFINES && lastEncoded != null && hasCodec(true);
            long now = System.nanoTime();
            if (canRetry && now >= retryAt) {
              retry = true;
              break;
            }
            if (canAgain && now >= retryAt) {
              again = true;
              break;
            }
            if (!canRetry && canRefine && now >= refineAt) {
              refine = true;
              break;
            }
            long until = canRetry || canAgain ? retryAt : canRefine ? refineAt : 0;
            if (paced && (until == 0 || paceDue < until)) until = paceDue;
            LOCK.wait(until == 0 ? 0 : Math.max(1, (until - now) / 1_000_000));
          } catch (InterruptedException e) {
            return;
          }
        }
        wake = false;
        needy = anyNeedsFrame();
        redraw = barsChanged;
        barsChanged = false;
        over = drawsBars() ? bars : null;
        key = keyWanted || retry || owedKey;
        taken = era;
        boolean source = fresh && latest != null;
        fresh = false;
        keyWanted = false;
        // The last frame encoded again: a refinement, a retry, or, on a still screen, a keyframe or a new subscriber's
        // first frame, or new bars.
        repeat = refine || (!source && (key || needy || redraw || again));
        if (!repeat) lastNewNanos = System.nanoTime();
        if (repeat) {
          if (lastEncoded == null) continue;
          if (raw == null || raw.length != lastEncoded.length) raw = new byte[lastEncoded.length];
          System.arraycopy(lastEncoded, 0, raw, 0, lastEncoded.length);
          w = lastW;
          h = lastH;
          micros = epochMicros();
        } else {
          // Presented again, unchanged (same size too: a rotated solid screen has the same bytes).
          // Kept for a subscriber that has had no frame yet.
          if (!key && !needy && !redraw && lastEncoded != null && latestW == lastW && latestH == lastH
              && Arrays.equals(lastEncoded, latest)) {
            continue;
          }
          if (latest == null) continue;
          if (raw == null || raw.length != latest.length) raw = new byte[latest.length];
          System.arraycopy(latest, 0, raw, 0, latest.length);
          w = latestW;
          h = latestH;
          micros = latestMicros;
        }
        int[] t = target(w, h);
        ew = t[0];
        eh = t[1];
        ek = t[2];
        q = quality;
        rate = kbps;
      }
      if (SUBSCRIBERS.isEmpty()) continue;
      // The bars go into raw for the encode and come out again after it: raw is kept to tell whether the app's next
      // frame differs. Not on a frame of another size than they were drawn for (a turn they have not caught up with).
      if (over != null && (over.width() != w || over.height() != h)) over = null;
      int topLen = over != null && over.top() != null ? over.top().length : 0;
      int bottomLen = over != null && over.bottom() != null ? over.bottom().length : 0;
      if (topLen > 0) {
        if (underTop == null || underTop.length != topLen) underTop = new byte[topLen];
        System.arraycopy(raw, 0, underTop, 0, topLen);
        blend(raw, 0, over.top());
      }
      if (bottomLen > 0) {
        if (underBottom == null || underBottom.length != bottomLen) underBottom = new byte[bottomLen];
        System.arraycopy(raw, raw.length - bottomLen, underBottom, 0, bottomLen);
        blend(raw, raw.length - bottomLen, over.bottom());
      }
      byte[] pix = raw;  // what is encoded: raw itself, or raw scaled down to the viewport
      if (ek > 1) {
        if (scaled == null || scaled.length != ew * eh * 4) scaled = new byte[ew * eh * 4];
        scaleBgra(raw, w, h, scaled, ew, eh, ek);
        pix = scaled;
      }
      refines = refine ? refines + 1 : 0;
      if (!refine) skippedRefines = 0;
      // JPEG for a new frame, or for a JPEG subscriber that has had none yet (it may have joined while the frame
      // before was being encoded, which then was not offered to it).
      if (hasCodec(false) && (!repeat || (!refine && (redraw || anyNeedsFrame(false))))) {
        long t0 = System.nanoTime();
        if (pictures == null) pictures = engine.pictures();
        jpeg.reset();
        try {
          pictures.jpeg(pix, ew, eh, q, jpeg);
        } catch (IOException e) {
          throw new java.io.UncheckedIOException(e);  // into memory: no such failure is known
        }
        int encodeMicros = (int) ((System.nanoTime() - t0) / 1000);
        Frame f = new Frame(jpeg.toByteArray(), sized(ew, w, ek > 1), sized(eh, h, ek > 1), micros,
            encodeMicros, true);
        for (Subscriber s : SUBSCRIBERS) if (!s.video() && s.era <= taken) s.offer(f);
      }
      String activeVideo = activeVideoCodec();
      if (activeVideo != null) {
        long t0 = System.nanoTime();
        if (video != null && (!activeVideo.equals(videoCodec) || video.width() != (ew & ~1) || video.height() != (eh & ~1))) {
          video.close();
          video = null;
          videoCodec = null;
        } else if (video != null && videoKbps != rate) {
          if (video.setBitrate(rate)) {
            videoKbps = rate;
          } else {
            video.close();
            video = null;
            videoCodec = null;
          }
        }
        if (video == null) {
          video = engine.open(activeVideo, ew, eh, rate);
          videoCodec = video == null ? null : activeVideo;
          videoKbps = rate;
          key = true;
        }
        if (anyNeedsFrame(true)) key = true;  // a new video subscriber starts at a keyframe
        byte[] unit = video == null ? null : video.encode(pix, ew * 4, micros, key);
        if (unit != null && unit.length == 0) {
          // Skipped, not failed: this encoder goes on. Taken for a failure, its replacement's keyframe used up the bit
          // rate again, and so on: a tab got only keyframes, some 30 a second.
          failures = 0;
          long now = System.nanoTime();
          if (refine && !key) {
            if (++skippedRefines < MAX_SKIPPED_REFINES) refines--;
            refineAt = now + REFINE_MS * 1_000_000;
          } else {
            if (!skipped) skippedSince = now;
            skipped = true;
            owedKey |= key;
            retryAt = now + SKIPPED_MS * 1_000_000;
            if (now - skippedSince > MAX_SKIPPED_MS * 1_000_000) {
              video.close();
              video = null;
              videoCodec = null;
              skippedSince = now;
            }
          }
        } else if (unit == null) {
          // Nothing came out (or no encoder for this size): a fresh encoder and the last frame again as a keyframe,
          // RETRY_MS later even on a still screen. Past MAX_FAILURES in a row the video streams end (their tabs see
          // the stream close) rather than wait on a screen that never comes.
          if (video != null) video.close();
          video = null;
          videoCodec = null;
          retryAt = System.nanoTime() + RETRY_MS * 1_000_000;
          if (++failures > MAX_FAILURES) {
            System.err.println("[apksim] " + activeVideo + " encoding failed " + failures + " times at " + w + "x" + h
                + ": ending the video streams");
            failures = 0;
            for (Subscriber s : SUBSCRIBERS) if (s.video()) s.close();
          }
        } else {
          failures = 0;
          skipped = owedKey = false;
          refineAt = System.nanoTime() + REFINE_MS * 1_000_000;  // the next refinement, if nothing new comes
          int encodeMicros = (int) ((System.nanoTime() - t0) / 1000);
          boolean small = ek > 1;
          Frame f = new Frame(unit, sized(video.width(), w, small), sized(video.height(), h, small), micros, encodeMicros,
              unit[0] == 1);
          videoSeq++;  // before the offers: a still encoded from older pixels is no longer offered
          for (Subscriber s : SUBSCRIBERS) if (activeVideo.equals(s.codec) && s.era <= taken) s.offer(f);
        }
        // The screen has settled: this was the last refinement of a still screen, so no video frame of it follows.
        // One lossless picture of exactly these pixels (bars included, at the encoded size) goes to the subscribers
        // that asked, encoded on its own thread so the next motion frame never waits for it. At the video frame's
        // size and header (an odd width or height cropped as the encoder crops it).
        if (unit != null && refines == REFINES && wantsStill()) {
          Stills.post(pix, ew, eh, sized(video.width(), w, ek > 1), sized(video.height(), h, ek > 1), micros, videoSeq);
        }
      } else {
        skipped = owedKey = false;
        if (video != null) {
          video.close();
          video = null;
          videoCodec = null;
        }
      }
      if (bottomLen > 0) System.arraycopy(underBottom, 0, raw, raw.length - bottomLen, bottomLen);
      if (topLen > 0) System.arraycopy(underTop, 0, raw, 0, topLen);
      synchronized (LOCK) {
        if (taken != era) {
          skipped = owedKey = false;  // of a picture that is gone
          continue;
        }
        // Kept as the reference for "unchanged": swap rather than copy.
        byte[] previous = lastEncoded;
        lastEncoded = raw;
        raw = previous;
        lastW = w;
        lastH = h;
      }
    }
  }

  /**
   * A header's width or height: the frame's own, and for a frame scaled down to a viewport the device's in the upper 16
   * bits (both at most 16384), so a page can keep drawing and mapping touches at the device's size. A frame that is not
   * scaled has 0 there, as before: only a tab that sent `viewport` ever gets the upper bits set.
   */
  private static int sized(int frame, int device, boolean scaled) {
    return scaled ? frame | device << 16 : frame;
  }

  /**
   * H.264 frames offered so far: a still frame is offered only while this is still the count it was made at. Written by
   * the encoder thread only.
   */
  private static volatile long videoSeq;

  private static boolean wantsStill() {
    for (Subscriber s : SUBSCRIBERS) if (s.still) return true;
    return false;
  }

  /**
   * Still frames (`stream ... h264 KBPS still`, apksim serve's tabs that can show them): once a screen has settled (the
   * last H.264 refinement of it is encoded) the same pixels go once more, losslessly, as an image (flag 2 at offset 20,
   * then the image file). H.264 here is 4:2:0 (and on Linux OpenH264's Constrained Baseline at a few Mbps): colored
   * 1 px text and lines come out soft and tinted; the still is exactly the screen. One thread, one job at a time, the
   * newest replacing one not started: the encoder thread only copies the pixels. The thread ends once no subscriber
   * wants stills and nothing is pending (its buffers with it), and post starts another.
   */
  static final class Stills {
    private static final Object JOBS = new Object();

    /** One screen to send: w x h BGRA (the video's even size), the header's width and height, its time and seq. */
    private record Job(byte[] pix, int w, int h, int headerW, int headerH, long micros, long seq) {}

    private static Job pending;  // guarded by JOBS: the newest screen to send, null when none
    private static byte[] spare;  // guarded by JOBS: the buffer to copy into next (one is pending, one encoding)
    private static Thread thread;  // guarded by JOBS
    /**
     * Guarded by JOBS: the last still's pixels (and size) and its encoding, which a screen settling again unchanged (a
     * keyframe asked of a still screen, a viewer joining) reuses rather than encoding again.
     */
    private static byte[] lastPixels;
    private static int lastW, lastH;
    private static byte[] lastImage;
    private static int lastEncodeMicros;
    private static boolean failedOnce;  // the still thread only: a failure is logged once

    /** The last subscriber that asked for stills went: their buffers go too, and the thread ends. */
    static void release() {
      synchronized (JOBS) {
        pending = null;
        spare = lastPixels = lastImage = null;
        JOBS.notifyAll();
      }
    }

    private Stills() {}

    /**
     * From the encoder thread: pix (stride w * 4 BGRA) is copied, cropped to the even size the H.264 encoder encodes
     * (the still's size is the video frame's: a page resizing its canvas between them would clear it), so the caller
     * may reuse it at once. headerW and headerH are the video frame's header's.
     */
    static void post(byte[] pix, int w, int h, int headerW, int headerH, long micros, long seq) {
      int cw = w & ~1, ch = h & ~1;
      synchronized (JOBS) {
        byte[] b = spare != null && spare.length == cw * ch * 4 ? spare : new byte[cw * ch * 4];
        spare = pending != null ? pending.pix : null;
        if (cw == w) {
          System.arraycopy(pix, 0, b, 0, b.length);
        } else {
          for (int y = 0; y < ch; y++) System.arraycopy(pix, y * w * 4, b, y * cw * 4, cw * 4);
        }
        pending = new Job(b, cw, ch, headerW, headerH, micros, seq);
        if (thread == null) {
          thread = new Thread(Stills::loop, "apksim-frame-still");
          thread.setDaemon(true);
          thread.start();
        }
        JOBS.notifyAll();
      }
    }

    /**
     * The newest job, waiting for one; null once no subscriber wants stills and none is pending (the thread then ends,
     * cleared here under the lock, so a post after it starts another).
     */
    private static Job next() {
      synchronized (JOBS) {
        while (pending == null) {
          if (!wantsStill()) {
            thread = null;
            return null;
          }
          try {
            JOBS.wait();
          } catch (InterruptedException e) {
            thread = null;
            return null;
          }
        }
        Job j = pending;
        pending = null;
        return j;
      }
    }

    private static void loop() {
      engine.lowerPriority();
      try {
        while (one()) {
          // one job at a time; nothing of the last one is held while the next is awaited
        }
      } finally {
        // An error thrown outside a job: the next post starts another thread.
        synchronized (JOBS) {
          if (thread == Thread.currentThread()) thread = null;
        }
      }
    }

    /** Waits for the next job and sends it: false once the thread is to end. */
    private static boolean one() {
      Job j = next();
      if (j == null) return false;
      try {
        send(j);
      } catch (Throwable e) {
        // An encode that failed (out of memory for the bitmap, say) loses that still only: the screen stays at its
        // H.264 version until the next one. Logged once.
        if (!failedOnce) {
          failedOnce = true;
          System.err.println("[apksim] still frame failed (" + j.w + "x" + j.h + "): " + e);
        }
      }
      synchronized (JOBS) {
        if (spare == null && wantsStill()) spare = j.pix;  // the next copy goes into it
      }
      return true;
    }

    /** Encodes one job (or reuses the last encoding of the same pixels) and offers it, if it is still the newest. */
    private static void send(Job j) throws IOException {
      if (j.seq != videoSeq || !wantsStill()) return;
      byte[] seen, seenImage;
      int seenMicros;
      synchronized (JOBS) {
        seen = lastW == j.w && lastH == j.h ? lastPixels : null;
        seenImage = lastImage;
        seenMicros = lastEncodeMicros;
      }
      byte[] image;
      int encodeMicros;
      if (seen != null && seenImage != null && Arrays.equals(seen, j.pix)) {
        image = seenImage;
        encodeMicros = seenMicros;
      } else {
        long t0 = System.nanoTime();
        // A buffer for each still, rather than 1 MB kept between them.
        ByteArrayOutputStream out = new ByteArrayOutputStream(j.w * j.h / 2 + 1024);
        out.write(2);  // the flag byte: a still frame
        // Opaque, as the video is (H.264 has no alpha): an RGB PNG, ~8% smaller than RGBA, and drawn over the canvas
        // rather than blended with the frame before it. PNG: lossless, and smaller than Skia's lossless WebP on every
        // screen measured (docs/serve.md "Still frames": 91-128 KB against 145-163 KB for the test app's, encoded in
        // about the same 25-45 ms); lossy WebP is 4:2:0 like the video, which is what a still is for not to be.
        engine.png(j.pix, j.w, j.h, out);
        image = out.toByteArray();
        encodeMicros = (int) ((System.nanoTime() - t0) / 1000);
        synchronized (JOBS) {
          if (!wantsStill()) return;  // released meanwhile: nothing kept
          byte[] keep = lastPixels != null && lastPixels.length == j.pix.length ? lastPixels : new byte[j.pix.length];
          System.arraycopy(j.pix, 0, keep, 0, j.pix.length);
          lastPixels = keep;
          lastW = j.w;
          lastH = j.h;
          lastImage = image;
          lastEncodeMicros = encodeMicros;
        }
      }
      Frame f = new Frame(image, j.headerW, j.headerH, j.micros, encodeMicros, false);
      for (Subscriber s : SUBSCRIBERS) if (s.still) s.offerStill(f, j.seq);
    }
  }

  private static String activeVideoCodec() {
    for (Subscriber s : SUBSCRIBERS) if (s.video()) return s.codec;
    return null;
  }

  private static boolean hasCodec(boolean video) {
    for (Subscriber s : SUBSCRIBERS) if (s.video() == video) return true;
    return false;
  }

  /** Whether a subscriber has had no frame yet (a video one: no keyframe). */
  private static boolean anyNeedsFrame() {
    for (Subscriber s : SUBSCRIBERS) if (s.needsFrame) return true;
    return false;
  }

  private static boolean anyNeedsFrame(boolean video) {
    for (Subscriber s : SUBSCRIBERS) if (s.video() == video && s.needsFrame) return true;
    return false;
  }

  /** One encoded frame: a JPEG, or [keyframe flag] + an encoded video frame. */
  private record Frame(byte[] data, int w, int h, long presentMicros, int encodeMicros, boolean key) {}

  private static final class Subscriber {
    private final DataOutputStream out;
    final String codec;
    final boolean bars;
    /** Video only: this subscriber asked for still frames (`still`); one that did not never gets one. */
    final boolean still;
    private final ArrayDeque<Frame> queue = new ArrayDeque<>();  // guarded by this
    private Frame waitingStill;  // a still frame, sent once the queue is empty; guarded by this
    private boolean waitKey = true;  // video: dropping frames until a keyframe; guarded by this
    private boolean closed;  // guarded by this
    /** This viewer's `pace` request in ns (0: none). Guarded by LOCK. */
    long paceNanos;
    /** This viewer's initial video bit rate in kbps (0 for JPEG). */
    final int initialKbps;
    /** This viewer's current `bitrate` request in kbps (0 for JPEG). Guarded by LOCK. */
    int bitrateKbps;
    /** No frame offered yet (video: no keyframe): the encoder sends it the current screen even if unchanged. */
    volatile boolean needsFrame = true;
    /** This viewer's `viewport` in device pixels (0: full resolution). Guarded by LOCK. */
    int viewW;
    int viewH;
    /** FrameStream.era when it joined. */
    volatile int era;

    Subscriber(DataOutputStream out, String codec, boolean bars, boolean still, int initialKbps) {
      this.out = out;
      this.codec = codec;
      this.bars = bars;
      this.still = still;
      this.initialKbps = initialKbps;
      this.bitrateKbps = initialKbps;
    }

    boolean video() {
      return !"jpeg".equals(codec);
    }

    synchronized void close() {
      closed = true;
      notifyAll();
    }

    void askKey() {
      wantKey();
    }

    /**
     * A still frame (flag 2), unless an H.264 frame was offered since its pixels were encoded (seq: then it would draw
     * over newer content) or this subscriber waits for a keyframe (the screen settles again after it, with a still of its
     * own). It is never queued with video, only sent once that has gone ({@link #run}): the last refinement is offered
     * just before, and a still whose encoding is reused comes a millisecond or two later, before a busy machine has woken
     * the sender. Dropped then, no other followed, and the screen stayed at its H.264 version. It neither starts nor ends a
     * wait for a keyframe. Checked under this subscriber's lock, against the count the encoder raises before it offers a
     * frame: a video frame offered after the check takes an unsent still's place ({@link #offer}), or is drawn over it.
     */
    synchronized void offerStill(Frame f, long seq) {
      if (closed || waitKey || seq != videoSeq) return;
      waitingStill = f;
      notifyAll();
    }

    synchronized void offer(Frame f) {
      waitingStill = null;  // older pixels than this frame's
      if (!video()) {
        queue.clear();  // the newest only
      } else if (f.key) {
        queue.clear();  // nothing before a keyframe is needed
        waitKey = false;
      } else if (waitKey) {
        return;
      } else if (queue.size() >= MAX_QUEUED) {
        // Too far behind: drop to the next keyframe.
        queue.clear();
        waitKey = true;
        wantKey();
        return;
      }
      queue.add(f);
      needsFrame = false;
      notifyAll();
    }

    void run() throws InterruptedException {
      while (true) {
        Frame f;
        synchronized (this) {
          while (queue.isEmpty() && waitingStill == null && !closed) wait();
          if (closed) return;
          f = queue.poll();
          if (f == null) {
            f = waitingStill;
            waitingStill = null;
          }
        }
        try {
          out.writeInt(4 + 4 + 8 + 4 + f.data.length);
          out.writeInt(f.w);
          out.writeInt(f.h);
          out.writeLong(f.presentMicros);
          out.writeInt(f.encodeMicros);
          out.write(f.data);
          out.flush();
        } catch (IOException e) {
          return;  // the reader went away
        }
      }
    }
  }

  /** Lays a strip of premultiplied pixels over the opaque frame's bytes from offset. */
  static void blend(byte[] frame, int offset, byte[] strip) {
    for (int i = 0; i < strip.length; i += 4) {
      int a = strip[i + 3] & 0xFF;
      if (a == 0) continue;
      for (int k = 0; k < 3; k++) {
        int under = frame[offset + i + k] & 0xFF;
        frame[offset + i + k] = (byte) Math.min(255, (strip[i + k] & 0xFF) + (under * (255 - a) + 127) / 255);
      }
    }
  }
}
