package android.os;

import android.util.SparseArray;

/** Effects for all motors or for individually addressed ones. */
public abstract class CombinedVibration implements Parcelable {
  CombinedVibration() {}
  final VibrationEffect defaultEffect() { return ((Made) this).effects.get(-1); }
  private static final class Made extends CombinedVibration {
    final SparseArray<VibrationEffect> effects; // -1 for every motor
    Made(SparseArray<VibrationEffect> effects) { this.effects = effects; }
    @Override public void writeToParcel(Parcel p, int f) {
      p.writeInt(effects.size());
      for (int i = 0; i < effects.size(); i++) { p.writeInt(effects.keyAt(i)); p.writeParcelable(effects.valueAt(i), f); }
    }
    @Override public boolean equals(Object o) { return o instanceof Made && ((Made) o).effects.contentEquals(effects); }
    @Override public int hashCode() { return effects.contentHashCode(); }
    @Override public String toString() { return "CombinedVibration" + effects; }
  }
  public static final Creator<CombinedVibration> CREATOR = new Creator<CombinedVibration>() {
    @Override public CombinedVibration createFromParcel(Parcel p) {
      SparseArray<VibrationEffect> effects = new SparseArray<>();
      for (int i = p.readInt(); i > 0; i--) effects.put(p.readInt(), p.readParcelable(null));
      return new Made(effects);
    }
    @Override public CombinedVibration[] newArray(int size) { return new CombinedVibration[size]; }
  };
  @Override public int describeContents() { return 0; }
  public static CombinedVibration createParallel(VibrationEffect effect) {
    SparseArray<VibrationEffect> one = new SparseArray<>();
    one.put(-1, java.util.Objects.requireNonNull(effect));
    return new Made(one);
  }
  public static ParallelCombination startParallel() { return new ParallelCombination(); }
  public static final class ParallelCombination {
    private final SparseArray<VibrationEffect> effects = new SparseArray<>();
    ParallelCombination() {}
    public ParallelCombination addVibrator(int id, VibrationEffect effect) { effects.put(id, java.util.Objects.requireNonNull(effect)); return this; }
    public CombinedVibration combine() {
      if (effects.size() == 0) throw new IllegalStateException("Combination must have at least one element to combine.");
      return new Made(effects);
    }
  }
}
