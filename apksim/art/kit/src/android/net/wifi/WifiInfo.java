package android.net.wifi;

import android.net.MacAddress;
import android.net.NetworkInfo;
import android.net.TransportInfo;
import android.os.Parcel;
import android.os.Parcelable;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** A snapshot of the simulated connection, with its location redactions. */
public class WifiInfo implements TransportInfo, Parcelable {
  public static final String FREQUENCY_UNITS = "MHz", LINK_SPEED_UNITS = "Mbps";
  public static final int LINK_SPEED_UNKNOWN = -1, SECURITY_TYPE_DPP = 13, SECURITY_TYPE_EAP = 3,
      SECURITY_TYPE_EAP_WPA3_ENTERPRISE = 9, SECURITY_TYPE_EAP_WPA3_ENTERPRISE_192_BIT = 5, SECURITY_TYPE_OPEN = 0,
      SECURITY_TYPE_OSEN = 10, SECURITY_TYPE_OWE = 6, SECURITY_TYPE_PASSPOINT_R1_R2 = 11,
      SECURITY_TYPE_PASSPOINT_R3 = 12, SECURITY_TYPE_PSK = 2, SECURITY_TYPE_SAE = 4, SECURITY_TYPE_UNKNOWN = -1,
      SECURITY_TYPE_WAPI_CERT = 8, SECURITY_TYPE_WAPI_PSK = 7, SECURITY_TYPE_WEP = 1;
  // Same synthetic open access point as SimWifi in the default runtime.
  static final String SSID = "AndroidWifi";
  private final boolean online, located;
  private final int signal;
  WifiInfo(boolean online, boolean located) { this(online, located, online ? WifiManager.signal() : -127); }
  private WifiInfo(boolean online, boolean located, int signal) {
    this.online = online;
    this.located = online && located;
    this.signal = signal;
  }
  public String getSSID() { return located ? "\"" + SSID + "\"" : WifiManager.UNKNOWN_SSID; }
  public String getBSSID() { return located ? "02:15:b2:00:01:00" : "02:00:00:00:00:00"; }
  public String getMacAddress() { return "02:00:00:00:00:00"; } // what every app sees since Android 6
  public int getRssi() { return signal; }
  public int getLinkSpeed() { return online ? 866 : LINK_SPEED_UNKNOWN; }
  public int getTxLinkSpeedMbps() { return getLinkSpeed(); }
  public int getRxLinkSpeedMbps() { return getLinkSpeed(); }
  public int getMaxSupportedTxLinkSpeedMbps() { return getLinkSpeed(); }
  public int getMaxSupportedRxLinkSpeedMbps() { return getLinkSpeed(); }
  public int getFrequency() { return online ? 5180 : -1; }
  public int getNetworkId() { return located ? 0 : -1; }
  public int getIpAddress() { return online ? 0x1002000a : 0; } // 10.0.2.16, as in the network's LinkProperties
  public boolean getHiddenSSID() { return false; }
  public int getWifiStandard() { return online ? ScanResult.WIFI_STANDARD_11AC : ScanResult.WIFI_STANDARD_UNKNOWN; }
  public SupplicantState getSupplicantState() { return online ? SupplicantState.COMPLETED : SupplicantState.DISCONNECTED; }
  public int getCurrentSecurityType() { return online ? SECURITY_TYPE_OPEN : SECURITY_TYPE_UNKNOWN; }
  public int getSubscriptionId() { return -1; }
  public boolean isRestricted() { return false; }
  public List<ScanResult.InformationElement> getInformationElements() {
    return located ? List.of(new ScanResult.InformationElement(0, 0, SSID.getBytes(StandardCharsets.UTF_8))) : null;
  }
  // No links of Wi-Fi 7.
  public List<MloLink> getAffiliatedMloLinks() { return new ArrayList<>(); }
  public List<MloLink> getAssociatedMloLinks() { return new ArrayList<>(); }
  public MacAddress getApMldMacAddress() { return null; }
  public int getApMloLinkId() { return MloLink.INVALID_MLO_LINK_ID; }
  public long getApplicableRedactions() { return 7; } // place, own address, settings: all left out
  public WifiInfo makeCopy(long redactions) {
    return new WifiInfo(online, located && (redactions & 1L) == 0, signal);
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeInt(online ? 1 : 0); out.writeInt(located ? 1 : 0); out.writeInt(signal); }
  public static final Parcelable.Creator<WifiInfo> CREATOR = new Parcelable.Creator<WifiInfo>() {
    @Override public WifiInfo createFromParcel(Parcel in) { return new WifiInfo(in.readInt() != 0, in.readInt() != 0, in.readInt()); }
    @Override public WifiInfo[] newArray(int size) { return new WifiInfo[size]; }
  };
  @Override public boolean equals(Object o) { return o instanceof WifiInfo && ((WifiInfo) o).online == online && ((WifiInfo) o).located == located && ((WifiInfo) o).signal == signal; }
  @Override public int hashCode() { return 31 * signal + (located ? 2 : online ? 1 : 0); }
  public String getPasspointUniqueId() { return null; }
  public String getPasspointFqdn() { return null; }
  public String getPasspointProviderFriendlyName() { return null; }
  public static NetworkInfo.DetailedState getDetailedStateOf(SupplicantState state) {
    switch (state) {
      case DISCONNECTED: case INACTIVE: case DORMANT: case UNINITIALIZED: case INTERFACE_DISABLED: return NetworkInfo.DetailedState.DISCONNECTED;
      case SCANNING: return NetworkInfo.DetailedState.SCANNING;
      case AUTHENTICATING: case ASSOCIATING: case ASSOCIATED: case FOUR_WAY_HANDSHAKE: case GROUP_HANDSHAKE: return NetworkInfo.DetailedState.CONNECTING;
      case COMPLETED: return NetworkInfo.DetailedState.OBTAINING_IPADDR;
      default: return NetworkInfo.DetailedState.FAILED;
    }
  }
  @Override public String toString() {
    return "SSID: " + getSSID() + ", BSSID: " + getBSSID() + ", MAC: " + getMacAddress() + ", Supplicant state: " + getSupplicantState() + ", RSSI: " + getRssi()
        + ", Link speed: " + getLinkSpeed() + LINK_SPEED_UNITS + ", Frequency: " + getFrequency() + FREQUENCY_UNITS + ", Net ID: " + getNetworkId();
  }
}
