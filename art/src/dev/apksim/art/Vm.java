package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.dex.DexFile.MethodRef;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.LongAdder;

/** One APK's class space. Guests share the host collector, but never get a JVM class loader. */
final class Vm {
  private static final boolean TRACE = Boolean.getBoolean("apksim.art.trace");
  /** Peer data that makes two framework objects equal, as the platform type's own equals does. */
  interface Data {}

  static class Obj {
    final String type;
    volatile Object data; // optional platform peer
    volatile Object peer; // what the JDK calls when this object implements one of its interfaces (Bridge)
    volatile Map<String, Object> fields;
    volatile Monitors.Monitor monitor; // from the first time it is locked
    Obj(String type) { this.type = type; }
    // Host collections ask these directly, for example of an address used as a map key.
    @Override public boolean equals(Object other) {
      return this == other || data instanceof Data && other instanceof Obj o && o.type.equals(type) && data.equals(o.data);
    }
    @Override public int hashCode() { return data instanceof Data value ? value.hashCode() : Header.hash(this); }
    @Override public String toString() {
      if (data instanceof Throwable || data instanceof Data || type.equals("Ljava/io/File;") && data != null) return data.toString();
      return data instanceof CharSequence s ? s.toString() : binary(type) + "@" + Integer.toHexString(Header.hash(this));
    }
  }

  private static String binary(String type) {
    type = GuestDex.original(type);
    return type.startsWith("L") ? type.substring(1, type.length() - 1).replace('/', '.') : type.replace('/', '.');
  }
  /** Class.getName() of a reference type. */
  String binaryName(String type) { return binary(type); }

  /** A platform object whose value the JDK may compare, sort or print. Inst.Keyed is the same for DEX classes. */
  private final class Value extends Obj implements Comparable<Object> {
    Value(String type) { super(type); }
    @Override public boolean equals(Object other) {
      return this == other || (int) call(this, "equals", "(Ljava/lang/Object;)Z", Interpreter.boxed(other)) != 0;
    }
    @Override public int hashCode() { return (int) call(this, "hashCode", "()I"); }
    @Override public String toString() { return text(this); }
    @Override public int compareTo(Object other) { return compare(this, other); }
  }

  /** The guest's toString. The text may be an object of its own, as from new String(). */
  String text(Obj o) { return (String) Interpreter.identity(call(o, "toString", "()Ljava/lang/String;")); }

  Obj valueObject(String type) { return new Value(type); }

  int compare(Obj self, Object other) {
    if (!isInstance(self, "Ljava/lang/Comparable;"))
      throw new ClassCastException(binaryName(self.type) + " cannot be cast to java.lang.Comparable");
    return (int) call(self, "compareTo", "(Ljava/lang/Object;)I", Interpreter.boxed(other));
  }

  /** A class literal. The library sees it as a java.lang.reflect.Type, never as a host class. */
  static final class Type implements java.lang.reflect.Type {
    private final String descriptor;
    volatile Monitors.Monitor monitor; // static synchronized methods lock it
    Type(String descriptor) { this.descriptor = descriptor; }
    String descriptor() { return descriptor; }
    @Override public boolean equals(Object o) { return o instanceof Type t && t.descriptor.equals(descriptor); }
    @Override public int hashCode() { return descriptor.hashCode(); }
    @Override public String getTypeName() {
      return descriptor.startsWith("[") ? new Type(descriptor.substring(1)).getTypeName() + "[]"
          : descriptor.length() == 1 ? HostApi.type(descriptor).getName() : binary(descriptor);
    }
    @Override public String toString() { return descriptor.length() == 1 ? getTypeName() : "class " + binary(descriptor); }
  }

  /** An exception from the guest, distinct from a bug in the interpreter or an unsupported API. */
  static final class Thrown extends RuntimeException {
    final Object value;
    /** Made of a plain Java exception that came out of a call ({@link Vm#thrown}). */
    private boolean plain;
    Thrown(Object value) {
      // The exception itself has the trace that matters.
      super(null, value instanceof Throwable t ? t : value instanceof Obj o && o.data instanceof Throwable t ? t : null, true, TRACE);
      this.value = value;
    }
    // Asked for only when the exception is reported. The guest's own toString may be slow or fail.
    @Override public String getMessage() { return String.valueOf(value); }
  }

