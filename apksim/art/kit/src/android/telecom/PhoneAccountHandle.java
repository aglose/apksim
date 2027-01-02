package android.telecom;

import android.content.ComponentName;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.UserHandle;
import java.util.Objects;

public final class PhoneAccountHandle implements Parcelable {
  private final ComponentName name;
  private final String id;
  private final UserHandle user;
  public PhoneAccountHandle(ComponentName name, String id) { this(name, id, Process.myUserHandle()); }
  public PhoneAccountHandle(ComponentName name, String id, UserHandle user) {
    this.name = name;
    this.id = id;
    this.user = user;
  }
  public ComponentName getComponentName() { return name; }
  public String getId() { return id; }
  public UserHandle getUserHandle() { return user; }
  @Override public boolean equals(Object o) {
    return o instanceof PhoneAccountHandle h && Objects.equals(name, h.name) && Objects.equals(id, h.id) && Objects.equals(user, h.user);
  }
  @Override public int hashCode() { return Objects.hash(name, id, user); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel p, int flags) {
    name.writeToParcel(p, flags);
    p.writeString(id);
    user.writeToParcel(p, flags);
  }
  public static final Creator<PhoneAccountHandle> CREATOR = new Creator<>() {
    public PhoneAccountHandle createFromParcel(Parcel p) {
      return new PhoneAccountHandle(ComponentName.CREATOR.createFromParcel(p), p.readString(), UserHandle.CREATOR.createFromParcel(p));
    }
    public PhoneAccountHandle[] newArray(int size) { return new PhoneAccountHandle[size]; }
  };
}
