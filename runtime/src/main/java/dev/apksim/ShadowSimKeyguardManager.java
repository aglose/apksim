package dev.apksim;

import android.app.KeyguardManager;
import android.content.Intent;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowKeyguardManager;

/**
 * A device takes a fingerprint only once a PIN, pattern or password is set, so with one enrolled ({@link Biometrics})
 * the screen lock is secure: apps ask for both before they offer biometric sign-in. What a test sets still counts.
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

  /** Null, as with no secure lock: Settings' PIN screen is not here, and an app that opened it would crash. */
  @Implementation
  protected Intent createConfirmDeviceCredentialIntent(CharSequence title, CharSequence description) {
    return null;
  }
}
