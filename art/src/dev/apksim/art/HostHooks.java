package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.io.*;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/**
 * The library calls that do not simply go to the JDK: those that must stay inside the guest (files, threads,
 * processes, properties, sockets, class loading) and those where Android answers differently. Everything here
 * is explicit. A call to a redirected class that is not listed fails with its name instead of reaching the host.
 */
final class HostHooks {
  static final class Table {
    private final Map<String, Map<String, Core.Op>> ops = new HashMap<>();
    void on(String owner, String key, Core.Op op) {
      if (ops.computeIfAbsent(owner, k -> new HashMap<>()).put(key, op) != null) throw new AssertionError(owner + "." + key);
    }
  }

  static final Table TABLE = new Table();
  static {
    GuestSystem.install(TABLE);
    GuestEnums.install(TABLE);
    GuestExecutors.install(TABLE);
    GuestNet.install(TABLE);
    GuestNio.install(TABLE);
    GuestDocuments.install(TABLE);
    GuestSecurity.install(TABLE);
    GuestStack.install(TABLE);
    GuestStackWalker.install(TABLE);
    GuestSerial.install(TABLE);
    GuestRegex.install(TABLE);
    install(TABLE);
  }

  static Core.Op find(String owner, String key) {
    Map<String, Core.Op> ops = TABLE.ops.get(owner);
    return ops == null ? null : ops.get(key);
  }

  /** Classes answered as a whole. */
  static Core.Op owner(String owner, String name, String desc, String[] params) {
    String key = name + desc;
    if (owner.startsWith("[")) return name.equals("clone") ? (vm, self, a) -> cloneArray(vm, self) : null;
    if (GuestFiles.handles(owner)) return (vm, self, a) -> vm.storage.invoke(owner, name, desc, params, self, a);
    if (GuestThreads.handles(owner)) return (vm, self, a) -> vm.threads.invoke(owner, self, key, a);
    if (FieldUpdater.handles(owner)) return (vm, self, a) -> FieldUpdater.invoke(vm, owner, name, self, a);
    if (Handles.handles(owner)) return Handles.op(owner, name, desc);
    if (GuestLoaders.handles(owner)) return (vm, self, a) -> vm.loaders.invoke(owner, name, key, self, a);
    if (name.equals("iterator") || name.equals("listIterator")) {
      Core.Op iterator = GuestListIterators.op(owner, name, desc);
      if (iterator != null) return iterator;
    }
    Class<?> c = name.equals("toArray") ? HostApi.type(owner) : null;
    if (c != null && Collection.class.isAssignableFrom(c)) {
      return switch (desc) {
        case "()[Ljava/lang/Object;" -> (vm, self, a) -> toArray(vm, self, null);
        case "([Ljava/lang/Object;)[Ljava/lang/Object;" -> (vm, self, a) -> toArray(vm, self, Objects.requireNonNull(a[0]));
        case "(Ljava/util/function/IntFunction;)[Ljava/lang/Object;" -> (vm, self, a) ->
            vm.call(self, "toArray", "([Ljava/lang/Object;)[Ljava/lang/Object;", vm.call(a[0], "apply", "(I)Ljava/lang/Object;", 0));
        default -> null;
      };
    }
    if (key.equals("equals(Ljava/lang/Object;)Z") && !owner.startsWith("Ljava/util/Enum") && (c = HostApi.type(owner)) != null
        && (Collection.class.isAssignableFrom(c) || Map.class.isAssignableFrom(c))) {
      Core.Op equal = Core.library(c, owner, name, desc);
      return (vm, self, a) -> equal.call(vm, self, new Object[]{collection(vm, a[0])});
    }
    Core.Op network = GuestNet.op(owner, name, desc, params);
    if (owner.equals("Ljava/net/ServerSocket;") && (name.equals("<init>") || name.equals("bind")))
      return AdbListeners.server(name, desc, network);
    if (network != null) return network;
    return switch (owner) {
      case GuestAtomics.TYPE -> (vm, self, a) -> vm.atomics.invoke(vm, key, self, a);
      case "Ljava/lang/Class;" -> GuestClass.op(name, key);
      case "Ljava/lang/reflect/Array;" -> GuestClass.array(name, key);
      case "Ljava/lang/reflect/AccessibleObject;" -> GuestMember.accessible(key);
      case "Ljava/lang/reflect/Proxy;" -> GuestProxy.op(key);
      case "Ljava/util/EnumSet;" -> GuestEnums.set(name, key);
      case "Ljava/util/EnumMap;" -> GuestEnums.map(key);
      default -> null;
    };
  }

