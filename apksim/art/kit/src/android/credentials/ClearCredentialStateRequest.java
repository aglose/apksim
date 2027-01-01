package android.credentials;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** Asks the providers to forget who is signed in. */
public final class ClearCredentialStateRequest implements Parcelable {
  public static final Creator<ClearCredentialStateRequest> CREATOR = new Creator<ClearCredentialStateRequest>() {
    @Override public ClearCredentialStateRequest createFromParcel(Parcel in) { return new ClearCredentialStateRequest(in.readBundle()); }
    @Override public ClearCredentialStateRequest[] newArray(int n) { return new ClearCredentialStateRequest[n]; }
  };
  private final Bundle data;

  public ClearCredentialStateRequest(Bundle data) { this.data = Objects.requireNonNull(data, "data must not be null"); }
  public Bundle getData() { return data; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeBundle(data); }
  @Override public String toString() { return "ClearCredentialStateRequest {data=" + data + "}"; }
}
