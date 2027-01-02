package fixture;

import fixture.other.Outer;
import java.lang.reflect.Modifier;

public class Checks {
  @Outer.InnerAnnot(v = 77)
  public static class AnnotatedSample {}

  static class SubOuter extends Outer {
    static int callProtectedNested() {
      return ProtectedNested.value();
    }
  }

  public static String run() throws Exception {
    StringBuilder out = new StringBuilder();
    Outer.InnerAnnot ia = AnnotatedSample.class.getAnnotation(Outer.InnerAnnot.class);
    if (ia == null || ia.v() != 77) out.append("InnerAnnot got ").append(ia == null ? "null" : ia.v()).append('\n');
    if (!Modifier.isPublic(Outer.InnerAnnot.class.getModifiers())) out.append("InnerAnnot not public\n");
    if (!Modifier.isPublic(Outer.PublicNested.class.getModifiers())) out.append("PublicNested not public\n");
    if (Outer.PublicNested.value() != 11) out.append("PublicNested.value mismatch\n");
    if (SubOuter.callProtectedNested() != 13) out.append("ProtectedNested.value mismatch\n");
    if (Modifier.isPublic(Outer.packageNestedClass().getModifiers())) out.append("PackageNested promoted to public\n");
    if (Modifier.isPublic(Outer.privateNestedClass().getModifiers())) out.append("PrivateNested promoted to public\n");
    try {
      Outer.packageNestedClass().getDeclaredConstructor().newInstance();
      out.append("PackageNested accessible across packages\n");
    } catch (IllegalAccessException expected) {
    }
    return out.toString();
  }
}
