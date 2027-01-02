package android.net.wifi;

import android.os.Parcelable;

/** A network that a scan found. */
public final class ScanResult {
  public static final int WIFI_STANDARD_UNKNOWN = 0, WIFI_STANDARD_LEGACY = 1, WIFI_STANDARD_11N = 4, WIFI_STANDARD_11AC = 5, WIFI_STANDARD_11AX = 6, WIFI_STANDARD_11AD = 7, WIFI_STANDARD_11BE = 8;
  @Deprecated public String SSID;
  public String BSSID, capabilities;
  public int level, frequency, channelWidth, centerFreq0, centerFreq1;
  public long timestamp;
  public static final int CHANNEL_WIDTH_80MHZ = 2;
  private int standard = WIFI_STANDARD_UNKNOWN;
  private java.util.List<InformationElement> elements = java.util.List.of();
  public ScanResult() {}
  ScanResult(WifiInfo info) {
    SSID = WifiInfo.SSID;
    BSSID = info.getBSSID();
    capabilities = "[ESS]";
    level = info.getRssi();
    frequency = info.getFrequency();
    channelWidth = CHANNEL_WIDTH_80MHZ;
    centerFreq0 = frequency + 30; // Primary channel 36 in the 80 MHz block centered on 42.
    timestamp = android.os.SystemClock.elapsedRealtime() * 1000;
    standard = info.getWifiStandard();
    elements = info.getInformationElements();
  }
  public int getWifiStandard() { return standard; }
  public java.util.List<InformationElement> getInformationElements() { return elements; }
  public int[] getSecurityTypes() {
    return "[ESS]".equals(capabilities) ? new int[]{WifiInfo.SECURITY_TYPE_OPEN} : new int[0];
  }
  @Override public String toString() { return "SSID: " + SSID + ", BSSID: " + BSSID + ", capabilities: " + capabilities + ", level: " + level + ", frequency: " + frequency; }

  /** One entry of what an access point tells about itself. */
  public static class InformationElement implements Parcelable {
    private final int id, more;
    private final byte[] bytes;
    public InformationElement(InformationElement from) { this(from.id, from.more, from.bytes.clone()); }
    InformationElement(int id, int more, byte[] bytes) { this.id = id; this.more = more; this.bytes = bytes; }
    public int getId() { return id; }
    public int getIdExt() { return more; }
    public java.nio.ByteBuffer getBytes() { return java.nio.ByteBuffer.wrap(bytes).asReadOnlyBuffer(); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { out.writeInt(id); out.writeInt(more); out.writeByteArray(bytes); }
    public static final Parcelable.Creator<InformationElement> CREATOR = new Parcelable.Creator<InformationElement>() {
      @Override public InformationElement createFromParcel(android.os.Parcel in) { return new InformationElement(in.readInt(), in.readInt(), in.createByteArray()); }
      @Override public InformationElement[] newArray(int size) { return new InformationElement[size]; }
    };
  }
}
