package dev.apksim.art;

import dev.apksim.art.Dynamic.Fn;
import dev.apksim.art.Dynamic.Proto;
import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.dex.DexFile.MethodRef;
import java.lang.invoke.VarHandle;
import java.lang.invoke.WrongMethodTypeException;
import java.lang.reflect.Modifier;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * java.lang.invoke for apps: a Lookup finds DEX and library members through guest reflection, so it sees no more than
 * getDeclaredMethod does, and a VarHandle works on the VM's own field slots and arrays.
 */
final class Handles {
  static final String HANDLE = "Ljava/lang/invoke/MethodHandle;", TYPE = "Ljava/lang/invoke/MethodType;", VAR = "Ljava/lang/invoke/VarHandle;";
  static final String LOOKUP = "Ljava/lang/invoke/MethodHandles$Lookup;", STATICS = "Ljava/lang/invoke/MethodHandles;";
  private static final String CLASS = "Ljava/lang/Class;", O = "Ljava/lang/Object;", S = "Ljava/lang/String;";
  private static final String METHOD = "Ljava/lang/reflect/Method;", FIELD = "Ljava/lang/reflect/Field;";

  private Handles() {}

  static boolean handles(String owner) {
    return switch (owner) { case HANDLE, TYPE, VAR, LOOKUP, STATICS -> true; default -> false; };
  }

  static boolean object(String key) {
    return switch (key) { case "equals(Ljava/lang/Object;)Z", "hashCode()I", "toString()Ljava/lang/String;" -> true; default -> false; };
  }

  // ---- values ----

  private static final Map<String, String> BOXES = Map.of("I", "Ljava/lang/Integer;", "J", "Ljava/lang/Long;", "Z", "Ljava/lang/Boolean;",
      "B", "Ljava/lang/Byte;", "S", "Ljava/lang/Short;", "C", "Ljava/lang/Character;", "F", "Ljava/lang/Float;", "D", "Ljava/lang/Double;", "V", "Ljava/lang/Void;");
  private static final String ORDER = "BSIJFD";

  private static boolean widens(String from, String to) {
    if (from.equals(to)) return true;
    int a = ORDER.indexOf(from.equals("C") ? "S" : from), b = ORDER.indexOf(to);
    return !from.equals("Z") && !to.equals("Z") && !to.equals("C") && a >= 0 && b > a;
  }

  private static Object number(Object value, String type) {
    Number n = value instanceof Character c ? (Number) (int) c : value instanceof Boolean b ? (Number) (b ? 1 : 0) : (Number) value;
    return switch (type) {
      case "J" -> n.longValue();
      case "F" -> Float.floatToRawIntBits(n.floatValue());
      case "D" -> Double.doubleToRawLongBits(n.doubleValue());
      default -> n.intValue();
    };
  }

  /** One value between two types, as asType converts it. */
  static Object convert(Vm vm, Object value, String from, String to) {
    if (from.equals(to)) return value;
    if (to.equals("V")) return null;
    boolean reference = Vm.reference(from);
    if (from.equals("V")) return Vm.zero(to);
    if (reference && Vm.reference(to)) {
      Object known = Vm.ref(value);
      if (known != null && !vm.isInstance(known, to))
        throw new Vm.Thrown(new ClassCastException("Cannot cast " + vm.binaryName(vm.type(known)) + " to " + vm.binaryName(to)));
      return value;
    }
    if (!reference) {
      if (!Vm.reference(to)) {
        if (widens(from, to)) return number(Core.host(value, from), to);
      } else if (vm.assignable(BOXES.get(from), to)) return Interpreter.boxed(Core.host(value, from));
      return null; // never reached: convertible() refused it
    }
    Object known = Interpreter.identity(value);
    if (known == null) throw new Vm.Thrown(new NullPointerException("Cannot unbox null"));
    for (var box : BOXES.entrySet()) if (box.getValue().equals(vm.type(known)) && widens(box.getKey(), to)) return number(known, to);
    throw new Vm.Thrown(new ClassCastException("Cannot cast " + vm.binaryName(vm.type(known)) + " to " + to));
  }

  static boolean convertible(Vm vm, String from, String to) {
    if (from.equals(to) || to.equals("V") || from.equals("V")) return true;
    if (Vm.reference(from)) return true; // casts and unboxing are checked with the value
    return Vm.reference(to) ? vm.assignable(BOXES.get(from), to) : widens(from, to);
  }

  static Vm.Thrown mismatch(Proto handle, Proto call) {
    return new Vm.Thrown(new WrongMethodTypeException("cannot convert MethodHandle" + handle + " to " + call));
  }

  private static List<Object> unpack(Object[] words, String[] params) {
    List<Object> out = new ArrayList<>();
    int at = 0;
    for (String type : params) { out.add(words[at]); at += Vm.wide(type) ? 2 : 1; }
    return out;
  }
  private static Object[] pack(List<Object> values, String[] params) {
    Object[] words = new Object[Arrays.stream(params).mapToInt(t -> Vm.wide(t) ? 2 : 1).sum()];
    int at = 0;
    for (int i = 0; i < params.length; i++) { words[at] = values.get(i); at += Vm.wide(params[i]) ? 2 : 1; }
    return words;
  }

