package android.net;

import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** An HTTP proxy's settings. */
public class ProxyInfo implements android.os.Parcelable {
  private final String host, exclusions;
  private final int port;
  private final Uri pac;

  private ProxyInfo(String host, int port, String exclusions, Uri pac) {
    this.host = host;
    this.port = port;
    this.exclusions = exclusions == null ? "" : exclusions;
    this.pac = pac;
  }

  public ProxyInfo(ProxyInfo source) { this(source.host, source.port, source.exclusions, source.pac); }
  public static ProxyInfo buildDirectProxy(String host, int port) { return new ProxyInfo(host, port, null, Uri.EMPTY); }
  public static ProxyInfo buildDirectProxy(String host, int port, List<String> exclList) {
    return new ProxyInfo(host, port, exclList == null ? null : String.join(",", exclList).toLowerCase(Locale.ROOT), Uri.EMPTY);
  }
  public static ProxyInfo buildPacProxy(Uri pacUri) { return buildPacProxy(pacUri, -1); }
  public static ProxyInfo buildPacProxy(Uri pacUrl, int port) {
    if (pacUrl == null) throw new NullPointerException("Null PAC file URL");
    return new ProxyInfo("localhost", port, null, pacUrl);
  }

  public Uri getPacFileUrl() { return pac; }
  public String getHost() { return host; }
  public int getPort() { return port; }
  public String[] getExclusionList() { return exclusions.isEmpty() ? new String[0] : exclusions.split(","); }
  public boolean isValid() { return !Uri.EMPTY.equals(pac) || host != null && !host.isEmpty() && port > 0 && port <= 65535; }

  @Override public String toString() {
    return !Uri.EMPTY.equals(pac) ? "PAC Script: " + pac + " [" + host + "] " + port : host == null ? "[ProxyProperties.mHost == null]"
        : "[" + host + "] " + port + (exclusions.isEmpty() ? "" : " xl=" + exclusions);
  }
  @Override public boolean equals(Object o) {
    return o instanceof ProxyInfo && java.util.Objects.equals(((ProxyInfo) o).host, host) && ((ProxyInfo) o).port == port
        && ((ProxyInfo) o).exclusions.equals(exclusions) && ((ProxyInfo) o).pac.equals(pac);
  }
  @Override public int hashCode() { return Arrays.hashCode(new Object[]{host, exclusions, port}); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel dest, int flags) {
    dest.writeString(host);
    dest.writeInt(port);
    dest.writeString(exclusions);
    dest.writeString(pac.toString());
  }
  public static final Creator<ProxyInfo> CREATOR = new Creator<ProxyInfo>() {
    @Override public ProxyInfo createFromParcel(android.os.Parcel in) { return new ProxyInfo(in.readString(), in.readInt(), in.readString(), Uri.parse(in.readString())); }
    @Override public ProxyInfo[] newArray(int size) { return new ProxyInfo[size]; }
  };
}
