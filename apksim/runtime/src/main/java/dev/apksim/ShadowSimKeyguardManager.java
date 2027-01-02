package dev.apksim;

import android.app.Activity;
import android.app.KeyguardManager;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowKeyguardManager;

/**
 * A device takes a fingerprint only once a PIN, pattern or password is set, so with one enrolled ({@link Biometrics})
 * the screen lock is secure: apps ask for both before they offer biometric sign-in. What a test sets still counts.
 * createConfirmDeviceCredentialIntent stays the framework's, non-null when secure: Settings' PIN screen is not here, so
 * a running instance answers a start of it for a result RESULT_CANCELED ({@link ActivityResults}). The phone is locked
 * from the `lock` command to `unlock`, also while an activity is over the lock screen ({@link LockScreen}).
 */
@Implements(KeyguardManager.class)
public class ShadowSimKeyguardManager extends ShadowKeyguardManager {
  @Implementation
  @Override
  protected boolean isKeyguardSecure() {
    return Biometrics.enrolled || super.isKeyguardSecure();
  }

  @Implementation
  @Override
  protected boolean isDeviceSecure() {
    return Biometrics.enrolled || super.isDeviceSecure();
  }

  @Implementation
  @Override
  protected boolean isDeviceSecure(int userId) {
    return Biometrics.enrolled || super.isDeviceSecure(userId);
  }

  @Implementation
  @Override
  protected boolean isKeyguardLocked() {
    return Host.locked() || super.isKeyguardLocked();
  }

  @Implementation
  @Override
  protected boolean inKeyguardRestrictedInputMode() {
    return Host.locked() || super.inKeyguardRestrictedInputMode();
  }

  @Implementation
  @Override
  protected boolean isDeviceLocked() {
    return Host.locked() && isDeviceSecure() || super.isDeviceLocked();
  }

  @Implementation
  @Override
  protected boolean isDeviceLocked(int userId) {
    return Host.locked() && isDeviceSecure(userId) || super.isDeviceLocked(userId);
  }

  @Implementation
  @Override
  protected void requestDismissKeyguard(Activity activity, KeyguardManager.KeyguardDismissCallback callback) {
    if (super.isKeyguardLocked()) super.requestDismissKeyguard(activity, callback);
    else LockScreen.dismiss(activity, callback);
  }
}
