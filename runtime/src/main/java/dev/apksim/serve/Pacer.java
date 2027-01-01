package dev.apksim.serve;

/**
 * How fast the instance should encode for an H.264 tab that decodes slower than the app draws (issue 232). Each drop to
 * a keyframe is a freeze, and a keyframe is several times a delta, so dropping to one only makes a slow tab slower: the
 * relay instead tells the encoder `pace MS`, at most one new frame per MS, and the stream stays a valid chain at the
 * tab's rate. Pure state, with the clock passed in, so {@link PacerCheck} can drive it; the caller synchronizes.
 *
 * <ul>
 *   <li>A drop that repeats (a second within 2 s) or one under a pace already set asks for 1.15 times the tab's measured
 *       time per frame, at most 250 ms. One drop alone (a tab busy while its page starts) asks for nothing.
 *   <li>A drop under a pace that has had a second to take effect makes it a quarter slower: the estimate was too low.
 *   <li>After {@link #easeWaitNanos} without a drop the pace is tried 15% quicker (none once under 8 ms, the instance's
 *       own frame interval at 120 Hz). A drop during that trial puts back the pace that held and doubles the wait, to
 *       128 s at most, so a tab at its limit is probed ever more rarely instead of freezing every few seconds.
 *   <li>A tab that was slow and is quick again does not wait for those 8 s steps (issue 465: 20+ s to get from 23 fps
 *       back to the app's 30): once {@link #FAST_ACKS} acks since the pace last changed all came back well within it,
 *       the pace goes straight to what their latency allows (the slowest of them less the link's round trip, but no
 *       less than the link's round trip per window of frames, plus 15%; none under 8 ms), as a trial like the slow
 *       easing: a drop puts the pace back.
 * </ul>
 */
final class Pacer {
  static final long EASE_WAIT_NANOS = 8_000_000_000L;
  static final long MAX_EASE_WAIT_NANOS = 16 * EASE_WAIT_NANOS;
  private static final long REPEAT_NANOS = 2_000_000_000L;
  private static final long SETTLE_NANOS = 1_000_000_000L;
  static final int MAX_PACE_MS = 250;
  /** No ack for this long: the tab is stalled (held acks, a hung decoder), not slow (issue 401). */
  static final long STALL_NANOS = 2_000_000_000L;

  /** Acks that must all be quick, since the pace last changed, for a jump to a quicker one (issue 465). */
  static final int FAST_ACKS = 8;
  private static final long FAST_EASE_NANOS = 1_000_000_000L;

  /** Drops to a keyframe so far. */
  int keyDrops;
  /** The pace asked of the instance, ms between new frames (0: none). */
  int paceMs;
  long easeWaitNanos = EASE_WAIT_NANOS;
  /** A quicker pace is being tried; {@link #goodPaceMs} is the one before it. */
  boolean eased;
  int goodPaceMs;
  private long lastDropNanos;
  private long lastPaceNanos;

  /**
   * A frame arrived from the instance at now: may ease the pace after a quiet spell. Returns the pace to send the
   * instance, or -1 for no change.
   */
  int frame(long now) {
    if (paceMs <= 0 || now - lastDropNanos <= easeWaitNanos || now - lastPaceNanos <= easeWaitNanos) return -1;
    goodPaceMs = paceMs;
    eased = true;
    int quicker = paceMs * 85 / 100;
    paceMs = quicker <= 8 ? 0 : quicker;
    lastPaceNanos = now;
    fastAcks = 0;
    return paceMs;
  }

  /**
   * The relay dropped to a keyframe at now; tabFrameMs is what the tab takes per frame (-1 if not known yet). Returns
   * the pace to send the instance, or -1 for no change.
   */
  int dropped(long now, double tabFrameMs) {
    return dropped(now, tabFrameMs, UNKNOWN);
  }

  /** Not told when the oldest unacked frame was sent: only the last ack counts. */
  static final long UNKNOWN = Long.MIN_VALUE;
  /** No frame is in flight. */
  static final long NONE = -1;

  /** Whether the tab has acked nothing for {@link #STALL_NANOS} while a frame was owed that long. */
  boolean isStalled(long now, long oldestSentNanos) {
    long since = oldestSentNanos == UNKNOWN ? lastAckNanos : oldestSentNanos == NONE ? now : Math.max(lastAckNanos, oldestSentNanos);
    return lastAckNanos != 0 && now - since > STALL_NANOS;
  }

