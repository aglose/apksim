package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.dex.DexFile.MethodRef;
import dev.apksim.dex.HiddenApiShape;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReferenceArray;

/** A class of the APK. Members are decoded only for classes the app touches. */
final class DexClass {
  static final long[] NO_PRIMS = {};
  static final Object[] NO_REFS = {};

  /** A field's place: a slot of prims or refs, in each instance or in the class for a static one. */
  record Field(DexClass owner, int access, String name, String type, int slot) {
    boolean isStatic() { return (access & 8) != 0; }
    boolean isVolatile() { return (access & 0x40) != 0; }
  }

  final Vm vm;
  final String type, parent;
  final boolean isInterface;
  final int access;
  final String[] interfaces;
  final DexFile file;
  final DexLinks links;
  final TestDependencies.Probe probe;
  final Methods methods;
  private final Fields fields;
  /** The first ancestor outside the APK: the class whose methods an inherited platform call names. */
  final String platformParent;
  /** Slots of an instance, including inherited ones. */
  final int prims, refs;
  final long[] staticPrims;
  final Object[] staticRefs;
  final boolean overridesEquality, hasFinals;
  /** The library that reads ART's own tables for hidden members: its methods are answered (HiddenApiShape). */
  private final boolean hiddenApis;
  private final boolean hasDefaults;

  private final DexClass superclass;
  private DexMethod equalsMethod, hashMethod;
  // Class initialization. The lock is this object, independent of the guest monitor for Foo.class. It is held while the
  // app's initializer runs, which may wait for a thread that uses the class: nothing else may take it (cacheLock).
  private boolean started;
  volatile boolean ready;
  Throwable failure;

  /** A method that every loaded subclass inherits. Compiled code which went straight to it asks first whether that still holds. */
  static final class Sole {
    boolean holds = true;
  }
  // Both are guarded by vm.hierarchy.
  private List<DexClass> below;
  private Map<MethodKey, Sole> soles;

  /** Null when a loaded subclass declares the method too. */
  Sole sole(MethodKey key) {
    synchronized (vm.hierarchy) {
      Sole known = soles == null ? null : soles.get(key);
      if (known != null) return known;
      if (declaredBelow(key)) return null;
      if (soles == null) soles = new HashMap<>();
      soles.put(key, known = new Sole());
      return known;
    }
  }

  private boolean declaredBelow(MethodKey key) {
    if (below != null) for (DexClass c : below) if (c.methods.containsKey(key) || c.declaredBelow(key)) return true;
    return false;
  }

  /** Tells the classes above of this one before anybody can have an instance of it. */
  private void join() {
    if (superclass == null) return;
    synchronized (vm.hierarchy) {
      if (superclass.below == null) superclass.below = new ArrayList<>(2);
      superclass.below.add(this);
      for (DexClass d = superclass; d != null; d = d.superclass) if (d.soles != null) d.soles.entrySet().removeIf(e -> {
        if (!methods.containsKey(e.getKey())) return false;
        e.getValue().holds = false;
        return true;
      });
    }
  }

  /** Method lookups by call site, for sites that see several classes. A slot is replaced on collision. */
  MethodLink.Cached[] lookups = MethodLink.EMPTY;
  /** Types this class was found to be, and not to be, an instance of. TypeLink grows them. */
  TypeLink[] is = TypeLink.EMPTY, isNot = TypeLink.EMPTY;
  /** Links whose answer depends on the calling class: invoke-super and caller-sensitive platform methods. */
  private Map<Integer, MethodLink> own;
  private String absent;
  private volatile boolean checked;
  private static int ids;
  /** As MethodKey.id. */
  final int id = ids += 0x61c88647;

