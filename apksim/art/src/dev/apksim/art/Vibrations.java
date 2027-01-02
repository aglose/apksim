package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.IdentityHashMap;
import java.util.Map;
import java.util.Objects;

/** One on/off motor per guest. As in the default engine, only the logical default
 * vibrator exists. There are no individually addressable motors or host haptics. */
final class Vibrations {
  static final String VIBRATOR = "Landroid/os/Vibrator;", MANAGER = "Landroid/os/VibratorManager;";
  private static final String SYSTEM = "Landroid/os/SystemVibrator;", SERVICE = "Landroid/os/SystemVibratorManager;",
      NONE = "Landroid/os/NullVibrator;", LISTENER = "Landroid/os/Vibrator$OnVibratorStateChangedListener;",
      EFFECT = "Landroid/os/VibrationEffect;", COMBINED = "Landroid/os/CombinedVibration;",
      ATTR = "Landroid/os/VibrationAttributes;", AUDIO = "Landroid/media/AudioAttributes;";
  private static final String VIBRATE = "android.permission.VIBRATE", OBSERVE = "android.permission.ACCESS_VIBRATOR_STATE";

  // Concrete implementations and the privileged listener are absent from the public SDK.
  static void register(Map<String, Hierarchy.Type> types) {
    types.put(SYSTEM, new Hierarchy.Type(VIBRATOR, new String[0], "f", new String[0]));
    types.put(SERVICE, new Hierarchy.Type(MANAGER, new String[0], "f", new String[0]));
    types.put(NONE, new Hierarchy.Type(VIBRATOR, new String[0], "f", new String[0]));
    types.put(LISTENER, new Hierarchy.Type(null, new String[0], "ia", new String[0]));
  }

  static String implementation(String type) {
    return switch (type) {
      case VIBRATOR -> SYSTEM;
      case MANAGER -> SERVICE;
      default -> type;
    };
  }

  private static boolean present(Vm vm) {
    return switch (vm.framework.profile.kind()) {
      case "phone", "foldable", "watch" -> true;
      default -> false;
    };
  }

  private final Vm vm;
  private final Map<Object, Registration> listeners = new IdentityHashMap<>();
  private boolean vibrating;
  private Playback playing;

  private Vibrations(Vm vm) { this.vm = vm; }
  private static Vibrations of(Vm vm) { return vm.state(Vibrations.class, Vibrations::new); }
  static void deviceChanged(Vm vm) { if (!present(vm)) of(vm).play(null); }

  // A view may request system feedback without the app's VIBRATE permission.
  static boolean haptic(Vm vm, int feedback) {
    if (!present(vm) || "0".equals(DeviceSettings.snapshot(vm).get("system.haptic_feedback_enabled"))) return false;
    int duration = switch (feedback) {
      case 0, 17, 25 -> 20; // long press, reject, drag start
      case 1, 3, 6, 12, 13, 16, 21, 22, 23, 24 -> 10;
      case 4, 7, 8, 9, 26, 27 -> 5;
      default -> 0;
    };
    if (duration == 0) return false;
    of(vm).play(new long[]{-1, duration});
    return true;
  }

  private void require(String permission) {
    if (vm.framework.context.permission(permission) != 0) throw new Vm.Thrown(new SecurityException("requires " + permission));
  }

  private record Registration(Object listener, Object executor) {}

  private synchronized boolean valid(Registration r) {
    return listeners.get(r.listener) == r && vm.framework.context.permission(OBSERVE) == 0;
  }

  // Queue in state-change order. An executor can run guest code synchronously, so
  // never call it under the motor lock. Recheck registration and permission at delivery.
  private void deliver(Registration r, boolean on) {
    vm.framework.loopers.postMain(() -> {
      if (!valid(r)) return;
      Runnable callback = () -> {
        if (valid(r)) vm.call(r.listener, "onVibratorStateChanged", "(Z)V", on ? 1 : 0);
      };
      if (r.executor == null) callback.run();
      else Tasks.execute(vm, r.executor, callback);
    });
  }

