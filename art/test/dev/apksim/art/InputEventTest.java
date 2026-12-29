package dev.apksim.art;

import java.util.List;
import java.util.Objects;

/** Exercise input metadata through DEX dispatch, including UiAutomator's reflective display setter. */
public final class InputEventTest {
  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void setDisplay(Vm vm, Object event, int display) {
    String lookup = "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;";
    String invoke = "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;";
    Object type = vm.classObject(vm.type(event));
    Object set = vm.call(type, "getDeclaredMethod", lookup, "setDisplayId", new Object[]{vm.classObject("I")});
    Object get = vm.call(type, "getMethod", lookup, "getDisplayId", new Object[0]);
    vm.call(set, "invoke", invoke, event, new Object[]{display});
    expect(display, vm.call(vm.call(get, "invoke", invoke, event, new Object[0]), "intValue", "()I"));
    expect(display, vm.call(event, "getDisplayId", "()I"));
  }

  private static void motion(Vm vm) {
    String type = Motion.TYPE;
    int one = Float.floatToRawIntBits(1f), half = Float.floatToRawIntBits(.5f);
    Object down = vm.callStatic(type, "obtain", "(JJIFFI)" + type, 10L, 12L, 0, one, one, 0);
    expect(0, vm.call(down, "getDisplayId", "()I"));
    expect(0, vm.call(down, "getDeviceId", "()I"));
    expect(2, vm.call(down, "getSource", "()I"));
    setDisplay(vm, down, 0);

    String props = "Landroid/view/MotionEvent$PointerProperties;";
    String args = "(JJII[" + props + "[" + Motion.COORDS + "IIFFIIIIII)";
    Object event = vm.callStatic(type, "obtain", args + type, 10L, 13L, 2, 1,
        new Object[]{vm.construct(props)}, new Object[]{vm.construct(Motion.COORDS)}, 4, 1, half, one, 6, 3, 0x2002, 7, 8, 2);
    expect(7, vm.call(event, "getDisplayId", "()I"));
    setDisplay(vm, event, 9);
    vm.call(event, "setActionButton", "(I)V", 1);
    vm.call(event, "addBatch", "(JFFFFI)V", 14L, one, one, half, half, 0);
    for (String method : List.of("obtain", "obtainNoHistory")) {
      Object copy = vm.callStatic(type, method, "(" + type + ")" + type, event);
      expect(9, vm.call(copy, "getDisplayId", "()I"));
      expect(6, vm.call(copy, "getDeviceId", "()I"));
      expect(0x2002, vm.call(copy, "getSource", "()I"));
      expect(1, vm.call(copy, "getActionButton", "()I"));
      expect(2, vm.call(copy, "getClassification", "()I"));
      expect(half, vm.call(copy, "getXPrecision", "()F"));
      expect(one, vm.call(copy, "getYPrecision", "()F"));
      expect(method.equals("obtain") ? 1 : 0, vm.call(copy, "getHistorySize", "()I"));
      setDisplay(vm, copy, -1);
      expect(9, vm.call(event, "getDisplayId", "()I"));
    }
  }

  private static void keys(Vm vm) {
    String type = Keys.TYPE;
    Object key = vm.construct(type, "(JLjava/lang/String;II)V", 22L, "abc", 6, 8);
    expect(-1, vm.call(key, "getDisplayId", "()I"));
    expect(0x101, vm.call(key, "getSource", "()I"));
    setDisplay(vm, key, 5);
    for (Object copy : List.of(vm.construct(type, "(" + type + ")V", key),
        vm.callStatic(type, "obtain", "(" + type + ")" + type, key),
        vm.callStatic(type, "changeFlags", "(" + type + "I)" + type, key, 4),
        vm.callStatic(type, "changeTimeRepeat", "(" + type + "JI)" + type, key, 23L, 2))) {
      expect(6, vm.call(copy, "getDeviceId", "()I"));
      expect(5, vm.call(copy, "getDisplayId", "()I"));
      expect("abc", vm.call(copy, "getCharacters", "()Ljava/lang/String;"));
      setDisplay(vm, copy, 0);
      expect(5, vm.call(key, "getDisplayId", "()I"));
    }
    Object up = vm.callStatic(type, "changeAction", "(" + type + "I)" + type, key, 1);
    expect(null, vm.call(up, "getCharacters", "()Ljava/lang/String;"));
    expect(5, vm.call(up, "getDisplayId", "()I"));
    Object event = vm.callStatic(type, "obtain", "(JJIIIIIIIIILjava/lang/String;)" + type,
        12L, 30L, 0, 29, 1, 2, 3, 4, 8, 0x101, 7, null);
    expect(7, vm.call(event, "getDisplayId", "()I"));
    expect(4, vm.call(event, "getScanCode", "()I"));
    expect(30_000_000L, vm.call(event, "getEventTimeNanos", "()J"));
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.networkAllowed = vm.network = false;
      motion(vm);
      keys(vm);
    }
    System.out.println("input event checks passed");
  }
}
