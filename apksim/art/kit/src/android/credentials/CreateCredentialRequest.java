package android.credentials;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** Asks a provider to save a credential. */
public final class CreateCredentialRequest implements Parcelable {
  public static final Creator<CreateCredentialRequest> CREATOR = new Creator<CreateCredentialRequest>() {
    @Override public CreateCredentialRequest createFromParcel(Parcel in) {
      return new Builder(in.readString(), in.readBundle(), in.readBundle()).setIsSystemProviderRequired(in.readInt() != 0).setAlwaysSendAppInfoToProvider(in.readInt() != 0).setOrigin(in.readString()).build();
    }
    @Override public CreateCredentialRequest[] newArray(int n) { return new CreateCredentialRequest[n]; }
  };
  private final String type, origin;
  private final Bundle data, query;
  private final boolean system, info;

  private CreateCredentialRequest(Builder b) { type = b.type; data = b.data; query = b.query; system = b.system; info = b.info; origin = b.origin; }
  public String getType() { return type; }
  public Bundle getCredentialData() { return data; }
  public Bundle getCandidateQueryData() { return query; }
  public boolean isSystemProviderRequired() { return system; }
  public boolean alwaysSendAppInfoToProvider() { return info; }
  public String getOrigin() { return origin; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(type);
    out.writeBundle(data);
    out.writeBundle(query);
    out.writeInt(system ? 1 : 0);
    out.writeInt(info ? 1 : 0);
    out.writeString(origin);
  }
  @Override public String toString() {
    return "CreateCredentialRequest {type=" + type + ", credentialData=" + data + ", candidateQueryData=" + query + ", isSystemProviderRequired=" + system
        + ", alwaysSendAppInfoToProvider=" + info + ", origin=" + origin + "}";
  }

  public static final class Builder {
    private final String type;
    private final Bundle data, query;
    private boolean system, info = true;
    private String origin;
    public Builder(String type, Bundle data, Bundle query) {
      if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be null, or empty");
      this.type = type;
      this.data = Objects.requireNonNull(data, "credentialData must not be null");
      this.query = Objects.requireNonNull(query, "candidateQueryData must not be null");
    }
    public Builder setAlwaysSendAppInfoToProvider(boolean to) { info = to; return this; }
    public Builder setIsSystemProviderRequired(boolean to) { system = to; return this; }
    public Builder setOrigin(String to) { origin = to; return this; }
    public CreateCredentialRequest build() { return new CreateCredentialRequest(this); }
  }
}
