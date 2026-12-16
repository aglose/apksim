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
 * the page within its 120 ms. The stream then ends (the next chunk starts another). Waiting less put silence in the
 * middle of sounds: on the Mac a playing track writes in bursts up to 340 ms apart. A track not heard from for
 * {@link #IDLE_NS} has its encoder closed.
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
      if (thread == null) {
        thread = new Thread(OpusTap::run, "apksim-audio-opus");
        thread.setDaemon(true);
        thread.start();
      }
    }
    QUEUE.offer(new Chunk(track, rate, channels, pcm, frames, presented));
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
        Stream s = streams.get(c.track);
        if (s != null && (s.rate != c.rate || s.channels != c.channels)) {
          s.end();  // the track was set up again with another format
          s.close();
          s = null;
        }
        if (s == null) {
          OpusEncoder e = OpusEncoder.open(c.channels);
          if (e == null) continue;  // checked by AudioTap before it offers: not expected
          streams.put(c.track, s = new Stream(c.track, c.rate, c.channels, e, line -> {
            Consumer<String> sink = out;
            if (sink != null) sink.accept(line);
          }));
        }
        try {
          s.add(c, nowNs);
        } catch (RuntimeException e) {
          System.err.println("[apksim] Opus encoding failed: " + e);
        }
      }
      long nowUs = System.currentTimeMillis() * 1000L;
      for (Iterator<Stream> it = streams.values().iterator(); it.hasNext(); ) {
        Stream s = it.next();
        if (s.partialDue(nowUs, nowNs)) s.end();
        if (nowNs - s.lastInputNs > IDLE_NS) {
          s.end();
          s.close();
          it.remove();
        }
      }
    }
  }

  /** One track's encoder and the continuous stream it is in. */
  static final class Stream implements Resampler.Sink {
    final int track, rate, channels;
    final Encoder enc;
    final Consumer<String> sink;
    final long lookaheadUs;
    Resampler resampler;  // null at 48 kHz
    final short[] frame;
    int filled;  // samples per channel in [frame]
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

    /** The end of a stream (the track went quiet, or changed format): what the resampler holds back and the partial frame go out, padded with silence. */
    void end() {
      if (!open) return;
      if (resampler != null) resampler.drain(this);
      if (filled > 0) {
        java.util.Arrays.fill(frame, filled * channels, frame.length, (short) 0);
        filled = OpusEncoder.FRAME;
        send();
      }
      open = false;
    }

    @Override
    public void frame(float[] out) {
      for (int c = 0; c < channels; c++) frame[filled * channels + c] = (short) Math.max(-32768, Math.min(32767, Math.round(out[c])));
      if (++filled == OpusEncoder.FRAME) send();
    }

    private void put(short[] pcm, int at) {
      System.arraycopy(pcm, at, frame, filled * channels, channels);
      if (++filled == OpusEncoder.FRAME) send();
    }

    private void send() {
      long presented = inBase + outFrames * 1_000_000L / OpusEncoder.RATE - lookaheadUs;
      outFrames += OpusEncoder.FRAME;
      filled = 0;
      int n = enc.encode(frame, 0, packet);
      if (n <= 0) return;
      sink.accept("o " + presented + " " + track + " " + OpusEncoder.RATE + " " + channels + " "
          + Base64.getEncoder().encodeToString(java.util.Arrays.copyOf(packet, n)));
    }

    void close() {
      enc.close();
    }
  }
}
