package android.location;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.SystemClock;
import java.util.Objects;
import java.util.StringTokenizer;

/** A place on the earth, with how sure it is and when it was measured. */
public class Location implements Parcelable {
  public static final int FORMAT_DEGREES = 0, FORMAT_MINUTES = 1, FORMAT_SECONDS = 2;
  private static final int ALTITUDE = 1, SPEED = 2, BEARING = 4, ACCURACY = 8, MOCK = 16, VERTICAL = 32, SPEED_ACCURACY = 64, BEARING_ACCURACY = 128, UNCERTAINTY = 256, MSL = 512, MSL_ACCURACY = 1024;
  private String provider;
  private int has;
  private long time, elapsed;
  private double uncertainty, latitude, longitude, altitude, msl;
  private float accuracy, speed, bearing, vertical, speedAccuracy, bearingAccuracy, mslAccuracy;
  private Bundle extras;

  public Location(String provider) { this.provider = provider; }
  public Location(Location location) { set(location); }
  public void set(Location l) {
    has = l.has;
    provider = l.provider;
    time = l.time;
    elapsed = l.elapsed;
    uncertainty = l.uncertainty;
    latitude = l.latitude;
    longitude = l.longitude;
    altitude = l.altitude;
    msl = l.msl;
    accuracy = l.accuracy;
    speed = l.speed;
    bearing = l.bearing;
    vertical = l.vertical;
    speedAccuracy = l.speedAccuracy;
    bearingAccuracy = l.bearingAccuracy;
    mslAccuracy = l.mslAccuracy;
    extras = l.extras == null ? null : new Bundle(l.extras);
  }
  public void reset() { set(new Location((String) null)); }
  private boolean has(int what) { return (has & what) != 0; }

  // On the WGS84 ellipsoid, by Vincenty's inverse formula: metres, then the first and last bearing in radians.
  private static double[] between(double lat1, double lon1, double lat2, double lon2) {
    double a = 6378137, b = 6356752.3142, f = (a - b) / a, squares = (a * a - b * b) / (b * b), rad = Math.PI / 180;
    double l = (lon2 - lon1) * rad, u1 = Math.atan((1 - f) * Math.tan(lat1 * rad)), u2 = Math.atan((1 - f) * Math.tan(lat2 * rad));
    double cosU1 = Math.cos(u1), cosU2 = Math.cos(u2), sinU1 = Math.sin(u1), sinU2 = Math.sin(u2);
    double lambda = l, sigma = 0, delta = 0, scale = 0, cosLambda = 0, sinLambda = 0;
    for (int i = 0; i < 20; i++) {
      double before = lambda;
      cosLambda = Math.cos(lambda);
      sinLambda = Math.sin(lambda);
      double t1 = cosU2 * sinLambda, t2 = cosU1 * sinU2 - sinU1 * cosU2 * cosLambda, sinSigma = Math.sqrt(t1 * t1 + t2 * t2);
      double cosSigma = sinU1 * sinU2 + cosU1 * cosU2 * cosLambda;
      sigma = Math.atan2(sinSigma, cosSigma);
      double sinAlpha = sinSigma == 0 ? 0 : cosU1 * cosU2 * sinLambda / sinSigma, cosSq = 1 - sinAlpha * sinAlpha;
      double mid = cosSq == 0 ? 0 : cosSigma - 2 * sinU1 * sinU2 / cosSq, u = cosSq * squares;
      scale = 1 + u / 16384 * (4096 + u * (-768 + u * (320 - 175 * u)));
      double bb = u / 1024 * (256 + u * (-128 + u * (74 - 47 * u))), c = f / 16 * cosSq * (4 + f * (4 - 3 * cosSq)), midSq = mid * mid;
      delta = bb * sinSigma * (mid + bb / 4 * (cosSigma * (-1 + 2 * midSq) - bb / 6 * mid * (-3 + 4 * sinSigma * sinSigma) * (-3 + 4 * midSq)));
      lambda = l + (1 - c) * f * sinAlpha * (sigma + c * sinSigma * (mid + c * cosSigma * (-1 + 2 * mid * mid)));
      if (Math.abs((lambda - before) / lambda) < 1e-12) break;
    }
    return new double[]{b * scale * (sigma - delta), Math.atan2(cosU2 * sinLambda, cosU1 * sinU2 - sinU1 * cosU2 * cosLambda), Math.atan2(cosU1 * sinLambda, -sinU1 * cosU2 + cosU1 * sinU2 * cosLambda)};
  }
  public static void distanceBetween(double startLatitude, double startLongitude, double endLatitude, double endLongitude, float[] results) {
    if (results == null || results.length < 1) throw new IllegalArgumentException("results is null or has length < 1");
    double[] r = between(startLatitude, startLongitude, endLatitude, endLongitude);
    results[0] = (float) r[0];
    if (results.length > 1) results[1] = (float) (r[1] * (180 / Math.PI));
    if (results.length > 2) results[2] = (float) (r[2] * (180 / Math.PI));
  }
  public float distanceTo(Location dest) { return (float) between(latitude, longitude, dest.latitude, dest.longitude)[0]; }
  public float bearingTo(Location dest) { return (float) (between(latitude, longitude, dest.latitude, dest.longitude)[1] * (180 / Math.PI)); }

