package dev.apksim.video;

import java.util.Base64;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/**
 * The app's sound as Opus for the {@link AudioTap} listeners that asked for it: each AudioTrack's chunks are taken off
 * the app's audio thread (a bounded queue, dropped past it, as the PCM listeners' lines are), resampled to 48 kHz
 * ({@link Resampler}), cut into 20 ms frames and encoded ({@link OpusEncoder}) on one thread, `apksim-audio-opus`. A
 * line per packet: {@code o PRESENTED_US TRACK 48000 CHANNELS BASE64}, PRESENTED_US being when the packet's first
 * decoded sample is to play, on the clock of the `u` lines (the encoder's lookahead taken out).
 *
 * <p>A track's chunks are one continuous stream, sample after sample as the track plays them. Their times follow the
 * last ones' within {@link #JOIN_US} (the page joins PCM chunks within the same 30 ms); past that (a pause, a seek, a
 * flush, the Mac's output clock jumping), the stream's times are set again from the chunk's own, its samples left as
 * they are (no silence put in): its packets then name times that jump as the PCM chunks' would, and the page joins
 * or resyncs them as it does those. The end of a sound would wait
 * in a partial frame for samples that never come: a partial frame is sent, padded with silence, once the track has
 * written nothing for {@link #QUIET_NS} and its first sample's time is {@link #LATE_US} past, so that it still reaches
 * the page within its 120 ms, and a frame of silence after it when the encoder's lookahead still holds the sound's
 * last samples. The stream then ends (the next chunk starts another). Waiting less put silence in the
 * middle of sounds: on the Mac a playing track writes in bursts up to 340 ms apart. A track released, or not heard
 * from for {@link #IDLE_NS}, has its encoder closed. A stream whose encoding throws is closed and dropped (its next
 * chunk opens another), so one track's failure never silences the others or the thread.
 */
final class OpusTap {
  private OpusTap() {}

  static final long JOIN_US = 30_000;
  static final long QUIET_NS = 25_000_000L;
  static final long LATE_US = 80_000;
  static final long IDLE_NS = 30_000_000_000L;

  record Chunk(int track, int rate, int channels, short[] pcm, int frames, long presented) {}

  /** What a stream encodes with: {@link OpusEncoder}, or OpusTapCheck's stand-in. */
  interface Encoder extends AutoCloseable {
    /** The encoder's delay in samples at 48 kHz. */
    int lookahead();

    /** One packet from {@link OpusEncoder#FRAME} interleaved samples per channel: its length in [out], or <= 0. */
    int encode(short[] pcm, int offset, byte[] out);

    @Override
    void close();
  }

  private static final ArrayBlockingQueue<Chunk> QUEUE = new ArrayBlockingQueue<>(1000);  // 20 s of 20 ms chunks
  private static Thread thread;
  private static volatile Consumer<String> out;

  /** Where packets' lines go (AudioTap, to the listeners that want Opus). */
  static void output(Consumer<String> sink) {
    out = sink;
  }

  /** One write of a track, its 16-bit samples interleaved: queued for the encoding thread (dropped when it is behind). */
  static void offer(int track, int rate, int channels, short[] pcm, int frames, long presented) {
    synchronized (OpusTap.class) {
      if (thread == null || !thread.isAlive()) {
        thread = new Thread(OpusTap::run, "apksim-audio-opus");
        thread.setDaemon(true);
        thread.start();
      }
    }
    QUEUE.offer(new Chunk(track, rate, channels, pcm, frames, presented));
  }

  /** The app released the track ({@link ShadowSimAudioTrack}): its stream ends and its encoder is closed, in turn. */
  static void release(int track) {
    synchronized (OpusTap.class) {
      if (thread == null) return;  // never encoded anything
    }
    QUEUE.offer(new Chunk(track, 0, 0, null, -1, 0));  // full: closed when idle instead
  }

  private static void run() {
    Map<Integer, Stream> streams = new HashMap<>();
    while (true) {
      Chunk c;
      try {
        c = QUEUE.poll(10, TimeUnit.MILLISECONDS);
      } catch (InterruptedException e) {
        return;
      }
      long nowNs = System.nanoTime();
      if (c != null) {
        try {
          take(streams, c, nowNs);
        } catch (RuntimeException e) {
          drop(streams, c.track, e);
        }
      }
      long nowUs = System.currentTimeMillis() * 1000L;
      for (Iterator<Stream> it = streams.values().iterator(); it.hasNext(); ) {
        Stream s = it.next();
        try {
          if (s.partialDue(nowUs, nowNs)) s.end();
          if (nowNs - s.lastInputNs > IDLE_NS) {
            s.end();
            s.close();
            it.remove();
          }
        } catch (RuntimeException e) {
          it.remove();
          drop(null, s.track, e);
          s.closeQuietly();
        }
      }
    }
  }

  /** One chunk (or a release, frames < 0) into its track's stream. */
  private static void take(Map<Integer, Stream> streams, Chunk c, long nowNs) {
    Stream s = streams.get(c.track);
    if (c.frames < 0) {
      if (s != null) {
        s.end();
        s.close();
        streams.remove(c.track);
      }
      return;
    }
    if (s != null && (s.rate != c.rate || s.channels != c.channels)) {
      s.end();  // the track was set up again with another format
      s.close();
      streams.remove(c.track);
      s = null;
    }
    if (s == null) {
      OpusEncoder e = OpusEncoder.open(c.channels);
      if (e == null) return;  // checked by AudioTap before it offers: not expected
      streams.put(c.track, s = new Stream(c.track, c.rate, c.channels, e, line -> {
        Consumer<String> sink = out;
        if (sink != null) sink.accept(line);
      }));
    }
    s.add(c, nowNs);
  }

