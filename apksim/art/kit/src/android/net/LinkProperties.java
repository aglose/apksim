package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/** The addresses, routes and servers of a network. */
public final class LinkProperties implements Parcelable {
  private String link, domains;
  private final List<LinkAddress> addresses = new ArrayList<>();
  private final List<InetAddress> servers = new ArrayList<>();
  private final List<RouteInfo> routes = new ArrayList<>();
  private ProxyInfo proxy;
  private Inet4Address dhcp;
  private IpPrefix nat64;
  private int mtu;

  public LinkProperties() {}

  public void clear() { link = domains = null; addresses.clear(); servers.clear(); routes.clear(); proxy = null; dhcp = null; nat64 = null; mtu = 0; }
  public String getInterfaceName() { return link; }
  public void setInterfaceName(String name) { link = name; }
  public List<LinkAddress> getLinkAddresses() { return Collections.unmodifiableList(addresses); }
  public void setLinkAddresses(Collection<LinkAddress> all) { addresses.clear(); addresses.addAll(all); }
  public List<InetAddress> getDnsServers() { return Collections.unmodifiableList(servers); }
  public void setDnsServers(Collection<InetAddress> all) { servers.clear(); servers.addAll(all); }
  public List<RouteInfo> getRoutes() { return Collections.unmodifiableList(routes); }
  public boolean addRoute(RouteInfo route) { return !routes.contains(route) && routes.add(route); }
  public String getDomains() { return domains; }
  public void setDomains(String domains) { this.domains = domains; }
  public ProxyInfo getHttpProxy() { return proxy; }
  public void setHttpProxy(ProxyInfo proxy) { this.proxy = proxy; }
  public Inet4Address getDhcpServerAddress() { return dhcp; }
  public void setDhcpServerAddress(Inet4Address address) { dhcp = address; }
  public IpPrefix getNat64Prefix() { return nat64; }
  public void setNat64Prefix(IpPrefix prefix) { nat64 = prefix; }
  public int getMtu() { return mtu; }
  public void setMtu(int mtu) { this.mtu = mtu; }
  public boolean isPrivateDnsActive() { return false; }
  public String getPrivateDnsServerName() { return null; }
  public boolean isWakeOnLanSupported() { return false; }

  @Override public boolean equals(Object o) {
    if (!(o instanceof LinkProperties)) return false;
    LinkProperties p = (LinkProperties) o;
    return Objects.equals(link, p.link) && Objects.equals(domains, p.domains) && addresses.equals(p.addresses) && servers.equals(p.servers)
        && routes.equals(p.routes) && Objects.equals(proxy, p.proxy) && Objects.equals(dhcp, p.dhcp) && Objects.equals(nat64, p.nat64) && mtu == p.mtu;
  }
  @Override public int hashCode() { return Objects.hash(link, addresses, servers, domains, routes, mtu); }
  @Override public String toString() {
    return "{InterfaceName: " + link + " LinkAddresses: " + addresses + " DnsAddresses: " + servers + " Domains: " + domains + " MTU: " + mtu + " Routes: " + routes + "}";
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) {
    to.writeString(link);
    to.writeString(domains);
    to.writeInt(mtu);
    to.writeTypedList(addresses);
    to.writeTypedList(routes);
    to.writeInt(servers.size());
    for (InetAddress a : servers) to.writeByteArray(a.getAddress());
    to.writeByteArray(dhcp == null ? null : dhcp.getAddress());
  }
  public static final Creator<LinkProperties> CREATOR = new Creator<LinkProperties>() {
    @Override public LinkProperties createFromParcel(Parcel from) {
      LinkProperties p = new LinkProperties();
      p.link = from.readString();
      p.domains = from.readString();
      p.mtu = from.readInt();
      from.readTypedList(p.addresses, LinkAddress.CREATOR);
      from.readTypedList(p.routes, RouteInfo.CREATOR);
      try {
        for (int n = from.readInt(); n > 0; n--) p.servers.add(InetAddress.getByAddress(from.createByteArray()));
        byte[] dhcp = from.createByteArray();
        if (dhcp != null) p.dhcp = (Inet4Address) InetAddress.getByAddress(dhcp);
      } catch (UnknownHostException e) { return null; }
      return p;
    }
    @Override public LinkProperties[] newArray(int n) { return new LinkProperties[n]; }
  };
}
