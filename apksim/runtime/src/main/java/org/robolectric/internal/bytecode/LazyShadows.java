package org.robolectric.internal.bytecode;

/**
 * Package-private bridge to {@link ShadowMap.Builder#addShadowClass(String, String, boolean)} so apksim registers
 * its override shadows by class name without eagerly loading 60+ shadow classes and their Android framework targets.
 */
public final class LazyShadows {
  private LazyShadows() {}

  public static void add(ShadowMap.Builder builder, String realClassName, String shadowClassName, boolean callNativeByDefault) {
    builder.addShadowClass(realClassName, shadowClassName, callNativeByDefault);
  }
}
