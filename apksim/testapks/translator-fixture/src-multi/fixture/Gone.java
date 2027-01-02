package fixture;

/** In no DEX file: a call that does not resolve. */
public final class Gone {
  private Gone() {}

  public static long b() {
    return System.nanoTime();
  }
}