  static Object field(Vm vm, FieldRef f) {
    switch (f.owner() + "." + f.name()) {
      case "Ljava/lang/System;.out": return vm.system.out;
      case "Ljava/lang/System;.err": return vm.system.err;
      case "Ljava/lang/System;.in": return vm.system.in;
      default: return GuestFiles.handles(f.owner()) ? GuestFiles.field(f) : null;
    }
  }

  /** The host view of an object whose class is redirected. Null when the library cannot have one. */
  static Object convert(Vm vm, Obj o, Class<?> want) {
    if (o.data instanceof GuestEnums.Table || o.data instanceof GuestEnums.Constants) return want.isInstance(o.data) ? o.data : null;
    return vm.storage.convert(o, want);
  }

  /** The library compares its collections by asking the other one for elements, so it needs to see an app's as one. */
  static Object collection(Vm vm, Object value) {
    if (value instanceof Obj e && (e.data instanceof GuestEnums.Table || e.data instanceof GuestEnums.Constants)) return e.data;
    if (!(value instanceof Inst o)) return value;
    return vm.isInstance(o, "Ljava/util/Collection;") ? vm.bridge.toHost(o, Collection.class)
        : vm.isInstance(o, "Ljava/util/Map;") ? vm.bridge.toHost(o, Map.class) : o;
  }

  private static Object cloneArray(Vm vm, Object self) {
    int length = java.lang.reflect.Array.getLength(self);
    Object copy = Interpreter.newArray(vm, vm.type(self), length);
    if (self instanceof Object[] from && !copy.getClass().isInstance(from)) Interpreter.arrayCopy(vm, from, 0, copy, 0, length);
    else System.arraycopy(self, 0, copy, 0, length);
    return copy;
  }

  static String text(Vm vm, Object value) {
    return value instanceof Obj o && Bridge.value(o) == o ? vm.text(o) : String.valueOf(value instanceof Obj o ? Bridge.value(o) : value);
  }

  // Guest reference arrays often share Object[] on the host. Java's generic array factories
  // must use the original guest component, including erased Kotlin varargs.
  private static Object copyOf(Vm vm, Object[] a, boolean range) {
    Object[] source = (Object[]) Objects.requireNonNull(a[0]);
    int from = range ? (int) a[1] : 0, size = (int) a[range ? 2 : 1] - from;
    if (range && size < 0) throw new IllegalArgumentException(from + " > " + a[2]);
    if (from < 0 || from > source.length) throw new ArrayIndexOutOfBoundsException(from);
    String type = a.length == (range ? 3 : 2) ? vm.arrayType(source) : ((Vm.Type) a[a.length - 1]).descriptor();
    Object[] copy = (Object[]) Interpreter.newArray(vm, type, size);
    Interpreter.arrayCopy(vm, source, from, copy, 0, Math.min(size, source.length - from));
    return copy;
  }

  private static Object[] toArray(Vm vm, Object self, Object target) throws Throwable {
    Object source = vm.bridge.toHost(self, Collection.class);
    Object[] items;
    if (source instanceof HostPeer p) {
      // Not virtually: a guest override may be what is calling super.toArray(). It still iterates the guest.
      PeerClass type = vm.bridge.shape(p.apksim$guest().type).peers;
      items = (Object[]) vm.bridge.parent(p, type, type.entry("toArray()[Ljava/lang/Object;"), new Object[0]);
    } else items = ((Collection<?>) source).toArray();
    if (target == null) {
      for (int i = 0; i < items.length; i++) if (items[i] instanceof HostPeer p) items[i] = p.apksim$guest();
      return items.getClass() == Object[].class ? items : Arrays.copyOf(items, items.length, Object[].class);
    }
    Object[] dest = (Object[]) target;
    if (dest.length < items.length) dest = (Object[]) Interpreter.newArray(vm, vm.arrayType(dest), items.length);
    for (int i = 0; i < items.length; i++) Interpreter.arrayPut(vm, dest, i, vm.bridge.toGuest(items[i]));
    if (dest.length > items.length) dest[items.length] = null;
    return dest;
  }

