package fixture;

/**
 * Single-block self-loop: {@code spin} has one DEX basic block whose final {@code goto} jumps back to entry.
 * Liveness must still see registers read across the back-edge; otherwise direct store elision drops the update to
 * {@code n} and every iteration observes {@code 1}.
 */
public final class Checks {
  private static final class Stop extends RuntimeException {}

  private static final int[] seen = new int[3];
  private static int calls;

  private static void observe(int n) {
    if (calls < seen.length) seen[calls] = n;
    if (++calls >= 3) throw new Stop();
  }

  private static void spin(int n) {
    while (true) {
      n = n + 1;
      observe(n);
    }
  }

  public static String run() {
    calls = 0;
    seen[0] = seen[1] = seen[2] = 0;
    try {
      spin(0);
      return "spin returned\n";
    } catch (Stop expected) {
      // Exited after three observations.
    }
    if (seen[0] != 1 || seen[1] != 2 || seen[2] != 3) {
      return "single-block self-loop: expected [1, 2, 3], got ["
          + seen[0] + ", " + seen[1] + ", " + seen[2] + "]\n";
    }
    return "";
  }
}