  public static String convert(double coordinate, int outputType) {
    if (coordinate < -180 || coordinate > 180 || Double.isNaN(coordinate)) throw new IllegalArgumentException("coordinate=" + coordinate);
    if (outputType < 0 || outputType > 2) throw new IllegalArgumentException("outputType=" + outputType);
    StringBuilder out = new StringBuilder();
    if (coordinate < 0) { out.append('-'); coordinate = -coordinate; }
    for (int i = 0; i < outputType; i++) {
      int whole = (int) Math.floor(coordinate);
      out.append(whole).append(':');
      coordinate = (coordinate - whole) * 60;
    }
    return out.append(new java.text.DecimalFormat("###.#####").format(coordinate)).toString();
  }
  public static double convert(String coordinate) {
    if (coordinate == null) throw new NullPointerException("coordinate");
    boolean negative = coordinate.startsWith("-");
    StringTokenizer parts = new StringTokenizer(negative ? coordinate.substring(1) : coordinate, ":");
    if (parts.countTokens() < 1 || parts.countTokens() > 3) throw new IllegalArgumentException("coordinate=" + coordinate);
    try {
      String first = parts.nextToken();
      double degrees = parts.hasMoreTokens() ? Integer.parseInt(first) : Double.parseDouble(first), minutes = 0, seconds = 0;
      if (parts.hasMoreTokens()) { String m = parts.nextToken(); minutes = parts.hasMoreTokens() ? Integer.parseInt(m) : Double.parseDouble(m); }
      if (parts.hasMoreTokens()) seconds = Double.parseDouble(parts.nextToken());
      if (degrees < 0 || degrees > 180 || minutes < 0 || minutes >= 60 || seconds < 0 || seconds >= 60) throw new IllegalArgumentException("coordinate=" + coordinate);
      double value = (degrees * 3600.0 + minutes * 60 + seconds) / 3600.0;
      return negative ? -value : value;
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException("coordinate=" + coordinate);
    }
  }

