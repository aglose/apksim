package fixture;

/**
 * A super call to an interface's default method that the class reaches only through its own interface, which redeclares
 * the method (React Native's AwakeTimeSinceBootClock.now after R8: a Kotlin bridge doing invoke-super of the outer
 * interface, its direct interface bridging the same method). build.sh retargets Impl's call of C.who to B.who
 * (RetargetSuper). ART runs B's default; HotSpot refuses the call (indirect superinterface).
 */
public final class SuperCall4 {
  private SuperCall4() {}

  public interface B {
    default String who() {
      return "b";
    }
  }

  public interface C extends B {
    @Override
    default String who() {
      return "c";
    }
  }

  public static final class Impl implements C {
    @Override
    public String who() {
      return "impl+" + C.super.who();
    }
  }
}
