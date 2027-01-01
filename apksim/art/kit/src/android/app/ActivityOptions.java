package android.app;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.util.Pair;
import android.view.View;

/**
 * How an activity should start. Starts are not animated here and there is one display and one task, so what is asked
 * for is kept for whoever reads it back.
 */
public class ActivityOptions {
  public static final String EXTRA_USAGE_TIME_REPORT = "android.activity.usage_time", EXTRA_USAGE_TIME_REPORT_PACKAGES = "android.usage_time_packages";
  public static final int MODE_BACKGROUND_ACTIVITY_START_ALLOWED = 1, MODE_BACKGROUND_ACTIVITY_START_ALLOW_ALWAYS = 3, MODE_BACKGROUND_ACTIVITY_START_ALLOW_IF_VISIBLE = 4,
      MODE_BACKGROUND_ACTIVITY_START_DENIED = 2, MODE_BACKGROUND_ACTIVITY_START_SYSTEM_DEFINED = 0;
  private static final String KEY = "android:activity.";

  private Rect bounds;
  private int display = -1, splash = -1, sender, creator;
  private boolean locked, shared, through, movable;
  private Bundle verification;
  private LaunchCookie cookie;

  ActivityOptions() {}

  public static ActivityOptions makeBasic() { return new ActivityOptions(); }
  public static ActivityOptions makeCustomAnimation(Context context, int in, int out) { return new ActivityOptions(); }
  public static ActivityOptions makeCustomAnimation(Context context, int in, int out, int color) { return new ActivityOptions(); }
  public static ActivityOptions makeScaleUpAnimation(View source, int x, int y, int w, int h) { return from(source); }
  public static ActivityOptions makeClipRevealAnimation(View source, int x, int y, int w, int h) { return from(source); }
  public static ActivityOptions makeThumbnailScaleUpAnimation(View source, Bitmap thumbnail, int x, int y) { return from(source); }
  public static ActivityOptions makeSceneTransitionAnimation(Activity activity, View shared, String name) { return makeSceneTransitionAnimation(activity, Pair.create(shared, name)); }
  @SafeVarargs public static ActivityOptions makeSceneTransitionAnimation(Activity activity, Pair<View, String>... shared) {
    if (shared != null) for (Pair<View, String> each : shared) if (each.second == null) throw new IllegalArgumentException("Shared element name must not be null");
    return new ActivityOptions();
  }
  public static ActivityOptions makeTaskLaunchBehind() { return new ActivityOptions(); }
  public static ActivityOptions makeLaunchIntoPip(PictureInPictureParams params) { return new ActivityOptions(); }
  private static ActivityOptions from(View source) { source.getContext(); return new ActivityOptions(); }

  public ActivityOptions setLaunchBounds(Rect value) { bounds = value == null ? null : new Rect(value); return this; }
  public Rect getLaunchBounds() { return bounds; }
  public ActivityOptions setLaunchDisplayId(int value) { display = value; return this; }
  public int getLaunchDisplayId() { return display; }
  public ActivityOptions setLockTaskEnabled(boolean value) { locked = value; return this; }
  public boolean getLockTaskMode() { return locked; }
  public ActivityOptions setSplashScreenStyle(int value) { if (value == 0 || value == 1) splash = value; return this; }
  public int getSplashScreenStyle() { return splash; }
  public ActivityOptions setShareIdentityEnabled(boolean value) { shared = value; return this; }
  public boolean isShareIdentityEnabled() { return shared; }
  public ActivityOptions setMovableTaskRequired(boolean value) { movable = value; return this; }
  public boolean isMovableTaskRequired() { return movable; }
  public void setAllowPassThroughOnTouchOutside(boolean value) { through = value; }
  public boolean isAllowPassThroughOnTouchOutside() { return through; }
  public ActivityOptions setAppVerificationBundle(Bundle value) { verification = value; return this; }
  public void setLaunchCookie(LaunchCookie value) { cookie = java.util.Objects.requireNonNull(value); }
  public LaunchCookie getLaunchCookie() { return cookie; }

  private static int mode(int value) {
    if (value < 0 || value > 4) throw new IllegalArgumentException(value + " is not valid");
    return value;
  }
  public ActivityOptions setPendingIntentBackgroundActivityStartMode(int value) { sender = mode(value); return this; }
  public int getPendingIntentBackgroundActivityStartMode() { return sender; }
  public ActivityOptions setPendingIntentCreatorBackgroundActivityStartMode(int value) { creator = mode(value); return this; }
  public int getPendingIntentCreatorBackgroundActivityStartMode() { return creator; }
  public void setPendingIntentBackgroundActivityLaunchAllowed(boolean value) { sender = value ? MODE_BACKGROUND_ACTIVITY_START_ALLOWED : MODE_BACKGROUND_ACTIVITY_START_DENIED; }
  public boolean isPendingIntentBackgroundActivityLaunchAllowed() { return sender != MODE_BACKGROUND_ACTIVITY_START_DENIED; }

  public void requestUsageTimeReport(PendingIntent receiver) { throw new UnsupportedOperationException("android.app.ActivityOptions.requestUsageTimeReport"); }

  public void update(ActivityOptions other) {
    if (other.bounds != null) bounds = other.bounds;
    if (other.verification != null) verification = other.verification;
    if (other.cookie != null) cookie = other.cookie;
    if (other.splash != -1) splash = other.splash;
    locked = other.locked;
    shared = other.shared;
  }

  public Bundle toBundle() {
    Bundle b = new Bundle();
    b.putString(KEY + "packageName", null);
    if (bounds != null) b.putParcelable(KEY + "launchBounds", bounds);
    if (display != -1) b.putInt("android.activity.launchDisplayId", display);
    if (splash != -1) b.putInt(KEY + "splashScreenStyle", splash);
    if (sender != 0) b.putInt("android.pendingIntent.backgroundActivityAllowed", sender);
    if (creator != 0) b.putInt(KEY + "pendingIntentCreatorBackgroundActivityStartMode", creator);
    if (locked) b.putBoolean(KEY + "lockTaskMode", true);
    if (shared) b.putBoolean(KEY + "shareIdentity", true);
    if (movable) b.putBoolean(KEY + "movableTaskRequired", true);
    if (through) b.putBoolean(KEY + "allowPassThroughOnTouchOutside", true);
    if (verification != null) b.putBundle("android:instantapps.installerbundle", verification);
    if (cookie != null) b.putBinder(KEY + "launchCookie", cookie.token);
    return b;
  }

  @Override public String toString() { return "ActivityOptions(" + hashCode() + "), mPackageName=null, mAnimationType=0, mStartX=0, mStartY=0, mWidth=0, mHeight=0, mLaunchDisplayId=" + display; }

  public static final class LaunchCookie implements Parcelable {
    final IBinder token;
    public LaunchCookie() { token = new Binder(); }
    private LaunchCookie(Parcel in) { token = in.readStrongBinder(); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) { out.writeStrongBinder(token); }
    @Override public boolean equals(Object other) { return other instanceof LaunchCookie && token.equals(((LaunchCookie) other).token); }
    @Override public int hashCode() { return token.hashCode(); }
    public static final Parcelable.Creator<LaunchCookie> CREATOR = new Parcelable.Creator<LaunchCookie>() {
      @Override public LaunchCookie createFromParcel(Parcel in) { return new LaunchCookie(in); }
      @Override public LaunchCookie[] newArray(int size) { return new LaunchCookie[size]; }
    };
  }
}
