package dev.apksim.serve;

/** Checks {@link BitrateAdaptor} on a simulated clock (run by {@code scripts/check-bitrate.sh}). */
public final class BitrateAdaptorCheck {
  private static final long MS = 1_000_000L;
  private static final long S = 1_000_000_000L;
  private static final long BUDGET = 1 << 20;

  private static void check(boolean cond, String what) {
    if (!cond) throw new AssertionError("FAIL: " + what);
  }

  public static void main(String[] args) {
    // 1. Healthy link ramps smoothly from 4000 to 16000 kbps.
    BitrateAdaptor a = new BitrateAdaptor(4000);
    check(a.kbps() == 4000, "starts at 4000");
    long t = S;
    int last = 4000;
    int steps = 0;
    for (int i = 0; i < 120; i++, t += 100 * MS) {
      int r = a.acked(t, 20, 12, 40_000, BUDGET, 0);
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
    check(b.acked(t, 20, 15, 20_000, BUDGET, 0) == -1, "initial healthy ack");
    for (int i = 0; i < 3; i++) {
      t += 50 * MS;
      check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == -1, "3 congested acks not enough yet");
    }
    t += 50 * MS;
    check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == 2500, "4th congested ack steps down 4000 -> 2500");
    // Inside 1s cooldown: no immediate second drop.
    for (int i = 0; i < 6; i++) {
      t += 50 * MS;
      check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == -1, "cooldown holds during 1s");
    }
    t += S;
    check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == 1500, "steps down to 1500 after cooldown");
    t += S;
    for (int i = 0; i < 3; i++, t += 50 * MS) check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == -1, "building badAcks");
    check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == 1000, "reaches 1000 floor");
    t += 2 * S;
    for (int i = 0; i < 5; i++, t += 50 * MS) check(b.acked(t, 150, 15, 20_000, BUDGET, 0) == -1, "stays at floor");

    // 3. Byte-budget pressure (> 75%) also steps down even when ackMs is modest.
    BitrateAdaptor c = new BitrateAdaptor(8000);
    t = S;
    int byteDrop = -1;
    for (int i = 0; i < 4; i++, t += 50 * MS) byteDrop = c.acked(t, 30, 15, BUDGET * 4 / 5, BUDGET, 0);
    check(byteDrop == 6000, "byte budget pressure steps down 8000 -> 6000 (got " + byteDrop + ")");

    // 4. Non-stalled drop steps down 2 rungs; stalled drop does nothing; stall ack (>2s) ignored.
    BitrateAdaptor d = new BitrateAdaptor(12_000);
    t = S;
    check(d.dropped(t, true) == -1 && d.kbps() == 12_000, "stalled drop ignored");
    check(d.acked(t + 3 * S, 2500, 15, 0, BUDGET, 0) == -1 && d.kbps() == 12_000, "stall ack ignored");
    check(d.dropped(t + 4 * S, false) == 6000, "non-stalled drop steps down 2 rungs 12000 -> 6000");

    // 5. Pacing active blocks ramp-up.
    BitrateAdaptor e = new BitrateAdaptor(4000);
    t = S;
    for (int i = 0; i < 60; i++, t += 100 * MS) {
      check(e.acked(t, 20, 12, 20_000, BUDGET, 25) == -1, "no ramp-up while paced");
    }

    // 6. Failed probe doubles up-wait backoff so it doesn't oscillate every 2s.
    BitrateAdaptor f = new BitrateAdaptor(4000);
    t = S;
    int up = -1;
    for (int i = 0; i < 30 && up < 0; i++, t += 100 * MS) up = f.acked(t, 20, 12, 20_000, BUDGET, 0);
    check(up == 6000, "first probe to 6000");
    t += 1500 * MS;  // within PROBE_WINDOW_NANOS (5s) and past DOWN_COOLDOWN_NANOS (1s)
    check(f.dropped(t, false) == 2500, "drop during probe window drops 2 rungs and doubles wait");
    long dropAt = t;
    // 2.5s of healthy acks is NOT enough now (upWaitNanos doubled to 4s).
    for (int i = 0; i < 25; i++, t += 100 * MS) {
      check(f.acked(t, 20, 12, 20_000, BUDGET, 0) == -1, "backed-off wait blocks early probe at " + (t - dropAt) / MS + " ms");
    }
    // Past 4s: probes up again.
    int recovered = -1;
    for (int i = 0; i < 25 && recovered < 0; i++, t += 100 * MS) {
      recovered = f.acked(t, 20, 12, 20_000, BUDGET, 0);
    }
    check(recovered == 4000, "recovers after doubled wait (got " + recovered + ")");

    System.out.println("BitrateAdaptorCheck: ok");
  }
}
