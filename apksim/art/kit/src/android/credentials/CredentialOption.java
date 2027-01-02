package android.credentials;

import android.content.ComponentName;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Objects;
import java.util.Set;

/** One kind of credential that a request would take. */
public final class CredentialOption implements Parcelable {
  public static final String SUPPORTED_ELEMENT_KEYS = "android.credentials.GetCredentialOption.SUPPORTED_ELEMENT_KEYS";
  public static final Creator<CredentialOption> CREATOR = new Creator<CredentialOption>() {
    @Override public CredentialOption createFromParcel(Parcel in) {
      Builder b = new Builder(in.readString(), in.readBundle(), in.readBundle()).setIsSystemProviderRequired(in.readInt() != 0);
      return b.setAllowedProviders(new HashSet<>(in.createTypedArrayList(ComponentName.CREATOR))).build();
    }
    @Override public CredentialOption[] newArray(int n) { return new CredentialOption[n]; }
  };
  private final String type;
  private final Bundle retrieval, query;
  private final boolean system;
  private final Set<ComponentName> allowed;

  private CredentialOption(Builder b) { type = b.type; retrieval = b.retrieval; query = b.query; system = b.system; allowed = new HashSet<>(b.allowed); }
  public String getType() { return type; }
  public Bundle getCredentialRetrievalData() { return retrieval; }
  public Bundle getCandidateQueryData() { return query; }
  public boolean isSystemProviderRequired() { return system; }
  public Set<ComponentName> getAllowedProviders() { return allowed; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(type);
    out.writeBundle(retrieval);
    out.writeBundle(query);
    out.writeInt(system ? 1 : 0);
    out.writeTypedList(new ArrayList<>(allowed));
  }
  @Override public String toString() {
    return "CredentialOption {type=" + type + ", requestData=" + retrieval + ", candidateQueryData=" + query + ", isSystemProviderRequired=" + system + ", allowedProviders=" + allowed + "}";
  }

  public static final class Builder {
    private final String type;
    private final Bundle retrieval, query;
    private boolean system;
    private Set<ComponentName> allowed = new HashSet<>();
    public Builder(String type, Bundle retrieval, Bundle query) {
      if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be null, or empty");
      this.type = type;
      this.retrieval = Objects.requireNonNull(retrieval, "credentialRetrievalData must not be null");
      this.query = Objects.requireNonNull(query, "candidateQueryData must not be null");
    }
    public Builder setIsSystemProviderRequired(boolean to) { system = to; return this; }
    public Builder addAllowedProvider(ComponentName one) { allowed.add(Objects.requireNonNull(one, "allowedProvider must not be null")); return this; }
    public Builder setAllowedProviders(Set<ComponentName> to) { allowed = new HashSet<>(to); return this; }
    public CredentialOption build() { return new CredentialOption(this); }
  }
}
