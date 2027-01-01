package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Set;
import java.util.TreeSet;

/** The networks an app wants to hear of. */
public class NetworkRequest implements Parcelable {
  final NetworkCapabilities wanted;
  NetworkRequest(NetworkCapabilities wanted) { this.wanted = wanted; }

  public static class Builder {
    private final NetworkCapabilities wanted;
    public Builder() {
      wanted = new NetworkCapabilities();
      wanted.capabilities |= 1L << 28; // NOT_VCN_MANAGED, which every ordinary network has
    }
    public Builder(NetworkRequest from) { wanted = new NetworkCapabilities(from.wanted); }
    public NetworkRequest build() { return new NetworkRequest(new NetworkCapabilities(wanted)); }

    private static long capability(int c) {
      if (c < 0 || c > NetworkCapabilities.NET_CAPABILITY_PRIORITIZE_UNIFIED_COMMUNICATIONS) throw new IllegalArgumentException("NetworkCapability " + c + " out of range");
      return 1L << c;
    }
    private static long transport(int t) {
      if (t < 0 || t > NetworkCapabilities.TRANSPORT_SATELLITE) throw new IllegalArgumentException("Invalid TransportType " + t);
      return 1L << t;
    }
    public Builder addCapability(int capability) { wanted.capabilities |= capability(capability); return this; }
    public Builder removeCapability(int capability) { wanted.capabilities &= ~capability(capability); return this; }
    public Builder clearCapabilities() { wanted.capabilities = 0; wanted.transports = 0; return this; }
    public Builder addTransportType(int type) { wanted.transports |= transport(type); return this; }
    public Builder removeTransportType(int type) { wanted.transports &= ~transport(type); return this; }
    public Builder setIncludeOtherUidNetworks(boolean include) { return this; } // the one network is the app's own
    public Builder setNetworkSpecifier(NetworkSpecifier specifier) { wanted.specifier = specifier; return this; }
    public Builder setSubscriptionIds(Set<Integer> ids) { wanted.subscriptions = new TreeSet<>(ids); return this; }
  }

  public boolean canBeSatisfiedBy(NetworkCapabilities network) { return network != null && wanted.satisfiedBy(network); }
  public boolean hasCapability(int capability) { return wanted.hasCapability(capability); }
  public boolean hasTransport(int type) { return wanted.hasTransport(type); }
  public int[] getCapabilities() { return wanted.getCapabilities(); }
  public int[] getTransportTypes() { return NetworkCapabilities.bits(wanted.transports); }
  public NetworkSpecifier getNetworkSpecifier() { return wanted.specifier; }
  public Set<Integer> getSubscriptionIds() { return wanted.subscriptions; }
  @Override public boolean equals(Object o) { return o instanceof NetworkRequest && ((NetworkRequest) o).wanted.equals(wanted); }
  @Override public int hashCode() { return wanted.hashCode(); }
  @Override public String toString() { return "NetworkRequest [ " + wanted + " ]"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { wanted.writeToParcel(to, flags); }
  public static final Creator<NetworkRequest> CREATOR = new Creator<NetworkRequest>() {
    @Override public NetworkRequest createFromParcel(Parcel from) { return new NetworkRequest(NetworkCapabilities.CREATOR.createFromParcel(from)); }
    @Override public NetworkRequest[] newArray(int n) { return new NetworkRequest[n]; }
  };
}
