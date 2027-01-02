package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/** One simulated strong reader per guest. Enrollment also sets up a secure screen lock. */
final class Biometrics {
  static final String FEATURE = "android.hardware.fingerprint";
  static final String MANAGER = "Landroid/hardware/biometrics/BiometricManager;";
  static final String STRINGS = "Landroid/hardware/biometrics/BiometricManager$Strings;";
  static final String KEYGUARD = "Landroid/app/KeyguardManager;";
  static final String FINGERPRINT = "Landroid/hardware/fingerprint/FingerprintManager;";
  static final String REQUEST = "Lcom/android/internal/BiometricRequest;";
  private static final int STRONG = 0xf, WEAK = 0xff, CREDENTIAL = 0x8000, IDENTITY_CHECK = 0x10000;
  private static final int CANCELED = 5, LOCKOUT = 7, PERMANENT = 9, USER_CANCELED = 10,
      NONE_ENROLLED = 11, NO_HARDWARE = 12, NO_CREDENTIAL = 14, IDENTITY_CHECK_NOT_ACTIVE = 20;
  private record Request(long id, Obj callback, String title, int allowed, Object negative) {}

  private final Vm vm;
  private boolean enrolled, automatic;
  private long lockedUntil, nextId;
  private Request pending;

  private Biometrics(Vm vm) { this.vm = vm; }
  static Biometrics of(Vm vm) { return vm.state(Biometrics.class, Biometrics::new); }

  /** Whether the lock screen has a PIN. */
  synchronized boolean secure() { return enrolled; }

  private boolean hardware() { return Packages.hasFeature(vm, FEATURE); }

  private void permission(boolean legacy) {
    var context = vm.framework.context;
    if (context.permission("android.permission.USE_BIOMETRIC") != 0 &&
        !(legacy && context.permission("android.permission.USE_FINGERPRINT") == 0))
      throw new Vm.Thrown(new SecurityException("Requires android.permission.USE_BIOMETRIC"));
  }

  /**
   * What a caller allows. Identity Check, which a user turns on for unfamiliar places, is never on here: alone it stays, and
   * is refused as not active, and beside others it asks for nothing.
   */
  private static int authenticators(int mask) {
    if (mask == IDENTITY_CHECK) return mask;
    mask &= ~IDENTITY_CHECK;
    int biometric = mask & ~CREDENTIAL;
    if (mask == 0 || biometric != 0 && biometric != STRONG && biometric != WEAK)
      throw new Vm.Thrown(new SecurityException("Invalid authenticator configuration"));
    return mask;
  }

  private int availability(int allowed) {
    if (allowed == IDENTITY_CHECK) return IDENTITY_CHECK_NOT_ACTIVE;
    if ((allowed & CREDENTIAL) != 0) return enrolled ? 0 : NONE_ENROLLED;
    if (!hardware()) return NO_HARDWARE;
    if (!enrolled) return NONE_ENROLLED;
    if (lockedUntil == Long.MAX_VALUE) return PERMANENT;
    return lockedUntil > vm.framework.now() ? LOCKOUT : 0;
  }

