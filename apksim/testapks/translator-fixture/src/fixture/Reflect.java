package fixture;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * Reflective calls on public members of a class that is not public, from another package (React Native's prop setters
 * on react-native-svg's view managers): ART checks only the member's access, the JDK the class's too.
 */
public final class Reflect {
  private Reflect() {}

  public static String invoke(Object h) throws ReflectiveOperationException {
    Method m = h.getClass().getMethod("who", String.class);
    return (String) m.invoke(h, "!");
  }

  public static String construct(Object h) throws ReflectiveOperationException {
    Constructor<?> c = h.getClass().getConstructor();
    return c.newInstance().getClass().getSimpleName();
  }

  public static String field(Object h) throws ReflectiveOperationException {
    Field f = h.getClass().getField("name");
    f.set(h, "set");
    return (String) f.get(h);
  }

  public static String reuse(Method m, Object h) throws ReflectiveOperationException {
    try {
      Object got = m.invoke(h);
      return "invoked " + got;
    } catch (IllegalAccessException e) {
      return "refused";
    }
  }

  public static String forName(String name) throws ReflectiveOperationException {
    Method m = Class.class.getMethod("forName", String.class);
    return ((Class<?>) m.invoke(null, name)).getSimpleName();
  }

  /**
   * {@code ClassLoader.loadClass} by reflection takes a name with slashes, as ART's loaders do (issue 1097); what
   * {@code Method.invoke} throws, and what it refuses, stays as it is for a name with dots.
   */
  public static String loadClass(ClassLoader loader, String name) throws ReflectiveOperationException {
    StringBuilder out = new StringBuilder();
    Method pub = ClassLoader.class.getMethod("loadClass", String.class);
    Method prot = ClassLoader.class.getDeclaredMethod("loadClass", String.class, boolean.class);
    for (Object[] args : new Object[][] {{name}, {name, false}, {name}, {name, "no"}}) {
      Method m = args.length == 1 ? pub : prot;
      try {
        out.append(((Class<?>) m.invoke(loader, args)).getSimpleName());
      } catch (java.lang.reflect.InvocationTargetException e) {
        out.append(e.getCause().getClass().getSimpleName());
      } catch (IllegalAccessException | IllegalArgumentException e) {
        out.append(e.getClass().getSimpleName());
      }
      out.append(' ');
      if (m == prot) prot.setAccessible(true);
    }
    return out.append(((Class<?>) prot.invoke(loader, name, true)).getSimpleName()).toString();
  }

  /** ART refuses these: a package-private member from another package, a final field written without setAccessible. */
  public static String refused(Object h) throws ReflectiveOperationException {
    StringBuilder out = new StringBuilder();
    try {
      Method m = h.getClass().getDeclaredMethod("packageWho");
      // R8 makes it public (ART would then allow the call too): only the D8 build has it package-private.
      Object got = java.lang.reflect.Modifier.isPublic(m.getModifiers()) ? null : m.invoke(h);
      out.append(got == null ? "method refused" : "invoked " + got);
    } catch (IllegalAccessException e) {
      out.append("method refused");
    }
    try {
      Field f = h.getClass().getDeclaredField("packageOnly");
      int got = f.getInt(h);
      out.append(" read ").append(got);
    } catch (IllegalAccessException e) {
      out.append(", field refused");
    }
    try {
      h.getClass().getField("fixed").set(h, "changed");
      out.append(" wrote final");
    } catch (IllegalAccessException e) {
      out.append(", final refused");
    }
    return out.toString();
  }
}
