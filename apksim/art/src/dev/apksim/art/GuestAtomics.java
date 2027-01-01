package dev.apksim.art;

import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.List;

/**
 * Android libraries compiled with D8 may lower a field update to sun.misc.Unsafe.
 * Offsets index the VM's DEX field table or a guest reference array.
 * No native memory, raw addresses or host fields participate.
 */
final class GuestAtomics {
  static final String TYPE = "Lsun/misc/Unsafe;";
  private final Vm.Obj singleton = new Vm.Obj(TYPE);
  private final List<FieldUpdater> fields = new ArrayList<>();

  Vm.Obj singletonField() {
    Vm.Obj field = new Vm.Obj("Ljava/lang/reflect/Field;");
    field.data = new Dynamic.Target() {
      boolean accessible;
      public boolean matches(String key) { return !key.startsWith("getClass(") && !Monitors.handles(key); }
      public Object call(Vm vm, String key, Object[] words) {
        return switch (key) {
          case "getName()Ljava/lang/String;" -> "theUnsafe";
          case "getModifiers()I" -> Modifier.PRIVATE | Modifier.STATIC | Modifier.FINAL;
          case "getType()Ljava/lang/Class;", "getDeclaringClass()Ljava/lang/Class;" -> vm.classObject(TYPE);
          case "setAccessible(Z)V" -> { accessible = (int) words[1] != 0; yield null; }
          case "isAccessible()Z" -> accessible ? 1 : 0;
          case "get(Ljava/lang/Object;)Ljava/lang/Object;" -> {
            if (!accessible) throw new Vm.Thrown(new IllegalAccessException("theUnsafe"));
            yield singleton;
          }
          default -> throw new UnsupportedOperationException(TYPE + " field " + key);
        };
      }
    };
    return field;
  }

  private synchronized long offset(Object field) {
    if (!(field instanceof Vm.Obj obj && obj.data instanceof GuestMember member))
      throw new Vm.Thrown(new IllegalArgumentException("expected a guest field"));
    FieldUpdater update = member.instanceUpdater();
    int index = fields.indexOf(update);
    if (index >= 0) return (index + 1L) << 3;
    fields.add(update);
    return ((long) fields.size()) << 3;
  }

  synchronized FieldUpdater updater(long offset, String type) {
    int slot = (int) (offset >>> 3);
    if (offset < 8 || (offset & 7) != 0 || slot < 1 || slot > fields.size())
      throw new Vm.Thrown(new IllegalArgumentException("unknown field offset"));
    FieldUpdater field = fields.get(slot - 1);
    if (type != null && (type.equals("L") ? !Vm.reference(field.type()) : !field.type().equals(type)))
      throw new Vm.Thrown(new IllegalArgumentException("wrong field type for offset"));
    return field;
  }

  // Desugared ConcurrentHashMap computes base + (index << shift) for a table slot.
  // RxJava checks for 4- or 8-byte reference slots. This virtual stride never exposes a host address.
  private static final int STRIDE = 8;
  private Object array(Vm vm, Object[] table, long index, String method, Object[] args) {
    if (index % STRIDE != 0) throw new Vm.Thrown(new IllegalArgumentException("unaligned array offset"));
    index /= STRIDE;
    if (index < 0 || index >= table.length) throw new ArrayIndexOutOfBoundsException(Long.toString(index));
    synchronized (table) {
      Object old = Interpreter.arrayGet(table, (int) index);
      if (method.equals("get")) return old;
      if (method.equals("compareAndSet") && Interpreter.identity(old) != Interpreter.identity(args[2])) return 0;
      Interpreter.arrayPut(vm, table, (int) index, args[args.length - 1]);
      if (method.equals("compareAndSet")) return 1;
      return method.equals("getAndSet") ? old : null;
    }
  }

  Object invoke(Vm vm, String key, Object receiver, Object[] args) {
    if (receiver != singleton) throw new Vm.Thrown(new SecurityException(TYPE));
    if (key.equals("objectFieldOffset(Ljava/lang/reflect/Field;)J")) return offset(args[0]);
    if (key.equals("arrayBaseOffset(Ljava/lang/Class;)I") || key.equals("arrayIndexScale(Ljava/lang/Class;)I")) {
      String type = ((Vm.Type) args[0]).descriptor();
      if (!type.startsWith("[")) throw new Vm.Thrown(new IllegalArgumentException("Not an array class: " + type));
      if (!Vm.reference(type.substring(1))) return key.startsWith("arrayBase") ? UnsafeMemory.BASE : UnsafeMemory.scale(type.substring(1));
      return key.startsWith("arrayBase") ? 0 : STRIDE;
    }
    String method = switch (key) {
      case "getObject(Ljava/lang/Object;J)Ljava/lang/Object;", "getObjectVolatile(Ljava/lang/Object;J)Ljava/lang/Object;",
           "getIntVolatile(Ljava/lang/Object;J)I", "getLongVolatile(Ljava/lang/Object;J)J" -> "get";
      case "putObject(Ljava/lang/Object;JLjava/lang/Object;)V", "putObjectVolatile(Ljava/lang/Object;JLjava/lang/Object;)V", "putOrderedObject(Ljava/lang/Object;JLjava/lang/Object;)V",
           "putIntVolatile(Ljava/lang/Object;JI)V", "putLongVolatile(Ljava/lang/Object;JJ)V",
           "putOrderedInt(Ljava/lang/Object;JI)V", "putOrderedLong(Ljava/lang/Object;JJ)V" -> "set";
      case "getAndSetObject(Ljava/lang/Object;JLjava/lang/Object;)Ljava/lang/Object;",
           "getAndSetInt(Ljava/lang/Object;JI)I", "getAndSetLong(Ljava/lang/Object;JJ)J" -> "getAndSet";
      case "compareAndSwapObject(Ljava/lang/Object;JLjava/lang/Object;Ljava/lang/Object;)Z",
           "compareAndSwapInt(Ljava/lang/Object;JII)Z", "compareAndSwapLong(Ljava/lang/Object;JJJ)Z" -> "compareAndSet";
      case "getAndAddInt(Ljava/lang/Object;JI)I", "getAndAddLong(Ljava/lang/Object;JJ)J" -> "getAndAdd";
      default -> null;
    };
    if (method == null || !(args[0] instanceof Object[]) && args[0] != null && args[0].getClass().isArray()) return UnsafeMemory.call(vm, key, args);
    String name = key.substring(0, key.indexOf('('));
    String type = name.contains("Int") ? "I" : name.contains("Long") ? "J" : "L";
    if (type.equals("L") && args[0] instanceof Object[] table)
      return array(vm, table, (long) args[1], method, args);
    FieldUpdater field = updater((long) args[1], type);
    Object[] values = new Object[args.length - 1];
    values[0] = args[0];
    System.arraycopy(args, 2, values, 1, args.length - 2);
    return field.apply(vm, method, values);
  }
}
