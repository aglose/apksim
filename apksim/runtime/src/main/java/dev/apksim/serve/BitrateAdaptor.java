package dev.apksim.serve;

/**
 * Adapts an H.264 stream's bit rate to the link between serve and its browser tab (Phase 2B of
 * docs/linux-stream-quality-plan.md). Pure state with the clock passed in, as {@link Pacer} is, so
 * {@link BitrateAdaptorCheck} can drive it; the caller synchronizes.
 *
 * <ul>
 *   <li>Starts at the rung nearest the initial bit rate (4000 kbps by default on serve) and steps up one rung along
 *       {@link #LADDER} after sustained healthy acknowledgements (no pacing, low queuing delay, byte budget under half),
 *       reaching 16 Mbps on a fast link without forcing keyframes.
 *   <li>Steps down one rung on sustained queuing delay or byte-budget pressure—before {@link Pacer} has to slash frame
 *       rate—and down two rungs on a non-stalled drop to a keyframe.
 *   <li>Doubles the wait before the next step-up when a probe is followed by congestion or a drop within
 *       {@link #PROBE_WINDOW_NANOS}, and halves that backoff once a probe holds past the window.
 * </ul>
 */
final class BitrateAdaptor {
  static final int[] LADDER = {1000, 1500, 2500, 4000, 6000, 8000, 12_000, 16_000};
  static final long UP_WAIT_NANOS = 2_000_000_000L;
  static final long MAX_UP_WAIT_NANOS = 32_000_000_000L;
  static final long DOWN_COOLDOWN_NANOS = 1_000_000_000L;
  static final long PROBE_WINDOW_NANOS = 5_000_000_000L;
  static final int UP_ACKS = 12;
  static final int DOWN_ACKS = 4;
  private static final double STALL_MS = 2000.0;

  private int rung;
  private long upWaitNanos = UP_WAIT_NANOS;
  private long firstAckNanos;
  private long lastChangeNanos;
  private long lastUpNanos;
  private long lastDownNanos;
  private long resumedNanos;
  private int goodAcks;
  private int badAcks;

  BitrateAdaptor(int initialKbps) {
    int best = 0;
    for (int i = 1; i < LADDER.length; i++) {
      if (Math.abs(LADDER[i] - initialKbps) < Math.abs(LADDER[best] - initialKbps)) best = i;
    }
    rung = best;
  }

  /** The current target bit rate in kbps. */
  int kbps() {
    return LADDER[rung];
  }

  /**
   * An H.264 frame sent at {@code sentNanos} was acknowledged at {@code now}. Returns the new bit rate in kbps to send
   * the instance, or -1 for no change.
   */
  int acked(long now, long sentNanos, double pingRttMs, long inFlightBytes, long inFlightBudget, int paceMs) {
    if (sentNanos < resumedNanos) return -1;
    double ackMs = (now - sentNanos) / 1e6;
    if (ackMs > STALL_MS) {
      goodAcks = 0;
      badAcks = 0;
      resumedNanos = now;
      return -1;
    }
    if (firstAckNanos == 0) firstAckNanos = now;
    if (lastUpNanos != 0 && now - lastUpNanos >= PROBE_WINDOW_NANOS && upWaitNanos > UP_WAIT_NANOS) {
      upWaitNanos = Math.max(UP_WAIT_NANOS, upWaitNanos / 2);
      lastUpNanos = 0;
    }
    boolean congested = (inFlightBudget > 0 && inFlightBytes > inFlightBudget * 3 / 4)
        || (pingRttMs > 0 ? ackMs > Math.max(pingRttMs * 2.5, pingRttMs + 80) : ackMs > 120);
    if (congested) {
      goodAcks = 0;
      if (++badAcks >= DOWN_ACKS && rung > 0
          && (lastDownNanos == 0 || now - lastDownNanos >= DOWN_COOLDOWN_NANOS)) {
        backoffIfProbing(now);
        rung--;
        badAcks = 0;
        lastChangeNanos = now;
        lastDownNanos = now;
        return LADDER[rung];
      }
      return -1;
    }
    badAcks = 0;
    boolean healthy = paceMs == 0
        && (inFlightBudget <= 0 || inFlightBytes < inFlightBudget / 2)
        && (pingRttMs > 0 ? ackMs <= pingRttMs + 40 : ackMs <= 50);
    if (!healthy) {
      goodAcks = 0;
      return -1;
    }
    goodAcks++;
    long since = lastChangeNanos != 0 ? now - lastChangeNanos : now - firstAckNanos;
    if (rung < LADDER.length - 1 && goodAcks >= UP_ACKS && since >= upWaitNanos) {
      rung++;
      goodAcks = 0;
      lastChangeNanos = now;
      lastUpNanos = now;
      return LADDER[rung];
    }
    return -1;
  }

  /**
   * The relay dropped to a keyframe at {@code now}. Stalled tabs (nothing acked for {@link Pacer#STALL_NANOS}) do not
   * lower the bit rate. Returns the new bit rate in kbps, or -1 for no change.
   */
  int dropped(long now, boolean stalled) {
    if (stalled) return -1;
    goodAcks = 0;
    badAcks = 0;
    backoffIfProbing(now);
    if (rung > 0 && (lastDownNanos == 0 || now - lastDownNanos >= DOWN_COOLDOWN_NANOS)) {
      rung = Math.max(0, rung - 2);
      lastChangeNanos = now;
      lastDownNanos = now;
      return LADDER[rung];
    }
    return -1;
  }

  private void backoffIfProbing(long now) {
    if (lastUpNanos != 0 && now - lastUpNanos < PROBE_WINDOW_NANOS) {
      upWaitNanos = Math.min(upWaitNanos * 2, MAX_UP_WAIT_NANOS);
      lastUpNanos = 0;
    }
  }
}
