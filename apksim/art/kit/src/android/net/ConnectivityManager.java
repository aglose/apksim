package android.net;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Handler;
import android.os.HandlerThread;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.IdentityHashMap;
import java.util.Map;

/**
 * A validated unmetered Wi-Fi network and an optional metered mobile network. Registration snapshots
 * are compared on each radio change and changes reach the handler on which the callback registered.
 */
public class ConnectivityManager {
  public static final String ACTION_BACKGROUND_DATA_SETTING_CHANGED = "android.net.conn.BACKGROUND_DATA_SETTING_CHANGED";
  public static final String ACTION_CAPTIVE_PORTAL_SIGN_IN = "android.net.conn.CAPTIVE_PORTAL";
  public static final String ACTION_RESTRICT_BACKGROUND_CHANGED = "android.net.conn.RESTRICT_BACKGROUND_CHANGED";
  public static final String CONNECTIVITY_ACTION = "android.net.conn.CONNECTIVITY_CHANGE";
  public static final int DEFAULT_NETWORK_PREFERENCE = 1;
  public static final String EXTRA_CAPTIVE_PORTAL = "android.net.extra.CAPTIVE_PORTAL";
  public static final String EXTRA_CAPTIVE_PORTAL_URL = "android.net.extra.CAPTIVE_PORTAL_URL";
  public static final String EXTRA_EXTRA_INFO = "extraInfo";
  public static final String EXTRA_IS_FAILOVER = "isFailover";
  public static final String EXTRA_NETWORK = "android.net.extra.NETWORK";
  public static final String EXTRA_NETWORK_INFO = "networkInfo";
  public static final String EXTRA_NETWORK_REQUEST = "android.net.extra.NETWORK_REQUEST";
  public static final String EXTRA_NETWORK_TYPE = "networkType";
  public static final String EXTRA_NO_CONNECTIVITY = "noConnectivity";
  public static final String EXTRA_OTHER_NETWORK_INFO = "otherNetwork";
  public static final String EXTRA_REASON = "reason";
  public static final int MULTIPATH_PREFERENCE_HANDOVER = 1;
  public static final int MULTIPATH_PREFERENCE_PERFORMANCE = 4;
  public static final int MULTIPATH_PREFERENCE_RELIABILITY = 2;
  public static final int RESTRICT_BACKGROUND_STATUS_DISABLED = 1;
  public static final int RESTRICT_BACKGROUND_STATUS_ENABLED = 3;
  public static final int RESTRICT_BACKGROUND_STATUS_WHITELISTED = 2;
  private static final int TYPE_NONE = -1;
  public static final int TYPE_BLUETOOTH = 7;
  public static final int TYPE_DUMMY = 8;
  public static final int TYPE_ETHERNET = 9;
  public static final int TYPE_MOBILE = 0;
  public static final int TYPE_MOBILE_DUN = 4;
  public static final int TYPE_MOBILE_HIPRI = 5;
  public static final int TYPE_MOBILE_MMS = 2;
  public static final int TYPE_MOBILE_SUPL = 3;
  public static final int TYPE_VPN = 17;
  public static final int TYPE_WIFI = 1;
  public static final int TYPE_WIMAX = 6;

  public interface OnNetworkActiveListener { void onNetworkActive(); }

  public static class NetworkCallback {
    private boolean known; // has been registered once
    public static final int FLAG_INCLUDE_LOCATION_INFO = 1;
    public NetworkCallback() {}
    public NetworkCallback(int flags) {
      if ((flags & ~FLAG_INCLUDE_LOCATION_INFO) != 0) throw new IllegalArgumentException("Invalid flags: " + flags);
    }
    public void onAvailable(Network network) {}
    public void onLosing(Network network, int maxMsToLive) {}
    public void onLost(Network network) {}
    public void onUnavailable() {}
    public void onCapabilitiesChanged(Network network, NetworkCapabilities capabilities) {}
    public void onLinkPropertiesChanged(Network network, LinkProperties properties) {}
    public void onBlockedStatusChanged(Network network, boolean blocked) {}
    public void onReserved(NetworkCapabilities capabilities) {}
  }

  private static final Network WIFI = new Network(100), MOBILE = new Network(101);
  private static Handler background;
  private volatile Network bound;
  public static class TooManyRequestsException extends RuntimeException {}

  // Each callback registration consumes a request, even when the callback is reused.
  private final ArrayList<Registration> callbacks = new ArrayList<>();
  private final Map<OnNetworkActiveListener, Boolean> listeners = new IdentityHashMap<>();

  private final Context context;
  ConnectivityManager(Context context) { this.context = context; }