  DexClass(Vm vm, DexFile file, DexLinks links, int index) {
    this.vm = vm;
    this.file = file;
    this.links = links;
    type = file.className(index).intern();
    probe = vm.dependencies == null ? null : vm.dependencies.probe(type);
    access = file.classAccess(index);
    isInterface = (access & 0x200) != 0;
    int offset = file.classDefOffset(index);
    int superType = file.i32(offset + 8);
    parent = superType == -1 ? null : file.type(superType).intern();
    superclass = parent == null ? null : vm.definition(parent);
    platformParent = superclass == null ? parent : superclass.platformParent;
    int list = file.i32(offset + 12);
    interfaces = list == 0 ? new String[0] : file.typeList(list);
    int p = superclass == null ? 0 : superclass.prims, r = superclass == null ? 0 : superclass.refs;
    int data = file.i32(offset + 24);
    long[] sp = NO_PRIMS;
    Object[] sr = NO_REFS;
    boolean finals = false, defaults = false, hidden = false;
    if (data != 0) {
      DexFile.Cursor cur = file.new Cursor(data);
      int sf = cur.uleb(), inf = cur.uleb(), dm = cur.uleb(), vm1 = cur.uleb();
      methods = new Methods((long) dm + vm1);
      int values = file.i32(offset + 28);
      DexFile.Cursor encoded = file.new Cursor(values);
      int count = values == 0 ? 0 : encoded.uleb();
      int nsp = 0, nsr = 0, declared = 0;
      fields = new Fields((long) sf + inf);
      sp = sf == 0 ? NO_PRIMS : new long[sf];
      sr = sf == 0 ? NO_REFS : new Object[sf];
      for (int n : new int[]{sf, inf}) {
        int field = 0;
        for (int i = 0; i < n; i++) {
          field += cur.uleb();
          int flags = cur.uleb();
          char kind = file.fieldKind(field);
          boolean stat = (flags & 8) != 0, ref = kind == 'L' || kind == '[';
          finals |= !stat && (flags & 16) != 0;
          int slot = stat ? ref ? nsr++ : nsp++ : ref ? r++ : p++;
          fields.set(declared++, field, flags, slot);
          if (stat && i < count) {
            Object value = constant(encoded);
            if (ref) sr[slot] = value;
            else sp[slot] = value instanceof Long wide ? wide : (int) value;
          }
        }
      }
      if (nsp < sp.length) sp = nsp == 0 ? NO_PRIMS : java.util.Arrays.copyOf(sp, nsp);
      if (nsr < sr.length) sr = nsr == 0 ? NO_REFS : java.util.Arrays.copyOf(sr, nsr);
      hidden = dm != 0 && HiddenApiShape.possible(file) && HiddenApiShape.isLibrary(file, cur.p, dm);
      for (int n : new int[]{dm, vm1}) {
        int method = 0;
        for (int i = 0; i < n; i++) {
          method += cur.uleb();
          int flags = cur.uleb(), code = cur.uleb();
          methods.add(method, flags, code);
          defaults |= isInterface && (flags & 8) == 0 && code != 0;
        }
      }
    } else {
      methods = new Methods(0);
      fields = new Fields(0);
    }
    prims = p;
    refs = r;
    staticPrims = sp;
    staticRefs = sr;
    hasFinals = finals;
    hiddenApis = hidden;
    hasDefaults = defaults;
    // A library superclass brings its own: AbstractList's equality, an exception's text, an enum's order.
    overridesEquality = (superclass != null ? superclass.overridesEquality
            : parent != null && HostApi.boot(parent) && !parent.equals("Ljava/lang/Object;"))
        || methods.containsKey(vm.equalsKey) || methods.containsKey(vm.hashKey)
        || methods.containsKey(vm.key("toString", "()Ljava/lang/String;"))
        || methods.containsKey(vm.key("compareTo", "(Ljava/lang/Object;)I"));
    join();
  }

  /** The declared fields, each as three numbers until somebody asks for it. Set before publication, but for the resolved ones. */
  final class Fields {
    private static final int STRIDE = 3; // field index, access flags, slot
    private final int[] table;
    private final Field[] resolved;

    Fields(long n) {
      if (n < 0 || n > file.fieldIdsSize() || n > 65536) throw new IllegalArgumentException("bad DEX field count");
      table = n == 0 ? NO_FIELDS : new int[(int) n * STRIDE];
      resolved = n == 0 ? NONE_RESOLVED : new Field[(int) n];
    }

