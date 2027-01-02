import dev.apksim.FrameTimerClock;
import java.lang.reflect.Method;

/** Deterministic worker timer starts with no sleeps. Run before the D8 and R8 fixture process. */
public class FrameTimerClockCheck {
  public static void main(String[] args) throws Exception {
    Method anchor = FrameTimerClock.class.getDeclaredMethod("anchor", long.class, long.class);
    Method start = FrameTimerClock.class.getDeclaredMethod("startNanos", long.class, long.class);
    anchor.setAccessible(true);
    start.setAccessible(true);
    long tick = 90_000_000_000L;
    long uptime = 500_000_000L;
    expect(uptime, (long) start.invoke(null, uptime, tick));
    anchor.invoke(null, 500L, tick);
    expect(uptime + 7_500_000L, (long) start.invoke(null, uptime, tick + 7_500_000L));
    // The main looper already advanced for a sleep. Never project behind it.
    expect(uptime + 20_000_000L, (long) start.invoke(null, uptime + 20_000_000L, tick + 10_000_000L));
    expect(uptime + 50_000_000L, (long) start.invoke(null, uptime, tick + 1_000_000_000L));
    Method idle = FrameTimerClock.class.getDeclaredMethod("idle", long.class);
    idle.setAccessible(true);
    idle.invoke(null, 250L);
    expect(uptime + 200_000_000L, (long) start.invoke(null, uptime, tick + 200_000_000L));
    expect(uptime + 300_000_000L, (long) start.invoke(null, uptime, tick + 400_000_000L));
    anchor.invoke(null, 500L, tick);
    expect(uptime + 50_000_000L, (long) start.invoke(null, uptime, tick + 200_000_000L));
    // After dropping a stall, the new frame anchor replaces the old one.
    anchor.invoke(null, 550L, tick + 1_000_000_000L);
    expect(555_000_000L, (long) start.invoke(null, 550_000_000L, tick + 1_005_000_000L));
    System.out.println("frame timer clock check passed");
  }

  private static void expect(long want, long got) {
    if (want != got) throw new AssertionError("timer start " + got + ", expected " + want);
  }
}
