package fixture;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

public class Checks {
  public enum Mode { a, b, c, d, e, f, g, h, i }

  @Retention(RetentionPolicy.RUNTIME)
  public @interface Option { Mode value() default Mode.a; }

  @Option static class Default {}
  @Option(Mode.b) static class Explicit {}

  @Option(Mode.i) static class Last {}

  public static String run() {
    if (!Mode.a.name().equals("FIRST")) return "enum name";
    if (Default.class.getAnnotation(Option.class).value() != Mode.a) return "default";
    if (Explicit.class.getAnnotation(Option.class).value() != Mode.b) return "explicit";
    if (Last.class.getAnnotation(Option.class).value() != Mode.i) return "ordinal 8";
    return "";
  }

  public static void main(String[] args) { System.out.println("result: [" + run() + "]"); }
}
