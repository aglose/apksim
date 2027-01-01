package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Exercise both guest APIs against the same reader and the actual control and adb dispatchers. */
public final class BiometricsTest {
  private static final String PROMPT = "Landroid/hardware/biometrics/BiometricPrompt", FP = "Landroid/hardware/fingerprint/FingerprintManager";
  private static final String BUILDER = PROMPT + "$Builder;", EXECUTOR = "Ljava/util/concurrent/Executor;";
  private static final int STRONG = 15, WEAK = 255, CREDENTIAL = 0x8000, IDENTITY_CHECK = 0x10000;
  private final Vm vm = new Vm(List.of(), "fixture");
  private final List<String> events = new ArrayList<>();
  private long now = 100;
  private Object crypto;

  private static void expect(Object expected, Object got) {
    if (!Objects.equals(expected, got)) throw new AssertionError("wanted " + expected + ", got " + got);
  }

  private void command(String arg) throws Exception { expect("ok", vm.framework.command("biometrics " + arg)); }

  private void events(String... result) {
    vm.framework.tick();
    expect(List.of(result), events);
    events.clear();
  }

  private Obj callback(String api) {
    return Guest.callback(api + "$AuthenticationCallback;", (name, a) -> {
      switch (name) {
        case "onAuthenticationSucceeded" -> {
          expect(crypto, vm.call(a[0], "getCryptoObject", "()" + api + "$CryptoObject;"));
          events.add(api.equals(FP) ? "finger" : "success " + vm.call(a[0], "getAuthenticationType", "()I"));
        }
        case "onAuthenticationError" -> events.add("error " + a[0]);
        case "onAuthenticationFailed" -> events.add("failed");
        default -> throw new AssertionError(name);
      }
      return null;
    });
  }

  private Obj ask(int allowed, Object crypto) {
    this.crypto = crypto;
    Obj cancel = vm.construct(Cancellation.TYPE);
    Obj builder = vm.construct(BUILDER, "(" + Contexts.TYPE + ")V", vm.framework.app);
    vm.call(builder, "setTitle", "(Ljava/lang/CharSequence;)" + BUILDER, "Unlock");
    vm.call(builder, "setAllowedAuthenticators", "(I)" + BUILDER, allowed);
    Obj executor = vm.framework.loopers.mainExecutor();
    if ((allowed & CREDENTIAL) == 0) {
      String listener = "Landroid/content/DialogInterface$OnClickListener;";
      vm.call(builder, "setNegativeButton", "(Ljava/lang/CharSequence;" + EXECUTOR + listener + ")" + BUILDER,
          "Back", executor, Guest.callback(listener, (name, a) -> { events.add("click " + a[1]); return null; }));
    }
    Object prompt = vm.call(builder, "build", "()" + PROMPT + ";");
    String args = Cancellation.TYPE + EXECUTOR + PROMPT + "$AuthenticationCallback;)V";
    if (crypto == null) vm.call(prompt, "authenticate", "(" + args, cancel, executor, callback(PROMPT));
    else vm.call(prompt, "authenticate", "(" + PROMPT + "$CryptoObject;" + args, crypto, cancel, executor, callback(PROMPT));
    return cancel;
  }

  private void legacy(Object reader, Object token) {
    crypto = token;
    vm.call(reader, "authenticate", "(" + FP + "$CryptoObject;" + Cancellation.TYPE + "I" + FP +
        "$AuthenticationCallback;Landroid/os/Handler;)V", token, null, 0, callback(FP), null);
  }

