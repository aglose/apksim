package dev.apksim.art;

import dev.apksim.dex.DexFile.MethodRef;

/** A DEX method reference as one kind of call uses it, resolved once, with the receiver classes seen lately. */
final class MethodLink extends CallTarget {
  static final int VIRTUAL = 0, DIRECT = 1, STATIC = 2, SUPER = 3;

  /**
   * The method a receiver class reaches. Null: the platform implements it (or a peer intercepts it), and the link
   * itself is the target.
   */
  record Cached(MethodLink link, DexClass cls, DexMethod method, CallTarget target) {}
  private static final Cached NONE = new Cached(null, null, null, null);
  /** The lookups of a class that none has asked, never written to. */
  static final Cached[] EMPTY = new Cached[1];
  private static int ids;

  final Vm vm;
  /** The class that the reference names. */
  final String owner;
  final MethodKey key;
  final int kind;
  /** The calling class where the answer depends on it, else null. */
  final DexClass caller;
  final int words;
  /** java.lang.Object's constructor: there is nothing to run. */
  final boolean nothing;
  /** Spreads links over the per-class lookup tables. Equal numbers only cost speed. */
  private final int id = ids++;

  /** What this site reached last. Sites that see several classes find the others in their class's table. */
  Cached cache = NONE;
  /** How often a receiver's class was not the one in the cache. */
  int turns;
  /** Direct code for a library method that this site calls often. */
  CallCode hosted;
  /** How the platform answers the receivers seen here. */
  PlatformCall known;
  /** The framework's Java method that hosted calls. */
  java.lang.reflect.Method reached;
  private int calls, refused;
  private boolean absent;
  /** A static call's method once its class has been initialized. */
  DexMethod target;

  MethodLink(Vm vm, MethodRef ref, int kind, DexClass caller) {
    this.vm = vm;
    owner = ref.owner().intern();
    this.kind = kind;
    this.caller = caller;
    key = vm.key(ref.name(), ref.descriptor());
    words = key.words.length + (kind == STATIC ? 0 : 1);
    nothing = kind == DIRECT && key == vm.constructorKey && owner.equals("Ljava/lang/Object;");
  }

  /** Reflection checks the access rights of the class that calls it. */
  static boolean callerSensitive(String owner) {
    return owner.startsWith("Ljava/lang/reflect/") || owner.equals("Ljava/lang/Class;") || owner.equals("Ljava/lang/ClassLoader;")
        || owner.equals(Handles.STATICS);
  }

  Cached find(Inst receiver) {
    DexClass c = receiver.cls;
    Cached k = cache;
    if (k.cls == c) return k;
    Cached[] all = c.lookups;
    k = all[id & all.length - 1];
    turns++;
    return k != null && k.link == this ? k : lookup(receiver);
  }

  private Cached lookup(Inst receiver) {
    DexClass c = receiver.cls;
    DexMethod m = resolve(receiver);
    Cached k = new Cached(this, c, m, m == null ? this : m);
    synchronized (c.cacheLock()) {
      Cached[] all = c.lookups;
      if (all == EMPTY) c.lookups = all = new Cached[4];
      if (all[id & all.length - 1] != null && all.length < 256) {
        Cached[] more = new Cached[all.length * 2];
        for (Cached old : all) if (old != null) more[old.link.id & more.length - 1] = old;
        c.lookups = all = more;
      }
      all[id & all.length - 1] = k;
    }
    return cache = k;
  }

  private DexMethod resolve(Inst receiver) {
    if (key.intrinsic) return null;
    String owner = kind == VIRTUAL ? receiver.type : this.owner;
    DexClass named = vm.definition(this.owner);
    DexMethod declared = named == null ? null : named.declared(key), m;
    if (kind == VIRTUAL) m = receiver.cls.select(declared, key);
    else if (named == null) return null;
    else if (kind == SUPER && !named.isInterface && caller != null && caller.superclass() != null
        && caller.superclass().subclassOf(named)) {
      // The caller's superclass decides, even when the reference names a class further up.
      m = caller.superclass().select(null, key);
    } else m = declared != null ? declared : key.name.equals("<init>") ? null : named.defaultMethod(key);
    if (m == null) return null;
    if (m.isStatic()) throw new Vm.Thrown(new IncompatibleClassChangeError(m.toString()));
    if (m.code == 0 && (m.access & 0x100) == 0) throw new Vm.Thrown(new AbstractMethodError(m.toString()));
    return m;
  }

