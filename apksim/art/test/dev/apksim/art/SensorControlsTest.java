package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Drive the DEX SensorManager through the framework's real loopers and controlled clock. */
public final class SensorControlsTest {
  private static final String SENSOR = "Landroid/hardware/Sensor;", EVENT = "Landroid/hardware/SensorEvent;";
  private static final String LISTENER = "Landroid/hardware/SensorEventListener;";
  private static long now = 1000;

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void drain(Vm vm) {
    for (int i = 0; i < 100; i++) if (!vm.framework.loopers.dispatch(now)) return;
    throw new AssertionError("sensor failed to yield");
  }

  private static Object sensor(Vm vm, int type) {
    return vm.call(vm.framework.context.instance(SensorControls.MANAGER), "getDefaultSensor", "(I)" + SENSOR, type);
  }

  private static int feature(Vm vm, String name) {
    return (int) vm.call(vm.framework.context.instance(Packages.PM), "hasSystemFeature", "(Ljava/lang/String;)Z",
        "android.hardware.sensor." + name);
  }

  private static final class Samples implements Dynamic.Target {
    final Vm.Obj listener = new Vm.Obj("Landroid/hardware/SensorEventListener2;");
    final List<float[]> values = new ArrayList<>();
    final List<Integer> statuses = new ArrayList<>();
    final List<Long> times = new ArrayList<>();
    int accuracies, flushes;
    Samples() { listener.data = this; }

    public boolean matches(String key) { return key.startsWith("on"); }
    public Object call(Vm vm, String key, Object[] words) {
      if (key.startsWith("onSensorChanged")) {
        Object event = words[1];
        values.add((float[]) vm.get(DexFile.fieldRef(EVENT, "[F", "values"), event));
        statuses.add((int) vm.get(DexFile.fieldRef(EVENT, "I", "accuracy"), event));
        times.add((long) vm.get(DexFile.fieldRef(EVENT, "J", "timestamp"), event));
      } else if (key.startsWith("onAccuracyChanged")) accuracies++;
      else if (key.startsWith("onFlushCompleted")) flushes++;
      else throw new AssertionError(key);
      return null;
    }

    int register(Vm vm, Object sensor, int rate) {
      return (int) vm.call(vm.framework.context.instance(SensorControls.MANAGER), "registerListener",
          "(" + LISTENER + SENSOR + "I)Z", listener, sensor, rate);
    }
    void stop(Vm vm) {
      vm.call(vm.framework.context.instance(SensorControls.MANAGER), "unregisterListener", "(" + LISTENER + ")V", listener);
    }
  }

