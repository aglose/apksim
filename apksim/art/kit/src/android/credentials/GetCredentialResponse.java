package android.credentials;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** The credential the user picked. */
public final class GetCredentialResponse implements Parcelable {
  public static final Creator<GetCredentialResponse> CREATOR = new Creator<GetCredentialResponse>() {
    @Override public GetCredentialResponse createFromParcel(Parcel in) { return new GetCredentialResponse(Credential.CREATOR.createFromParcel(in)); }
    @Override public GetCredentialResponse[] newArray(int n) { return new GetCredentialResponse[n]; }
  };
  private final Credential credential;

  public GetCredentialResponse(Credential credential) { this.credential = Objects.requireNonNull(credential, "credential must not be null"); }
  public Credential getCredential() { return credential; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { credential.writeToParcel(out, flags); }
  @Override public String toString() { return "GetCredentialResponse {credential=" + credential + "}"; }
}
