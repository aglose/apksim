package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.IpPrefix;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.RouteInfo;
import java.io.IOException;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import org.robolectric.shadows.ShadowNetwork;
import org.robolectric.shadows.ShadowNetworkCapabilities;

/**
 * Shows the app the host's real network interfaces as Android networks. Robolectric's stand-ins have no
 * interface names or addresses, and libwebrtc ignores every interface that ConnectivityManager does not
 * name, so without this a WebRTC call only ever offered loopback candidates. The interface with the
 * default route becomes Wi-Fi, whatever Linux calls it ({@link #defaultRoutes}); other tunnel interfaces with an IPv4
 * address (WireGuard-style VPNs) become VPNs that also carry the underlying Wi-Fi's transport, WifiInfo and signal, as a
 * device's VPN network does (issue 347); VPN-only without one.
 * Without such an interface a stand-in Wi-Fi is there when requests are answered all the same: from a recording
 * (`--network replay`), or, with nothing but the loopback, by a proxy for the JVM ({@link #proxied}).
 */
final class HostNetworks {
  private HostNetworks() {}

  private static volatile Context pendingApp;

  /** Arms lazy installation on first ConnectivityManager/WifiManager lookup (avoids ~200 android.net/wifi classes when unused). */
  static void arm(Context app) {
    installed = false;
    pendingApp = app;
  }

  /** Installs the host's networks once if armed (safe to call re-entrantly while installing). */
  static void ensureInstalled() {
    Context app = pendingApp;
    if (app == null) return;
    synchronized (HostNetworks.class) {
      app = pendingApp;
      if (app == null) return;
      pendingApp = null;
      try {
        install(app);
        NetConnectivity.networksReplaced();
      } catch (Exception e) {
        System.err.println("[apksim] host networks: " + e);
      }
    }
  }

