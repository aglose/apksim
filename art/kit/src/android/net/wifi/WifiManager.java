package android.net.wifi;

import android.content.Context;
import android.content.pm.PackageManager;
import android.location.LocationManager;
import android.net.DhcpInfo;
import java.util.ArrayList;
import java.util.List;

/** The simulated Wi-Fi radio and the access point it is connected to. */
public class WifiManager {
  @Deprecated public static final String ACTION_PICK_WIFI_NETWORK = "android.net.wifi.PICK_WIFI_NETWORK";
  @Deprecated public static final int ERROR_AUTHENTICATING = 1;
  public static final String EXTRA_NETWORK_INFO = "networkInfo";
  public static final String EXTRA_NEW_RSSI = "newRssi";
  public static final String EXTRA_PREVIOUS_WIFI_STATE = "previous_wifi_state";
  public static final String EXTRA_RESULTS_UPDATED = "resultsUpdated";
  public static final String EXTRA_WIFI_STATE = "wifi_state";
  public static final String NETWORK_STATE_CHANGED_ACTION = "android.net.wifi.STATE_CHANGE";
  public static final String RSSI_CHANGED_ACTION = "android.net.wifi.RSSI_CHANGED";
  public static final String SCAN_RESULTS_AVAILABLE_ACTION = "android.net.wifi.SCAN_RESULTS";
  public static final String WIFI_STATE_CHANGED_ACTION = "android.net.wifi.WIFI_STATE_CHANGED";
  public static final int ACTION_REMOVE_SUGGESTION_LINGER = 1, ACTION_REMOVE_SUGGESTION_DISCONNECT = 2;
  public static final int STATUS_NETWORK_SUGGESTIONS_SUCCESS = 0, STATUS_NETWORK_SUGGESTIONS_ERROR_INTERNAL = 1, STATUS_NETWORK_SUGGESTIONS_ERROR_APP_DISALLOWED = 2,
      STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_DUPLICATE = 3, STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_EXCEEDS_MAX_PER_APP = 4, STATUS_NETWORK_SUGGESTIONS_ERROR_REMOVE_INVALID = 5,
      STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_NOT_ALLOWED = 6, STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_INVALID = 7;
  public static final String UNKNOWN_SSID = "<unknown ssid>";
  @Deprecated public static final int WIFI_MODE_FULL = 1;
  @Deprecated public static final int WIFI_MODE_SCAN_ONLY = 2;
  @Deprecated public static final int WIFI_MODE_FULL_HIGH_PERF = 3;
  public static final int WIFI_MODE_FULL_LOW_LATENCY = 4;
  public static final int WIFI_STATE_DISABLING = 0;
  public static final int WIFI_STATE_DISABLED = 1;
  public static final int WIFI_STATE_ENABLING = 2;
  public static final int WIFI_STATE_ENABLED = 3;
  public static final int WIFI_STATE_UNKNOWN = 4;

  private final Context context;
  WifiManager(Context context) { this.context = context; }

