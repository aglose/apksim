package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.dex.DexFile.MethodRef;
import java.lang.invoke.WrongMethodTypeException;
import java.util.Arrays;
import java.util.concurrent.ConcurrentHashMap;
import java.util.Map;
import java.util.Objects;

/** DEX 038/039 call sites. Handles point only into the guest VM, never into a host MethodHandles.Lookup. */
final class Dynamic {
  private static final String HANDLE = "Ljava/lang/invoke/MethodHandle;";
  private static final String TYPE = "Ljava/lang/invoke/MethodType;";

  interface Target {
    boolean matches(String key);
    Object call(Vm vm, String key, Object[] words);
  }

  /** What a MethodHandle calls. Arguments are words: a long takes two. */
  interface Fn extends Bridge.Internal {
    Proto signature();
    Object invoke(Vm vm, Object[] args);
  }

  private record Index(DexFile dex, int id) {}
  private final Map<Index, Vm.Obj> handles = new ConcurrentHashMap<>();
  private final Map<Index, Proto> protos = new ConcurrentHashMap<>();
  private final Map<String, Vm.Obj> types = new ConcurrentHashMap<>();
  private final Map<Index, Linked> sites = new ConcurrentHashMap<>();

  private static Vm.Obj object(String descriptor, Object target) {
    Vm.Obj obj = new Vm.Obj(descriptor);
    obj.data = target;
    return obj;
  }

  record Proto(String[] params, String ret) implements Bridge.Internal {
    Proto(DexFile dex, int id) { this(dex.protoParamsById(id), dex.protoReturnById(id)); }
    String descriptor() { return DexFile.descriptor(params, ret); }
    /** As MethodType.toString: simple names. */
    @Override public String toString() {
      return "(" + String.join(",", Arrays.stream(params).map(Proto::simple).toList()) + ")" + simple(ret);
    }
    private static String simple(String type) {
      if (type.startsWith("[")) return simple(type.substring(1)) + "[]";
      if (type.length() == 1) return HostApi.type(type).getName();
      return type.substring(Math.max(type.lastIndexOf('/'), type.lastIndexOf('$')) + 1, type.length() - 1);
    }
  }

  Vm.Obj type(Proto proto) {
    return types.computeIfAbsent(proto.descriptor(), k -> object(TYPE, proto));
  }

  Vm.Obj constant(DexFile dex, int id, int opcode) {
    if (opcode == 0xff) return type(new Proto(dex, id));
    return handles.computeIfAbsent(new Index(dex, id), key -> {
      int at = dex.methodHandleOffset(id), kind = dex.u16(at), member = dex.u16(at + 4);
      return object(HANDLE, kind < 4 ? new Handle(kind, null, dex.field(member)) : new Handle(kind, dex.method(member), null));
    });
  }

  record Handle(int kind, MethodRef method, FieldRef field) implements Fn {
    public Proto signature() {
      if (field != null) {
        boolean get = (kind & 1) != 0;
        String[] params = get ? new String[0] : new String[]{field.type()};
        return new Proto(kind < 2 ? params : prepend(field.owner(), params), get ? field.type() : "V");
      }
      return new Proto(kind == 4 || kind == 6 ? method.params() : prepend(method.owner(), method.params()),
          kind == 6 ? method.owner() : method.ret());
    }

    public Object invoke(Vm vm, Object[] args) {
      if (field != null) {
        Object receiver = kind < 2 ? null : Objects.requireNonNull(Vm.ref(args[0]));
        if ((kind & 1) != 0) return vm.get(field, receiver);
        vm.put(field, receiver, args[kind < 2 ? 0 : 1]);
        return null;
      }
      if (kind == 6) {
        Object receiver = vm.allocate(method.owner());
        Object[] words = new Object[args.length + 1];
        words[0] = receiver;
        System.arraycopy(args, 0, words, 1, args.length);
        vm.invoke(0x70, method, words);
        return receiver;
      }
      int opcode = switch (kind) {
        case 4 -> 0x71;
        case 5 -> 0x6e;
        case 7 -> 0x70;
        case 8 -> 0x72;
        default -> throw new UnsupportedOperationException("DEX handle kind " + kind);
      };
      return vm.invoke(opcode, method, args);
    }
  }

