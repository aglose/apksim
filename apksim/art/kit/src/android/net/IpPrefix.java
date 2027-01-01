package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Arrays;

/** A block of addresses, such as 10.0.0.0/8. */
public final class IpPrefix implements Parcelable {
  private final byte[] address;
  private final int length;

  public IpPrefix(InetAddress address, int prefixLength) { this(address.getAddress(), prefixLength); }
  private IpPrefix(byte[] address, int length) {
    if (length < 0 || length > address.length * 8) throw new IllegalArgumentException("IpPrefix with " + address.length + " bytes has invalid prefix length " + length);
    this.address = mask(address, length);
    this.length = length;
  }
  private static byte[] mask(byte[] address, int length) {
    byte[] masked = address.clone();
    for (int i = 0; i < masked.length; i++) {
      int bits = Math.max(0, Math.min(8, length - i * 8));
      masked[i] &= (byte) (0xff << 8 - bits);
    }
    return masked;
  }

  public InetAddress getAddress() {
    try { return InetAddress.getByAddress(address); } catch (UnknownHostException impossible) { throw new IllegalArgumentException(impossible); }
  }
  public byte[] getRawAddress() { return address.clone(); }
  public int getPrefixLength() { return length; }
  public boolean contains(InetAddress other) {
    byte[] bytes = other == null ? null : other.getAddress();
    return bytes != null && bytes.length == address.length && Arrays.equals(mask(bytes, length), address);
  }
  @Override public boolean equals(Object o) { return o instanceof IpPrefix && length == ((IpPrefix) o).length && Arrays.equals(address, ((IpPrefix) o).address); }
  @Override public int hashCode() { return Arrays.hashCode(address) + 11 * length; }
  @Override public String toString() { return getAddress().getHostAddress() + "/" + length; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { to.writeByteArray(address); to.writeInt(length); }
  public static final Creator<IpPrefix> CREATOR = new Creator<IpPrefix>() {
    @Override public IpPrefix createFromParcel(Parcel from) { return new IpPrefix(from.createByteArray(), from.readInt()); }
    @Override public IpPrefix[] newArray(int n) { return new IpPrefix[n]; }
  };
}
