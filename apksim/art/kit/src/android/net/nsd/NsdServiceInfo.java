package android.net.nsd;

import android.net.Network;
import android.os.Parcel;
import android.os.Parcelable;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** A service on the local network. */
public final class NsdServiceInfo implements Parcelable {
  private String name, type, hostname;
  private final LinkedHashMap<String, byte[]> attributes = new LinkedHashMap<>();
  private final LinkedHashSet<String> subtypes = new LinkedHashSet<>();
  private final ArrayList<InetAddress> addresses = new ArrayList<>();
  private int port;
  private Network network;

  public NsdServiceInfo() {}
  NsdServiceInfo(NsdServiceInfo from) {
    name = from.name;
    type = from.type;
    hostname = from.hostname;
    attributes.putAll(from.attributes);
    subtypes.addAll(from.subtypes);
    addresses.addAll(from.addresses);
    port = from.port;
    network = from.network;
  }

  public String getServiceName() { return name; }
  public void setServiceName(String s) { name = s; }
  public String getServiceType() { return type; }
  public void setServiceType(String s) { type = s; }
  @Deprecated public InetAddress getHost() { return addresses.isEmpty() ? null : addresses.get(0); }
  @Deprecated public void setHost(InetAddress s) { setHostAddresses(s == null ? Collections.<InetAddress>emptyList() : Collections.singletonList(s)); }
  public List<InetAddress> getHostAddresses() { return new ArrayList<>(addresses); }
  public void setHostAddresses(List<InetAddress> all) { ArrayList<InetAddress> copy = new ArrayList<>(all); addresses.clear(); addresses.addAll(copy); }
  public String getHostname() { return hostname; }
  public int getPort() { return port; }
  public void setPort(int p) { port = p; }
  public Network getNetwork() { return network; }
  public void setNetwork(Network network) { this.network = network; }
  public Set<String> getSubtypes() { return Collections.unmodifiableSet(subtypes); }
  public void setSubtypes(Set<String> all) { ArrayList<String> copy = new ArrayList<>(all); subtypes.clear(); subtypes.addAll(copy); }

  public void setAttribute(String key, String value) { setAttribute(key, value == null ? null : value.getBytes(StandardCharsets.UTF_8)); }
  public void setAttribute(String key, byte[] value) {
    if (key == null || key.isEmpty()) throw new IllegalArgumentException("Key cannot be empty");
    for (int i = 0; i < key.length(); i++) if (key.charAt(i) < 0x20 || key.charAt(i) > 0x7e || key.charAt(i) == '=') throw new IllegalArgumentException("Key strings must be printable US-ASCII");
    if (key.length() + (value == null ? 0 : value.length) >= 255) throw new IllegalArgumentException("Key length + value length must be < 255 bytes");
    attributes.put(key, value);
  }
  public void removeAttribute(String key) { attributes.remove(key); }
  public Map<String, byte[]> getAttributes() { return Collections.unmodifiableMap(attributes); }

  @Override public String toString() {
    return "name: " + name + ", type: " + type + ", subtypes: " + String.join(", ", subtypes) + ", hostAddresses: " + addresses + ", hostname: " + hostname + ", port: " + port + ", network: " + network;
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(name);
    out.writeString(type);
    out.writeInt(port);
    out.writeInt(addresses.size());
    for (InetAddress a : addresses) out.writeByteArray(a.getAddress());
    out.writeInt(attributes.size());
    for (Map.Entry<String, byte[]> e : attributes.entrySet()) { out.writeString(e.getKey()); out.writeByteArray(e.getValue()); }
    out.writeStringList(new ArrayList<>(subtypes));
  }
  public static final Creator<NsdServiceInfo> CREATOR = new Creator<NsdServiceInfo>() {
    @Override public NsdServiceInfo createFromParcel(Parcel in) {
      NsdServiceInfo s = new NsdServiceInfo();
      s.name = in.readString();
      s.type = in.readString();
      s.port = in.readInt();
      for (int n = in.readInt(); n > 0; n--) try { s.addresses.add(InetAddress.getByAddress(in.createByteArray())); } catch (java.net.UnknownHostException e) { throw new IllegalStateException(e); }
      for (int n = in.readInt(); n > 0; n--) { String key = in.readString(); s.attributes.put(key, in.createByteArray()); }
      s.subtypes.addAll(in.createStringArrayList());
      return s;
    }
    @Override public NsdServiceInfo[] newArray(int size) { return new NsdServiceInfo[size]; }
  };
}
