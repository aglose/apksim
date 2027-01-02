package dev.apksim.art;

import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.art.Vm.Obj;
import java.util.HashMap;
import java.util.Set;

/** Public fields of platform classes that also have behaviour. Beans.java has those that only carry values. */
final class DataFields {
  private static final Set<String> TYPES = Set.of(TextLayouts.PAINT);

  static boolean handles(String owner) { return TYPES.contains(owner); }

  static Object get(FieldRef f, Obj receiver) {
    Object value = receiver.fields == null ? null : receiver.fields.get(f.name());
    if (value == null && f.name().equals("density") && f.owner().equals(TextLayouts.PAINT)) return Float.floatToIntBits(1);
    return value == null ? Vm.zero(f.type()) : value;
  }

  static void put(FieldRef f, Obj receiver, Object value) {
    synchronized (receiver) { if (receiver.fields == null) receiver.fields = new HashMap<>(); }
    receiver.fields.put(f.name(), Vm.reference(f.type()) ? Vm.ref(value) : value);
  }
}
