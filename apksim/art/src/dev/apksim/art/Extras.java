package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** The values of a Bundle, PersistableBundle or an intent's extras. Primitives are kept in their own boxes. */
final class Extras {
  static final String INTENT = Intents.TYPE;
  static final String BUNDLE = "Landroid/os/Bundle;";
  static final String PERSISTABLE = "Landroid/os/PersistableBundle;";
  static final String URI_BUILDER = GuestUri.BUILDER;
  static final String URI_TYPE = GuestUri.TYPE;
  private static final String S = "Ljava/lang/String;";
  final Map<String, Object> values = Collections.synchronizedMap(new HashMap<>());
  Object loader;

  static boolean bundle(String type) {
    return type.equals(BUNDLE) || type.equals(PERSISTABLE) || type.equals("Landroid/os/BaseBundle;");
  }

  static Extras of(Object bundle) { return (Extras) ((Obj) Objects.requireNonNull(Vm.ref(bundle))).data; }

  static Map<String, Object> values(Obj bundle) {
    return bundle == null ? Map.of() : Collections.unmodifiableMap(((Extras) bundle.data).values);
  }

  static Obj peer(Extras extras) {
    Obj result = new Obj(BUNDLE);
    result.data = extras;
    return result;
  }

  static Obj metadata(Map<String, Object> values) {
    if (values.isEmpty()) return null;
    Extras extras = new Extras();
    extras.values.putAll(values);
    return peer(extras);
  }

  /** Crossing an activity or process boundary takes a copy: nested bundles, lists and arrays are not shared. */
  Extras copy() {
    Extras dest = new Extras();
    dest.loader = loader;
    synchronized (values) { values.forEach((key, value) -> dest.values.put(key, copy(value))); }
    return dest;
  }

  static Object copy(Object value) {
    if (value instanceof Obj o && o.data instanceof Extras nested) {
      Obj result = new Obj(o.type);
      result.data = nested.copy();
      return result;
    }
    if (value instanceof Obj o && o.data instanceof Intents) return Intents.copy(o);
    if (Interpreter.identity(value) instanceof ArrayList<?> list) return new ArrayList<>(list);
    if (value instanceof byte[] b) return b.clone();
    if (value instanceof int[] b) return b.clone();
    if (value instanceof long[] b) return b.clone();
    return value;
  }

  /** What a register holds for a value of this type, as the object the guest would see it boxed in. */
  static Object box(Object word, String type) {
    if (word == null) return null;
    return switch (type) {
      case "I", "J" -> word;
      case "Z" -> (int) word != 0;
      case "B" -> (byte) (int) word;
      case "S" -> (short) (int) word;
      case "C" -> (char) (int) word;
      case "F" -> Float.intBitsToFloat((int) word);
      case "D" -> Double.longBitsToDouble((long) word);
      default -> Interpreter.identity(word);
    };
  }

  /** A boxed value as a register of this type, or null when it is of another type. */
  static Object unbox(Object value, String type) {
    return switch (type) {
      case "Z" -> value instanceof Boolean v ? v ? 1 : 0 : null;
      case "B" -> value instanceof Byte v ? (int) v : null;
      case "S" -> value instanceof Short v ? (int) v : null;
      case "C" -> value instanceof Character v ? (int) v : null;
      case "I" -> value instanceof Integer ? value : null;
      case "J" -> value instanceof Long ? value : null;
      case "F" -> value instanceof Float v ? Float.floatToRawIntBits(v) : null;
      case "D" -> value instanceof Double v ? Double.doubleToRawLongBits(v) : null;
      default -> null;
    };
  }

  /**
   * VALUE as the class that LOADER has of its name. The app and a plugin in its guest may each have a copy of a library's Parcelable,
   * and as on a phone it is the loader of the Bundle when a value is asked for that says whose it becomes. One that LOADER lacks stays.
   */
  private Object own(Vm vm, String key, Object value) {
    if (value == null || loader == null || vm.framework.guestPlugins == null) return value;
    Extras nested = value instanceof Obj o ? nested(o) : null;
    if (nested != null) nested.loader = loader; // for when it is asked itself
    if (nested != null || !foreign(vm, value, loader)) return value;
    Object own = Interpreter.identity(Parcels.again(vm, value, loader));
    synchronized (values) { if (values.get(key) == value) values.put(key, own); } // another thread may have put or removed one meanwhile
    return own;
  }