  private final List<DexFile> files;
  private final DexLinks[] links;
  private volatile DexLinks[] path;
  private final Map<String, DexClass> classes = new ConcurrentHashMap<>();
  /** Guards what classes know of their subclasses (DexClass.sole). */
  final Object hierarchy = new Object();
  private final Set<String> absentClasses = ConcurrentHashMap.newKeySet();
  private final Map<String, TypeLink> types = new ConcurrentHashMap<>();
  final MethodKey.Table keys = new MethodKey.Table();
  final MethodKey clinitKey = key("<clinit>", "()V"), equalsKey = key("equals", "(Ljava/lang/Object;)Z"),
      hashKey = key("hashCode", "()I"), toStringKey = key("toString", "()Ljava/lang/String;"), constructorKey = key("<init>", "()V");
  private final ArrayTypes arrayTypes = new ArrayTypes();
  private static final ClassValue<String> HOST_TYPES = new ClassValue<>() {
    @Override protected String computeValue(Class<?> c) { return c.descriptorString().intern(); }
  };
  final Map<String, java.util.logging.Logger> loggers = new ConcurrentHashMap<>();
  final Bridge bridge = new Bridge(this);
  final GuestSystem system = new GuestSystem(this);
  final GuestLoaders loaders = new GuestLoaders(this);
  final GuestMocks mocks = new GuestMocks(this);
  final GuestTypes generics = new GuestTypes(this);
  HarReplay replay;
  /** Whether a socket may use the host network. False under --no-network and replay. */
  volatile boolean network = true;
  boolean nativeWebView;
  boolean networkAllowed = true; // launch policy, independent of the radios a command can switch
  final GuestNetwork net = new GuestNetwork(this);
  final WebTransport webTransport = new WebTransport();
  final GuestNio nio = new GuestNio(this);
  /** Classes made at run time (java.lang.reflect.Proxy) with their interfaces. */
  final Map<String, String[]> proxies = new ConcurrentHashMap<>();
  final Framework framework;
  InstrumentationApi instrumentation; // installed only for --instrument
  TestBundles bundles; // installed only for --instrument --bundles
  volatile TestMovies movies;
  volatile ArtRecorder recorder;
  volatile ArtWatchdog watchdog;
  TestDependencies dependencies; // only while recording affected tests
  TestCoverage coverage; // installed only for --instrument --coverage
  ArtProcesses processes; // non-null only for --processes declared or --process FILE
  volatile long clockOffset;
  private static final long RUNS = Long.MIN_VALUE;
  /** The instant a frozen wall clock stays at. */
  private volatile long frozenAt = RUNS;
  static final String FROZEN = ",frozen";
  long currentTimeMillis() {
    long at = frozenAt;
    return at != RUNS ? at : System.currentTimeMillis() + clockOffset;
  }

  /** `--clock` and `clock`: ISO or epoch-ms, which {@link #FROZEN} keeps there, or real. */
  void clock(String value) {
    boolean frozen = value.endsWith(FROZEN);
    if (frozen) value = value.substring(0, value.length() - FROZEN.length());
    if (value.equals("real") && !frozen) {
      followClock("0");
      return;
    }
    long at = value.matches("-?\\d+") ? Long.parseLong(value) : java.time.Instant.parse(value).toEpochMilli();
    clockOffset = at - System.currentTimeMillis();
    frozenAt = frozen ? at : RUNS;
  }

  /** The clock as it runs now, for {@link #followClock} in another process of the app: an instant would be later there. */
  String clockState() {
    long at = frozenAt;
    return at != RUNS ? at + FROZEN : Long.toString(clockOffset);
  }

  void followClock(String state) {
    if (state.endsWith(FROZEN)) {
      clock(state);
      return;
    }
    clockOffset = Long.parseLong(state);
    frozenAt = RUNS;
  }

  /** A calendar just made, which has read the JDK's clock. */
  java.util.Calendar clock(java.util.Calendar made) {
    if (clockOffset != 0 || frozenAt != RUNS) made.setTimeInMillis(currentTimeMillis());
    return made;
  }
  boolean clockFrozen() { return frozenAt != RUNS; }

  /** The wall clock for java.time. One that the app keeps follows a later `clock` command, as the default engine's does. */
  java.time.Clock clock(java.time.ZoneId zone) { return new AppClock(this, zone); }

  private static final class AppClock extends java.time.Clock {
    private final Vm vm;
    private final java.time.ZoneId zone;
    AppClock(Vm vm, java.time.ZoneId zone) { this.vm = vm; this.zone = zone; }
    @Override public java.time.ZoneId getZone() { return zone; }
    @Override public java.time.Clock withZone(java.time.ZoneId z) { return z.equals(zone) ? this : new AppClock(vm, z); }
    @Override public long millis() { return vm.currentTimeMillis(); }
    @Override public java.time.Instant instant() {
      long at = vm.frozenAt;
      return at != RUNS ? java.time.Instant.ofEpochMilli(at) : java.time.Instant.now().plusMillis(vm.clockOffset);
    }
    @Override public boolean equals(Object other) { return other instanceof AppClock c && c.zone.equals(zone); }
    @Override public int hashCode() { return zone.hashCode() + 1; }
    @Override public String toString() { return "SystemClock[" + zone + "]"; }
  }
  final GuestFiles storage;
  final Resources resources = new Resources(this);
  final Dynamic dynamic = new Dynamic();
  final GuestAtomics atomics = new GuestAtomics();
  final GuestNatives natives;
  final GuestStack stack = new GuestStack();
  final Jit jit = new Jit(this);
  final GuestReflection reflection = new GuestReflection(this);
  final GuestThreads threads = new GuestThreads(this);
  final Monitors monitors = new Monitors();
  final LongAdder instructions = new LongAdder();
  final Obj runtime = new Obj("Ljava/lang/Runtime;");
  private final Map<Class<?>, Object> states = new ConcurrentHashMap<>();

  /** One subject's state for this guest, created on first use. */
  @SuppressWarnings("unchecked") <T> T state(Class<T> type, java.util.function.Function<Vm, T> create) {
    Object known = states.get(type);
    if (known == null) {
      synchronized (type) {
        known = states.get(type);
        if (known == null) states.put(type, known = create.apply(this));
      }
    }
    return (T) known;
  }
  volatile Runnable wakeup = () -> {};

  void wakeMain() {
    if (!threads.isMain()) wakeup.run();
  }