  private static String[] prepend(String owner, String[] params) {
    String[] out = new String[params.length + 1];
    out[0] = owner;
    System.arraycopy(params, 0, out, 1, params.length);
    return out;
  }

  static Object polymorphic(Vm vm, DexFile dex, MethodRef method, int proto, Object[] words) {
    if (!(Objects.requireNonNull(Vm.ref(words[0])) instanceof Vm.Obj obj)) throw new UnsupportedOperationException("DEX polymorphic call " + method);
    Proto actual = vm.dynamic.protos.computeIfAbsent(new Index(dex, proto), key -> new Proto(dex, proto));
    Object[] args = Arrays.copyOfRange(words, 1, words.length);
    if (method.owner().equals(Handles.VAR)) return Handles.access(vm, obj, method.name(), actual, args);
    if (!(obj.data instanceof Fn handle)) throw new UnsupportedOperationException("DEX polymorphic call " + method);
    if (method.name().equals("invokeExact") && !actual.descriptor().equals(handle.signature().descriptor())) throw Handles.mismatch(handle.signature(), actual);
    return Handles.call(vm, handle, actual, args);
  }

  private static Vm.Thrown mismatch(Proto actual, Proto target) {
    return new Vm.Thrown(new WrongMethodTypeException(actual.descriptor() + " to " + target.descriptor()));
  }

  /** Reference casts and identical primitive signatures. Other adaptations fail before the target is entered. */
  private static Object adapt(Vm vm, Handle handle, Proto actual, Proto target, Object[] args) {
    if (actual.params.length != target.params.length) throw mismatch(actual, target);
    int slot = 0;
    for (int i = 0; i < actual.params.length; i++) {
      String from = actual.params[i], to = target.params[i];
      if (!from.equals(to)) {
        if (!Vm.reference(from) || !Vm.reference(to)) throw mismatch(actual, target);
        checkCast(vm, args[slot], to);
      }
      slot += Vm.wide(to) ? 2 : 1;
    }
    if (!actual.ret.equals("V") && !actual.ret.equals(target.ret)
        && (!Vm.reference(actual.ret) || !Vm.reference(target.ret))) throw mismatch(actual, target);
    Object result = handle.invoke(vm, args);
    if (actual.ret.equals("V")) return null;
    if (!actual.ret.equals(target.ret)) checkCast(vm, result, actual.ret);
    return result;
  }

  private static void checkCast(Vm vm, Object value, String type) {
    if (Vm.ref(value) != null && !vm.isInstance(value, type)) throw new ClassCastException(type);
  }

  private interface Site { Object invoke(Vm vm, Object[] args); }
  private record Linked(Proto type, Site site) {}

  Proto proto(DexFile dex, int id) { return new Proto(dex, id); }
  /** The parameters and result of a call site, which its bootstrap method links at the first call. */
  Proto siteType(DexFile dex, int id) { return linked(dex, id).type; }

  private Linked linked(DexFile dex, int id) {
    Index key = new Index(dex, id);
    Linked known = sites.get(key);
    if (known != null) return known;
    Linked made = link(dex, id), raced = sites.putIfAbsent(key, made);
    return raced == null ? made : raced;
  }

  Object custom(Vm vm, DexFile dex, int id, Object[] args) {
    return linked(dex, id).site.invoke(vm, args);
  }

