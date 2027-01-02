package dev.apksim.video;

import java.util.Base64;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import java.util.function.IntFunction;

/**
 * The app's sound as Opus for the {@link AudioTap} listeners that asked for it: each AudioTrack's chunks are taken off
 * the app's audio thread into one queue that all tracks share (bounded at {@link #MAX_QUEUED} chunks, past which a
 * chunk is dropped, as the PCM listeners' lines are; a track's release or end is never dropped), resampled to 48 kHz
 * ({@link Resampler}), cut into 20 ms frames and encoded ({@link OpusEncoder}) on one thread, `apksim-audio-opus`. A
 * line per packet: {@code o PRESENTED_US TRACK 48000 CHANNELS BASE64}, PRESENTED_US being when the packet's first
 * decoded sample is to play, on the clock of the `u` lines (the encoder's lookahead taken out).
 *
 * <p>A track's chunks are one continuous stream, sample after sample as the track plays them. Their times follow the
 * last ones' within {@link #JOIN_US} (the page joins PCM chunks within the same 30 ms); past that (a pause, a seek, a
 * flush, the Mac's output clock jumping), the stream's times are set again from the chunk's own, its samples left as
 * they are (no silence put in): its packets then name times that jump as the PCM chunks' would, and the page joins
 * or resyncs them as it does those. The end of a sound would wait in a partial frame for samples that never come: the
 * stream ends (the partial frame padded with silence, then a frame of silence when the encoder's lookahead still holds
 * the sound's last samples, and the next chunk starts another) when the track pauses, stops or is flushed
 * ({@link #end}), and otherwise once the track has written nothing for {@link #QUIET_NS} and what it wrote has played,
 * {@link #END_US} past the time of its last sample, so that the end reaches the page well within its 120 ms. A track
 * whose next write is already queued, behind another track's slow encoder, has not gone quiet ({@link #WAITING}): its
 * stream goes on, unless that write itself came after the sound had ended. END_US is more than {@link #JOIN_US}: on
 * the Mac a playing track writes in bursts up to 340 ms apart, and a burst comes up to 35 ms after the time its
 * previous one's samples end (its own time moving by as much; 35 of 223 gaps came after it, median 14 ms); a write
 * later than JOIN_US past that is a new start on the page anyway. A track released, or not heard from for {@link
 * #IDLE_NS}, has its encoder closed, and a chunk of a released track still in the queue is dropped. A stream whose
 * encoding fails is closed and dropped (its next chunk opens another), so one track's failure never silences the
 * others or the thread.
 */
final class OpusTap {
  private OpusTap() {}

  static final long JOIN_US = 30_000;
  static final long QUIET_NS = 25_000_000L;
  static final long END_US = 40_000;
  // ART copies a voice as it mixes it. While samples remain queued, a late wake is not an end: it will catch up.
  // Bound the wait by the page's playout delay in case the listener switches codecs or the mixer goes away.
  static final long BUFFERED_US = 120_000;
  static final long IDLE_NS = 30_000_000_000L;
  static final int MAX_QUEUED = 1000;  // 20 s of 20 ms chunks

  /** One write of a track, at [at] (nanoTime); [frames] {@link #RELEASE} or {@link #END} for those events. */
  record Chunk(int track, int rate, int channels, short[] pcm, int frames, long presented, boolean buffered, long at) {
    Chunk(int track, int rate, int channels, short[] pcm, int frames, long presented, boolean buffered) {
      this(track, rate, channels, pcm, frames, presented, buffered, System.nanoTime());
    }

    Chunk(int track, int rate, int channels, short[] pcm, int frames, long presented) {
      this(track, rate, channels, pcm, frames, presented, false);
    }
  }

  private static final int RELEASE = -1, END = -2;

  /** What a stream encodes with: {@link OpusEncoder}, or OpusTapCheck's stand-in. */
  interface Encoder extends AutoCloseable {
    /** The encoder's delay in samples at 48 kHz. */
    int lookahead();

    /** One packet from {@link OpusEncoder#FRAME} interleaved samples per channel: its length in [out], or <= 0. */
    int encode(short[] pcm, int offset, byte[] out);

    @Override
    void close();
  }

  // Unbounded, so a release or an end always gets in behind the chunks before it; the chunks are counted in QUEUED.
  private static final LinkedBlockingQueue<Chunk> QUEUE = new LinkedBlockingQueue<>();
  private static final AtomicInteger QUEUED = new AtomicInteger();
  /** How many of each track's writes are in QUEUE (no entry for none): such a track has not gone quiet. */
  private static final ConcurrentHashMap<Integer, Integer> WAITING = new ConcurrentHashMap<>();
  private static final AtomicInteger FAILURES = new AtomicInteger();
  private static Thread thread;
  private static volatile Consumer<String> out;
  /** Opens a stream's encoder (OpusTapCheck puts a stand-in here). */
  static volatile IntFunction<Encoder> opener = OpusEncoder::open;

  /** Where packets' lines go (AudioTap, to the listeners that want Opus). */
  static void output(Consumer<String> sink) {
    out = sink;
  }

  /** One write of a track, its 16-bit samples interleaved: queued for the encoding thread (dropped when it is behind). */
  static void offer(Chunk chunk) {
    synchronized (OpusTap.class) {
      if (thread == null || !thread.isAlive()) {
        thread = new Thread(OpusTap::run, "apksim-audio-opus");
        thread.setDaemon(true);
        thread.start();
      }
    }
    if (QUEUED.incrementAndGet() > MAX_QUEUED) {
      QUEUED.decrementAndGet();
      return;
    }
    WAITING.merge(chunk.track, 1, Integer::sum);  // before it is queued: never missing for one that is
    QUEUE.offer(chunk);
  }