  /** java.util.logging without the host's configuration, handlers or files. Records go to the app's log. */
  private static final class Log extends java.util.logging.Logger {
    Log(Vm vm, String name) {
      super(name, null);
      setUseParentHandlers(false);
      addHandler(new java.util.logging.Handler() {
        private final java.util.logging.Formatter text = new java.util.logging.SimpleFormatter();
        @Override public void publish(java.util.logging.LogRecord r) {
          int level = r.getLevel().intValue();
          String message = text.formatMessage(r);
          if (r.getThrown() != null) message += "\n" + r.getThrown();
          vm.callStatic("Landroid/util/Log;", level >= 1000 ? "e" : level >= 900 ? "w" : level >= 800 ? "i" : "d",
              "(Ljava/lang/String;Ljava/lang/String;)I", getName() == null ? "" : getName(), message);
        }
        @Override public void flush() {}
        @Override public void close() {}
      });
    }
  }

  private static void install(Table t) {
    String object = "Ljava/lang/Object;", string = "Ljava/lang/String;", arrays = "Ljava/util/Arrays;", locale = "Ljava/util/Locale;";
    PhoneDate.hooks(t);
    t.on(object, "<init>()V", (vm, self, a) -> null);
    t.on("Ljava/lang/Record;", "<init>()V", (vm, self, a) -> null);
    t.on(object, "finalize()V", (vm, self, a) -> null);
    t.on(object, "clone()Ljava/lang/Object;", (vm, self, a) -> {
      if (self.getClass().isArray()) return cloneArray(vm, self);
      if (!vm.isInstance(self, "Ljava/lang/Cloneable;")) throw new CloneNotSupportedException(vm.binaryName(vm.type(self)));
      return vm.cloneObject((Obj) self);
    });
    t.on("Ljava/lang/StringBuilder;", "append(Ljava/lang/Object;)Ljava/lang/StringBuilder;", (vm, self, a) -> {
      ((StringBuilder) Interpreter.identity(self)).append(text(vm, a[0]));
      return self;
    });
    for (String name : new String[]{"equals", "deepEquals"}) {
      String objects = "Ljava/util/Objects;", desc = "(Ljava/lang/Object;Ljava/lang/Object;)Z";
      Core.Op equal = Core.library(Objects.class, objects, name, desc);
      t.on(objects, name + desc, (vm, self, a) -> {
        Object left = a[0] instanceof Inst ? a[0] : collection(vm, a[0]);
        return equal.call(vm, self, left instanceof Collection || left instanceof Map ? new Object[]{left, collection(vm, a[1])} : a);
      });
    }
    t.on(string, "valueOf(Ljava/lang/Object;)Ljava/lang/String;", (vm, self, a) -> text(vm, a[0]));
    for (String type : new String[]{"", "Ljava/lang/Class;"}) {
      t.on(arrays, "copyOf([Ljava/lang/Object;I" + type + ")[Ljava/lang/Object;", (vm, self, a) -> copyOf(vm, a, false));
      t.on(arrays, "copyOfRange([Ljava/lang/Object;II" + type + ")[Ljava/lang/Object;", (vm, self, a) -> copyOf(vm, a, true));
    }
    t.on(locale, "getDefault()Ljava/util/Locale;", (vm, self, a) -> vm.system.locale());
    t.on(locale, "getDefault(Ljava/util/Locale$Category;)Ljava/util/Locale;", (vm, self, a) -> vm.system.locale());
    // One process runs one app, so the library's own default may follow it.
    t.on(locale, "setDefault(Ljava/util/Locale;)V", (vm, self, a) -> { vm.system.locale((Locale) vm.bridge.toHost(Objects.requireNonNull(a[0]), Locale.class)); return null; });
    t.on(locale, "setDefault(Ljava/util/Locale$Category;Ljava/util/Locale;)V", (vm, self, a) -> {
      Locale.setDefault((Locale.Category) vm.bridge.toHost(a[0], Locale.Category.class), (Locale) vm.bridge.toHost(a[1], Locale.class));
      return null;
    });
    Core.Op dated = Core.library(java.util.Date.class, "Ljava/util/Date;", "<init>", "(J)V");
    t.on("Ljava/util/Date;", "<init>()V", (vm, self, a) -> dated.call(vm, self, new Object[]{vm.currentTimeMillis()}));
    String zone = "Ljava/util/TimeZone;", inLocale = "Ljava/util/Locale;", calendar = "Ljava/util/Calendar;";
    t.on(calendar, "getInstance()" + calendar, (vm, self, a) -> vm.clock(Calendar.getInstance(vm.system.locale())));
    for (String given : List.of(zone, inLocale, zone + inLocale)) {
      Core.Op made = Core.library(Calendar.class, calendar, "getInstance", "(" + given + ")" + calendar);
      t.on(calendar, "getInstance(" + given + ")" + calendar, (vm, self, a) -> vm.clock((Calendar) made.call(vm, self, a)));
    }
    String gregorian = "Ljava/util/GregorianCalendar;";
    for (String given : List.of("", zone, inLocale, zone + inLocale)) {
      Core.Op made = Core.library(java.util.GregorianCalendar.class, gregorian, "<init>", "(" + given + ")V");
      t.on(gregorian, "<init>(" + given + ")V", (vm, self, a) -> {
        made.call(vm, self, a);
        vm.clock((Calendar) ((Obj) self).data);
        return null;
      });
    }
    t.on("Ljava/time/Clock;", "systemUTC()Ljava/time/Clock;", (vm, self, a) -> vm.clock(java.time.ZoneOffset.UTC));
    t.on("Ljava/time/Clock;", "systemDefaultZone()Ljava/time/Clock;", (vm, self, a) -> vm.clock(java.time.ZoneId.systemDefault()));
    t.on("Ljava/time/Clock;", "system(Ljava/time/ZoneId;)Ljava/time/Clock;", (vm, self, a) ->
        vm.clock((java.time.ZoneId) vm.bridge.toHost(Objects.requireNonNull(a[0]), java.time.ZoneId.class)));
    // X.now() and X.now(zone): X.now(clock) with the app's clock.
    for (Class<?> c : List.of(java.time.Instant.class, java.time.LocalDate.class, java.time.LocalTime.class, java.time.LocalDateTime.class,
        java.time.ZonedDateTime.class, java.time.OffsetDateTime.class, java.time.OffsetTime.class, java.time.Year.class,
        java.time.YearMonth.class, java.time.MonthDay.class)) {
      String owner = c.descriptorString();
      Core.Op now = Core.library(c, owner, "now", "(Ljava/time/Clock;)" + owner);
      t.on(owner, "now()" + owner, (vm, self, a) -> now.call(vm, self, new Object[]{vm.clock(java.time.ZoneId.systemDefault())}));
      if (c != java.time.Instant.class) t.on(owner, "now(Ljava/time/ZoneId;)" + owner, (vm, self, a) ->
          now.call(vm, self, new Object[]{vm.clock((java.time.ZoneId) vm.bridge.toHost(Objects.requireNonNull(a[0]), java.time.ZoneId.class))}));
    }
    t.on("Ljava/nio/charset/Charset;", "defaultCharset()Ljava/nio/charset/Charset;", (vm, self, a) -> StandardCharsets.UTF_8);
    String logger = "Ljava/util/logging/Logger;";
    t.on(logger, "getLogger(Ljava/lang/String;)Ljava/util/logging/Logger;", (vm, self, a) ->
        vm.loggers.computeIfAbsent((String) Objects.requireNonNull(a[0]), n -> new Log(vm, n)));
    t.on(logger, "getAnonymousLogger()Ljava/util/logging/Logger;", (vm, self, a) -> new Log(vm, null));
    t.on(logger, "getGlobal()Ljava/util/logging/Logger;", (vm, self, a) -> vm.loggers.computeIfAbsent("global", n -> new Log(vm, n)));
    // Android runs the action directly. Keep it inside the interpreter.
    for (String action : new String[]{"PrivilegedAction", "PrivilegedExceptionAction"})
      for (String more : new String[]{"", "Ljava/security/AccessControlContext;"})
        t.on("Ljava/security/AccessController;", "doPrivileged(Ljava/security/" + action + ";" + more + ")Ljava/lang/Object;",
            (vm, self, a) -> vm.call(a[0], "run", "()Ljava/lang/Object;"));
    t.on("Ljava/lang/reflect/TypeVariable;", "getGenericDeclaration()Ljava/lang/reflect/GenericDeclaration;", (vm, self, a) ->
        self instanceof GuestTypes.Variable v ? v.declaration : vm.classObject(((java.lang.reflect.TypeVariable<?>) self).getGenericDeclaration() instanceof Class<?> c ? c.descriptorString() : "Ljava/lang/Object;"));
    String classValue = "Ljava/lang/ClassValue;";
    t.on(classValue, "<init>()V", (vm, self, a) -> null);
    t.on(classValue, "remove(Ljava/lang/Class;)V", (vm, self, a) -> { values(self).remove(((Vm.Type) a[0]).descriptor()); return null; });
    t.on(classValue, "get(Ljava/lang/Class;)Ljava/lang/Object;", (vm, self, a) -> {
      ClassValues known = values(self);
      String type = ((Vm.Type) Objects.requireNonNull(a[0])).descriptor();
      Object value = known.get(type);
      if (value == null) {
        // Outside any lock: it may ask for another class. The first result wins, as documented.
        value = vm.call(self, "computeValue", "(Ljava/lang/Class;)Ljava/lang/Object;", a[0]);
        Object raced = known.putIfAbsent(type, value == null ? NULL : value);
        if (raced != null) value = raced;
      }
      return value == NULL ? null : value;
    });
    Core.Op sequence = Core.library(SequenceInputStream.class, "Ljava/io/SequenceInputStream;", "<init>", "(Ljava/util/Enumeration;)V");
    t.on("Ljava/io/SequenceInputStream;", "<init>(Ljava/util/Enumeration;)V", (vm, self, a) -> {
      Enumeration<?> from = (Enumeration<?>) vm.bridge.toHost(Objects.requireNonNull(a[0]), Enumeration.class);
      return sequence.call(vm, self, new Object[]{new Enumeration<Object>() {
        @Override public boolean hasMoreElements() { return from.hasMoreElements(); }
        @Override public Object nextElement() { return vm.bridge.toHost(vm.bridge.toGuest(from.nextElement()), InputStream.class); }
      }});
    });
    // Serialization metadata names guest classes.
    String field = "Ljava/io/ObjectStreamField;";
    t.on(field, "<init>(Ljava/lang/String;Ljava/lang/Class;)V", (vm, self, a) -> { ((Obj) self).data = new StreamField((String) Objects.requireNonNull(a[0]), (Vm.Type) Objects.requireNonNull(a[1]), false); return null; });
    t.on(field, "<init>(Ljava/lang/String;Ljava/lang/Class;Z)V", (vm, self, a) -> { ((Obj) self).data = new StreamField((String) Objects.requireNonNull(a[0]), (Vm.Type) Objects.requireNonNull(a[1]), (int) a[2] != 0); return null; });
    // The guest's archives come from its own files and from the APK, never from a host path.
    for (String zip : new String[]{"Ljava/util/zip/ZipFile;", "Ljava/util/jar/JarFile;"})
      for (String args : new String[]{"Ljava/lang/String;", "Ljava/io/File;", "Ljava/io/File;I", "Ljava/lang/String;Z", "Ljava/io/File;Z", "Ljava/io/File;ZI",
          "Ljava/io/File;ILjava/nio/charset/Charset;", "Ljava/io/File;Ljava/nio/charset/Charset;", "Ljava/lang/String;Ljava/nio/charset/Charset;"}) {
        int mode = args.indexOf('I', args.indexOf(';')), verify = args.indexOf(";Z");
        boolean charset = args.endsWith("Charset;");
        t.on(zip, "<init>(" + args + ")V", (vm, self, a) -> {
          GuestZip.open(vm, (Obj) self, a[0] instanceof String path ? path : vm.storage.pathOf(Objects.requireNonNull(a[0])), verify < 0 || (int) a[1] != 0,
              mode < 0 ? java.util.zip.ZipFile.OPEN_READ : (int) a[verify < 0 ? 1 : 2],
              charset ? (java.nio.charset.Charset) vm.bridge.toHost(Objects.requireNonNull(a[a.length - 1], "charset"), java.nio.charset.Charset.class) : java.nio.charset.StandardCharsets.UTF_8);
          return null;
        });
      }
  }

