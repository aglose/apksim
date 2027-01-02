package fixture.hidden;

import java.lang.reflect.Field;
import java.util.function.Supplier;

/** Final fields another package writes through reflection (fixture.FinalFields). No value is a compile-time constant. */
public class Finals {
  private final String delegate;
  public final Object open = new Object[0];
  private static final String NAME = new String("name");
  private static final Supplier<String> MAKER = () -> "maker";
  private static final boolean Z = Boolean.parseBoolean("false");
  private static final byte B = Byte.parseByte("1");
  private static final char C = "c".charAt(0);
  private static final short S = Short.parseShort("1");
  private static final int I = Integer.parseInt("1");
  private static final long J = Long.parseLong("1");
  private static final float F = Float.parseFloat("1");
  private static final double D = Double.parseDouble("1");
  public static final String SHOWN = new String("shown");

  public Finals(String delegate) {
    this.delegate = delegate;
  }

  public String delegate() {
    return delegate;
  }

  public static String statics() {
    return NAME + " " + MAKER.get() + " " + Z + " " + B + " " + C + " " + S + " " + I + " " + J + " " + F + " " + D + " " + SHOWN;
  }

  /** FINAL cleared by the caller, no setAccessible: the declaring class may write its own private field. */
  public String writeOwn(Field f, String value) throws IllegalAccessException {
    f.set(this, value);
    return delegate;
  }

  /** Not initialized until its field is written: its initializer must not run after the write. */
  public static class Late {
    static final StringBuilder LOG = new StringBuilder("init");
    private static final String VALUE = new String(LOG.toString());

    public static String value() {
      return VALUE;
    }
  }
}
