package dev.apksim;

import dev.apksim.dex.DexFile;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * The public methods of an app's class with an annotation, where reflection cannot say: HotSpot resolves the types of
 * all of a class's methods to list one, and throws NoClassDefFoundError when any names a class the app lacks (a library's
 * optional dependency). ART does not. The names are the DEX file's, and only the types of the methods asked for are loaded.
 */
public final class AnnotatedMethods {
  private AnnotatedMethods() {}

  /** A method, and what calls it with the object first, a static one too. */
  public record Found(String name, MethodHandle handle) {}

  /** Those of {@code c} and what it inherits, as getMethods() has them; {@code annotation} is "a/b/C". One whose own types are missing is left out, which the log says. */
  public static List<Found> of(Class<?> c, String annotation) {
    Set<Class<?>> above = new LinkedHashSet<>();
    for (Class<?> k = c; k != null; k = k.getSuperclass()) above.add(k);
    for (Class<?> k = c; k != null; k = k.getSuperclass()) interfaces(k, above);
    List<Found> out = new ArrayList<>();
    List<AppClasses.Definition> below = new ArrayList<>();
    for (Class<?> k : above) {
      AppClasses.Definition at = AppClasses.definition(k);
      if (at == null) {
        // The runtime's own classes have none of these. An app's that is not found is one of an adb test run (LiveInstrumentation).
        if (k.getClassLoader() != null && k.getClassLoader() != AnnotatedMethods.class.getClassLoader()) {
          System.err.println("[apksim] cannot read the methods of " + k.getName() + ", which name a class the app lacks");
        }
        continue;
      }
      for (DexFile.MethodRef m : at.dex().methodsAnnotated(at.def(), annotation)) {
        int access = at.dex().methodAccess(at.def(), m.name(), m.descriptor());
        if (!Modifier.isPublic(access) || Modifier.isStatic(access) && k.isInterface() && k != c) continue;
        if (below.stream().anyMatch(b -> b.dex().declaresMethod(b.def(), m.name(), m.descriptor()))) continue;  // overridden
        try {
          MethodType type = MethodType.fromMethodDescriptorString(m.descriptor(), k.getClassLoader());
          MethodHandles.Lookup lookup = MethodHandles.privateLookupIn(k, MethodHandles.lookup());
          MethodHandle h = Modifier.isStatic(access)
              ? MethodHandles.dropArguments(lookup.findStatic(k, m.name(), type), 0, Object.class)
              : lookup.findVirtual(k, m.name(), type);
          out.add(new Found(m.name(), h));
        } catch (ReflectiveOperationException | TypeNotPresentException | LinkageError e) {
          System.err.println("[apksim] left out: " + k.getName() + "." + m.name() + m.descriptor() + ": " + e);
        }
      }
      below.add(at);
    }
    return out;
  }

  private static void interfaces(Class<?> c, Set<Class<?>> out) {
    for (Class<?> i : c.getInterfaces()) {
      if (out.add(i)) interfaces(i, out);
    }
  }
}
