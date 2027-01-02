package dev.apksim.art;

/** A quiet app's garbage goes soon, an app that always draws loses few frames to it, and nothing spins. */
public final class IdleTrimTest {
  private static final long MS = 1_000_000, MB = 1 << 20;
  private long now, used = 60 * MB, live = 20 * MB, cost = 40 * MS;
  private int collected;

  private final IdleTrim trim = new IdleTrim(new IdleTrim.Heap() {
    @Override public long used() { return used; }
    @Override public void collect(boolean rest) { collected++; used = live; now += cost; }
  }, () -> now);

  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  /** The main loop of an app without events for this many ms. Returns how often it woke. */
  private int quiet(long ms) {
    int woke = 0;
    for (long end = now + ms * MS; now < end; woke++) {
      long wait = trim.poll(1000);
      check(wait >= 1 && wait <= 1000, "waits " + wait);
      now += wait * MS;
    }
    return woke;
  }

  private void draw(long ms, long garbage) {
    for (long end = now + ms * MS; now < end; now += 16 * MS) {
      trim.drawn();
      used += garbage;
      check(trim.poll(16) == 16, "an animation's wait changed");
    }
  }

  private void run() {
    quiet(1500);
    check(collected == 0, "collected while the app may still start");
    quiet(1000);
    check(collected == 1, "a quiet app keeps its garbage: " + collected);
    check(quiet(60_000) < 80, "wakes too often");
    check(collected == 1, "collected without garbage");
    // What a recreated screen leaves behind, seen at the next quiet moment.
    trim.drawn();
    used += 20 * MB;
    quiet(3000);
    check(collected == 2, "a screen's garbage stays: " + collected);
    trim.drawn();
    used += 20 * MB;
    quiet(2000);
    check(collected == 2, "collections follow each other too closely");
    quiet(4000);
    check(collected == 3, "the second screen's garbage stays: " + collected);
    // Allocated by a background thread, with no frame.
    quiet(20_000);
    used += 20 * MB;
    quiet(80_000);
    check(collected == 4, "a background thread's garbage stays: " + collected);
    // Someone else collected more than we did, so what comes after it counts from there.
    used -= 15 * MB;
    quiet(1000);
    used += 5 * MB;
    quiet(80_000);
    check(collected == 5, "garbage after another collection stays: " + collected);
    // An animation without an end.
    draw(9000, MB);
    check(collected == 6, "an app that always draws keeps its garbage: " + collected);
    int before = collected;
    draw(100_000, MB / 64); // 1 MB a second: 20 s for 16 MB, at 40 ms each
    check(collected - before >= 3 && collected - before <= 5, "an animation is stopped too often or never: " + (collected - before));
    before = collected;
    draw(60_000, MB / 4); // 16 MB a second: no closer than 8 s
    check(collected - before >= 5 && collected - before <= 8, "much garbage, collected too often or late: " + (collected - before));
  }

  // Swipes with a pause between them: the pause takes the collection, not the scrolling after it.
  private void swipes() {
    quiet(3000);
    check(collected == 1, "missing first collection");
    for (int i = 0; i < 20; i++) {
      draw(900, MB / 3);
      int before = collected;
      draw(16, 0);
      check(collected == before, "a scroll was stopped");
      quiet(400);
    }
    check(collected >= 4 && collected <= 7, "between swipes: " + collected);
    quiet(8000);
    draw(700, MB); // enough garbage, but its scroll goes on
    int before = collected;
    quiet(100);
    check(collected == before, "collected before the screen was still");
    quiet(100);
    check(collected == before + 1, "a pause without a collection");
  }

  // A costly first collection during startup followed by recreation and a continuous animation.
  // Reclaim a large burst at the next opportunity, with the same 2% pause budget as a quiet app.
  private void burst() {
    cost = 200 * MS;
    draw(8100, 0);
    check(collected == 1, "missing initial collection");
    used += 64 * MB;
    draw(9200, 0);
    check(collected == 1, "busy collection exceeded the pause budget");
    draw(2000, 0);
    check(collected == 2, "large recreation burst stayed resident");
    draw(12_000, 0);
    check(collected == 2, "collected an unchanged live set");
  }

  public static void main(String[] args) {
    new IdleTrimTest().swipes();
    new IdleTrimTest().burst();
    new IdleTrimTest().run();
    System.out.println("idle trim checks passed");
  }
}
