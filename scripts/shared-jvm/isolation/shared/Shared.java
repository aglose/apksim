package dev.apksim.isoshared;

/** In all three APKs, as a library is: a crash in it is its caller's. */
public final class Shared implements Runnable {
  @Override public void run() {
    fail("library boom");
  }

  public static void fail(String message) {
    throw new IllegalStateException(message);
  }
}
