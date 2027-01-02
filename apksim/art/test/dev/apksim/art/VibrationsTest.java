package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/** Exercise the guest's motor on a controlled clock, with no host device. */
public final class VibrationsTest {
  private static final String EFFECT = "Landroid/os/VibrationEffect;", COMBINED = "Landroid/os/CombinedVibration;",
      LISTENER = "Landroid/os/Vibrator$OnVibratorStateChangedListener;", OBSERVE = "android.permission.ACCESS_VIBRATOR_STATE";
  private static long now = 1000;

  private static void check(boolean ok) { if (!ok) throw new AssertionError(); }

  private static void denied(Runnable action) {
    try { action.run(); throw new AssertionError("missing security check"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
  }

  private static Obj service(Vm vm, String name, String type) {
    Object app = vm.framework.app;
    Obj result = (Obj) vm.call(app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", name);
    check(vm.isInstance(result, type));
    check(vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(type)) == result);
    return result;
  }

  private static void step(Vm vm, Obj motor, long ms, int expected) {
    now += ms;
    vm.framework.tick();
    check(vm.call(motor, "isVibrating", "()Z").equals(expected));
  }

  public static void main(String[] args) throws Exception {
    var manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    vm.networkAllowed = vm.network = false;
    Framework app = vm.framework;
    app.manifest = manifest;
    app.clock = () -> now;
    app.launch("Landroid/app/Activity;");
    Obj motor = service(vm, "vibrator", Vibrations.VIBRATOR);
    Obj manager = service(vm, "vibrator_manager", Vibrations.MANAGER);
    check(motor.type.equals("Landroid/os/SystemVibrator;") && manager.type.equals("Landroid/os/SystemVibratorManager;"));
    check(vm.call(manager, "getDefaultVibrator", "()" + Vibrations.VIBRATOR) == motor);
    check(Arrays.equals((int[]) vm.call(manager, "getVibratorIds", "()[I"), new int[]{0}));
    check(vm.call(manager, "getVibrator", "(I)" + Vibrations.VIBRATOR, 0) == motor);
    Obj absent = (Obj) vm.call(manager, "getVibrator", "(I)" + Vibrations.VIBRATOR, 99);
    check(vm.call(absent, "hasVibrator", "()Z").equals(0));
    check(vm.call(motor, "hasVibrator", "()Z").equals(1));
    check(vm.call(motor, "hasAmplitudeControl", "()Z").equals(1));
    check(Arrays.equals((int[]) vm.call(motor, "areEffectsSupported", "([I)[I", new int[]{0, 1}), new int[]{2, 2}));
    check(Arrays.equals((boolean[]) vm.call(motor, "arePrimitivesSupported", "([I)[Z", new int[]{1}), new boolean[]{false}));
    denied(() -> vm.call(motor, "vibrate", "(J)V", 12L));
    denied(() -> vm.call(manager, "cancel", "()V"));
    denied(() -> vm.call(manager, "vibrate", "(" + COMBINED + ")V", (Object) null));
    List<Integer> events = new ArrayList<>();
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onVibratorStateChanged(Z)V"); }
      public Object call(Vm guest, String key, Object[] words) { events.add((int) words[1]); return null; }
    };
    String add = "(" + LISTENER + ")V";
    for (String permission : List.of("android.permission.VIBRATE", OBSERVE)) {
      manifest.startTag("uses-permission", Map.of("android:name", permission));
      manifest.endTag("uses-permission");
    }
    // Declaring a privileged permission in the app manifest is not enough.
    denied(() -> vm.call(motor, "isVibrating", "()Z"));
    denied(() -> vm.call(motor, "addVibratorStateListener", add, listener));
    app.context.permissions.special(OBSERVE, true);
    vm.call(motor, "addVibratorStateListener", add, listener);
    vm.call(motor, "addVibratorStateListener", add, listener);
    step(vm, motor, 0, 0);
    vm.call(motor, "vibrate", "(J)V", 20L);
    step(vm, motor, 19, 1);
    vm.call(absent, "cancel", "()V");
    check(vm.call(motor, "isVibrating", "()Z").equals(1));
    now++; // a delayed main queue must not extend a one-shot
    check(vm.call(motor, "isVibrating", "()Z").equals(0));
    step(vm, motor, 0, 0);
    check(events.equals(List.of(0, 1, 0)));

    Object wave = vm.callStatic(EFFECT, "createWaveform", "([J[II)" + EFFECT, new long[]{5, 8, 3}, new int[]{0, 128, 0}, 1);
    Object combined = vm.callStatic(COMBINED, "createParallel", "(" + EFFECT + ")" + COMBINED, wave);
    vm.call(manager, "vibrate", "(" + COMBINED + ")V", combined);
    step(vm, motor, 4, 0);
    step(vm, motor, 1, 1);
    step(vm, motor, 8, 0);
    step(vm, motor, 11003, 1);
    vm.call(motor, "cancel", "()V");
    step(vm, motor, 100, 0);
    check(events.equals(List.of(0, 1, 0, 1, 0, 1, 0)));
    vm.call(motor, "removeVibratorStateListener", add, listener);

    Object pulse = vm.callStatic(EFFECT, "createOneShot", "(JI)" + EFFECT, 30L, -1);
    vm.call(motor, "vibrate", "(" + EFFECT + ")V", pulse);
    step(vm, motor, 10, 1);
    Object repeat = vm.callStatic(EFFECT, "createRepeatingEffect", "(" + EFFECT + ")" + EFFECT, pulse);
    vm.call(motor, "vibrate", "(" + EFFECT + ")V", repeat);
    step(vm, motor, 1000, 1);
    vm.call(manager, "cancel", "()V");
    step(vm, motor, 0, 0);
    check(events.size() == 7);

    Object click = vm.callStatic(EFFECT, "createPredefined", "(I)" + EFFECT, 1);
    vm.call(motor, "vibrate", "(" + EFFECT + "Landroid/os/VibrationAttributes;)V", click, null);
    step(vm, motor, 0, 1);
    step(vm, motor, 10, 0);
    step(vm, motor, 30, 1);
    step(vm, motor, 10, 0);
    // A combination targeting an absent ID cannot address the default vibrator.
    String parallel = "Landroid/os/CombinedVibration$ParallelCombination;";
    Object builder = vm.callStatic(COMBINED, "startParallel", "()" + parallel);
    vm.call(builder, "addVibrator", "(I" + EFFECT + ")" + parallel, 0, repeat);
    vm.call(manager, "vibrate", "(" + COMBINED + ")V", vm.call(builder, "combine", "()" + COMBINED));
    step(vm, motor, 0, 0);

    // An executor may hold deliveries across a removal or permission change.
    List<Object> queued = new ArrayList<>();
    Obj executor = new Obj("Ljava/util/concurrent/Executor;");
    executor.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("execute(Ljava/lang/Runnable;)V"); }
      public Object call(Vm guest, String key, Object[] words) { queued.add(words[1]); return null; }
    };
    vm.call(motor, "addVibratorStateListener", "(Ljava/util/concurrent/Executor;" + LISTENER + ")V", executor, listener);
    vm.call(motor, "vibrate", "([JI)V", new long[]{0, 20}, 0);
    step(vm, motor, 0, 1);
    check(queued.size() == 2);
    vm.call(queued.get(0), "run", "()V");
    app.context.permissions.special(OBSERVE, false);
    vm.call(queued.get(1), "run", "()V");
    check(events.size() == 8 && events.get(7) == 0);
    app.context.permissions.special(OBSERVE, true);
    vm.call(motor, "removeVibratorStateListener", add, listener);
    vm.call(queued.get(1), "run", "()V");
    check(events.size() == 8);

    for (String profile : List.of("tv", "desktop", "auto", "tablet", "watch", "foldable", "phone")) {
      check(app.command("device " + profile).equals("ok"));
      int available = List.of("phone", "foldable", "watch").contains(profile) ? 1 : 0;
      check(vm.call(motor, "hasVibrator", "()Z").equals(available));
      step(vm, motor, 1, 0);
      vm.call(motor, "vibrate", "(J)V", 10L);
      step(vm, motor, 0, available);
      step(vm, motor, 10, 0);
    }
    Widget root = app.windows.top().root;
    check(root.performHapticFeedback(0));
    step(vm, motor, 1, 1);
    step(vm, motor, 30, 0);
    root.setHapticFeedbackEnabled(false);
    check(!root.performHapticFeedback(0));
    check(root.performHapticFeedback(0, 1));
    DeviceSettings.putAll(vm, Map.of("system.haptic_feedback_enabled", "0"));
    check(!root.performHapticFeedback(0, 1));
    System.out.println("ART vibrator profiles, permissions, effects, timing, cancellation, listeners and view feedback passed");
  }
}