    private void set(int i, int index, int flags, int slot) {
      table[i * STRIDE] = index;
      table[i * STRIDE + 1] = flags;
      table[i * STRIDE + 2] = slot;
    }

    int count() { return resolved.length; }

    /** Threads may race to make equal records. */
    Field at(int i) {
      Field f = resolved[i];
      if (f != null) return f;
      FieldRef ref = file.field(table[i * STRIDE]);
      return resolved[i] = new Field(DexClass.this, table[i * STRIDE + 1], ref.name(), ref.type(), table[i * STRIDE + 2]);
    }

    Field get(String name, String type) {
      for (int i = 0; i < resolved.length; i++) {
        Field f = resolved[i];
        if (f != null ? f.name.equals(name) && f.type.equals(type) : file.fieldIs(table[i * STRIDE], name, type)) return at(i);
      }
      return null;
    }
  }
  private static final int[] NO_FIELDS = {};

  /** A static method that android.os.HiddenMembers (art/kit) answers, under another name when R8 has renamed it. */
  static final class Answered extends DexMethod {
    final String answer;
    Answered(DexClass owner, MethodKey key, int access, String answer) {
      super(owner, key, access | 0x100, 0);
      this.answer = answer;
    }
  }
  private static final Field[] NONE_RESOLVED = {};

  /**
   * Index declarations without retaining a parsed signature, call target and compiler state for every
   * method of every loaded class. The table is built before publication. Only resolved targets change
   * afterwards. They must retain identity across worker threads and DEX cache trims.
   */
  final class Methods {
    private static final int STRIDE = 4; // hash, method index + 1, access flags, code offset
    private final int[] table;
    private final AtomicReferenceArray<DexMethod> resolved;

    Methods(long n) {
      if (n < 0 || n > file.methodIdsSize || n > 65536) throw new IllegalArgumentException("bad DEX method count");
      int count = (int) n;
      int capacity = count + count / 2 + 1;
      table = new int[capacity * STRIDE];
      resolved = new AtomicReferenceArray<>(capacity);
    }

    private static int hash(String name, String descriptor) {
      return (31 * name.hashCode() + descriptor.hashCode()) & Integer.MAX_VALUE;
    }

    private int next(int i) { return i + STRIDE == table.length ? 0 : i + STRIDE; }

    private void add(int index, int flags, int code) {
      int h = file.methodHash(index) & Integer.MAX_VALUE;
      int i = h % resolved.length() * STRIDE;
      while (table[i + 1] != 0) i = next(i);
      table[i] = h;
      table[i + 1] = index + 1;
      table[i + 2] = flags;
      table[i + 3] = code;
    }

    List<DexMethod> all() {
      List<DexMethod> out = new ArrayList<>();
      for (int i = 0; i < table.length; i += STRIDE) if (table[i + 1] != 0) out.add(resolve(i));
      return out;
    }

    boolean containsKey(MethodKey key) { return get(key) != null; }

    DexMethod get(MethodKey key) {
      int h = hash(key.name, key.descriptor);
      for (int i = h % resolved.length() * STRIDE; table[i + 1] != 0; i = next(i)) {
        if (table[i] != h) continue;
        DexMethod m = resolve(i);
        if (m.key == key) return m; // distinct signatures can have the same hash
      }
      return null;
    }

    private DexMethod resolve(int i) {
      int slot = i / STRIDE;
      DexMethod m = resolved.get(slot);
      if (m != null) return m;
      MethodRef ref = file.method(table[i + 1] - 1);
      MethodKey key = vm.key(ref.name(), ref.descriptor());
      String answer = hiddenApis ? HiddenApiShape.answer(ref, (table[i + 2] & 8) != 0) : null;
      if (answer != null) m = new Answered(DexClass.this, key, table[i + 2], answer);
      else if (probe != null && table[i + 3] != 0)
        m = new TestDependencies.Probed(DexClass.this, key, table[i + 2], table[i + 3]);
      else m = vm.coverage == null ? new DexMethod(DexClass.this, key, table[i + 2], table[i + 3])
          : vm.coverage.method(DexClass.this, key, table[i + 2], table[i + 3]);
      return resolved.compareAndSet(slot, null, m) ? m : resolved.get(slot);
    }

