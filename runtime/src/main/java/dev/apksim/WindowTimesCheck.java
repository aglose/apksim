package dev.apksim;

import java.util.ArrayList;
import java.util.List;
import java.util.Random;

/**
 * Checks {@link WindowTimes} on a simulated clock (scripts/check-window-times.sh, CI): a gesture keeps the time between
 * its events through a stall, a MOVE or UP with no DOWN changes nothing later, a tap that waited is no long press, two
 * taps keep their distance, the clock is caught up with again, and a merged move's history is thinned. Then the same
 * over random gestures and stalls. Exits 1 if any check fails.
 */
public final class WindowTimesCheck {
  private static final long MS = 1_000_000L;
  /** A machine that has been up for days, unlike the app's clock. */
  private static final long BOOT = 200_000_000L * MS;
  private static int failures;

  private WindowTimesCheck() {}

  public static void main(String[] args) {
    noDown();
    stalledFlick();
    tapThatWaited();
    doubleTapAfterAStall();
    backOnTheClock();
    thinned();
    random();
    if (failures > 0) {
      System.out.println(failures + " window times check(s) failed");
      System.exit(1);
    }
    System.out.println("window times checks passed");
  }

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static void noDown() {
    WindowTimes w = new WindowTimes();
    long up = w.next(5_000, BOOT, true);
    long down = w.down(5_400, BOOT + 400 * MS, BOOT + 400 * MS);
    check(up == 5_000 && down == 5_400, "an UP with no DOWN is now, and so is the next DOWN (" + up + ", " + down + ")");
    long end = w.next(5_450, BOOT + 450 * MS, true);
    long stray = w.next(9_000, BOOT + 4_000 * MS, false);
    long next = w.down(9_100, BOOT + 4_100 * MS, BOOT + 4_100 * MS);
    check(end == 5_450 && stray == 9_000 && next == 9_100, "nor does a MOVE after the gesture's UP change the next DOWN (" + next + ")");
  }

  /** 120 ms of a flick, all in a stall of 300 ms that the clock counts as 50. */
  private static void stalledFlick() {
    WindowTimes w = new WindowTimes();
    long out = BOOT + 300 * MS;
    long down = w.down(1_050, out, BOOT + 10 * MS);
    long move = w.next(1_050, BOOT + 128 * MS, false);
    long up = w.next(1_058, BOOT + 130 * MS, true);
    check(move - down == 118 && up - down == 120, "a flick in a stall takes the time it took (" + (up - down) + " ms)");
  }

  private static void tapThatWaited() {
    WindowTimes w = new WindowTimes();
    long down = w.down(1_050, BOOT + 900 * MS, BOOT);
    check(1_050 - down <= 50, "a tap that waited 900 ms went down " + (1_050 - down) + " ms ago");
  }

  /** Two taps 100 ms apart, the first ending 700 ms ahead of the clock. */
  private static void doubleTapAfterAStall() {
    WindowTimes w = new WindowTimes();
    w.down(1_000, BOOT, BOOT);
    long up = w.next(1_050, BOOT + 750 * MS, true);
    long second = w.down(1_058, BOOT + 860 * MS, BOOT + 850 * MS);
    check(up == 1_750 && second - up == 100, "taps 100 ms apart after a stall are " + (second - up) + " ms apart");
    long up2 = w.next(1_066, BOOT + 900 * MS, true);
    long third = w.down(1_400, BOOT + 1_220 * MS, BOOT + 1_220 * MS);
    check(third - up2 == 320, "taps 320 ms apart are no double tap (" + (third - up2) + ")");
  }

  private static void backOnTheClock() {
    WindowTimes w = new WindowTimes();
    w.down(1_000, BOOT, BOOT);
    long up = w.next(1_050, BOOT + 1_050 * MS, true);  // 1 s ahead
    long soon = w.down(1_650, BOOT + 1_650 * MS, BOOT + 1_650 * MS);
    check(up == 2_050 && soon == 2_450, "a DOWN 600 ms after it is ahead by 200 ms less (" + (soon - 1_650) + ")");
    w.next(1_700, BOOT + 1_700 * MS, true);
    long later = w.down(3_700, BOOT + 3_700 * MS, BOOT + 3_700 * MS);
    check(later == 3_700, "one 2 s later is on the clock (" + later + ")");
  }