  /** ClassValue over guest classes: the values each instance has computed. */
  private static final class ClassValues extends ConcurrentHashMap<String, Object> implements Bridge.Internal {}
  private static ClassValues values(Object self) {
    Obj o = (Obj) self;
    synchronized (o) {
      if (!(o.data instanceof ClassValues)) o.data = new ClassValues();
      return (ClassValues) o.data;
    }
  }
  private static final Object NULL = new Object();

  private record StreamField(String name, Vm.Type type, boolean unshared) implements Dynamic.Target {
    public boolean matches(String key) { return !Monitors.handles(key) && !key.startsWith("getClass("); }
    public Object call(Vm vm, String key, Object[] words) {
      String descriptor = type.descriptor();
      return switch (key) {
        case "getName()Ljava/lang/String;" -> name;
        case "getType()Ljava/lang/Class;" -> type;
        case "getTypeCode()C" -> (int) descriptor.charAt(0);
        case "getTypeString()Ljava/lang/String;" -> Vm.reference(descriptor) ? descriptor : null;
        case "isUnshared()Z" -> unshared ? 1 : 0;
        case "isPrimitive()Z" -> Vm.reference(descriptor) ? 0 : 1;
        default -> throw new UnsupportedOperationException("ObjectStreamField." + key);
      };
    }
  }

  private HostHooks() {}
}