  Vm(List<DexFile> files, String packageName) {
    this.files = files;
    links = new DexLinks[files.size() + 1];
    for (int i = 0; i < files.size(); i++) links[i] = new DexLinks(this, files.get(i));
    links[files.size()] = new DexLinks(this, Kit.file());
    path = links;
    natives = new GuestNatives(this);
    storage = new GuestFiles(this, packageName);
    // Native libraries looking for temporary storage cannot write to /tmp. Give
    // them the same guest cache as java.io.tmpdir before libc copies the environment.
    system.changed("TMPDIR", storage.tempDir());
    framework = new Framework(this, packageName);
  }

  /** Guest instructions executed so far, on every thread. */
  long instructions() {
    long sum = instructions.sum();
    for (DexClass c : classes.values()) sum += c.methods.executed();
    return sum;
  }

  void addOriginalPath(List<DexLinks> target) {
    for (int i = 0; i < links.length - 1; ++i) target.add(links[i]);
  }

  void replacePath(List<DexLinks> entries) {
    entries.add(links[links.length - 1]); // The framework kit is never replaceable by a guest path.
    path = entries.toArray(DexLinks[]::new);
    absentClasses.clear();
    path = path.clone(); // whatever was looked up by name in between and found absent is asked for again (named)
  }

  /** Classes that every loader finds, as a phone's boot class path does. */
  synchronized void appendPath(List<DexFile> files) {
    List<DexLinks> entries = new ArrayList<>(Arrays.asList(path).subList(0, path.length - 1));
    for (DexFile dex : files) entries.add(new DexLinks(this, dex));
    replacePath(entries);
  }

  DexLinks links(DexFile dex) {
    for (DexLinks l : path) if (l.dex == dex) return l;
    return new DexLinks(this, dex);
  }

  TypeLink link(String descriptor) {
    TypeLink known = types.get(descriptor);
    if (known != null) return known;
    TypeLink made = new TypeLink(this, descriptor), raced = types.putIfAbsent(made.descriptor, made);
    return raced == null ? made : raced;
  }

  MethodKey key(String name, String descriptor) { return keys.key(name, descriptor); }

  /** Asked about the library object behind most arguments. A class value takes dozens of instructions in C1's code. */
  static String hostType(Class<?> c) {
    int at = c.hashCode() & RECENT_TYPES.length - 1;
    HostType known = RECENT_TYPES[at];
    if (known == null || known.type != c) RECENT_TYPES[at] = known = new HostType(c, HOST_TYPES.get(c));
    return known.name;
  }
  private record HostType(Class<?> type, String name) {}
  private static final HostType[] RECENT_TYPES = new HostType[256];

  void trim() {
    files.forEach(DexFile::clearCaches);
    for (DexClass c : classes.values()) c.methods.trim();
    ArmRuntime arm = natives.started();
    if (arm != null) arm.mem.trim();
    Scratch.clear();
    Hosts.trim();
    Members.trim();
    Gpu.idle();
  }
  int loaded() { return classes.size(); }
  /** Whether the class TYPE is loaded. */
  boolean known(String type) { return classes.containsKey(type); }
  static Object ref(Object value) { return value instanceof Integer i && i == 0 ? null : value; }
  static boolean reference(String t) { return t.startsWith("L") || t.startsWith("["); }
  static boolean wide(String t) { return t.equals("J") || t.equals("D"); }

  /** The interfaces a class or interface declares itself. */
  String[] interfacesOf(String type) {
    DexClass def = definition(type);
    if (def != null) return def.interfaces;
    if (HostApi.boot(type)) return Core.interfaces(type);
    String[] proxy = proxies.get(type);
    return proxy != null ? proxy : Hierarchy.interfaces(type);
  }

  /** Whether an android.* class answers for some of this guest class's methods. */
  boolean platformParent(String type) {
    DexClass d = definition(type);
    String parent = d == null ? type : d.platformParent;
    return parent != null && !HostApi.boot(parent);
  }

  /** Object.clone(): the same field values, and a library half of its own if it has one (Bridge). */
  Obj cloneObject(Obj source) {
    Obj copy;
    if (source instanceof Inst from) {
      Inst made = Inst.of(from.cls);
      System.arraycopy(from.prims, 0, made.prims, 0, from.prims.length);
      System.arraycopy(from.refs, 0, made.refs, 0, from.refs.length);
      copy = made;
    } else copy = source instanceof Value ? new Value(source.type) : source instanceof Peer ? new Peer(this, source.type) : new Obj(source.type);
    copy.data = source.data;
    Map<String, Object> fields = source.fields;
    if (fields != null) synchronized (fields) { copy.fields = Collections.synchronizedMap(new HashMap<>(fields)); }
    return copy;
  }

  /** A static field by name, for library code that reads platform constants. */
  Object callField(String owner, String name, String type) { return get(DexFile.fieldRef(owner, type, name), null); }

  /** The guest frames of a thread, innermost first. Null means the calling thread. */
  Object stackTrace(Obj thread) {
    Thread host = thread == null ? Thread.currentThread() : threads.running(thread);
    return host == null ? new StackTraceElement[0] : stack.trace(host);
  }
  /** What the app would print for a value: its own toString(), or the library's. */
  String text(Object value) { return HostHooks.text(this, value); }

