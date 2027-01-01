package android.hardware.fingerprint;

import android.os.CancellationSignal;
import android.os.Handler;
import android.os.Looper;
import com.android.internal.BiometricRequest;
import java.security.Signature;
import javax.crypto.Cipher;
import javax.crypto.Mac;

/** The legacy interface to the same reader as BiometricPrompt. */
public class FingerprintManager {
  public static final int FINGERPRINT_ACQUIRED_GOOD = 0, FINGERPRINT_ACQUIRED_PARTIAL = 1, FINGERPRINT_ACQUIRED_INSUFFICIENT = 2,
      FINGERPRINT_ACQUIRED_IMAGER_DIRTY = 3, FINGERPRINT_ACQUIRED_TOO_SLOW = 4, FINGERPRINT_ACQUIRED_TOO_FAST = 5,
      FINGERPRINT_ERROR_HW_UNAVAILABLE = 1, FINGERPRINT_ERROR_UNABLE_TO_PROCESS = 2, FINGERPRINT_ERROR_TIMEOUT = 3,
      FINGERPRINT_ERROR_NO_SPACE = 4, FINGERPRINT_ERROR_CANCELED = 5, FINGERPRINT_ERROR_LOCKOUT = 7, FINGERPRINT_ERROR_VENDOR = 8,
      FINGERPRINT_ERROR_LOCKOUT_PERMANENT = 9, FINGERPRINT_ERROR_USER_CANCELED = 10, FINGERPRINT_ERROR_NO_FINGERPRINTS = 11,
      FINGERPRINT_ERROR_HW_NOT_PRESENT = 12;

  public native boolean isHardwareDetected();
  public native boolean hasEnrolledFingerprints();
  public void authenticate(CryptoObject crypto, CancellationSignal cancel, int flags, AuthenticationCallback callback, Handler handler) {
    if (callback == null) throw new IllegalArgumentException("Must supply an authentication callback");
    if (cancel != null && cancel.isCanceled()) return;
    Handler target = handler == null ? new Handler(Looper.getMainLooper()) : handler;
    new BiometricRequest() {
      public void success(int type) { target.post(() -> callback.onAuthenticationSucceeded(new AuthenticationResult(crypto))); }
      public void failure() { target.post(callback::onAuthenticationFailed); }
      public void error(int code, String message) { target.post(() -> callback.onAuthenticationError(code, message)); }
    }.start("Fingerprint", 0xf, cancel, null, true);
  }

  public static final class CryptoObject {
    private final Object crypto;
    public CryptoObject(Signature signature) { crypto = signature; }
    public CryptoObject(Cipher cipher) { crypto = cipher; }
    public CryptoObject(Mac mac) { crypto = mac; }
    public Signature getSignature() { return crypto instanceof Signature ? (Signature) crypto : null; }
    public Cipher getCipher() { return crypto instanceof Cipher ? (Cipher) crypto : null; }
    public Mac getMac() { return crypto instanceof Mac ? (Mac) crypto : null; }
  }
  public static class AuthenticationResult {
    private final CryptoObject crypto;
    AuthenticationResult(CryptoObject crypto) { this.crypto = crypto; }
    public CryptoObject getCryptoObject() { return crypto; }
  }
  public abstract static class AuthenticationCallback {
    public void onAuthenticationError(int code, CharSequence text) {}
    public void onAuthenticationHelp(int code, CharSequence text) {}
    public void onAuthenticationSucceeded(AuthenticationResult result) {}
    public void onAuthenticationFailed() {}
  }
}
