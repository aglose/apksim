package dev.apksim;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.LocationManager;
import android.net.ConnectivityManager;
import android.net.DhcpInfo;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkInfo;
import android.net.RouteInfo;
import android.net.wifi.ScanResult;
import android.net.wifi.SupplicantState;
import android.net.wifi.WifiConfiguration;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.net.wifi.WifiSsid;
import android.net.wifi.hotspot2.PasspointConfiguration;
import android.os.SystemClock;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowWifiManager;

/**
 * The connected Wi-Fi a device reports. HostNetworks shows the host's default interface as Wi-Fi, but WifiManager
 * still answered as no device does: getMaxSignalLevel() 0 (the stub IWifiManager's calculateSignalLevel), every
 * calculateSignalLevel 0 or a fixed fraction, and a blank WifiInfo. Code that buckets the level as
 * `calculateSignalLevel(rssi) / (maxSignalLevel / 4)` on API 31+ divided by zero (issue 96), and an
 * ArithmeticException in a coroutine may never be reported.
 * Here, as API 31+ devices: levels 0..4 from the platform's default thresholds (config_wifiRssiLevelThresholds,
 * RssiUtil), the static calculateSignalLevel(rssi, numLevels) by the classic formula (MIN_RSSI -100, MAX_RSSI -55),
 * and getConnectionInfo a connection at -50 dBm on 5 GHz while there is a network (`network offline`: disconnected,
 * rssi -127), its SSID, BSSID and network id redacted without ACCESS_FINE_LOCATION, its MAC always, as a device does.
 * The signal is Radios' (`network wifi signal DBM`), and Wi-Fi's switch too (`network wifi off`: isWifiEnabled false,
 * WIFI_STATE_DISABLED); the app's own setWifiEnabled switches it, as Robolectric let it at any targetSdk.
 * HostNetworks gives the Wi-Fi network's capabilities the same (redacted) WifiInfo and signal strength.
 */
final class SimWifi {
  private SimWifi() {}

  static final int FREQUENCY = 5180;
  static final int LINK_SPEED = 866;
  /** The emulator's network name. */
  static final String SSID = "AndroidWifi";
  private static final String BSSID = "02:15:b2:00:01:00";
  private static final String REDACTED_MAC = "02:00:00:00:00:00";
  /** RssiUtil's default thresholds (frameworks/opt/net/wifi, config_wifiRssiLevelThresholds): levels 0..4. */
  private static final int[] LEVEL_THRESHOLDS = {-88, -77, -66, -55};

  static int level(int rssi) {
    for (int i = 0; i < LEVEL_THRESHOLDS.length; i++) if (rssi < LEVEL_THRESHOLDS[i]) return i;
    return LEVEL_THRESHOLDS.length;
  }

  /** The connection as an app is shown it now: connected while the active network is the Wi-Fi one. */
  static WifiInfo info(Context context, boolean located) {
    ConnectivityManager cm = context.getSystemService(ConnectivityManager.class);
    @SuppressWarnings("deprecation")
    NetworkInfo active = cm == null ? null : cm.getActiveNetworkInfo();
    @SuppressWarnings("deprecation")
    boolean connected = active != null && active.isConnected() && active.getType() == ConnectivityManager.TYPE_WIFI;
    if (!connected) {
      WifiInfo info = new WifiInfo();
      info.setMacAddress(REDACTED_MAC);
      info.setSupplicantState(SupplicantState.DISCONNECTED);
      info.setRssi(-127);  // WifiInfo.INVALID_RSSI
      info.setBSSID(REDACTED_MAC);
      info.setNetworkId(-1);
      return info;
    }
    Network n = cm.getActiveNetwork();
    LinkProperties link = n == null ? null : cm.getLinkProperties(n);
    InetAddress address = null;
    if (link != null) {
      for (LinkAddress a : link.getLinkAddresses()) {
        if (a.getAddress() instanceof Inet4Address) {
          address = a.getAddress();
          break;
        }
      }
    }
    return connected(located, address);
  }

