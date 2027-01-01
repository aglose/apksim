package android.util;

import java.util.Objects;

@SuppressWarnings({"unchecked", "rawtypes"})
public final class Range {
  private final Comparable lower, upper;

  public Range(Comparable lower, Comparable upper) {
    this.lower = Objects.requireNonNull(lower, "lower must not be null");
    this.upper = Objects.requireNonNull(upper, "upper must not be null");
    if (lower.compareTo(upper) > 0) throw new IllegalArgumentException("lower must be less than or equal to upper");
  }
  public static Range create(Comparable lower, Comparable upper) { return new Range(lower, upper); }
  public Comparable getLower() { return lower; }
  public Comparable getUpper() { return upper; }
  public boolean contains(Comparable value) {
    Objects.requireNonNull(value, "value must not be null");
    return value.compareTo(lower) >= 0 && value.compareTo(upper) <= 0;
  }
  public boolean contains(Range r) { return r.lower.compareTo(lower) >= 0 && r.upper.compareTo(upper) <= 0; }
  public Comparable clamp(Comparable value) { return value.compareTo(lower) < 0 ? lower : value.compareTo(upper) > 0 ? upper : value; }
  public Range intersect(Range r) { return intersect(r.lower, r.upper); }
  public Range intersect(Comparable low, Comparable high) {
    return new Range(lower.compareTo(low) >= 0 ? lower : low, upper.compareTo(high) <= 0 ? upper : high);
  }
  public Range extend(Range r) { return extend(r.lower, r.upper); }
  public Range extend(Comparable value) { return extend(value, value); }
  public Range extend(Comparable low, Comparable high) {
    return new Range(lower.compareTo(low) <= 0 ? lower : low, upper.compareTo(high) >= 0 ? upper : high);
  }
  @Override public boolean equals(Object o) { return o instanceof Range r && lower.equals(r.lower) && upper.equals(r.upper); }
  @Override public int hashCode() { return (31 + lower.hashCode()) * 31 ^ upper.hashCode(); }
  @Override public String toString() { return String.format("[%s, %s]", lower, upper); }
}
