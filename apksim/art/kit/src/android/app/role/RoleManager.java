package android.app.role;

import android.content.Intent;

/** Roles such as the default browser. The device gives an app none, and the question whether it may have one is declined. */
public final class RoleManager {
  public static final String ROLE_ASSISTANT = "android.app.role.ASSISTANT", ROLE_BROWSER = "android.app.role.BROWSER",
      ROLE_CALL_REDIRECTION = "android.app.role.CALL_REDIRECTION",
      ROLE_CALL_SCREENING = "android.app.role.CALL_SCREENING", ROLE_DIALER = "android.app.role.DIALER",
      ROLE_EMERGENCY = "android.app.role.EMERGENCY", ROLE_HOME = "android.app.role.HOME",
      ROLE_NOTES = "android.app.role.NOTES", ROLE_SMS = "android.app.role.SMS",
      ROLE_WALLET = "android.app.role.WALLET";
  RoleManager() {}

  private static void named(String role) { if (role == null || role.isEmpty()) throw new IllegalArgumentException("roleName cannot be null or empty"); }
  public Intent createRequestRoleIntent(String role) {
    named(role);
    return new Intent("android.app.role.action.REQUEST_ROLE").putExtra("android.intent.extra.ROLE_NAME", role);
  }
  public boolean isRoleAvailable(String role) { named(role); return false; }
  public boolean isRoleHeld(String role) { named(role); return false; }
}
