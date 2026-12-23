package fixture.hidden;

/** The superclass of {@code fixture.ProtectedSibling}'s classes, in another package. */
public class ProtectedBase {
  private final String value;

  public ProtectedBase(String value) {
    this.value = value;
  }

  protected String readValue() {
    return value;
  }
}