  Object classObject(String descriptor) { return link(descriptor).literal; }
  void registerArray(Object array, String descriptor) {
    if (array instanceof Object[]) arrayTypes.put(array, descriptor);
  }
  /** Whether every element of one array can be stored in the other, for arrays which look the same to the host. */
  boolean sameArrays(Object[] from, Object[] to) {
    if (from == to) return true;
    if (from.getClass() != to.getClass()) return false;
    String type = arrayTypes.get(to);
    return type == null || type.equals(arrayTypes.get(from));
  }
  /** What an array of references may hold, or null for any object. */
  TypeLink component(Object[] array) {
    ArrayTypes.Entry known = arrayTypes.entry(array);
    if (known != null) {
      TypeLink component = known.component;
      return component != null ? component : (known.component = link(known.type.substring(1)));
    }
    return array.getClass() == Object[].class ? null : link(hostType(array.getClass()).substring(1));
  }
  String arrayType(Object array) {
    // A primitive array's host class says it all. Any array of references may stand for a guest type.
    String type = array instanceof Object[] ? arrayTypes.get(array) : null;
    return type == null ? hostType(array.getClass()) : type;
  }
  String type(Object value) {
    if (value instanceof Obj o) return o.type;
    if (value instanceof Type) return "Ljava/lang/Class;";
    if (value.getClass().isArray()) return arrayType(value);
    return hostType(value.getClass());
  }

  boolean isInstance(Object value, String target) {
    return ref(value) != null && link(target).accepts(value);
  }

  boolean assignable(String actual, String target) {
    if (actual.equals(target)) return true;
    if (!reference(actual)) return false;
    if (target.equals("Ljava/lang/Object;")) return true;
    if (actual.startsWith("[")) {
      return target.equals("Ljava/lang/Cloneable;") || target.equals("Ljava/io/Serializable;")
          || target.startsWith("[") && assignable(actual.substring(1), target.substring(1));
    }
    DexClass def = definition(actual);
    if (def != null) {
      for (String iface : def.interfaces) if (assignable(iface, target)) return true;
      return def.parent != null && assignable(def.parent, target);
    }
    String[] proxy = proxies.get(actual);
    if (proxy != null) {
      for (String iface : proxy) if (assignable(iface, target)) return true;
      return target.equals("Ljava/lang/reflect/Proxy;");
    }
    if (HostApi.boot(target) && Core.assignable(actual, target)) return true;
    if (GuestLoaders.handles(actual)) return GuestLoaders.assignable(actual, target);
    if (HostApi.boot(actual)) return false;
    if (instrumentation != null && InstrumentationApi.isRunner(actual))
      return InstrumentationApi.aboveRunner(target) || assignable("Landroid/app/Instrumentation;", target);
    for (String iface : Hierarchy.interfaces(actual)) if (assignable(iface, target)) return true;
    String parent = Hierarchy.parent(actual);
    return parent != null && assignable(parent, target);
  }

  Obj allocate(String descriptor) { return allocate(link(descriptor)); }

  Obj allocate(TypeLink type) {
    String descriptor = type.descriptor;
    DexClass def = type.cls();
    if (def != null) {
      def.initialize();
      if ((def.access & 0x600) != 0) throw new Thrown(new InstantiationError(descriptor));
      return Inst.of(def);
    }
    if (descriptor.equals("Ljava/io/File;")) return new Value(descriptor);
    if (!platform(descriptor) && !descriptor.startsWith("Landroid/") && !HostApi.boot(descriptor)
        && !GuestLoaders.handles(descriptor)) {
      if (missing(descriptor)) throw new Thrown(new NoClassDefFoundError(binaryName(descriptor)));
      throw new UnsupportedOperationException("missing class " + descriptor);
    }
    if (descriptor.startsWith("Ljava/") && !HostApi.onAndroid(descriptor))
      throw new Thrown(new NoClassDefFoundError(binaryName(descriptor)));
    return descriptor.startsWith("Landroid/") || descriptor.startsWith(XML) || descriptor.startsWith(NoGpu.KHRONOS)
        || descriptor.equals(SystemManagers.INFLATER) ? new Peer(this, descriptor) : new Obj(descriptor);
  }

  Obj construct(String descriptor) {
    Obj obj = allocate(descriptor);
    call(obj, "<init>", "()V");
    return obj;
  }

  Obj construct(String descriptor, String constructor, Object... args) {
    Obj obj = allocate(descriptor);
    call(obj, "<init>", constructor, args);
    return obj;
  }

  /** A class neither the APK nor Android has. Apps catch the LinkageError to do without an optional library. */
  private static boolean missing(String type) {
    return !platform(type) && !Hierarchy.known(type) && !type.startsWith("Ldalvik/") && !HostApi.boot(type) && !HostApi.onAndroid(type);
  }

  /** The same for the parent of an APK's class. The library's own names below java are reserved, so they are known too. */
  boolean absent(String type) {
    if (instrumentation != null && (InstrumentationApi.isRunner(type) || instrumentation.answersFor(type) || type.equals(InstrumentationApi.RESOURCE))) return false; // the engine's own
    return missing(type) || type.startsWith("Ljava/") && !HostApi.onAndroid(type);
  }

  /** Part of the platform too: a copy inside an app is never used. */
  private static final String XML = "Lorg/xmlpull/v1/";

  static boolean platform(String type) {
    return type.startsWith("Landroid/") && !type.startsWith("Landroid/support/") && !Kit.has(type)
        || type.startsWith(XML) && !Kit.has(type) || type.startsWith(NoGpu.KHRONOS)
        || type.equals(SystemManagers.INFLATER);
  }

  /** Whether the framework answers for a type, where no class of the APK or the kit does. */
  static boolean framework(String owner) {
    return owner.startsWith("Landroid/") || owner.startsWith(XML) || owner.startsWith(NoGpu.KHRONOS);
  }

