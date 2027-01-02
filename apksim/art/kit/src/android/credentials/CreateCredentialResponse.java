package android.credentials;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** What a provider gave for a credential it saved. */
public final class CreateCredentialResponse implements Parcelable {
  public static final Creator<CreateCredentialResponse> CREATOR = new Creator<CreateCredentialResponse>() {
    @Override public CreateCredentialResponse createFromParcel(Parcel in) { return new CreateCredentialResponse(in.readBundle()); }
    @Override public CreateCredentialResponse[] newArray(int n) { return new CreateCredentialResponse[n]; }
  };
  private final Bundle data;

  public CreateCredentialResponse(Bundle data) { this.data = Objects.requireNonNull(data, "data must not be null"); }
  public Bundle getData() { return data; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeBundle(data); }
  @Override public String toString() { return "CreateCredentialResponse {data=" + data + "}"; }
}