    /** Drops the copies of code units, which most methods never need again and the next call makes anew. */
    void trim() {
      for (int i = 0; i < resolved.length(); i++) {
        DexMethod m = resolved.get(i);
        if (m != null && !(m instanceof DexMethod.Observed)) m.insns = null; // those have markers in theirs
      }
    }

    long executed() {
      long sum = 0;
      for (int i = 0; i < resolved.length(); i++) {
        DexMethod m = resolved.get(i);
        if (m != null) sum += m.executed();
      }
      return sum;
    }

    void collect(Map<String, Integer> out, boolean includeCode) {
      for (int i = 0; i < table.length; i += STRIDE) {
        if (table[i + 1] == 0) continue;
        int flags = table[i + 2];
        // JNI peers need abstract interface methods too: they have neither native flags nor code.
        if ((flags & 0x100) != 0 || includeCode && (table[i + 3] != 0 || (flags & 0x400) != 0))
          out.put(resolve(i).key.text(), flags);
      }
    }

    DexMethod findByName(String name, String paramPrefix) {
      DexMethod loose = null;
      for (int i = 0; i < table.length; i += STRIDE) {
        if (table[i + 1] == 0) continue;
        int flags = table[i + 2];
        if ((flags & 8) != 0 || (flags & 0x1040) == 0x1040) continue; // skip static and synthetic bridge
        MethodRef ref = file.method(table[i + 1] - 1);
        if (!ref.descriptor().startsWith(paramPrefix)) continue;
        String n = ref.name();
        if (n.equals(name)) return resolve(i);
        if (loose == null && n.length() > name.length() && n.startsWith(name)
            && (n.charAt(name.length()) == '$' || n.charAt(name.length()) == '-')
            && !n.endsWith("$annotations")) loose = resolve(i);
      }
      return loose;
    }
  }

  private Object constant(DexFile.Cursor cur) {
    int tag = cur.u1(), kind = tag & 31, width = (tag >> 5) + 1;
    if (kind == 30) return null;
    if (kind == 31) return tag >> 5;
    long bits = 0;
    for (int i = 0; i < width; i++) bits |= (long) cur.u1() << (8 * i);
    int shift = 64 - 8 * width;
    return switch (kind) {
      case 0, 2, 4 -> (int) (bits << shift >> shift);
      case 3 -> (int) bits;
      case 6 -> bits << shift >> shift;
      case 16 -> (int) (bits << (32 - 8 * width));
      case 17 -> bits << shift;
      case 21, 22 -> vm.dynamic.constant(file, (int) bits, kind == 21 ? 0xff : 0xfe);
      case 23 -> file.string((int) bits).intern();
      case 24 -> vm.classObject(file.type((int) bits));
      default -> throw new UnsupportedOperationException("DEX static value tag " + tag);
    };
  }

  /** The compiled file's name, if the APK still has it. */
  String source() {
    int index = file.i32(file.classDefOffset(file.classDefIndex(type.substring(1, type.length() - 1))) + 16);
    return index == -1 ? null : file.string(index);
  }

  DexClass superclass() { return superclass; }

  /** This class's own instance fields, in the order the file has them. */
  void instanceFields(java.util.function.BiConsumer<String, Field> each) {
    java.util.stream.IntStream.range(0, fields.count()).mapToObj(fields::at).filter(f -> !f.isStatic())
        .sorted(java.util.Comparator.comparing((Field f) -> !Vm.reference(f.type)).thenComparing(f -> f.slot))
        .forEach(f -> each.accept(f.name, f));
  }

  /** Field resolution as the class file format defines it: this class, its superinterfaces, then its superclass. */
  Field field(String name, String type, boolean isStatic) {
    for (DexClass d = this; d != null; d = d.superclass) {
      Field f = d.fields.get(name, type);
      if (f != null && f.isStatic() == isStatic) return f;
      if (isStatic) for (String above : d.interfaces) {
        DexClass iface = vm.definition(above);
        if (iface != null && (f = iface.field(name, type, true)) != null) return f;
      }
    }
    return null;
  }

