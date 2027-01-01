package dev.apksim.video;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Base64;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * The app's audio for a browser tab (issue 532): what AudioTracks ({@link ShadowSimAudioTrack}) and MediaPlayers and SoundPools ({@link SoundOut}) play is copied, as 16-bit
 * little-endian PCM in chunks of at most 20 ms, to the control connections that sent `audiowatch` (`apksim serve`'s
 * session). Nothing is copied while no one listens, and a listener that cannot keep up loses chunks, never the app's
 * output. A line per chunk: {@code u PRESENTED_US TRACK RATE CHANNELS BASE64}; PRESENTED_US is epoch microseconds, the
 * clock of the screen frames' header, at which the chunk's first sample is expected to play (when written, plus what
 * the track still had queued). The tab sends {@code stream off|on} lines, which stop and start the copying for that
 * connection without touching the app.
 *
 * <p>`audiowatch opus` (or a {@code codec opus} line later; {@code codec pcm} goes back) asks for Opus instead, where
 * an encoder works here ({@link OpusEncoder}): {@code o PRESENTED_US TRACK 48000 CHANNELS BASE64} lines, one 20 ms
 * packet each ({@link OpusTap}), about 96 kbit/s for stereo where PCM is 1.4-1.5 Mbit/s. Tracks of more than two
 * channels, and every track where no encoder works, stay PCM for that listener too, so a listener must take both kinds.
 */
public final class AudioTap {
  private AudioTap() {}

  private static final class Listener {
    final PrintWriter out;
    volatile boolean on = true;
    volatile boolean opus;  // wants Opus (o lines) for the tracks that can have it
    // Chunks wait here for the sender thread, so a slow reader never blocks the app's audio thread; past the bound they are dropped.
    final java.util.concurrent.ArrayBlockingQueue<String> queue = new java.util.concurrent.ArrayBlockingQueue<>(1000);  // 20 s: one large write (a static track) is hundreds of chunks at once

    Listener(PrintWriter out) {
      this.out = out;
    }
  }

  private static final CopyOnWriteArrayList<Listener> LISTENERS = new CopyOnWriteArrayList<>();
  private static volatile boolean active;

  static {
    OpusTap.output(line -> {
      for (Listener l : LISTENERS) {
        if (l.on && l.opus) l.queue.offer(line);  // full: this packet is dropped
      }
    });
  }

  /** Whether anyone is listening and wants audio now: the track's write path asks before it copies a byte. */
  public static boolean wanted() {
    return active;
  }

  private static synchronized void recount() {
    boolean any = false;
    for (Listener l : LISTENERS) any |= l.on;
    active = any;
    AudioTap.class.notifyAll();
  }

  /** Waits for a listener, or for half a second (the Mac's own output may be unmuted meanwhile); false once [still] is. */
  static synchronized boolean awaitListener(java.util.function.BooleanSupplier still) throws InterruptedException {
    if (still.getAsBoolean() && !active) AudioTap.class.wait(500);
    return still.getAsBoolean();
  }

  /** Something an {@link #awaitListener} asks about has changed. */
  static synchronized void wake() {
    AudioTap.class.notifyAll();
  }

  /** The control connection's `audiowatch [opus]`: chunks go out until the watcher hangs up. */
  public static void serve(String[] args, BufferedReader in, PrintWriter out) {
    boolean opus = args.length > 1 && args[1].equals("opus") && OpusEncoder.works();
    Listener l = new Listener(out);
    l.opus = opus;
    LISTENERS.add(l);
    recount();
    out.println("ok audiowatch");  // it misses nothing from here on
    Thread sender = new Thread(() -> {
      try {
        while (true) {
          String line = l.queue.take();
          l.out.println(line);
          if (l.out.checkError()) return;
        }
      } catch (InterruptedException e) {
        // the watcher went away
      }
    }, "apksim-audio-tap");
    sender.setDaemon(true);
    sender.start();
    try {
      for (String line; (line = in.readLine()) != null; ) {
        String t = line.trim();
        if (t.equals("stream off")) l.on = false;
        else if (t.equals("stream on")) l.on = true;
        else if (t.equals("codec opus")) l.opus = OpusEncoder.works();
        else if (t.equals("codec pcm")) l.opus = false;
        else continue;
        recount();
      }
    } catch (IOException e) {
      // the watcher went away
    } finally {
      LISTENERS.remove(l);
      sender.interrupt();
      recount();
    }
  }

