package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.autofill.AutofillValue: a text, a toggle, a list choice or a date. */
final class Autofills {
  static final String VALUE = "Landroid/view/autofill/AutofillValue;";
  private static final String[] KINDS = {"", "text", "toggle", "list", "date"};

  private Autofills() {}

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    for (int kind = 1; kind < KINDS.length; kind++) {
      String suffix = Character.toUpperCase(KINDS[kind].charAt(0)) + KINDS[kind].substring(1);
      if (name.equals("for" + suffix)) return kind == 1 && a[0] == null ? null : Beans.make(vm, VALUE, "kind", kind, KINDS[kind] + "Value", a[0]);
      if (name.equals("is" + suffix)) return (int) Beans.value(self, "kind", "I") == kind ? 1 : 0;
      if (name.equals("get" + suffix + "Value") && (int) Beans.value(self, "kind", "I") != kind)
        throw new Vm.Thrown(new IllegalStateException("value must be a " + KINDS[kind] + " value, not " + KINDS[(int) Beans.value(self, "kind", "I")]));
    }
    return Beans.call(vm, VALUE, method, self, a);
  }
}