  private static final Map<String, Boolean> LIBRARY = new ConcurrentHashMap<>();

  /** Never a class of an APK. Asked several times for every call that leaves the guest, so it is worked out once for a type. */
  private static boolean library(String type) {
    Boolean known = LIBRARY.get(type);
    if (known == null) LIBRARY.put(type, known = HostApi.boot(type) || platform(type));
    return known;
  }

  boolean inApk(String type) {
    DexLinks[] current = path;
    for (int i = 0; i < current.length - 1; ++i) if (current[i].dex.classDefIndexOf(type) >= 0) return true;
    return false;
  }

  DexClass definition(String type) {
    if (instrumentation != null && (InstrumentationApi.isRunner(type) || instrumentation.answersFor(type))) return null;
    DexClass known = classes.get(type);
    if (known != null) return known;
    if (!type.startsWith("L") || library(type)) return null;
    if (type.startsWith(GuestDex.PREFIX)) {
      DexLinks source = loaders.source(type);
      if (source == null) return null;
      DexClass made = new DexClass(this, source.dex, source, source.dex.classDefIndexOf(type));
      DexClass raced = classes.putIfAbsent(type, made);
      return raced == null ? made : raced;
    }
    if (absentClasses.contains(type)) return null;
    boolean kit = Kit.has(type); // An app cannot replace a platform class with one of its own.
    DexLinks[] current = path;
    for (DexLinks l : current) {
      if (kit != (l == links[links.length - 1])) continue;
      int index = l.dex.classDefIndexOf(type);
      if (index < 0) continue;
      DexClass d = new DexClass(this, l.dex, l, index);
      if (instrumentation != null && instrumentation.stripped(this, d)) return null;
      DexClass raced = classes.putIfAbsent(d.type, d);
      return raced == null ? d : raced;
    }
    if (path == current) absentClasses.add(type);
    return null;
  }

  DexFile declaringDex(String type) {
    DexClass d = definition(type);
    return d == null ? null : d.file;
  }

  Map<String, Integer> nativeMethods(String type) { return methods(type, false); }
  Map<String, Integer> bridgeMethods(String type) { return methods(type, true); }

  private Map<String, Integer> methods(String type, boolean includeCode) {
    DexClass d = definition(type);
    if (d == null) return null;
    Map<String, Integer> out = new LinkedHashMap<>();
    d.methods.collect(out, includeCode);
    return out;
  }

  String superType(String type) {
    if (type.startsWith("[")) return "Ljava/lang/Object;";
    if (platform(type)) return Hierarchy.parent(type);
    DexClass d = definition(type);
    if (d == null) {
      if (instrumentation != null && InstrumentationApi.isRunner(type)) return "Landroid/app/Instrumentation;";
      if (GuestLoaders.handles(type)) return GuestLoaders.parent(type);
      return proxies.containsKey(type) ? "Ljava/lang/reflect/Proxy;" : Core.superType(type);
    }
    return d.isInterface ? null : d.parent;
  }

  Object findClass(String name, boolean init) {
    if (name.indexOf('\1') >= 0) throw new Thrown(new ClassNotFoundException(name));
    String type = name.startsWith("[") ? name.replace('.', '/') : "L" + name.replace('.', '/') + ";";
    DexClass def = definition(type);
    if (def != null) def.requireLoadable();
    if (def != null && init) def.initialize();
    if (def == null && !Hierarchy.known(type) && !type.equals(GuestAtomics.TYPE) && !Core.known(type) && !GuestLoaders.handles(type)
        && !proxies.containsKey(type) && !(type.startsWith("[") && arrayExists(type)))
      throw new Thrown(new ClassNotFoundException(name));
    return classObject(type);
  }

  private boolean arrayExists(String type) {
    String element = type.replace("[", "");
    return element.length() == 1 ? "ZBCSIJFD".contains(element) : definition(element) != null || Core.known(element) || Hierarchy.known(element);
  }

  static Object zero(String type) {
    if (reference(type)) return null;
    if (wide(type)) return 0L;
    return 0;
  }

  Slot slot(String owner, String name, String type, Object receiver) {
    DexClass d = definition(owner);
    DexClass.Field f = d == null ? null : d.field(name, type, receiver == null);
    if (f != null) {
      long[] prims;
      Object[] refs;
      if (receiver == null) {
        f.owner().initialize();
        prims = f.owner().staticPrims;
        refs = f.owner().staticRefs;
      } else if (receiver instanceof Inst o) {
        prims = o.prims;
        refs = o.refs;
      } else return named((Obj) receiver, f.owner().type + name + ":" + type, type);
      return reference(type) ? Slot.ref(refs, f.slot()) : Slot.prim(prims, f.slot(), wide(type));
    }
    throw new UnsupportedOperationException("unknown field " + owner + "." + name + ":" + type);
  }

  private static Slot named(Obj obj, String key, String type) {
    synchronized (obj) {
      if (obj.fields == null) obj.fields = Collections.synchronizedMap(new HashMap<>());
      return Slot.named(obj.fields, key, type);
    }
  }

  /** The platform field that a reference through an app subclass names, or null when an app class declares it. */
  private FieldRef platformField(FieldRef f, Object receiver) {
    DexClass d = definition(f.owner());
    if (d == null || d.field(f.name(), f.type(), receiver == null) != null) return null;
    if (receiver == null) for (DexClass c = d; c != null; c = c.superclass()) for (String name : c.interfaces) {
      if (platform(name)) for (Members.Member m : Members.of(name)) if (m.name().equals(f.name()) && m.type().equals(f.type())) return new FieldRef(name, f.type(), f.name());
    }
    if (d.platformParent == null || !platform(d.platformParent)) return null;
    return new FieldRef(d.platformParent, f.type(), f.name());
  }

