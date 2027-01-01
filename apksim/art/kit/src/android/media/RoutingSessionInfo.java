package android.media;

import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/** What plays on which routes. */
public final class RoutingSessionInfo implements Parcelable {
  public static final int TRANSFER_REASON_APP = 2, TRANSFER_REASON_FALLBACK = 0, TRANSFER_REASON_SYSTEM_REQUEST = 1;
  private final String id, provider, client;
  private final CharSequence name;
  private final List<String> selected, selectable, deselectable, transferable;
  private final int handling, volumeMax, volume;
  private final Bundle hints;

  private RoutingSessionInfo(Builder b) {
    if (b.selected.isEmpty()) throw new IllegalArgumentException("selectedRoutes must not be empty");
    id = b.id; client = b.client; name = b.name; provider = b.provider;
    selected = Collections.unmodifiableList(b.selected);
    selectable = Collections.unmodifiableList(b.selectable);
    deselectable = Collections.unmodifiableList(b.deselectable);
    transferable = Collections.unmodifiableList(b.transferable);
    handling = b.handling; volumeMax = b.volumeMax; volume = b.volume; hints = b.hints;
  }
  RoutingSessionInfo(String id, String provider, String client, String route, int volume, int max) {
    this(new Builder(id, client).addSelectedRoute(route).from(provider).setVolumeHandling(MediaRoute2Info.PLAYBACK_VOLUME_VARIABLE).setVolumeMax(max).setVolume(volume));
  }
  public String getId() { return provider == null ? id : provider + ":" + id; }
  public CharSequence getName() { return name; }
  public String getClientPackageName() { return client; }
  public List<String> getSelectedRoutes() { return selected; }
  public List<String> getSelectableRoutes() { return selectable; }
  public List<String> getDeselectableRoutes() { return deselectable; }
  public List<String> getTransferableRoutes() { return transferable; }
  public int getVolumeHandling() { return handling; }
  public int getVolumeMax() { return volumeMax; }
  public int getVolume() { return volume; }
  public Bundle getControlHints() { return hints; }
  public int getTransferReason() { return TRANSFER_REASON_FALLBACK; }
  @Override public boolean equals(Object o) {
    if (!(o instanceof RoutingSessionInfo)) return false;
    RoutingSessionInfo r = (RoutingSessionInfo) o;
    return getId().equals(r.getId()) && Objects.equals(client, r.client) && selected.equals(r.selected) && selectable.equals(r.selectable)
        && deselectable.equals(r.deselectable) && transferable.equals(r.transferable) && handling == r.handling && volumeMax == r.volumeMax && volume == r.volume;
  }
  @Override public int hashCode() { return Objects.hash(getId(), client, selected, selectable, deselectable, transferable, handling, volumeMax, volume); }
  @Override public String toString() {
    return "RoutingSessionInfo{ sessionId=" + getId() + ", name=" + name + ", clientPackageName=" + client + ", selectedRoutes=" + selected + " }";
  }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(id);
    out.writeString(client);
    out.writeString(provider);
    TextUtils.writeToParcel(name, out, flags);
    out.writeStringList(selected);
    out.writeStringList(selectable);
    out.writeStringList(deselectable);
    out.writeStringList(transferable);
    out.writeInt(handling);
    out.writeInt(volumeMax);
    out.writeInt(volume);
    out.writeBundle(hints);
  }
  public static final Parcelable.Creator<RoutingSessionInfo> CREATOR = new Parcelable.Creator<RoutingSessionInfo>() {
    @Override public RoutingSessionInfo createFromParcel(Parcel in) {
      Builder b = new Builder(in.readString(), in.readString()).from(in.readString()).setName(TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in));
      in.readStringList(b.selected);
      in.readStringList(b.selectable);
      in.readStringList(b.deselectable);
      in.readStringList(b.transferable);
      b.setVolumeHandling(in.readInt()).setVolumeMax(in.readInt()).setVolume(in.readInt()).setControlHints(in.readBundle());
      return new RoutingSessionInfo(b);
    }
    @Override public RoutingSessionInfo[] newArray(int size) { return new RoutingSessionInfo[size]; }
  };

  public static final class Builder {
    private final String id, client;
    private String provider;
    private CharSequence name;
    private final List<String> selected = new ArrayList<>(), selectable = new ArrayList<>(), deselectable = new ArrayList<>(), transferable = new ArrayList<>();
    private int handling, volumeMax, volume;
    private Bundle hints;
    public Builder(String id, String client) {
      if (TextUtils.isEmpty(id)) throw new IllegalArgumentException("id must not be empty");
      this.id = id;
      this.client = Objects.requireNonNull(client, "clientPackageName must not be null");
    }
    public Builder(RoutingSessionInfo r) {
      id = r.id; client = r.client; provider = r.provider; name = r.name; handling = r.handling; volumeMax = r.volumeMax; volume = r.volume; hints = r.hints;
      selected.addAll(r.selected);
      selectable.addAll(r.selectable);
      deselectable.addAll(r.deselectable);
      transferable.addAll(r.transferable);
    }
    Builder from(String provider) { this.provider = provider; return this; }
    private static String some(String id) { if (TextUtils.isEmpty(id)) throw new IllegalArgumentException("routeId must not be empty"); return id; }
    public Builder setName(CharSequence name) { this.name = name; return this; }
    public Builder addSelectedRoute(String id) { selected.add(some(id)); return this; }
    public Builder removeSelectedRoute(String id) { selected.remove(some(id)); return this; }
    public Builder clearSelectedRoutes() { selected.clear(); return this; }
    public Builder addSelectableRoute(String id) { selectable.add(some(id)); return this; }
    public Builder removeSelectableRoute(String id) { selectable.remove(some(id)); return this; }
    public Builder clearSelectableRoutes() { selectable.clear(); return this; }
    public Builder addDeselectableRoute(String id) { deselectable.add(some(id)); return this; }
    public Builder removeDeselectableRoute(String id) { deselectable.remove(some(id)); return this; }
    public Builder clearDeselectableRoutes() { deselectable.clear(); return this; }
    public Builder addTransferableRoute(String id) { transferable.add(some(id)); return this; }
    public Builder removeTransferableRoute(String id) { transferable.remove(some(id)); return this; }
    public Builder clearTransferableRoutes() { transferable.clear(); return this; }
    public Builder setVolumeHandling(int handling) { this.handling = handling; return this; }
    public Builder setVolumeMax(int max) { volumeMax = max; return this; }
    public Builder setVolume(int volume) { this.volume = volume; return this; }
    public Builder setControlHints(Bundle hints) { this.hints = hints; return this; }
    public RoutingSessionInfo build() { return new RoutingSessionInfo(this); }
  }
}
