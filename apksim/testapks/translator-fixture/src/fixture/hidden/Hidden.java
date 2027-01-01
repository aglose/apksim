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

  private final String secret = "secret";

  private String privateWho() {
    return "private";
  }

  /** Its own private final field, read then written through one Field: ART allows the read, refuses the write. */
  static String selfField(Hidden h) throws ReflectiveOperationException {
    java.lang.reflect.Field f = Hidden.class.getDeclaredField("secret");
    String got = (String) f.get(h);
    try {
      f.set(h, "changed");
      return got + ", final written";
    } catch (IllegalAccessException e) {
      return got + ", final refused";
    }
  }

  /** Its own private method, called through a Method another class then reuses (Factory.privateMethod). */
  static java.lang.reflect.Method selfMethod(Hidden h, StringBuilder out) throws ReflectiveOperationException {
    java.lang.reflect.Method m = Hidden.class.getDeclaredMethod("privateWho");
    out.append(m.invoke(h));
    return m;
  }
}
