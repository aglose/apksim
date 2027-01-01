package android.media;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import java.util.Objects;

/** A service is identified by its component. Each live session gets its own binder identity. */
public final class Session2Token implements Parcelable {
  public static final int TYPE_SESSION = 0, TYPE_SESSION_SERVICE = 1;
  private final String pkg, service;
  private final int uid;
  private final IBinder session;
  private final Bundle extras;

  public Session2Token(Context context, ComponentName component) {
    if (context == null || component == null) throw new IllegalArgumentException("Missing context or service");
    pkg = component.getPackageName();
    service = component.getClassName();
    try { uid = context.getPackageManager().getApplicationInfo(pkg, 0).uid; }
    catch (PackageManager.NameNotFoundException e) { throw new IllegalArgumentException("Unknown package " + pkg, e); }
    session = null;
    extras = Bundle.EMPTY;
  }

  Session2Token(String pkg, Bundle extras) {
    this.pkg = pkg;
    uid = Process.myUid();
    service = null;
    session = new Binder();
    this.extras = new Bundle(extras);
  }

  public String getPackageName() { return pkg; }
  public String getServiceName() { return service; }
  public int getUid() { return uid; }
  public int getType() { return service == null ? TYPE_SESSION : TYPE_SESSION_SERVICE; }
  public Bundle getExtras() { return new Bundle(extras); }
  @Override public boolean equals(Object other) {
    if (!(other instanceof Session2Token)) return false;
    Session2Token t = (Session2Token) other;
    return t.uid == uid && pkg.equals(t.pkg) && Objects.equals(t.service, service) && Objects.equals(t.session, session);
  }
  @Override public int hashCode() { return Objects.hash(pkg, service, uid, session); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeString(pkg);
    out.writeString(service);
    out.writeInt(uid);
    out.writeStrongBinder(session);
    out.writeBundle(extras);
  }
  private Session2Token(Parcel in) {
    pkg = in.readString();
    service = in.readString();
    uid = in.readInt();
    session = in.readStrongBinder();
    extras = in.readBundle();
  }
  public static final Creator<Session2Token> CREATOR = new Creator<Session2Token>() {
    public Session2Token createFromParcel(Parcel in) { return new Session2Token(in); }
    public Session2Token[] newArray(int size) { return new Session2Token[size]; }
  };
}
