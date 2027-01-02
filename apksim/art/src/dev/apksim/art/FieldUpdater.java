package dev.apksim.art;

/** Field updaters in the guest class space. Read-modify-write is a compare-and-set on the field itself. */
final class FieldUpdater {
  private static final String PREFIX = "Ljava/util/concurrent/atomic/Atomic";

  private final String owner, name, type;
  private final boolean reference;
  /** The field, once a DEX class turned out to declare it. */
  private DexClass.Field field;

  FieldUpdater(String owner, String name, String type) {
    this.owner = owner;
    this.name = name;
    this.type = type;
    reference = Vm.reference(type);
  }

  String owner() { return owner; }
  String name() { return name; }
  String type() { return type; }

  /** The same field gives the same Unsafe offset (UnsafeMemory looks it up by equality). */
  @Override public boolean equals(Object o) {
    return o instanceof FieldUpdater f && owner.equals(f.owner) && name.equals(f.name) && type.equals(f.type);
  }
  @Override public int hashCode() { return owner.hashCode() * 31 + name.hashCode(); }

  Slot slot(Vm vm, Object o) {
    if (!vm.isInstance(o, owner)) throw new ClassCastException(owner);
    DexClass.Field f = field;
    if (f == null) {
      DexClass d = vm.definition(owner);
      field = f = d == null ? null : d.field(name, type, false);
    }
    return f == null || !(o instanceof Inst i) ? vm.slot(owner, name, type, o)
        : reference ? Slot.ref(i.refs, f.slot()) : Slot.prim(i.prims, f.slot(), Vm.wide(type));
  }

  /** A value to store, if the field can hold it. */
  Object check(Vm vm, Object value) {
    if (reference && Vm.ref(value) != null && !vm.isInstance(value, type)) throw new ClassCastException(type);
    return value;
  }

  static boolean handles(String owner) {
    return owner.equals(PREFIX + "ReferenceFieldUpdater;") || owner.equals(PREFIX + "IntegerFieldUpdater;")
        || owner.equals(PREFIX + "LongFieldUpdater;");
  }

  static Object invoke(Vm vm, String owner, String method, Object receiver, Object[] args) {
    if (method.equals("newUpdater")) {
      String type = args.length == 3 ? ((Vm.Type) args[1]).descriptor() : owner.contains("Long") ? "J" : "I";
      Vm.Obj updater = new Vm.Obj(owner);
      updater.data = new FieldUpdater(((Vm.Type) args[0]).descriptor(), (String) args[args.length - 1], type);
      return updater;
    }
    FieldUpdater updater = (FieldUpdater) ((Vm.Obj) receiver).data;
    return updater.apply(vm, method, args);
  }

  Object apply(Vm vm, String method, Object[] args) {
    Slot slot = slot(vm, args[0]);
    boolean function = method.contains("pdate") || method.contains("ccumulate");
    if (args.length > 1 && !function) check(vm, args[args.length - 1]);
    switch (method) {
      case "get" -> { return slot.get(); }
      case "set", "lazySet" -> { slot.set(args[1]); return null; }
      case "compareAndSet", "weakCompareAndSet" -> { return slot.compareAndSet(args[1], args[2]) ? 1 : 0; }
    }
    while (true) {
      Object prev = slot.get(), value;
      switch (method) {
        case "getAndSet" -> value = args[1];
        case "getAndIncrement", "getAndDecrement", "incrementAndGet", "decrementAndGet", "addAndGet", "getAndAdd" -> {
          long delta = args.length == 2 ? ((Number) args[1]).longValue() : method.toLowerCase(java.util.Locale.ROOT).contains("decrement") ? -1 : 1;
          if (type.equals("I")) value = (int) prev + (int) delta;
          else value = (long) prev + delta;
        }
        case "getAndUpdate", "updateAndGet" -> value = check(vm, function(vm, args[1], prev));
        case "getAndAccumulate", "accumulateAndGet" -> value = check(vm, function(vm, args[2], prev, args[1]));
        default -> throw new UnsupportedOperationException("field updater " + method);
      }
      if (slot.compareAndSet(prev, value)) return method.startsWith("get") ? prev : value;
    }
  }

  /** Calls the app's operator: an IntUnaryOperator, a LongBinaryOperator, a BinaryOperator and so on. */
  private Object function(Vm vm, Object operator, Object... values) {
    if (reference) return vm.call(operator, "apply", values.length == 1 ? "(Ljava/lang/Object;)Ljava/lang/Object;" : "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", values);
    return vm.call(operator, type.equals("I") ? "applyAsInt" : "applyAsLong", "(" + type.repeat(values.length) + ")" + type, values);
  }
}
