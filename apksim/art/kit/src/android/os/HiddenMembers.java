package android.os;

import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.List;

/**
 * What LSPosed's AndroidHiddenApiBypass is asked for, in Java: the library reads the members that ART hides from reflection
 * out of ART's own memory, and there is none here. Nothing is hidden either. dev.apksim.dex.HiddenApis is the same for the
 * default engine, and HiddenApiShape says which of the library's methods come here.
 */
final class HiddenMembers {
  private HiddenMembers() {}

  static Object invoke(Class<?> c, Object receiver, String name, Object[] args) throws ReflectiveOperationException {
    if (receiver != null && !c.isInstance(receiver)) throw new IllegalArgumentException("this object is not an instance of the given class");
    for (Method m : c.getDeclaredMethods()) if (m.getName().equals(name) && takes(m, args)) return open(m).invoke(receiver, args);
    throw new NoSuchMethodException("Cannot find matching method");
  }

  static Object newInstance(Class<?> c, Object[] args) throws ReflectiveOperationException {
    for (Constructor<?> k : c.getDeclaredConstructors()) if (takes(k, args)) return open(k).newInstance(args);
    throw new NoSuchMethodException("Cannot find matching constructor");
  }

  static Method getDeclaredMethod(Class<?> c, String name, Class<?>[] types) throws NoSuchMethodException { return c.getDeclaredMethod(name, types); }
  static Constructor<?> getDeclaredConstructor(Class<?> c, Class<?>[] types) throws NoSuchMethodException { return c.getDeclaredConstructor(types); }

  /** The constructors too, as ART keeps both in one table. */
  static List<Executable> getDeclaredMethods(Class<?> c) {
    List<Executable> all = new ArrayList<>();
    if (c.isPrimitive() || c.isArray()) return all;
    for (Constructor<?> k : c.getDeclaredConstructors()) all.add(k);
    for (Method m : c.getDeclaredMethods()) all.add(m);
    return all;
  }

  static List<Field> getInstanceFields(Class<?> c) { return fields(c, false); }
  static List<Field> getStaticFields(Class<?> c) { return fields(c, true); }

  private static List<Field> fields(Class<?> c, boolean isStatic) {
    List<Field> some = new ArrayList<>();
    for (Field f : c.getDeclaredFields()) if (Modifier.isStatic(f.getModifiers()) == isStatic) some.add(f);
    return some;
  }

  private static <T extends AccessibleObject> T open(T member) {
    member.setAccessible(true);
    return member;
  }

  /** As the library checks it: a primitive takes its own box alone, anything else null too. */
  private static boolean takes(Executable e, Object[] args) {
    Class<?>[] types = e.getParameterTypes();
    if (types.length != args.length) return false;
    for (int i = 0; i < types.length; i++) {
      if (types[i].isPrimitive()) {
        if (args[i] == null || box(types[i]) != args[i].getClass()) return false;
      } else if (args[i] != null && !types[i].isInstance(args[i])) return false;
    }
    return true;
  }

  private static Class<?> box(Class<?> c) {
    return c == int.class ? Integer.class : c == long.class ? Long.class : c == boolean.class ? Boolean.class : c == float.class ? Float.class
        : c == double.class ? Double.class : c == byte.class ? Byte.class : c == char.class ? Character.class : c == short.class ? Short.class : Void.class;
  }
}