  synchronized Object call(String method, Obj self, Object[] a) {
    switch (method) {
      case "canAuthenticate()I", "canAuthenticate(I)I" -> {
        permission(false);
        return availability(a.length == 0 ? WEAK : authenticators((int) a[0]));
      }
      case "getStrings(I)" + STRINGS -> {
        permission(false);
        Obj strings = vm.allocate(STRINGS);
        strings.data = authenticators((int) a[0]);
        return strings;
      }
      case "getButtonLabel()Ljava/lang/CharSequence;", "getPromptMessage()Ljava/lang/CharSequence;",
           "getSettingName()Ljava/lang/CharSequence;" -> {
        permission(false);
        int allowed = (int) self.data;
        boolean credential = (allowed & CREDENTIAL) != 0;
        boolean finger = (allowed & WEAK) != 0 && hardware();
        if (method.startsWith("getSettingName"))
          return finger ? credential ? "Fingerprint or screen lock" : "Fingerprint" : credential ? "Screen lock" : null;
        if (availability(allowed) != 0) return null;
        if (method.startsWith("getButtonLabel"))
          return finger && availability(WEAK) == 0 ? "Use fingerprint" : "Use screen lock";
        return finger && availability(WEAK) == 0 ? credential ? "Use fingerprint or screen lock" : "Touch the fingerprint sensor"
            : "Use screen lock";
      }
      case "isDeviceSecure()Z", "isKeyguardSecure()Z" -> { return enrolled ? 1 : 0; }
      case "isKeyguardLocked()Z", "inKeyguardRestrictedInputMode()Z" -> { return vm.framework.behind.locked ? 1 : 0; }
      case "isDeviceLocked()Z" -> { return enrolled && vm.framework.behind.locked ? 1 : 0; }
      case "requestDismissKeyguard(Landroid/app/Activity;Landroid/app/KeyguardManager$KeyguardDismissCallback;)V" -> {
        vm.framework.behind.dismiss((Obj) a[0], (Obj) a[1]);
        return null;
      }
      case "createConfirmDeviceCredentialIntent(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)" + Intents.TYPE -> {
        if (!enrolled) return null;
        Intents intent = new Intents();
        intent.action = "android.app.action.CONFIRM_DEVICE_CREDENTIAL";
        intent.packageName = "com.android.settings";
        intent.extras().values.put("android.app.extra.TITLE", a[0]);
        intent.extras().values.put("android.app.extra.DESCRIPTION", a[1]);
        return Intents.peer(intent);
      }
      default -> { return Platform.MISSING; }
    }
  }

  Object nativeCall(String key, Object[] a) {
    switch (key) {
      case "isHardwareDetected()Z", "hasEnrolledFingerprints()Z" -> {
        permission(true);
        synchronized (this) { return hardware() && (key.startsWith("is") || enrolled) ? 1 : 0; }
      }
      case "start(Ljava/lang/String;ILandroid/os/CancellationSignal;Ljava/lang/Runnable;Z)V" -> {
        permission((int) a[5] != 0);
        start((Obj) a[0], (String) Interpreter.identity(a[1]), authenticators((int) a[2]), a[3], a[4]);
        return null;
      }
      default -> throw new UnsupportedOperationException("biometrics " + key);
    }
  }

  // Deliver outside the state lock, in command order. Guest code uses its own executor or handler.
  private void start(Obj callback, String title, int allowed, Object cancel, Object negative) {
    long id;
    synchronized (this) {
      if (pending != null) error(CANCELED);
      id = ++nextId;
      pending = new Request(id, callback, title, allowed, negative);
      int status = availability(allowed);
      if (status != 0) error((allowed & CREDENTIAL) != 0 ? NO_CREDENTIAL : status);
      else if (automatic && (allowed & WEAK) != 0 && availability(WEAK) == 0) success(2);
      if (pending == null) return;
    }
    if (cancel != null) {
      // A signal can outlive its prompt. Do not retain the app's callback or cancel a newer request.
      Obj listener = Guest.callback("Landroid/os/CancellationSignal$OnCancelListener;", (name, args) -> {
        synchronized (this) { if (pending != null && pending.id == id) error(CANCELED); }
        return null;
      });
      vm.call(cancel, "setOnCancelListener", "(Landroid/os/CancellationSignal$OnCancelListener;)V", listener);
    }
  }

  private void success(int type) {
    Request r = pending;
    pending = null;
    if (type == 1) lockedUntil = 0;
    vm.framework.loopers.postMain(() -> vm.call(r.callback, "success", "(I)V", type));
  }