  /** The static method to run, after its class's initializer. Null: the platform implements it. */
  DexMethod findStatic() {
    DexMethod m = target;
    return m != null || absent ? m : linkStatic();
  }

  private DexMethod linkStatic() {
    DexClass d = vm.definition(owner);
    DexMethod m = d == null ? null : d.declared(key);
    if (m == null) {
      absent = true;
      return null;
    }
    if (!m.isStatic()) throw new Vm.Thrown(new IncompatibleClassChangeError(m.toString()));
    m.owner.initialize();
    // While its initializer runs, only this thread may use the class.
    if (m.owner.ready) target = m;
    return m;
  }

  /** The code a receiver, which is not null, reaches. This link itself is the target for platform methods. */
  CallCode code(Object receiver) {
    if (receiver == null) throw new NullPointerException();
    if (!(receiver instanceof Inst o)) return code(vm);
    return find(o).target.code(vm);
  }

  CallCode staticCode() {
    DexMethod m = findStatic();
    return (m == null ? this : m).code(vm);
  }

  @Override MethodKey key() { return key; }
  @Override boolean receiver() { return kind != STATIC; }
  @Override Object run(Vm vm, long[] p, Object[] r) { return platform(p, r); }

  /** Null when each call has to go through dispatch. A site gives up on receivers that are always different. */
  PlatformCall learn(Object receiver) {
    if (refused > 16) return null;
    PlatformCall more = PlatformCall.add(known, this, receiver);
    if (more == known) { refused++; return null; }
    return known = more;
  }

  /** On a compiler thread. */
  synchronized void host(Object receiver) {
    if (caller != null && caller.type.startsWith(GuestDex.PREFIX) && (key.name.equals("load") || key.name.equals("loadLibrary"))) return;
    CallShapes.Shape shape = CallShapes.of(key, kind != STATIC);
    if (shape == null) return;
    prepare();
    CallCode direct = HostCalls.of(this, CallShapes.adapter(shape, this, vm));
    if (direct == null) direct = HostCalls.framework(this, receiver, CallShapes.adapter(shape, this, vm));
    java.lang.invoke.VarHandle.releaseFence(); // callers read these without a lock
    if (direct == null || !vm.jit.hosts(this)) return;
    entry = hosted = direct;
  }

  /** Every call goes through dispatch again. */
  synchronized void unhost() {
    hosted = null;
    entry = CallShapes.adapter(CallShapes.of(key, kind != STATIC), this, vm);
    calls = 0;
  }

  /** A call the platform answers. A primitive result goes to p[0]. */
  Object platform(long[] p, Object[] r) {
    if (++calls == HostCalls.THRESHOLD && Jit.THRESHOLD != Long.MAX_VALUE) vm.jit.host(this, kind == STATIC ? null : r[0]);
    if (calls > 1 && !vm.mocks.asks(key)) {
      Object receiver = kind == STATIC ? null : r[0];
      PlatformCall call = PlatformCall.find(known, receiver);
      if (call == null) call = learn(receiver);
      if (call != null) return Vm.store(call.run(this, receiver, p, r), key.returns, p, this);
    }
    Object[] w = Interpreter.box(key, kind != STATIC, p, r);
    Object result = vm.dispatch(kind == VIRTUAL ? vm.receiverType(w[0], owner) : owner, key,
        kind == STATIC ? null : w[0], w, caller == null ? null : caller.type);
    return Vm.store(result, key.returns, p, this);
  }

  @Override public String toString() { return owner + "." + key; }
}
