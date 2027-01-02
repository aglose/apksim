package dev.apksim.art;

import java.io.*;
import java.lang.reflect.Modifier;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Which JDK classes an app can see. A descriptor resolves to a host class only when Android has that public
 * class too, so probes such as Class.forName("java.lang.management.ManagementFactory") fail as on a phone.
 * A redirected class keeps its real shape (superclass, interfaces, members), but none of its calls reach the
 * host: {@link HostHooks} and the guest's own files, threads and loaders answer for it.
 */
final class HostApi {
  /** Descriptors of every public library class of the SDK (scripts/art-platform-table.py). */
  private static final Set<String> ANDROID = new HashSet<>(4096);
  static {
    try (InputStream in = HostApi.class.getResourceAsStream("boot.txt")) {
      new String(in.readAllBytes(), StandardCharsets.UTF_8).lines().forEach(name -> ANDROID.add("L" + name + ";"));
    } catch (IOException e) { throw new UncheckedIOException(e); }
    // Libcore implementations that apps also construct by name, outside the public SDK.
    ANDROID.add("Lorg/apache/harmony/xml/ExpatReader;");
    ANDROID.add("Lorg/apache/harmony/xml/parsers/SAXParserFactoryImpl;");
    ANDROID.add("Lorg/apache/harmony/xml/parsers/DocumentBuilderFactoryImpl;");
  }

  // Classes with a virtual implementation. The last ones only matter to Class.forName and metadata.
  private static final Set<String> REDIRECTED = Set.of(
      "java.io.File", "java.io.FileInputStream", "java.io.FileOutputStream", "java.io.FileReader", "java.io.FileWriter",
      "java.io.RandomAccessFile", "java.io.FileDescriptor", "java.lang.Class", "java.lang.ClassLoader",
      "java.lang.Package", "java.lang.Process", "java.lang.ProcessBuilder", "java.lang.Runtime", "java.lang.System",
      "java.lang.Thread", "java.lang.ThreadGroup", "java.lang.ThreadLocal", "java.lang.InheritableThreadLocal",
      "java.lang.reflect.AccessibleObject", "java.lang.reflect.Executable", "java.lang.reflect.Method",
      "java.lang.reflect.Constructor", "java.lang.reflect.Field", "java.lang.reflect.Parameter",
      "java.lang.reflect.Proxy", "java.lang.reflect.Array", "java.net.URLClassLoader", "java.security.SecureClassLoader",
      "java.util.Timer", "java.util.ServiceLoader", "java.lang.ClassValue", "java.util.concurrent.locks.LockSupport", "java.util.zip.ZipFile",
      "java.util.jar.JarFile", "java.nio.file.FileSystems", "java.nio.file.Paths",
      "java.lang.invoke.MethodHandles", "java.lang.invoke.MethodHandles$Lookup",
      "java.lang.invoke.MethodHandle", "java.lang.invoke.MethodType", "java.lang.invoke.VarHandle",
      "java.lang.invoke.LambdaMetafactory", "java.lang.invoke.CallSite", "java.lang.StackWalker",
      "java.util.concurrent.atomic.AtomicReferenceFieldUpdater", "java.util.concurrent.atomic.AtomicIntegerFieldUpdater",
      "java.util.concurrent.atomic.AtomicLongFieldUpdater", "java.io.Console");

  private static final Map<String, Object> TYPES = new ConcurrentHashMap<>();
  private static final Object NONE = new Object();
  private static final Map<Character, Class<?>> PRIMITIVES = Map.of('V', void.class, 'I', int.class, 'J', long.class,
      'Z', boolean.class, 'S', short.class, 'C', char.class, 'B', byte.class, 'F', float.class, 'D', double.class);

  /** The host class for a descriptor, or null when Android has no such class. */
  static Class<?> type(String descriptor) {
    if (descriptor.length() == 1) return PRIMITIVES.get(descriptor.charAt(0));
    Object found = TYPES.get(descriptor);
    if (found == null) TYPES.put(descriptor, found = Objects.requireNonNullElse(find(descriptor), NONE));
    return found == NONE ? null : (Class<?>) found;
  }

  private static Class<?> find(String descriptor) {
    if (descriptor.charAt(0) == '[') {
      Class<?> element = type(descriptor.substring(1));
      return element == null || element == void.class ? null : element.arrayType();
    }
    if (!bootNamed(descriptor)) return null;
    if (!onAndroid(descriptor)) return null;
    String name = descriptor.substring(1, descriptor.length() - 1).replace('/', '.');
    try {
      Class<?> c = Class.forName(name, false, HostApi.class.getClassLoader());
      for (Class<?> outer = c; outer != null; outer = outer.getDeclaringClass())
        if (!Modifier.isPublic(outer.getModifiers()) && !Modifier.isProtected(outer.getModifiers())) return null;
      return c.getModule().isExported(c.getPackageName()) ? c : null;
    } catch (ClassNotFoundException | LinkageError missing) {
      return null;
    }
  }

  /** Names the platform reserves. An APK may still bundle classes below javax, such as javax.inject. */
  static boolean bootNamed(String descriptor) {
    return descriptor.startsWith("Ljava/") || descriptor.startsWith("Ljavax/") || descriptor.startsWith("Lorg/w3c/dom/")
        || descriptor.startsWith("Lorg/xml/sax/") || descriptor.startsWith("Lorg/apache/harmony/xml/");
  }

  /** A class of the boot library, whether or not this engine can supply it. */
  static boolean boot(String descriptor) {
    return descriptor.startsWith("Ljava/") || bootNamed(descriptor) && type(descriptor) != null;
  }

  /** Android has the class even when this JDK is too old for it. */
  static boolean onAndroid(String descriptor) { return ANDROID.contains(descriptor); }

  /** A class of the engine's own whose objects are equal only to themselves. */
  static boolean identity(String descriptor) { 
    Class<?> c = type(descriptor);
    return c != null && redirected(c) && c != File.class;
  }

  static boolean virtual(String descriptor) {
    Class<?> c = type(descriptor);
    return c != null && redirected(c);
  }

  static boolean redirected(Class<?> c) { return REDIRECTED.contains(c.getName()); }

  /** A JDK implementation class (for example an unmodifiable list) reports the nearest name Android also has. */
  static Class<?> visible(Class<?> c) {
    while (c != null && type(c.descriptorString()) == null) c = c.getSuperclass();
    return c;
  }

  private HostApi() {}
}