  /** The field this class declares itself, or null. */
  Field own(String name, String type) { return fields.get(name, type); }

  /** First non-static field with this name in this class or its superclasses, regardless of type. */
  Field findInstanceField(String name) {
    for (DexClass d = this; d != null; d = d.superclass) for (int i = 0; i < d.fields.count(); i++) {
      Field f = d.fields.at(i);
      if (!f.isStatic() && f.name.equals(name)) return f;
    }
    return null;
  }

  /** First non-static method matching name (or Kotlin $/- mangled name) and parameter prefix, in class or interfaces. */
  DexMethod findMethod(String name, String paramPrefix) {
    DexMethod loose = null;
    for (DexClass d = this; d != null; d = d.superclass) {
      DexMethod m = d.methods.findByName(name, paramPrefix);
      if (m != null) {
        if (m.key.name.equals(name)) return m;
        if (loose == null) loose = m;
      }
    }
    if (loose != null) return loose;
    for (DexClass d = this; d != null; d = d.superclass) {
      for (String ifaceName : d.interfaces) {
        DexClass iface = vm.definition(ifaceName);
        if (iface == null) continue;
        DexMethod m = iface.findMethod(name, paramPrefix);
        if (m != null) return m;
      }
    }
    return null;
  }

  /** The value of this class's own static field of any type, or null. */
  Object staticValue(String name) {
    for (int i = 0; i < fields.count(); i++) {
      Field f = fields.at(i);
      if (!f.isStatic() || !Vm.reference(f.type()) || !f.name.equals(name)) continue;
      initialize();
      return staticRefs[f.slot()];
    }
    return null;
  }

  boolean subclassOf(DexClass other) {
    for (DexClass d = this; d != null; d = d.superclass) if (d == other) return true;
    return false;
  }

  private boolean samePackage(DexClass other) {
    int a = type.lastIndexOf('/'), b = other.type.lastIndexOf('/');
    return a == b && type.regionMatches(0, other.type, 0, a + 1);
  }

  /** The method a reference to this class names: its own or an inherited one, not yet an override. */
  DexMethod declared(MethodKey key) {
    for (DexClass d = this; d != null; d = d.superclass) {
      DexMethod m = d.methods.get(key);
      if (m != null) return m;
    }
    return null;
  }

  // A package-private method is overridden only from its own package, or by way of an override which widened it.
  private static boolean overrides(DexMethod m, DexMethod base) {
    if (m == base || (base.access & 5) != 0 || m.owner.samePackage(base.owner)) return true;
    for (DexClass d = m.owner.superclass; d != null && d != base.owner; d = d.superclass) {
      DexMethod between = d.methods.get(m.key);
      if (between != null && !between.isPrivate() && !between.isStatic() && overrides(m, between) && overrides(between, base))
        return true;
    }
    return false;
  }

  /**
   * The method a virtual or interface call reaches on an instance of this class. Null: none in the APK. Without a
   * named method (reflection and the framework name a method by its key) private methods count too.
   */
  DexMethod select(DexMethod named, MethodKey key) {
    if (named != null && named.isPrivate()) return named;
    for (DexClass d = this; d != null; d = d.superclass) {
      DexMethod m = d.methods.get(key);
      if (m != null && (!m.isPrivate() || named == null) && (named == null || m.isStatic() || overrides(m, named))) return m;
    }
    return defaultMethod(key);
  }

  /** The one inherited interface method no other candidate overrides (JVMS 5.4.3.3). */
  DexMethod defaultMethod(MethodKey key) {
    List<DexMethod> found = new ArrayList<>();
    for (DexClass d = this; d != null; d = d.superclass) d.interfaceMethods(key, found);
    DexMethod best = null;
    for (DexMethod m : found) {
      boolean overridden = false;
      for (DexMethod other : found) overridden |= other != m && vm.assignable(other.owner.type, m.owner.type);
      if (overridden || m.code == 0) continue;
      if (best != null) throw new Vm.Thrown(new IncompatibleClassChangeError("Conflicting default methods "
          + best.owner.type + "." + key + " " + m.owner.type + "." + key));
      best = m;
    }
    return best;
  }

