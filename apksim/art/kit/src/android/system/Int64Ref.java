package android.system;

/** A long that a call changes. */
public class Int64Ref {
  public long value;
  public Int64Ref(long value) { this.value = value; }
  @Override public String toString() { return "Int64Ref[" + value + "]"; }
}
