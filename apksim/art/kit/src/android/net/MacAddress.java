package android.net;

import java.net.Inet6Address;
import java.net.InetAddress;
import java.util.Arrays;

/** The six bytes that name a network interface. */
public final class MacAddress implements android.os.Parcelable {
  public static final int TYPE_UNICAST = 1, TYPE_MULTICAST = 2, TYPE_BROADCAST = 3;
  public static final MacAddress BROADCAST_ADDRESS = new MacAddress(0xffffffffffffL);
  private final long value;

  private MacAddress(long value) { this.value = value; }

  public static MacAddress fromBytes(byte[] addr) {
    if (addr == null) throw new NullPointerException("byte array should not be null");
    if (addr.length != 6) throw new IllegalArgumentException(Arrays.toString(addr) + " was not a valid MAC address");
    long v = 0;
    for (byte b : addr) v = v << 8 | b & 255;
    return new MacAddress(v);
  }

  public static MacAddress fromString(String addr) {
    if (addr == null) throw new NullPointerException("string should not be null");
    String[] parts = addr.split(":", -1);
    long v = 0;
    try {
      if (parts.length != 6) throw new NumberFormatException();
      for (String p : parts) {
        int x = Integer.parseInt(p, 16);
        if (x < 0 || x > 255 || p.length() > 2) throw new NumberFormatException();
        v = v << 8 | x;
      }
    } catch (NumberFormatException e) { throw new IllegalArgumentException(addr + " was not a valid MAC address"); }
    return new MacAddress(v);
  }

  private int at(int i) { return (int) (value >> 8 * (5 - i)) & 255; }

  public int getAddressType() { return value == BROADCAST_ADDRESS.value ? TYPE_BROADCAST : (at(0) & 1) != 0 ? TYPE_MULTICAST : TYPE_UNICAST; }
  public boolean isLocallyAssigned() { return (at(0) & 2) != 0; }
  public byte[] toByteArray() {
    byte[] out = new byte[6];
    for (int i = 0; i < 6; i++) out[i] = (byte) at(i);
    return out;
  }
  public String toOuiString() { return String.format("%02x:%02x:%02x", at(0), at(1), at(2)); }
  public boolean matches(MacAddress base, MacAddress mask) { return (value & mask.value) == (base.value & mask.value); }
  public Inet6Address getLinkLocalIpv6FromEui48Mac() {
    byte[] ip = {(byte) 0xfe, (byte) 0x80, 0, 0, 0, 0, 0, 0, (byte) (at(0) ^ 2), (byte) at(1), (byte) at(2), (byte) 0xff, (byte) 0xfe, (byte) at(3), (byte) at(4), (byte) at(5)};
    try { return (Inet6Address) InetAddress.getByAddress(ip); } catch (java.net.UnknownHostException e) { return null; }
  }

  @Override public String toString() { return String.format("%02x:%02x:%02x:%02x:%02x:%02x", at(0), at(1), at(2), at(3), at(4), at(5)); }
  @Override public int hashCode() { return (int) (value ^ value >> 32); }
  @Override public boolean equals(Object o) { return o instanceof MacAddress && ((MacAddress) o).value == value; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel dest, int flags) { dest.writeLong(value); }
  public static final Creator<MacAddress> CREATOR = new Creator<MacAddress>() {
    @Override public MacAddress createFromParcel(android.os.Parcel in) { return new MacAddress(in.readLong()); }
    @Override public MacAddress[] newArray(int size) { return new MacAddress[size]; }
  };
}
