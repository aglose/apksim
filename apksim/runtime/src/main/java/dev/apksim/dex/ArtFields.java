package dev.apksim.dex;

import dev.apksim.CompatTable;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Final fields written as ART lets an app write them (translator-and-caches.md "Final fields"). {@link ArtAccess}
 * calls this class only for an app that asks for {@code Field.accessFlags}, or writes a static final field it made
 * accessible, so no other app loads it.
 *
 * <p>{@code java.lang.reflect.Field} keeps its modifiers in a private {@code int accessFlags} on ART; clearing FINAL
 * there is how code written for Android makes a final field writable (Expo's dev client replaces ReactActivity's
 * delegate so, issue 1048). The JDK's is named {@code modifiers} and hidden from reflection. The Field handed out is
 * that one under ART's name, so what the app writes is what {@code getModifiers()} answers, as on a device.
 *
 * <p>Writing a static final field needs no more than {@code setAccessible} on ART while the app targets 36 or lower
 * (art_field-inl.h {@code IsUnmodifiable}); from 37 on it is refused whatever the flags say. The JDK always refuses,
 * so a write ART would allow goes through a copy of the Field whose setter is Unsafe's.
 */
final class ArtFields {
  private ArtFields() {}

  /** The last targetSdk whose apps may write static final fields (Android 16's). */
  private static final int LAST_WRITING_STATIC_FINALS = 36;

  /** Fields of the JDK's Field, or null where this JDK will not show them (its refusals then stand, as before). */
  private static final Method DECLARED = declaredFields0();
  private static final Field ROOT = fieldOfField("root");
  private static final Field ACCESSOR = fieldOfField("overrideFieldAccessor");

  /** Copies of static final fields that can be written, by field; the field itself for one that cannot be made so. */
  private static final ConcurrentHashMap<Field, Field> WRITERS = new ConcurrentHashMap<>();

  /** {@code Field.class.getDeclaredField("accessFlags")}, a new object each time as reflection gives; null if this JDK hides it. */
  static Field accessFlags() {
    Field flags = fieldOfField("modifiers");
    Field name = fieldOfField("name");
    if (flags == null || name == null || ROOT == null) return null;
    try {
      name.set(flags, "accessFlags");
      flags.setInt(flags, Modifier.PRIVATE);
    } catch (IllegalAccessException e) {
      return null;
    }
    flags.setAccessible(false); // the app asks for that itself, and is refused without, as on a device.
    return flags;
  }

  /** The field a reflective read by {@code caller} runs on, once the app has had {@link #accessFlags}. */
  static Field forRead(Field f) {
    // The JDK sets up reading and writing together, and fails (InternalError) on a static final field said not to be.
    boolean cleared = !Modifier.isFinal(f.getModifiers()) && Modifier.isFinal(declaredModifiers(f));
    return cleared && Modifier.isStatic(f.getModifiers()) && ArtAccess.accessible(f) ? ArtAccess.opened(f) : f;
  }

  /** The field a reflective write by {@code caller} runs on; null to leave it to {@link ArtAccess}'s own rules. */
  static Field forWrite(Field f, Object receiver, Class<?> caller) {
    int declared = declaredModifiers(f);
    int mods = f.getModifiers();
    if (!Modifier.isFinal(declared)) return null;
    boolean isStatic = Modifier.isStatic(declared);
    boolean accessible = ArtAccess.accessible(f);
    if (!accessible) {
      // Without setAccessible a write needs FINAL cleared and the access any field needs (Field.cc VerifyFieldAccess).
      if (Modifier.isFinal(mods)
          || !ArtAccess.artAllows(caller, f.getDeclaringClass(), mods, isStatic ? null : receiver)) return null;
    }
    if (!isStatic) return accessible ? f : ArtAccess.opened(f);
    int target = CompatTable.targetSdk();
    // Refused: by the JDK, on a copy with the flags as declared (it fails with InternalError on cleared ones).
    if (target <= 0 || target > LAST_WRITING_STATIC_FINALS) return ArtAccess.opened(f);
    Field w = WRITERS.get(f);
    if (w == null) {
      w = writer(f);
      Field raced = WRITERS.putIfAbsent(f, w);
      if (raced != null) w = raced;
    }
    return w;
  }

