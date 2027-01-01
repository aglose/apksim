package android.os;

/** How a request for a profile ended. */
public final class ProfilingResult implements Parcelable {
  public static final int ERROR_FAILED_EXECUTING = 4, ERROR_FAILED_INVALID_REQUEST = 7, ERROR_FAILED_NO_DISK_SPACE = 6,
      ERROR_FAILED_POST_PROCESSING = 5, ERROR_FAILED_PROFILING_IN_PROGRESS = 3, ERROR_FAILED_RATE_LIMIT_PROCESS = 2,
      ERROR_FAILED_RATE_LIMIT_SYSTEM = 1, ERROR_NONE = 0, ERROR_UNKNOWN = 8;
  private final int error, trigger;
  private final String path, tag, message;
  ProfilingResult(int error, String path, String tag, String message, int trigger) {
    this.error = error;
    this.path = path;
    this.tag = tag;
    this.message = message;
    this.trigger = trigger;
  }
  public int getErrorCode() { return error; }
  public String getErrorMessage() { return message; }
  public String getResultFilePath() { return path; }
  public String getTag() { return tag; }
  public int getTriggerType() { return trigger; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(error);
    out.writeString(path);
    out.writeString(tag);
    out.writeString(message);
    out.writeInt(trigger);
  }
  public static final Parcelable.Creator<ProfilingResult> CREATOR = new Parcelable.Creator<ProfilingResult>() {
    @Override public ProfilingResult createFromParcel(Parcel in) {
      return new ProfilingResult(in.readInt(), in.readString(), in.readString(), in.readString(), in.readInt());
    }
    @Override public ProfilingResult[] newArray(int size) { return new ProfilingResult[size]; }
  };
  @Override public boolean equals(Object o) {
    if (!(o instanceof ProfilingResult)) return false;
    ProfilingResult r = (ProfilingResult) o;
    return error == r.error && trigger == r.trigger && java.util.Objects.equals(path, r.path) && java.util.Objects.equals(tag, r.tag) && java.util.Objects.equals(message, r.message);
  }
  @Override public int hashCode() { return java.util.Objects.hash(error, path, tag, message, trigger); }
}
