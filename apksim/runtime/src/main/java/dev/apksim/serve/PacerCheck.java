package dev.apksim.serve;

/**
 * Checks {@link Pacer} on a simulated clock (scripts/check-pacer.sh, CI), the jump to a quicker pace on quick acks included: a slow tab gets a pace from its measured rate,
 * one drop alone gets none, one late ack sets no slower pace, a too-low pace is raised, easing after a quiet spell, a failed
 * trial restoring the pace that
 * held with a doubling wait (capped), the one-frame window's round-trip fallback, the app's idle time and the link's delay
 * kept out of the tab's busy time, and a link with delay limiting a frame to its round trip per window. Exits 1 if any
 * check fails.
 */
public final class PacerCheck {
  private static int failures;
  private static final long S = 1_000_000_000L;
  private static final long MS = 1_000_000L;

  private PacerCheck() {}

  public static void main(String[] args) {
    oneDropAlone();
    repeatedDrops();
    raisedWhenTooLow();
    easingAndBackoff();
    fastRecovery();
    fastRecoveryOverALink();
    fastEaseFloorOnAFullWindow(4, 200);
    fastEaseFloorOnAFullWindow(24, 300);
    easedToNothing();
    oneFrameWindow();
    ackGapIgnoresIdle();
    burstyAcks();
    oneLateAck();
    ackGapIgnoresTheLink();
    stalledTab();
    if (failures > 0) {
      System.out.println(failures + " pacer check(s) failed");
      System.exit(1);
    }
    System.out.println("pacer checks passed");
  }

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static void oneDropAlone() {
    Pacer p = new Pacer();
    check(p.dropped(10 * S, 40) == -1 && p.paceMs == 0, "one drop alone sets no pace");
    check(p.dropped(13 * S, 40) == -1 && p.paceMs == 0, "nor does another 3 s later");
    check(p.keyDrops == 2, "both drops are counted");
  }

  private static void repeatedDrops() {
    Pacer p = new Pacer();
    p.dropped(10 * S, -1);
    check(p.dropped(10 * S + 500 * MS, -1) == -1, "repeated drops with no measured tab rate set no pace");
    check(p.dropped(11 * S, 40) == 46 && p.paceMs == 46, "repeated drops ask for 1.15x the tab's 40 ms (46)");
    check(p.dropped(11 * S + 200 * MS, 40) == -1, "a drop before the pace took effect asks for no more");
    Pacer q = new Pacer();
    q.dropped(10 * S, 900);
    check(q.dropped(10 * S + 100 * MS, 900) == Pacer.MAX_PACE_MS, "the pace is at most 250 ms");
  }

  private static void raisedWhenTooLow() {
    Pacer p = new Pacer();
    p.dropped(10 * S, 40);
    p.dropped(10 * S + 100 * MS, 40);  // pace 46
    check(p.dropped(12 * S, 40) == 58 && p.paceMs == 58, "a drop under a settled pace makes it a quarter slower (46 -> 58)");
  }

  private static void easingAndBackoff() {
    Pacer p = new Pacer();
    p.dropped(10 * S, 40);
    p.dropped(10 * S + 100 * MS, 40);  // pace 46 at 10.1 s
    check(p.frame(17 * S) == -1, "no easing before 8 s without a drop");
    check(p.frame(19 * S) == 39 && p.eased && p.goodPaceMs == 46, "after 8 s quiet, a trial 15% quicker (46 -> 39)");
    check(p.frame(20 * S) == -1, "one trial at a time");
    check(p.dropped(21 * S, 40) == 46 && !p.eased, "a drop during the trial puts back the pace that held (46)");
    check(p.easeWaitNanos == 16 * S, "and doubles the wait before the next trial (16 s)");
    check(p.frame(30 * S) == -1 && p.frame(38 * S) == 39, "the next trial waits 16 s");
    long t = 38 * S;
    for (int i = 0; i < 6; i++) {
      p.dropped(t + S, 40);  // the trial fails
      t += 2 * S + p.easeWaitNanos;
      p.frame(t);
    }
    check(p.easeWaitNanos == Pacer.MAX_EASE_WAIT_NANOS, "the wait stops doubling at 128 s");
  }