  static Extras nested(Obj o) { return o.data instanceof Extras e ? e : o.data instanceof Intents i ? i.extras : null; }

  /** Whether VALUE has something in it that is another loader's. It changes nothing: a list and its items may still be the sender's too. */
  private static boolean foreign(Vm vm, Object value, Object loader) {
    Object item = Interpreter.identity(value);
    if (item instanceof Object[] array) return !(item instanceof String[]) && foreign(vm, Arrays.asList(array), loader);
    if (item instanceof List<?> list) return Arrays.stream(list.toArray()).anyMatch(v -> foreign(vm, v, loader));
    if (item instanceof Map<?, ?> map) return foreign(vm, Arrays.asList(map.values().toArray()), loader);
    if (!(item instanceof Obj o)) return false;
    Extras nested = nested(o);
    if (nested != null) return nested.loader != loader && foreign(vm, nested.values, loader); // with this loader it makes its own when it is asked
    if (o.data instanceof AndroidSparse sparse) return foreign(vm, sparse.values, loader);
    return Parcels.foreign(vm, loader, o);
  }

  /** BUNDLE for a reader whose classes are LOADER's. Its own copy, as the other side may still have this one. */
  static Obj arrived(Obj bundle, Object loader) {
    if (of(bundle).loader == loader) return bundle;
    Obj own = (Obj) copy(bundle);
    of(own).loader = loader;
    return own;
  }

  /** The values for another bundle, which has a loader of its own. */
  Map<String, Object> all(Vm vm) {
    if (loader != null && vm.framework.guestPlugins != null) for (String key : new ArrayList<>(values.keySet())) own(vm, key, values.get(key));
    return values;
  }

  private static boolean matches(Vm vm, Object value, String type) {
    // A list of any kind and an array of a narrower type satisfy the erased signature on a phone too.
    return type.equals("Ljava/util/ArrayList;") ? Interpreter.identity(value) instanceof ArrayList<?> || vm.isInstance(value, type)
        : type.equals("Ljava/lang/CharSequence;") || !(value instanceof Obj) ? vm.isInstance(value, type)
        : vm.isInstance(value, type) || type.equals("Landroid/os/Parcelable;") && bundle(((Obj) value).type);
  }

  /** One value read with a signature such as (String)I, (String,I)I or (String,Class)Object. */
  Object read(Vm vm, String signature, Object[] a) {
    String result = signature.substring(signature.indexOf(')') + 1);
    Object value = own(vm, (String) a[0], values.get(a[0]));
    if (!Vm.reference(result)) {
      Object word = value == null ? null : unbox(value, result);
      return word != null ? word : a.length > 1 ? a[1] : Vm.zero(result);
    }
    if (a.length > 1 && a[1] instanceof Vm.Type wanted) {
      if (value == null || !element(vm, value, wanted.descriptor())) return null;
      if (!(value instanceof Object[] array) || !result.startsWith("[")) return guest(value);
      Object typed = Interpreter.newArray(vm, "[" + wanted.descriptor(), array.length);
      for (int i = 0; i < array.length; i++) Interpreter.arrayPut(vm, typed, i, array[i]);
      return typed;
    }
    if (value != null && (result.equals("Ljava/lang/Object;") || matches(vm, value, result))) return guest(value);
    if (value instanceof Object[] array && result.startsWith("[")) return vm.isInstance(array, result) ? array : null;
    return a.length > 1 ? a[1] : null;
  }

  /** The typed getters check the value itself, or what a list or array holds. */
  private static boolean element(Vm vm, Object value, String type) {
    if (vm.isInstance(value, type)) return true;
    if (Interpreter.identity(value) instanceof List<?> list) return list.stream().allMatch(v -> v == null || vm.isInstance(v, type));
    if (value instanceof Object[] array) return Arrays.stream(array).allMatch(v -> v == null || vm.isInstance(v, type));
    return value instanceof Obj o && (o.type.equals("Landroid/util/SparseArray;") || bundle(o.type) && type.equals("Landroid/os/Parcelable;"));
  }

  static Object guest(Object value) { return Interpreter.boxed(value); }