  /** Calls a handle with arguments of other types. */
  static Object call(Vm vm, Fn fn, Proto actual, Object[] words) {
    Proto target = fn.signature();
    if (Arrays.equals(actual.params(), target.params()) && actual.ret().equals(target.ret())) return fn.invoke(vm, words);
    boolean possible = actual.params().length == target.params().length && convertible(vm, target.ret(), actual.ret());
    for (int i = 0; possible && i < actual.params().length; i++) possible = convertible(vm, actual.params()[i], target.params()[i]);
    if (!possible) throw mismatch(target, actual);
    List<Object> values = unpack(words, actual.params());
    for (int i = 0; i < values.size(); i++) values.set(i, convert(vm, values.get(i), actual.params()[i], target.params()[i]));
    return convert(vm, fn.invoke(vm, pack(values, target.params())), target.ret(), actual.ret());
  }

  // ---- handles made of others ----

  private interface Body { Object run(Vm vm, List<Object> values); }
  private record Made(Proto signature, Body body) implements Fn {
    public Object invoke(Vm vm, Object[] words) { return body.run(vm, unpack(words, signature.params())); }
  }
  private static Object run(Vm vm, Fn fn, List<Object> values) { return fn.invoke(vm, pack(values, fn.signature().params())); }

  private static Fn fn(Object handle) {
    if (handle == null) throw new Vm.Thrown(new NullPointerException());
    return (Fn) ((Obj) handle).data;
  }
  static Obj handle(Fn fn) {
    Obj out = new Obj(HANDLE);
    out.data = fn;
    return out;
  }
  private static String descriptor(Object type) { return ((Vm.Type) type).descriptor(); }
  private static String[] descriptors(Object types) { return Arrays.stream((Object[]) types).map(Handles::descriptor).toArray(String[]::new); }
  private static String[] list(Vm vm, Object types) { return descriptors(vm.call(types, "toArray", "()[" + O)); }
  private static Proto proto(Object type) {
    if (type == null) throw new Vm.Thrown(new NullPointerException());
    return (Proto) ((Obj) type).data;
  }

  private static String[] splice(String[] from, int at, int remove, String... add) {
    List<String> all = new ArrayList<>(Arrays.asList(from));
    all.subList(at, at + remove).clear();
    all.addAll(at, Arrays.asList(add));
    return all.toArray(String[]::new);
  }

  private static Object bind(Vm vm, Fn fn, int at, Object[] bound) {
    Proto type = fn.signature();
    Object[] values = new Object[bound.length];
    for (int i = 0; i < bound.length; i++) values[i] = convert(vm, bound[i], O, type.params()[at + i]);
    return handle(new Made(new Proto(splice(type.params(), at, bound.length), type.ret()), (v, rest) -> {
      List<Object> all = new ArrayList<>(rest);
      all.addAll(at, Arrays.asList(values));
      return run(v, fn, all);
    }));
  }

  private static Object onHandle(Vm vm, String name, String desc, Object self, Object[] a) {
    Fn fn = fn(self);
    Proto type = fn.signature();
    switch (name) {
      case "type": return vm.dynamic.type(type);
      case "bindTo": return bind(vm, fn, 0, a);
      case "asType": {
        Proto next = proto(a[0]);
        if (next.params().length != type.params().length) throw mismatch(type, next);
        return handle(new Made(next, (v, values) -> call(v, fn, next, pack(values, next.params()))));
      }
      case "asFixedArity": case "withVarargs": case "asVarargsCollector": return self;
      case "isVarargsCollector": return 0;
      case "asSpreader": {
        String array = descriptor(a[0]);
        int count = (int) a[1], from = type.params().length - count;
        return handle(new Made(new Proto(splice(type.params(), from, count, array), type.ret()), (v, values) -> {
          Object spread = values.remove(from);
          if (count != (spread == null ? 0 : java.lang.reflect.Array.getLength(spread)))
            throw new Vm.Thrown(new IllegalArgumentException("array is not of length " + count));
          for (int i = 0; i < count; i++) values.add(convert(v, Interpreter.arrayGet(spread, i), array.substring(1), type.params()[from + i]));
          return run(v, fn, values);
        }));
      }
      case "asCollector": {
        String array = descriptor(a[0]);
        int count = (int) a[1], from = type.params().length - 1;
        String[] each = new String[count];
        Arrays.fill(each, array.substring(1));
        return handle(new Made(new Proto(splice(type.params(), from, 1, each), type.ret()), (v, values) -> {
          Object all = Interpreter.newArray(v, array, count);
          for (int i = 0; i < count; i++) Interpreter.arrayPut(v, all, i, values.get(from + i));
          List<Object> args = new ArrayList<>(values.subList(0, from));
          args.add(all);
          return run(v, fn, args);
        }));
      }
      case "invokeWithArguments": {
        Object[] args = (Object[]) (desc.startsWith("(Ljava/util/List;") ? vm.call(a[0], "toArray", "()[" + O) : a[0]);
        String[] any = new String[args.length];
        Arrays.fill(any, O);
        return call(vm, fn, new Proto(any, O), pack(Arrays.asList(args), any));
      }
      case "toString": return "MethodHandle" + type;
      default: throw new UnsupportedOperationException(HANDLE + "." + name + desc);
    }
  }