  private void interfaceMethods(MethodKey key, List<DexMethod> found) {
    for (String name : interfaces) {
      DexClass iface = vm.definition(name);
      if (iface == null) continue;
      DexMethod m = iface.methods.get(key);
      if (m != null && !m.isStatic() && !m.isPrivate()) { if (!found.contains(m)) found.add(m); }
      else iface.interfaceMethods(key, found);
    }
  }

  DexMethod equalsMethod() {
    DexMethod m = equalsMethod;
    return m != null ? m : (equalsMethod = select(null, vm.equalsKey));
  }

  DexMethod hashMethod() {
    DexMethod m = hashMethod;
    return m != null ? m : (hashMethod = select(null, vm.hashKey));
  }

  /** Guards the caches of call sites. No guest code runs under it. */
  Object cacheLock() { return methods; }

  MethodLink own(int kind, int index) {
    synchronized (cacheLock()) {
      if (own == null) own = new HashMap<>();
      return own.computeIfAbsent(kind << 16 | index, k -> new MethodLink(vm, file.method(index), kind, this));
    }
  }

  /**
   * The superclass or interface, of this class or of one above it, that neither the APK nor Android has. Null: all are
   * there. A phone cannot load such a class, which is how an app finds that an optional library was left out. The
   * platform's own classes in the kit may name hidden ones.
   */
  String absent() {
    if (!checked) {
      if (!Kit.has(type)) absent = findAbsent();
      checked = true;
    }
    return absent;
  }

  private String findAbsent() {
    if (superclass != null) {
      String above = superclass.absent();
      if (above != null) return above;
    } else if (parent != null && vm.absent(parent)) return parent;
    for (String name : interfaces) {
      DexClass iface = vm.definition(name);
      String above = iface != null ? iface.absent() : vm.absent(name) ? name : null;
      if (above != null) return above;
    }
    return null;
  }

  /** Throws what a phone does for a class that cannot be loaded. */
  void requireLoadable() {
    String type = absent();
    if (type != null) throw new Vm.Thrown(new NoClassDefFoundError(vm.binaryName(type)));
  }

  void initialize() { if (!ready) initializeSlow(); }

  private void initializeSlow() {
    // Only the thread already running this initializer can re-enter before it has published the static fields.
    synchronized (this) {
      // The engine's own limit, not the app's failure: name it again rather than hide it.
      if (failure instanceof UnsupportedOperationException e) throw e;
      if (failure != null) throw new Vm.Thrown(new NoClassDefFoundError(type).initCause(failure));
      if (started) return;
      requireLoadable();
      started = true;
      try {
        if (superclass != null && !isInterface) superclass.initialize();
        if (!isInterface) initializeInterfaces();
        DexMethod init = methods.get(vm.clinitKey);
        if (init != null) try { init.invoke(vm, new long[1], NO_REFS); }
        catch (Vm.Thrown e) { if (!hiddenApis) throw e; } // it looks for ART's memory, and nothing here needs what it finds
        ready = true;
      } catch (RuntimeException | Error e) {
        Object thrown = Interpreter.guest(e);
        failure = e;
        if (thrown == null) throw e;
        if (vm.isInstance(thrown, "Ljava/lang/Error;")) throw e;
        Vm.Thrown t = e instanceof Vm.Thrown known ? known : new Vm.Thrown(e);
        failure = new ExceptionInInitializerError(t);
        throw new Vm.Thrown(failure);
      }
    }
  }

  /** Initializing a class also initializes the superinterfaces that declare default methods, and no others. */
  private void initializeInterfaces() {
    for (String name : interfaces) {
      DexClass iface = vm.definition(name);
      if (iface == null || iface.ready) continue;
      iface.initializeInterfaces();
      if (iface.hasDefaults) iface.initialize();
    }
  }

  @Override public String toString() { return type; }
}
