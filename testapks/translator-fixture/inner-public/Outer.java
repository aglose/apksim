package fixture.other;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

public class Outer {
  @Retention(RetentionPolicy.RUNTIME)
  public @interface InnerAnnot {
    int v() default 7;
  }

  public static class PublicNested {
    public static int value() {
      return 11;
    }
  }

  protected static class ProtectedNested {
    public static int value() {
      return 13;
    }
  }

  static class PackageNested {}

  private static class PrivateNested {}

  public static Class<?> packageNestedClass() {
    return PackageNested.class;
  }

  public static Class<?> privateNestedClass() {
    return PrivateNested.class;
  }
}