  static void install(Context context) throws Exception {
    pendingApp = null;
    ConnectivityManager cm = context.getSystemService(ConnectivityManager.class);
    var shadow = shadowOf(cm);
    shadow.clearAllNetworks();
    installed = true;
    installedDownKbps = downKbps();
    installedUpKbps = upKbps(false);
    int netId = 100;
    // A device's VPN network carries the underlying network's transports too (WIFI|VPN), and an app classifying the
    // last callback's transports must see Wi-Fi there (issue 347). The underlying one is the first non-tunnel network.
    NetworkInterface underlying = null;
    var routed = defaultRoutes();
    // The way out first, as the first direct one is the active network: a second card's cable may lead nowhere.
    var interfaces = new ArrayList<>(interfaces());
    interfaces.sort(Comparator.comparingInt(ni -> {
      int i = routed.indexOf(ni.getName());
      return i < 0 ? routed.size() : i;
    }));
    for (NetworkInterface ni : interfaces) {
      if (isDirect(ni, routed)) { underlying = ni; break; }
    }
    // Else a Linux laptop's Wi-Fi without a default route; else a point-to-point link with one (a modem's ppp0 or wwan0, a
    // container on a WireGuard link), which is then the way out and no VPN over another: of two the last, as a VPN's
    // route comes before that of the link under it. Else the tap that is some sandboxes' and virtual machines' only
    // interface. Beside any of these a tap is a virtual machine host's end of a guest's network, which leads nowhere.
    if (underlying == null) underlying = named(interfaces, "wl");
    if (underlying == null) {
      for (NetworkInterface ni : interfaces) {
        if (ni.isUp() && hasIpv4(ni) && isTunnel(ni) && routed.contains(ni.getName())) underlying = ni;
      }
    }
    if (underlying == null) underlying = named(interfaces, "tap");
    // A second Wi-Fi beside the first (an adapter on a device's own access point) is a network too, and so is a second tap.
    String kind = null;
    for (String k : new String[] {"wl", "tap"}) if (underlying != null && underlying.getName().startsWith(k)) kind = k;
    NetworkInfo active = null;
    NetworkCapabilities activeCaps = null;
    LinkProperties activeLinks = null;
    for (NetworkInterface ni : interfaces) {
      if (!ni.isUp() || ni.isLoopback() || !hasIpv4(ni)) continue;
      boolean tunnel = isTunnel(ni) && !ni.equals(underlying);
      // Other bridges and virtual adapters are not the way out.
      if (!tunnel && !ni.equals(underlying) && !isDirect(ni, routed)
          && (kind == null || !ni.getName().startsWith(kind))) continue;
      int type = tunnel ? ConnectivityManager.TYPE_VPN : ConnectivityManager.TYPE_WIFI;
      NetworkInfo info = NetInfos.connected(type);
      // Robolectric finds the active network by its type (getActiveNetwork looks netId TYPE_WIFI up), so the default
      // one gets that netId; otherwise the app was handed Robolectric's own stand-in, which has no capabilities but a
      // transport (no NET_CAPABILITY_INTERNET or VALIDATED, which apps check before going online).
      Network network = ShadowNetwork.newInstance(active == null && !tunnel ? type : netId++);
      shadow.addNetwork(network, info);

      // A VPN network over Wi-Fi shows the underlying network's address.
      InetAddress v4 = null;
      for (InterfaceAddress a : (tunnel && underlying != null ? underlying : ni).getInterfaceAddresses()) {
        if (a.getAddress() instanceof Inet4Address && !a.getAddress().isLinkLocalAddress()) v4 = a.getAddress();
      }
      NetworkCapabilities caps = capabilities(tunnel, !tunnel || underlying != null, v4);
      shadow.setNetworkCapabilities(network, caps);

      LinkProperties lp = new LinkProperties();
      lp.setInterfaceName(ni.getName());
      for (InterfaceAddress a : ni.getInterfaceAddresses()) {
        if (a.getAddress().isLinkLocalAddress()) continue;
        LinkAddress address = new LinkAddress(a.getAddress(), a.getNetworkPrefixLength());
        lp.addLinkAddress(address);
        lp.addRoute(new RouteInfo(address, null, ni.getName()));
        if (!tunnel && a.getAddress() instanceof Inet4Address) lease(lp, address);
      }
      shadow.setLinkProperties(network, lp);
      if (active == null && !tunnel) {
        active = info;
        activeCaps = caps;
        activeLinks = lp;
      }
      if (Boolean.getBoolean("apksim.verbose")) System.err.println("[apksim] network " + ni.getName() + " as " + info.getTypeName());
    }
    if (active == null && (dev.apksim.net.Net.replaying() || noInterface(interfaces) && proxied())) {
      active = NetInfos.connected(ConnectivityManager.TYPE_WIFI);
      LinkAddress address = new LinkAddress(InetAddress.ofLiteral("10.0.2.16"), 24);  // as an emulator's Wi-Fi
      activeCaps = capabilities(false, true, address.getAddress());
      activeLinks = new LinkProperties();
      activeLinks.setInterfaceName("wlan0");
      activeLinks.addLinkAddress(address);
      activeLinks.addRoute(new RouteInfo(address, null, "wlan0"));
      lease(activeLinks, address);
      Network network = ShadowNetwork.newInstance(ConnectivityManager.TYPE_WIFI);
      shadow.addNetwork(network, active);
      shadow.setNetworkCapabilities(network, activeCaps);
      shadow.setLinkProperties(network, activeLinks);
    }
    if (active != null) {
      shadow.setActiveNetworkInfo(active);
      // Robolectric's getActiveNetwork() answers with its own Network for the active type, not the one added above:
      // give that one the same capabilities (INTERNET, VALIDATED), as apps ask getNetworkCapabilities(activeNetwork).
      Network reported = cm.getActiveNetwork();
      if (reported != null) {
        shadow.setNetworkCapabilities(reported, activeCaps);
        shadow.setLinkProperties(reported, activeLinks);
      }
    }
    // Callbacks registered before (in Application.onCreate, when Host installs these after it) hear of them now, and
    // the sticky broadcasts say so. Not with --network-profile offline or the radios changed (--wifi off, --cellular on):
    // NetConnectivity.networksReplaced, next, shows what may show, then tells everyone (else they would hear connected,
    // then not).
    if (NetConnectivity.announcesInstall()) {
      ShadowSimConnectivityManager.rematch();
      SystemBroadcasts.network(context);
    }
  }

  /** The host's network interfaces: none in a sandbox whose loopback is down too, which the JDK throws for. */
  private static List<NetworkInterface> interfaces() {
    try {
      return Collections.list(NetworkInterface.getNetworkInterfaces());
    } catch (java.net.SocketException e) {
      return List.of();
    }
  }

