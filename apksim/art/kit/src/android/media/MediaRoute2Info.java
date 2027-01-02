package android.media;

import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;

/** A place that media can play. */
public final class MediaRoute2Info implements Parcelable {
  public static final int CONNECTION_STATE_CONNECTED = 2, CONNECTION_STATE_CONNECTING = 1,
      CONNECTION_STATE_DISCONNECTED = 0, PLAYBACK_VOLUME_FIXED = 0, PLAYBACK_VOLUME_VARIABLE = 1,
      SUITABILITY_STATUS_NOT_SUITABLE_FOR_TRANSFER = 2, SUITABILITY_STATUS_SUITABLE_FOR_DEFAULT_TRANSFER = 0,
      SUITABILITY_STATUS_SUITABLE_FOR_MANUAL_TRANSFER = 1, TYPE_AUX_LINE = 19, TYPE_BLE_HEADSET = 26,
      TYPE_BLUETOOTH_A2DP = 8, TYPE_BUILTIN_SPEAKER = 2, TYPE_DOCK = 13, TYPE_GROUP = 2000, TYPE_HDMI = 9,
      TYPE_HDMI_ARC = 10, TYPE_HDMI_EARC = 29, TYPE_HEARING_AID = 23, TYPE_LINE_ANALOG = 5, TYPE_LINE_DIGITAL = 6,
      TYPE_MULTICHANNEL_SPEAKER_GROUP = 32, TYPE_REMOTE_AUDIO_VIDEO_RECEIVER = 1003, TYPE_REMOTE_CAR = 1008,
      TYPE_REMOTE_COMPUTER = 1006, TYPE_REMOTE_GAME_CONSOLE = 1007, TYPE_REMOTE_SMARTPHONE = 1010,
      TYPE_REMOTE_SMARTWATCH = 1009, TYPE_REMOTE_SPEAKER = 1002, TYPE_REMOTE_TABLET = 1004,
      TYPE_REMOTE_TABLET_DOCKED = 1005, TYPE_REMOTE_TV = 1001, TYPE_UNKNOWN = 0, TYPE_USB_ACCESSORY = 12,
      TYPE_USB_DEVICE = 11, TYPE_USB_HEADSET = 22, TYPE_WIRED_HEADPHONES = 4, TYPE_WIRED_HEADSET = 3;
  public static final String FEATURE_LIVE_AUDIO = "android.media.route.feature.LIVE_AUDIO",
      FEATURE_LIVE_VIDEO = "android.media.route.feature.LIVE_VIDEO",
      FEATURE_REMOTE_AUDIO_PLAYBACK = "android.media.route.feature.REMOTE_AUDIO_PLAYBACK",
      FEATURE_REMOTE_PLAYBACK = "android.media.route.feature.REMOTE_PLAYBACK",
      FEATURE_REMOTE_VIDEO_PLAYBACK = "android.media.route.feature.REMOTE_VIDEO_PLAYBACK";
  private final String id, provider, client;
  private final CharSequence name, description;
  private final List<String> features;
  private final int type, connection, handling, volumeMax, volume, suitability;
  private final boolean system;
  private final Uri icon;
  private final Set<String> twins;
  private final Bundle extras;
  private final ArrayList<Set<String>> required;