  /**
   * As above, with oldestSentNanos, when the oldest unacked frame was sent ({@link #NONE}: none in flight). The tab is
   * stalled when it has acked nothing for {@link #STALL_NANOS} while a frame has been owed that long: a still screen's
   * old last ack is not a stall (issue 401).
   */
  int dropped(long now, double tabFrameMs, long oldestSentNanos) {
    keyDrops++;
    if (isStalled(now, oldestSentNanos)) {
      // A tab that acks nothing says nothing about how fast it decodes: its drops must not slow the pace (issue 401).
      if (eased) {
        eased = false;
        paceMs = goodPaceMs;
        lastPaceNanos = now;
        fastAcks = 0;
        return paceMs;
      }
      return -1;
    }
    boolean repeated = paceMs > 0 || eased || (lastDropNanos != 0 && now - lastDropNanos < REPEAT_NANOS);
    lastDropNanos = now;
    if (eased) {
      eased = false;
      easeWaitNanos = Math.min(easeWaitNanos * 2, MAX_EASE_WAIT_NANOS);
      paceMs = goodPaceMs;
      lastPaceNanos = now;
      fastAcks = 0;
      return paceMs;
    }
    // Only from the tab's own measured rate: the app's frame interval says nothing about the tab.
    if (!repeated || tabFrameMs <= 0) return -1;
    double want = tabFrameMs * 1.15;
    if (paceMs > 0 && now - lastPaceNanos > SETTLE_NANOS) want = Math.max(want, paceMs * 1.25);
    int ms = (int) Math.min(MAX_PACE_MS, Math.ceil(want));
    if (ms <= paceMs) return -1;
    paceMs = ms;
    lastPaceNanos = now;
    fastAcks = 0;
    return ms;
  }

  /**
   * What a frame costs the path to the tab, in ms, or -1 before it is known: the larger of the tab's busy time per frame
   * (busyMs) and the link's, a window's worth of frames per ack round trip. On a link with delay and a fast tab the link
   * is the limit (200 ms with 4 in flight: 50 ms a frame); a slow decoder is its own. Before the first busy samples, a
   * window of one has the quickest recent ack round trip.
   */
  static double tabFrameMs(double busyMs, int window, double ackRttMs) {
    if (busyMs >= 0) return Math.max(busyMs, ackRttMs > 0 && window > 0 ? ackRttMs / window : 0);
    return window <= 1 ? ackRttMs : -1;
  }

  /**
   * The tab's busy time per frame, ms: a ring of the last {@link #SAMPLES}, whose mean is used ({@link #busyMs}). A
   * frame's work begins at the later of the previous ack and its own arrival (sent plus the link's round trip, the quickest ping,
   * which a tab answers without waiting for its decoder), so neither the app's idle time nor the link's delay counts.
   * Timing every gap between acks while a frame was in flight took, on a 200 ms link where a frame nearly always is,
   * the app's own frame interval (a still screen's ~140 ms) for the tab's time.
   */
  private static final int SAMPLES = 16;
  private final double[] busy = new double[SAMPLES];
  private int busyCount;
  private long lastAckNanos;
  /** When acks came back after a stall: frames sent before it are not sampled. */
  private long resumedNanos;

  /**
   * An ack arrived at now for a frame sent at sentNanos, on a link whose round trip is linkMs (-1: not known yet).
   * The first ack after a stall (nothing acked for {@link #STALL_NANOS}, and this frame owed that long: a still screen
   * sends nothing) starts the tab again from no pace, trial or backoff; neither that gap nor the acks of the other
   * frames sent before it (they come in a burst) are busy time. Returns the pace to send the instance (0), or -1 for
   * no change. No window cap: the quick-ack easing has no floor from the link. Only {@code PacerCheck} calls this form
   * (Session passes the cap); it still subtracts the link's round trip, so it is not the easing before the cap existed.
   */
  int acked(long now, long sentNanos, double linkMs) {
    return acked(now, sentNanos, linkMs, 0);
  }