  /** A connection at RSSI on 5 GHz, its SSID, BSSID and network id shown only when `located`. */
  static WifiInfo connected(boolean located, InetAddress address) {
    WifiInfo info = new WifiInfo();
    info.setMacAddress(REDACTED_MAC);
    info.setSupplicantState(SupplicantState.COMPLETED);
    info.setRssi(Radios.rssi);
    info.setFrequency(FREQUENCY);
    info.setLinkSpeed(LINK_SPEED);
    info.setTxLinkSpeedMbps(LINK_SPEED);
    info.setRxLinkSpeedMbps(LINK_SPEED);
    info.setMaxSupportedTxLinkSpeedMbps(LINK_SPEED);
    info.setMaxSupportedRxLinkSpeedMbps(LINK_SPEED);
    info.setWifiStandard(ScanResult.WIFI_STANDARD_11AC);
    info.setCurrentSecurityType(WifiConfiguration.SECURITY_TYPE_OPEN);  // the emulator's network has no password
    if (located) {
      info.setInformationElements(List.of(ssidElement()));
      info.setSSID(WifiSsid.fromBytes(SSID.getBytes(StandardCharsets.UTF_8)));
      info.setBSSID(BSSID);
      info.setNetworkId(0);
    } else {
      info.setBSSID(REDACTED_MAC);  // as WifiInfo redacts it (a new WifiInfo has none); SSID stays <unknown ssid>
      info.setNetworkId(-1);
    }
    if (address != null) info.setInetAddress(address);
    return info;
  }

  private static ScanResult.InformationElement ssidElement() {
    return new ScanResult.InformationElement(ScanResult.InformationElement.EID_SSID, 0, SSID.getBytes(StandardCharsets.UTF_8));
  }

  /** The connected access point as a scan finds it, seen just now. */
  @SuppressWarnings("deprecation")
  private static ScanResult accessPoint() {
    ScanResult r = new ScanResult();
    r.setWifiSsid(WifiSsid.fromBytes(SSID.getBytes(StandardCharsets.UTF_8)));
    r.BSSID = BSSID;
    r.capabilities = "[ESS]";  // no security
    r.level = Radios.rssi;
    r.frequency = FREQUENCY;
    r.channelWidth = ScanResult.CHANNEL_WIDTH_80MHZ;
    r.centerFreq0 = FREQUENCY + 30;  // channel 42, the 80 MHz channel 36 is in
    r.setWifiStandard(ScanResult.WIFI_STANDARD_11AC);
    r.timestamp = SystemClock.elapsedRealtime() * 1000;
    r.informationElements = new ScanResult.InformationElement[] {ssidElement()};
    return r;
  }

