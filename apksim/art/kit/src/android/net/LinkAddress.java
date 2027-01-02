package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.net.InetAddress;
import java.net.UnknownHostException;

/** An address of a network link. */
public class LinkAddress implements Parcelable {
  private final InetAddress address;
  private final int length, flags, scope;

  LinkAddress(InetAddress address, int length, int flags, int scope) { this.address = address; this.length = length; this.flags = flags; this.scope = scope; }

  public InetAddress getAddress() { return address; }
  public int getPrefixLength() { return length; }
  public int getFlags() { return flags; }
  public int getScope() { return scope; }
  @Override public boolean equals(Object o) {
    if (!(o instanceof LinkAddress)) return false;
    LinkAddress a = (LinkAddress) o;
    return address.equals(a.address) && length == a.length && flags == a.flags && scope == a.scope;
  }
  @Override public int hashCode() { return address.hashCode() + 11 * length + 19 * flags + 43 * scope; }
  @Override public String toString() { return address.getHostAddress() + "/" + length; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int ignored) { to.writeByteArray(address.getAddress()); to.writeInt(length); to.writeInt(flags); to.writeInt(scope); }
  public static final Creator<LinkAddress> CREATOR = new Creator<LinkAddress>() {
    @Override public LinkAddress createFromParcel(Parcel from) {
      try { return new LinkAddress(InetAddress.getByAddress(from.createByteArray()), from.readInt(), from.readInt(), from.readInt()); }
      catch (UnknownHostException e) { return null; }
    }
    @Override public LinkAddress[] newArray(int n) { return new LinkAddress[n]; }
  };
}
