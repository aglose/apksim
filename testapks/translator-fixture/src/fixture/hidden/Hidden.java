package fixture.hidden;

/**
 * A class that is not public, with public members: react-native-svg's `VirtualViewManager$c` (R8 had stripped its
 * inner-class record). ART lets another package reach the public members reflectively; the JDK checks the class too.
 */
final class Hidden {
  public String name = "hidden";
  public final String fixed = "fixed";
  int packageOnly = 3;

  public Hidden() {}

  public String who(String suffix) {
    return name + suffix;
  }

  String packageWho() {
    return "package";
  }
}
