package org.robolectric.util.reflector;

// apksim's copy of Robolectric 4.18.1's Reflector, ahead of utils-reflector on the class path.
// Checks for build-time pre-generated $$ApksimReflector classes (emitted into android-all-flat.jar by
// FrameworkFlattener) before touching ReflectorClassWriter / org.objectweb.asm. This keeps ~43 ASM classes out of
// memory on warm-cache / per-APK AOT launches and moves ~50+ $$Reflector$$ proxy classes from unshared private
// Metaspace into clean shared RO pages in app.aot. Falls back to runtime ASM generation for custom test reflectors.

import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationTargetException;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

public class Reflector {
  public static final String PREGEN_SUFFIX = "$$ApksimReflector";
  private static final AtomicInteger COUNTER = new AtomicInteger();
  private static final Map<Class<?>, Constructor<?>> cache = new ConcurrentHashMap<>();
  private static final Map<Class<?>, Object> staticReflectorCache = new ConcurrentHashMap<>();

  public static <T> T reflector(Class<T> iClass) {
    return reflector(iClass, null);
  }

  @SuppressWarnings("unchecked")
  public static <T> T reflector(Class<T> iClass, Object target) {
    if (target == null && staticReflectorCache.containsKey(iClass)) {
      return (T) staticReflectorCache.get(iClass);
    }

    Constructor<? extends T> ctor = (Constructor<? extends T>) cache.get(iClass);
    try {
      if (ctor == null) {
        Class<?> targetClass = determineTargetClass(iClass);
        Class<? extends T> reflectorClass = createReflectorClass(iClass, targetClass);
        ctor = reflectorClass.getConstructor(targetClass);
        ctor.setAccessible(true);
        cache.put(iClass, ctor);
      }

      T instance = ctor.newInstance(target);
      if (target == null) {
        staticReflectorCache.put(iClass, instance);
      }
      return instance;
    } catch (NoSuchMethodException | InstantiationException | IllegalAccessException e) {
      throw new IllegalStateException(e);
    } catch (InvocationTargetException e) {
      if (e.getTargetException() instanceof RuntimeException re) {
        throw re;
      }
      throw new IllegalStateException(e);
    }
  }

  public static Class<?> determineTargetClass(Class<?> iClass) {
    ForType forType = iClass.getAnnotation(ForType.class);
    if (forType == null) {
      throw new IllegalArgumentException("no @ForType annotation found for " + iClass);
    }
    Class<?> targetClass = forType.value();
    if (targetClass.equals(void.class)) {
      String forClassName = forType.className();
      if (forClassName.isEmpty()) {
        throw new IllegalArgumentException("no value or className given for @ForType for " + iClass);
      }
      try {
        targetClass = Class.forName(forClassName, false, iClass.getClassLoader());
      } catch (ClassNotFoundException e) {
        throw new IllegalArgumentException("failed to resolve @ForType class for " + iClass, e);
      }
    }
    return targetClass;
  }

  @SuppressWarnings("unchecked")
  private static <T> Class<? extends T> createReflectorClass(Class<T> iClass, Class<?> targetClass) {
    String pregenName = iClass.getName() + PREGEN_SUFFIX;
    try {
      Class<?> pregen = Class.forName(pregenName, false, iClass.getClassLoader());
      if (iClass.isAssignableFrom(pregen)) {
        return (Class<? extends T>) pregen;
      }
    } catch (ClassNotFoundException | LinkageError ignored) {
      // Not pre-generated (e.g., APKSIM_FLAT_FRAMEWORK=0 or a custom test reflector): generate at runtime.
    }
    return RuntimeGen.create(iClass, targetClass);
  }

  /** Build-time helper called by FrameworkFlattener to emit a pre-generated reflector class. */
  public static byte[] pregenerate(Class<?> iClass, Class<?> targetClass, String reflectorClassName) {
    return RuntimeGen.getBytecode(iClass, targetClass, reflectorClassName);
  }

  /** Isolated so ReflectorClassWriter and org.objectweb.asm are never loaded when pre-generated reflectors hit. */
  private static final class RuntimeGen {
    @SuppressWarnings("unchecked")
    static <T> Class<? extends T> create(Class<T> iClass, Class<?> targetClass) {
      String reflectorClassName = iClass.getName() + "$$Reflector" + COUNTER.getAndIncrement();
      byte[] bytecode = getBytecode(iClass, targetClass, reflectorClassName);
      Class<?> proxyClass = UnsafeAccess.defineClass(iClass, reflectorClassName, bytecode);
      return proxyClass.asSubclass(iClass);
    }

    static byte[] getBytecode(Class<?> iClass, Class<?> targetClass, String reflectorClassName) {
      ReflectorClassWriter writer = new ReflectorClassWriter(iClass, targetClass, reflectorClassName);
      writer.write();
      return writer.toByteArray();
    }
  }
}
