package dev.apksim.art;

import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.lang.reflect.Array;
import java.lang.reflect.Modifier;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;

/**
 * sun.misc.Unsafe on fields and arrays of each type, as protobuf, Guava and Gson use it. An offset names a place in a guest
 * object (see GuestAtomics). Raw addresses are not supported: there is no guest memory outside its objects.
 */
final class UnsafeMemory {
  private static final String OBJECT = "Ljava/lang/Object;", CLASS = "Ljava/lang/Class;", FIELD = "Ljava/lang/reflect/Field;";
  private static final String[][] TYPES = {{"Int", "I"}, {"Long", "J"}, {"Boolean", "Z"}, {"Byte", "B"}, {"Short", "S"}, {"Char", "C"},
      {"Float", "F"}, {"Double", "D"}, {"Object", OBJECT}};

  /** What reflection finds: libraries look for each method by name before they rely on this class. */
  static final List<GuestMember> MEMBERS = members();

  private static List<GuestMember> members() {
    List<GuestMember> all = new ArrayList<>();
    for (String[] t : TYPES) {
      for (String more : new String[]{"", "Volatile"}) {
        add(all, "get" + t[0] + more, t[1], OBJECT, "J");
        add(all, "put" + t[0] + more, "V", OBJECT, "J", t[1]);
      }
      if (!t[0].equals("Object") && !t[0].equals("Boolean")) {
        add(all, "get" + t[0], t[1], "J");
        add(all, "put" + t[0], "V", "J", t[1]);
      }
    }
    for (String[] t : new String[][]{TYPES[0], TYPES[1], TYPES[8]}) {
      add(all, "putOrdered" + t[0], "V", OBJECT, "J", t[1]);
      add(all, "compareAndSwap" + t[0], "Z", OBJECT, "J", t[1], t[1]);
      add(all, "getAndSet" + t[0], t[1], OBJECT, "J", t[1]);
    }
    add(all, "getAndAddInt", "I", OBJECT, "J", "I");
    add(all, "getAndAddLong", "J", OBJECT, "J", "J");
    add(all, "objectFieldOffset", "J", FIELD);
    add(all, "arrayBaseOffset", "I", CLASS);
    add(all, "arrayIndexScale", "I", CLASS);
    add(all, "allocateInstance", OBJECT, CLASS);
    for (String fence : new String[]{"loadFence", "storeFence", "fullFence"}) add(all, fence, "V");
    return List.copyOf(all);
  }
  private static void add(List<GuestMember> all, String name, String ret, String... params) {
    all.add(new GuestMember(Modifier.PUBLIC, GuestAtomics.TYPE, name, ret, params));
  }

  static final int BASE = 16;
  static int scale(String element) {
    return switch (element) { case "Z", "B" -> 1; case "S", "C" -> 2; case "I", "F" -> 4; default -> 8; };
  }

