package dev.apksim;

import android.Manifest;
import android.app.Application;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Process;
import android.telecom.TelecomManager;
import android.telephony.CarrierConfigManager;
import android.telephony.SubscriptionManager;
import android.telephony.TelephonyManager;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowCarrierConfigManager;
import org.robolectric.shadows.ShadowSubscriptionManager;
import org.robolectric.shadows.ShadowTelecomManager;
import org.robolectric.shadows.ShadowTelephonyManager;

/**
 * Permission checks a device makes and Robolectric's shadows skip or leave granted (issue 955). Telephony,
 * telecom, subscription and carrier-config shadows read static flags that default to granted: those flags follow
 * the app's real grant at launch, at a test's setup, and at each grant or revoke. Other managers check here.
 */
public final class PermissionGuards {
  private PermissionGuards() {}

  /** Adapter getters the control channel and dumpsys read, which must not need the app's Bluetooth permission. */
  private static final ThreadLocal<Boolean> SKIP_BLUETOOTH = ThreadLocal.withInitial(() -> false);

  static boolean granted(String permission) {
    Application app = app();
    if (app == null) return false;
    return app.checkPermission(permission, Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
  }

  static boolean grantedAny(String... permissions) {
    for (String p : permissions) if (granted(p)) return true;
    return false;
  }

  /** Throws {@link SecurityException} naming [permission] when the app does not hold it. */
  static void need(String permission) {
    if (granted(permission)) return;
    Application app = app();
    String pkg = app != null ? app.getPackageName() : "?";
    throw new SecurityException("Permission Denial: " + pkg + " (pid=" + Process.myPid() + ", uid=" + Process.myUid()
        + ") requires " + permission);
  }

  static void needAny(String... permissions) {
    if (grantedAny(permissions)) return;
    need(permissions[0]);
  }

  public static boolean skipBluetooth() {
    return Boolean.TRUE.equals(SKIP_BLUETOOTH.get());
  }

  static <T> T withoutBluetoothCheck(java.util.function.Supplier<T> body) {
    boolean was = skipBluetooth();
    SKIP_BLUETOOTH.set(true);
    try {
      return body.get();
    } finally {
      SKIP_BLUETOOTH.set(was);
    }
  }

  static void withoutBluetoothCheck(Runnable body) {
    withoutBluetoothCheck(() -> {
      body.run();
      return null;
    });
  }

  /**
   * Robolectric's telephony flags follow the grant. Called after installing permissions and after every grant or
   * revoke ({@link TestActivities.ShadowSimInstrumentation}).
   */
  public static void syncTelephony() {
    Application app = app();
    if (app == null) return;
    boolean phoneState = granted(Manifest.permission.READ_PHONE_STATE);
    boolean phoneNumbers = granted(Manifest.permission.READ_PHONE_NUMBERS);
    boolean callPhone = granted(Manifest.permission.CALL_PHONE);
    try {
      TelephonyManager tm = app.getSystemService(TelephonyManager.class);
      if (tm != null) Shadows.shadowOf(tm).setReadPhoneStatePermission(phoneState);
      else new ShadowTelephonyManager().setReadPhoneStatePermission(phoneState);
    } catch (RuntimeException e) {
      new ShadowTelephonyManager().setReadPhoneStatePermission(phoneState);
    }
    try {
      TelecomManager telecom = app.getSystemService(TelecomManager.class);
      if (telecom != null) {
        ShadowTelecomManager s = Shadows.shadowOf(telecom);
        s.setReadPhoneStatePermission(phoneState);
        s.setCallPhonePermission(callPhone);
      } else {
        ShadowTelecomManager s = new ShadowTelecomManager();
        s.setReadPhoneStatePermission(phoneState);
        s.setCallPhonePermission(callPhone);
      }
    } catch (RuntimeException e) {
      ShadowTelecomManager s = new ShadowTelecomManager();
      s.setReadPhoneStatePermission(phoneState);
      s.setCallPhonePermission(callPhone);
    }
    try {
      SubscriptionManager sm = app.getSystemService(SubscriptionManager.class);
      ShadowSubscriptionManager s = sm != null ? Shadows.shadowOf(sm) : new ShadowSubscriptionManager();
      s.setReadPhoneStatePermission(phoneState);
      s.setReadPhoneNumbersPermission(phoneNumbers);
    } catch (RuntimeException e) {
      ShadowSubscriptionManager s = new ShadowSubscriptionManager();
      s.setReadPhoneStatePermission(phoneState);
      s.setReadPhoneNumbersPermission(phoneNumbers);
    }
    try {
      CarrierConfigManager cm = app.getSystemService(CarrierConfigManager.class);
      ShadowCarrierConfigManager s = cm != null ? Shadows.shadowOf(cm) : new ShadowCarrierConfigManager();
      s.setReadPhoneStatePermission(phoneState);
    } catch (RuntimeException e) {
      new ShadowCarrierConfigManager().setReadPhoneStatePermission(phoneState);
    }
  }

  /**
   * {@link TelephonyManager#getLine1Number}: READ_PHONE_NUMBERS, READ_SMS, or READ_PHONE_STATE below target 30.
   * Robolectric's shadow only looks at the READ_PHONE_STATE flag.
   */
  static void needLine1Number() {
    Application app = app();
    int target = app != null ? app.getApplicationInfo().targetSdkVersion : 37;
    if (granted(Manifest.permission.READ_PHONE_NUMBERS) || granted(Manifest.permission.READ_SMS)) return;
    if (target < 30 && granted(Manifest.permission.READ_PHONE_STATE)) return;
    need(Manifest.permission.READ_PHONE_NUMBERS);
  }

  private static Application app() {
    try {
      return RuntimeEnvironment.getApplication();
    } catch (RuntimeException e) {
      return null;
    }
  }

  static Context context() {
    return app();
  }
}
