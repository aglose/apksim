package dev.apksim.isoshared;

/** In all three APKs, as a library is: a crash in it is its caller's. */
public final class Shared {
  private Shared() {}

  public static void fail(String message) {
    throw new IllegalStateException(message);
  }
}