  /**
   * One write of a track: [pcm16] holds [bytes] bytes of 16-bit PCM (little-endian, native order of a direct buffer),
   * [queuedFrames] frames were still waiting to play at [atMicros] (epoch), just before it was written.
   */
  public static void offer(int track, int rate, int channels, ByteBuffer pcm16, int bytes, long queuedFrames, long atMicros) {
    offer(track, rate, channels, pcm16, bytes, queuedFrames, atMicros, false);
  }

  /** A mixer copying a write in parts knows when more samples are still buffered after this one. */
  public static void offer(int track, int rate, int channels, ByteBuffer pcm16, int bytes, long queuedFrames, long atMicros, boolean buffered) {
    if (!active || rate <= 0 || channels <= 0) return;
    long presented = atMicros + queuedFrames * 1_000_000L / rate;
    // Who wants which: Opus for a listener that asked, of a track an encoder takes (OpusEncoder.works() probed mono and
    // stereo when it asked); PCM for everyone else.
    boolean anyOpus = false, wantOpus = false, wantPcm = false;
    for (Listener l : LISTENERS) anyOpus |= l.on && l.opus;
    boolean opusTrack = anyOpus && OpusEncoder.works(channels);  // no listener asked: OpusEncoder is not even loaded
    for (Listener l : LISTENERS) {
      if (!l.on) continue;
      if (l.opus && opusTrack) wantOpus = true;
      else wantPcm = true;
    }
    int frameBytes = channels * 2;
    if (wantOpus) {
      int frames = bytes / frameBytes;
      short[] samples = new short[frames * channels];
      ByteBuffer src = pcm16.duplicate().order(ByteOrder.nativeOrder());
      src.position(pcm16.position()).limit(pcm16.position() + frames * frameBytes);
      src.asShortBuffer().get(samples);
      if (frames > 0) OpusTap.offer(new OpusTap.Chunk(track, rate, channels, samples, frames, presented, buffered));
    }
    if (!wantPcm) return;
    int chunk = Math.max(1, rate / 50) * frameBytes;  // 20 ms
    byte[] raw = new byte[Math.min(chunk, bytes)];
    ByteBuffer src = pcm16.duplicate().order(ByteOrder.nativeOrder());
    for (int off = 0; off + frameBytes <= bytes; ) {
      int n = Math.min(chunk, bytes - off);
      n -= n % frameBytes;
      if (n != raw.length) raw = new byte[n];
      src.position(pcm16.position() + off).limit(pcm16.position() + off + n);
      ShortBufferCopy.littleEndian(src, raw);
      String line = "u " + presented + " " + track + " " + rate + " " + channels + " " + Base64.getEncoder().encodeToString(raw);
      for (Listener l : LISTENERS) {
        if (l.on && !(l.opus && opusTrack)) l.queue.offer(line);  // full: this chunk is dropped
      }
      presented += (long) (n / frameBytes) * 1_000_000L / rate;
      off += n;
    }
  }

  /** The track was released, its writes all returned: its Opus stream (if it has one) ends and its encoder is closed. */
  public static void released(int track) {
    OpusTap.release(track);
  }

  /** The track paused, stopped or was flushed: its Opus stream (if it has one) ends, the end of the sound sent now. */
  public static void ended(int track) {
    OpusTap.end(track);
  }

  /** Native-order 16-bit samples to little-endian bytes. */
  private static final class ShortBufferCopy {
    static void littleEndian(ByteBuffer src, byte[] dst) {
      ByteBuffer d = ByteBuffer.wrap(dst).order(ByteOrder.LITTLE_ENDIAN);
      d.asShortBuffer().put(src.asShortBuffer());
    }
  }
}
