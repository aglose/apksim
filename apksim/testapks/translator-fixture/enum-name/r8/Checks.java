package fixture;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Compiled directly by R8 without ASM rewriting: R8 renames the referenced enum fields, drops sput-object
 * for unreferenced constants (UNUSED_EARLY, C03..C19, C21..C23), and spills registers past v15. */
public class Checks {
  public enum Mode {
    UNUSED_EARLY, FIRST, SECOND, C03, C04, C05, C06, C07, C08, C09,
    C10, C11, C12, C13, C14, C15, C16, C17, C18, C19,
    C20, C21, C22, C23
  }

  @Retention(RetentionPolicy.RUNTIME)
  public @interface Option { Mode value() default Mode.FIRST; }

  @Option static class Default {}
  @Option(Mode.SECOND) static class Explicit {}
  @Option(Mode.C20) static class High {}

  public static String run() {
    if (!Mode.FIRST.name().equals("FIRST")) return "enum name";
    if (Default.class.getAnnotation(Option.class).value() != Mode.FIRST) return "default";
    if (Explicit.class.getAnnotation(Option.class).value() != Mode.SECOND) return "explicit";
    if (High.class.getAnnotation(Option.class).value() != Mode.C20) return "ordinal 20";
    if (Mode.values().length != 24) return "values length";
    return "";
  }

  public static void main(String[] args) { System.out.println("result: [" + run() + "]"); }
}