  /** A copy of a static final field whose writes go through Unsafe; {@code opened} (the JDK refuses) if none can be made. */
  private static Field writer(Field f) {
    Field c = ArtAccess.fresh(f);
    // The JDK's own classes are not ART's: what they keep in constants is left alone.
    if (c == null || ACCESSOR == null || c.getDeclaringClass().getModule().isNamed()) return ArtAccess.opened(f);
    try {
      c.get(null); // Initializes the field's class, whose own initializer would overwrite the value, and fills ACCESSOR.
      Module base = Object.class.getModule();
      Method opens = Module.class.getDeclaredMethod("implAddOpensToAllUnnamed", String.class);
      opens.setAccessible(true);
      opens.invoke(base, "jdk.internal.misc");
      opens.invoke(base, "jdk.internal.reflect");
      Class<?> unsafe = Class.forName("jdk.internal.misc.Unsafe");
      Object u = unsafe.getMethod("getUnsafe").invoke(null);
      Object holder = unsafe.getMethod("staticFieldBase", Field.class).invoke(u, c);
      Object offset = unsafe.getMethod("staticFieldOffset", Field.class).invoke(u, c);
      Class<?> type = c.getType();
      Class<?> as = type.isPrimitive() ? type : Object.class;
      String put = type.isPrimitive()
          ? "put" + Character.toUpperCase(type.getName().charAt(0)) + type.getName().substring(1) : "putReference";
      MethodHandle setter = MethodHandles.insertArguments(MethodHandles.lookup()
          .findVirtual(unsafe, put, MethodType.methodType(void.class, Object.class, long.class, as))
          .bindTo(u), 0, holder, offset).asType(MethodType.methodType(void.class, type));
      MethodHandle getter = MethodHandles.lookup().unreflectGetter(c);
      // The accessor the JDK makes for this type of field, with a setter and not marked read-only.
      Method make = ACCESSOR.get(c).getClass()
          .getDeclaredMethod("fieldAccessor", Field.class, MethodHandle.class, MethodHandle.class, boolean.class);
      make.setAccessible(true);
      ACCESSOR.set(c, make.invoke(null, c, getter, setter, false));
      return c;
    } catch (ReflectiveOperationException | RuntimeException e) {
      System.err.println("[apksim] static final " + f.getDeclaringClass().getName() + "." + f.getName()
          + " cannot be written on this JDK: " + e);
      return ArtAccess.opened(f);
    }
  }

  /** The modifiers the class file gives, whatever was written to this object's. */
  private static int declaredModifiers(Field f) {
    try {
      Field root = ROOT == null ? null : (Field) ROOT.get(f);
      return (root != null ? root : f).getModifiers();
    } catch (IllegalAccessException e) {
      return f.getModifiers();
    }
  }

  /** A field of java.lang.reflect.Field, which reflection's own listing leaves out; a new, accessible object. */
  private static Field fieldOfField(String name) {
    if (DECLARED == null) return null;
    try {
      for (Field x : (Field[]) DECLARED.invoke(Field.class, false)) {
        if (x.getName().equals(name) && x.trySetAccessible()) return x;
      }
    } catch (ReflectiveOperationException e) {
      // Not this JDK's: as if it were not there.
    }
    return null;
  }

  private static Method declaredFields0() {
    try {
      Method m = Class.class.getDeclaredMethod("getDeclaredFields0", boolean.class);
      return m.trySetAccessible() ? m : null;
    } catch (NoSuchMethodException e) {
      return null;
    }
  }
}
