package android.content;

import android.os.Parcel;
import android.os.Parcelable;

/** Names a state of the app that shortcuts and notifications point at. */
public final class LocusId implements Parcelable {
  private final String id;
  public LocusId(String id) { if (id == null || id.isEmpty()) throw new IllegalArgumentException("id cannot be empty"); this.id = id; }
  public String getId() { return id; }
  @Override public boolean equals(Object o) { return o instanceof LocusId l && id.equals(l.id); }
  @Override public int hashCode() { return 31 + id.hashCode(); }
  @Override public String toString() { return "LocusId[" + id.length() + "_chars]"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) { dest.writeString(id); }
  public static final Parcelable.Creator<LocusId> CREATOR = new Parcelable.Creator<>() {
    @Override public LocusId createFromParcel(Parcel in) { return new LocusId(in.readString()); }
    @Override public LocusId[] newArray(int size) { return new LocusId[size]; }
  };
}
