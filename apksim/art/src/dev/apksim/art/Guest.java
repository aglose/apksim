package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Small bridges from host code to guest objects. */
final class Guest {
  private Guest() {}

  interface Call { Object call(String name, Object[] args); }

  /** A guest object of an interface type whose methods run host code. Arguments come without the receiver. */
  static Obj callback(String type, Call code) {
    Obj out = new Obj(type);
    out.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return !key.startsWith("hashCode()") && !key.startsWith("equals(") && !key.startsWith("toString()"); }
      @Override public Object call(Vm vm, String key, Object[] words) {
        return code.call(key.substring(0, key.indexOf('(')), java.util.Arrays.copyOfRange(words, 1, words.length));
      }
    };
    return out;
  }
  static boolean equal(Vm vm, Object a, Object b) {
    if (a == b) return true;
    return a != null && b != null && (int) vm.call(a, "equals", "(Ljava/lang/Object;)Z", b) != 0;
  }
  private static Object value(Object o) { return o instanceof Obj b && b.type.startsWith("Ljava/lang/") ? b.data : o; }
  static Boolean flag(Object o) { return value(o) instanceof Boolean b ? b : null; }
  static Number number(Object o) { return value(o) instanceof Number n ? n : null; }

  /** Run on a guest thread of its own, as android.widget.Filter does. */
  static void thread(Vm vm, Runnable body) {
    Obj t = vm.allocate("Ljava/lang/Thread;");
    vm.call(t, "<init>", "(Ljava/lang/Runnable;)V", Loopers.task(body));
    vm.call(t, "start", "()V");
  }
  /** A context with a theme laid over another's. */
  static Obj themed(Vm vm, Obj context, int style) {
    if (style == 0) return context;
    Obj out = vm.allocate(Contexts.THEMED);
    vm.call(out, "<init>", "(Landroid/content/Context;I)V", context, style);
    return out;
  }
  static Object service(Vm vm, Object context, String name) { return vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", name); }
  /** A guest array of objects. */
  static Object array(Vm vm, String type, Object[] items) {
    Object out = Interpreter.newArray(vm, "[" + type, items.length);
    for (int i = 0; i < items.length; i++) Interpreter.arrayPut(vm, out, i, items[i]);
    return out;
  }
}