  private static void thinned() {
    WindowTimes w = new WindowTimes();
    w.down(1_000, BOOT, BOOT);
    List<Host.Due> missed = moves(1_001, 1_099);
    w.thin(missed, 1_100);
    boolean apart = true;
    for (int i = 1; i < missed.size(); i++) apart &= missed.get(i).at() - missed.get(i - 1).at() >= WindowTimes.SAMPLE_MS;
    check(missed.size() == 12 && apart, "100 moves in 100 ms leave " + missed.size() + " as history");
    missed = moves(1_101, 1_107);
    w.thin(missed, 1_108);
    check(missed.isEmpty(), "those of one frame leave none (" + missed.size() + ")");
    missed = moves(1_109, 1_400);
    missed.removeIf(m -> m.at() != 1_300);
    w.thin(missed, 1_400);
    check(missed.size() == 1, "a lone move between stays");
  }

  private static List<Host.Due> moves(long from, long to) {
    List<Host.Due> l = new ArrayList<>();
    for (long t = from; t <= to; t++) l.add(new Host.Due(new SimWindow.Event(SimWindow.MOVE, 0, t, 0), t));
    return l;
  }

  /** Gestures of a random mouse, taken by a loop that stalls at random, whose clock drops what is over 50 ms of a turn. */
  private static void random() {
    long worstSpan = 0, back = 0, nearer = 0, early = 0, late = 0, gestures = 0;
    for (int seed = 0; seed < 2_000; seed++) {
      Random r = new Random(seed);
      WindowTimes w = new WindowTimes();
      long real = BOOT, turn = BOOT, clock = 1_000, last = Long.MIN_VALUE, lastCame = 0;
      for (int g = 0; g < 20; g++, gestures++) {
        long came = real += (r.nextInt(5) == 0 ? 2_000 + r.nextInt(3_000) : 20 + r.nextInt(500)) * MS;
        int n = 1 + r.nextInt(60);
        long step = (1 + r.nextInt(16)) * MS, downCame = came, downAt = 0;
        for (int i = 0; i <= n; i++, came += step) {
          // The turn that takes it: at once, or at the end of a stall.
          while (turn < came) {
            long took = (r.nextInt(12) == 0 ? 50 + r.nextInt(1_500) : 8) * MS;
            turn += took;
            clock += Math.min(took / MS, Host.MAX_CATCH_UP_MS);
          }
          long at = i == 0 ? w.down(clock, turn, came) : w.next(clock, came, i == n);
          if (at < last) back++;
          if (i == 0) {
            long gap = (came - lastCame) / MS;
            if (g > 0 && at - last < Math.min(gap, 300)) nearer++;
            if (g > 0 && gap > 300 && at - last <= 300) nearer++;
            if (at < clock - Host.MAX_CATCH_UP_MS) early++;
            downAt = at;
          } else {
            worstSpan = Math.max(worstSpan, Math.abs(at - downAt - (came - downCame) / MS));
          }
          last = at;
          lastCame = came;
        }
        real = Math.max(real, lastCame);
      }
      // Whatever stalls there were, a pause puts it right.
      long came = Math.max(real, turn) + 60_000 * MS;
      long at = w.down(clock + 60_000, came, came);
      if (Math.abs(at - clock - 60_000) > 1) late++;
    }
    check(back == 0, gestures + " random gestures: times never go back (" + back + ")");
    check(worstSpan == 0, "each keeps the time between its events (off by at most " + worstSpan + " ms)");
    check(nearer == 0, "none is nearer to the last one than it was (" + nearer + ")");
    check(early == 0, "no DOWN is earlier than the turn before (" + early + ")");
    check(late == 0, "all are on the clock again after a pause (" + late + " not)");
  }
}
