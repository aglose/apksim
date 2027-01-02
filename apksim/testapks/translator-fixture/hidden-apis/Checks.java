package fixture;

import android.util.Log;
import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import javax.xml.parsers.DocumentBuilderFactory;

/**
 * Code in the shape of LSPosed's AndroidHiddenApiBypass, which reads ART's method tables out of memory (dev.apksim.dex.HiddenApis):
 * its static initializer ends in an error where there is no ART. Renamed is what R8 leaves of it in an app.
 */
public class Checks {
  static class Library {
    private static final Set<String> prefixes = new HashSet<>();
    private static final long offset;

    static {
      try {
        Class<?> unsafe = Class.forName("sun.misc.Unsafe");
        Object u = unsafe.getDeclaredMethod("getUnsafe").invoke(null);
        Field f = Class.forName("java.lang.invoke.MethodHandle").getDeclaredField("artFieldOrMethod");
        offset = (Long) unsafe.getMethod("objectFieldOffset", Field.class).invoke(u, f);
      } catch (ReflectiveOperationException e) {
        Log.e("HiddenApis", "Initialize error", e); // taken out too: no such class here
        throw new ExceptionInInitializerError(e);
      }
    }

    static Object invoke(Class<?> c, Object receiver, String name, Object... args) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + offset);
    }

    static Object newInstance(Class<?> c, Object... args) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + offset);
    }

    static Method getDeclaredMethod(Class<?> c, String name, Class<?>... types) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + offset);
    }

    static Constructor<?> getDeclaredConstructor(Class<?> c, Class<?>... types) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + offset);
    }

    static List<?> getDeclaredMethods(Class<?> c) {
      throw new IllegalStateException("memory at " + offset);
    }

    static List<Field> getInstanceFields(Class<?> c) {
      throw new IllegalStateException("memory at " + offset);
    }

    static List<Field> getStaticFields(Class<?> c) {
      throw new IllegalStateException("memory at " + offset);
    }

    /** The library's own code around those runs as it is, with its other static fields set. */
    static boolean remembers(String prefix) {
      return prefixes.add(prefix) && prefixes.contains(prefix);
    }
  }

  static class Renamed {
    static final long a;

    static {
      try {
        Class<?> unsafe = Class.forName("sun.misc.Unsafe");
        Object u = unsafe.getDeclaredMethod("getUnsafe").invoke(null);
        a = (Long) unsafe.getMethod("objectFieldOffset", Field.class)
            .invoke(u, Class.forName("java.lang.invoke.MethodHandle").getDeclaredField("artFieldOrMethod"));
      } catch (ReflectiveOperationException e) {
        Log.e("HiddenApis", "Initialize error", e); // taken out too: no such class here
        throw new ExceptionInInitializerError(e);
      }
    }

    static Object a(Class<?> c, Object receiver, String name, Object[] args) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + a);
    }
  }

  /** Version 6.2: the initializer calls the method that names ART's field. */
  static class Library62 {
    private static final long offset;

    static {
      try {
        Class<?> unsafe = Class.forName("sun.misc.Unsafe");
        Object u = unsafe.getDeclaredMethod("getUnsafe").invoke(null);
        offset = readOffsetData(unsafe, u);
      } catch (ReflectiveOperationException e) {
        Log.e("HiddenApis", "Initialize error", e);
        throw new ExceptionInInitializerError(e);
      }
    }

    private static long readOffsetData(Class<?> unsafe, Object u) throws ReflectiveOperationException {
      Field f = Class.forName("java.lang.invoke.MethodHandle").getDeclaredField("artFieldOrMethod");
      return (Long) unsafe.getMethod("objectFieldOffset", Field.class).invoke(u, f);
    }

    static Object invoke(Class<?> c, Object receiver, String name, Object... args) throws ReflectiveOperationException {
      throw new NoSuchMethodException("memory at " + offset);
    }
  }

  /** Names ART's field and is not the library: its initializer keeps its error. */
  static class Other {
    static final String FIELD = String.valueOf("artFieldOrMethod");

    static {
      if (FIELD != null) throw new IllegalStateException("kept");
    }
  }

  static class Target {
    private static String s = "static";
    private final int n;

    private Target(int n) {
      this.n = n;
    }

    private String text(int more, Object nothing) {
      return n + more + ":" + nothing;
    }

    private static int twice(int n) {
      return 2 * n;
    }

    private void fails() {
      throw new IllegalStateException("inside");
    }
  }

  private static String same(String what, Object got, Object want) {
    return want.equals(got) ? "" : what + ": " + got + ", not " + want + "\n";
  }

  /** What the library hands out is not accessible until the app makes it so. */
  private static <T extends AccessibleObject> T opened(T member) {
    if (member.isAccessible()) throw new IllegalStateException(member + " is accessible already");
    member.setAccessible(true);
    return member;
  }

  private interface Call {
    Object run() throws Exception;
  }

  private static String thrown(String what, Call call, String want) {
    try {
      return what + ": " + call.run() + ", not " + want + "\n";
    } catch (Throwable e) {
      return same(what, e.getClass().getSimpleName() + (e.getCause() != null ? "/" + e.getCause().getClass().getSimpleName() : ""), want);
    }
  }

  public static String run() throws Exception {
    Target t = (Target) Library.newInstance(Target.class, 4);
    Method twice = Library.getDeclaredMethod(Target.class, "twice", int.class);
    return same("instance method", Library.invoke(Target.class, t, "text", 3, null), "7:null")
        + same("static method", Library.invoke(Target.class, null, "twice", 21), 42)
        + same("renamed", Renamed.a(Target.class, null, "twice", new Object[] {8}), 16)
        + same("version 6.2", Library62.invoke(Target.class, null, "twice", 9), 18)
        + same("forName, of a class in this DEX file alone", Library.invoke(Class.class, null, "forName", "fixture.Checks$Target"), Target.class)
        + same("loadClass, of an array", Library.invoke(ClassLoader.class, Checks.class.getClassLoader(), "loadClass", "[I"), int[].class)
        + same("loadClass, with slashes", Renamed.a(ClassLoader.class, Checks.class.getClassLoader(), "loadClass", new Object[] {"java/lang/String"}), String.class)
        + same("loadClass, with dots", Library.invoke(ClassLoader.class, Checks.class.getClassLoader(), "loadClass", "fixture.Checks$Target"), Target.class)
        + same("a parser factory", Library.invoke(DocumentBuilderFactory.class, null, "newInstance").getClass(), DocumentBuilderFactory.newInstance().getClass())
        + same("getDeclaredMethod", opened(twice).invoke(null, 5), 10)
        + same("getDeclaredConstructor", ((Target) opened(Library.getDeclaredConstructor(Target.class, int.class)).newInstance(6)).n, 6)
        + same("getDeclaredMethods", Library.getDeclaredMethods(Target.class).size() >= 4, true)
        + same("getDeclaredMethods, as they are", Library.getDeclaredMethods(Target.class).stream().anyMatch(m -> ((AccessibleObject) m).isAccessible()), false)
        + same("getInstanceFields", opened(Library.getInstanceFields(Target.class).get(0)).get(t), 4)
        + same("getStaticFields", opened(Library.getStaticFields(Target.class).get(0)).get(null), "static")
        + same("the library's own code", Library.remembers("L"), true)
        + thrown("a long for an int", () -> Library.invoke(Target.class, null, "twice", 21L), "NoSuchMethodException")
        + thrown("null for an int", () -> Library.newInstance(Target.class, (Object) null), "NoSuchMethodException")
        + thrown("another class's object", () -> Library.invoke(Target.class, "", "text", 1, null), "IllegalArgumentException")
        + thrown("an exception inside", () -> Library.invoke(Target.class, t, "fails"), "InvocationTargetException/IllegalStateException")
        + thrown("another class", () -> Other.FIELD, "ExceptionInInitializerError/IllegalStateException");
  }
}
