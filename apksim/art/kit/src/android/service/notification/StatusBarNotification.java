package android.service.notification;

import android.app.Notification;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.UserHandle;

/** A notification as the status bar holds it. */
public class StatusBarNotification implements Parcelable {
  private final String pkg, opPkg, tag;
  private final int id, uid, initialPid;
  private final Notification notification;
  private final UserHandle user;
  private final long postTime;
  private String override;

  @Deprecated public StatusBarNotification(String pkg, String opPkg, int id, String tag, int uid, int initialPid, int score, Notification notification,
      UserHandle user, long postTime) {
    if (pkg == null || notification == null) throw new NullPointerException();
    this.pkg = pkg;
    this.opPkg = opPkg;
    this.id = id;
    this.tag = tag;
    this.uid = uid;
    this.initialPid = initialPid;
    this.notification = notification;
    this.user = user;
    this.postTime = postTime;
  }
  public StatusBarNotification(Parcel p) {
    pkg = p.readString();
    opPkg = p.readString();
    id = p.readInt();
    tag = p.readString();
    uid = p.readInt();
    initialPid = p.readInt();
    notification = new Notification(p);
    user = UserHandle.readFromParcel(p);
    postTime = p.readLong();
    override = p.readString();
  }
  @Override public void writeToParcel(Parcel p, int f) {
    p.writeString(pkg);
    p.writeString(opPkg);
    p.writeInt(id);
    p.writeString(tag);
    p.writeInt(uid);
    p.writeInt(initialPid);
    notification.writeToParcel(p, f);
    UserHandle.writeToParcel(user, p);
    p.writeLong(postTime);
    p.writeString(override);
  }
  public static final Creator<StatusBarNotification> CREATOR = new Creator<StatusBarNotification>() {
    @Override public StatusBarNotification createFromParcel(Parcel p) { return new StatusBarNotification(p); }
    @Override public StatusBarNotification[] newArray(int size) { return new StatusBarNotification[size]; }
  };
  @Override public int describeContents() { return 0; }
  @Override public StatusBarNotification clone() {
    StatusBarNotification n = new StatusBarNotification(pkg, opPkg, id, tag, uid, initialPid, 0, notification.clone(), user, postTime);
    n.override = override;
    return n;
  }

  private int userId() { return uid / 100000; }
  public String getKey() { return userId() + "|" + pkg + "|" + id + "|" + tag + "|" + uid + (override == null || (notification.flags & Notification.FLAG_GROUP_SUMMARY) == 0 ? "" : "|" + override); }
  public String getGroupKey() {
    if (override != null) return userId() + "|" + pkg + "|g:" + override;
    String group = notification.getGroup(), sort = notification.getSortKey();
    if (group == null && sort == null) return getKey();
    return userId() + "|" + pkg + "|" + (group == null ? "c:" + notification.getChannelId() : "g:" + group);
  }
  public boolean isGroup() { return override != null || isAppGroup(); }
  public boolean isAppGroup() { return notification.getGroup() != null || notification.getSortKey() != null; }
  public boolean isOngoing() { return (notification.flags & Notification.FLAG_ONGOING_EVENT) != 0; }
  public boolean isClearable() { return (notification.flags & (Notification.FLAG_ONGOING_EVENT | Notification.FLAG_NO_CLEAR)) == 0; }
  public String getPackageName() { return pkg; }
  public String getOpPkg() { return opPkg; }
  public int getId() { return id; }
  public String getTag() { return tag; }
  public int getUid() { return uid; }
  @Deprecated public int getUserId() { return userId(); }
  public Notification getNotification() { return notification; }
  public UserHandle getUser() { return user; }
  public long getPostTime() { return postTime; }
  public String getOverrideGroupKey() { return override; }
  public void setOverrideGroupKey(String key) { override = key; }
  @Override public String toString() {
    return "StatusBarNotification(pkg=" + pkg + " user=" + user + " id=" + id + " tag=" + tag + " key=" + getKey() + ": " + notification + ")";
  }
}
