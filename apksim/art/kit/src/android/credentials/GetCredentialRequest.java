package android.credentials;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** Asks for one credential of any of the kinds listed. */
public final class GetCredentialRequest implements Parcelable {
  public static final Creator<GetCredentialRequest> CREATOR = new Creator<GetCredentialRequest>() {
    @Override public GetCredentialRequest createFromParcel(Parcel in) {
      return new Builder(in.readBundle()).setCredentialOptions(in.createTypedArrayList(CredentialOption.CREATOR)).setAlwaysSendAppInfoToProvider(in.readInt() != 0).setOrigin(in.readString()).build();
    }
    @Override public GetCredentialRequest[] newArray(int n) { return new GetCredentialRequest[n]; }
  };
  private final List<CredentialOption> options;
  private final Bundle data;
  private final String origin;
  private final boolean info;

  private GetCredentialRequest(Builder b) { options = new ArrayList<>(b.options); data = b.data; origin = b.origin; info = b.info; }
  public List<CredentialOption> getCredentialOptions() { return options; }
  public Bundle getData() { return data; }
  public String getOrigin() { return origin; }
  public boolean alwaysSendAppInfoToProvider() { return info; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeBundle(data);
    out.writeTypedList(options);
    out.writeInt(info ? 1 : 0);
    out.writeString(origin);
  }
  @Override public String toString() {
    return "GetCredentialRequest {credentialOption=" + options + ", data=" + data + ", alwaysSendAppInfoToProvider=" + info + ", origin=" + origin + "}";
  }

  public static final class Builder {
    private List<CredentialOption> options = new ArrayList<>();
    private final Bundle data;
    private String origin;
    private boolean info = true;
    public Builder(Bundle data) { this.data = Objects.requireNonNull(data, "data must not be null"); }
    public Builder addCredentialOption(CredentialOption one) { options.add(Objects.requireNonNull(one, "credentialOption must not be null")); return this; }
    public Builder setAlwaysSendAppInfoToProvider(boolean to) { info = to; return this; }
    public Builder setCredentialOptions(List<CredentialOption> to) {
      for (CredentialOption one : to) Objects.requireNonNull(one, "credentialOptions must not contain null elements");
      options = new ArrayList<>(to);
      return this;
    }
    public Builder setOrigin(String to) { origin = to; return this; }
    public GetCredentialRequest build() {
      if (options.isEmpty()) throw new IllegalArgumentException("credentialOptions must not be empty");
      return new GetCredentialRequest(this);
    }
  }
}
