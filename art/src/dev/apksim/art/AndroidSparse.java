package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Objects;

/** SparseArray keeps entries in ascending key order. indexOfValue compares references. */
final class AndroidSparse {
  private final ArrayList<Long> keys = new ArrayList<>();
  final ArrayList<Object> values = new ArrayList<>();

  static Object invoke(Vm vm, Obj self, String method, Object[] a) {
    if (method.equals("<init>()V") || method.equals("<init>(I)V")) {
      if (a.length != 0 && (int) a[0] < 0) throw new Vm.Thrown(new NegativeArraySizeException());
      self.data = new AndroidSparse();
      return null;
    }
    AndroidSparse sparse = (AndroidSparse) self.data;
    if (method.startsWith("clone()")) {
      Obj copy = vm.cloneObject(self);
      AndroidSparse own = new AndroidSparse();
      own.keys.addAll(sparse.keys);
      own.values.addAll(sparse.values);
      copy.data = own;
      return copy;
    }
    boolean flags = self.type.contains("Boolean");
    switch (method) {
      case "contentEquals(Landroid/util/SparseArray;)Z", "equals(Ljava/lang/Object;)Z" -> {
        if (method.startsWith("equals") && !flags) return Platform.MISSING; // identity
        return a[0] instanceof Obj o && o.data instanceof AndroidSparse other && other.keys.equals(sparse.keys) && other.values.equals(sparse.values) ? 1 : 0;
      }
      case "contentHashCode()I", "hashCode()I" -> {
        if (method.startsWith("hashCode") && !flags) return Platform.MISSING;
        int hash = method.startsWith("hashCode") ? sparse.keys.size() : 0;
        for (int i = 0; i < sparse.keys.size(); i++) hash = 31 * hash + sparse.keys.get(i).intValue() + Objects.hashCode(sparse.values.get(i)) * (flags ? 1 : 31);
        return hash;
      }
      case "toString()Ljava/lang/String;" -> {
        StringBuilder text = new StringBuilder("{");
        for (int i = 0; i < sparse.keys.size(); i++) {
          Object value = sparse.values.get(i);
          text.append(i == 0 ? "" : ", ").append(sparse.keys.get(i)).append('=')
              .append(flags ? value.equals(1) ? "true" : "false" : value == self ? "(this Map)" : vm.text(value));
        }
        return text.append('}').toString();
      }
      default -> { return sparse.call(method, a); }
    }
  }

  private Object call(String method, Object[] a) {
    long key = a.length > 0 && a[0] instanceof Number n ? n.longValue() : 0;
    int i = Collections.binarySearch(keys, key);
    switch (method) {
      case "get(J)Ljava/lang/Object;", "get(JLjava/lang/Object;)Ljava/lang/Object;",
           "get(I)Ljava/lang/Object;", "get(ILjava/lang/Object;)Ljava/lang/Object;" -> {
        return i >= 0 ? values.get(i) : a.length == 2 ? a[1] : null;
      }
      case "get(I)J", "get(IJ)J" -> {
        return i >= 0 ? values.get(i) : a.length == 2 ? a[1] : 0L;
      }
      case "get(I)Z", "get(IZ)Z", "get(I)I", "get(II)I" -> {
        return i >= 0 ? values.get(i) : a.length == 2 ? a[1] : 0;
      }
      case "indexOfValue(J)I", "indexOfValue(Z)I", "indexOfValue(I)I" -> { return values.indexOf(a[0]); }
      case "size()I" -> { return keys.size(); }
      case "contains(J)Z", "contains(I)Z" -> { return i >= 0 ? 1 : 0; }
      case "indexOfKey(J)I", "indexOfKey(I)I" -> { return i; }
      case "indexOfValue(Ljava/lang/Object;)I" -> {
        for (int j = 0; j < values.size(); j++) if (values.get(j) == a[0]) return j;
        return -1;
      }
      case "keyAt(I)I" -> { return keys.get((int) a[0]).intValue(); }
      case "keyAt(I)J" -> { return keys.get((int) a[0]); }
      case "valueAt(I)J", "valueAt(I)Z", "valueAt(I)I", "valueAt(I)Ljava/lang/Object;" -> { return values.get((int) a[0]); }
      case "setValueAt(IJ)V", "setValueAt(IZ)V", "setValueAt(II)V", "setValueAt(ILjava/lang/Object;)V" -> values.set((int) a[0], a[1]);
      case "put(IJ)V", "append(IJ)V", "put(IZ)V", "append(IZ)V", "put(II)V", "append(II)V",
           "set(ILjava/lang/Object;)V", "put(JLjava/lang/Object;)V", "append(JLjava/lang/Object;)V",
           "put(ILjava/lang/Object;)V", "append(ILjava/lang/Object;)V" -> {
        if (i >= 0) values.set(i, a[1]);
        else { keys.add(~i, key); values.add(~i, a[1]); }
      }
      case "delete(J)V", "remove(J)V", "delete(I)V", "remove(I)V" -> {
        if (i >= 0) { keys.remove(i); values.remove(i); }
      }
      case "removeAt(I)V" -> { keys.remove((int) a[0]); values.remove((int) a[0]); }
      case "removeAtRange(II)V" -> {
        int from = (int) a[0], to = Math.min(keys.size(), from + (int) a[1]);
        keys.subList(from, to).clear();
        values.subList(from, to).clear();
      }
      case "clear()V" -> { keys.clear(); values.clear(); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