  public String getProvider() { return provider; }
  public void setProvider(String provider) { this.provider = provider; }
  public long getTime() { return time; }
  public void setTime(long timeMs) { time = timeMs; }
  public long getElapsedRealtimeNanos() { return elapsed; }
  public long getElapsedRealtimeMillis() { return elapsed / 1_000_000; }
  public long getElapsedRealtimeAgeMillis() { return getElapsedRealtimeAgeMillis(SystemClock.elapsedRealtime()); }
  public long getElapsedRealtimeAgeMillis(long referenceRealtimeMs) { return referenceRealtimeMs - getElapsedRealtimeMillis(); }
  public void setElapsedRealtimeNanos(long elapsedRealtimeNs) { elapsed = elapsedRealtimeNs; }
  public double getElapsedRealtimeUncertaintyNanos() { return uncertainty; }
  public void setElapsedRealtimeUncertaintyNanos(double elapsedRealtimeUncertaintyNs) { uncertainty = elapsedRealtimeUncertaintyNs; has |= UNCERTAINTY; }
  public boolean hasElapsedRealtimeUncertaintyNanos() { return has(UNCERTAINTY); }
  public void removeElapsedRealtimeUncertaintyNanos() { has &= ~UNCERTAINTY; }
  public double getLatitude() { return latitude; }
  public void setLatitude(double latitudeDegrees) { latitude = latitudeDegrees; }
  public double getLongitude() { return longitude; }
  public void setLongitude(double longitudeDegrees) { longitude = longitudeDegrees; }
  public boolean hasAccuracy() { return has(ACCURACY); }
  public float getAccuracy() { return accuracy; }
  public void setAccuracy(float horizontalAccuracyMeters) { accuracy = horizontalAccuracyMeters; has |= ACCURACY; }
  public void removeAccuracy() { has &= ~ACCURACY; }
  public boolean hasAltitude() { return has(ALTITUDE); }
  public double getAltitude() { return altitude; }
  public void setAltitude(double altitudeMeters) { altitude = altitudeMeters; has |= ALTITUDE; }
  public void removeAltitude() { has &= ~ALTITUDE; }
  public boolean hasVerticalAccuracy() { return has(VERTICAL); }
  public float getVerticalAccuracyMeters() { return vertical; }
  public void setVerticalAccuracyMeters(float altitudeAccuracyMeters) { vertical = altitudeAccuracyMeters; has |= VERTICAL; }
  public void removeVerticalAccuracy() { has &= ~VERTICAL; }
  public boolean hasSpeed() { return has(SPEED); }
  public float getSpeed() { return speed; }
  public void setSpeed(float speedMetersPerSecond) { speed = speedMetersPerSecond; has |= SPEED; }
  public void removeSpeed() { has &= ~SPEED; }
  public boolean hasSpeedAccuracy() { return has(SPEED_ACCURACY); }
  public float getSpeedAccuracyMetersPerSecond() { return speedAccuracy; }
  public void setSpeedAccuracyMetersPerSecond(float speedAccuracyMeterPerSecond) { speedAccuracy = speedAccuracyMeterPerSecond; has |= SPEED_ACCURACY; }
  public void removeSpeedAccuracy() { has &= ~SPEED_ACCURACY; }
  public boolean hasBearing() { return has(BEARING); }
  public float getBearing() { return bearing; }
  public void setBearing(float bearingDegrees) {
    if (!Float.isFinite(bearingDegrees)) throw new IllegalArgumentException("bearing " + bearingDegrees);
    float turn = bearingDegrees % 360 + 0f;
    bearing = turn < 0 ? turn + 360 : turn;
    has |= BEARING;
  }
  public void removeBearing() { has &= ~BEARING; }
  public boolean hasBearingAccuracy() { return has(BEARING_ACCURACY); }
  public float getBearingAccuracyDegrees() { return bearingAccuracy; }
  public void setBearingAccuracyDegrees(float bearingAccuracyDegrees) { bearingAccuracy = bearingAccuracyDegrees; has |= BEARING_ACCURACY; }
  public void removeBearingAccuracy() { has &= ~BEARING_ACCURACY; }
  public boolean hasMslAltitude() { return has(MSL); }
  public double getMslAltitudeMeters() { if (!has(MSL)) throw new IllegalStateException("The Mean Sea Level altitude of this location is not set."); return msl; }
  public void setMslAltitudeMeters(double mslAltitudeMeters) { msl = mslAltitudeMeters; has |= MSL; }
  public void removeMslAltitude() { has &= ~MSL; }
  public boolean hasMslAltitudeAccuracy() { return has(MSL_ACCURACY); }
  public float getMslAltitudeAccuracyMeters() { if (!has(MSL_ACCURACY)) throw new IllegalStateException("The Mean Sea Level altitude accuracy of this location is not set."); return mslAccuracy; }
  public void setMslAltitudeAccuracyMeters(float mslAltitudeAccuracyMeters) { mslAccuracy = mslAltitudeAccuracyMeters; has |= MSL_ACCURACY; }
  public void removeMslAltitudeAccuracy() { has &= ~MSL_ACCURACY; }
  public boolean isComplete() { return provider != null && hasAccuracy() && time != 0 && elapsed != 0; }
  public boolean isFromMockProvider() { return isMock(); }
  public boolean isMock() { return has(MOCK); }
  public void setMock(boolean mock) { if (mock) has |= MOCK; else has &= ~MOCK; }
  public Bundle getExtras() { return extras; }
  public void setExtras(Bundle extras) { this.extras = extras == null ? null : new Bundle(extras); }

