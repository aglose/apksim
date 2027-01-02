package android.content;

import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;

/** What one operation of a batch gave. */
public class ContentProviderResult implements Parcelable {
  public final Uri uri;
  public final Integer count;
  public final Bundle extras;
  public final Throwable exception;

  private ContentProviderResult(Uri uri, Integer count, Bundle extras, Throwable exception) { this.uri = uri; this.count = count; this.extras = extras; this.exception = exception; }
  public ContentProviderResult(Uri uri) { this(java.util.Objects.requireNonNull(uri), null, null, null); }
  public ContentProviderResult(int count) { this(null, count, null, null); }
  public ContentProviderResult(Bundle extras) { this(null, null, java.util.Objects.requireNonNull(extras), null); }
  public ContentProviderResult(Throwable exception) { this(null, null, null, java.util.Objects.requireNonNull(exception)); }
  public ContentProviderResult(Parcel in) {
    this(in.readInt() == 0 ? null : Uri.CREATOR.createFromParcel(in), in.readInt() == 0 ? null : (Integer) in.readInt(), in.readBundle(), (Throwable) in.readSerializable());
  }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(uri == null ? 0 : 1);
    if (uri != null) uri.writeToParcel(out, flags);
    out.writeInt(count == null ? 0 : 1);
    if (count != null) out.writeInt(count);
    out.writeBundle(extras);
    out.writeSerializable(exception);
  }
  @Override public int describeContents() { return 0; }
  public static final Parcelable.Creator<ContentProviderResult> CREATOR = new Parcelable.Creator<>() {
    @Override public ContentProviderResult createFromParcel(Parcel in) { return new ContentProviderResult(in); }
    @Override public ContentProviderResult[] newArray(int size) { return new ContentProviderResult[size]; }
  };
  @Override public String toString() {
    StringBuilder s = new StringBuilder("ContentProviderResult(");
    if (uri != null) s.append("uri=").append(uri).append(' ');
    if (count != null) s.append("count=").append(count).append(' ');
    if (extras != null) s.append("extras=").append(extras).append(' ');
    if (exception != null) s.append("exception=").append(exception).append(' ');
    if (s.charAt(s.length() - 1) == ' ') s.setLength(s.length() - 1);
    return s.append(')').toString();
  }
}