  private synchronized void listen(Object listener, Object executor, boolean remove) {
    Objects.requireNonNull(listener);
    if (remove) listeners.remove(listener);
    else if (!listeners.containsKey(listener)) {
      Registration r = new Registration(listener, executor);
      boolean on = active();
      listeners.put(listener, r);
      deliver(r, on);
    }
  }

  private void state(boolean on) {
    if (on == vibrating) return;
    vibrating = on;
    for (var r : listeners.values()) deliver(r, on);
  }

  // motorPattern() supplies signed durations and a repeat index. Compute absolute
  // boundaries once so a stalled queue can jump directly into the right cycle.
  private final class Playback {
    final long start = vm.framework.now();
    final long[] steps, ends;
    final long repeat, duration;
    final Obj timer = Tasks.of(this::advance);
    long next;

    Playback(long[] steps) {
      this.steps = steps;
      ends = new long[steps.length];
      for (int i = 1; i < steps.length; i++) {
        long ms = Math.abs(steps[i]);
        ends[i] = ends[i - 1] + Math.min(ms, Long.MAX_VALUE - ends[i - 1]);
      }
      duration = ends[steps.length - 1];
      repeat = steps[0] > 0 && steps[0] < steps.length ? ends[(int) steps[0] - 1] : duration;
    }

    void advance() {
      synchronized (Vibrations.this) {
        if (playing != this) return;
        long elapsed = vm.framework.now() - start;
        // A concurrent state query may have advanced a timer that was already dequeued.
        if (elapsed < next) return;
        long at = elapsed;
        if (at >= duration) {
          if (repeat == duration) {
            playing = null;
            state(false);
            return;
          }
          at = repeat + (at - repeat) % (duration - repeat);
        }
        int low = 1, high = ends.length - 1;
        while (low < high) {
          int mid = (low + high) >>> 1;
          if (ends[mid] <= at) low = mid + 1;
          else high = mid;
        }
        state(steps[low] > 0);
        long delay = ends[low] - at;
        next = elapsed + delay;
        // A single repeating pulse stays on until cancelled. It needs no timer.
        if (at >= repeat && ends[low - 1] == repeat && ends[low] == duration) next = Long.MAX_VALUE;
        else vm.framework.loopers.post(timer, timer, delay);
      }
    }
  }

  private synchronized void play(long[] steps) {
    if (playing != null) vm.framework.loopers.remove(playing.timer, playing.timer);
    playing = steps == null || !present(vm) ? null : new Playback(steps);
    if (playing == null) state(false);
    else playing.advance();
  }

  private synchronized boolean active() {
    // Querying from a worker or a blocked main thread must still see expiry.
    if (playing != null && vm.framework.now() - playing.start >= playing.next) {
      vm.framework.loopers.remove(playing.timer, playing.timer);
      playing.advance();
    }
    return vibrating;
  }