  static Object call(Vm vm, String key, Object[] a) {
    String name = key.substring(0, key.indexOf('('));
    switch (name) {
      case "allocateInstance" -> {
        String type = ((Vm.Type) a[0]).descriptor();
        DexClass c = vm.definition(type);
        if (c == null || (c.access & (Modifier.ABSTRACT | Modifier.INTERFACE)) != 0) {
          if (c != null) throw new Vm.Thrown(new InstantiationException(type));
          return vm.allocate(type);
        }
        c.initialize();
        return vm.allocate(type);
      }
      case "loadFence", "storeFence", "fullFence" -> { VarHandle.fullFence(); return null; }
    }
    boolean put = name.startsWith("put");
    if (!put && !name.startsWith("get")) throw unsupported(key);
    // Raw guest address access (1-arg get*(J) / 2-arg put*(J, T)) backed by GuestMemory (Os.mmap).
    if ((!put && a.length == 1 || put && a.length == 2) && a[0] instanceof Long addr) {
      GuestMemory mem = GuestMemory.of(vm);
      return switch (name) {
        case "getByte" -> (int) mem.getByte(addr);
        case "putByte" -> { mem.putByte(addr, (byte) (int) a[1]); yield null; }
        case "getShort" -> (int) mem.getShort(addr);
        case "putShort" -> { mem.putShort(addr, (short) (int) a[1]); yield null; }
        case "getChar" -> mem.getShort(addr) & 0xffff;
        case "putChar" -> { mem.putShort(addr, (short) (int) a[1]); yield null; }
        case "getInt" -> mem.getInt(addr);
        case "putInt" -> { mem.putInt(addr, (int) a[1]); yield null; }
        case "getFloat" -> mem.getInt(addr);
        case "putFloat" -> { mem.putInt(addr, (int) a[1]); yield null; }
        case "getLong" -> mem.getLong(addr);
        case "putLong" -> { mem.putLong(addr, (long) a[1]); yield null; }
        case "getDouble" -> mem.getLong(addr);
        case "putDouble" -> { mem.putLong(addr, (long) a[1]); yield null; }
        default -> throw unsupported(key);
      };
    }
    if (a.length < 2 || !(a[1] instanceof Long at)) throw unsupported(key);
    String word = name.substring(3), type = null;
    for (String[] t : TYPES) if (word.equals(t[0]) || word.equals(t[0] + "Volatile")) type = t[1];
    if (type == null || a[0] == null || Vm.ref(a[0]) == null) throw unsupported(key);
    if (a[0].getClass().isArray()) return array(a[0], at, type, put, put ? a[2] : null, key);
    FieldUpdater f = vm.atomics.updater(at, null);
    // A boolean field may be read as a byte, and protobuf-lite reads/writes float/double/boolean/byte fields via getInt/putInt and getLong/putLong.
    boolean compatible = f.type().equals(type)
        || (scale(f.type()) == 1 && scale(type) == 1)
        || ((f.type().equals("F") || f.type().equals("I") || f.type().equals("Z") || f.type().equals("B"))
            && (type.equals("F") || type.equals("I")))
        || ((f.type().equals("D") || f.type().equals("J")) && (type.equals("D") || type.equals("J")));
    if (!compatible)
      throw new Vm.Thrown(new IllegalArgumentException("wrong field type for offset"));
    Slot slot = vm.slot(f.owner(), f.name(), f.type(), a[0]);
    if (put) {
      Object val = a[2];
      if (f.type().equals("Z") && type.equals("I")) val = (((int) val) & 0xff) != 0 ? 1 : 0;
      else if (f.type().equals("B") && type.equals("I")) val = (int) (byte) (int) val;
      slot.set(val);
      return null;
    }
    return slot.get();
  }

  private static Object array(Object array, long offset, String type, boolean put, Object value, String key) {
    long at = offset - BASE;
    String element = array.getClass().getComponentType().descriptorString();
    int size = scale(type), stride = scale(element);
    if (at < 0 || at + size > (long) Array.getLength(array) * stride) throw new ArrayIndexOutOfBoundsException(Long.toString(at / stride));
    if (array instanceof byte[] bytes && size > 1) {
      int i = (int) at;
      if (put) switch (size) {
        case 2 -> SHORTS.set(bytes, i, (short) (int) value);
        case 4 -> INTS.set(bytes, i, (int) value);
        default -> LONGS.set(bytes, i, (long) value);
      }
      return put ? null : switch (type) {
        case "S" -> (Object) (int) (short) SHORTS.get(bytes, i);
        case "C" -> (int) (short) SHORTS.get(bytes, i) & 0xffff;
        case "I", "F" -> (int) INTS.get(bytes, i);
        default -> (long) LONGS.get(bytes, i);
      };
    }
    if (size != stride || at % stride != 0 || !element.equals(type) && !(size == 1)) throw unsupported(key);
    int i = (int) (at / stride);
    if (put) { Interpreter.arrayPut(null, array, i, value); return null; }
    return Interpreter.arrayGet(array, i);
  }

  private static final VarHandle SHORTS = MethodHandles.byteArrayViewVarHandle(short[].class, ByteOrder.nativeOrder()),
      INTS = MethodHandles.byteArrayViewVarHandle(int[].class, ByteOrder.nativeOrder()),
      LONGS = MethodHandles.byteArrayViewVarHandle(long[].class, ByteOrder.nativeOrder());

  private static UnsupportedOperationException unsupported(String key) { return new UnsupportedOperationException(GuestAtomics.TYPE + "." + key); }

  private UnsafeMemory() {}
}
