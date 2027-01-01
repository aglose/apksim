package android.location;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.List;

/** The satellites a receiver sees. */
public final class GnssStatus implements Parcelable {
  public static final int CONSTELLATION_BEIDOU = 5, CONSTELLATION_GALILEO = 6, CONSTELLATION_GLONASS = 3,
      CONSTELLATION_GPS = 1, CONSTELLATION_IRNSS = 7, CONSTELLATION_QZSS = 4, CONSTELLATION_SBAS = 2,
      CONSTELLATION_UNKNOWN = 0;
  private static final class Seen {
    int constellation, id;
    float signal, elevation, azimuth, frequency, base;
    boolean ephemeris, almanac, used, hasFrequency, hasBase, hasCode, hasTime, hasDoubt;
    String code;
    long time;
    double doubt;
    private Object[] all() {
      return new Object[]{constellation, id, signal, elevation, azimuth, frequency, base, ephemeris, almanac, used, hasFrequency, hasBase, hasCode, hasTime, hasDoubt, code, time, doubt};
    }
    @Override public boolean equals(Object o) { return o instanceof Seen && java.util.Arrays.equals(all(), ((Seen) o).all()); }
    @Override public int hashCode() { return java.util.Arrays.hashCode(all()); }
  }
  private final List<Seen> seen;
  private GnssStatus(List<Seen> seen) { this.seen = seen; }

  public int getSatelliteCount() { return seen.size(); }
  public int getConstellationType(int i) { return seen.get(i).constellation; }
  public int getSvid(int i) { return seen.get(i).id; }
  public float getCn0DbHz(int i) { return seen.get(i).signal; }
  public float getElevationDegrees(int i) { return seen.get(i).elevation; }
  public float getAzimuthDegrees(int i) { return seen.get(i).azimuth; }
  public boolean hasEphemerisData(int i) { return seen.get(i).ephemeris; }
  public boolean hasAlmanacData(int i) { return seen.get(i).almanac; }
  public boolean usedInFix(int i) { return seen.get(i).used; }
  public boolean hasCarrierFrequencyHz(int i) { return seen.get(i).hasFrequency; }
  public float getCarrierFrequencyHz(int i) { return seen.get(i).frequency; }
  public boolean hasBasebandCn0DbHz(int i) { return seen.get(i).hasBase; }
  public float getBasebandCn0DbHz(int i) { return seen.get(i).base; }
  public boolean hasCodeType(int i) { return seen.get(i).hasCode; }
  public String getCodeType(int i) { return seen.get(i).code; }
  public boolean hasElapsedRealtimeNanos(int i) { return seen.get(i).hasTime; }
  public long getElapsedRealtimeNanos(int i) { return seen.get(i).time; }
  public boolean hasElapsedRealtimeUncertaintyNanos(int i) { return seen.get(i).hasDoubt; }
  public double getElapsedRealtimeUncertaintyNanos(int i) { return seen.get(i).doubt; }
  @Override public boolean equals(Object o) { return o instanceof GnssStatus && ((GnssStatus) o).seen.equals(seen); }
  @Override public int hashCode() { return seen.hashCode(); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(seen.size());
    for (Seen s : seen) out.writeArray(s.all());
  }
  public static final Parcelable.Creator<GnssStatus> CREATOR = new Parcelable.Creator<GnssStatus>() {
    @Override public GnssStatus createFromParcel(Parcel in) {
      Builder made = new Builder();
      for (int n = in.readInt(); n > 0; n--) {
        Object[] a = in.readArray(null);
        made.addSatellite((Integer) a[0], (Integer) a[1], (Float) a[2], (Float) a[3], (Float) a[4], (Boolean) a[7], (Boolean) a[8], (Boolean) a[9],
            (Boolean) a[10], (Float) a[5], (Boolean) a[11], (Float) a[6], (Boolean) a[12], (String) a[15], (Boolean) a[13], (Long) a[16], (Boolean) a[14], (Double) a[17]);
      }
      return made.build();
    }
    @Override public GnssStatus[] newArray(int size) { return new GnssStatus[size]; }
  };

  public abstract static class Callback {
    public void onStarted() {}
    public void onStopped() {}
    public void onFirstFix(int millis) {}
    public void onSatelliteStatusChanged(GnssStatus status) {}
  }

  public static final class Builder {
    private final List<Seen> seen = new ArrayList<>();
    public Builder addSatellite(int constellation, int id, float signal, float elevation, float azimuth, boolean ephemeris, boolean almanac, boolean used,
        boolean hasFrequency, float frequency, boolean hasBase, float base) {
      return addSatellite(constellation, id, signal, elevation, azimuth, ephemeris, almanac, used, hasFrequency, frequency, hasBase, base, false, null, false, 0, false, 0);
    }
    public Builder addSatellite(int constellation, int id, float signal, float elevation, float azimuth, boolean ephemeris, boolean almanac, boolean used,
        boolean hasFrequency, float frequency, boolean hasBase, float base, boolean hasCode, String code, boolean hasTime, long time, boolean hasDoubt, double doubt) {
      Seen s = new Seen();
      s.constellation = constellation;
      s.id = id;
      s.signal = signal;
      s.elevation = elevation;
      s.azimuth = azimuth;
      s.ephemeris = ephemeris;
      s.almanac = almanac;
      s.used = used;
      s.hasFrequency = hasFrequency;
      s.frequency = hasFrequency ? frequency : 0;
      s.hasBase = hasBase;
      s.base = hasBase ? base : 0;
      s.hasCode = hasCode;
      s.code = hasCode ? code : null;
      s.hasTime = hasTime;
      s.time = hasTime ? time : 0;
      s.hasDoubt = hasDoubt;
      s.doubt = hasDoubt ? doubt : 0;
      seen.add(s);
      return this;
    }
    public Builder clearSatellites() { seen.clear(); return this; }
    public GnssStatus build() { return new GnssStatus(new ArrayList<>(seen)); }
  }
}
