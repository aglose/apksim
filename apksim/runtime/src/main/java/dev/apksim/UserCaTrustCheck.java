package dev.apksim;

import java.nio.file.Path;

/**
 * {@link UserCaTrust} on real builds (scripts/check-device-proxy.sh APK[=yes|no]...): prints each verdict, and fails
 * when one marked `=yes` or `=no` reads otherwise. The test app's debug build is `=yes`: debuggable, with
 * `<certificates src="user"/>` in its network security config's debug-overrides.
 */
final class UserCaTrustCheck {
  private UserCaTrustCheck() {}

  public static void main(String[] args) {
    int failures = 0;
    for (String a : args) {
      int eq = a.lastIndexOf('=');
      String want = eq > 0 && (a.endsWith("=yes") || a.endsWith("=no")) ? a.substring(eq + 1) : null;
      Path apk = Path.of(want == null ? a : a.substring(0, eq));
      UserCaTrust.Verdict v = UserCaTrust.of(apk);
      boolean ok = want == null || v.trusts() == want.equals("yes");
      System.out.println((ok ? "ok   " : "FAIL ") + apk.getFileName() + ": " + (v.trusts() ? "trusts user CAs" : "does not trust user CAs") + " (" + v.why() + ")");
      if (!ok) failures++;
    }
    System.exit(failures == 0 ? 0 : 1);
  }
}