  private void error(int code) {
    Request r = pending;
    pending = null;
    String message = switch (code) {
      case 1 -> "Fingerprint reader unavailable";
      case 3 -> "Authentication timed out";
      case CANCELED, USER_CANCELED -> "Authentication canceled";
      case LOCKOUT, PERMANENT -> "Too many attempts";
      case NONE_ENROLLED -> "No fingerprints enrolled";
      case NO_HARDWARE -> "No fingerprint reader";
      case NO_CREDENTIAL -> "No PIN, pattern, or password set";
      default -> "Authentication error " + code;
    };
    vm.framework.loopers.postMain(() -> vm.call(r.callback, "error", "(ILjava/lang/String;)V", code, message));
  }

  synchronized void initial(String mode) {
    enrolled = true;
    automatic = mode.equals("auto");
  }

  synchronized String mode() { return automatic ? "auto" : enrolled ? "enrolled" : "none"; }

  synchronized void appendTo(List<String> args) {
    args.add("--feature");
    args.add(FEATURE + "=" + hardware());
    if (enrolled) { args.add("--biometrics"); args.add(mode()); }
  }

  synchronized String command(String arg) {
    Request r = pending;
    switch (arg) {
      case "", "status" -> {
        String status = !hardware() ? "no hardware" : enrolled ? "enrolled" : "not enrolled";
        if (availability(WEAK) == LOCKOUT || availability(WEAK) == PERMANENT) status += "; locked out";
        return status + (r == null ? "" : "; prompt showing: " + r.title.replaceAll("[\\r\\n]", " "));
      }
      case "enroll", "unenroll", "auto", "toggle" -> {
        boolean enable = arg.equals("toggle") ? !enrolled : !arg.equals("unenroll");
        if (enable && !hardware()) return "error: no fingerprint reader";
        enrolled = enable;
        automatic = enrolled && (automatic || arg.equals("auto"));
        if (!enrolled) {
          lockedUntil = 0;
          if (r != null) error((r.allowed & CREDENTIAL) != 0 ? NO_CREDENTIAL : NONE_ENROLLED);
        }
      }
      case "hardware on", "hardware off" -> {
        Packages.overrideFeature(vm, FEATURE + "=" + arg.endsWith("on"));
        if (!hardware() && r != null && (r.allowed & CREDENTIAL) == 0) error(NO_HARDWARE);
      }
      case "reset" -> lockedUntil = 0;
      case "lockout", "lockout permanent" -> {
        lockedUntil = arg.equals("lockout") ? vm.framework.now() + 30_000 : Long.MAX_VALUE;
        if (r != null && (r.allowed & CREDENTIAL) == 0) error(arg.equals("lockout") ? LOCKOUT : PERMANENT);
      }
      case "match", "nomatch", "credential", "negative", "cancel" -> {
        if (r == null) return "error: no biometric prompt is showing";
        if (arg.equals("cancel")) error(USER_CANCELED);
        else if (arg.equals("negative")) {
          if (r.negative == null) return "error: no negative button";
          pending = null;
          vm.framework.loopers.postMain(() -> vm.call(r.negative, "run", "()V"));
        } else if (arg.equals("credential")) {
          if ((r.allowed & CREDENTIAL) == 0) return "error: credential not allowed";
          success(1);
        } else {
          if ((r.allowed & WEAK) == 0 || availability(WEAK) != 0) return "error: fingerprint not available";
          if (arg.equals("match")) success(2);
          else vm.framework.loopers.postMain(() -> vm.call(r.callback, "failure", "()V"));
        }
      }
      default -> {
        if (!arg.matches("error (1|2|3|4|5|7|8|9|10|11|12|14|15|20|21)"))
          return "error: usage: biometrics [status|enroll|unenroll|toggle|auto|hardware on|hardware off|match|nomatch|credential|negative|cancel|error CODE|lockout [permanent]|reset]";
        if (r == null) return "error: no biometric prompt is showing";
        int code = Integer.parseInt(arg.substring(6));
        if (code == LOCKOUT || code == PERMANENT) lockedUntil = code == LOCKOUT ? vm.framework.now() + 30_000 : Long.MAX_VALUE;
        error(code);
      }
    }
    return "ok";
  }
}
