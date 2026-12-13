package fixture.hidden;

/** Hands out a Hidden as an Object, as a view manager registry hands out its managers. */
public final class Factory {
  private Factory() {}

  public static Object make() {
    return new Hidden();
  }

  public static String selfField(Object h) throws ReflectiveOperationException {
    return Hidden.selfField((Hidden) h);
  }

  public static java.lang.reflect.Method selfMethod(Object h, StringBuilder out) throws ReflectiveOperationException {
    return Hidden.selfMethod((Hidden) h, out);
  }

  /** A package-private member reached reflectively from its own package: the JDK and ART both allow it. */
  public static Object packageWho(Object h) throws ReflectiveOperationException {
    java.lang.reflect.Method m = h.getClass().getDeclaredMethod("packageWho");
    return m.invoke(h);
  }
}
