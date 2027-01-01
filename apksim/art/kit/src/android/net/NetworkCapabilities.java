package android.net;

import android.os.Build;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Collections;
import java.util.Objects;
import java.util.Set;

/** What a network can do and what carries it. */
public final class NetworkCapabilities implements Parcelable {
  public static final int NET_CAPABILITY_CAPTIVE_PORTAL = 17;
  public static final int NET_CAPABILITY_CBS = 5;
  public static final int NET_CAPABILITY_DUN = 2;
  public static final int NET_CAPABILITY_EIMS = 10;
  public static final int NET_CAPABILITY_ENTERPRISE = 29;
  public static final int NET_CAPABILITY_FOREGROUND = 19;
  public static final int NET_CAPABILITY_FOTA = 3;
  public static final int NET_CAPABILITY_HEAD_UNIT = 32;
  public static final int NET_CAPABILITY_IA = 7;
  public static final int NET_CAPABILITY_IMS = 4;
  public static final int NET_CAPABILITY_INTERNET = 12;
  public static final int NET_CAPABILITY_LOCAL_NETWORK = 36;
  public static final int NET_CAPABILITY_MCX = 23;
  public static final int NET_CAPABILITY_MMS = 0;
  public static final int NET_CAPABILITY_MMTEL = 33;
  public static final int NET_CAPABILITY_NOT_BANDWIDTH_CONSTRAINED = 37;
  public static final int NET_CAPABILITY_NOT_CONGESTED = 20;
  public static final int NET_CAPABILITY_NOT_METERED = 11;
  public static final int NET_CAPABILITY_NOT_RESTRICTED = 13;
  public static final int NET_CAPABILITY_NOT_ROAMING = 18;
  public static final int NET_CAPABILITY_NOT_SUSPENDED = 21;
  public static final int NET_CAPABILITY_NOT_VPN = 15;
  public static final int NET_CAPABILITY_PRIORITIZE_BANDWIDTH = 35;
  public static final int NET_CAPABILITY_PRIORITIZE_LATENCY = 34;
  public static final int NET_CAPABILITY_PRIORITIZE_UNIFIED_COMMUNICATIONS = 38;
  public static final int NET_CAPABILITY_RCS = 8;
  public static final int NET_CAPABILITY_SUPL = 1;
  public static final int NET_CAPABILITY_TEMPORARILY_NOT_METERED = 25;
  public static final int NET_CAPABILITY_TRUSTED = 14;
  public static final int NET_CAPABILITY_VALIDATED = 16;
  public static final int NET_CAPABILITY_WIFI_P2P = 6;
  public static final int NET_CAPABILITY_XCAP = 9;
  public static final int NET_ENTERPRISE_ID_1 = 1;
  public static final int NET_ENTERPRISE_ID_2 = 2;
  public static final int NET_ENTERPRISE_ID_3 = 3;
  public static final int NET_ENTERPRISE_ID_4 = 4;
  public static final int NET_ENTERPRISE_ID_5 = 5;
  public static final int SIGNAL_STRENGTH_UNSPECIFIED = -2147483648;
  public static final int TRANSPORT_BLUETOOTH = 2;
  public static final int TRANSPORT_CELLULAR = 0;
  public static final int TRANSPORT_ETHERNET = 3;
  public static final int TRANSPORT_LOWPAN = 6;
  public static final int TRANSPORT_SATELLITE = 10;
  public static final int TRANSPORT_THREAD = 9;
  public static final int TRANSPORT_USB = 8;
  public static final int TRANSPORT_VPN = 4;
  public static final int TRANSPORT_WIFI = 1;
  public static final int TRANSPORT_WIFI_AWARE = 5;

  // A network has these unless it says otherwise, and so a request asks for them.
  static final long DEFAULT = 1L << NET_CAPABILITY_NOT_RESTRICTED | 1L << NET_CAPABILITY_TRUSTED | 1L << NET_CAPABILITY_NOT_VPN;

  long capabilities, transports;
  int down, up;
  int signal = SIGNAL_STRENGTH_UNSPECIFIED;
  NetworkSpecifier specifier;
  Set<Integer> subscriptions = Collections.emptySet();

  public NetworkCapabilities() { capabilities = DEFAULT; }
  public NetworkCapabilities(NetworkCapabilities other) {
    if (other == null) { capabilities = DEFAULT; return; }
    capabilities = other.capabilities;
    transports = other.transports;
    down = other.down;
    up = other.up;
    signal = other.signal;
    specifier = other.specifier;
    subscriptions = other.subscriptions;
  }

