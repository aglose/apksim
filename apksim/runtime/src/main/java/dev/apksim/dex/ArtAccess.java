package dev.apksim.dex;

import java.io.FileDescriptor;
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
 * field, stays refused. What ART allows of a final field the app made accessible, or cleared FINAL of, is
 * {@link ArtFields}'s. {@code Method.invoke} comes by {@code dev.apksim.JniNames.method}, which has a rule of its own for
 * {@code ClassLoader.loadClass}.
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
    if (f == null) return null;
    return open(flagsGiven ? ArtFields.forRead(f) : f, f, receiver, caller, false);
  }

  public static Field fieldWrite(Field f, Object receiver, Class<?> caller) {
    if (f == null) return null;
    int mods = f.getModifiers();
    if (flagsGiven || (Modifier.isFinal(mods) && Modifier.isStatic(mods) && accessible(f))) {
      Field w = ArtFields.forWrite(f, receiver, caller);
      if (w != null) return w;
    }
    return open(f, f, receiver, caller, true);
  }

  /** Whether the app has had ART's Field.accessFlags: only then can a Field's modifiers differ from its field's. */
  private static volatile boolean flagsGiven;

  /**
   * App code's {@code Class.getDeclaredField}: Field's own {@code accessFlags} ({@link ArtFields}) and
   * {@code FileDescriptor.descriptor} (OpenJDK's {@code fd}) are resolved as on ART.
   */
  public static Field getDeclaredField(Class<?> c, String name) throws NoSuchFieldException {
    if (c == Field.class && "accessFlags".equals(name)) {
      Field flags = accessFlags();
      if (flags != null) return flags;
    }
    if (c == FileDescriptor.class && "descriptor".equals(name)) {
      return FileDescriptor.class.getDeclaredField("fd");
    }
    return c.getDeclaredField(name);
  }

  /**
   * App code's {@code Class.getDeclaredFields}: exposes ART's {@code Field.accessFlags} as {@link #getDeclaredField}
   * does, while {@code FileDescriptor} keeps OpenJDK's {@code fd} (only explicit {@code "descriptor"} lookups map).
   * The field that Robolectric adds to the framework's classes is left out: code that writes out every field of an
   * object whose class extends one (the Car App Library's Bundler, for a span) found an Object there that no device has.
   */
  public static Field[] getDeclaredFields(Class<?> c) {
    if (c == Field.class) {
      Field flags = accessFlags();
      if (flags != null) return new Field[] {flags};
    }
    return withoutRobolectrics(c.getDeclaredFields());
  }

  /** App code's {@code Class.getFields}, likewise: the field is public, and each framework class above has its own. */
  public static Field[] getFields(Class<?> c) {
    Field[] fields = c.getFields();
    int before;
    do {
      before = fields.length;
      fields = withoutRobolectrics(fields);
    } while (fields.length != before);
    return fields;
  }

  private static Field[] withoutRobolectrics(Field[] fields) {
    for (int i = 0; i < fields.length; i++) {
      if (!"__robo_data__".equals(fields[i].getName())) continue;
      Field[] own = new Field[fields.length - 1];
      System.arraycopy(fields, 0, own, 0, i);
      System.arraycopy(fields, i + 1, own, i, own.length - i);
      return own;
    }
    return fields;
  }

  private static Field accessFlags() {
    Field flags = ArtFields.accessFlags();
    if (flags != null) flagsGiven = true;
    return flags;
  }

  @SuppressWarnings("deprecation") // the override flag itself, whatever the caller
  public static boolean accessible(AccessibleObject ao) {
    return ao.isAccessible();
  }

  /** The cached accessible copy of a field, its modifiers as declared; the field itself when the JDK will not open it. */
  static Field opened(Field f) {
    Object copy = OPENED.computeIfAbsent(f, ArtAccess::copy);
    return copy != CLOSED ? (Field) copy : f;
  }

  /** An accessible copy of a field that nobody else holds; null when the JDK will not open it. */
  static Field fresh(Field f) {
    Object copy = copy(f);
    return copy != CLOSED ? (Field) copy : null;
  }

  /**
   * {@code ao} itself when the JDK's quick check passes (a public member of a public class), it is accessible already,
   * or ART would refuse the call too; else an accessible copy. The usual call costs two flag reads.
   */
  @SuppressWarnings("unchecked")
  private static <T extends AccessibleObject> T open(T ao, Member m, Object receiver, Class<?> caller, boolean write) {
    int mods = m.getModifiers();
    Class<?> declaring = m.getDeclaringClass();
    if (Modifier.isPublic(mods) && Modifier.isPublic(declaring.getModifiers())) return ao;
    if (accessible(ao)) return ao;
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
