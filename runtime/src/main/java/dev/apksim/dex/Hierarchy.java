package dev.apksim.dex;

/**
 * What the translator may ask about the classes of the whole app, which one DEX file does not hold: R8 puts a class
 * and its superclass or interfaces in different files (classes4.dex and classes9.dex). {@code null} means the class is
 * not the app's (the framework, a library on the class path).
 */
@FunctionalInterface
public interface Hierarchy {
  /**
   * A class's superclass (null for none), its listed interfaces, the access flags of the method
   * {@code name + descriptor} if it declares that itself, else -1, and whether that method is a plain wrapper of
   * {@code System.nanoTime()} ({@link DexFile#wrapsNanoTime}). A descriptor that is a type asks about a field instead.
   * {@code isPublic} is the class's own flag in the DEX file.
   */
  record Shape(String superclass, String[] interfaces, int access, boolean wrapsNanoTime, boolean isPublic) {
    /** Class definition {@code def} of {@code dex}. */
    public static Shape of(DexFile dex, int def, String member, String descriptor) {
      boolean isPublic = (dex.classAccess(def) & 0x1) != 0;
      if (descriptor.charAt(0) != '(') {
        return new Shape(dex.superclassOf(def), dex.interfacesOf(def), dex.fieldAccess(def, member, descriptor), false,
            isPublic);
      }
      DexFile.Declaration method = dex.declared(def, member, descriptor);
      return new Shape(dex.superclassOf(def), dex.interfacesOf(def), method == null ? -1 : method.access(),
          method != null && dex.wrapsNanoTime(method, descriptor), isPublic);
    }

    public boolean declares() {
      return access >= 0;
    }
  }

  Shape of(String internalName, String member, String descriptor);

  /** One DEX file's view: what the translator knew before the app's other files were consulted. */
  static Hierarchy of(DexFile dex) {
    return (cls, name, desc) -> {
      int def = dex.classDefIndex(cls);
      return def < 0 ? null : Shape.of(dex, def, name, desc);
    };
  }
}
