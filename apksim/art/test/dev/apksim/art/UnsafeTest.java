package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** sun.misc.Unsafe found by reflection, on the fields of an app's object and on arrays, as protobuf and Gson use it. */
public final class UnsafeTest {
  private static final String TYPE = GuestAtomics.TYPE, CLASS = "Ljava/lang/Class;", METHOD = "Ljava/lang/reflect/Method;", OBJECT = "Ljava/lang/Object;";

  private static void expect(Object expected, Object actual) {
    if (!expected.equals(actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = VmTest.vm();
    try (var threads = vm.threads) {
      Object params = Interpreter.newArray(vm, "[" + CLASS, 1);
      Interpreter.arrayPut(vm, params, 0, vm.classObject("Ljava/lang/reflect/Field;"));
      if (vm.call(vm.classObject(TYPE), "getMethod", "(Ljava/lang/String;[" + CLASS + ")" + METHOD, "objectFieldOffset", params) == null)
        throw new AssertionError("reflection does not list Unsafe");
      Obj theUnsafe = vm.atomics.singletonField();
      vm.call(theUnsafe, "setAccessible", "(Z)V", 1);
      Obj unsafe = (Obj) vm.call(theUnsafe, "get", "(" + OBJECT + ")" + OBJECT, (Object) null);
      Object bench = vm.call(unsafe, "allocateInstance", "(" + CLASS + ")" + OBJECT, vm.classObject("Lfixture/Bench;"));
      for (String[] f : new String[][]{{"i", "I", "Int"}, {"j", "J", "Long"}}) {
        Object field = vm.call(vm.classObject("Lfixture/Bench;"), "getDeclaredField", "(Ljava/lang/String;)Ljava/lang/reflect/Field;", f[0]);
        Object at = vm.call(unsafe, "objectFieldOffset", "(Ljava/lang/reflect/Field;)J", field);
        Object value = f[1].equals("I") ? (Object) 41 : (Object) 41L;
        vm.call(unsafe, "put" + f[2], "(" + OBJECT + "J" + f[1] + ")V", bench, at, value);
        expect(value, vm.call(unsafe, "get" + f[2], "(" + OBJECT + "J)" + f[1], bench, at));
      }
      byte[] bytes = {1, 2, 3, 4, 5, 6, 7, 8, 9};
      long base = (int) vm.call(unsafe, "arrayBaseOffset", "(" + CLASS + ")I", vm.classObject("[B"));
      expect(2, vm.call(unsafe, "getByte", "(" + OBJECT + "J)B", bytes, base + 1));
      expect(java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.nativeOrder()).getLong(1), vm.call(unsafe, "getLong", "(" + OBJECT + "J)J", bytes, base + 1));
      try {
        vm.call(unsafe, "getByte", "(" + OBJECT + "J)B", bytes, base + 9);
        throw new AssertionError("read past the end of an array");
      } catch (Vm.Thrown | ArrayIndexOutOfBoundsException expected) { }
    }
    System.out.println("unsafe checks passed");
  }
}