  /** A field that no guest class declares but a library superclass does (AbstractList.modCount). */
  private java.lang.invoke.VarHandle libraryField(FieldRef f, Object receiver) {
    DexClass d = definition(f.owner());
    return d != null && d.field(f.name(), f.type(), receiver == null) != null ? null
        : Core.libraryField(this, f.owner(), f.name(), f.type(), receiver);
  }

  Object get(FieldRef f, Object receiver) {
    if (platform(f.owner())) return AndroidContext.field(this, f, receiver);
    if (receiver == null && HostApi.boot(f.owner())) return Core.field(this, f);
    FieldRef inherited = platformField(f, receiver);
    if (inherited != null) return AndroidContext.field(this, inherited, receiver);
    if (f.owner().equals(Descriptors.JAVA) && f.name().equals("descriptor") && f.type().equals("I") && receiver instanceof Obj o)
      return Descriptors.number(this, o);
    GuestMember member = GuestMember.flagsOwner(f, receiver);
    if (member != null) return member.accessFlags;
    if (f.owner().equals(GuestLoaders.BASE) && f.name().equals("pathList") && receiver instanceof Obj o)
      return loaders.pathList(o);
    if (f.owner().equals(GuestPathList.TYPE) && receiver instanceof Obj o && o.data instanceof GuestPathList list)
      return list.get(f.name());
    if (f.owner().equals(GuestDexFile.TYPE) && f.name().equals("mInternalCookie") && receiver instanceof Obj o)
      return ((GuestDexFile) o.data).cookie;
    java.lang.invoke.VarHandle library = libraryField(f, receiver);
    if (library != null) return Core.getField(this, library, f.type(), receiver);
    return slot(f.owner(), f.name(), f.type(), receiver).get();
  }

  void put(FieldRef f, Object receiver, Object value) {
    GuestMember member = GuestMember.flagsOwner(f, receiver);
    if (member != null) { member.accessFlags = (int) value; return; }
    if (f.owner().equals(Descriptors.JAVA) && f.name().equals("descriptor") && f.type().equals("I") && receiver instanceof Obj o) {
      Descriptors.number(o, (int) value);
      return;
    }
    if (f.owner().equals(GuestPathList.TYPE) && f.name().equals("dexElements")
        && receiver instanceof Obj o && o.data instanceof GuestPathList list) {
      list.set(this, (Object[]) value);
      return;
    }
    if (platform(f.owner())) { AndroidContext.put(this, f, receiver, value); return; }
    FieldRef inherited = platformField(f, receiver);
    if (inherited != null) { AndroidContext.put(this, inherited, receiver, value); return; }
    java.lang.invoke.VarHandle library = libraryField(f, receiver);
    if (library != null) { Core.putField(this, library, f.type(), receiver, value); return; }
    slot(f.owner(), f.name(), f.type(), receiver).set(value);
  }

  /** Whether a guest supplied its own implementation of an optional platform callback. */
  boolean hasMethod(Object receiver, String name, String descriptor) {
    DexClass d = receiver instanceof Inst o ? o.cls : definition(type(receiver));
    return d != null && d.select(null, key(name, descriptor)) != null;
  }

  Object call(Object receiver, String name, String descriptor, Object... args) {
    return callback(type(receiver), receiver, name, descriptor, args);
  }

  Object callStatic(String owner, String name, String descriptor, Object... args) {
    return callback(owner, null, name, descriptor, args);
  }

  Object callback(String owner, Object receiver, String name, String descriptor, Object[] args) {
    MethodKey key = key(name, descriptor);
    if (args.length != key.params.length) throw new IllegalArgumentException(name + descriptor);
    int p = receiver == null ? 0 : 1;
    Object[] words = new Object[key.words.length + p];
    if (receiver != null) words[0] = receiver;
    for (int i = 0; i < args.length; i++) {
      words[p++] = args[i];
      if (wide(key.params[i])) p++;
    }
    return dispatch(owner, key, receiver, words, null);
  }

  /** A host collection asking a guest object. A class that overrides only one of the pair inherits the other. */
  int invokeKey(Inst receiver, DexMethod m, Object other, boolean equals) {
    if (m == null) return equals ? (int) call(receiver, "equals", "(Ljava/lang/Object;)Z", other) : (int) call(receiver, "hashCode", "()I");
    return invoke(m, new long[2], new Object[]{receiver, other});
  }

  private int invoke(DexMethod m, long[] p, Object[] r) {
    try { m.invoke(this, p, r); }
    catch (RuntimeException | Error e) { throw thrown(e); }
    return (int) p[0];
  }

  /**
   * What ended a call into the guest, for the host that made it: a guest exception is a Thrown, whether an app's method
   * or the platform's threw it, and has the guest's frames. The engine's own failure is thrown again as it is.
   */
  Thrown thrown(Throwable e) {
    if (Boolean.FALSE.equals(stack.failure(e))) return bridge.app(e);
    Object value = Interpreter.guest(e);
    if (value == null) {
      stack.failed(e);
      if (e instanceof Error own) throw own;
      throw (RuntimeException) e;
    }
    stack.note(value);
    if (e instanceof Thrown known) return known;
    Thrown made = new Thrown(e);
    made.plain = true;
    return made;
  }