  /** Only a loopback, as in a sandbox or container without a network: not a computer whose Wi-Fi is off. */
  private static boolean noInterface(List<NetworkInterface> interfaces) throws java.net.SocketException {
    for (NetworkInterface ni : interfaces) if (ni.isUp() && !ni.isLoopback()) return false;
    return true;
  }

  /**
   * Whether requests leave through a proxy the JVM was given (`--jvm -Dhttps.proxyHost=...`). A sandbox or container
   * with no interface of its own but such a proxy is online, and its app has to be told so: WorkManager runs nothing
   * that needs a network without one, and an app that picks a network for its requests finds none.
   */
  private static boolean proxied() {
    for (String p : new String[] {"https.proxyHost", "http.proxyHost", "socksProxyHost"}) {
      if (!System.getProperty(p, "").isEmpty()) return true;
    }
    return false;
  }

  /** A connected Wi-Fi's capabilities (v4: its address), a VPN's over it, or a VPN's alone. */
  private static NetworkCapabilities capabilities(boolean tunnel, boolean wifi, InetAddress v4) {
    NetworkCapabilities caps = ShadowNetworkCapabilities.newInstance();
    var capsShadow = shadowOf(caps);
    if (tunnel) capsShadow.addTransportType(NetworkCapabilities.TRANSPORT_VPN);
    if (wifi) capsShadow.addTransportType(NetworkCapabilities.TRANSPORT_WIFI);
    capsShadow.addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET);
    capsShadow.addCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED);
    if (!tunnel) capsShadow.addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN);
    // What a device's Wi-Fi network also has, and a NetworkRequest asks for by default (NOT_RESTRICTED, TRUSTED,
    // NOT_VPN, NOT_VCN_MANAGED): without them no request matched the network (ShadowSimConnectivityManager).
    for (int c : new int[] {NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED, NetworkCapabilities.NET_CAPABILITY_TRUSTED,
        NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING, NetworkCapabilities.NET_CAPABILITY_NOT_CONGESTED,
        NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED, NetworkCapabilities.NET_CAPABILITY_FOREGROUND,
        NetworkCapabilities.NET_CAPABILITY_NOT_VCN_MANAGED}) {
      capsShadow.addCapability(c);
    }
    if (wifi) {
      capsShadow.addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED);
      // As ConnectivityService shows a Wi-Fi network to an app: its WifiInfo (location fields redacted) and signal;
      // a VPN network over it shows the underlying network's.
      caps.setTransportInfo(SimWifi.connected(false, v4));
      caps.setSignalStrength(Radios.rssi);
    }
    caps.setLinkDownstreamBandwidthKbps(installedDownKbps);
    caps.setLinkUpstreamBandwidthKbps(installedUpKbps);
    return caps;
  }

  /**
   * What DHCP gives a device with this address: the router (the subnet's first address, not asked of the host's routing
   * table) as its default route and DHCP server, and a DNS server that an app's own resolver can ask. A /31 or /32, as
   * of a point-to-point link or a cloud machine, has no room for a router: it is the neighbour a /30 would have, with a
   * route of its own, as AOSP adds one for a gateway outside the subnet (StaticIpConfiguration.getRoutes, Android 17).
   */
  private static void lease(LinkProperties lp, LinkAddress a) {
    int prefix = Math.min(a.getPrefixLength(), 30);
    if (prefix < 1 || lp.getDhcpServerAddress() != null) return;
    byte[] b = a.getAddress().getAddress();
    int ip = (b[0] & 255) << 24 | (b[1] & 255) << 16 | (b[2] & 255) << 8 | b[3] & 255;
    int router = (ip & -1 << 32 - prefix) + 1;
    if (router == ip) router++;  // this machine has the first address
    try {
      Inet4Address gateway = (Inet4Address) InetAddress.getByAddress(
          new byte[] {(byte) (router >> 24), (byte) (router >> 16), (byte) (router >> 8), (byte) router});
      if (!new RouteInfo(a, null, lp.getInterfaceName()).matches(gateway)) {
        lp.addRoute(new RouteInfo(new LinkAddress(gateway, 32), null, lp.getInterfaceName()));
      }
      lp.addRoute(new RouteInfo((IpPrefix) null, gateway, lp.getInterfaceName()));
      InetAddress dns = BeamSandbox.ON ? gateway : hostDns();
      if (dns != null) lp.addDnsServer(dns);
      lp.setDhcpServerAddress(gateway);
    } catch (java.net.UnknownHostException e) {
      throw new IllegalStateException(e);  // four bytes are always an address
    }
  }

  /**
   * The first name server the host asks (/etc/resolv.conf, an IPv4 one if it has any), or null. Not the router: a Docker
   * bridge's answers no DNS, nor do many offices'. A beamed app gets the router instead: the host's resolver is not
   * a web site's to know. One that sends its own DNS packets may then get no answer; names looked up through the
   * system resolve as ever.
   */
  private static InetAddress hostDns() {
    InetAddress found = null;
    try {
      for (String line : Files.readAllLines(Path.of("/etc/resolv.conf"), StandardCharsets.ISO_8859_1)) {
        String[] w = line.trim().split("\\s+");
        if (w.length < 2 || !w[0].equals("nameserver")) continue;
        InetAddress a;
        try {
          a = InetAddress.ofLiteral(w[1]);
        } catch (IllegalArgumentException e) {
          continue;
        }
        if (a instanceof Inet4Address) return a;
        if (found == null && !a.isLinkLocalAddress()) found = a;
      }
    } catch (IOException e) {
      // a host without one: no server is better than one that does not answer
    }
    return found;
  }

  private static volatile boolean installed;
  /** The rates the installed networks were given: NetConnectivity replaces these, not ones a test set. */
  static int installedDownKbps, installedUpKbps;

  /** Whether the host's networks are in since the last {@link #arm}: before, a change has nothing to update. */
  static boolean installed() {
    return installed;
  }

  /**
   * ConnectivityService's estimate of a link: Android's defaults for Wi-Fi and LTE, or the rate `network 3g`, `lossy` or
   * `bandwidth KBPS` holds the app to when that is lower.
   */
  static int downKbps() {
    int held = dev.apksim.net.Net.downKbps();
    return held > 0 ? Math.min(held, 30_000) : 30_000;
  }

  static int upKbps(boolean cellular) {
    int held = dev.apksim.net.Net.upKbps(), link = cellular ? 15_000 : 12_000;
    return held > 0 ? Math.min(held, link) : link;
  }

  private static boolean isTunnel(NetworkInterface ni) throws java.net.SocketException {
    return ni.getName().startsWith("utun") || ni.isPointToPoint();
  }

  /**
   * Ethernet is en* on macOS and eth* on Linux (a container's eth0: without it the app saw no network at all there); what
   * has a default route is the way out by any name.
   */
  private static boolean isDirect(NetworkInterface ni, List<String> routed) throws java.net.SocketException {
    return ni.isUp() && !ni.isLoopback() && hasIpv4(ni) && !isTunnel(ni)
        && (ni.getName().startsWith("en") || ni.getName().startsWith("eth") || routed.contains(ni.getName()));
  }

  /**
   * The interfaces that Linux's IPv4 default routes leave by, the one in use (lowest metric) first, as the kernel lists
   * them: a name does not tell there. Wi-Fi is wlp2s0 or wlan0, a bridge (br0) or a bond has the address of the cards in
   * it, a container's may have any name (issue 1837). Not docker0 and the like, which no default route uses. Empty on a
   * Mac, which has no such file.
   */
  private static List<String> defaultRoutes() {
    List<String> names = new ArrayList<>();
    try {
      for (String line : Files.readAllLines(Path.of("/proc/net/route"), StandardCharsets.ISO_8859_1)) {
        String[] w = line.trim().split("\\s+");  // Iface Destination Gateway Flags RefCnt Use Metric Mask ...
        if (w.length > 7 && w[1].equals("00000000") && w[7].equals("00000000")) names.add(w[0]);
      }
    } catch (IOException e) {
      // a Mac, or a sandbox without /proc: the names above are all there is
    }
    return names;
  }

  /** The first interface in use, with an address, whose name starts so; or null. */
  private static NetworkInterface named(List<NetworkInterface> interfaces, String prefix) throws java.net.SocketException {
    for (NetworkInterface ni : interfaces) {
      if (ni.getName().startsWith(prefix) && ni.isUp() && hasIpv4(ni) && !isTunnel(ni)) return ni;
    }
    return null;
  }

  private static boolean hasIpv4(NetworkInterface ni) {
    for (InterfaceAddress a : ni.getInterfaceAddresses()) {
      if (a.getAddress() instanceof Inet4Address && !a.getAddress().isLinkLocalAddress()) return true;
    }
    return false;
  }
}
