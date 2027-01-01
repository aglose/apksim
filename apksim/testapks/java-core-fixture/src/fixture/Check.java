package fixture;

import java.util.Arrays;
import java.util.Objects;

/** The fixture's assertions. */
final class Check {
  interface Work { void run() throws Exception; }

  static void same(Object expected, Object actual) {
    if (!Objects.deepEquals(expected, actual)) throw new AssertionError("expected " + show(expected) + ", got " + show(actual));
  }
  static void yes(boolean value, String what) { if (!value) throw new AssertionError(what); }

  static <T extends Throwable> T fails(Class<T> type, Work work) {
    try { work.run(); }
    catch (Throwable t) {
      if (type.isInstance(t)) return type.cast(t);
      throw new AssertionError("expected " + type.getName() + ", got " + t, t);
    }
    throw new AssertionError("expected " + type.getName());
  }

  private static String show(Object value) {
    return value instanceof Object[] ? Arrays.deepToString((Object[]) value) : value instanceof byte[] ? Arrays.toString((byte[]) value) : String.valueOf(value);
  }
}
