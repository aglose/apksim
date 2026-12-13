package dev.apksim.dex;

import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Member;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Reflective calls from app code with ART's access rules (translator-and-caches.md "Reflective access"). Before app
 * code's {@code Method.invoke}, {@code Constructor.newInstance} and {@code Field} reads and writes, the translator
 * passes the member, the receiver and the calling class here and makes the call on what comes back. ART checks only
 * the member's own access against the caller (reflection.cc {@code VerifyAccess}), so a public member of a class that
 * is not public is reachable from any package; the JDK also checks the class, and throws IllegalAccessException (React
 * Native's prop setters on react-native-svg's view managers). Where ART would allow the call and the JDK's quick check
 * would not, this returns an accessible copy of the member; otherwise the member itself, and the JDK decides as before.
 * The app's own object is never made accessible, so what ART refuses to another caller, or to a write of a final
 * field, stays refused.
 */
public final class ArtAccess {
  private ArtAccess() {}

  /** Accessible copies, by member (equal copies of one member share one); CLOSED for one the JDK will not open. */
  private static final ConcurrentHashMap<Member, Object> OPENED = new ConcurrentHashMap<>();
  private static final Object CLOSED = new Object();

  public static Method method(Method m, Object receiver, Class<?> caller) {
    return m == null ? null : open(m, m, receiver, caller, false);
  }

  public static Constructor<?> constructor(Constructor<?> c, Object unused, Class<?> caller) {
    return c == null ? null : open(c, c, null, caller, false);
  }

  public static Field fieldRead(Field f, Object receiver, Class<?> caller) {
    return f == null ? null : open(f, f, receiver, caller, false);
  }

  public static Field fieldWrite(Field f, Object receiver, Class<?> caller) {
    return f == null ? null : open(f, f, receiver, caller, true);
  }

  /**
   * {@code ao} itself when the JDK's quick check passes (a public member of a public class), it is accessible already,
   * or ART would refuse the call too; else an accessible copy. The usual call costs two flag reads.
   */
  @SuppressWarnings({"deprecation", "unchecked"}) // isAccessible: the override flag itself, whatever the caller
  private static <T extends AccessibleObject> T open(T ao, Member m, Object receiver, Class<?> caller, boolean write) {
    int mods = m.getModifiers();
    Class<?> declaring = m.getDeclaringClass();
    if (Modifier.isPublic(mods) && Modifier.isPublic(declaring.getModifiers())) return ao;
    if (ao.isAccessible()) return ao;
    if (write && Modifier.isFinal(mods)) return ao; // ART refuses it unless the app made the field accessible itself.
    if (!artAllows(caller, declaring, mods, Modifier.isStatic(mods) ? null : receiver)) return ao;
    Object copy = OPENED.computeIfAbsent(m, ArtAccess::copy);
    return copy != CLOSED ? (T) copy : ao;
  }

  /** A fresh, accessible object for the same member; CLOSED when the JDK will not open it (a named module's). */
  private static Object copy(Member m) {
    AccessibleObject c = null;
    Class<?> d = m.getDeclaringClass();
    try {
      if (m instanceof Field) {
        for (Field x : d.getDeclaredFields()) {
          if (x.equals(m)) { // equals: name and type (R8 gives fields of different types one name)
            c = x;
            break;
          }
        }
      } else if (m instanceof Constructor<?> k) {
        c = d.getDeclaredConstructor(k.getParameterTypes());
      } else {
        for (Method x : d.getDeclaredMethods()) {
          if (x.equals(m)) { // equals: name, parameters and return type (bridges differ only in the last)
            c = x;
            break;
          }
        }
      }
    } catch (NoSuchMethodException | LinkageError e) {
      return CLOSED;
    }
    return c != null && c.trySetAccessible() ? c : CLOSED;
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
