package fixture.other;

/** Its package-private method is not overridden by a class in another package, unless a class here widens it. */
public class Hidden {
  String who() { return "hidden"; }
  public String ask() { return who(); }
  public static class Wide extends Hidden { @Override public String who() { return "wide"; } }
}