  private static native boolean wifiConnected();
  private static native boolean mobileConnected();
  private static native int bandwidth(boolean down, int maximum);
  private static native void permitted(); // throws without ACCESS_NETWORK_STATE
  static Network active() { return wifiConnected() ? WIFI : mobileConnected() ? MOBILE : null; }
  private static boolean connected(Network network) {
    return WIFI.equals(network) && wifiConnected() || MOBILE.equals(network) && mobileConnected();
  }

  private static synchronized Handler background() {
    if (background == null) {
      HandlerThread thread = new HandlerThread("ConnectivityThread");
      thread.start();
      background = new Handler(thread.getLooper());
    }
    return background;
  }

  private NetworkCapabilities capabilities(Network network) {
    NetworkCapabilities c = new NetworkCapabilities();
    boolean wifi = WIFI.equals(network);
    // Network capabilities omit location-sensitive Wi-Fi details even for a permitted app.
    if (wifi) c.details = context.getSystemService(android.net.wifi.WifiManager.class).getConnectionInfo().makeCopy(1L);
    for (int each : new int[]{NetworkCapabilities.NET_CAPABILITY_INTERNET, NetworkCapabilities.NET_CAPABILITY_VALIDATED, NetworkCapabilities.NET_CAPABILITY_NOT_METERED,
        NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING, NetworkCapabilities.NET_CAPABILITY_NOT_CONGESTED, NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED,
        NetworkCapabilities.NET_CAPABILITY_FOREGROUND, NetworkCapabilities.NET_CAPABILITY_NOT_BANDWIDTH_CONSTRAINED, 28 /* NOT_VCN_MANAGED */}) c.capabilities |= 1L << each;
    if (!wifi) c.capabilities &= ~(1L << NetworkCapabilities.NET_CAPABILITY_NOT_METERED);
    c.transports = 1L << (wifi ? NetworkCapabilities.TRANSPORT_WIFI : NetworkCapabilities.TRANSPORT_CELLULAR);
    c.down = bandwidth(true, 30000);
    c.up = bandwidth(false, wifi ? 12000 : 15000);
    c.signal = wifi ? ((android.net.wifi.WifiInfo) c.details).getRssi() : -90;
    return c;
  }

  // Like the sandboxed default engine, advertise only the simulated router for DNS.
  // Guest system lookups still follow the launch network policy. No host resolver is exposed.
  private static LinkProperties link(Network network) {
    LinkProperties p = new LinkProperties();
    boolean wifi = WIFI.equals(network);
    String iface = wifi ? "wlan0" : "rmnet0";
    try {
      InetAddress router = InetAddress.getByAddress(new byte[]{10, 0, 2, 2}), any = InetAddress.getByAddress(new byte[4]);
      InetAddress local = InetAddress.getByAddress(new byte[]{10, 0, 2, wifi ? (byte) 16 : (byte) 15});
      p.setInterfaceName(iface);
      p.setLinkAddresses(Arrays.asList(new LinkAddress(local, 24, 128, 0)));
      p.addRoute(new RouteInfo(new IpPrefix(any, 0), router, iface));
      p.addRoute(new RouteInfo(new IpPrefix(router, 24), null, iface));
      p.setDnsServers(Arrays.asList(router));
      if (wifi) p.setDhcpServerAddress((Inet4Address) router);
    } catch (UnknownHostException impossible) { throw new IllegalStateException(impossible); }
    return p;
  }

  private static NetworkInfo info(int type, boolean connected) {
    String[] names = {"MOBILE", "WIFI", "MOBILE_MMS", "MOBILE_SUPL", "MOBILE_DUN", "MOBILE_HIPRI", "WIMAX", "BLUETOOTH", "DUMMY", "ETHERNET"};
    NetworkInfo n = new NetworkInfo(type, type == TYPE_MOBILE ? 13 : TYPE_NONE,
        type == TYPE_VPN ? "VPN" : type < names.length ? names[type] : "", type == TYPE_MOBILE ? "LTE" : "");
    n.setDetailedState(connected ? NetworkInfo.DetailedState.CONNECTED : NetworkInfo.DetailedState.DISCONNECTED, null, "");
    n.setIsAvailable(connected);
    return n;
  }

  public byte[] getNetworkWatchlistConfigHash() { return null; } // no list is set

  private boolean current(Network network) { permitted(); return connected(network); }

