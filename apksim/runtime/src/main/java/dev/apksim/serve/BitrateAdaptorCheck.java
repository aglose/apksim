package dev.apksim.serve;

/** Checks {@link BitrateAdaptor} on a simulated clock (run by {@code scripts/check-bitrate.sh}). */
public final class BitrateAdaptorCheck {
  private static final long MS = 1_000_000L;
  private static final long S = 1_000_000_000L;
  private static final long BUDGET = 1 << 20;

  private static void check(boolean cond, String what) {
    if (!cond) throw new AssertionError("FAIL: " + what);
  }

  private static int ack(BitrateAdaptor a, long now, long ackMs, double pingRttMs, long inFlightBytes, int paceMs) {
    return a.acked(now, now - ackMs * MS, pingRttMs, inFlightBytes, BUDGET, paceMs);
  }

  public static void main(String[] args) {
    // 1. Healthy link ramps smoothly from 4000 to 16000 kbps.
    BitrateAdaptor a = new BitrateAdaptor(4000);
    check(a.kbps() == 4000, "starts at 4000");
    long t = S;
    int last = 4000;
    int steps = 0;
    for (int i = 0; i < 120; i++, t += 100 * MS) {
      int r = ack(a, t, 20, 12, 40_000, 0);
      if (r > 0) {
        check(r > last, "ramped up from " + last + " to " + r);
        last = r;
        steps++;
      }
    }
    check(a.kbps() == 16_000 && steps == 4, "reaches 16000 in 4 steps (got " + a.kbps() + ", " + steps + ")");

    // 2. Queuing delay steps down before drops, respecting cooldown, down to floor 1000.
    BitrateAdaptor b = new BitrateAdaptor(4000);
    t = S;
    check(ack(b, t, 20, 15, 20_000, 0) == -1, "initial healthy ack");
    for (int i = 0; i < 3; i++) {
      t += 50 * MS;
      check(ack(b, t, 150, 15, 20_000, 0) == -1, "3 congested acks not enough yet");
    }
    t += 50 * MS;
    check(ack(b, t, 150, 15, 20_000, 0) == 2500, "4th congested ack steps down 4000 -> 2500");
    // Inside 1s cooldown: no immediate second drop.
    for (int i = 0; i < 6; i++) {
      t += 50 * MS;
      check(ack(b, t, 150, 15, 20_000, 0) == -1, "cooldown holds during 1s");
    }
    t += S;
    check(ack(b, t, 150, 15, 20_000, 0) == 1500, "steps down to 1500 after cooldown");
    t += S;
    for (int i = 0; i < 3; i++, t += 50 * MS) check(ack(b, t, 150, 15, 20_000, 0) == -1, "building badAcks");
    check(ack(b, t, 150, 15, 20_000, 0) == 1000, "reaches 1000 floor");
    t += 2 * S;
    for (int i = 0; i < 5; i++, t += 50 * MS) check(ack(b, t, 150, 15, 20_000, 0) == -1, "stays at floor");

    // 3. Byte-budget pressure (> 75%) also steps down even when ackMs is modest.
    BitrateAdaptor c = new BitrateAdaptor(8000);
    t = S;
    int byteDrop = -1;
    for (int i = 0; i < 4; i++, t += 50 * MS) byteDrop = ack(c, t, 30, 15, BUDGET * 4 / 5, 0);
    check(byteDrop == 6000, "byte budget pressure steps down 8000 -> 6000 (got " + byteDrop + ")");

    // 4. Non-stalled drop steps down 2 rungs; stalled drop and stall-burst acks do not step down.
    BitrateAdaptor d = new BitrateAdaptor(12_000);
    t = S;
    check(d.dropped(t, true) == -1 && d.kbps() == 12_000, "stalled drop ignored");
    long stallSent0 = t;
    long resumeAt = t + 2050 * MS;
    check(d.acked(resumeAt, stallSent0, 15, 0, BUDGET, 0) == -1 && d.kbps() == 12_000, "stall ack ignored");
    // Burst of 5 frames sent 20-100 ms after stallSent0 arrive right after resumeAt with ackMs ~1950 < 2000: must be ignored.
    for (int i = 1; i <= 5; i++) {
      long sent = stallSent0 + i * 20 * MS;
      check(d.acked(resumeAt + i * MS, sent, 15, 0, BUDGET, 0) == -1, "post-stall burst ack ignored");
    }
    check(d.kbps() == 12_000, "post-stall burst kept bitrate at 12000");
    check(d.dropped(resumeAt + S, false) == 6000, "non-stalled drop steps down 2 rungs 12000 -> 6000");

    // 5. Pacing active blocks ramp-up.
    BitrateAdaptor e = new BitrateAdaptor(4000);
    t = S;
    for (int i = 0; i < 60; i++, t += 100 * MS) {
      check(ack(e, t, 20, 12, 20_000, 25) == -1, "no ramp-up while paced");
    }

    // 6. Drop 300 ms after a failed probe steps down immediately (not blocked by 1 s down-cooldown) and doubles up-wait.
    BitrateAdaptor f = new BitrateAdaptor(4000);
    t = S;
    int up = -1;
    for (int i = 0; i < 30 && up < 0; i++, t += 100 * MS) up = ack(f, t, 20, 12, 20_000, 0);
    check(up == 6000, "first probe to 6000");
    t += 300 * MS;  // well inside 1s: must still step down immediately after a failed step-up probe
    check(f.dropped(t, false) == 2500, "immediate drop 300 ms after probe drops 2 rungs and doubles wait");
    long dropAt = t;
    // 2.5s of healthy acks is NOT enough now (upWaitNanos doubled to 4s).
    for (int i = 0; i < 25; i++, t += 100 * MS) {
      check(ack(f, t, 20, 12, 20_000, 0) == -1, "backed-off wait blocks early probe at " + (t - dropAt) / MS + " ms");
    }
    // Past 4s: probes up again.
    int recovered = -1;
    for (int i = 0; i < 25 && recovered < 0; i++, t += 100 * MS) {
      recovered = ack(f, t, 20, 12, 20_000, 0);
    }
    check(recovered == 4000, "recovers after doubled wait (got " + recovered + ")");

    System.out.println("BitrateAdaptorCheck: ok");
  }
}
