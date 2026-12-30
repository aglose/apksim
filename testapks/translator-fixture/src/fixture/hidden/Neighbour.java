package fixture.hidden;

import fixture.ProtectedSibling;

/** In the declaring class's package, so each access is legal as it is, and the closest shared superclass is one it may not name. */
public class Neighbour extends ProtectedSibling.Left {
  public Neighbour(String value) {
    super(value);
  }

  public String readSibling(ProtectedSibling.Right other) {
    String before = other.readValue() + " " + other.note + " " + other.count;
    other.note = "changed";
    other.count += 1L << 40;
    return before + ", " + other.note + " " + other.count;
  }
}