  /**
   * As above, on a link that carries at most windowCap frames in flight (`--in-flight`; 0: not known): such a link
   * carries a frame per linkMs / windowCap at best, which is a floor for the quick-ack easing.
   */
  int acked(long now, long sentNanos, double linkMs, int windowCap) {
    if (sentNanos < resumedNanos) {
      lastAckNanos = now;
      return -1;
    }
    if (lastAckNanos != 0 && now - lastAckNanos > STALL_NANOS && now - sentNanos > STALL_NANOS) {
      int ask = paceMs > 0 || eased ? 0 : -1;
      paceMs = 0;
      eased = false;
      goodPaceMs = 0;
      easeWaitNanos = EASE_WAIT_NANOS;
      lastDropNanos = 0;
      lastPaceNanos = 0;
      fastAcks = 0;
      lastAckNanos = resumedNanos = now;
      return ask;
    }
    long arrived = sentNanos + (linkMs > 0 ? (long) (linkMs * 1e6) : 0);
    busy[busyCount++ % SAMPLES] = Math.max(0, now - Math.max(lastAckNanos, arrived)) / 1e6;
    lastAckNanos = now;
    // Less the link's round trip, which is not the tab's time per frame (frames overlap on the link): counted, it kept
    // any pace under 1.15 round trips (173 ms on a 150 ms link), so a ~30 ms pace held such a link at ~33 fps.
    // But a link whose window is full is itself the limit, a round trip per window of frames: once paced there, acks
    // come back a link's round trip plus ~1 ms, and with no floor the pace went to 0, the frames overflowed, dropped to
    // a keyframe and cut the bit rate, again at every trial (--in-flight 4 at 200 ms, or 24 at 300 ms).
    double floorMs = linkMs > 0 && windowCap > 0 ? linkMs / windowCap : 0;
    return fastEase(now, Math.max(0, now - arrived), floorMs);
  }

  /**
   * Latest ack latencies (sent to acked, less the link's round trip when known, ns) since the pace last changed, newest
   * at {@code fastAcks % FAST_ACKS}.
   */
  private final long[] ackLatency = new long[FAST_ACKS];
  private int fastAcks;

  /**
   * After an ack with the given latency: the quicker pace the recent acks allow, never under floorMs (the link's own
   * time per frame), or -1 for no change.
   */
  private int fastEase(long now, long latencyNanos, double floorMs) {
    if (paceMs <= 0) return -1;
    ackLatency[fastAcks++ % FAST_ACKS] = latencyNanos;
    if (fastAcks >= 2 * FAST_ACKS) fastAcks = FAST_ACKS + fastAcks % FAST_ACKS;
    // Each failed trial doubles this wait with the slow easing's (1 s, 2 s, ... 16 s): a tab that is quick only while
    // paced must not be sent back into drops every second.
    long wait = FAST_EASE_NANOS * (easeWaitNanos / EASE_WAIT_NANOS);
    if (fastAcks < FAST_ACKS || now - lastPaceNanos < wait || now - lastDropNanos < wait) return -1;
    long worst = 0;
    for (long l : ackLatency) worst = Math.max(worst, l);
    // Conservative: frames overlap in a window of two or more, so a frame per latency is slower than the tab can go.
    int want = (int) Math.ceil(Math.max(worst / 1e6, floorMs) * 1.15);
    if (want >= paceMs * 85 / 100) return -1;
    // A trial only just begun keeps the pace that held as its way back; one that has lasted is the pace that holds.
    if (!eased || now - lastPaceNanos > easeWaitNanos) goodPaceMs = paceMs;
    eased = true;
    paceMs = want <= 8 ? 0 : want;
    lastPaceNanos = now;
    fastAcks = 0;
    return paceMs;
  }

  /**
   * The mean of the recent busy times in ms without the longest, or -1 before there are 4. One late ack (a decoder
   * starting) says nothing of the tab's rate, and a drag that begins after a handful of frames was paced by it: 800 ms
   * late among 6 acks, 154 ms a frame on a link that carries one per 50 (issue 1807).
   */
  double busyMs() {
    int n = Math.min(busyCount, SAMPLES);
    if (n < 4) return -1;
    double sum = 0, longest = 0;
    for (int i = 0; i < n; i++) {
      sum += busy[i];
      longest = Math.max(longest, busy[i]);
    }
    return (sum - longest) / (n - 1);
  }
}
