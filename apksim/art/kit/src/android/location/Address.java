package android.location;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** A place in words. */
public class Address implements Parcelable {
  private final Locale locale;
  private final List<String> lines = new ArrayList<>();
  private final String[] parts = new String[12];
  private Double latitude, longitude;
  private Bundle extras;

  public Address(Locale locale) { this.locale = locale; }
  public Locale getLocale() { return locale; }
  public int getMaxAddressLineIndex() { return lines.size() - 1; }
  public String getAddressLine(int index) { if (index < 0) throw new IllegalArgumentException("index = " + index + " < 0"); return index < lines.size() ? lines.get(index) : null; }
  public void setAddressLine(int index, String line) {
    if (index < 0) throw new IllegalArgumentException("index = " + index + " < 0");
    if (line == null && index >= lines.size()) return;
    while (lines.size() <= index) lines.add(null);
    lines.set(index, line);
    while (!lines.isEmpty() && lines.get(lines.size() - 1) == null) lines.remove(lines.size() - 1);
  }
  public String getFeatureName() { return parts[0]; }
  public void setFeatureName(String featureName) { parts[0] = featureName; }
  public String getAdminArea() { return parts[1]; }
  public void setAdminArea(String adminArea) { parts[1] = adminArea; }
  public String getSubAdminArea() { return parts[2]; }
  public void setSubAdminArea(String subAdminArea) { parts[2] = subAdminArea; }
  public String getLocality() { return parts[3]; }
  public void setLocality(String locality) { parts[3] = locality; }
  public String getSubLocality() { return parts[4]; }
  public void setSubLocality(String sublocality) { parts[4] = sublocality; }
  public String getThoroughfare() { return parts[5]; }
  public void setThoroughfare(String thoroughfare) { parts[5] = thoroughfare; }
  public String getSubThoroughfare() { return parts[6]; }
  public void setSubThoroughfare(String subthoroughfare) { parts[6] = subthoroughfare; }
  public String getPremises() { return parts[7]; }
  public void setPremises(String premises) { parts[7] = premises; }
  public String getPostalCode() { return parts[8]; }
  public void setPostalCode(String postalCode) { parts[8] = postalCode; }
  public String getCountryCode() { return parts[9]; }
  public void setCountryCode(String countryCode) { parts[9] = countryCode; }
  public String getCountryName() { return parts[10]; }
  public void setCountryName(String countryName) { parts[10] = countryName; }
  public String getPhone() { return parts[11]; }
  public void setPhone(String phone) { parts[11] = phone; }
  private String url;
  public String getUrl() { return url; }
  public void setUrl(String Url) { url = Url; }
  public Bundle getExtras() { return extras; }
  public void setExtras(Bundle extras) { this.extras = extras == null ? null : new Bundle(extras); }
  public boolean hasLatitude() { return latitude != null; }
  public double getLatitude() { if (latitude == null) throw new IllegalStateException(); return latitude; }
  public void setLatitude(double latitude) { this.latitude = latitude; }
  public void clearLatitude() { latitude = null; }
  public boolean hasLongitude() { return longitude != null; }
  public double getLongitude() { if (longitude == null) throw new IllegalStateException(); return longitude; }
  public void setLongitude(double longitude) { this.longitude = longitude; }
  public void clearLongitude() { longitude = null; }

  @Override public String toString() {
    StringBuilder out = new StringBuilder("Address[addressLines=[");
    for (int i = 0; i < lines.size(); i++) out.append(i > 0 ? "," : "").append(i).append(':').append(lines.get(i) == null ? "null" : "\"" + lines.get(i) + "\"");
    return out.append(']').append(",feature=").append(parts[0]).append(",admin=").append(parts[1]).append(",sub-admin=").append(parts[2]).append(",locality=").append(parts[3]).append(",thoroughfare=").append(parts[5])
        .append(",postalCode=").append(parts[8]).append(",countryCode=").append(parts[9]).append(",countryName=").append(parts[10]).append(",hasLatitude=").append(hasLatitude()).append(",latitude=").append(latitude == null ? 0.0 : latitude)
        .append(",hasLongitude=").append(hasLongitude()).append(",longitude=").append(longitude == null ? 0.0 : longitude).append(",phone=").append(parts[11]).append(",url=").append(url).append(",extras=").append(extras).append(']').toString();
  }

  public static final Parcelable.Creator<Address> CREATOR = new Parcelable.Creator<>() {
    @Override public Address createFromParcel(Parcel in) {
      Address a = new Address(Locale.forLanguageTag(in.readString()));
      in.readStringList(a.lines);
      for (int i = 0; i < a.parts.length; i++) a.parts[i] = in.readString();
      a.url = in.readString();
      if (in.readInt() != 0) a.latitude = in.readDouble();
      if (in.readInt() != 0) a.longitude = in.readDouble();
      a.extras = in.readBundle(Address.class.getClassLoader());
      return a;
    }
    @Override public Address[] newArray(int size) { return new Address[size]; }
  };
  @Override public int describeContents() { return extras != null ? extras.describeContents() : 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(locale.toLanguageTag());
    out.writeStringList(lines);
    for (String p : parts) out.writeString(p);
    out.writeString(url);
    out.writeInt(latitude == null ? 0 : 1);
    if (latitude != null) out.writeDouble(latitude);
    out.writeInt(longitude == null ? 0 : 1);
    if (longitude != null) out.writeDouble(longitude);
    out.writeBundle(extras);
  }
}