  static int[] bits(long set) {
    int[] all = new int[Long.bitCount(set)];
    for (int i = 0, n = 0; n < all.length; i++) if ((set & 1L << i) != 0) all[n++] = i;
    return all;
  }
  public boolean hasCapability(int capability) { return capability >= 0 && capability < 64 && (capabilities & 1L << capability) != 0; }
  public boolean hasTransport(int transport) { return transport >= 0 && transport < 64 && (transports & 1L << transport) != 0; }
  public int[] getCapabilities() { return bits(capabilities); }
  public int[] getEnterpriseIds() { return hasCapability(NET_CAPABILITY_ENTERPRISE) ? new int[]{NET_ENTERPRISE_ID_1} : new int[0]; }
  public boolean hasEnterpriseId(int id) { return id == NET_ENTERPRISE_ID_1 && hasCapability(NET_CAPABILITY_ENTERPRISE); }
  public int getLinkDownstreamBandwidthKbps() { return down; }
  public int getLinkUpstreamBandwidthKbps() { return up; }
  public int getSignalStrength() { return signal; }
  public NetworkSpecifier getNetworkSpecifier() { return specifier; }
  public Set<Integer> getSubscriptionIds() { return subscriptions; }
  TransportInfo details;
  /** The Wi-Fi's details, without what tells where the device is. */
  public TransportInfo getTransportInfo() { return details; }
  public int getOwnerUid() { return -1; }

  boolean satisfiedBy(NetworkCapabilities network) {
    return (network.capabilities & capabilities) == capabilities && (transports == 0 || (network.transports & transports) != 0)
        && (specifier == null || specifier.equals(network.specifier)) && subscriptions.isEmpty();
  }

  @Override public boolean equals(Object o) {
    if (!(o instanceof NetworkCapabilities)) return false;
    NetworkCapabilities n = (NetworkCapabilities) o;
    return capabilities == n.capabilities && transports == n.transports && down == n.down && up == n.up && signal == n.signal
        && Objects.equals(specifier, n.specifier) && subscriptions.equals(n.subscriptions);
  }
  @Override public int hashCode() { return Objects.hash(capabilities, transports, down, up, signal, specifier, subscriptions); }

  private static final String[] TRANSPORTS = {"CELLULAR", "WIFI", "BLUETOOTH", "ETHERNET", "VPN", "WIFI_AWARE", "LOWPAN", "TEST", "USB", "THREAD", "SATELLITE"};
  private static final String[] NAMES = {"MMS", "SUPL", "DUN", "FOTA", "IMS", "CBS", "WIFI_P2P", "IA", "RCS", "XCAP", "EIMS", "NOT_METERED", "INTERNET", "NOT_RESTRICTED",
      "TRUSTED", "NOT_VPN", "VALIDATED", "CAPTIVE_PORTAL", "NOT_ROAMING", "FOREGROUND", "NOT_CONGESTED", "NOT_SUSPENDED", "OEM_PAID", "MCX", "PARTIAL_CONNECTIVITY",
      "TEMPORARILY_NOT_METERED", "OEM_PRIVATE", "VEHICLE_INTERNAL", "NOT_VCN_MANAGED", "ENTERPRISE", "VSIM", "BIP", "HEAD_UNIT", "MMTEL", "PRIORITIZE_LATENCY", "PRIORITIZE_BANDWIDTH",
      "LOCAL_NETWORK", "NOT_BANDWIDTH_CONSTRAINED", "PRIORITIZE_UNIFIED_COMMUNICATIONS"};
  private static String names(long set, String[] names) {
    StringBuilder s = new StringBuilder();
    for (int bit : bits(set)) s.append(s.length() == 0 ? "" : names == NAMES ? "&" : "|").append(bit < names.length ? names[bit] : Integer.toString(bit));
    return s.toString();
  }
  @Override public String toString() {
    return "[" + (transports == 0 ? "" : " Transports: " + names(transports, TRANSPORTS)) + (capabilities == 0 ? "" : " Capabilities: " + names(capabilities, NAMES))
        + (down > 0 ? " LinkDnBandwidth>=" + down + "Kbps" : "") + (up > 0 ? " LinkUpBandwidth>=" + up + "Kbps" : "")
        + (signal == SIGNAL_STRENGTH_UNSPECIFIED ? "" : " SignalStrength: " + signal) + "]";
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { to.writeLong(capabilities); to.writeLong(transports); to.writeInt(down); to.writeInt(up); to.writeInt(signal); }
  public static final Creator<NetworkCapabilities> CREATOR = new Creator<NetworkCapabilities>() {
    @Override public NetworkCapabilities createFromParcel(Parcel from) {
      NetworkCapabilities n = new NetworkCapabilities();
      n.capabilities = from.readLong(); n.transports = from.readLong(); n.down = from.readInt(); n.up = from.readInt(); n.signal = from.readInt();
      return n;
    }
    @Override public NetworkCapabilities[] newArray(int n) { return new NetworkCapabilities[n]; }
  };
}