  private MediaRoute2Info(Builder b) {
    id = b.id; name = b.name; features = b.features; type = b.type; icon = b.icon; description = b.description;
    connection = b.connection; client = b.client; handling = b.handling; volumeMax = b.volumeMax; volume = b.volume;
    twins = b.twins; extras = b.extras; provider = b.provider; system = b.system; suitability = b.suitability; required = b.required;
  }
  /** With a provider's name before it once the system knows the route. */
  public String getId() { return provider == null ? id : provider + ":" + id; }
  public CharSequence getName() { return name; }
  public List<String> getFeatures() { return features; }
  public int getType() { return type; }
  public Uri getIconUri() { return icon; }
  public CharSequence getDescription() { return description; }
  public int getConnectionState() { return connection; }
  public String getClientPackageName() { return client; }
  public String getProviderPackageName() { return provider == null ? null : provider.substring(0, provider.indexOf('/')); }
  public int getVolumeHandling() { return handling; }
  public int getVolumeMax() { return volumeMax; }
  public int getVolume() { return volume; }
  public Set<String> getDeduplicationIds() { return twins; }
  public Bundle getExtras() { return extras == null ? null : new Bundle(extras); }
  public boolean isSystemRoute() { return system; }
  public int getSuitabilityStatus() { return suitability; }
  public List<Set<String>> getRequiredPermissions() { return required; }
  @Override public boolean equals(Object o) {
    if (!(o instanceof MediaRoute2Info)) return false;
    MediaRoute2Info r = (MediaRoute2Info) o;
    return getId().equals(r.getId()) && Objects.equals(name, r.name) && features.equals(r.features) && type == r.type && Objects.equals(icon, r.icon)
        && Objects.equals(description, r.description) && connection == r.connection && Objects.equals(client, r.client) && handling == r.handling
        && volumeMax == r.volumeMax && volume == r.volume && twins.equals(r.twins) && system == r.system && suitability == r.suitability;
  }
  @Override public int hashCode() { return Objects.hash(getId(), name, features, type, system, icon, description, connection, client, handling, volumeMax, volume, twins); }
  @Override public String toString() {
    return "MediaRoute2Info{ id=" + getId() + ", name=" + name + ", type=" + type + ", isSystem=" + system + ", features=" + features
        + ", iconUri=" + icon + ", description=" + description + ", connectionState=" + connection + ", clientPackageName=" + client
        + ", volumeHandling=" + handling + ", volumeMax=" + volumeMax + ", volume=" + volume + " }";
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(id);
    TextUtils.writeToParcel(name, out, flags);
    out.writeStringList(features);
    out.writeInt(type);
    out.writeInt(system ? 1 : 0);
    out.writeTypedObject(icon, flags);
    TextUtils.writeToParcel(description, out, flags);
    out.writeInt(connection);
    out.writeString(client);
    out.writeInt(handling);
    out.writeInt(volumeMax);
    out.writeInt(volume);
    out.writeStringList(new ArrayList<>(twins));
    out.writeBundle(extras);
    out.writeString(provider);
    out.writeInt(suitability);
  }
  public static final Parcelable.Creator<MediaRoute2Info> CREATOR = new Parcelable.Creator<MediaRoute2Info>() {
    @Override public MediaRoute2Info createFromParcel(Parcel in) {
      Builder b = new Builder(in.readString(), TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in));
      b.features = in.createStringArrayList();
      b.type = in.readInt();
      b.system = in.readInt() != 0;
      b.icon = in.readTypedObject(Uri.CREATOR);
      b.description = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      b.connection = in.readInt();
      b.client = in.readString();
      b.handling = in.readInt();
      b.volumeMax = in.readInt();
      b.volume = in.readInt();
      b.twins = new HashSet<>(in.createStringArrayList());
      b.extras = in.readBundle();
      b.provider = in.readString();
      b.suitability = in.readInt();
      return new MediaRoute2Info(b);
    }
    @Override public MediaRoute2Info[] newArray(int size) { return new MediaRoute2Info[size]; }
  };

  public static final class Builder {
    private final String id;
    private final CharSequence name;
    private List<String> features = new ArrayList<>();
    private int type, connection, handling, volumeMax, volume, suitability;
    private Uri icon;
    private CharSequence description;
    private Set<String> twins = new HashSet<>();
    private Bundle extras;
    private ArrayList<Set<String>> required = new ArrayList<>();
    String client, provider;
    boolean system;

    public Builder(String id, CharSequence name) {
      if (TextUtils.isEmpty(id)) throw new IllegalArgumentException("id must not be empty");
      if (TextUtils.isEmpty(name)) throw new IllegalArgumentException("name must not be empty");
      this.id = id;
      this.name = name;
    }
    public Builder(MediaRoute2Info r) {
      this(r.id, r.name);
      features = new ArrayList<>(r.features);
      type = r.type; icon = r.icon; description = r.description; connection = r.connection; client = r.client; handling = r.handling;
      volumeMax = r.volumeMax; volume = r.volume; twins = new HashSet<>(r.twins); provider = r.provider; system = r.system; suitability = r.suitability;
      extras = r.extras == null ? null : new Bundle(r.extras);
      required = r.required;
    }
    public Builder addFeature(String feature) {
      if (TextUtils.isEmpty(feature)) throw new IllegalArgumentException("feature must not be null or empty");
      features.add(feature);
      return this;
    }
    public Builder addFeatures(Collection<String> all) { for (String f : all) addFeature(f); return this; }
    public Builder clearFeatures() { features = new ArrayList<>(); return this; }
    public Builder setType(int type) { this.type = type; return this; }
    public Builder setIconUri(Uri uri) { icon = uri; return this; }
    public Builder setDescription(CharSequence text) { description = text; return this; }
    public Builder setConnectionState(int state) { connection = state; return this; }
    public Builder setClientPackageName(String name) { client = name; return this; }
    public Builder setVolumeHandling(int handling) { this.handling = handling; return this; }
    public Builder setVolumeMax(int max) { volumeMax = max; return this; }
    public Builder setVolume(int volume) { this.volume = volume; return this; }
    public Builder setDeduplicationIds(Set<String> ids) { twins = new LinkedHashSet<>(ids); return this; }
    public Builder setExtras(Bundle extras) { this.extras = extras == null ? null : new Bundle(extras); return this; }
    public Builder setSuitabilityStatus(int status) { suitability = status; return this; }
    public Builder setRequiredPermissions(Set<String> all) { required = new ArrayList<>(); required.add(new HashSet<>(all)); return this; }
    public Builder setRequiredPermissions(List<Set<String>> all) { required = new ArrayList<>(all); return this; }
    // Which other apps may see a route that an app's own MediaRoute2ProviderService offers. There is no other app here.
    public Builder setVisibilityPublic() { return this; }
    public Builder setVisibilityRestricted(Set<String> packages) { return this; }
    public Builder setVisibilityRestricted(Set<String> packages, boolean system) { return this; }
    public MediaRoute2Info build() {
      if (features.isEmpty()) throw new IllegalArgumentException("features must not be empty!");
      return new MediaRoute2Info(this);
    }
  }
}