  private void effect(Object effect) {
    long[] steps = (long[]) vm.call(Objects.requireNonNull(effect), "motorPattern", "()[J");
    if (steps != null) play(steps);
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    Vibrations motor = of(vm);
    if (method.equals("cancel()V")) {
      motor.require(VIBRATE);
      if (!self.type.equals(NONE)) motor.play(null);
      return null;
    }
    if (owner.equals(MANAGER)) switch (method) {
      case "getDefaultVibrator()" + VIBRATOR -> { return vm.framework.context.instance(VIBRATOR); }
      case "getVibrator(I)" + VIBRATOR -> { return (int) a[0] == 0 && present(vm) ? vm.framework.context.instance(VIBRATOR) : vm.framework.context.instance(NONE); }
      case "getVibratorIds()[I" -> { return present(vm) ? new int[]{0} : new int[0]; }
      case "vibrate(" + COMBINED + ")V", "vibrate(" + COMBINED + ATTR + ")V" -> {
        motor.require(VIBRATE);
        Object effect = vm.call(Objects.requireNonNull(a[0]), "defaultEffect", "()" + EFFECT);
        if (effect != null) motor.effect(effect);
        return null;
      }
      default -> { return Platform.MISSING; }
    }
    boolean missing = self.type.equals(NONE);
    boolean activeMotor = !missing && present(vm);
    switch (method) {
      case "getId()I" -> { return -1; }
      case "hasVibrator()Z" -> { return activeMotor ? 1 : 0; }
      case "hasAmplitudeControl()Z", "areEnvelopeEffectsSupported()Z" -> { return activeMotor ? 1 : 0; }
      case "getFrequencyProfile()Landroid/os/vibrator/VibratorFrequencyProfile;" -> {
        return activeMotor ? vm.framework.context.instance("Landroid/os/vibrator/VibratorFrequencyProfile;") : null;
      }
      case "getEnvelopeEffectInfo()Landroid/os/vibrator/VibratorEnvelopeEffectInfo;" ->
          { return vm.framework.context.instance("Landroid/os/vibrator/VibratorEnvelopeEffectInfo;"); }
      case "getQFactor()F" -> { return Float.floatToRawIntBits(activeMotor ? 1.5f : Float.NaN); }
      case "getResonantFrequency()F" -> { return Float.floatToRawIntBits(activeMotor ? 150.0f : Float.NaN); }
      case "areEffectsSupported([I)[I" -> {
        int[] result = new int[((int[]) a[0]).length];
        Arrays.fill(result, 2); // no hardware effects, though some have fallback pulses
        return result;
      }
      case "areAllEffectsSupported([I)I" -> { return ((int[]) a[0]).length == 0 ? 1 : 2; }
      case "arePrimitivesSupported([I)[Z" -> { return new boolean[((int[]) a[0]).length]; }
      case "areAllPrimitivesSupported([I)Z" -> { return ((int[]) a[0]).length == 0 ? 1 : 0; }
      case "getPrimitiveDurations([I)[I" -> { return new int[((int[]) a[0]).length]; }
      case "isVibrating()Z" -> {
        motor.require(OBSERVE);
        return !missing && motor.active() ? 1 : 0;
      }
      case "addVibratorStateListener(" + LISTENER + ")V", "addVibratorStateListener(Ljava/util/concurrent/Executor;" + LISTENER + ")V",
           "removeVibratorStateListener(" + LISTENER + ")V" -> {
        motor.require(OBSERVE);
        if (!missing) motor.listen(a[a.length - 1], a.length == 2 ? Objects.requireNonNull(a[0]) : null, method.startsWith("remove"));
        return null;
      }
      case "vibrate(J)V", "vibrate(J" + AUDIO + ")V" -> {
        motor.require(VIBRATE);
        if (!missing && (long) a[0] > 0) motor.play(new long[]{-1, (long) a[0]});
      }
      case "vibrate([JI)V", "vibrate([JI" + AUDIO + ")V" -> {
        motor.require(VIBRATE);
        long[] times = (long[]) a[0];
        int repeat = (int) a[1];
        if (repeat < -1 || repeat >= times.length) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException(repeat));
        if (!missing) {
          long[] steps = new long[times.length + 1];
          steps[0] = repeat < 0 ? -1 : repeat + 1;
          boolean nonzero = false;
          for (int i = 0; i < times.length; i++) {
            long ms = times[i];
            if (ms < 0) return null;
            nonzero |= ms > 0;
            steps[i + 1] = i % 2 == 0 ? -ms : ms;
          }
          if (nonzero) motor.play(steps);
        }
      }
      case "vibrate(" + EFFECT + ")V", "vibrate(" + EFFECT + AUDIO + ")V", "vibrate(" + EFFECT + ATTR + ")V" -> {
        motor.require(VIBRATE);
        if (!missing) motor.effect(a[0]);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
