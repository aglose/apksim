package dev.apksim.art;

import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.Method;

/** Java code that guest calls reach answers and fails alike on its first calls, by reflection, and on later ones, by a handle. */
public final class HostCodeTest {
  public static int half(int n) {
    if (n % 2 != 0) throw new ArithmeticException("odd " + n);
    return n / 2;
  }

  private static HostCode of(Class<?> type, String name, Class<?>... params) throws Exception {
    Method m = type.getMethod(name, params);
    return new HostCode(m, MethodHandles.publicLookup().unreflect(m));
  }

  private static void fails(Class<? extends Throwable> want, HostCode code, Object... args) {
    Object result;
    try { result = code.call(args); }
    catch (Throwable t) {
      if (t.getClass() != want) throw new AssertionError("expected " + want, t);
      return;
    }
    throw new AssertionError(want + " expected, got " + result);
  }

  private static void expect(Object want, Object got) { if (!want.equals(got)) throw new AssertionError("expected " + want + ", got " + got); }

  public static void main(String[] args) throws Throwable {
    HostCode half = of(HostCodeTest.class, "half", int.class), at = of(String.class, "charAt", int.class);
    for (int i = 0; i < 400; i++) {
      expect(i, half.call(new Object[]{2 * i}));
      fails(ArithmeticException.class, half, 2 * i + 1);
      expect('b', at.call(new Object[]{"abc", 1}));
      fails(StringIndexOutOfBoundsException.class, at, "abc", 3);
    }
    // What the arguments alone rule out is told as a handle tells it, on the very first call too.
    fails(ClassCastException.class, of(String.class, "charAt", int.class), new StringBuilder("abc"), 1);
    fails(NullPointerException.class, of(String.class, "charAt", int.class), null, 1);
    // A public method that a class nobody can name declares.
    MethodHandle length = MethodHandles.publicLookup().findVirtual(StringBuilder.class, "length", java.lang.invoke.MethodType.methodType(int.class));
    HostCode inherited = new HostCode(StringBuilder.class.getMethod("length"), length);
    for (int i = 0; i < 300; i++) expect(3, inherited.call(new Object[]{new StringBuilder("abc")}));
    var made = String.class.getConstructor(char[].class);
    HostCode string = new HostCode(made, MethodHandles.publicLookup().unreflectConstructor(made));
    for (int i = 0; i < 300; i++) expect("xy", string.call(new Object[]{new char[]{'x', 'y'}}));
    // An app's stack trace shows the method that failed and not how the engine called it.
    Vm vm = new Vm(java.util.List.of(), "fixture");
    for (HostCode fresh : new HostCode[]{of(HostCodeTest.class, "half", int.class), half}) try { fresh.call(new Object[]{1}); }
    catch (ArithmeticException e) {
      for (StackTraceElement frame : vm.stack.trace(e))
        if (frame.getClassName().contains(".reflect.")) throw new AssertionError(java.util.Arrays.toString(vm.stack.trace(e)));
      // Reflection that the app itself used stays.
      e.setStackTrace(new StackTraceElement[]{new StackTraceElement("java.lang.reflect.Method", "invoke", null, 1), new StackTraceElement("app.Main", "main", null, 1)});
      expect(2, vm.stack.trace(e).length);
    }
    System.out.println("host code checks passed");
  }
}
