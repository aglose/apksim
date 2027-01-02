package android.net;

/** What the network's DHCP server gave, with addresses as little-endian numbers. */
public class DhcpInfo {
  public int ipAddress, gateway, netmask, dns1, dns2, serverAddress, leaseDuration;
  public DhcpInfo() {}
  private static String text(int a) { return (a & 255) + "." + (a >> 8 & 255) + "." + (a >> 16 & 255) + "." + (a >>> 24); }
  @Override public String toString() {
    return "ipaddr " + text(ipAddress) + " gateway " + text(gateway) + " netmask " + text(netmask) + " dns1 " + text(dns1) + " dns2 " + text(dns2)
        + " DHCP server " + text(serverAddress) + " lease " + leaseDuration + " seconds";
  }
}