  private static Var elements(String array) { return new Var(null, null, array.substring(1), false, false, null); }

  /** As a cast in Java: numbers may lose what does not fit, and a boolean is one or zero. */
  private static Object cast(Vm vm, Object value, String from, String to) {
    if (from.equals(to) || to.equals("V") || from.equals("V") || Vm.reference(to)) return convert(vm, value, from, to);
    Object raw = value;
    String type = from;
    if (Vm.reference(from)) {
      Object box = Vm.ref(value);
      if (box == null) return Vm.zero(to);
      type = BOXES.entrySet().stream().filter(e -> e.getValue().equals(vm.type(box))).map(Map.Entry::getKey).findFirst().orElse(null);
      if (type == null) return convert(vm, value, from, to);
      raw = convert(vm, value, from, type);
    }
    Number n = type.equals("F") ? (Number) Float.intBitsToFloat((int) raw) : type.equals("D") ? (Number) Double.longBitsToDouble((long) raw) : (Number) raw;
    long whole = type.equals("F") || type.equals("D") ? to.equals("J") ? n.longValue() : n.intValue() : n.longValue();
    return switch (to) {
      case "Z" -> (int) whole & 1;
      case "B" -> (int) (byte) whole;
      case "S" -> (int) (short) whole;
      case "C" -> (int) (char) whole;
      case "I" -> (int) whole;
      case "J" -> whole;
      case "F" -> Float.floatToRawIntBits(n.floatValue());
      default -> Double.doubleToRawLongBits(n.doubleValue());
    };
  }

