package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Objects;

/** Where packets for a block of addresses go. */
public final class RouteInfo implements Parcelable {
  public static final int RTN_UNICAST = 1, RTN_UNREACHABLE = 7, RTN_THROW = 9;
  private final IpPrefix destination;
  private final InetAddress gateway;
  private final String link;

  RouteInfo(IpPrefix destination, InetAddress gateway, String link) { this.destination = destination; this.gateway = gateway; this.link = link; }

  public IpPrefix getDestination() { return destination; }
  public InetAddress getGateway() { return gateway; }
  public String getInterface() { return link; }
  public int getType() { return RTN_UNICAST; }
  public boolean hasGateway() { return gateway != null && !gateway.isAnyLocalAddress(); }
  public boolean isDefaultRoute() { return destination.getPrefixLength() == 0; }
  public boolean matches(InetAddress address) { return destination.contains(address); }
  @Override public boolean equals(Object o) {
    if (!(o instanceof RouteInfo)) return false;
    RouteInfo r = (RouteInfo) o;
    return destination.equals(r.destination) && Objects.equals(gateway, r.gateway) && Objects.equals(link, r.link);
  }
  @Override public int hashCode() { return Objects.hash(destination, gateway, link); }
  @Override public String toString() { return destination + " -> " + (gateway == null ? "0.0.0.0" : gateway.getHostAddress()) + " " + link + " mtu 0"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { to.writeParcelable(destination, flags); to.writeByteArray(gateway == null ? null : gateway.getAddress()); to.writeString(link); }
  public static final Creator<RouteInfo> CREATOR = new Creator<RouteInfo>() {
    @Override public RouteInfo createFromParcel(Parcel from) {
      IpPrefix to = from.readParcelable(IpPrefix.class.getClassLoader());
      byte[] by = from.createByteArray();
      try { return new RouteInfo(to, by == null ? null : InetAddress.getByAddress(by), from.readString()); }
      catch (UnknownHostException e) { return null; }
    }
    @Override public RouteInfo[] newArray(int n) { return new RouteInfo[n]; }
  };
}
