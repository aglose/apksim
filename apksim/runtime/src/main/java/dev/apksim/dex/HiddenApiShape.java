package dev.apksim.dex;

/**
 * How LSPosed's AndroidHiddenApiBypass is told from other code, and which of its methods an engine answers: {@link HiddenApis}
 * on the default one, android.os.HiddenMembers (art/kit) on ART. Apart from HiddenApis because art.jar has no ASM.
 */
public final class HiddenApiShape {
  private HiddenApiShape() {}

  /** Nothing but this library's kind of code names this field. */
  static final String MARK = DexFile.ART_MEMBER;

  private static final String CLASS = "Ljava/lang/Class;";
  private static final String OBJECT = "Ljava/lang/Object;";
  private static final String STRING = "Ljava/lang/String;";

  /** Asked of each class: only files that hold such a library look at the code. */
  public static boolean possible(DexFile dex) { return dex.namesArtMembers(); }

  /**
   * Whether the class whose {@code n} direct methods are at {@code directMethods} is the library's: its static initializer
   * asks for {@code getUnsafe} and a direct method names ART's field (the initializer up to version 6.1, readOffsetData in
   * 6.2). Not asked for: a method that is answered here. R8 can leave none, as it inlines them and takes constant arguments
   * out, and then an initializer that returns still turns the app's error into an exception, which more of them catch.
   */
  public static boolean isLibrary(DexFile dex, int directMethods, int n) {
    boolean mark = false;
    boolean unsafe = false;
    DexFile.Cursor cur = dex.new Cursor(directMethods);
    int idx = 0;
    for (int i = 0; i < n; i++) {
      idx += cur.uleb();
      cur.uleb();
      int code = cur.uleb();
      if (code == 0) continue;
      mark |= names(dex, code, MARK);
      unsafe |= dex.method(idx).name().equals("<clinit>") && names(dex, code, "getUnsafe");
    }
    return mark && unsafe;
  }

  /** Whether the code at {@code code} loads the string {@code what}. */
  private static boolean names(DexFile dex, int code, String what) {
    int p = code + 16;
    int end = p + dex.i32(code + 12) * 2;
    while (p < end) {
      int unit = dex.u16(p);
      int op = unit & 0xff;
      int length = DexUnits.of(op);
      if (length == 0 || (op == 0 && unit != 0)) return false; // the switch and array tables, after the code
      if ((op == 0x1a || op == 0x1b) && dex.string(op == 0x1a ? dex.u16(p + 2) : dex.i32(p + 2)).equals(what)) return true;
      p += length * 2;
    }
    return false;
  }

  /** The method here that answers for one of the library's, or null for one that runs as it is. */
  public static String answer(DexFile.MethodRef m, boolean isStatic) {
    if (!isStatic) return null;
    return switch (m.descriptor()) {
      case "(" + CLASS + OBJECT + STRING + "[" + OBJECT + ")" + OBJECT -> "invoke";
      case "(" + CLASS + "[" + OBJECT + ")" + OBJECT -> "newInstance";
      case "(" + CLASS + STRING + "[" + CLASS + ")Ljava/lang/reflect/Method;" -> "getDeclaredMethod";
      case "(" + CLASS + "[" + CLASS + ")Ljava/lang/reflect/Constructor;" -> "getDeclaredConstructor";
      // Three methods of these types: told apart by name, so not after R8.
      case "(" + CLASS + ")Ljava/util/List;" -> switch (m.name()) {
        case "getDeclaredMethods", "getInstanceFields", "getStaticFields" -> m.name();
        default -> null;
      };
      default -> null;
    };
  }
}