  private static void fastRecovery() {
    // Issue 465: a tab slow for a while (acks 80 ms late) gets a pace; once it acks at once the pace goes at once, not in
    // 15% steps 8 s apart.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int i = 1; i <= 10; i++) p.acked(t + i * 80 * MS, t + (i - 1) * 80 * MS + 40 * MS, -1);
    p.dropped(t + S, 80);
    check(p.dropped(t + S + 100 * MS, 80) == 92, "a slow tab's pace (92)");
    long n = t + 3 * S;
    int ask = -1;
    for (int i = 0; i < Pacer.FAST_ACKS - 1; i++) {
      ask = p.acked(n + i * 33 * MS + 3 * MS, n + i * 33 * MS, -1);
      check(ask == -1, "fewer than " + Pacer.FAST_ACKS + " quick acks ask for nothing");
    }
    ask = p.acked(n + 7 * 33 * MS + 3 * MS, n + 7 * 33 * MS, -1);
    check(ask == 0 && p.paceMs == 0 && p.eased, "then quick acks drop the pace at once (" + ask + ")");
    check(p.dropped(n + 10 * S, 40) == 92 && !p.eased, "and a drop in that trial restores it");
    // A tab acking in 60 ms with a pace of 92 may go to 70 (60 x 1.15), not to nothing.
    Pacer q = new Pacer();
    for (int i = 1; i <= 10; i++) q.acked(t + i * 80 * MS, t + (i - 1) * 80 * MS + 40 * MS, -1);
    q.dropped(t + S, 80);
    q.dropped(t + S + 100 * MS, 80);
    int a = -1;
    for (int i = 0; i < Pacer.FAST_ACKS; i++) a = q.acked(n + i * 90 * MS + 60 * MS, n + i * 90 * MS, -1);
    check(a == 69 && q.paceMs == 69, "acks of 60 ms give a pace of 69 (" + a + ")");
    // After a slow easing step (eased set, pace 78) quick acks still jump.
    Pacer e = new Pacer();
    for (int i = 1; i <= 10; i++) e.acked(t + i * 80 * MS, t + (i - 1) * 80 * MS + 40 * MS, -1);
    e.dropped(t + S, 80);
    e.dropped(t + S + 100 * MS, 80);
    e.frame(t + 20 * S);
    int b = -1;
    for (int i = 0; i < Pacer.FAST_ACKS; i++) b = e.acked(t + 22 * S + i * 33 * MS + 3 * MS, t + 22 * S + i * 33 * MS, -1);
    check(b == 0 && e.goodPaceMs == 92, "quick acks jump even during a slow trial, keeping its way back (" + b + ")");
    // A failed jump doubles the wait before the next: quick acks 1.5 s after the drop ask for nothing, 2.5 s after do.
    long d = t + 23 * S;
    check(e.dropped(d, 40) == 92, "a drop in the jump's trial restores 92");
    for (int i = 0; i < Pacer.FAST_ACKS; i++) b = e.acked(d + 1500 * MS + i * MS + 3 * MS, d + 1500 * MS + i * MS, -1);
    check(b == -1 && e.paceMs == 92, "after a failed jump, quick acks within 2 s of the drop keep the pace");
    b = e.acked(d + 2500 * MS + 3 * MS, d + 2500 * MS, -1);
    check(b == 0 && e.paceMs == 0, "and jump again once 2 s have passed (" + b + ")");
    // Acks that are not all quick change nothing.
    Pacer r = new Pacer();
    for (int i = 1; i <= 10; i++) r.acked(t + i * 80 * MS, t + (i - 1) * 80 * MS + 40 * MS, -1);
    r.dropped(t + S, 80);
    r.dropped(t + S + 100 * MS, 80);
    for (int i = 0; i < 12; i++) r.acked(n + i * 90 * MS + (i == 5 ? 90 : 3) * MS, n + i * 90 * MS, -1);
    check(r.paceMs == 92, "a slow ack among the last eight keeps the pace (" + r.paceMs + ")");
  }

