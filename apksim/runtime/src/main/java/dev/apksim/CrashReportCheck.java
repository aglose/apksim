package dev.apksim;

import java.util.Map;

/** What a crash report leaves out and keeps (CrashReport); run by scripts/crash-offer-check.py. Exits 1 if one is wrong. */
final class CrashReportCheck {
  private CrashReportCheck() {}

  private static boolean failed;

  private static void check(String what, boolean ok, String got) {
    System.out.println((ok ? "ok   " : "FAIL ") + what + (ok ? "" : "\n" + got));
    failed |= !ok;
  }

  public static void main(String[] args) {
    String trace = """
        java.lang.RuntimeException: token abc for jo@secret.example at https://secret.example/x
        and a second line of secret text
        \tat com.secret.app.Main.onCreate(Main.kt:12)
        \tat com.secret.app.Main$1.run(Main.kt:13)
        \tat android.app.Activity.performCreate(Activity.java:8000)
        \tat java.base/java.lang.Thread.run(Thread.java:1583)
        \t... 12 more
        Caused by: com.secret.app.SecretException: secret
        \tat a.b.c.d(Unknown Source:3)
        \tat dev.apksim.composeapp.Secret.x(Secret.kt)
        Caused by: java.lang.IllegalAccessError: class com.secret.app.Map tried to access method com.google.android.material.internal.ViewUtils.x()V (secretlib/Thing, Lcom/secret/X;) at /Users/secret/Library/Application Support/file, 10.1.2.3
        \tat org.robolectric.shadows.ShadowView.x(ShadowView.java:5)
        [apksim] exit 134: native crash: SIGSEGV in lib/arm64-v8a/libsecret.so+0x12 (f)
        java.lang.NullPointerException: Patient Jane Secret has a diagnosis
        \tat java.util.Objects.requireNonNull(Objects.java:1)
        java.lang.NullPointerException: Cannot invoke "com.secret.app.Vault.unlock()" because "<local4>" is null
        java.lang.UnsatisfiedLinkError: no secretcrypto in java.library.path: /Users/me/My Secret Project/lib
        java.lang.NoSuchFieldError: secretApiKey
        java.lang.NoSuchMethodError: Lcom/secret/Vault;.secretPin()V and Landroid/view/View;.setX(F)V
        java.lang.VerifyError: fe80::1ff:fe23:4567:890a 41d3f1c0secret 15551234567
        [apksim] secret things of the user
        [apksim]   C  [lib/arm64-v8a/libflutter.so+0x10]  Java_com_secret_wallet_Store_unlock+0x20
        [apksim]   C  [lib/arm64-v8a/libsecret.so+0x10]  _ZN6secret5vaultEv
        [apksim]   missing functions native code called before this, the last one first: __strlen_chk, ALooper_pollOnce, secret_unlock, com_secret
        [apksim]   lib/arm64-v8a/libflutter.so imports 1 function nothing here implements: getrandom
        """;
    String out = CrashReport.clean(trace);
    check("nothing of the app is left", !out.toLowerCase(java.util.Locale.ROOT).contains("secret") && !out.contains("10.1.2.3") && !out.contains("composeapp") && !out.contains("a.b.c") && !out.contains("Jane") && !out.contains("wallet") && !out.contains("1ff") && !out.contains("5551"), out);
    for (String kept : new String[] {"java.lang.RuntimeException: ? for ? at ?", "(2 frames of the app)", "at android.app.Activity.performCreate(Activity.java:8000)",
        "at java.lang.Thread.run(Thread.java:1583)", "... 12 more", "java.lang.IllegalAccessError: class ", "com.google.android.material.internal.ViewUtils.x",
        "at org.robolectric.shadows.ShadowView.x(ShadowView.java:5)", "exit 134: native crash: SIGSEGV in ? (?)", "libflutter.so imports 1 function nothing here implements: getrandom", "Cannot invoke \"?()\" because", "android/view/View/setX(F)V",
        "[lib/arm64-v8a/libflutter.so+0x10]  ?", "first: __strlen_chk, ALooper_pollOnce, ?"})
      check("kept: " + kept, out.contains(kept), out);
    CrashReport.Crash crash = CrashReport.parse("engine: default\nexit: 10\npackage: com.secret.app\n\njava.lang.NoSuchMethodError: x\u001b[2J\u202e\u009b\n" + "\tat android.view.View.draw(View.java:1)\n".repeat(1000)
        + "Caused by: java.lang.VerifyError: root\n" + "\tat android.view.View.layout(View.java:1)\n".repeat(1000));
    check("the head is read", crash.of("exit").equals("10") && crash.of("engine").equals("default"), crash.head().toString());
    check("no control characters", !crash.trace().contains("\u001b") && !crash.trace().contains("\u202e") && !crash.trace().contains("\u009b"), "");
    Map<String, String> fields = CrashReport.fields(crash, "apksim (source checkout /Users/secret/apksim)", "Mac");
    check("the title", fields.get("title").equals("Crash (default engine): java.lang.VerifyError: ? at android.view.View.layout"), fields.get("title"));
    String url = CrashReport.url(fields);
    check("no folder in the version", fields.get("version").equals("apksim (source checkout)"), fields.get("version"));
    check("a long trace keeps its last cause", url.contains("Caused+by%3A+java.lang.VerifyError") && url.contains("NoSuchMethodError%3A+%3F"), url);
    check("the address fits", url.length() <= 7000 && url.length() > 2000 && url.startsWith("https://github.com/aglose/apksim/issues/new?template=bug.yml&title="), "" + url.length());
    System.exit(failed ? 1 : 0);
  }
}
