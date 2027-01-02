package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.util.HashSet;
import java.util.Set;

/**
 * Platform classes that are plain Java, such as android.util.ArrayMap. They are DEX code of this project (art/kit),
 * run like the app's own, so apps can subclass and reflect on them and the compiler can compile them.
 */
final class Kit {
  private static final Set<String> TYPES = new HashSet<>();

  static {
    DexFile dex = file();
    int[] definitions = dex.classDefsByType();
    for (int i = 0; i < definitions.length; i++) if (definitions[i] >= 0) TYPES.add(dex.type(i));
    TYPES.remove("Landroid/text/TextUtils$TruncateAt;"); // the engine's text layout uses its own
  }

  private Kit() {}

  static boolean has(String type) { return TYPES.contains(type); }
  /** Whether a type runs as DEX code, the app's or this kit's, so that its methods may override a host class's. */
  static boolean code(String type) { return !type.startsWith("Landroid/") || TYPES.contains(type); }
  static DexFile file() { return new DexFile(JarFiles.kit()); }
}
