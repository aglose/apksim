package android.telephony;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Collections;
import java.util.List;

/** One of the two unregistered domains on a phone with no SIM. */
public final class NetworkRegistrationInfo implements Parcelable {
  public static final int DOMAIN_UNKNOWN = 0, DOMAIN_CS = 1, DOMAIN_PS = 2, DOMAIN_CS_PS = 3;
  private final int domain;
  NetworkRegistrationInfo(int domain) { this.domain = domain; }
  public int getDomain() { return domain; }
  public int getTransportType() { return 1; } // WWAN
  public int getAccessNetworkTechnology() { return 0; }
  public int getRejectCause() { return 0; }
  public String getRegisteredPlmn() { return null; }
  public CellIdentity getCellIdentity() { return null; }
  public List<Integer> getAvailableServices() { return Collections.emptyList(); }
  public boolean isNetworkRegistered() { return false; }
  public boolean isRegistered() { return false; }
  public boolean isNetworkRoaming() { return false; }
  public boolean isRoaming() { return false; }
  public boolean isNetworkSearching() { return false; }
  public boolean isSearching() { return false; }
  public boolean isNonTerrestrialNetwork() { return false; }
  @Override public boolean equals(Object o) { return o instanceof NetworkRegistrationInfo info && domain == info.domain; }
  @Override public int hashCode() { return domain; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) { p.writeInt(domain); }
  public static final Creator<NetworkRegistrationInfo> CREATOR = new Creator<>() {
    public NetworkRegistrationInfo createFromParcel(Parcel p) { return new NetworkRegistrationInfo(p.readInt()); }
    public NetworkRegistrationInfo[] newArray(int size) { return new NetworkRegistrationInfo[size]; }
  };
}