  /** What to report when nobody caught it: a plain exception with no app code around it is the engine's own failure. */
  Throwable uncaught(Throwable t) {
    return t instanceof Thrown e && e.plain && !stack.inApp(e.getCause()) ? e.getCause() : t;
  }

  Object invoke(int opcode, MethodRef m, Object[] words) {
    return invoke(opcode, m, words, null);
  }

  Object invoke(int opcode, MethodRef m, Object[] words, String caller) {
    Object receiver = opcode == 0x71 ? null : Objects.requireNonNull(ref(words[0]));
    return dispatch(opcode == 0x6e || opcode == 0x72 ? receiverType(receiver, m.owner()) : m.owner(),
        key(m.name(), m.descriptor()), receiver, words, caller);
  }

  /** The class whose method a virtual call on a receiver names. */
  String receiverType(Object receiver, String named) {
    String owner = type(receiver);
    // A host interface can be the public contract of a nonpublic JDK implementation.
    if (owner.equals(named) || !HostApi.boot(named)) return owner;
    if (!(receiver instanceof Obj || receiver instanceof Type)) return named;
    if (named.equals("Ljava/lang/Object;")) return owner; // which may have its own toString
    // The engine's own classes answer for the interfaces they implement (ServiceLoader as an Iterable).
    return HostApi.boot(owner) && !HostApi.virtual(owner) ? named : owner;
  }

  /** A call by name with boxed words: from the framework, reflection and natives, and every call the platform answers. */
  Object dispatch(String owner, MethodKey k, Object receiver, Object[] words, String caller) {
    try { return mocks.asks(k) ? mocked(owner, k, receiver, words, caller) : answer(owner, k, receiver, words, caller); }
    catch (RuntimeException | Error e) { throw thrown(e); }
  }

  /** A platform method that a mocking library put its question ahead of. */
  private Object mocked(String owner, MethodKey k, Object receiver, Object[] words, String caller) {
    DexClass root = definition(owner);
    if (root != null) {
      if (named(root, k, receiver != null) != null) return answer(owner, k, receiver, words, caller); // the app's own version
      owner = root.platformParent;
    }
    Object mock = mocks.ask(owner, k, receiver, words);
    if (mock != GuestMocks.NOT_MOCKED) return mock;
    Object result = answer(owner, k, receiver, words, caller);
    if (k.name.equals("<init>")) mocks.made(owner, k, receiver, words);
    return result;
  }

  private Object answer(String owner, MethodKey k, Object receiver, Object[] words, String caller) {
    String name = k.name, descriptor = k.descriptor, key = k.text();
    if (receiver instanceof Obj obj && obj.data instanceof GuestMember member && !(receiver instanceof Inst))
      { if (member.matches(key)) return member.call(this, key, words, caller); }
    else if (receiver instanceof Obj o && o.data instanceof Dynamic.Target t && t.matches(key)) return t.call(this, key, words);
    if (key.equals("getClass()Ljava/lang/Class;")) return classObject(type(receiver));
    if (receiver != null && k.intrinsic) return monitors.invoke(receiver, key, words);
    DexClass root = definition(owner);
    if (root == null && receiver == null && missing(owner) && !(instrumentation != null && InstrumentationApi.handles(owner)))
      throw new Thrown(new NoClassDefFoundError(binaryName(owner)));
    if (root != null) {
      DexMethod m = named(root, k, receiver != null);
      if (m != null) {
        if (m.isStatic() != (receiver == null)) throw new Thrown(new IncompatibleClassChangeError(key));
        if (receiver == null) m.owner.initialize();
        return enter(m, words);
      }
      owner = root.platformParent;
    }
    Object[] args = new Object[k.params.length];
    int p = receiver == null ? 0 : 1;
    for (int i = 0; i < args.length; i++) {
      args[i] = reference(k.params[i]) ? ref(words[p]) : words[p];
      // A string that the app made with a constructor is still its own object until the platform reads it.
      if (args[i] instanceof Obj o && o.data instanceof String text && o.type.equals("Ljava/lang/String;")) args[i] = text;
      p += wide(k.params[i]) ? 2 : 1;
    }
    if (owner.equals(SystemManagers.INFLATER)) owner = Layouts.INFLATER;
    if (instrumentation != null && InstrumentationApi.handles(owner))
      return instrumentation.invoke(this, owner, k, receiver, args);
    if (receiver instanceof Obj obj && obj.data instanceof Dynamic.Proto && Handles.object(key)) owner = obj.type; // a MethodType is a value
    else if (receiver instanceof Obj obj && (owner.equals("Ljava/lang/Object;") || !HostApi.boot(owner) || HostApi.identity(owner) || obj.data instanceof Dynamic.Target
        || GuestThreads.managed(obj.data))) {
      if (key.equals("equals(Ljava/lang/Object;)Z")) return Peer.same(this, obj, args[0]);
      if (key.equals("hashCode()I")) return Peer.hash(this, obj);
      if (key.equals("toString()Ljava/lang/String;")) {
        if (framework(owner)) {
          Object text = Peer.text(this, owner, obj);
          if (text == Peer.UNMADE) return binaryName(obj.type) + "@" + Integer.toHexString(Header.hash(obj));
          if (text != Platform.MISSING) return text;
        }
        if (obj.data instanceof GuestThreads.State s) return "Thread[" + s.name + "," + s.priority + ",main]";
        if (HostApi.boot(owner)) return binaryName(obj.type) + "@" + Integer.toHexString(Header.hash(obj));
      }
    }
    if (framework(owner)) {
      if (framework.guestPlugins != null && framework.guestPlugins.hear(owner, k)) framework.guestPlugins.called(owner, k, args);
      try { return framework.invoke(owner, k, receiver, args); }
      catch (UnsupportedOperationException e) {
        // Every object prints as something. Platform classes with text of their own answer before this.
        if (receiver == null || !key.equals("toString()Ljava/lang/String;") || !bridge.engine(e)
            || e.getMessage() == null || !e.getMessage().endsWith("." + key)) throw e;
        return binaryName(type(receiver)) + "@" + Integer.toHexString(Header.hash(receiver));
      }
    }
    if (caller != null && caller.startsWith(GuestDex.PREFIX)
        && (owner.equals("Ljava/lang/System;") || owner.equals("Ljava/lang/Runtime;"))
        && (key.equals("load(Ljava/lang/String;)V") || key.equals("loadLibrary(Ljava/lang/String;)V"))) {
      natives.loadChild(caller, (String) args[0], name.equals("load"));
      return null;
    }
    if (receiver == null && caller != null && caller.startsWith(GuestDex.PREFIX) && owner.equals("Ljava/lang/Class;")
        && key.equals("forName(Ljava/lang/String;)Ljava/lang/Class;"))
      return GuestClass.forLoader(this, args[0], true, loaders.defining(caller));
    if (receiver == null && owner.equals(Handles.STATICS) && name.equals("lookup") && caller != null) return Handles.lookup(caller);
    return Core.invoke(this, owner, name, descriptor, k.params, receiver, args);
  }

