package dev.apksim;

import android.app.PendingIntent;
import android.content.IntentSender;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.UserHandle;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.fakes.RoboIntentSender;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.util.ReflectionHelpers;

/**
 * An IntentSender goes through a Parcel, and says who made it, as its PendingIntent does. Robolectric's
 * ({@link RoboIntentSender}) has no IIntentSender, which is what the platform writes and asks the system about, so an
 * Intent or a Binder answer with one threw.
 */
@Implements(IntentSender.class)
public class ShadowSimIntentSender {
  @RealObject private IntentSender real;

  @Implementation
  protected static void __staticInitializer__() {
    Shadow.directInitialize(IntentSender.class);
    ReflectionHelpers.setStaticField(IntentSender.class, "CREATOR", new Parcelable.Creator<IntentSender>() {
      @Override
      public IntentSender createFromParcel(Parcel in) {
        return readIntentSenderOrNullFromParcel(in);
      }

      @Override
      public IntentSender[] newArray(int size) {
        return new IntentSender[size];
      }
    });
  }

  @Implementation
  protected void writeToParcel(Parcel out, int flags) {
    writeIntentSenderOrNullToParcel(real, out);
  }

  @Implementation
  protected static void writeIntentSenderOrNullToParcel(IntentSender sender, Parcel out) {
    // PendingIntent's own methods, not Robolectric's shadow: an app of several processes has its say there (AppProcesses).
    PendingIntent.writePendingIntentOrNullToParcel(
        sender instanceof RoboIntentSender robo ? robo.getPendingIntent() : null, out);
  }

  @Implementation
  protected static IntentSender readIntentSenderOrNullFromParcel(Parcel in) {
    PendingIntent sent = PendingIntent.readPendingIntentOrNullFromParcel(in);
    return sent == null ? null : new RoboIntentSender(sent);
  }

  // Who made it: the platform asks the system by the IIntentSender that is not there.

  @Implementation
  protected String getCreatorPackage() {
    return pendingIntent().getCreatorPackage();
  }

  @Implementation
  protected int getCreatorUid() {
    return pendingIntent().getCreatorUid();
  }

  @Implementation
  protected UserHandle getCreatorUserHandle() {
    return UserHandle.getUserHandleForUid(getCreatorUid());  // PendingIntent's own asks the system
  }

  private PendingIntent pendingIntent() {
    return ((RoboIntentSender) real).getPendingIntent();
  }
}