  private static void fastRecoveryOverALink() {
    // A 150 ms link (serve-and-beam.md "Internet links and warm standbys on Linux"): a transient drop sets a ~30 ms
    // pace; then the tab acks every frame 3 ms after it arrives. Counting the link's round trip in the ack latency
    // (153 ms x 1.15 = 176) never released a pace under 176 ms, which held a 120 fps drag at ~33 fps; less the link,
    // the acks allow no pace at all, and a window of 24 carries a frame per 6.25 ms, under the 8 ms that is no pace.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int i = 1; i <= 10; i++) p.acked(t + i * 30 * MS + 150 * MS, t + (i - 1) * 30 * MS, 150);
    p.dropped(t + S, 26);
    check(p.dropped(t + S + 100 * MS, 26) == 30, "a pace on a 150 ms link (30)");
    long n = t + 3 * S;
    int ask = -1;
    for (int i = 0; i < Pacer.FAST_ACKS; i++) ask = p.acked(n + i * 8 * MS + 153 * MS, n + i * 8 * MS, 150, 24);
    check(ask == 0 && p.paceMs == 0 && p.eased, "quick acks on a 150 ms link, 24 in flight, release it (" + ask + ")");
    // The link's round trip not known yet: the latency is the whole ack round trip, as before.
    Pacer q = new Pacer();
    for (int i = 1; i <= 10; i++) q.acked(t + i * 30 * MS + 150 * MS, t + (i - 1) * 30 * MS, -1);
    q.dropped(t + S, 26);
    q.dropped(t + S + 100 * MS, 26);
    for (int i = 0; i < Pacer.FAST_ACKS; i++) ask = q.acked(n + i * 8 * MS + 153 * MS, n + i * 8 * MS, -1);
    check(ask == -1 && q.paceMs == 30, "without a ping round trip the same acks keep the pace (" + ask + ")");
  }

  private static void fastEaseFloorOnAFullWindow(int cap, int linkMs) {
    // A link whose window is the limit (cap frames per round trip) and a tab that decodes at once: paced at a round trip
    // per window, acks come back a round trip plus 1 ms. Less the link that is 1 ms, and with no floor the pace went to
    // nothing at every trial (1, 2, 4, 8, 16 s), overflowing what waits into a drop to a keyframe and a bit rate cut.
    long t = 100 * S;
    String link = linkMs + " ms link, " + cap + " in flight";
    for (int capped = 0; capped < 2; capped++) {
      Pacer p = new Pacer();
      for (int round = 1; round <= 6; round++) {
        for (int k = 0; k < cap; k++) {
          long now = t + round * linkMs * MS + k * MS;
          p.acked(now, now - linkMs * MS, linkMs, cap);
        }
      }
      double frame = Pacer.tabFrameMs(p.busyMs(), cap, linkMs + 1);
      p.dropped(t + 2 * S, frame);
      int pace = p.dropped(t + 2 * S + 100 * MS, frame);
      check(pace > 0 && pace == (int) Math.ceil(frame * 1.15), "a " + link + ": a pace of a round trip per window (" + pace + ")");
      long n = t + 4 * S;
      int ask = -1;
      for (int i = 0; i < Pacer.FAST_ACKS; i++) {
        long sent = n + i * pace * MS;
        ask = capped == 1 ? p.acked(sent + (linkMs + 1) * MS, sent, linkMs, cap) : p.acked(sent + (linkMs + 1) * MS, sent, linkMs);
      }
      if (capped == 1) {
        check(ask == -1 && p.paceMs == pace, "a " + link + ": acks a round trip plus 1 ms keep that pace (" + ask + ")");
      } else {
        check(ask == 0 && p.paceMs == 0, "a " + link + ", the cap not given: the same acks drop the pace (" + ask + ")");
      }
    }
  }

  private static void easedToNothing() {
    Pacer p = new Pacer();
    p.dropped(10 * S, 8);
    p.dropped(10 * S + 100 * MS, 8);  // pace 10
    check(p.paceMs == 10, "a fast tab's pace (10)");
    check(p.frame(19 * S) == 0 && p.paceMs == 0, "eased under 8 ms it goes: the instance's own interval");
    check(p.frame(40 * S) == -1, "and no pace eases no further");
  }

  private static void oneFrameWindow() {
    check(Pacer.tabFrameMs(-1, 1, 41) == 41, "a window of one: the tab's time is the ack round trip");
    check(Pacer.tabFrameMs(-1, 2, 41) == -1, "a wider window without a gap sample: not known");
    check(Pacer.tabFrameMs(43, 1, 80) == 80, "a window of one carries a frame per round trip, longer than the tab's 43 ms");
    check(Pacer.tabFrameMs(43, 4, 80) == 43, "a wider window: the tab's busy time when that is the limit");
    Pacer p = new Pacer();
    p.dropped(10 * S, Pacer.tabFrameMs(-1, 1, 41));
    check(p.dropped(10 * S + 300 * MS, Pacer.tabFrameMs(-1, 1, 41)) == 48, "so a window of one gets a pace (48)");
  }

