package dev.apksim;

import android.net.NetworkInfo;
import java.lang.reflect.Field;
import org.robolectric.shadows.ShadowNetworkInfo;

/**
 * NetworkInfo with the names a device's has. Robolectric makes one without running its constructor, so getTypeName,
 * getSubtypeName and getExtraInfo were null, and the many connectivity helpers that compare typeName with "WIFI"
 * threw. Runs before Application.onCreate (the sticky broadcasts): no ConnectivityManager or TelephonyManager constant
 * here, so neither class is loaded for it.
 */
final class NetInfos {
  private NetInfos() {}

  private static final int TYPE_MOBILE = 0, TYPE_WIFI = 1, TYPE_ETHERNET = 9, TYPE_VPN = 17, NETWORK_TYPE_LTE = 13;
  /** The subtype ConnectivityService's networks have when they name none (ConnectivityManager.TYPE_NONE). */
  private static final int NO_SUBTYPE = -1;

  private static Field typeName, subtypeName, extraInfo;

  static NetworkInfo connected(int type) {
    return make(NetworkInfo.DetailedState.CONNECTED, type, true, NetworkInfo.State.CONNECTED);
  }

  static NetworkInfo disconnected(int type, boolean available) {
    return make(NetworkInfo.DetailedState.DISCONNECTED, type, available, NetworkInfo.State.DISCONNECTED);
  }

  /** Mobile data is LTE, as TelephonyManager says while it is up (NetConnectivity). */
  private static NetworkInfo make(NetworkInfo.DetailedState detailed, int type, boolean available, NetworkInfo.State state) {
    boolean mobile = type == TYPE_MOBILE;
    NetworkInfo info = ShadowNetworkInfo.newInstance(detailed, type, mobile ? NETWORK_TYPE_LTE : NO_SUBTYPE, available, state);
    try {
      if (extraInfo == null) {
        typeName = field("mTypeName");
        subtypeName = field("mSubtypeName");
        extraInfo = field("mExtraInfo");
      }
      typeName.set(info, switch (type) {
        case TYPE_WIFI -> "WIFI";
        case TYPE_MOBILE -> "MOBILE";
        case TYPE_ETHERNET -> "Ethernet";
        case TYPE_VPN -> "VPN";
        default -> "";
      });
      subtypeName.set(info, mobile ? "LTE" : "");
      extraInfo.set(info, mobile ? "internet" : "");  // an access point's name, or nothing
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("NetworkInfo has no " + e.getMessage(), e);
    }
    return info;
  }

  private static Field field(String name) throws ReflectiveOperationException {
    Field f = NetworkInfo.class.getDeclaredField(name);
    f.setAccessible(true);
    return f;
  }
}
