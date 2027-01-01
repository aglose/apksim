package android.credentials;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** A password, passkey or token, as its type lays it out in a bundle. */
public final class Credential implements Parcelable {
  public static final String TYPE_PASSWORD_CREDENTIAL = "android.credentials.TYPE_PASSWORD_CREDENTIAL";
  public static final Creator<Credential> CREATOR = new Creator<Credential>() {
    @Override public Credential createFromParcel(Parcel in) { return new Credential(in.readString(), in.readBundle()); }
    @Override public Credential[] newArray(int n) { return new Credential[n]; }
  };
  private final String type;
  private final Bundle data;

  public Credential(String type, Bundle data) {
    if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be empty");
    this.type = type;
    this.data = Objects.requireNonNull(data, "data must not be null");
  }
  public String getType() { return type; }
  public Bundle getData() { return data; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeString(type); out.writeBundle(data); }
  @Override public String toString() { return "Credential {type=" + type + ", data=" + data + "}"; }
}
