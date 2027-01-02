package android.telephony;

import android.os.Parcel;
import android.os.Parcelable;

/** The network name a status bar shows. */
public final class TelephonyDisplayInfo implements Parcelable {
  public static final int OVERRIDE_NETWORK_TYPE_LTE_ADVANCED_PRO = 2, OVERRIDE_NETWORK_TYPE_LTE_CA = 1,
      OVERRIDE_NETWORK_TYPE_NONE = 0, OVERRIDE_NETWORK_TYPE_NR_ADVANCED = 5, OVERRIDE_NETWORK_TYPE_NR_NSA = 3,
      OVERRIDE_NETWORK_TYPE_NR_NSA_MMWAVE = 4;
  private final int network, shown;
  private final boolean roaming;
  TelephonyDisplayInfo(int network, int shown, boolean roaming) { this.network = network; this.shown = shown; this.roaming = roaming; }
  public int getNetworkType() { return network; }
  public int getOverrideNetworkType() { return shown; }
  public boolean isRoaming() { return roaming; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeInt(network); out.writeInt(shown); out.writeBoolean(roaming); }
  public static final Parcelable.Creator<TelephonyDisplayInfo> CREATOR = new Parcelable.Creator<TelephonyDisplayInfo>() {
    @Override public TelephonyDisplayInfo createFromParcel(Parcel in) { return new TelephonyDisplayInfo(in.readInt(), in.readInt(), in.readBoolean()); }
    @Override public TelephonyDisplayInfo[] newArray(int size) { return new TelephonyDisplayInfo[size]; }
  };
  @Override public boolean equals(Object o) {
    return o instanceof TelephonyDisplayInfo && ((TelephonyDisplayInfo) o).network == network && ((TelephonyDisplayInfo) o).shown == shown && ((TelephonyDisplayInfo) o).roaming == roaming;
  }
  @Override public int hashCode() { return (network * 31 + shown) * 31 + (roaming ? 1 : 0); }
  @Override public String toString() { return "TelephonyDisplayInfo {network=" + network + ", overrideNetwork=" + shown + ", isRoaming=" + roaming + "}"; }
}