  private boolean mayLocate() {
    if (context.checkSelfPermission(android.Manifest.permission.ACCESS_WIFI_STATE) != PackageManager.PERMISSION_GRANTED
        || context.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return false;
    LocationManager location = context.getSystemService(LocationManager.class);
    return location != null && location.isLocationEnabled();
  }
  static native boolean online();
  static native boolean enabled();
  static native int signal();
  static native boolean setEnabled(boolean on);

  public boolean isWifiEnabled() { return enabled(); }
  public int getWifiState() { return enabled() ? WIFI_STATE_ENABLED : WIFI_STATE_DISABLED; }
  @Deprecated public boolean setWifiEnabled(boolean on) { return setEnabled(on); }
  @Deprecated public WifiInfo getConnectionInfo() {
    boolean connected = online();
    return new WifiInfo(connected, connected && mayLocate());
  }
  @Deprecated public DhcpInfo getDhcpInfo() {
    DhcpInfo d = new DhcpInfo();
    if (online()) {
      d.ipAddress = 0x1002000a;
      d.gateway = d.serverAddress = d.dns1 = 0x0202000a; // Same simulated router as the Wi-Fi LinkProperties.
      d.leaseDuration = 86400;
    }
    return d;
  }
  public List<ScanResult> getScanResults() {
    List<ScanResult> found = new ArrayList<>();
    WifiInfo current = getConnectionInfo();
    if (current.getNetworkId() >= 0) found.add(new ScanResult(current));
    return found;
  }
  @Deprecated public boolean startScan() { return false; } // refused, as when an app scans too often
  @Deprecated public static int calculateSignalLevel(int rssi, int levels) {
    return rssi <= -100 ? 0 : rssi >= -55 ? levels - 1 : (int) ((float) (rssi + 100) * (levels - 1) / 45);
  }
  // The instance API uses the platform thresholds, matching the radio control.
  public int calculateSignalLevel(int rssi) {
    return rssi < -88 ? 0 : rssi < -77 ? 1 : rssi < -66 ? 2 : rssi < -55 ? 3 : 4;
  }
  public int getMaxSignalLevel() { return 4; }
  public boolean is5GHzBandSupported() { return true; }
  public boolean is6GHzBandSupported() { return false; }
  // What the radio of an ordinary phone can do.
  public boolean is24GHzBandSupported() { return true; }
  public boolean isAutoWakeupEnabled() { return true; }
  public boolean isDecoratedIdentitySupported() { return true; }
  public boolean isEasyConnectEnrolleeResponderModeSupported() { return true; }
  public boolean isEasyConnectSupported() { return true; }
  public boolean isEnhancedOpenSupported() { return true; }
  public boolean isPasspointTermsAndConditionsSupported() { return true; }
  public boolean isScanThrottleEnabled() { return true; }
  public boolean isTlsMinimumVersionSupported() { return true; }
  public boolean isTlsV13Supported() { return true; }
  public boolean isTrustOnFirstUseSupported() { return true; }
  public boolean isWepSupported() { return true; }
  public boolean isWifiDisplayR2Supported() { return true; }
  public boolean isWifiPasspointEnabled() { return true; }
  public boolean isWpa3SaeSupported() { return true; }
  public boolean isWpa3SuiteBSupported() { return true; }
  public boolean isWpaPersonalSupported() { return true; }
  public boolean is60GHzBandSupported() { return false; }
  public boolean isAggressiveRoamingModeSupported() { return false; }
  public boolean isBridgedApConcurrencySupported() { return false; }
  public boolean isD2dSupportedWhenInfraStaDisabled() { return false; }
  public boolean isDeviceToApRttSupported() { return false; }
  public boolean isDualBandSimultaneousSupported() { return false; }
  public boolean isEasyConnectDppAkmSupported() { return false; }
  public boolean isEnhancedPowerReportingSupported() { return false; }
  public boolean isMakeBeforeBreakWifiSwitchingSupported() { return false; }
  public boolean isPreferredNetworkOffloadSupported() { return false; }
  public boolean isScanAlwaysAvailable() { return false; }
  public boolean isStaApConcurrencySupported() { return false; }
  public boolean isStaBridgedApConcurrencySupported() { return false; }
  public boolean isStaConcurrencyForLocalOnlyConnectionsSupported() { return false; }
  public boolean isStaConcurrencyForMultiInternetSupported() { return false; }
  public boolean isTdlsSupported() { return false; }
  public boolean isTidToLinkMappingNegotiationSupported() { return false; }
  public boolean isWapiSupported() { return false; }
  public boolean isWpa3SaeH2eSupported() { return false; }
  public boolean isWpa3SaePublicKeySupported() { return false; }
  public int getStaConcurrencyForMultiInternetMode() { return 0; }

  // The app has saved and suggested no network, and since Android 10 it may not change the user's.
  @Deprecated public List<WifiConfiguration> getConfiguredNetworks() { return new ArrayList<>(); }
  public List<WifiConfiguration> getCallerConfiguredNetworks() { throw new SecurityException("Caller is not a device owner, profile owner, system app, or privileged app"); }
  @Deprecated public int addNetwork(WifiConfiguration network) { return -1; }
  @Deprecated public int updateNetwork(WifiConfiguration network) { return -1; }
  @Deprecated public boolean removeNetwork(int id) { return false; }
  @Deprecated public boolean enableNetwork(int id, boolean others) { return false; }
  @Deprecated public boolean disableNetwork(int id) { return false; }
  @Deprecated public boolean disconnect() { return false; }
  @Deprecated public boolean reconnect() { return false; }
  @Deprecated public boolean reassociate() { return false; }
  @Deprecated public boolean pingSupplicant() { return isWifiEnabled(); }
  @Deprecated public boolean saveConfiguration() { return false; }
  public List<android.net.wifi.hotspot2.PasspointConfiguration> getPasspointConfigurations() { return new ArrayList<>(); }
  public int getMaxNumberOfChannelsPerNetworkSpecifierRequest() { return 5; }
  public int getMaxNumberOfNetworkSuggestionsPerApp() { return 1024; }

  // Suggestions are kept for the app to read back. No other network is ever in reach to connect to.
  private static final List<WifiNetworkSuggestion> SUGGESTED = new ArrayList<>();
  public synchronized List<WifiNetworkSuggestion> getNetworkSuggestions() { return new ArrayList<>(SUGGESTED); }
  public synchronized int addNetworkSuggestions(List<WifiNetworkSuggestion> more) {
    for (WifiNetworkSuggestion one : more) if (SUGGESTED.contains(one)) return STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_DUPLICATE;
    if (SUGGESTED.size() + more.size() > getMaxNumberOfNetworkSuggestionsPerApp()) return STATUS_NETWORK_SUGGESTIONS_ERROR_ADD_EXCEEDS_MAX_PER_APP;
    SUGGESTED.addAll(more);
    return STATUS_NETWORK_SUGGESTIONS_SUCCESS;
  }
  public int removeNetworkSuggestions(List<WifiNetworkSuggestion> some) { return removeNetworkSuggestions(some, ACTION_REMOVE_SUGGESTION_DISCONNECT); }
  public synchronized int removeNetworkSuggestions(List<WifiNetworkSuggestion> some, int action) {
    if (some.isEmpty()) { SUGGESTED.clear(); return STATUS_NETWORK_SUGGESTIONS_SUCCESS; }
    if (!SUGGESTED.containsAll(some)) return STATUS_NETWORK_SUGGESTIONS_ERROR_REMOVE_INVALID;
    SUGGESTED.removeAll(some);
    return STATUS_NETWORK_SUGGESTIONS_SUCCESS;
  }

  // Nobody scans and Wi-Fi stays as it is, so these are never called.
  public abstract static class ScanResultsCallback { public abstract void onScanResultsAvailable(); }
  public void registerScanResultsCallback(java.util.concurrent.Executor executor, ScanResultsCallback callback) {
    java.util.Objects.requireNonNull(executor, "executor cannot be null");
    java.util.Objects.requireNonNull(callback, "callback cannot be null");
  }
  public void unregisterScanResultsCallback(ScanResultsCallback callback) { java.util.Objects.requireNonNull(callback, "callback cannot be null"); }
  public static int compareSignalLevel(int a, int b) { return a - b; }
  public boolean isP2pSupported() { return false; }
  public boolean isWifiStandardSupported(int standard) { return standard >= ScanResult.WIFI_STANDARD_LEGACY && standard <= ScanResult.WIFI_STANDARD_11AX; }

  // The computer keeps its own network awake: a lock only keeps count, which is all an app can see of it.
  private static class Lock {
    private final String kind;
    private boolean counted = true, held;
    private int count;
    Lock(String kind) { this.kind = kind; }
    synchronized void take() { if (counted) count++; held = true; }
    synchronized void give(String tag) {
      if (counted ? --count == 0 : held) held = false;
      if (counted && count < 0) throw new RuntimeException(kind + " under-locked " + tag);
    }
    synchronized void counted(boolean on) { counted = on; }
    synchronized boolean held() { return held; }
  }
  public class WifiLock {
    private final Lock lock = new Lock("WifiLock");
    private final String tag;
    WifiLock(String tag) { this.tag = tag; }
    public void acquire() { lock.take(); }
    public void release() { lock.give(tag); }
    public void setReferenceCounted(boolean on) { lock.counted(on); }
    public boolean isHeld() { return lock.held(); }
    public void setWorkSource(android.os.WorkSource source) {}
    @Override public String toString() { return "WifiLock{ " + tag + (isHeld() ? "; held = true" : "; held = false") + " }"; }
  }
  public class MulticastLock {
    private final Lock lock = new Lock("MulticastLock");
    private final String tag;
    MulticastLock(String tag) { this.tag = tag; }
    public void acquire() { lock.take(); }
    public void release() { lock.give(tag); }
    public void setReferenceCounted(boolean on) { lock.counted(on); }
    public boolean isHeld() { return lock.held(); }
    @Override public String toString() { return "MulticastLock{ " + tag + (isHeld() ? "; held = true" : "; held = false") + " }"; }
  }
  @Deprecated public WifiLock createWifiLock(String tag) { return createWifiLock(WIFI_MODE_FULL, tag); }
  public WifiLock createWifiLock(int lockType, String tag) {
    if (lockType < WIFI_MODE_FULL || lockType > WIFI_MODE_FULL_LOW_LATENCY) throw new IllegalArgumentException("lockType=" + lockType);
    return new WifiLock(tag);
  }
  public MulticastLock createMulticastLock(String tag) { return new MulticastLock(tag); }
}
