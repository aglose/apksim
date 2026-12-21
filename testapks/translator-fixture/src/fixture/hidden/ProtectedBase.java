package fixture.hidden;

/** Cross-package base with a protected method, used by {@code fixture.ProtectedSibling}. */
public class ProtectedBase {
  private final String value;

  public ProtectedBase(String value) {
    this.value = value;
  }

  protected String readValue() {
    return value;
  }
}
