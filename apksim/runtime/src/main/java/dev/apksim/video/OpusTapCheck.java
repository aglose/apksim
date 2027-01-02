package dev.apksim.video;

import java.util.ArrayList;
import java.util.List;

/**
 * scripts/check-opus-tap.sh: how {@link OpusTap} cuts a track's sound into packets and times them, with a stand-in
 * encoder that keeps each frame (no Opus library needed), and {@link Resampler} on tones; its thread with stand-ins
 * (an encoder that fails, a release behind a full queue, a write after a release); and {@link OpusEncoder} itself
 * where it loads (closed twice, used after closing, mono and stereo). Exits 1 on any failure.
 */
public final class OpusTapCheck {
  private static int failed;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok: " : "FAIL: ") + what);
    if (!ok) failed++;
  }

  /** Keeps every frame it is given; a 1-byte packet; the libopus AUDIO application's lookahead. */
  private static class Keeper implements OpusTap.Encoder {
    final List<short[]> frames = new ArrayList<>();
    volatile boolean closed;

    @Override
    public int lookahead() {
      return 312;
    }

    @Override
    public int encode(short[] pcm, int offset, byte[] out) {
      frames.add(java.util.Arrays.copyOfRange(pcm, offset, pcm.length));
      out[0] = 1;
      return 1;
    }

    @Override
    public void close() {
      closed = true;
    }
  }

  /** An encoder whose every call fails, as a native error does. */
  private static final class Failing extends Keeper {
    @Override
    public int encode(short[] pcm, int offset, byte[] out) {
      return -2;
    }
  }

  private static boolean waitFor(java.util.function.BooleanSupplier ok, long ms) {
    long end = System.currentTimeMillis() + ms;
    while (System.currentTimeMillis() < end) {
      if (ok.getAsBoolean()) return true;
      try {
        Thread.sleep(5);
      } catch (InterruptedException e) {
        return false;
      }
    }
    return ok.getAsBoolean();
  }

  private static long count(List<String> lines, int track) {
    synchronized (lines) {
      return lines.stream().filter(l -> l.split(" ")[2].equals(String.valueOf(track))).count();
    }
  }

  private static short[] tone(int rate, int channels, int frames, double hz, int from) {
    short[] p = new short[frames * channels];
    for (int i = 0; i < frames; i++)
      for (int c = 0; c < channels; c++) p[i * channels + c] = (short) Math.round(12000 * Math.sin(2 * Math.PI * hz * (from + i) / rate) * (c == 0 ? 1 : -1));
    return p;
  }

  /** SINAD in dB of [x] (one channel) against a sine at [hz] fitted to it, at 48 kHz. */
  private static double sinad(double[] x, double hz) {
    double ss = 0, sc = 0, cc = 0, xs = 0, xc = 0;
    for (int i = 0; i < x.length; i++) {
      double s = Math.sin(2 * Math.PI * hz * i / 48000), c = Math.cos(2 * Math.PI * hz * i / 48000);
      ss += s * s; sc += s * c; cc += c * c; xs += x[i] * s; xc += x[i] * c;
    }
    double det = ss * cc - sc * sc, a = (xs * cc - xc * sc) / det, b = (xc * ss - xs * sc) / det, fit = 0, res = 0;
    for (int i = 0; i < x.length; i++) {
      double f = a * Math.sin(2 * Math.PI * hz * i / 48000) + b * Math.cos(2 * Math.PI * hz * i / 48000);
      fit += f * f;
      res += (x[i] - f) * (x[i] - f);
    }
    return 10 * Math.log10(fit / res);
  }

  /** Zeros (in channel 0) at the end of [frames] laid end to end. */
  private static int trailingZeros(List<short[]> frames, int channels) {
    int n = 0;
    for (int f = frames.size() - 1; f >= 0; f--) {
      short[] x = frames.get(f);
      for (int i = x.length / channels - 1; i >= 0; i--) {
        if (x[i * channels] != 0) return n;
        n++;
      }
    }
    return n;
  }

  private static long time(String line) {
    return Long.parseLong(line.split(" ")[1]);
  }

  private static short[] ones(int frames) {
    short[] p = new short[frames];
    java.util.Arrays.fill(p, (short) 1000);
    return p;
  }

  private static void sleep(long ms) {
    waitFor(() -> false, ms);
  }

  private static void write(int track, short[] pcm, long presented) {
    OpusTap.offer(new OpusTap.Chunk(track, 48000, 1, pcm, pcm.length, presented));
  }

  private static boolean has(List<Keeper> list, int n) {
    return waitFor(() -> list.size() >= n, 10_000);
  }

  private static int slowTracks = 40;  // the next track slowNeighbour takes

  /**
   * A track that wrote [pcm] at now, and another whose encoder then holds the thread until [gate] opens, a second write
   * of its own queued if [second]. The track's sound is not over when the thread is held: a machine that stalls between
   * the two writes ends it first, as it should, and another pair of tracks is tried.
   */
  private record Held(int track, int other, long now, Keeper mine, java.util.concurrent.Semaphore gate) {
    static Held start(List<String> out, List<Keeper> opened, short[] pcm, short[] others, boolean second) {
      for (int tries = 0; tries < 50; tries++) {
        java.util.concurrent.Semaphore gate = new java.util.concurrent.Semaphore(0);
        java.util.concurrent.CountDownLatch encoding = new java.util.concurrent.CountDownLatch(1);
        int track = slowTracks++, other = slowTracks++, first = opened.size();
        OpusTap.opener = ch -> {
          Keeper e = new Keeper();
          opened.add(e);
          return e;
        };
        long now = System.currentTimeMillis() * 1000L;
        write(track, pcm, now);
        if (!has(opened, first + 1)) break;
        OpusTap.opener = ch -> {
          Keeper e = new Keeper() {
            @Override
            public int encode(short[] pcm, int offset, byte[] to) {
              encoding.countDown();
              gate.acquireUninterruptibly();
              return super.encode(pcm, offset, to);
            }
          };
          opened.add(e);
          return e;
        };
        write(other, others, now);
        if (!waitFor(() -> encoding.getCount() == 0, 10_000)) break;
        if (count(out, track) == 0) {  // and it stays so: the thread is in the other's encoder
          // The idle check that runs after this one knows how long the track was quiet.
          if (second) write(other, others, now + 20_000);
          return new Held(track, other, now, opened.get(first), gate);
        }
        gate.release(1000);
      }
      throw new IllegalStateException("the encoding thread was never held while the track's sound went on");
    }

    /** Until the track's first 10 ms and END_US after them are over, and QUIET_NS since any write so far. */
    void pastTheEnd() {
      long quiet = System.nanoTime() + OpusTap.QUIET_NS;
      while (System.currentTimeMillis() * 1000L <= now + 10_000 + OpusTap.END_US || System.nanoTime() <= quiet) sleep(5);
    }
  }

  /**
   * While one track's encoder is slow, what the others wrote waits in the queue. A track writes 10 ms, half a packet; the
   * encoder of another then holds the thread until the track's sound would be over ({@link Held}).
   */
  private static void slowNeighbour(List<String> out, List<Keeper> opened) {
    short[] half = ones(480), full = ones(960);
    {
      Held h = Held.start(out, opened, half, full, true);
      write(h.track, half, h.now + 10_000);
      h.pastTheEnd();
      h.gate.release(1000);
      waitFor(() -> count(out, h.track) >= 2, 10_000);
      OpusTap.release(h.track);  // whatever it still held comes out before its encoder is closed
      waitFor(() -> h.mine.closed, 10_000);
      List<short[]> got = h.mine.frames;
      check(h.mine.closed && got.size() == 2 && got.get(0)[959] == 1000 && trailingZeros(got, 1) == 960,
          "two 10 ms writes, the second queued behind a slow track, share one packet (" + got.size()
              + " packets, 2 wanted: the sound's and the lookahead's)");
    }
    {
      Held h = Held.start(out, opened, half, full, true);
      OpusTap.end(h.track);
      write(h.track, half, h.now + 10_000);
      h.pastTheEnd();
      h.gate.release(1000);
      waitFor(() -> count(out, h.track) >= 2, 10_000);
      List<short[]> got = h.mine.frames;
      check(got.size() == 2 && got.get(0)[480] == 0 && got.get(1)[0] == 1000, "a stop between two queued writes still ends the stream there");
    }
    {
      Held h = Held.start(out, opened, half, full, true);
      write(h.track, half, h.now + 10_000);
      OpusTap.release(h.track);
      h.pastTheEnd();
      h.gate.release(1000);
      waitFor(() -> h.mine.closed, 10_000);
      check(h.mine.closed && h.mine.frames.get(0)[959] == 1000, "a release behind a queued write: the write first, then the encoder is closed");
    }
    {
      // No second write of the other's: the track's own is taken first, before any idle check that would end the sound.
      Held h = Held.start(out, opened, half, full, false);
      h.pastTheEnd();
      write(h.track, half, h.now + 100_000);  // written once the first was long over
      h.gate.release(1000);
      waitFor(() -> count(out, h.track) >= 2, 10_000);
      List<String> got;
      synchronized (out) {
        got = out.stream().filter(l -> l.split(" ")[2].equals("" + h.track)).toList();
      }
      check(got.size() == 2 && time(got.get(0)) == h.now - 6500 && time(got.get(1)) == h.now + 100_000 - 6500 && h.mine.frames.get(0)[480] == 0,
          "a write that came after the sound had ended starts a stream of its own, however late it is taken");
    }
    {
      Held h = Held.start(out, opened, half, full, true);
      for (int i = 0; i < 8; i++) write(h.other, full, h.now + (i + 2) * 20_000);
      h.pastTheEnd();
      h.gate.release(2);  // its first two packets, no more
      boolean ended = waitFor(() -> count(out, h.track) >= 1 && count(out, h.other) >= 2, 10_000);
      check(ended && count(out, h.other) == 2, "a track with nothing queued ends though another's writes still wait ("
          + count(out, h.other) + " of 10 of them done)");
      h.gate.release(1000);
    }
  }

  public static void main(String[] args) {
    // The resampler on tones: exact timeline (output j at input j*rate/48000), unity gain, a clean signal.
    for (int rate : new int[] {44100, 22050, 16000, 32000, 96000, 44056}) {
      int frames = rate * 2;
      short[] in = tone(rate, 2, frames, 1000, 0);
      Resampler r = new Resampler(rate, 2);
      List<float[]> out = new ArrayList<>();
      java.util.Random rnd = new java.util.Random(rate);
      for (int off = 0; off < frames; ) {
        int n = Math.min(frames - off, 1 + rnd.nextInt(3000));
        r.push(java.util.Arrays.copyOfRange(in, off * 2, (off + n) * 2), n, f -> out.add(f.clone()));
        off += n;
      }
      r.drain(f -> out.add(f.clone()));
      double[] x = new double[48000];
      double worst = 0;
      for (int i = 0; i < x.length; i++) {
        x[i] = out.get(24000 + i)[0];
        double want = 12000 * Math.sin(2 * Math.PI * 1000 * (24000 + i) / 48000.0);
        worst = Math.max(worst, Math.abs(x[i] - want));
      }
      double snr = sinad(x, 1000);
      check(out.size() == (long) Math.ceil(frames * 48000.0 / rate) && snr > 85 && worst < 4,
          "resampling " + rate + " Hz: " + out.size() + " outputs, SINAD " + Math.round(snr) + " dB, at most " + Math.round(worst)
              + " off the tone at 48 kHz, in time");
    }

    // A 44.1 kHz stereo track written in uneven chunks whose times wander within 30 ms: one stream, packets 20 ms apart
    // from the first chunk's time less the lookahead, the samples continuous (no silence put in).
    Keeper k = new Keeper();
    List<String> lines = new ArrayList<>();
    OpusTap.Stream s = new OpusTap.Stream(7, 44100, 2, k, lines::add);
    long t0 = 1_800_000_000_000_000L, ns = 0;
    int written = 0;
    java.util.Random rnd = new java.util.Random(1);
    while (written < 44100) {
      int n = 200 + rnd.nextInt(2000);
      long jitter = rnd.nextInt(21) * 1000L - 10_000;  // +-10 ms: within 30 ms of each other
      s.add(new OpusTap.Chunk(7, 44100, 2, tone(44100, 2, n, 1000, written), n, t0 + written * 1_000_000L / 44100 + jitter), ns);
      written += n;
      ns += 5_000_000;
    }
    long first = time(lines.get(0));
    boolean steps = true;
    for (int i = 1; i < lines.size(); i++) steps &= time(lines.get(i)) - time(lines.get(i - 1)) == 20_000 || time(lines.get(i)) - time(lines.get(i - 1)) == 19_999;
    check(lines.size() == k.frames.size() && lines.size() == (int) (written * 48000L / 44100 / 960), "a packet per 20 ms frame (" + lines.size() + ")");
    check(lines.get(0).startsWith("o ") && lines.get(0).split(" ")[2].equals("7") && lines.get(0).split(" ")[3].equals("48000") && lines.get(0).split(" ")[4].equals("2"),
        "lines name the track, 48000 and the channels: " + lines.get(0));
    long firstChunkJitter;
    {
      java.util.Random again = new java.util.Random(1);
      again.nextInt(2000);
      firstChunkJitter = again.nextInt(21) * 1000L - 10_000;
    }
    check(first == t0 + firstChunkJitter - 6500, "the first packet's time is the first chunk's less the lookahead (" + (first - t0) + " us)");
    check(steps, "packets 20 ms apart while chunks' times wander within 30 ms");
    double[] x = new double[k.frames.size() * 960];
    for (int f = 0; f < k.frames.size(); f++) for (int i = 0; i < 960; i++) x[f * 960 + i] = k.frames.get(f)[i * 2];
    check(sinad(java.util.Arrays.copyOfRange(x, 960, x.length), 1000) > 80, "the frames are the tone, unbroken");

    // A jump of 100 ms (a pause, a flush): the times move by it, the samples go on.
    int before = lines.size();
    long expected = time(lines.get(before - 1)) + 20_000;
    int n = 4410;
    s.add(new OpusTap.Chunk(7, 44100, 2, tone(44100, 2, n, 1000, written), n, t0 + written * 1_000_000L / 44100 + 100_000), ns);
    written += n;
    long jump = time(lines.get(before)) - expected;
    check(Math.abs(jump - (100_000 - firstChunkJitter)) <= 2, "a 100 ms jump moves the next packet's time by it (" + jump / 1000 + " ms)");
    double[] y = new double[(k.frames.size() - 2) * 960];
    for (int f = 2; f < k.frames.size(); f++) for (int i = 0; i < 960; i++) y[(f - 2) * 960 + i] = k.frames.get(f)[i * 2];
    check(sinad(y, 1000) > 80, "and the samples go on without silence");

    // The end of a sound: not sent while the track writes, nor before what it wrote has played and END_US more (a Mac's
    // next burst comes up to 29 ms after that); then padded, and at most 20 + 40 + 6.5 ms after its time (the page has 120).
    long writtenEnd = s.writtenEnd();
    check(!s.partialDue(writtenEnd + 200_000, ns + 10_000_000), "a track that wrote 10 ms ago keeps its partial frame");
    check(!s.partialDue(writtenEnd + 30_000, ns + 100_000_000), "a stream 30 ms past the end of what it wrote waits");
    long dueAt = writtenEnd;
    while (!s.partialDue(dueAt, ns + 100_000_000) && dueAt < writtenEnd + 1_000_000) dueAt += 1000;
    check(dueAt == writtenEnd + 40_000, "it is due 40 ms past it, the track quiet (" + (dueAt - writtenEnd) / 1000 + " ms)");
    long partialTime = time(lines.get(lines.size() - 1)) + 20_000;
    check(dueAt - partialTime <= 66_500, "its partial frame then goes out " + (dueAt - partialTime) / 1000
        + " ms after its time (at most 66.5: a 40 ms link still leaves it within the page's 120)");
    int packets = lines.size();
    s.end();
    short[] padded = k.frames.get(packets);
    check(lines.size() >= packets + 1 && padded[padded.length - 1] == 0 && padded[padded.length - 2] == 0 && padded[20] != 0, "it goes out padded with silence");
    check(trailingZeros(k.frames, 2) >= 312 && lines.size() == packets + (trailingZeros(k.frames.subList(0, packets + 1), 2) >= 312 ? 1 : 2),
        "the sound's last samples are out of the encoder's lookahead (" + (lines.size() - packets) + " packets at the end)");
    check(!s.partialDue(Long.MAX_VALUE / 2, Long.MAX_VALUE / 2), "and the stream has ended");
    // The next chunk starts a stream of its own at its own time.
    int ended = lines.size();
    s.add(new OpusTap.Chunk(7, 44100, 2, tone(44100, 2, 44100, 1000, 0), 44100, t0 + 5_000_000), ns);
    check(time(lines.get(ended)) == t0 + 5_000_000 - 6500, "a new stream starts at its chunk's time");

    // 48 kHz mono needs no resampling: a packet per 960 samples, the samples as given.
    Keeper m = new Keeper();
    List<String> mono = new ArrayList<>();
    OpusTap.Stream sm = new OpusTap.Stream(8, 48000, 1, m, mono::add);
    short[] ramp = new short[9600];
    for (int i = 0; i < ramp.length; i++) ramp[i] = (short) i;
    sm.add(new OpusTap.Chunk(8, 48000, 1, ramp, ramp.length, t0), 0);
    check(mono.size() == 10 && m.frames.get(3)[5] == 3 * 960 + 5 && mono.get(0).split(" ")[4].equals("1"), "48 kHz mono is framed as given");

    // The end of a sound and the lookahead (312 samples): a sound ending on a frame boundary gets a frame of silence
    // after it, timed 20 ms on; one ending early in its last frame (the padding covers the lookahead) gets none; one
    // ending late in it gets one.
    sm.end();
    check(mono.size() == 11 && trailingZeros(m.frames, 1) == 960 && time(mono.get(10)) - time(mono.get(9)) == 20_000,
        "a sound ending on a frame boundary: a frame of silence flushes the lookahead");
    for (int[] c : new int[][] {{100, 1}, {648, 1}, {649, 2}, {900, 2}}) {
      Keeper e = new Keeper();
      List<String> got = new ArrayList<>();
      OpusTap.Stream se = new OpusTap.Stream(9, 48000, 1, e, got::add);
      short[] ones = new short[c[0]];
      java.util.Arrays.fill(ones, (short) 1000);
      se.add(new OpusTap.Chunk(9, 48000, 1, ones, ones.length, t0), 0);
      se.end();
      check(got.size() == c[1] && e.frames.get(0)[c[0] - 1] == 1000 && trailingZeros(e.frames, 1) >= 312,
          "a sound of " + c[0] + " samples ends in " + got.size() + " packet(s), its last sample before the lookahead's 312");
    }

    // ART mixes 10 ms at a time. An 80 ms stall between blocks while a voice has more buffered must not pad
    // the first half of the frame. The last block still has the ordinary 40 ms deadline.
    Keeper mixed = new Keeper();
    OpusTap.Stream voice = new OpusTap.Stream(11, 48000, 1, mixed, line -> {});
    short[] block = new short[480];
    java.util.Arrays.fill(block, (short) 123);
    voice.add(new OpusTap.Chunk(11, 48000, 1, block, 480, t0, true), 0);
    check(!voice.partialDue(t0 + 80_000, 80_000_000) && voice.untilDueNs(t0 + 80_000, 80_000_000) == 50_000_000
        && voice.partialDue(t0 + 130_000, 130_000_000), "a buffered voice stays open while the mixer catches up, up to the page's delay");
    voice.add(new OpusTap.Chunk(11, 48000, 1, block, 480, t0 + 10_000), 80_000_000);
    check(mixed.frames.size() == 1 && trailingZeros(mixed.frames, 1) == 0 && voice.partialDue(t0 + 110_000, 110_000_000),
        "the next block completes the frame and a drained voice ends as usual");

    // A released track: OpusTap.release before anything was encoded is a no-op (no thread started for it).
    OpusTap.release(123);
    boolean started = false;
    for (Thread t : Thread.getAllStackTraces().keySet()) started |= t.getName().equals("apksim-audio-opus");
    check(!started, "a release with no Opus listener starts nothing");

    // An encoder that fails (a native error, < 0): the stream fails rather than going on without packets.
    Failing bad = new Failing();
    OpusTap.Stream sf = new OpusTap.Stream(10, 48000, 1, bad, line -> {});
    boolean threw = false;
    try {
      sf.add(new OpusTap.Chunk(10, 48000, 1, new short[960], 960, t0), 0);
    } catch (IllegalStateException e) {
      threw = true;
    }
    check(threw, "an encoder's error fails its stream");

    // The thread, with stand-in encoders: what each track opened, in order.
    List<String> out = new ArrayList<>();
    OpusTap.output(line -> {
      synchronized (out) {
        out.add(line);
      }
    });
    List<Keeper> opened = java.util.Collections.synchronizedList(new ArrayList<>());
    java.util.concurrent.atomic.AtomicBoolean failNext = new java.util.concurrent.atomic.AtomicBoolean();
    java.util.concurrent.CountDownLatch gate = new java.util.concurrent.CountDownLatch(1);
    java.util.concurrent.atomic.AtomicBoolean blockNext = new java.util.concurrent.atomic.AtomicBoolean();
    OpusTap.opener = ch -> {
      if (blockNext.getAndSet(false)) {
        try {
          gate.await();
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
      }
      Keeper e = failNext.getAndSet(false) ? new Failing() : new Keeper();
      opened.add(e);
      return e;
    };
    long now = System.currentTimeMillis() * 1000L;

    // A failing encoder is dropped (closed, reported once) and the track's next chunk opens one that works.
    failNext.set(true);
    OpusTap.offer(new OpusTap.Chunk(20, 48000, 1, new short[960 * 3], 960 * 3, now));
    waitFor(() -> opened.size() == 1 && opened.get(0).closed, 2000);
    OpusTap.offer(new OpusTap.Chunk(20, 48000, 1, new short[960 * 3], 960 * 3, now + 60_000));
    waitFor(() -> count(out, 20) >= 3, 2000);
    check(opened.size() == 2 && opened.get(0).closed && OpusTap.failures() == 1 && count(out, 20) >= 3,
        "a failed encoder is closed (" + opened.get(0).closed + "), reported once (" + OpusTap.failures() + "), and the track goes on with a new one ("
            + count(out, 20) + " packets)");

    // A write that raced its track's release (queued after it): it opens no encoder for the released track.
    int before2 = opened.size();
    OpusTap.offer(new OpusTap.Chunk(21, 48000, 1, new short[960], 960, now));
    OpusTap.release(21);
    OpusTap.offer(new OpusTap.Chunk(21, 48000, 1, new short[960], 960, now + 20_000));
    OpusTap.offer(new OpusTap.Chunk(22, 48000, 1, new short[960], 960, now));  // a marker: everything before it has been taken
    waitFor(() -> count(out, 22) >= 1, 2000);
    check(opened.size() == before2 + 2 && opened.get(before2).closed, "a chunk of a released track opens no encoder ("
        + (opened.size() - before2 - 1) + " opened for it, 1 wanted)");

    // A release behind a full queue (one track's burst while the thread is busy) is never dropped.
    OpusTap.offer(new OpusTap.Chunk(23, 48000, 1, new short[960], 960, now));
    waitFor(() -> count(out, 23) >= 1, 2000);
    Keeper t23 = opened.get(opened.size() - 1);
    blockNext.set(true);
    OpusTap.offer(new OpusTap.Chunk(24, 48000, 1, new short[960], 960, now));  // the thread waits in its encoder's open
    waitFor(() -> opened.size() > 0 && Thread.getAllStackTraces().keySet().stream().anyMatch(t -> t.getName().equals("apksim-audio-opus")
        && t.getState() == Thread.State.WAITING), 2000);
    for (int i = 0; i < OpusTap.MAX_QUEUED + 200; i++) OpusTap.offer(new OpusTap.Chunk(25, 48000, 1, new short[48], 48, now + i * 1000L));
    OpusTap.release(23);
    gate.countDown();
    waitFor(() -> t23.closed, 5000);
    check(t23.closed, "a release behind " + OpusTap.MAX_QUEUED + " queued chunks still closes its track's encoder");

    slowNeighbour(out, opened);

    // OpusEncoder itself, where it loads (the Mac's AudioToolbox, the image's libopus): mono and stereo, closed twice,
    // used after closing.
    if (OpusEncoder.works()) {
      check(OpusEncoder.works(1) && OpusEncoder.works(2), "the encoder takes mono and stereo here");
      OpusEncoder e = OpusEncoder.open(2);
      int got = e.encode(new short[960 * 2], 0, new byte[1500]);
      e.close();
      e.close();
      int after = e.encode(new short[960 * 2], 0, new byte[1500]);
      check(got > 0 && after < 0, "an encoder closed twice is fine, and one used after closing answers an error (" + got + ", then " + after + ")");
    } else {
      System.out.println("skip: no Opus encoder here (work/runtime/libaudioenc): OpusEncoder's own checks");
    }
    System.exit(failed == 0 ? 0 : 1);
  }
}
