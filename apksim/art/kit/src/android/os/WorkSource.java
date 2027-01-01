package android.os;

/** Whom to charge for battery use. An app sees only whether two are equal, since only the system may name others. */
public class WorkSource implements Parcelable {
  public WorkSource() {}
  public WorkSource(WorkSource from) {}
  public void clear() {}
  public void set(WorkSource other) {}
  public boolean diff(WorkSource other) { return false; }
  public boolean add(WorkSource other) { return false; }
  public boolean remove(WorkSource other) { return false; }
  @Override public boolean equals(Object o) { return o instanceof WorkSource; }
  @Override public int hashCode() { return 0; }
  @Override public String toString() { return "WorkSource{}"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {}
  public static final Parcelable.Creator<WorkSource> CREATOR = new Parcelable.Creator<WorkSource>() {
    @Override public WorkSource createFromParcel(Parcel in) { return new WorkSource(); }
    @Override public WorkSource[] newArray(int size) { return new WorkSource[size]; }
  };
}
