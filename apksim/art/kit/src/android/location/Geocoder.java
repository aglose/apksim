package android.location;

import android.content.Context;
import java.io.IOException;
import java.util.List;
import java.util.Locale;

/** This device has no geocoding service: isPresent says so, and a request fails as it does on a phone without one. */
public final class Geocoder {
  public Geocoder(Context context) { this(context, Locale.getDefault()); }
  public Geocoder(Context context, Locale locale) { java.util.Objects.requireNonNull(locale); }
  public static boolean isPresent() { return false; }
  private static IOException none() { return new IOException("Service not Available"); }
  private static void check(double latitude, double longitude) {
    if (latitude < -90 || latitude > 90) throw new IllegalArgumentException("latitude == " + latitude);
    if (longitude < -180 || longitude > 180) throw new IllegalArgumentException("longitude == " + longitude);
  }
  public List<Address> getFromLocation(double latitude, double longitude, int maxResults) throws IOException { check(latitude, longitude); throw none(); }
  public void getFromLocation(double latitude, double longitude, int maxResults, GeocodeListener listener) { check(latitude, longitude); listener.onError(none().getMessage()); }
  public List<Address> getFromLocationName(String locationName, int maxResults) throws IOException { if (locationName == null) throw new IllegalArgumentException("locationName == null"); throw none(); }
  public void getFromLocationName(String locationName, int maxResults, GeocodeListener listener) { if (locationName == null) throw new IllegalArgumentException("locationName == null"); listener.onError(none().getMessage()); }
  public List<Address> getFromLocationName(String locationName, int maxResults, double lowerLeftLatitude, double lowerLeftLongitude, double upperRightLatitude, double upperRightLongitude) throws IOException { return getFromLocationName(locationName, maxResults); }
  public void getFromLocationName(String locationName, int maxResults, double lowerLeftLatitude, double lowerLeftLongitude, double upperRightLatitude, double upperRightLongitude, GeocodeListener listener) { getFromLocationName(locationName, maxResults, listener); }
  public interface GeocodeListener { void onGeocode(List<Address> addresses); default void onError(String errorMessage) {} }
}