  /** A stream whose encoding threw: closed and forgotten (the track's next chunk opens a fresh one). */
  private static void drop(Map<Integer, Stream> streams, int track, RuntimeException e) {
    System.err.println("[apksim] Opus encoding failed for track " + track + ": " + e);
    if (streams == null) return;
    Stream s = streams.remove(track);
    if (s != null) s.closeQuietly();
  }

  /** One track's encoder and the continuous stream it is in. */
  static final class Stream implements Resampler.Sink {
    final int track, rate, channels;
    final Encoder enc;
    final Consumer<String> sink;
    final int lookahead;
    final long lookaheadUs;
    Resampler resampler;  // null at 48 kHz
    final short[] frame;
    int filled;  // samples per channel in [frame]
    int held;  // the sound's last samples still in the encoder's lookahead, not yet in any packet
    boolean open;  // a stream has started (else the next chunk starts one)
    long inBase;  // the stream's first input sample's time
    long inFrames;  // input frames since
    long outFrames;  // 48 kHz frames sent since (whole packets)
    long lastInputNs;
    final byte[] packet = new byte[1500];

    Stream(int track, int rate, int channels, Encoder enc, Consumer<String> sink) {
      this.track = track;
      this.rate = rate;
      this.channels = channels;
      this.enc = enc;
      this.sink = sink;
      this.lookahead = Math.min(enc.lookahead(), OpusEncoder.FRAME);
      this.lookaheadUs = enc.lookahead() * 1_000_000L / OpusEncoder.RATE;
      this.frame = new short[OpusEncoder.FRAME * channels];
    }

    void add(Chunk c, long nowNs) {
      lastInputNs = nowNs;
      long expected = inBase + inFrames * 1_000_000L / rate;
      // Times set again from this chunk's, the samples going on: a packet in progress takes the new times.
      if (open && Math.abs(c.presented - expected) > JOIN_US) inBase = c.presented - inFrames * 1_000_000L / rate;
      if (!open) {
        open = true;
        inBase = c.presented;
        inFrames = 0;
        outFrames = 0;
        filled = 0;
        resampler = rate == OpusEncoder.RATE ? null : new Resampler(rate, channels);
      }
      if (resampler != null) {
        resampler.push(c.pcm, c.frames, this);
      } else {
        for (int i = 0; i < c.frames; i++) put(c.pcm, i * channels);
      }
      inFrames += c.frames;
    }

    /** Whether the track stopped writing ({@link #QUIET_NS}) with a partial frame {@link #LATE_US} past its time: it then goes out padded. */
    boolean partialDue(long nowUs, long nowNs) {
      if (!open || nowNs - lastInputNs < QUIET_NS) return false;
      return inBase + outFrames * 1_000_000L / OpusEncoder.RATE + LATE_US <= nowUs;
    }

    /**
     * The end of a stream (the track went quiet, was released, or changed format): what the resampler holds back and the
     * partial frame go out, padded with silence, then a frame of silence if the encoder's lookahead still holds samples
     * of the sound (the decoder plays a packet's input [lookahead] samples late: without it the sound's last 6.5 ms
     * would be lost, and come out at the start of the track's next sound).
     */
    void end() {
      if (!open) return;
      if (resampler != null) resampler.drain(this);
      if (filled > 0) {
        int real = filled;
        java.util.Arrays.fill(frame, filled * channels, frame.length, (short) 0);
        send(real);
      }
      if (held > 0) {
        java.util.Arrays.fill(frame, (short) 0);
        send(0);
      }
      open = false;
    }

    @Override
    public void frame(float[] out) {
      for (int c = 0; c < channels; c++) frame[filled * channels + c] = (short) Math.max(-32768, Math.min(32767, Math.round(out[c])));
      if (++filled == OpusEncoder.FRAME) send(OpusEncoder.FRAME);
    }

    private void put(short[] pcm, int at) {
      System.arraycopy(pcm, at, frame, filled * channels, channels);
      if (++filled == OpusEncoder.FRAME) send(OpusEncoder.FRAME);
    }

    /** [frame] as a packet, its first [real] samples per channel the sound's (the rest padding). */
    private void send(int real) {
      held = Math.max(0, real - (OpusEncoder.FRAME - lookahead));
      long presented = inBase + outFrames * 1_000_000L / OpusEncoder.RATE - lookaheadUs;
      outFrames += OpusEncoder.FRAME;
      filled = 0;
      int n = enc.encode(frame, 0, packet);
      if (n <= 0) return;
      sink.accept("o " + presented + " " + track + " " + OpusEncoder.RATE + " " + channels + " "
          + Base64.getEncoder().encodeToString(java.util.Arrays.copyOf(packet, n)));
    }

    private boolean closed;

    void close() {
      if (closed) return;
      closed = true;
      enc.close();
    }

    void closeQuietly() {
      try {
        close();
      } catch (RuntimeException e) {
        // already reported
      }
    }
  }
}
