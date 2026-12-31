package android.speech.tts;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;

public class Voice implements Parcelable {
  public static final int QUALITY_VERY_HIGH = 500, QUALITY_HIGH = 400, QUALITY_NORMAL = 300, QUALITY_LOW = 200, QUALITY_VERY_LOW = 100;
  public static final int LATENCY_VERY_LOW = 100, LATENCY_LOW = 200, LATENCY_NORMAL = 300, LATENCY_HIGH = 400, LATENCY_VERY_HIGH = 500;
  private final String name;
  private final Locale locale;
  private final int quality, latency;
  private final boolean network;
  private final Set<String> features;

  public Voice(String name, Locale locale, int quality, int latency, boolean requiresNetworkConnection, Set<String> features) {
    this.name = name;
    this.locale = locale;
    this.quality = quality;
    this.latency = latency;
    network = requiresNetworkConnection;
    this.features = features;
  }

  public static final Parcelable.Creator<Voice> CREATOR = new Parcelable.Creator<Voice>() {
    @Override public Voice createFromParcel(Parcel in) {
      return new Voice(in.readString(), Locale.forLanguageTag(in.readString()), in.readInt(), in.readInt(), in.readInt() == 1, new HashSet<>(in.createStringArrayList()));
    }
    @Override public Voice[] newArray(int size) { return new Voice[size]; }
  };

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) {
    dest.writeString(name);
    dest.writeString(locale.toLanguageTag());
    dest.writeInt(quality);
    dest.writeInt(latency);
    dest.writeInt(network ? 1 : 0);
    dest.writeStringList(new ArrayList<>(features));
  }

  public Locale getLocale() { return locale; }
  public int getQuality() { return quality; }
  public int getLatency() { return latency; }
  public boolean isNetworkConnectionRequired() { return network; }
  public String getName() { return name; }
  public Set<String> getFeatures() { return features; }
  @Override public String toString() {
    return "Voice[Name: " + name + ", locale: " + locale + ", quality: " + quality + ", latency: " + latency + ", requiresNetwork: " + network + ", features: " + features + "]";
  }
  @Override public int hashCode() { return Objects.hash(name, locale, quality, latency, network, features); }
  @Override public boolean equals(Object o) {
    return o instanceof Voice && ((Voice) o).name.equals(name) && Objects.equals(((Voice) o).locale, locale) && ((Voice) o).quality == quality
        && ((Voice) o).latency == latency && ((Voice) o).network == network && Objects.equals(((Voice) o).features, features);
  }
}
