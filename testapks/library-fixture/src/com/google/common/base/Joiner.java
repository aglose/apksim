package com.google.common.base;

/**
 * The app's own Joiner, in the shape R8 leaves Guava's in a minified app: the private constructors merged into one
 * that takes (String, int), which the runtime's Guava lacks. Loaded from the runtime's jar instead, the call in
 * dev.apksim.libfixture.Main fails with NoSuchMethodError, as a Media3 player did.
 */
public final class Joiner {
  private final String separator;
  private final int mode;

  public Joiner(String separator, int mode) {
    this.separator = separator;
    this.mode = mode;
  }

  public static Joiner on(String separator) {
    return new Joiner(separator, 0);
  }

  public String join(Iterable<?> parts) {
    StringBuilder b = new StringBuilder("app-joiner:");
    String sep = "";
    for (Object p : parts) {
      b.append(sep).append(p);
      sep = separator;
    }
    return b.toString();
  }
}