  /** The app released the track ({@link ShadowSimAudioTrack}), its writes all done: its stream ends and its encoder is closed, in turn. */
  static void release(int track) {
    event(track, RELEASE);
  }

  /** The track paused, stopped or was flushed: its stream ends now, the partial frame padded (the encoder is kept). */
  static void end(int track) {
    event(track, END);
  }

  private static void event(int track, int kind) {
    synchronized (OpusTap.class) {
      if (thread == null) return;  // never encoded anything
    }
    QUEUE.offer(new Chunk(track, 0, 0, null, kind, 0));  // never dropped: the queue is unbounded
  }

  /** Streams dropped after their encoder failed, since the process started. */
  static int failures() {
    return FAILURES.get();
  }

  private static void run() {
    Map<Integer, Stream> streams = new HashMap<>();
    Map<Integer, Long> released = new HashMap<>();  // track -> when (nanoTime): its chunks still queued are dropped
    long waitNs = 10_000_000L;
    while (true) {
      Chunk c;
      try {
        c = QUEUE.poll(waitNs, TimeUnit.NANOSECONDS);
      } catch (InterruptedException e) {
        return;
      }
      long nowNs = System.nanoTime();
      if (c != null) {
        if (c.frames >= 0) {
          QUEUED.decrementAndGet();
          WAITING.computeIfPresent(c.track, (track, n) -> n == 1 ? null : n - 1);
        }
        try {
          take(streams, released, c, nowNs);
        } catch (RuntimeException e) {
          drop(streams, c.track, e);
        }
      }
      long nowUs = System.currentTimeMillis() * 1000L;
      released.values().removeIf(at -> nowNs - at > IDLE_NS);  // track ids are never reused: a late chunk comes within ms
      waitNs = 10_000_000L;  // and less when a stream's end is due sooner, so that it goes out on time
      for (Iterator<Stream> it = streams.values().iterator(); it.hasNext(); ) {
        Stream s = it.next();
        // Its next write waits behind a slow encoder's: the stream goes on (or ends in take, had it ended by then).
        if (WAITING.containsKey(s.track)) continue;
        try {
          if (s.partialDue(nowUs, nowNs)) s.end();
          waitNs = Math.max(500_000L, Math.min(waitNs, s.untilDueNs(nowUs, nowNs)));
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

  /** One chunk (or a release or an end, frames < 0) into its track's stream. */
  private static void take(Map<Integer, Stream> streams, Map<Integer, Long> released, Chunk c, long nowNs) {
    Stream s = streams.get(c.track);
    if (c.frames == END) {
      if (s != null) s.end();
      return;
    }
    if (c.frames == RELEASE) {
      released.put(c.track, nowNs);
      if (s != null) {
        streams.remove(c.track);
        try {
          s.end();
        } finally {
          s.close();
        }
      }
      return;
    }
    if (released.containsKey(c.track)) return;  // written as the track was released: no encoder opens for it
    if (s != null && (s.rate != c.rate || s.channels != c.channels)) {
      s.end();  // the track was set up again with another format
      s.close();
      streams.remove(c.track);
      s = null;
    }
    if (s == null) {
      Encoder e = opener.apply(c.channels);
      if (e == null) return;  // checked by AudioTap before it offers: not expected
      streams.put(c.track, s = new Stream(c.track, c.rate, c.channels, e, line -> {
        Consumer<String> sink = out;
        if (sink != null) sink.accept(line);
      }));
    }
    // Written after the sound had ended, but taken before the thread, held up by another track, came to end it.
    long atUs = System.currentTimeMillis() * 1000L - (System.nanoTime() - c.at) / 1000;
    if (c.presented - s.writtenEnd() > JOIN_US && s.partialDue(atUs, c.at)) s.end();
    s.add(c, c.at);
  }

  /** A stream whose encoding threw: closed and forgotten (the track's next chunk opens a fresh one). Reported once. */
  private static void drop(Map<Integer, Stream> streams, int track, RuntimeException e) {
    if (FAILURES.getAndIncrement() == 0) {
      System.err.println("[apksim] Opus encoding failed for track " + track + ": " + e + " (its stream starts again; later failures are not reported)");
    }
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
    long endDelayUs;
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
      long expected = inBase + inFrames * 1_000_000L / rate;
      lastInputNs = nowNs;
      endDelayUs = c.buffered ? BUFFERED_US : END_US;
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

    /**
     * Whether the track stopped writing ({@link #QUIET_NS}) and what it wrote has played ({@link #END_US} past the time of
     * its last sample, or {@link #BUFFERED_US} with more sound queued): its partial frame goes out padded.
     */
    boolean partialDue(long nowUs, long nowNs) {
      if (!open || nowNs - lastInputNs < QUIET_NS) return false;
      return writtenEnd() + endDelayUs <= nowUs;
    }

    /** How long until {@link #partialDue} would say so, in ns (Long.MAX_VALUE with no stream going). */
    long untilDueNs(long nowUs, long nowNs) {
      if (!open) return Long.MAX_VALUE;
      return Math.max(QUIET_NS - (nowNs - lastInputNs), (writtenEnd() + endDelayUs - nowUs) * 1000L);
    }

    /** When the stream's last input sample plays. */
    long writtenEnd() {
      return inBase + inFrames * 1_000_000L / rate;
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
      if (n < 0) throw new IllegalStateException("the encoder failed (" + n + ")");
      if (n == 0) return;  // no packet for this frame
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