  void write(String key, Object word, String signature) {
    values.put(key, box(word, signature.substring(("(" + S).length(), signature.indexOf(')'))));
  }

  @Override public String toString() { synchronized (values) { return "Bundle[" + values + "]"; } }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) {
      if (owner.equals(PERSISTABLE) && method.equals("readFromStream(Ljava/io/InputStream;)" + PERSISTABLE)) {
        Obj out = vm.allocate(PERSISTABLE);
        out.data = new Extras();
        if (a[0] instanceof java.io.InputStream in) {
          try {
            byte[] bytes = in.readAllBytes();
            if (bytes.length > 0) {
              Obj p = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
              try {
                vm.call(p, "unmarshall", "([BII)V", bytes, 0, bytes.length);
                vm.call(p, "setDataPosition", "(I)V", 0);
                Object read = vm.call(p, "readPersistableBundle", "()" + PERSISTABLE);
                if (read instanceof Obj ro) return ro;
              } finally {
                vm.call(p, "recycle", "()V");
              }
            }
          } catch (Exception ignored) {}
        }
        return out;
      }
      return Platform.MISSING;
    }
    if (method.startsWith("<init>")) {
      switch (method) {
        case "<init>()V", "<init>(I)V", "<init>(Ljava/lang/ClassLoader;)V" -> {
          Extras extras = new Extras();
          if (method.contains("ClassLoader")) extras.loader = a[0];
          self.data = extras;
        }
        case "<init>(Landroid/os/Bundle;)V", "<init>(Landroid/os/PersistableBundle;)V" -> self.data = of(a[0]).copy();
        default -> { return Platform.MISSING; }
      }
      return null;
    }
    if (!(self.data instanceof Extras extras)) return Platform.MISSING;
    int open = method.indexOf('(');
    String name = method.substring(0, open), signature = method.substring(open);
    if (signature.startsWith("(" + S)) {
      if (name.startsWith("put") && a.length == 2 && signature.endsWith(")V")) {
        extras.write((String) a[0], a[1], signature);
        return null;
      }
      if (name.startsWith("get") && a.length <= 2) return extras.read(vm, signature, a);
    }
    return switch (method) {
      case "containsKey(" + S + ")Z" -> extras.values.containsKey(a[0]) ? 1 : 0;
      case "remove(" + S + ")V" -> { extras.values.remove(a[0]); yield null; }
      case "isEmpty()Z" -> extras.values.isEmpty() ? 1 : 0;
      case "size()I" -> extras.values.size();
      case "clear()V" -> { extras.values.clear(); yield null; }
      case "keySet()Ljava/util/Set;" -> extras.values.keySet();
      case "putAll(Landroid/os/Bundle;)V", "putAll(Landroid/os/PersistableBundle;)V" -> {
        extras.values.putAll(of(a[0]).all(vm));
        yield null;
      }
      case "clone()Ljava/lang/Object;", "deepCopy()Landroid/os/Bundle;", "deepCopy()Landroid/os/PersistableBundle;" -> copy(self);
      case "setClassLoader(Ljava/lang/ClassLoader;)V" -> { extras.loader = a[0]; yield null; }
      case "getClassLoader()Ljava/lang/ClassLoader;" -> extras.loader;
      case "hasFileDescriptors()Z" ->
          extras.values.values().stream().anyMatch(v -> v instanceof Obj o && o.type.equals("Landroid/os/ParcelFileDescriptor;")) ? 1 : 0;
      case "describeContents()I" -> 0;
      case "writeToStream(Ljava/io/OutputStream;)V" -> {
        if (a[0] != null) {
          Obj p = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
          try {
            vm.call(p, "writePersistableBundle", "(" + PERSISTABLE + ")V", self);
            byte[] bytes = (byte[]) vm.call(p, "marshall", "()[B");
            if (bytes != null && bytes.length > 0) vm.call(a[0], "write", "([B)V", (Object) bytes);
          } catch (RuntimeException ignored) {
          } finally {
            vm.call(p, "recycle", "()V");
          }
        }
        yield null;
      }
      case "toString()" + S -> self.type.equals(PERSISTABLE) ? "Persistable" + extras : extras.toString();
      default -> Platform.MISSING;
    };
  }
}