  private static Object onStatics(Vm vm, String name, String desc, Object[] a) {
    switch (name) {
      case "lookup": throw new IllegalStateException("caller of MethodHandles.lookup");
      case "publicLookup": return lookup(O);
      case "privateLookupIn": return lookup(descriptor(a[0]));
      case "arrayElementVarHandle": return variable(new Var(null, null, descriptor(a[0]).substring(1), false, false, null));
      case "byteArrayViewVarHandle": return variable(new Var(null, null, descriptor(a[0]).substring(1), false, false,
          vm.text(a[1]).equals("BIG_ENDIAN") ? ByteOrder.BIG_ENDIAN : ByteOrder.LITTLE_ENDIAN));
      case "constant": {
        String type = descriptor(a[0]);
        Object value = convert(vm, a[1], O, type);
        return handle(new Made(new Proto(new String[0], type), (v, values) -> value));
      }
      case "identity": return handle(new Made(new Proto(new String[]{descriptor(a[0])}, descriptor(a[0])), (v, values) -> values.get(0)));
      case "insertArguments": return bind(vm, fn(a[0]), (int) a[1], (Object[]) a[2]);
      case "dropArguments": {
        Fn fn = fn(a[0]);
        int at = (int) a[1];
        String[] extra = desc.contains("Ljava/util/List;") ? list(vm, a[2]) : descriptors(a[2]);
        return handle(new Made(new Proto(splice(fn.signature().params(), at, 0, extra), fn.signature().ret()), (v, values) -> {
          values.subList(at, at + extra.length).clear();
          return run(v, fn, values);
        }));
      }
      case "filterReturnValue": {
        Fn fn = fn(a[0]), filter = fn(a[1]);
        String ret = fn.signature().ret();
        return handle(new Made(new Proto(fn.signature().params(), filter.signature().ret()), (v, values) -> {
          Object result = run(v, fn, values);
          return run(v, filter, ret.equals("V") ? List.of() : java.util.Collections.singletonList(result));
        }));
      }
      case "filterArguments": {
        Fn fn = fn(a[0]);
        int at = (int) a[1];
        Object[] filters = (Object[]) a[2];
        String[] params = fn.signature().params().clone();
        for (int i = 0; i < filters.length; i++) if (filters[i] != null) params[at + i] = fn(filters[i]).signature().params()[0];
        return handle(new Made(new Proto(params, fn.signature().ret()), (v, values) -> {
          for (int i = 0; i < filters.length; i++)
            if (filters[i] != null) values.set(at + i, run(v, fn(filters[i]), java.util.Collections.singletonList(values.get(at + i))));
          return run(v, fn, values);
        }));
      }
      case "guardWithTest": {
        Fn test = fn(a[0]), yes = fn(a[1]), no = fn(a[2]);
        int tested = test.signature().params().length;
        return handle(new Made(yes.signature(), (v, values) -> run(v, (int) run(v, test, values.subList(0, tested)) != 0 ? yes : no, values)));
      }
      case "zero": return handle(new Made(new Proto(new String[0], descriptor(a[0])), (v, values) -> Vm.zero(descriptor(a[0]))));
      case "empty": return handle(new Made(proto(a[0]), (v, values) -> Vm.zero(proto(a[0]).ret())));
      case "dropReturn": {
        Fn fn = fn(a[0]);
        return handle(new Made(new Proto(fn.signature().params(), "V"), (v, values) -> { run(v, fn, values); return null; }));
      }
      case "throwException": {
        String type = descriptor(a[1]);
        return handle(new Made(new Proto(new String[]{type}, descriptor(a[0])), (v, values) -> { throw new Vm.Thrown(Vm.ref(values.get(0))); }));
      }
      case "arrayConstructor": {
        String array = descriptor(a[0]);
        return handle(new Made(new Proto(new String[]{"I"}, array), (v, values) -> Interpreter.newArray(v, array, (int) values.get(0))));
      }
      case "arrayLength":
        return handle(new Made(new Proto(new String[]{descriptor(a[0])}, "I"), (v, values) -> java.lang.reflect.Array.getLength(Vm.ref(values.get(0)))));
      case "arrayElementGetter": {
        String array = descriptor(a[0]);
        return handle(new Made(new Proto(new String[]{array, "I"}, array.substring(1)), (v, values) -> slot(v, elements(array), values).get()));
      }
      case "arrayElementSetter": {
        String array = descriptor(a[0]);
        return handle(new Made(new Proto(new String[]{array, "I", array.substring(1)}, "V"), (v, values) -> { slot(v, elements(array), values).set(values.get(2)); return null; }));
      }
      case "explicitCastArguments": {
        Fn fn = fn(a[0]);
        Proto from = fn.signature(), to = proto(a[1]);
        if (from.params().length != to.params().length) throw mismatch(from, to);
        return handle(new Made(to, (v, values) -> {
          for (int i = 0; i < values.size(); i++) values.set(i, cast(v, values.get(i), to.params()[i], from.params()[i]));
          return cast(v, run(v, fn, values), from.ret(), to.ret());
        }));
      }
      case "permuteArguments": {
        Fn fn = fn(a[0]);
        int[] order = (int[]) a[2];
        if (order.length != fn.signature().params().length) throw new Vm.Thrown(new IllegalArgumentException("bad reorder array"));
        return handle(new Made(proto(a[1]), (v, values) -> run(v, fn, new ArrayList<>(Arrays.stream(order).mapToObj(values::get).toList()))));
      }
      case "foldArguments": case "collectArguments": {
        boolean fold = name.startsWith("fold");
        Fn fn = fn(a[0]), inner = fn(a[a.length - 1]);
        int at = a.length == 3 ? (int) a[1] : 0, taken = inner.signature().params().length;
        boolean gives = !inner.signature().ret().equals("V");
        // A fold keeps the arguments it computed from, a collection replaces them.
        String[] params = splice(fn.signature().params(), at, gives ? 1 : 0, fold ? new String[0] : inner.signature().params());
        return handle(new Made(new Proto(params, fn.signature().ret()), (v, values) -> {
          Object made = run(v, inner, new ArrayList<>(values.subList(at, at + taken)));
          if (!fold) values.subList(at, at + taken).clear();
          if (gives) values.add(at, made);
          return run(v, fn, values);
        }));
      }
      case "catchException": {
        Fn fn = fn(a[0]), handler = fn(a[2]);
        String type = descriptor(a[1]);
        int taken = handler.signature().params().length - 1;
        return handle(new Made(fn.signature(), (v, values) -> {
          List<Object> kept = new ArrayList<>(values.subList(0, taken));
          try { return run(v, fn, values); }
          catch (RuntimeException | StackOverflowError | OutOfMemoryError e) {
            Vm.Thrown thrown = v.thrown(e);
            if (!v.isInstance(thrown.value, type)) throw thrown;
            kept.add(0, thrown.value);
            return run(v, handler, kept);
          }
        }));
      }
      case "tryFinally": {
        Fn fn = fn(a[0]), cleanup = fn(a[1]);
        boolean gives = !fn.signature().ret().equals("V");
        int taken = cleanup.signature().params().length - (gives ? 2 : 1);
        return handle(new Made(fn.signature(), (v, values) -> {
          List<Object> after = new ArrayList<>(values.subList(0, taken));
          Object result;
          Vm.Thrown thrown = null;
          try { result = run(v, fn, values); }
          catch (RuntimeException | StackOverflowError | OutOfMemoryError e) { thrown = v.thrown(e); result = gives ? Vm.zero(fn.signature().ret()) : null; }
          if (gives) after.add(0, result);
          after.add(0, thrown == null ? null : thrown.value);
          result = run(v, cleanup, after);
          if (thrown != null) throw thrown;
          return result;
        }));
      }
      case "invoker": case "exactInvoker": {
        Proto called = proto(a[0]);
        return handle(new Made(new Proto(splice(called.params(), 0, 0, HANDLE), called.ret()), (v, values) -> {
          Fn fn = fn(Vm.ref(values.remove(0)));
          if (name.startsWith("exact") && !fn.signature().descriptor().equals(called.descriptor())) throw mismatch(fn.signature(), called);
          return call(v, fn, called, pack(values, called.params()));
        }));
      }
      default: throw new UnsupportedOperationException(STATICS + "." + name + desc);
    }
  }

