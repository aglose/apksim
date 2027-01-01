package fixture;

import com.facebook.react.modules.core.JavaTimerManager;

/** What the translator makes of React Native's timer when its clock is renamed and in another DEX file (issue 1603). */
public final class MultiTimers {
  private MultiTimers() {}

  public static String run() {
    String out = "";
    JavaTimerManager.createTimer(1, 500L, false);
    if (JavaTimerManager.deadline != 623L) {
      out += "React Native timer via a renamed clock in another DEX: expected deadline 623, got " + JavaTimerManager.deadline + "\n";
    }
    long wall = JavaTimerManager.createTimer() - System.currentTimeMillis();
    if (Math.abs(wall) > 60_000L) out += "a renamed currentTimeMillis in another DEX is " + wall + " ms off\n";
    try {
      JavaTimerManager.createTimer(1);
      out += "a clock no DEX file has was called\n";
    } catch (NoClassDefFoundError expected) {
      // as on a device
    }
    return out;
  }
}