  private static void listenerLimit(Vm vm, Object manager) {
    // Two registrations by one listener consume one slot. Unregistering just one
    // of its sensors must not let another listener take that slot.
    Object light = sensor(vm, 5), proximity = sensor(vm, 8);
    List<Samples> all = new ArrayList<>();
    for (int i = 0; i < 128; i++) {
      Samples sample = new Samples();
      expect(1, sample.register(vm, light, 3));
      if (i == 0) expect(1, sample.register(vm, proximity, 3));
      all.add(sample);
    }
    vm.call(manager, "unregisterListener", "(" + LISTENER + SENSOR + ")V", all.get(0).listener, proximity);
    Samples extra = new Samples();
    try {
      extra.register(vm, light, 3);
      throw new AssertionError("accepted a 129th listener");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/IllegalStateException;")) throw t;
    }
    all.get(0).stop(vm);
    expect(1, extra.register(vm, light, 3));
    extra.stop(vm);
    for (Samples sample : all) sample.stop(vm);
    drain(vm);
    expect(List.of(), all.get(0).values);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.networkAllowed = vm.network = false;
      vm.framework.clock = () -> now;
      Object manager = vm.framework.context.instance(SensorControls.MANAGER);
      expect("Landroid/hardware/SystemSensorManager;", vm.type(manager));
      expect(true, vm.isInstance(manager, SensorControls.MANAGER));
      expect(18, vm.call(vm.call(manager, "getSensorList", "(I)Ljava/util/List;", -1), "size", "()I"));
      expect(1, feature(vm, "accelerometer"));
      expect(1, feature(vm, "stepcounter"));
      expect(null, sensor(vm, 19)); // present, permission withheld
      Object accel = sensor(vm, 1);
      int handle = (int) vm.call(accel, "getHandle", "()I");
      expect(accel, vm.call(manager, "getSensorByHandle", "(I)" + SENSOR, handle));
      expect(0, vm.call(accel, "getId", "()I"));
      expect(0, vm.call(sensor(vm, 2), "getId", "()I"));
      expect(false, vm.call(accel, "getHandle", "()I").equals(vm.call(sensor(vm, 2), "getHandle", "()I")));
      expect(1 | 2 | 8 | 128, vm.call(manager, "getSensors", "()I"));
      expect(10_000, vm.call(accel, "getMinDelay", "()I"));
      expect("android.sensor.accelerometer", vm.call(accel, "getStringType", "()Ljava/lang/String;"));
      expect(null, vm.call(manager, "getDefaultSensor", "(IZ)" + SENSOR, 1, 1));
      expect(1, vm.call(sensor(vm, 8), "isWakeUpSensor", "()Z"));
      Samples motion = new Samples();
      expect(0, motion.register(vm, accel, -1));
      expect(0, vm.call(manager, "registerListener", "(" + LISTENER + SENSOR + "II)Z", motion.listener, accel, 1, -1));
      try {
        motion.register(vm, accel, 0);
        throw new AssertionError("unpermitted high sampling rate");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof SecurityException) && !vm.type(t.value).equals("Ljava/lang/SecurityException;")) throw t;
      }
      expect(1, motion.register(vm, accel, 1));
      expect(0, motion.register(vm, accel, 3));
      drain(vm);
      expect(9.80665f, motion.values.get(0)[1]);
      expect("tilt 0.00 0.00 9.81", SensorControls.command(vm, "tilt 0 0"));
      now += 19;
      drain(vm);
      expect(1, motion.values.size());
      Vm.Obj queue = vm.framework.loopers.acquire(vm.framework.loopers.mainLooper());
      try {
        expect(null, vm.call(queue, "peekWhen", "()Ljava/lang/Long;"));
        vm.framework.loopers.postMain(() -> {}, 25);
        expect(now + 25, vm.call(queue, "peekWhen", "()Ljava/lang/Long;"));
        now++;
        expect(now, vm.call(queue, "peekWhen", "()Ljava/lang/Long;"));
      } finally {
        vm.call(queue, "release", "()V");
      }
      drain(vm);
      expect(9.80665f, motion.values.get(1)[2]);
      expect(20_000_000L, motion.times.get(1) - motion.times.get(0));
      expect(1, motion.accuracies);
      SensorControls.command(vm, "accel off");
      expect(0, feature(vm, "accelerometer"));
      expect(null, sensor(vm, 1));
      expect(null, vm.call(manager, "getSensorByHandle", "(I)" + SENSOR, handle));
      expect(1 | 8 | 128, vm.call(manager, "getSensors", "()I"));
      now += 40;
      drain(vm);
      expect(2, motion.values.size());
      SensorControls.command(vm, "accel on");
      expect(accel, sensor(vm, 1));
      drain(vm);
      expect(3, motion.values.size());
      motion.stop(vm);

      listenerLimit(vm, manager);
      Samples light = new Samples();
      expect(1, light.register(vm, sensor(vm, 5), 3));
      // Do not drain between registration and the commands. The first event
      // must still be the value at registration, then one per distinct change.
      for (String value : List.of("7", "7", "10")) SensorControls.command(vm, "light " + value);
      expect(1, vm.call(manager, "flush", "(" + LISTENER + ")Z", light.listener));
      drain(vm);
      expect(1, light.flushes);
      expect(List.of(0f, 7f, 10f), light.values.stream().map(v -> v[0]).toList());
      light.stop(vm);
      SensorControls.command(vm, "light 30");
      drain(vm);
      expect(3, light.values.size());
      for (String invalid : List.of("light NaN", "accel 1 2", "shake -1", "steps -3", "worn no")) {
        if (!SensorControls.command(vm, invalid).startsWith("error:")) throw new AssertionError(invalid);
      }

      Path tests = Path.of("testapks/manifest-fixture/manifest-fixture-test.apk");
      vm.instrumentation = new InstrumentationApi(vm, tests, "en-US", Apk.read(tests).manifest(), Map.of());
      vm.framework.context.permissions.automate("android.permission.ACTIVITY_RECOGNITION", true);
      Samples steps = new Samples();
      expect(1, steps.register(vm, sensor(vm, 18), 3));
      drain(vm);
      expect(0, steps.values.size());
      expect("steps 3", SensorControls.command(vm, "steps +3"));
      drain(vm);
      expect(3, steps.values.size());
      steps.stop(vm);
      vm.framework.device("watch");
      SensorControls.deviceChanged(vm);
      expect(1, feature(vm, "heartrate"));
      expect(null, sensor(vm, 21));
      vm.framework.context.permissions.automate("android.permission.BODY_SENSORS", true);
      Samples pulse = new Samples();
      expect(1, pulse.register(vm, sensor(vm, 21), 3));
      drain(vm);
      expect(0, pulse.values.size()); // no reading yet
      expect("heart-rate 70.00", SensorControls.command(vm, "heart-rate 70"));
      expect("worn no", SensorControls.command(vm, "worn no"));
      drain(vm);
      expect(List.of(3, -1), pulse.statuses);
      expect(70f, pulse.values.get(0)[0]);
      pulse.stop(vm);
      if (!SensorControls.command(vm, "list").contains("heart-rate: no contact")) throw new AssertionError("watch");
      vm.framework.device("foldable");
      SensorControls.deviceChanged(vm);
      expect(1, feature(vm, "hinge_angle"));
      vm.framework.device("desktop");
      SensorControls.deviceChanged(vm);
      expect(0, feature(vm, "barometer"));
      expect(null, sensor(vm, 8));
      vm.framework.device("tv");
      SensorControls.deviceChanged(vm);
      expect(0, vm.call(manager, "getSensors", "()I"));
      expect(0, feature(vm, "heartrate"));
      expect(0, feature(vm, "accelerometer"));
      expect("sensors: 0, listeners: 0, events: 11", SensorControls.command(vm, ""));
    }
    System.out.println("sensor checks passed");
  }
}