  // ---- lookup ----

  /** MethodHandles.lookup() in this class. */
  static Obj lookup(String caller) {
    Obj out = new Obj(LOOKUP);
    out.data = new Where(caller);
    return out;
  }
  private record Where(String type) implements Bridge.Internal {}

  private static Obj member(Vm vm, String owner, String name, Proto type, boolean fixed) {
    Object[] params = Arrays.stream(type.params()).map(vm::classObject).toArray();
    for (String query : new String[]{"getDeclaredMethod", "getMethod"}) {
      for (String at = owner; at != null; at = query.equals("getMethod") || fixed ? null : vm.superType(at)) {
        try {
          Obj found = (Obj) GuestMember.lookup(vm, at, query + "(" + S + "[" + CLASS + ")" + METHOD, new Object[]{name, params});
          if (((GuestMember) found.data).returnType().equals(type.ret())) return found;
        } catch (Vm.Thrown e) { if (!(e.value instanceof NoSuchMethodException)) throw e; }
      }
    }
    throw new Vm.Thrown(new NoSuchMethodException("no such method: " + vm.binaryName(owner) + "." + name + type));
  }
  private static int modifiers(Vm vm, Obj member) { return (int) vm.call(member, "getModifiers", "()I"); }

  private static Obj field(Vm vm, String owner, String name, String type, boolean isStatic) {
    for (String at = owner; at != null; at = vm.superType(at)) {
      try {
        Obj found = (Obj) GuestMember.lookup(vm, at, "getDeclaredField(" + S + ")" + FIELD, new Object[]{name});
        if (!((GuestMember) found.data).returnType().equals(type)) continue;
        if (Modifier.isStatic(modifiers(vm, found)) != isStatic) throw new Vm.Thrown(new IllegalAccessException(
            "no such field: " + vm.binaryName(owner) + "." + name + "/" + vm.binaryName(type)));
        return found;
      } catch (Vm.Thrown e) { if (!(e.value instanceof NoSuchFieldException)) throw e; }
    }
    throw new Vm.Thrown(new NoSuchFieldException("no such field: " + vm.binaryName(owner) + "." + name + "/" + type));
  }

  private static Fn method(Vm vm, String owner, Obj member, boolean special) {
    GuestMember m = (GuestMember) member.data;
    boolean isStatic = Modifier.isStatic(modifiers(vm, member)), face = (int) vm.call(vm.classObject(m.owner()), "isInterface", "()Z") != 0;
    if (!isStatic && Vm.reference(owner) && !m.owner().equals(O)) owner = m.owner().equals(owner) || vm.definition(m.owner()) == null ? owner : m.owner();
    else owner = m.owner();
    return new Dynamic.Handle(isStatic ? 4 : special ? 7 : face ? 8 : 5, DexFile.methodRef(owner, m.name(), m.params(), m.returnType()), null);
  }
  private static FieldRef ref(Obj member) {
    GuestMember m = (GuestMember) member.data;
    return DexFile.fieldRef(m.owner(), m.returnType(), m.name());
  }