  /** The method of the APK that a call by name reaches in a class, or null when the platform answers. A new path may add an interface. */
  private record Named(DexLinks[] path, DexClass root, MethodKey key, boolean instance, DexMethod method) {}
  private final Named[] named = new Named[1024];

  /** The framework calls the same few hundred again and again, most of which the app does not have: that took every class and interface above. */
  private DexMethod named(DexClass root, MethodKey k, boolean instance) {
    int at = (root.id ^ k.id) >>> 22;
    Named known = named[at];
    DexLinks[] now = path;
    if (known != null && known.root == root && known.key == k && known.instance == instance && known.path == now) return known.method;
    DexMethod m = root.declared(k);
    if (m == null && instance && !k.name.equals("<init>")) m = root.defaultMethod(k);
    named[at] = new Named(now, root, k, instance, m);
    return m;
  }

  /** Runs a DEX method with boxed words and boxes its result. */
  private Object enter(DexMethod m, Object[] words) {
    byte[] kinds = m.key.words;
    int at = m.isStatic() ? 0 : 1;
    if (words.length != kinds.length + at) throw new IllegalArgumentException("argument count of " + m);
    long[] p = new long[Math.max(1, words.length)];
    Object[] r = new Object[words.length];
    if (at == 1) r[0] = words[0];
    for (int i = 0; i < kinds.length; i++, at++) switch (kinds[i]) {
      case MethodKey.REF -> r[at] = Interpreter.reference(words[at]);
      case MethodKey.UPPER -> {}
      default -> p[at] = Interpreter.bits(words[at], m);
    }
    Object result = m.invoke(this, p, r);
    return switch (m.key.returns) {
      case 'I' -> (Object) (int) p[0];
      case 'J' -> (Object) p[0];
      default -> result;
    };
  }

  /** A method with something around its code, or none. Words start at index 0. */
  Object execute(DexMethod m, long[] p, Object[] r) {
    // DEX uses ACC_SYNCHRONIZED for implicit locking. D8's ACC_DECLARED_SYNCHRONIZED
    // is metadata only. Such methods already contain explicit monitor-enter and monitor-exit.
    Object lock = (m.access & 0x20) == 0 ? null
        : m.isStatic() ? classObject(m.owner.type) : Interpreter.identity(r[0]);
    if (lock != null) monitors.enter(lock);
    try {
      if ((m.access & 0x100) != 0) {
        Object[] values = Interpreter.box(m.key, !m.isStatic(), p, r);
        if (instrumentation != null && GuestMocks.handles(m.owner.type)) return store(mocks.call(m.owner.type, m.key.text(), values), m.key.returns, p, m);
        if (m instanceof DexClass.Answered known) return callStatic("Landroid/os/HiddenMembers;", known.answer, m.key.descriptor, values);
        Object result = Kit.has(m.owner.type) ? KitNatives.call(this, m.owner.type, m.key.text(), values) : natives.invoke(m.owner.type, m.key.text(), m.access, values);
        return store(result, m.key.returns, p, m);
      }
      if (m.code == 0) throw new Thrown(new AbstractMethodError(m.toString()));
      int n = m.words();
      m.insns();
      long[] np = new long[Math.max(1, m.registers)];
      Object[] nr = new Object[m.registers];
      System.arraycopy(p, 0, np, m.registers - n, n);
      System.arraycopy(r, 0, nr, m.registers - n, n);
      Object result = Interpreter.run(this, m, np, nr);
      p[0] = np[0];
      return result;
    } finally {
      if (lock != null) monitors.exit(lock);
    }
  }

  /** Splits a boxed result: primitive bits into p[0], a reference as the return value. */
  static Object store(Object result, char returns, long[] p, Object what) {
    if (returns == 'L') return Interpreter.reference(result);
    if (returns != 'V') p[0] = Interpreter.bits(result, what);
    return null;
  }
}