  private static void ackGapIgnoresIdle() {
    // A tab taking 40 ms a frame, no link delay, frames queued at it: each ack 40 ms after the one before.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int i = 1; i <= 10; i++) p.acked(t + i * 40 * MS, t, -1);
    check(Math.abs(p.busyMs() - 40) < 0.5, "a tab 40 ms a frame with frames queued: 40 ms busy (" + p.busyMs() + ")");
    // 10 s of still screen, then a frame to an idle tab: its own 40 ms, not the 10 s.
    t += 10 * S;
    p.acked(t + 40 * MS, t, -1);
    check(Math.abs(p.busyMs() - 40) < 0.5, "a still spell is not sampled (" + p.busyMs() + ")");
    check(new Pacer().busyMs() == -1, "no busy time before there are samples");
  }

  private static void burstyAcks() {
    // A 200 ms link with 4 frames in flight and a tab that decodes at once: acks come 4 at a time, 1 ms apart, each
    // frame sent as an ack frees the window and back a round trip later. The tab is idle; the link is the limit.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int round = 1; round <= 6; round++) {
      for (int k = 0; k < 4; k++) {
        long now = t + round * 200 * MS + k * MS;
        p.acked(now, now - 200 * MS, 200);
      }
    }
    check(p.busyMs() < 1, "bursty acks on a 200 ms link, a tab that decodes at once: ~0 ms busy (" + p.busyMs() + ")");
    double frame = Pacer.tabFrameMs(p.busyMs(), 4, 201);
    check(frame > 45 && frame < 55, "so a frame costs the link's 50 ms, a round trip per 4 in flight (" + frame + ")");
    p.dropped(t + 2 * S, frame);
    check(p.dropped(t + 2 * S + 100 * MS, frame) <= 60, "and the pace stays near 50 ms, not at a round trip (" + p.paceMs + ")");
  }

  private static void oneLateAck() {
    // Issue 1807: a settled screen has sent a tab only a few frames when a drag begins. One of their acks 800 ms late (a
    // decoder starting) made a mean of 133 ms, so the drag's two drops paced a 20 fps link at 154 ms for a second.
    for (int late = 0; late < 6; late++) {
      Pacer p = new Pacer();
      long t = 100 * S;
      for (int i = 0; i < 6; i++) p.acked(t + i * S + (i == late ? 1000 : 201) * MS, t + i * S, 200);
      double frame = Pacer.tabFrameMs(p.busyMs(), 4, 201);
      p.dropped(t + 8 * S, frame, t + 8 * S - 50 * MS);
      int pace = p.dropped(t + 8 * S + 60 * MS, frame, t + 8 * S - 50 * MS);
      check(pace == 58, "ack " + (late + 1) + " of 6 late by 800 ms: the pace is the link's all the same (" + pace + ")");
    }
    // A tab whose frames take 60 and 20 ms by turns still takes their mean, near enough.
    Pacer q = new Pacer();
    long now = 100 * S;
    for (int i = 0; i < 20; i++) q.acked(now += (i % 2 == 0 ? 60 : 20) * MS, 100 * S, -1);
    check(Math.abs(q.busyMs() - 40) < 2, "frames of 60 and 20 ms by turns: about 40 ms busy (" + q.busyMs() + ")");
  }

  private static void stalledTab() {
    // Issue 401: a tab that acks nothing for a while (held acks) drops every second or two, which says nothing about
    // how fast it decodes.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int i = 1; i <= 10; i++) p.acked(t + i * 5 * MS, t, -1);
    for (int i = 1; i <= 100; i++) p.dropped(t + 10 * S + i * S, p.busyMs());
    check(p.paceMs == 0 && p.keyDrops == 100, "drops while no ack arrives leave no pace (" + p.paceMs + ")");
    // A pace that held stays through a stall, and a drop during an eased trial still puts it back, without backoff.
    Pacer q = new Pacer();
    for (int i = 1; i <= 10; i++) q.acked(t + i * 40 * MS, t, -1);
    q.dropped(t + S, 40);
    q.dropped(t + S + 100 * MS, 40);  // pace 46
    q.frame(t + 20 * S);  // a trial, 39
    check(q.eased && q.dropped(t + 21 * S, 40) == 46 && q.easeWaitNanos == Pacer.EASE_WAIT_NANOS,
        "a stalled drop during a trial restores the pace without doubling the wait");
    // A still screen's old last ack is no stall: the drop comes with a frame in flight only just sent.
    Pacer v = new Pacer();
    for (int i = 1; i <= 10; i++) v.acked(t + i * 40 * MS, t, -1);
    v.dropped(t + 30 * S, 40, t + 30 * S - 10 * MS);
    check(v.dropped(t + 30 * S + 100 * MS, 40, t + 30 * S - 10 * MS) == 46, "a drop after a still spell, frames just sent, counts");
    // Acks resuming after a stall start again from no pace.
    Pacer r = new Pacer();
    for (int i = 1; i <= 10; i++) r.acked(t + i * 40 * MS, t, -1);
    r.dropped(t + S, 40);
    r.dropped(t + S + 100 * MS, 40);
    check(r.paceMs == 46, "a slow tab has a pace");
    check(r.acked(t + 100 * S, t + 5 * S, -1) == 0 && r.paceMs == 0 && !r.eased && r.easeWaitNanos == Pacer.EASE_WAIT_NANOS,
        "an ack 95 s after its frame was sent clears the pace (ask 0) and the backoff");
    check(Math.abs(r.busyMs() - 40) < 0.5, "and the gap is no busy time (" + r.busyMs() + ")");
    r.acked(t + 100 * S + MS, t + 5 * S + MS, -1);
    r.acked(t + 100 * S + 2 * MS, t + 5 * S + 2 * MS, -1);
    check(Math.abs(r.busyMs() - 40) < 0.5, "nor are the held acks that come with it (" + r.busyMs() + ")");
    check(r.acked(t + 100 * S + 40 * MS, t + 100 * S, -1) == -1, "a prompt ack after it asks for nothing");
    // A tab acking steadily, each frame 3 s after it was sent (a very slow path), is not stalled: its pace stays.
    Pacer w = new Pacer();
    for (int i = 1; i <= 10; i++) w.acked(t + i * 40 * MS, t, -1);
    w.dropped(t + S, 40);
    w.dropped(t + S + 100 * MS, 40);
    check(w.acked(t + 2 * S, t - S, -1) == -1 && w.acked(t + 3 * S, t - 100 * MS, -1) == -1 && w.paceMs == 46,
        "late acks that keep coming do not clear the pace");
    Pacer u = new Pacer();
    for (int i = 1; i <= 10; i++) u.acked(t + i * 40 * MS, t, -1);
    u.dropped(t + S, 40);
    u.dropped(t + S + 100 * MS, 40);
    check(u.acked(t + 60 * S + 40 * MS, t + 60 * S, -1) == -1 && u.paceMs == 46, "a still spell then a prompt ack keeps the pace");
  }

  private static void ackGapIgnoresTheLink() {
    // A 200 ms link, a tab that decodes at once, an app drawing every 140 ms: always a frame in flight, the tab idle.
    // Timing gaps between acks took the app's 140 ms for the tab's and paced a 20 fps link at ~6 fps.
    Pacer p = new Pacer();
    long t = 100 * S;
    for (int i = 0; i < 20; i++) p.acked(t + i * 140 * MS + 201 * MS, t + i * 140 * MS, 200);
    check(p.busyMs() < 2, "a 200 ms link, an idle tab, a frame every 140 ms: ~0 ms busy (" + p.busyMs() + ")");
    check(Pacer.tabFrameMs(p.busyMs(), 4, 201) < 55, "so a frame costs the link's ~50 ms, not the app's 140");
    // The same link and a tab taking 40 ms a frame with frames queued: 40 ms busy; with 4 in flight the link carries
    // 4 frames per 240 ms round trip, 60 ms a frame, which is then the limit.
    p = new Pacer();
    for (int i = 1; i <= 20; i++) p.acked(t + 200 * MS + i * 40 * MS, t, 200);
    check(Math.abs(p.busyMs() - 40) < 0.5, "a 200 ms link and a tab 40 ms a frame: 40 ms busy (" + p.busyMs() + ")");
    check(Pacer.tabFrameMs(p.busyMs(), 4, 240) == 60, "and 60 ms a frame with 4 in flight (" + Pacer.tabFrameMs(p.busyMs(), 4, 240) + ")");
    // A window of one on that link: each frame sent at the last ack, back 200 ms plus the tab's 40 ms later.
    p = new Pacer();
    long ack = t;
    for (int i = 0; i < 10; i++) {
      long sent = ack;
      ack = sent + 240 * MS;
      p.acked(ack, sent, 200);
    }
    check(Math.abs(p.busyMs() - 40) < 0.5, "a window of one on a 200 ms link: 40 ms busy (" + p.busyMs() + ")");
    check(Pacer.tabFrameMs(p.busyMs(), 1, 240) == 240, "and a round trip a frame, one at a time");
  }
}
