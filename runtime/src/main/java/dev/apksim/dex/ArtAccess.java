package dev.apksim.dex;

import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Member;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;

/**
 * Reflective calls from app code with ART's access rules (translator-and-caches.md "Reflective access"). The translator
 * sends app code's {@code Method.invoke}, {@code Constructor.newInstance} and {@code Field} reads and writes here, with
 * the calling class as the last argument. ART checks only the member's own access against the caller (reflection.cc
 * {@code VerifyAccess}), so a public member of a class that is not public is reachable from any package; the JDK also
 * checks the class, and throws IllegalAccessException (React Native's prop setters on react-native-svg's view managers).
 * Where ART would allow the call and the JDK's quick check would not, the member is made accessible first, as
 * {@code setAccessible(true)} would; what ART refuses is left to the JDK, which refuses it too.
 */
public final class ArtAccess {
  private ArtAccess() {}

  public static Object invoke(Method m, Object receiver, Object[] args, Class<?> caller)
      throws IllegalAccessException, InvocationTargetException {
    open(m, m, Modifier.isStatic(m.getModifiers()) ? null : receiver, caller, false);
    return m.invoke(receiver, args);
  }

  public static Object newInstance(Constructor<?> c, Object[] args, Class<?> caller)
      throws InstantiationException, IllegalAccessException, InvocationTargetException {
    open(c, c, null, caller, false);
    return c.newInstance(args);
  }

  public static Object get(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.get(o);
  }

  public static boolean getBoolean(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getBoolean(o);
  }

  public static byte getByte(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getByte(o);
  }

  public static char getChar(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getChar(o);
  }

  public static short getShort(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getShort(o);
  }

  public static int getInt(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getInt(o);
  }

  public static long getLong(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getLong(o);
  }

  public static float getFloat(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getFloat(o);
  }

  public static double getDouble(Field f, Object o, Class<?> caller) throws IllegalAccessException {
    read(f, o, caller);
    return f.getDouble(o);
  }

  public static void set(Field f, Object o, Object v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.set(o, v);
  }

  public static void setBoolean(Field f, Object o, boolean v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setBoolean(o, v);
  }

  public static void setByte(Field f, Object o, byte v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setByte(o, v);
  }

  public static void setChar(Field f, Object o, char v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setChar(o, v);
  }

  public static void setShort(Field f, Object o, short v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setShort(o, v);
  }

  public static void setInt(Field f, Object o, int v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setInt(o, v);
  }

  public static void setLong(Field f, Object o, long v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setLong(o, v);
  }

  public static void setFloat(Field f, Object o, float v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setFloat(o, v);
  }

  public static void setDouble(Field f, Object o, double v, Class<?> caller) throws IllegalAccessException {
    write(f, o, caller);
    f.setDouble(o, v);
  }

  private static void read(Field f, Object o, Class<?> caller) {
    open(f, f, Modifier.isStatic(f.getModifiers()) ? null : o, caller, false);
  }

  private static void write(Field f, Object o, Class<?> caller) {
    open(f, f, Modifier.isStatic(f.getModifiers()) ? null : o, caller, true);
  }

  /**
   * Makes {@code ao} accessible when ART would let {@code caller} reach it. A no-op when the JDK's own quick check
   * passes (a public member of a public class) or it is accessible already, so the common call costs two flag reads.
   * A final field being written is left alone: ART refuses that unless the app made it accessible itself.
   */
  @SuppressWarnings("deprecation") // isAccessible: the override flag itself, whatever the caller
  private static void open(AccessibleObject ao, Member m, Object receiver, Class<?> caller, boolean write) {
    int mods = m.getModifiers();
    Class<?> declaring = m.getDeclaringClass();
    if (Modifier.isPublic(mods) && Modifier.isPublic(declaring.getModifiers())) return;
    if (ao.isAccessible()) return;
    if (write && Modifier.isFinal(mods)) return;
    if (artAllows(caller, declaring, mods, receiver)) ao.trySetAccessible();
  }

  /** ART's VerifyAccess (art/runtime/reflection.cc), for a caller in app code. */
  static boolean artAllows(Class<?> caller, Class<?> declaring, int mods, Object receiver) {
    if (Modifier.isPublic(mods)) return true;
    if (caller == declaring) return true;
    if (Modifier.isPrivate(mods)) return false;
    if (Modifier.isProtected(mods)) {
      if (receiver != null && !caller.isInstance(receiver) && !samePackage(declaring, caller)) return false;
      if (declaring.isAssignableFrom(caller)) return true;
    }
    return samePackage(declaring, caller);
  }

  private static boolean samePackage(Class<?> a, Class<?> b) {
    return a.getClassLoader() == b.getClassLoader() && a.getPackageName().equals(b.getPackageName());
  }
}