  private static Object onLookup(Vm vm, String name, String desc, Object self, Object[] a) {
    switch (name) {
      case "lookupClass": return vm.classObject(((Where) ((Obj) self).data).type);
      case "lookupModes": return 15;
      case "in": return lookup(descriptor(a[0]));
      case "findClass": return vm.callStatic(CLASS, "forName", "(" + S + ")" + CLASS, a[0]);
      case "toString": return vm.binaryName(((Where) ((Obj) self).data).type);
      case "findVirtual": case "findStatic": case "findSpecial": {
        Obj found = member(vm, descriptor(a[0]), (String) a[1], proto(a[2]), false);
        if (Modifier.isStatic(modifiers(vm, found)) != name.equals("findStatic")) throw new Vm.Thrown(new IllegalAccessException(
            "no such method: " + vm.binaryName(descriptor(a[0])) + "." + a[1] + proto(a[2])));
        return handle(method(vm, descriptor(a[0]), found, name.equals("findSpecial")));
      }
      case "findConstructor": {
        String owner = descriptor(a[0]);
        Object[] params = Arrays.stream(proto(a[1]).params()).map(vm::classObject).toArray();
        GuestMember.lookup(vm, owner, "getDeclaredConstructor([" + CLASS + ")Ljava/lang/reflect/Constructor;", new Object[]{params});
        return handle(new Dynamic.Handle(6, DexFile.methodRef(owner, "<init>", proto(a[1]).params(), "V"), null));
      }
      case "findGetter": case "findSetter": case "findStaticGetter": case "findStaticSetter": {
        boolean isStatic = name.contains("Static");
        return handle(new Dynamic.Handle((name.endsWith("Setter") ? 0 : 1) + (isStatic ? 0 : 2), null,
            ref(field(vm, descriptor(a[0]), (String) a[1], descriptor(a[2]), isStatic))));
      }
      case "findVarHandle": case "findStaticVarHandle": {
        boolean isStatic = name.contains("Static");
        return variable(vm, field(vm, descriptor(a[0]), (String) a[1], descriptor(a[2]), isStatic), isStatic);
      }
      case "unreflectVarHandle": return variable(vm, (Obj) a[0], Modifier.isStatic(modifiers(vm, (Obj) a[0])));
      case "unreflect": return handle(method(vm, ((GuestMember) ((Obj) a[0]).data).owner(), (Obj) a[0], false));
      case "unreflectSpecial": return handle(method(vm, ((GuestMember) ((Obj) a[0]).data).owner(), (Obj) a[0], true));
      case "unreflectConstructor": {
        GuestMember m = (GuestMember) ((Obj) a[0]).data;
        return handle(new Dynamic.Handle(6, DexFile.methodRef(m.owner(), "<init>", m.params(), "V"), null));
      }
      case "unreflectGetter": case "unreflectSetter":
        return handle(new Dynamic.Handle((name.endsWith("Setter") ? 0 : 1) + (Modifier.isStatic(modifiers(vm, (Obj) a[0])) ? 0 : 2), null, ref((Obj) a[0])));
      default: throw new UnsupportedOperationException(LOOKUP + "." + name + desc);
    }
  }

  // ---- types ----

  private static String unwrapped(String type) { return BOXES.entrySet().stream().filter(e -> e.getValue().equals(type)).map(Map.Entry::getKey).findFirst().orElse(type); }

  private static Object onType(Vm vm, String name, String desc, Object self, Object[] a) {
    if (self == null) return vm.dynamic.type(switch (name + desc.substring(0, desc.indexOf(')') + 1)) {
      case "methodType(" + CLASS + ")" -> new Proto(new String[0], descriptor(a[0]));
      case "methodType(" + CLASS + CLASS + ")" -> new Proto(new String[]{descriptor(a[1])}, descriptor(a[0]));
      case "methodType(" + CLASS + "[" + CLASS + ")" -> new Proto(descriptors(a[1]), descriptor(a[0]));
      case "methodType(" + CLASS + "Ljava/util/List;)" -> new Proto(list(vm, a[1]), descriptor(a[0]));
      case "methodType(" + CLASS + CLASS + "[" + CLASS + ")" -> new Proto(splice(descriptors(a[2]), 0, 0, descriptor(a[1])), descriptor(a[0]));
      case "methodType(" + CLASS + TYPE + ")" -> new Proto(proto(a[1]).params(), descriptor(a[0]));
      case "genericMethodType(I)" -> new Proto(java.util.Collections.nCopies((int) a[0], O).toArray(String[]::new), O);
      case "fromMethodDescriptorString(" + S + "Ljava/lang/ClassLoader;)" -> {
        MethodKey key = new MethodKey("", (String) a[0]);
        yield new Proto(key.params, key.ret);
      }
      default -> throw new UnsupportedOperationException(TYPE + "." + name + desc);
    });
    Proto t = proto(self);
    return switch (name) {
      case "parameterCount" -> t.params().length;
      case "parameterType" -> vm.classObject(t.params()[(int) a[0]]);
      case "returnType" -> vm.classObject(t.ret());
      case "parameterArray" -> {
        Object[] all = Arrays.stream(t.params()).map(vm::classObject).toArray();
        vm.registerArray(all, "[" + CLASS);
        yield all;
      }
      case "parameterList" -> new ArrayList<>(Arrays.stream(t.params()).map(vm::classObject).toList());
      case "toMethodDescriptorString", "descriptorString" -> t.descriptor();
      case "changeReturnType" -> vm.dynamic.type(new Proto(t.params(), descriptor(a[0])));
      case "changeParameterType" -> vm.dynamic.type(new Proto(splice(t.params(), (int) a[0], 1, descriptor(a[1])), t.ret()));
      case "insertParameterTypes" -> vm.dynamic.type(new Proto(splice(t.params(), (int) a[0], 0,
          desc.contains("List;") ? list(vm, a[1]) : descriptors(a[1])), t.ret()));
      case "appendParameterTypes" -> vm.dynamic.type(new Proto(splice(t.params(), t.params().length, 0,
          desc.contains("List;") ? list(vm, a[0]) : descriptors(a[0])), t.ret()));
      case "dropParameterTypes" -> vm.dynamic.type(new Proto(splice(t.params(), (int) a[0], (int) a[1] - (int) a[0]), t.ret()));
      case "generic" -> vm.dynamic.type(new Proto(java.util.Collections.nCopies(t.params().length, O).toArray(String[]::new), O));
      case "wrap" -> vm.dynamic.type(new Proto(Arrays.stream(t.params()).map(p -> BOXES.getOrDefault(p, p)).toArray(String[]::new), BOXES.getOrDefault(t.ret(), t.ret())));
      case "unwrap" -> vm.dynamic.type(new Proto(Arrays.stream(t.params()).map(Handles::unwrapped).toArray(String[]::new), unwrapped(t.ret())));
      case "erase" -> vm.dynamic.type(new Proto(Arrays.stream(t.params()).map(p -> Vm.reference(p) ? O : p).toArray(String[]::new), Vm.reference(t.ret()) ? O : t.ret()));
      case "lastParameterType" -> vm.classObject(t.params().length == 0 ? "V" : t.params()[t.params().length - 1]);
      case "hasWrappers" -> !unwrapped(t.ret()).equals(t.ret()) || Arrays.stream(t.params()).anyMatch(p -> !unwrapped(p).equals(p)) ? 1 : 0;
      case "hasPrimitives" -> !Vm.reference(t.ret()) || Arrays.stream(t.params()).anyMatch(p -> !Vm.reference(p)) ? 1 : 0;
      case "equals" -> a[0] instanceof Obj other && other.data instanceof Proto p && p.descriptor().equals(t.descriptor()) ? 1 : 0;
      case "hashCode" -> t.descriptor().hashCode();
      case "toString" -> t.toString();
      default -> throw new UnsupportedOperationException(TYPE + "." + name + desc);
    };
  }