  public Network getActiveNetwork() { permitted(); return active(); }
  @Deprecated public Network[] getAllNetworks() {
    permitted();
    if (wifiConnected() && mobileConnected()) return new Network[]{WIFI, MOBILE};
    Network network = active();
    return network == null ? new Network[0] : new Network[]{network};
  }
  public NetworkCapabilities getNetworkCapabilities(Network network) { return current(network) ? capabilities(network) : null; }
  public LinkProperties getLinkProperties(Network network) { return current(network) ? link(network) : null; }
  @Deprecated public NetworkInfo getActiveNetworkInfo() { permitted(); return getNetworkInfo(active()); }
  @Deprecated public NetworkInfo getNetworkInfo(Network network) { return current(network) ? info(WIFI.equals(network) ? TYPE_WIFI : TYPE_MOBILE, true) : null; }
  @Deprecated public NetworkInfo getNetworkInfo(int type) { permitted(); return type == TYPE_WIFI || type == TYPE_MOBILE ? info(type, type == TYPE_WIFI ? wifiConnected() : mobileConnected()) : null; }
  @Deprecated public NetworkInfo[] getAllNetworkInfo() { return new NetworkInfo[]{getNetworkInfo(TYPE_WIFI), getNetworkInfo(TYPE_MOBILE)}; }
  @Deprecated public static boolean isNetworkTypeValid(int type) { return type >= 0 && type <= 18; }
  public boolean isActiveNetworkMetered() { permitted(); return !wifiConnected(); } // without a network the careful answer is yes
  public boolean isDefaultNetworkActive() { return active() != null; }
  public int getRestrictBackgroundStatus() { return RESTRICT_BACKGROUND_STATUS_DISABLED; }
  @Deprecated public boolean getBackgroundDataSetting() { return true; }
  public int getMultipathPreference(Network network) { return MULTIPATH_PREFERENCE_HANDOVER | MULTIPATH_PREFERENCE_RELIABILITY | MULTIPATH_PREFERENCE_PERFORMANCE; }
  @Deprecated public int getNetworkPreference() { return TYPE_NONE; }
  @Deprecated public void setNetworkPreference(int preference) {} // ignored since Android 9
  public ProxyInfo getDefaultProxy() { return null; }
  public boolean requestBandwidthUpdate(Network network) { return connected(network); }
  // Only asks the system to check the network again, and its answer would be the same.
  public void reportNetworkConnectivity(Network network, boolean works) {}
  @Deprecated public void reportBadNetwork(Network network) {}

  public boolean bindProcessToNetwork(Network network) {
    if (network != null && !connected(network)) return false;
    bound = network;
    return true;
  }
  public Network getBoundNetworkForProcess() { return bound; }

  public void addDefaultNetworkActiveListener(OnNetworkActiveListener listener) {
    synchronized (callbacks) { listeners.put(given(listener), true); }
  }
  public void removeDefaultNetworkActiveListener(OnNetworkActiveListener listener) {
    synchronized (callbacks) { listeners.remove(given(listener)); }
  }

  public void registerDefaultNetworkCallback(NetworkCallback callback) { permitted(); register(null, callback, null, 0); }
  public void registerDefaultNetworkCallback(NetworkCallback callback, Handler handler) { permitted(); register(null, callback, given(handler), 0); }
  public void registerNetworkCallback(NetworkRequest request, NetworkCallback callback) { permitted(); register(given(request), callback, null, 0); }
  public void registerNetworkCallback(NetworkRequest request, NetworkCallback callback, Handler handler) { permitted(); register(given(request), callback, given(handler), 0); }
  public void registerBestMatchingNetworkCallback(NetworkRequest request, NetworkCallback callback, Handler handler) { permitted(); register(given(request), callback, given(handler), 0, true); }
  public void requestNetwork(NetworkRequest request, NetworkCallback callback) { register(given(request), callback, null, 0, true); }
  public void requestNetwork(NetworkRequest request, NetworkCallback callback, Handler handler) { register(given(request), callback, given(handler), 0, true); }
  public void requestNetwork(NetworkRequest request, NetworkCallback callback, int timeoutMs) { register(given(request), callback, null, timeout(timeoutMs), true); }
  public void requestNetwork(NetworkRequest request, NetworkCallback callback, Handler handler, int timeoutMs) { register(given(request), callback, given(handler), timeout(timeoutMs), true); }

  private final class Operation extends NetworkCallback {
    final NetworkRequest request;
    final PendingIntent intent;

    Operation(NetworkRequest request, PendingIntent intent) {
      this.request = request;
      this.intent = intent;
    }

    @Override public void onAvailable(Network network) {
      Intent fill = new Intent().putExtra(EXTRA_NETWORK, network).putExtra(EXTRA_NETWORK_REQUEST, request);
      try {
        intent.send(context, 0, fill);
      } catch (PendingIntent.CanceledException canceled) {
        unregisterNetworkCallback(this);
      }
    }
  }

