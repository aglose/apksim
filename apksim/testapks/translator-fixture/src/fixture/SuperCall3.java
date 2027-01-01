package fixture;

/**
 * A super call to an interface's default method that the class reaches only through its superclass, the superclass
 * itself overriding the method (the shape of React Native's view managers after R8: Kotlin's compatibility bridge
 * ReactScrollViewManager.removeAllViews does invoke-super IViewGroupManager.removeAllViews, which ViewGroupManager
 * also bridges). build.sh retargets Impl's call of S.who to K.who (RetargetSuper). ART runs K's default for an
 * invoke-super naming an interface (FindVirtualMethodForInterfaceSuper on that interface), not S's override; HotSpot
 * refuses the call (IncompatibleClassChangeError: indirect superinterface).
 */
public final class SuperCall3 {
  private SuperCall3() {}

  public interface K {
    default String who() {
      return "k";
    }
  }

  public interface I {}

  public static class S implements K {
    @Override
    public String who() {
      return "s";
    }
  }

  public static final class Impl extends S implements I {
    @Override
    public String who() {
      return "impl+" + super.who();
    }
  }
}