  // ---- variables ----

  /** A field, an array's elements (no owner), or numbers inside a byte array (an order). */
  private record Var(String owner, String name, String type, boolean isStatic, boolean isFinal, ByteOrder order) implements Bridge.Internal {
    String[] coordinates() {
      return owner == null ? new String[]{order == null ? "[" + type : "[B", "I"} : isStatic ? new String[0] : new String[]{owner};
    }
  }
  private static Obj variable(Var v) {
    Obj out = new Obj(VAR);
    out.data = v;
    return out;
  }
  private static Obj variable(Vm vm, Obj field, boolean isStatic) {
    GuestMember m = (GuestMember) field.data;
    return variable(new Var(m.owner(), m.name(), m.returnType(), isStatic, Modifier.isFinal(modifiers(vm, field)), null));
  }

  private static Slot slot(Vm vm, Var v, List<Object> at) {
    if (v.owner != null) {
      Object receiver = v.isStatic ? null : Vm.ref(at.get(0));
      if (!v.isStatic && receiver == null) throw new Vm.Thrown(new NullPointerException());
      return vm.slot(v.owner, v.name, v.type, receiver);
    }
    Object array = Vm.ref(at.get(0));
    int index = (int) at.get(1);
    if (array == null) throw new Vm.Thrown(new NullPointerException());
    if (v.order != null) return bytes((byte[]) array, index, v.type, v.order);
    if (index < 0 || index >= java.lang.reflect.Array.getLength(array)) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException(
        "Index " + index + " out of bounds for length " + java.lang.reflect.Array.getLength(array)));
    return new Slot() { // as sun.misc.Unsafe guards a table's slots
      Object get() { synchronized (array) { return Interpreter.arrayGet(array, index); } }
      void set(Object value) { synchronized (array) { Interpreter.arrayPut(vm, array, index, value); } }
      boolean compareAndSet(Object expected, Object value) {
        synchronized (array) {
          Object now = get();
          if (Vm.reference(v.type) ? Interpreter.identity(now) != Interpreter.identity(expected) : !now.equals(expected)) return false;
          set(value);
          return true;
        }
      }
    };
  }

  private static Slot bytes(byte[] array, int index, String type, ByteOrder order) {
    ByteBuffer b = ByteBuffer.wrap(array).order(order);
    return new Slot() {
      Object get() {
        synchronized (array) {
          return switch (type) {
            case "S" -> (int) b.getShort(index);
            case "C" -> (int) b.getChar(index);
            case "I", "F" -> b.getInt(index);
            default -> b.getLong(index);
          };
        }
      }
      void set(Object value) {
        synchronized (array) {
          switch (type) {
            case "S", "C" -> b.putShort(index, (short) (int) value);
            case "I", "F" -> b.putInt(index, (int) value);
            default -> b.putLong(index, (long) value);
          }
        }
      }
      boolean compareAndSet(Object expected, Object value) {
        synchronized (array) {
          if (!get().equals(expected)) return false;
          set(value);
          return true;
        }
      }
    };
  }

  /** A signature-polymorphic call on a VarHandle. */
  static Object access(Vm vm, Obj self, String name, Proto call, Object[] words) {
    Var v = (Var) self.data;
    String[] coordinates = v.coordinates();
    List<Object> values = unpack(words, call.params());
    int extra = call.params().length - coordinates.length;
    int wanted = name.startsWith("get") && !name.startsWith("getAnd") ? 0 : name.startsWith("compareAnd") || name.startsWith("weakCompare") ? 2 : 1;
    if (extra != wanted) throw new Vm.Thrown(new WrongMethodTypeException("cannot convert MethodHandle for " + name + " to " + call));
    for (int i = 0; i < coordinates.length; i++) values.set(i, convert(vm, values.get(i), call.params()[i], coordinates[i]));
    Object[] given = new Object[extra];
    for (int i = 0; i < extra; i++) {
      String from = call.params()[coordinates.length + i];
      if (!convertible(vm, from, v.type)) throw new Vm.Thrown(new WrongMethodTypeException(name + call));
      given[i] = convert(vm, values.get(coordinates.length + i), from, v.type);
    }
    if (v.isFinal && wanted > 0) throw new Vm.Thrown(new UnsupportedOperationException());
    Slot slot = slot(vm, v, values);
    Object result;
    if (wanted == 0) result = slot.get();
    else if (name.startsWith("set")) { slot.set(given[0]); return null; }
    else if (name.endsWith("Set") || name.startsWith("compareAndSet") || name.startsWith("weakCompareAndSet")) {
      if (wanted == 2) return convert(vm, slot.compareAndSet(given[0], given[1]) ? 1 : 0, "Z", call.ret());
      result = change(v, slot, name, given[0]);
    } else if (wanted == 2) { // compareAndExchange: what was there
      do {
        result = slot.get();
        if (Vm.reference(v.type) ? Interpreter.identity(result) != Interpreter.identity(given[0]) : !result.equals(given[0])) break;
      } while (!slot.compareAndSet(given[0], given[1]));
    } else result = change(v, slot, name, given[0]);
    return convert(vm, result, v.type, call.ret());
  }

  private static Object change(Var v, Slot slot, String name, Object by) {
    for (;;) {
      Object before = slot.get(), next;
      if (name.startsWith("getAndSet")) next = by;
      else if (name.startsWith("getAndAdd")) next = switch (v.type) {
        case "J" -> (long) before + (long) by;
        case "F" -> Float.floatToRawIntBits(Float.intBitsToFloat((int) before) + Float.intBitsToFloat((int) by));
        case "D" -> Double.doubleToRawLongBits(Double.longBitsToDouble((long) before) + Double.longBitsToDouble((long) by));
        case "S" -> (int) (short) ((int) before + (int) by);
        case "B" -> (int) (byte) ((int) before + (int) by);
        case "C" -> (int) (char) ((int) before + (int) by);
        default -> (int) before + (int) by;
      };
      else {
        long a = ((Number) before).longValue(), b = ((Number) by).longValue();
        long bits = name.startsWith("getAndBitwiseOr") ? a | b : name.startsWith("getAndBitwiseAnd") ? a & b : a ^ b;
        next = v.type.equals("J") ? (Object) bits : (Object) (int) bits;
      }
      if (slot.compareAndSet(before, next)) return before;
    }
  }

  private static Object onVariable(Vm vm, String name, String desc, Object self, Object[] a) {
    if (self == null) {
      switch (name) {
        case "fullFence" -> VarHandle.fullFence();
        case "acquireFence" -> VarHandle.acquireFence();
        case "releaseFence" -> VarHandle.releaseFence();
        case "loadLoadFence" -> VarHandle.loadLoadFence();
        case "storeStoreFence" -> VarHandle.storeStoreFence();
        default -> throw new UnsupportedOperationException(VAR + "." + name + desc);
      }
      return null;
    }
    Var v = (Var) ((Obj) self).data;
    return switch (name) {
      case "varType" -> vm.classObject(v.type);
      case "coordinateTypes" -> new ArrayList<>(Arrays.stream(v.coordinates()).map(vm::classObject).toList());
      case "isAccessModeSupported" -> {
        String mode = vm.text(a[0]);
        boolean number = "BSCIJFD".contains(v.type), bits = "BSCIJZ".contains(v.type);
        yield mode.startsWith("GET") && !mode.startsWith("GET_AND") || !v.isFinal
            && (mode.contains("_ADD") ? number : !mode.contains("BITWISE") || bits) ? 1 : 0;
      }
      case "toString" -> "VarHandle[varType=" + vm.binaryName(v.type) + "]";
      default -> throw new UnsupportedOperationException(VAR + "." + name + desc);
    };
  }

  static Core.Op op(String owner, String name, String desc) {
    return switch (owner) {
      case HANDLE -> (vm, self, a) -> onHandle(vm, name, desc, self, a);
      case STATICS -> (vm, self, a) -> onStatics(vm, name, desc, a);
      case LOOKUP -> (vm, self, a) -> onLookup(vm, name, desc, self, a);
      case TYPE -> (vm, self, a) -> onType(vm, name, desc, self, a);
      default -> (vm, self, a) -> onVariable(vm, name, desc, self, a);
    };
  }
}