  public void registerNetworkCallback(NetworkRequest request, PendingIntent operation) {
    permitted();
    if (operation == null) throw new NullPointerException("PendingIntent cannot be null.");
    register(given(request), new Operation(request, operation), null, 0);
  }

  public void unregisterNetworkCallback(PendingIntent operation) { releaseNetworkRequest(operation); }

  public void releaseNetworkRequest(PendingIntent operation) {
    if (operation == null) throw new NullPointerException("PendingIntent cannot be null.");
    synchronized (callbacks) {
      for (int i = callbacks.size() - 1; i >= 0; i--)
        if (callbacks.get(i).callback instanceof Operation op && operation.equals(op.intent)) callbacks.remove(i);
    }
  }

  private static <T> T given(T value) { if (value == null) throw new IllegalArgumentException("null NetworkRequest or Handler"); return value; }
  private static int timeout(int ms) { if (ms <= 0) throw new IllegalArgumentException("Non-positive timeout"); return ms; }

  private void register(NetworkRequest request, NetworkCallback callback, Handler handler, int timeout) {
    register(request, callback, handler, timeout, false);
  }

  private void register(NetworkRequest request, NetworkCallback callback, Handler handler, int timeout, boolean best) {
    if (callback == null) throw new IllegalArgumentException("null NetworkCallback");
    Handler on = handler == null ? background() : handler;
    synchronized (callbacks) {
      if (callbacks.size() >= 99) throw new TooManyRequestsException();
      if (callback instanceof Operation op) releaseNetworkRequest(op.intent);
      callback.known = true;
      long deadline = timeout > 0 ? android.os.SystemClock.uptimeMillis() + timeout : 0L;
      Registration registration = new Registration(request, callback, on, best, deadline);
      callbacks.add(registration);
      registration.update(false, false);
      if (timeout > 0 && !registration.satisfied) on.postDelayed(() -> {
        synchronized (callbacks) {
          if (registration.satisfied || !callbacks.remove(registration)) return;
        }
        callback.onUnavailable();
      }, timeout);
    }
  }

  private final class Registration {
    final NetworkRequest request;
    final NetworkCallback callback;
    final Handler handler;
    final boolean best;
    final long deadline;
    boolean wifi, mobile, satisfied;
    Registration(NetworkRequest request, NetworkCallback callback, Handler handler, boolean best, long deadline) {
      this.request = request;
      this.callback = callback;
      this.handler = handler;
      this.best = best;
      this.deadline = deadline;
    }
    private boolean matches(Network network) {
      if (request == null) return active() == network;
      return connected(network) && request.canBeSatisfiedBy(capabilities(network));
    }
    private boolean registered() { synchronized (callbacks) { return callbacks.contains(this); } }
    private void lost(Network network) { handler.post(() -> { if (registered()) callback.onLost(network); }); }
    private void available(Network network, boolean signalOnly) {
      NetworkCapabilities snapshot = capabilities(network);
      handler.post(() -> {
        if (!signalOnly && registered()) callback.onAvailable(network);
        if (registered()) callback.onCapabilitiesChanged(network, snapshot);
        if (!signalOnly && registered()) callback.onLinkPropertiesChanged(network, link(network));
        if (!signalOnly && registered()) callback.onBlockedStatusChanged(network, false);
      });
    }
    void update(boolean signal, boolean rates) {
      if (deadline > 0 && !satisfied && android.os.SystemClock.uptimeMillis() >= deadline) return;
      boolean nextWifi = matches(WIFI);
      boolean nextMobile = !(best && nextWifi) && matches(MOBILE);
      if (wifi && !nextWifi) lost(WIFI);
      if (mobile && !nextMobile) lost(MOBILE);
      if (nextWifi && (!wifi || signal || rates)) available(WIFI, wifi);
      if (nextMobile && (!mobile || rates)) available(MOBILE, mobile);
      wifi = nextWifi;
      mobile = nextMobile;
      satisfied |= wifi || mobile;
    }
  }

  // Called by the device after it has published the new radio state.
  private void radiosChanged(boolean signal, boolean becameActive, boolean rates) {
    synchronized (callbacks) {
      if (!connected(bound)) bound = null;
      for (Registration r : callbacks) r.update(signal, rates);
      if (becameActive) for (OnNetworkActiveListener listener : listeners.keySet())
        background().post(listener::onNetworkActive);
    }
  }

  public void unregisterNetworkCallback(NetworkCallback callback) {
    if (callback == null) throw new IllegalArgumentException("null NetworkCallback");
    synchronized (callbacks) {
      if (!callback.known) throw new IllegalArgumentException("NetworkCallback was not registered");
      for (int i = callbacks.size() - 1; i >= 0; i--)
        if (callbacks.get(i).callback == callback) callbacks.remove(i);
    }
  }
}
