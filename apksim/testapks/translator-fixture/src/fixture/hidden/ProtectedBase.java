package fixture.hidden;

/** The superclass of {@code fixture.ProtectedSibling}'s classes, in another package. */
public class ProtectedBase {
  private final String value;
  /** What {@code Item} reads and writes on a sibling: play-services-measurement's zzjk.zzs. */
  protected String note;
  protected long count;

  public ProtectedBase(String value) {
    this.value = value;
    note = value + "'s note";
    count = value.length();
  }

  protected String readValue() {
    return value;
  }
}
