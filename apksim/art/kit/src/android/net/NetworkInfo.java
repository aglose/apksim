package android.net;

import android.os.Parcel;
import android.os.Parcelable;

/** The older description of a network, by type and state. */
@Deprecated public class NetworkInfo implements Parcelable {
  public enum State { CONNECTING, CONNECTED, SUSPENDED, DISCONNECTING, DISCONNECTED, UNKNOWN }
  public enum DetailedState { IDLE, SCANNING, CONNECTING, AUTHENTICATING, OBTAINING_IPADDR, CONNECTED, SUSPENDED, DISCONNECTING, DISCONNECTED, FAILED, BLOCKED, VERIFYING_POOR_LINK, CAPTIVE_PORTAL_CHECK }

  private final int type, subtype;
  private final String typeName, subtypeName;
  private DetailedState detailed = DetailedState.IDLE;
  private String reason, extra;
  private boolean available;

  public NetworkInfo(int type, int subtype, String typeName, String subtypeName) {
    if (!ConnectivityManager.isNetworkTypeValid(type) && type != -1) throw new IllegalArgumentException("Invalid network type: " + type);
    this.type = type;
    this.subtype = subtype;
    this.typeName = typeName;
    this.subtypeName = subtypeName;
  }

  public int getType() { return type; }
  public int getSubtype() { return subtype; }
  public String getTypeName() { return typeName; }
  public String getSubtypeName() { return subtypeName; }
  public DetailedState getDetailedState() { return detailed; }
  public State getState() {
    switch (detailed) {
      case CONNECTED: return State.CONNECTED;
      case SUSPENDED: return State.SUSPENDED;
      case DISCONNECTING: return State.DISCONNECTING;
      case IDLE: case SCANNING: case DISCONNECTED: case FAILED: case BLOCKED: return State.DISCONNECTED;
      default: return State.CONNECTING;
    }
  }
  public boolean isConnected() { return getState() == State.CONNECTED; }
  public boolean isConnectedOrConnecting() { State s = getState(); return s == State.CONNECTED || s == State.CONNECTING; }
  public boolean isAvailable() { return available; }
  public boolean isFailover() { return false; }
  public boolean isRoaming() { return false; }
  public String getReason() { return reason; }
  public String getExtraInfo() { return extra; }
  public void setDetailedState(DetailedState state, String reason, String extraInfo) { detailed = state; this.reason = reason; extra = extraInfo; }
  void setIsAvailable(boolean available) { this.available = available; }

  @Override public String toString() {
    return "[type: " + typeName + "[" + subtypeName + "], state: " + getState() + "/" + detailed + ", reason: " + (reason == null ? "(unspecified)" : reason)
        + ", extra: " + (extra == null ? "(none)" : extra) + ", failover: false, available: " + available + ", roaming: false]";
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) {
    to.writeInt(type); to.writeInt(subtype); to.writeString(typeName); to.writeString(subtypeName);
    to.writeInt(detailed.ordinal()); to.writeInt(available ? 1 : 0); to.writeString(reason); to.writeString(extra);
  }
  public static final Creator<NetworkInfo> CREATOR = new Creator<NetworkInfo>() {
    @Override public NetworkInfo createFromParcel(Parcel from) {
      NetworkInfo n = new NetworkInfo(from.readInt(), from.readInt(), from.readString(), from.readString());
      n.detailed = DetailedState.values()[from.readInt()];
      n.available = from.readInt() != 0;
      n.reason = from.readString();
      n.extra = from.readString();
      return n;
    }
    @Override public NetworkInfo[] newArray(int n) { return new NetworkInfo[n]; }
  };
}
