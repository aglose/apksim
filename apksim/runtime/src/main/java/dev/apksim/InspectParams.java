package dev.apksim;

import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.Comparator;

/**
 * `ui node`'s parameters of the composable call a layout node came from, where they can be had: Compose does not keep
 * a call's arguments, but a restartable function leaves a lambda that calls it again with the same ones
 * (RecomposeScopeImpl.block), and that lambda holds them as fields. Their names come from the call's source
 * information (its N(...) part, Compose compiler 2.2+), or from the fields' own names where the lambda is a class
 * (`$text`). The same reading as ui-tooling-data's findParameters, without needing that library in the app.
 */
final class InspectParams {
  private InspectParams() {}

  static void write(JsonOut j, InspectCalls.Tooling t, Object table, InspectCalls.Attr a) {
    InspectCalls.Entry e = a.pick;
    if (e == null) return;
    try {
      Object group = table == null || t.find == null || e.identity == null ? null : t.find.invoke(table, e.identity);
      Object scope = e.scope();
      InspectCalls.Parsed parsed = null;
      if (group != null) {
        Object info = t.sourceInfo.invokeExact(group);
        if (info instanceof String s) parsed = InspectCalls.parse(s);
        if (scope == null && t.data != null && t.scopeClass != null) {
          Object data = t.data.invokeExact(group);
          for (Object o : (Iterable<?>) data) {
            if (o != null && o.getClass() == t.scopeClass) scope = o;
          }
        }
      }
      if (scope == null) {
        j.kv("parametersNote", e.inline ? e.name + " is an inline composable: Compose keeps no arguments for it"
            : "Compose keeps no arguments for " + e.name + " (not restartable, or its group is gone)");
        return;
      }
      Field blockField = InspectCompose.field(scope.getClass(), "block");
      Object block = blockField == null ? null : blockField.get(scope);
      if (block == null) {
        j.kv("parametersNote", e.name + " has not been composed with a restart lambda yet (it read no state)");
        return;
      }
      ArrayList<Field> fields = new ArrayList<>();
      for (Field f : block.getClass().getDeclaredFields()) {
        if (Modifier.isStatic(f.getModifiers()) || f.getName().startsWith("$jacoco")) continue;
        f.setAccessible(true);
        fields.add(f);
      }
      j.kv("parametersOf", e.name);
      j.key("parameters").arr();
      boolean named = !fields.isEmpty() && fields.get(0).getName().startsWith("$");
      if (named) {
        for (Field f : fields) {
          String n = f.getName();
          if (n.startsWith("$$") || n.equals("$changed") || n.equals("$default") || n.startsWith("$changed") || n.startsWith("$this")) continue;
          param(j, n.substring(1), null, f.get(block));
        }
      } else {
        // A lambda made at the call site (D8's f$0, f$1...): the arguments in order, then the changed and default masks.
        fields.sort(Comparator.comparingInt(InspectParams::index));
        int first = 0;
        if (!fields.isEmpty() && block.getClass().getName().startsWith(fields.get(0).getType().getName() + "$")) first = 1;  // the receiver
        String[] names = parsed == null ? null : parsed.params;
        int count = names != null ? Math.min(names.length, fields.size() - first) : trailingInts(fields, first);
        for (int i = 0; i < count; i++) {
          Field f = fields.get(first + i);
          param(j, names != null ? names[i] : "p" + i, parsed != null && parsed.paramTypes != null ? parsed.paramTypes[i] : null, f.get(block));
        }
      }
      j.endArr();
    } catch (Throwable ex) {
      j.kv("parametersNote", "unavailable: " + ex);
    }
  }

  private static int index(Field f) {
    String n = f.getName();
    int dollar = n.lastIndexOf('$');
    try {
      return Integer.parseInt(n.substring(dollar + 1));
    } catch (NumberFormatException e) {
      return Integer.MAX_VALUE;
    }
  }

  /** Without names: every field before the trailing int masks. */
  private static int trailingInts(ArrayList<Field> fields, int first) {
    int end = fields.size();
    while (end > first && fields.get(end - 1).getType() == int.class) end--;
    return end - first;
  }

  private static void param(JsonOut j, String name, String type, Object value) {
    j.obj().kv("name", name);
    if (type != null) j.kv("type", type);
    j.kv("value", format(type, value));
    j.endObj();
  }

  /** A value class arrives as the number inside it: the common ones are written as Compose prints them. */
  private static String format(String type, Object v) {
    if (type != null && v instanceof Long l && type.equals("androidx.compose.ui.graphics.Color")) {
      // sRGB colours keep ARGB in the upper 32 bits; an unspecified colour is 16.
      if (l == 16L) return "Color.Unspecified";
      if ((l & 0x3fL) == 0) return InspectTree.color((int) (l >>> 32));
      return "Color(0x" + Long.toHexString(l) + ")";
    }
    if (type != null && v instanceof Float f && type.equals("androidx.compose.ui.unit.Dp")) return Float.isNaN(f) ? "Dp.Unspecified" : f + ".dp";
    return InspectCompose.value(v);
  }
}