  private Linked link(DexFile dex, int id) {
    DexFile.Cursor cursor = dex.new Cursor(dex.callSiteOffset(id));
    int count = cursor.uleb();
    if (count < 3 || count > 255) throw new IllegalArgumentException("bad DEX bootstrap arguments");
    Object[] items = new Object[count];
    for (int i = 0; i < count; i++) {
      int tag = cursor.u1(), width = (tag >>> 5) + 1;
      long bits = 0;
      for (int j = 0; j < width; j++) bits |= (long) cursor.u1() << (8 * j);
      int shift = 64 - 8 * width;
      items[i] = switch (tag & 31) {
        case 0x15 -> new Proto(dex, (int) bits);
        case 0x16 -> constant(dex, (int) bits, 0xfe).data;
        case 0x17 -> dex.string((int) bits);
        case 4 -> (int) (bits << shift >> shift);
        case 6 -> bits << shift >> shift;
        case 16 -> Float.intBitsToFloat((int) (bits << (32 - 8 * width)));
        case 17 -> Double.longBitsToDouble(bits << shift);
        default -> throw new UnsupportedOperationException("DEX bootstrap tag " + (tag & 31));
      };
    }
    if (!(items[0] instanceof Handle bootstrap) || bootstrap.kind != 4
        || !(items[1] instanceof String name) || !(items[2] instanceof Proto site))
      throw new IllegalArgumentException("bad DEX bootstrap method");
    MethodRef method = bootstrap.method;
    if (method.owner().equals("Ljava/lang/invoke/LambdaMetafactory;") && method.name().equals("metafactory")
        && count == 6 && items[3] instanceof Proto sam && items[4] instanceof Handle impl && items[5] instanceof Proto instantiated) {
      String key = name + sam.descriptor();
      String[] params = Arrays.copyOf(site.params, site.params.length + sam.params.length);
      System.arraycopy(sam.params, 0, params, site.params.length, sam.params.length);
      Proto actual = new Proto(params, sam.ret), target = impl.signature();
      return new Linked(site, (vm, args) -> object(site.ret, new Lambda(key, impl, args, instantiated, actual, target)));
    }
    if (method.owner().equals("Ljava/lang/invoke/StringConcatFactory;")) {
      if (method.name().equals("makeConcat")) return new Linked(site, new Concat(site, "\1".repeat(site.params.length), items));
      if (method.name().equals("makeConcatWithConstants") && count >= 4 && items[3] instanceof String recipe)
        return new Linked(site, new Concat(site, recipe, items));
    }
    throw new UnsupportedOperationException("DEX bootstrap " + method);
  }

  private record Lambda(String method, Handle impl, Object[] captured, Proto instantiated, Proto actual, Proto target)
      implements Target {
    public boolean matches(String key) { return method.equals(key); }
    public Object call(Vm vm, String key, Object[] words) {
      Object[] args = Arrays.copyOf(captured, captured.length + words.length - 1);
      System.arraycopy(words, 1, args, captured.length, words.length - 1);
      int slot = captured.length;
      for (String type : instantiated.params) {
        if (Vm.reference(type)) checkCast(vm, args[slot], type);
        slot += Vm.wide(type) ? 2 : 1;
      }
      return adapt(vm, impl, actual, target, args);
    }
  }

  private record Concat(Proto site, String recipe, Object[] items) implements Site {
    public Object invoke(Vm vm, Object[] args) {
      StringBuilder out = new StringBuilder();
      int param = 0, word = 0, constant = 4;
      for (int i = 0; i < recipe.length(); i++) {
        char c = recipe.charAt(i);
        if (c == 2) out.append(items[constant++]);
        else if (c != 1) out.append(c);
        else {
          String type = site.params[param++];
          Object value = args[word];
          word += Vm.wide(type) ? 2 : 1;
          switch (type) {
            case "F" -> out.append(Float.intBitsToFloat((int) value));
            case "D" -> out.append(Double.longBitsToDouble((long) value));
            case "Z" -> out.append((int) value != 0);
            case "C" -> out.append((char) (int) value);
            default -> {
              Object obj = Vm.reference(type) ? Vm.ref(value) : value;
              out.append(obj instanceof Vm.Obj ? vm.call(obj, "toString", "()Ljava/lang/String;") : obj);
            }
          }
        }
      }
      return out.toString();
    }
  }
}