  /** What an app may see of the surroundings: location granted and switched on, as WifiPermissionsUtil asks. */
  private static boolean mayScan(Context app) {
    if (app.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return false;
    LocationManager lm = app.getSystemService(LocationManager.class);
    return lm != null && lm.isLocationEnabled();
  }

  @SuppressWarnings("deprecation")
  private static LinkProperties wifiLink(Context app) {
    ConnectivityManager cm = app.getSystemService(ConnectivityManager.class);
    NetworkInfo active = cm == null ? null : cm.getActiveNetworkInfo();
    if (active == null || !active.isConnected() || active.getType() != ConnectivityManager.TYPE_WIFI) return null;
    Network n = cm.getActiveNetwork();
    return n == null ? null : cm.getLinkProperties(n);
  }

  /** An address as DhcpInfo and WifiInfo.getIpAddress have it: its first byte lowest. */
  private static int asInt(InetAddress a) {
    byte[] b = a.getAddress();
    return b.length != 4 ? 0 : b[0] & 255 | (b[1] & 255) << 8 | (b[2] & 255) << 16 | (b[3] & 255) << 24;
  }

  /** The Wi-Fi network's lease, from its LinkProperties; blank while not connected. The netmask is 0, as a device's. */
  static DhcpInfo dhcp(LinkProperties link) {
    DhcpInfo info = new DhcpInfo();
    if (link == null) return info;
    for (LinkAddress a : link.getLinkAddresses()) {
      if (a.getAddress() instanceof Inet4Address) info.ipAddress = asInt(a.getAddress());
    }
    for (RouteInfo r : link.getRoutes()) {
      if (r.isDefaultRoute() && r.getGateway() instanceof Inet4Address) info.gateway = asInt(r.getGateway());
    }
    for (InetAddress dns : link.getDnsServers()) {
      if (!(dns instanceof Inet4Address)) continue;
      if (info.dns1 == 0) info.dns1 = asInt(dns);
      else if (info.dns2 == 0) info.dns2 = asInt(dns);
    }
    if (link.getDhcpServerAddress() != null) info.serverAddress = asInt(link.getDhcpServerAddress());
    if (info.ipAddress != 0) info.leaseDuration = 86400;
    return info;
  }

  @Implements(WifiManager.class)
  public static class ShadowSimWifiManager extends ShadowWifiManager {
    /** The device's radio, which Robolectric's setters change from here: 5 GHz, as the connection shows, and WPA3. */
    public ShadowSimWifiManager() {
      setIs5GHzBandSupported(true);
      setWpa3SaeSupported(true);
      setWpa3SuiteBSupported(true);
    }

    /**
     * The other capabilities. True only for what an app merely asks about; not for what it would then use and find
     * missing here: Wi-Fi Direct, Easy Connect (its Settings screen) and Passpoint.
     */
    @Implementation(minSdk = 36)
    protected boolean isFeatureSupported(int feature) {
      return feature == WifiManager.WIFI_FEATURE_OWE || feature == WifiManager.WIFI_FEATURE_WEP
          || feature == WifiManager.WIFI_FEATURE_WPA_PERSONAL || feature == WifiManager.WIFI_FEATURE_TRUST_ON_FIRST_USE
          || feature == WifiManager.WIFI_FEATURE_SET_TLS_MINIMUM_VERSION || feature == WifiManager.WIFI_FEATURE_TLS_V1_3
          || feature == WifiManager.WIFI_FEATURE_DECORATED_IDENTITY;
    }

    @Implementation(minSdk = 31)
    protected boolean is24GHzBandSupported() {
      return true;
    }

    /** Foreground apps' scans are limited (four in two minutes), a device's default. */
    @Implementation(minSdk = 30)
    protected boolean isScanThrottleEnabled() {
      return true;
    }

    /** config_wifiNetworkSpecifierMaxPreferredChannels' default. */
    @Implementation(minSdk = 34)
    protected int getMaxNumberOfChannelsPerNetworkSpecifierRequest() {
      return 5;
    }

    /** No Passpoint profile is installed (the call threw). */
    @Implementation
    protected List<PasspointConfiguration> getPasspointConfigurations() {
      return new ArrayList<>();
    }

    /** The results a test set, else the access point the device is connected to, if the app may see it. */
    @Implementation
    @Override
    protected List<ScanResult> getScanResults() {
      List<ScanResult> set = super.getScanResults();
      if (set != null) return set;
      super.isWifiEnabled();  // its ACCESS_WIFI_STATE check
      List<ScanResult> out = new ArrayList<>();
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      if (app != null && mayScan(app) && wifiLink(app) != null) out.add(accessPoint());
      return out;
    }

    @Implementation
    @Override
    protected DhcpInfo getDhcpInfo() {
      DhcpInfo set = super.getDhcpInfo();
      if (set != null) return set;
      super.isWifiEnabled();  // its ACCESS_WIFI_STATE check
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      return dhcp(app == null ? null : wifiLink(app));
    }

    @Implementation
    protected int getMaxSignalLevel() {
      return LEVEL_THRESHOLDS.length;
    }

    @Implementation
    protected int calculateSignalLevel(int rssi) {
      return level(rssi);
    }

    @Implementation
    protected static int calculateSignalLevel(int rssi, int numLevels) {
      // WifiManager's static (deprecated) formula, which Robolectric replaced by a fixed fraction of numLevels.
      if (rssi <= -100) return 0;
      if (rssi >= -55) return numLevels - 1;
      return (int) ((float) (rssi + 100) * (numLevels - 1) / 45f);
    }

    @Implementation
    @Override
    protected boolean isWifiEnabled() {
      super.isWifiEnabled();  // its ACCESS_WIFI_STATE check
      return Radios.wifi;
    }

    @Implementation
    @Override
    protected int getWifiState() {
      super.getWifiState();  // its ACCESS_WIFI_STATE check
      return Radios.wifiState();
    }

    /**
     * Switches Wi-Fi as `network wifi on|off` does, at once on the main thread, as Robolectric's state changed at once
     * (a test reading isWifiEnabled right after still sees it), else posted there. Robolectric's answer stands (false
     * when it was told the app may not change Wi-Fi), at any targetSdk as Robolectric allowed: a device refuses apps
     * targeting 29 and up.
     */
    @Implementation
    @Override
    protected boolean setWifiEnabled(boolean enabled) {
      boolean ok = super.setWifiEnabled(enabled);
      if (!ok) return false;
      if (android.os.Looper.getMainLooper().isCurrentThread()) Radios.setWifi(enabled);
      else new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> Radios.setWifi(enabled));
      return true;
    }

    @Implementation
    @Override
    protected WifiInfo getConnectionInfo() {
      WifiInfo set = super.getConnectionInfo();  // its ACCESS_WIFI_STATE check, as a device's
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      if (app == null) return set;
      boolean located = app.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
      return info(app, located);
    }
  }
}
