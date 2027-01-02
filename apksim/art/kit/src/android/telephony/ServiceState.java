package android.telephony;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Arrays;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** A mutable snapshot. Changes made by a caller do not affect subsequent radio queries. */
public class ServiceState implements Parcelable {
  public static final int STATE_IN_SERVICE = 0, STATE_OUT_OF_SERVICE = 1, STATE_EMERGENCY_ONLY = 2, STATE_POWER_OFF = 3;
  private int state = STATE_OUT_OF_SERVICE;
  private boolean manual, roaming;
  private String full, shortName, numeric;

  public ServiceState() {}
  public ServiceState(ServiceState other) {
    state = other.state;
    manual = other.manual;
    roaming = other.roaming;
    setOperatorName(other.full, other.shortName, other.numeric);
  }
  public ServiceState(Parcel p) {
    state = p.readInt();
    manual = p.readInt() != 0;
    roaming = p.readInt() != 0;
    setOperatorName(p.readString(), p.readString(), p.readString());
  }
  public int getState() { return state; }
  public void setState(int state) { this.state = state; }
  public void setStateOutOfService() {
    state = STATE_OUT_OF_SERVICE;
    roaming = manual = false;
    setOperatorName(null, null, null);
  }
  public void setStateOff() { setStateOutOfService(); state = STATE_POWER_OFF; }
  public void setOperatorName(String longName, String shortName, String numeric) {
    full = longName;
    this.shortName = shortName;
    this.numeric = numeric;
  }
  public String getOperatorAlphaLong() { return full; }
  public String getOperatorAlphaShort() { return shortName; }
  public String getOperatorNumeric() { return numeric; }
  public boolean getIsManualSelection() { return manual; }
  public void setIsManualSelection(boolean manual) { this.manual = manual; }
  public boolean getRoaming() { return roaming; }
  public void setRoaming(boolean roaming) { this.roaming = roaming; }
  public int getCdmaNetworkId() { return -1; }
  public int getCdmaSystemId() { return -1; }
  public int getChannelNumber() { return -1; }
  public int getDuplexMode() { return 0; }
  public int[] getCellBandwidths() { return new int[0]; }
  public boolean isSearching() { return false; }
  public boolean isUsingNonTerrestrialNetwork() { return false; }
  public List<NetworkRegistrationInfo> getNetworkRegistrationInfoList() {
    return new ArrayList<>(Arrays.asList(new NetworkRegistrationInfo(NetworkRegistrationInfo.DOMAIN_CS),
        new NetworkRegistrationInfo(NetworkRegistrationInfo.DOMAIN_PS)));
  }
  @Override public boolean equals(Object o) {
    return o instanceof ServiceState s && state == s.state && manual == s.manual && roaming == s.roaming &&
        Objects.equals(full, s.full) && Objects.equals(shortName, s.shortName) && Objects.equals(numeric, s.numeric);
  }
  @Override public int hashCode() { return Objects.hash(state, manual, roaming, full, shortName, numeric); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) {
    p.writeInt(state);
    p.writeInt(manual ? 1 : 0);
    p.writeInt(roaming ? 1 : 0);
    p.writeString(full);
    p.writeString(shortName);
    p.writeString(numeric);
  }
  public static final Creator<ServiceState> CREATOR = new Creator<>() {
    public ServiceState createFromParcel(Parcel p) { return new ServiceState(p); }
    public ServiceState[] newArray(int size) { return new ServiceState[size]; }
  };
}