  @Override public boolean equals(Object o) {
    return o == this || o instanceof Location l && has == l.has && time == l.time && elapsed == l.elapsed && (!has(UNCERTAINTY) || uncertainty == l.uncertainty) && Double.compare(latitude, l.latitude) == 0 && Double.compare(longitude, l.longitude) == 0
        && (!has(ALTITUDE) || altitude == l.altitude) && (!has(SPEED) || speed == l.speed) && (!has(BEARING) || bearing == l.bearing) && (!has(ACCURACY) || accuracy == l.accuracy) && (!has(VERTICAL) || vertical == l.vertical)
        && (!has(SPEED_ACCURACY) || speedAccuracy == l.speedAccuracy) && (!has(BEARING_ACCURACY) || bearingAccuracy == l.bearingAccuracy) && (!has(MSL) || msl == l.msl) && Objects.equals(provider, l.provider);
  }
  @Override public int hashCode() { return Objects.hash(provider, elapsed, latitude, longitude); }
  @Override public String toString() {
    StringBuilder s = new StringBuilder("Location[").append(provider).append(' ').append(String.format(java.util.Locale.ROOT, "%.6f,%.6f", latitude, longitude));
    if (has(ACCURACY)) s.append(" hAcc=").append(accuracy);
    s.append(" et=").append(elapsed == 0 ? "?!?" : elapsed / 1_000_000 + "ms");
    if (has(ALTITUDE)) s.append(" alt=").append(altitude);
    if (has(SPEED)) s.append(" vel=").append(speed);
    if (has(BEARING)) s.append(" bear=").append(bearing);
    if (isMock()) s.append(" mock");
    if (extras != null) s.append(" {").append(extras).append('}');
    return s.append(']').toString();
  }

  public static final Parcelable.Creator<Location> CREATOR = new Parcelable.Creator<>() {
    @Override public Location createFromParcel(Parcel in) {
      Location l = new Location(in.readString());
      l.has = in.readInt();
      l.time = in.readLong();
      l.elapsed = in.readLong();
      l.uncertainty = in.readDouble();
      l.latitude = in.readDouble();
      l.longitude = in.readDouble();
      l.altitude = in.readDouble();
      l.msl = in.readDouble();
      l.speed = in.readFloat();
      l.bearing = in.readFloat();
      l.accuracy = in.readFloat();
      l.vertical = in.readFloat();
      l.speedAccuracy = in.readFloat();
      l.bearingAccuracy = in.readFloat();
      l.mslAccuracy = in.readFloat();
      l.extras = in.readBundle(Location.class.getClassLoader());
      return l;
    }
    @Override public Location[] newArray(int size) { return new Location[size]; }
  };
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(provider);
    out.writeInt(has);
    out.writeLong(time);
    out.writeLong(elapsed);
    out.writeDouble(uncertainty);
    out.writeDouble(latitude);
    out.writeDouble(longitude);
    out.writeDouble(altitude);
    out.writeDouble(msl);
    out.writeFloat(speed);
    out.writeFloat(bearing);
    out.writeFloat(accuracy);
    out.writeFloat(vertical);
    out.writeFloat(speedAccuracy);
    out.writeFloat(bearingAccuracy);
    out.writeFloat(mslAccuracy);
    out.writeBundle(extras);
  }
}
