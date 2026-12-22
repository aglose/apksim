package dev.apksim;

import android.Manifest;
import android.app.Application;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Process;
import org.robolectric.RuntimeEnvironment;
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
   * Robolectric's telephony flags follow the grant. The setters write static fields, so this does not look up
   * TelephonyManager or the other services: an app that never uses them still creates them lazily. Called at
   * install (flags default to granted) and after a grant or revoke of a telephony permission.
   */
  public static void syncTelephony() {
    boolean phoneState = granted(Manifest.permission.READ_PHONE_STATE);
    boolean phoneNumbers = granted(Manifest.permission.READ_PHONE_NUMBERS);
    boolean callPhone = granted(Manifest.permission.CALL_PHONE);
    new ShadowTelephonyManager().setReadPhoneStatePermission(phoneState);
    ShadowTelecomManager telecom = new ShadowTelecomManager();
    telecom.setReadPhoneStatePermission(phoneState);
    telecom.setCallPhonePermission(callPhone);
    ShadowSubscriptionManager subscriptions = new ShadowSubscriptionManager();
    subscriptions.setReadPhoneStatePermission(phoneState);
    subscriptions.setReadPhoneNumbersPermission(phoneNumbers);
    new ShadowCarrierConfigManager().setReadPhoneStatePermission(phoneState);
  }

  /** {@link #syncTelephony} only when [permissions] includes one those flags follow. */
  public static void syncTelephony(String... permissions) {
    if (permissions == null) {
      syncTelephony();
      return;
    }
    for (String p : permissions) {
      if (telephonyPermission(p)) {
        syncTelephony();
        return;
      }
    }
  }

  static boolean telephonyPermission(String permission) {
    return Manifest.permission.READ_PHONE_STATE.equals(permission)
        || Manifest.permission.READ_PHONE_NUMBERS.equals(permission)
        || Manifest.permission.CALL_PHONE.equals(permission);
  }

  /**
   * {@link android.telephony.TelephonyManager#getLine1Number}: READ_PHONE_NUMBERS, READ_SMS, or READ_PHONE_STATE
   * below target 30. Robolectric's shadow only looks at the READ_PHONE_STATE flag.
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
