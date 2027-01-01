package android.app;

import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

public final class NotificationChannelGroup implements Parcelable {
  private final String id;
  private final CharSequence name;
  private String description;
  private List<NotificationChannel> channels = new ArrayList<>();

  public NotificationChannelGroup(String id, CharSequence name) {
    this.id = id;
    this.name = name == null ? null : name.toString();
  }
  private NotificationChannelGroup(Parcel p) {
    id = p.readString();
    name = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p);
    description = p.readString();
    p.readTypedList(channels, NotificationChannel.CREATOR);
  }
  @Override public void writeToParcel(Parcel p, int f) {
    p.writeString(id);
    TextUtils.writeToParcel(name, p, f);
    p.writeString(description);
    p.writeTypedList(channels);
  }
  public static final Creator<NotificationChannelGroup> CREATOR = new Creator<NotificationChannelGroup>() {
    @Override public NotificationChannelGroup createFromParcel(Parcel p) { return new NotificationChannelGroup(p); }
    @Override public NotificationChannelGroup[] newArray(int size) { return new NotificationChannelGroup[size]; }
  };
  @Override public int describeContents() { return 0; }
  @Override public NotificationChannelGroup clone() {
    NotificationChannelGroup g = new NotificationChannelGroup(id, name);
    g.description = description;
    g.channels = new ArrayList<>(channels);
    return g;
  }
  void channels(List<NotificationChannel> all) { channels = all; }

  public String getId() { return id; }
  public CharSequence getName() { return name; }
  public String getDescription() { return description; }
  public void setDescription(String text) { description = text; }
  public List<NotificationChannel> getChannels() { return channels; }
  public boolean isBlocked() { return false; } // the user's switch
  @Override public boolean equals(Object o) {
    if (!(o instanceof NotificationChannelGroup)) return false;
    NotificationChannelGroup g = (NotificationChannelGroup) o;
    return Objects.equals(id, g.id) && Objects.equals(name, g.name) && Objects.equals(description, g.description) && channels.equals(g.channels);
  }
  @Override public int hashCode() { return Objects.hash(id, name, description, false, channels, 0); }
  @Override public String toString() {
    return "NotificationChannelGroup{mId='" + id + "', mName=" + name + ", mDescription=" + (description == null || description.isEmpty() ? "" : "hasDescription ")
        + ", mBlocked=false, mChannels=" + channels + ", mUserLockedFields=0}";
  }
}