  private void run() throws Exception {
    var app = vm.framework;
    vm.networkAllowed = vm.network = false;
    app.manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    app.clock = () -> now;
    app.device("watch");
    expect(false, Packages.features(vm).contains(Biometrics.FEATURE));
    app.device("phone");
    app.launch("Landroid/app/Activity;");
    Object manager = Guest.service(vm, app.app, "biometric"), reader = Guest.service(vm, app.app, "fingerprint");
    Object guard = Guest.service(vm, app.app, "keyguard");
    try { vm.call(manager, "canAuthenticate", "()I"); throw new AssertionError("missing permission check"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
    try { vm.call(reader, "isHardwareDetected", "()Z"); throw new AssertionError("missing legacy permission check"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
    app.manifest.startTag("uses-permission", Map.of("android:name", "android.permission.USE_FINGERPRINT"));
    app.manifest.endTag("uses-permission");
    expect(1, vm.call(reader, "isHardwareDetected", "()Z"));
    try { vm.call(manager, "canAuthenticate", "()I"); throw new AssertionError("USE_FINGERPRINT must not satisfy BiometricManager"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
    app.manifest.startTag("uses-permission", Map.of("android:name", "android.permission.USE_BIOMETRIC"));
    app.manifest.endTag("uses-permission");
    expect(true, Packages.features(vm).contains(Biometrics.FEATURE));
    expect(1, vm.call(reader, "isHardwareDetected", "()Z"));
    expect(0, vm.call(reader, "hasEnrolledFingerprints", "()Z"));
    expect(11, vm.call(manager, "canAuthenticate", "()I"));
    expect(0, vm.call(guard, "isDeviceSecure", "()Z"));
    expect(null, vm.call(guard, "createConfirmDeviceCredentialIntent",
        "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)" + Intents.TYPE, "Unlock", "Confirm"));
    expect("ok", app.command("lock"));
    expect(1, vm.call(guard, "isKeyguardLocked", "()Z"));
    expect(1, vm.call(guard, "inKeyguardRestrictedInputMode", "()Z"));
    expect(0, vm.call(guard, "isDeviceLocked", "()Z"));
    expect("ok", app.command("unlock"));
    expect(0, vm.call(guard, "isKeyguardLocked", "()Z"));
    Object labels = vm.call(manager, "getStrings", "(I)" + Biometrics.STRINGS, STRONG);
    expect("Fingerprint", vm.call(labels, "getSettingName", "()Ljava/lang/CharSequence;"));
    expect(null, vm.call(labels, "getButtonLabel", "()Ljava/lang/CharSequence;"));
    ask(0, null);
    events("error 11");
    ask(CREDENTIAL, null);
    events("error 14");
    legacy(reader, null);
    events("error 11");
    new DeviceIdentity(List.of(Biometrics.FEATURE + "=false"), List.of(), null).initialize(vm);
    expect(12, vm.call(manager, "canAuthenticate", "(I)I", WEAK));
    expect(0, vm.call(reader, "isHardwareDetected", "()Z"));
    ask(STRONG, null);
    events("error 12");
    command("hardware on");
    AdbShell shell = new AdbShell(vm, null);
    expect("ok\n", new String(shell.run("apksim biometrics enroll"), StandardCharsets.UTF_8));
    expect(1, vm.call(reader, "hasEnrolledFingerprints", "()Z"));
    for (int mask : List.of(WEAK, STRONG, CREDENTIAL, STRONG | CREDENTIAL))
      expect(0, vm.call(manager, "canAuthenticate", "(I)I", mask));
    // androidx.biometric asks for Identity Check alone to find out whether it is on.
    expect(20, vm.call(manager, "canAuthenticate", "(I)I", IDENTITY_CHECK));
    expect(0, vm.call(manager, "canAuthenticate", "(I)I", IDENTITY_CHECK | STRONG));
    // The type a device throws, and the only one androidx.biometric catches when it asks for a new bit.
    try { vm.call(manager, "canAuthenticate", "(I)I", 0x100000); throw new AssertionError("unknown authenticator accepted"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
    ask(IDENTITY_CHECK, null);
    events("error 20");
    expect(1, vm.call(guard, "isKeyguardSecure", "()Z"));
    expect("Use fingerprint", vm.call(labels, "getButtonLabel", "()Ljava/lang/CharSequence;"));
    expect("Touch the fingerprint sensor", vm.call(labels, "getPromptMessage", "()Ljava/lang/CharSequence;"));
    Object token = vm.construct(PROMPT + "$CryptoObject;", "(Ljavax/crypto/Mac;)V", javax.crypto.Mac.getInstance("HmacSHA256"));
    try { ask(WEAK, token); throw new AssertionError("weak crypto request accepted"); }
    catch (Vm.Thrown e) { if (!vm.isInstance(e.value, "Ljava/lang/IllegalArgumentException;")) throw e; }
    Obj done = ask(STRONG, token);
    command("nomatch");
    events("failed");
    expect("enrolled; prompt showing: Unlock", app.command("biometrics"));
    command("match");
    events("success 2");
    expect(true, app.command("biometrics match").startsWith("error:"));
    Obj signal = ask(0, null);
    vm.call(done, "cancel", "()V");
    vm.call(signal, "cancel", "()V");
    events("error 5");
    ask(WEAK, null);
    command("negative");
    events("click -2");
    ask(CREDENTIAL, null);
    expect(true, app.command("biometrics match").startsWith("error:"));
    command("credential");
    events("success 1");
    ask(0, null);
    command("cancel");
    events("error 10");
    ask(0, null);
    command("error 3");
    events("error 3");
    ask(0, null);
    command("lockout");
    events("error 7");
    expect(7, vm.call(manager, "canAuthenticate", "()I"));
    now += 30_000;
    expect(0, vm.call(manager, "canAuthenticate", "()I"));
    command("lockout permanent");
    expect("enrolled; locked out", app.command("biometrics status"));
    ask(0, null);
    events("error 9");
    command("reset");
    expect(0, vm.call(manager, "canAuthenticate", "()I"));
    command("lockout permanent");
    ask(WEAK | CREDENTIAL, null);
    command("credential");
    events("success 1");
    Obj confirm = (Obj) vm.call(guard, "createConfirmDeviceCredentialIntent",
        "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)" + Intents.TYPE, "Unlock", "Confirm");
    Intents parsed = Intents.of(confirm);
    expect("android.app.action.CONFIRM_DEVICE_CREDENTIAL", parsed.action);
    expect("com.android.settings", parsed.packageName);
    expect("Unlock", parsed.extras().values.get("android.app.extra.TITLE"));
    expect("Confirm", parsed.extras().values.get("android.app.extra.DESCRIPTION"));
    expect(true, Launches.system(parsed));
    Intents foreignConfirm = new Intents();
    foreignConfirm.action = "android.app.action.CONFIRM_DEVICE_CREDENTIAL";
    foreignConfirm.packageName = "com.example.other";
    expect(false, Launches.system(foreignConfirm));
    Intents scopedSettings = new Intents();
    scopedSettings.action = "android.settings.SETTINGS";
    scopedSettings.packageName = "com.android.settings";
    expect(false, Launches.system(scopedSettings));
    Launches.start(vm, app.stack.element().activity, confirm, 1);
    expect(1, app.pending.size());
    app.pending.clear();
    expect("ok", app.command("lock"));
    expect(1, vm.call(guard, "isDeviceLocked", "()Z"));
    expect("ok", app.command("unlock"));
    expect(0, vm.call(guard, "isDeviceLocked", "()Z"));
    List<String> forwarded = new ArrayList<>();
    Biometrics.of(vm).appendTo(forwarded);
    expect(List.of("--feature", Biometrics.FEATURE + "=true", "--biometrics", "enrolled"), forwarded);
    legacy(reader, vm.construct(FP + "$CryptoObject;", "(Ljavax/crypto/Mac;)V", javax.crypto.Mac.getInstance("HmacSHA256")));
    command("nomatch");
    command("match");
    events("failed", "finger");
    ask(0, null);
    legacy(reader, null);
    command("hardware off");
    events("error 5", "error 12");
    command("hardware on");
    command("auto");
    ask(0, null);
    events("success 2");
    forwarded.clear();
    Biometrics.of(vm).appendTo(forwarded);
    expect(List.of("--feature", Biometrics.FEATURE + "=true", "--biometrics", "auto"), forwarded);
    command("toggle");
    expect(0, vm.call(guard, "isDeviceSecure", "()Z"));
    command("enroll");
    ask(0, null);
    command("unenroll");
    events("error 11");
    new DeviceIdentity(List.of(), List.of(), null, "auto").initialize(vm);
    expect(1, vm.call(guard, "isDeviceSecure", "()Z"));
    ask(0, null);
    events("success 2");
  }

  public static void main(String[] args) throws Exception {
    new BiometricsTest().run();
    System.out.println("BiometricsTest: passed");
  }
}
