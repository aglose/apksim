package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.util.*;

/**
 * Java serialization of the app's own objects. The JDK's streams do the protocol: sharing, cycles, library values and
 * the writeObject/readObject streams an app sees. A guest object travels as one of the small forms below, because it
 * has no java.lang.Class for the JDK to describe. A stream therefore reads back in this engine, and one written by
 * a real JVM reads as long as it holds library classes only.
 */
final class GuestSerial {
  private static final String OUT = "Ljava/io/ObjectOutputStream;", IN = "Ljava/io/ObjectInputStream;", OBJECT = "Ljava/lang/Object;",
      SERIALIZABLE = "Ljava/io/Serializable;", EXTERNAL = "Ljava/io/Externalizable;", CLASS = "Ljava/lang/Class;", DESCRIPTION = "Ljava/io/ObjectStreamClass;";

  /** The class a guest's stream extends in place of the JDK's own. */
  static Class<?> base(Class<?> c) { return c == ObjectOutputStream.class ? Out.class : c == ObjectInputStream.class ? In.class : c; }

  /** The class whose writeObject or readObject is running. */
  private record Level(Inst object, DexClass type) {}

  static class Out extends ObjectOutputStream {
    private Vm vm;
    private boolean replacing;
    private PutForm put;
    private final Deque<Level> levels = new ArrayDeque<>();
    private final Map<Object, Form> known = new IdentityHashMap<>();
    protected Out(OutputStream to) throws IOException { super(to); super.enableReplaceObject(true); }
    Vm vm() { return this instanceof HostPeer p ? p.apksim$vm() : vm; }
    @Override protected boolean enableReplaceObject(boolean on) { boolean before = replacing; replacing = on; return before; }
    @Override public void reset() throws IOException { super.reset(); known.clear(); }

    @Override protected final Object replaceObject(Object o) throws IOException {
      if (o == null || o instanceof Form) return o;
      Vm vm = vm();
      Object value = o instanceof HostPeer p ? p.apksim$guest() : o instanceof Obj b && !(b instanceof Inst) ? Bridge.value(b) : o;
      if (value instanceof Inst i) {
        Form form = known.get(i);
        if (form != null) return form;
        Object swapped = i;
        while (swapped instanceof Inst s && vm.hasMethod(s, "writeReplace", "()" + OBJECT)) {
          Object next = call(vm, s, "writeReplace", "()" + OBJECT);
          if (next == null) return null;
          boolean same = next == s || next instanceof Inst n && n.cls == s.cls;
          swapped = next;
          if (same) break;
        }
        value = swapped;
        if (value instanceof Inst s && (form = known.get(s)) == null) known.put(s, form = form(vm, s));
        if (form != null) { known.put(i, form); return form; }
        if (value instanceof Obj b) value = Bridge.value(b);
      }
      if (this instanceof HostPeer p && replacing && vm.hasMethod(p.apksim$guest(), "replaceObject", "(" + OBJECT + ")" + OBJECT)) {
        Object next = call(vm, p.apksim$guest(), "replaceObject", "(" + OBJECT + ")" + OBJECT, vm.bridge.toGuest(value));
        if (next != value && !(next instanceof Obj b && Bridge.value(b) == value)) return next instanceof Inst || next == null ? replaceObject(next) : next instanceof Obj b ? Bridge.value(b) : next;
      }
      if (value instanceof Vm.Type t) return new ClassForm(t.descriptor());
      if (value instanceof Object[] a) {
        String type = vm.arrayType(a);
        return type.equals(a.getClass().descriptorString()) ? a : new ArrayForm(type, a);
      }
      if (value instanceof Obj b) {
        if (b.data instanceof GuestEnums.Table t) return new EnumsForm(t.type, new ArrayList<>(t.keySet()), new ArrayList<>(t.values()));
        if (b.data instanceof GuestEnums.Constants c) return new EnumsForm(c.type, new ArrayList<>(c), null);
        if (b.type.equals("Ljava/io/File;")) return new FileForm(vm.storage.pathOf(b));
        throw new NotSerializableException(vm.binaryName(b.type));
      }
      return value;
    }

    private Form form(Vm vm, Inst i) throws IOException {
      if (vm.isInstance(i, "Ljava/lang/Enum;")) return new EnumForm(GuestEnums.declaring(vm, i.type), (String) vm.call(i, "name", "()Ljava/lang/String;"));
      if (!vm.isInstance(i, SERIALIZABLE)) throw new NotSerializableException(vm.binaryName(i.type));
      return new ObjectForm(vm, i);
    }

    private Level level() throws NotActiveException {
      Level at = levels.peek();
      if (at == null) throw new NotActiveException("not in call to writeObject");
      return at;
    }

    void defaults() throws IOException {
      Level at = level();
      List<DexClass.Field> fields = new ArrayList<>();
      List<String> names = new ArrayList<>();
      at.type.instanceFields((name, f) -> { if ((f.access() & 0x80) == 0) { names.add(name); fields.add(f); } });
      writeInt(fields.size());
      for (int i = 0; i < names.size(); i++) {
        DexClass.Field f = fields.get(i);
        writeUTF(names.get(i));
        writeUTF(f.type());
        if (Vm.reference(f.type())) writeObject(vm().bridge.toHost(at.object.refs[f.slot()], Object.class));
        else writeLong(at.object.prims[f.slot()]);
      }
    }
  }

  static class In extends ObjectInputStream {
    private Vm vm;
    private boolean resolving;
    private int depth;
    private final Deque<Level> levels = new ArrayDeque<>();
    private final List<Object> containers = new ArrayList<>();
    private final TreeMap<Integer, List<Runnable>> validations = new TreeMap<>(Comparator.reverseOrder());
    protected In(InputStream from) throws IOException { super(from); super.enableResolveObject(true); }
    Vm vm() { return this instanceof HostPeer p ? p.apksim$vm() : vm; }
    @Override protected boolean enableResolveObject(boolean on) { boolean before = resolving; resolving = on; return before; }

    @Override protected final Class<?> resolveClass(ObjectStreamClass type) throws IOException, ClassNotFoundException {
      for (Class<?> own : FORMS) if (own.getName().equals(type.getName())) return own;
      if (this instanceof HostPeer p && vm().hasMethod(p.apksim$guest(), "resolveClass", "(" + DESCRIPTION + ")" + CLASS)) {
        Object c = call(vm(), p.apksim$guest(), "resolveClass", "(" + DESCRIPTION + ")" + CLASS, type);
        return host(((Vm.Type) Objects.requireNonNull(c)).descriptor(), type.getName());
      }
      return host(null, type.getName());
    }

    /** Library classes of the stream. Collections use some that are not public themselves. */
    private static Class<?> host(String descriptor, String name) throws IOException, ClassNotFoundException {
      if (descriptor != null && HostApi.type(descriptor) != null) return allowed(HostApi.type(descriptor));
      Class<?> c = switch (name) {
        case "int" -> int.class; case "long" -> long.class; case "boolean" -> boolean.class; case "byte" -> byte.class;
        case "char" -> char.class; case "short" -> short.class; case "float" -> float.class; case "double" -> double.class; case "void" -> void.class;
        default -> Class.forName(name, false, null);
      };
      return allowed(c);
    }
    private static Class<?> allowed(Class<?> c) throws InvalidClassException {
      Class<?> element = c;
      while (element.isArray()) element = element.componentType();
      if (HostApi.redirected(element)) throw new InvalidClassException(c.getName(), "a class of the device");
      return c;
    }

    /** The guest class a form names, as the app's own resolveClass decides. */
    String type(String descriptor) throws IOException, ClassNotFoundException {
      Object c = this instanceof HostPeer p && descriptor.startsWith("L") && vm().hasMethod(p.apksim$guest(), "resolveClass", "(" + DESCRIPTION + ")" + CLASS)
          ? call(vm(), p.apksim$guest(), "resolveClass", "(" + DESCRIPTION + ")" + CLASS, description(vm(), (Vm.Type) vm().classObject(descriptor))) : null;
      if (c != null) return ((Vm.Type) c).descriptor();
      String element = descriptor.substring(descriptor.lastIndexOf('[') + 1);
      if (element.startsWith("L") && !HostApi.boot(element) && vm().definition(element) == null && !Vm.platform(element)) throw new ClassNotFoundException(vm().binaryName(element));
      return descriptor;
    }

    @Override protected final Object resolveObject(Object o) throws IOException {
      if (depth > 0 && (o instanceof Collection || o instanceof Map || o instanceof Object[])) containers.add(o);
      if (this instanceof HostPeer p && resolving && vm().hasMethod(p.apksim$guest(), "resolveObject", "(" + OBJECT + ")" + OBJECT))
        return vm().bridge.toHost(call(vm(), p.apksim$guest(), "resolveObject", "(" + OBJECT + ")" + OBJECT, vm().bridge.toGuest(o)), Object.class);
      return o;
    }

    /** What a stream reference means to the guest. An object that refers back to one still being read finds its form. */
    Object value(Object o) { return o instanceof Form f ? f.value() : vm().bridge.toGuest(o); }

    void enter() { depth++; }
    void leave() {
      if (--depth > 0) return;
      containers.forEach(this::settle);
      containers.clear();
      List<Runnable> ready = new ArrayList<>();
      validations.values().forEach(ready::addAll);
      validations.clear();
      ready.forEach(Runnable::run);
    }

    // A library collection inside the graph may have been given a form for the same reason.
    @SuppressWarnings("unchecked") private void settle(Object container) {
      try {
        if (container instanceof Object[] a) { for (int i = 0; i < a.length; i++) if (a[i] instanceof Form f) a[i] = f.value(); }
        else if (container instanceof Map<?, ?> m) {
          if (m.keySet().stream().anyMatch(Form.class::isInstance)) {
            Map<Object, Object> own = (Map<Object, Object>) m, copy = new LinkedHashMap<>(own);
            own.clear();
            copy.forEach((k, v) -> own.put(k instanceof Form f ? f.value() : k, v));
          }
          for (Map.Entry<?, ?> e : m.entrySet()) if (e.getValue() instanceof Form f) ((Map.Entry<Object, Object>) e).setValue(f.value());
        } else if (((Collection<?>) container).stream().anyMatch(Form.class::isInstance)) {
          if (container instanceof List<?> l) ((List<Object>) l).replaceAll(o -> o instanceof Form f ? f.value() : o);
          else {
            Collection<Object> own = (Collection<Object>) container;
            List<Object> copy = new ArrayList<>(own);
            own.clear();
            for (Object o : copy) own.add(o instanceof Form f ? f.value() : o);
          }
        }
      } catch (UnsupportedOperationException fixed) {
        throw new UnsupportedOperationException("reading a " + container.getClass().getName() + " that contains an object it is part of");
      }
    }

    private Level level() throws NotActiveException {
      Level at = levels.peek();
      if (at == null) throw new NotActiveException("not in call to readObject");
      return at;
    }

    Map<String, Object> fields() throws IOException, ClassNotFoundException {
      Map<String, Object> read = new LinkedHashMap<>();
      for (int n = readInt(); n > 0; n--) {
        String name = readUTF(), type = readUTF();
        read.put(name + ":" + (Vm.reference(type) ? OBJECT : type), Vm.reference(type) ? value(readObject()) : (Object) readLong());
      }
      return read;
    }

    void defaults() throws IOException, ClassNotFoundException {
      Level at = level();
      Map<String, Object> read = fields();
      at.type.instanceFields((name, f) -> {
        if ((f.access() & 0x80) != 0) return;
        String key = name + ":" + (Vm.reference(f.type()) ? OBJECT : f.type());
        if (!read.containsKey(key)) return;
        Object v = read.get(key);
        if (!Vm.reference(f.type())) at.object.prims[f.slot()] = (long) v;
        else {
          if (v != null && !vm().isInstance(v, f.type()))
            throw new ClassCastException("cannot assign instance of " + vm().binaryName(vm().type(v)) + " to field " + vm().binaryName(at.type.type) + "." + name);
          at.object.refs[f.slot()] = v;
        }
      });
    }
  }

  // ---- what travels ----

  /** Stands for a guest value in the stream. */
  private abstract static class Form implements Externalizable {
    private static final long serialVersionUID = 1;
    private transient Object value;
    Object value() { return value; }
    void value(Object v) { value = v; }
    @Override public final void writeExternal(ObjectOutput to) throws IOException { write((Out) to); }
    @Override public final void readExternal(ObjectInput from) throws IOException, ClassNotFoundException {
      In in = (In) from;
      in.enter();
      try { read(in); } finally { in.leave(); }
    }
    abstract void write(Out out) throws IOException;
    abstract void read(In in) throws IOException, ClassNotFoundException;
    protected Object readResolve() { return value; }
  }

  private static final Class<?>[] FORMS = {ObjectForm.class, LevelForm.class, EnumForm.class, ClassForm.class, ArrayForm.class, EnumsForm.class, FileForm.class};

  public static final class ClassForm extends Form {
    private String type;
    public ClassForm() {}
    ClassForm(String type) { this.type = type; }
    @Override void write(Out out) throws IOException { out.writeUTF(type); }
    @Override void read(In in) throws IOException, ClassNotFoundException { value(in.vm().classObject(in.type(in.readUTF()))); }
  }

  public static final class FileForm extends Form {
    private String path;
    public FileForm() {}
    FileForm(String path) { this.path = path; }
    @Override void write(Out out) throws IOException { out.writeUTF(path); }
    @Override void read(In in) throws IOException { value(in.vm().construct("Ljava/io/File;", "(Ljava/lang/String;)V", in.readUTF())); }
  }

  public static final class EnumForm extends Form {
    private String type, name;
    public EnumForm() {}
    EnumForm(String type, String name) { this.type = type; this.name = name; }
    @Override void write(Out out) throws IOException { out.writeUTF(type); out.writeUTF(name); }
    @Override void read(In in) throws IOException, ClassNotFoundException {
      String type = in.type(in.readUTF()), name = in.readUTF();
      try { value(in.vm().callStatic("Ljava/lang/Enum;", "valueOf", "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Enum;", in.vm().classObject(type), name)); }
      catch (Vm.Thrown t) { throw new InvalidObjectException("enum constant " + name + " does not exist in class " + in.vm().binaryName(type)); }
    }
  }

  public static final class ArrayForm extends Form {
    private String type;
    private Object[] items;
    public ArrayForm() {}
    ArrayForm(String type, Object[] items) { this.type = type; this.items = items; }
    @Override void write(Out out) throws IOException {
      out.writeUTF(type);
      out.writeInt(items.length);
      for (Object o : items) out.writeObject(out.vm().bridge.toHost(o, Object.class));
    }
    @Override void read(In in) throws IOException, ClassNotFoundException {
      Object[] own = (Object[]) Interpreter.newArray(in.vm(), in.type(in.readUTF()), in.readInt());
      value(own);
      for (int i = 0; i < own.length; i++) Interpreter.arrayPut(in.vm(), own, i, in.value(in.readObject()));
    }
  }

  /** An EnumSet, or an EnumMap when it has values. */
  public static final class EnumsForm extends Form {
    private String type;
    private List<Object> keys, values;
    public EnumsForm() {}
    EnumsForm(String type, List<Object> keys, List<Object> values) { this.type = type; this.keys = keys; this.values = values; }
    @Override void write(Out out) throws IOException {
      out.writeUTF(type);
      out.writeBoolean(values != null);
      out.writeInt(keys.size());
      for (int i = 0; i < keys.size(); i++) {
        out.writeObject(keys.get(i));
        if (values != null) out.writeObject(out.vm().bridge.toHost(values.get(i), Object.class));
      }
    }
    @Override void read(In in) throws IOException, ClassNotFoundException {
      Vm vm = in.vm();
      Object type = vm.classObject(in.type(in.readUTF()));
      boolean map = in.readBoolean();
      Object own = map ? vm.construct("Ljava/util/EnumMap;", "(Ljava/lang/Class;)V", type)
          : vm.callStatic("Ljava/util/EnumSet;", "noneOf", "(Ljava/lang/Class;)Ljava/util/EnumSet;", type);
      value(own);
      for (int n = in.readInt(); n > 0; n--) {
        Object key = in.value(in.readObject());
        if (map) ((GuestEnums.Table) ((Obj) own).data).put(key, in.value(in.readObject()));
        else ((GuestEnums.Constants) ((Obj) own).data).add(key);
      }
    }
  }

  /** The part of an object that one class declares. The stream keeps the parts apart, whatever each one reads. */
  public static final class LevelForm extends Form {
    private Inst object;
    private DexClass type;
    public LevelForm() {}
    LevelForm(Inst object, DexClass type) { this.object = object; this.type = type; }
    private static final String WRITE = "(" + OUT + ")V", READ = "(" + IN + ")V";
    private static boolean own(DexClass c, String name, String desc) {
      DexMethod m = c.methods.get(c.vm.key(name, desc));
      return m != null && m.isPrivate() && !m.isStatic();
    }
    @Override void write(Out out) throws IOException {
      out.writeUTF(type.type);
      out.levels.push(new Level(object, type));
      PutForm before = out.put;
      out.put = null;
      try {
        if (own(type, "writeObject", WRITE)) direct(out.vm(), type.type, object, "writeObject", WRITE, out.vm().bridge.toGuest(out));
        else out.defaults();
      } finally { out.levels.pop(); out.put = before; }
    }
    @Override void read(In in) throws IOException, ClassNotFoundException {
      String name = in.type(in.readUTF());
      Inst object = in.levels.element().object;
      DexClass type = object.cls;
      while (type != null && !type.type.equals(name)) type = type.superclass();
      if (type == null) throw new InvalidClassException(in.vm().binaryName(name), "not a class of the object");
      in.levels.push(new Level(object, type));
      try {
        if (own(type, "readObject", READ)) direct(in.vm(), type.type, object, "readObject", READ, in.vm().bridge.toGuest(in));
        else in.defaults();
      } finally { in.levels.pop(); }
    }
  }

  public static final class ObjectForm extends Form {
    private Inst object;
    public ObjectForm() {}
    ObjectForm(Vm vm, Inst object) { this.object = object; }

    private static List<DexClass> levels(Vm vm, DexClass c) {
      List<DexClass> all = new ArrayList<>();
      for (; c != null && vm.assignable(c.type, SERIALIZABLE); c = c.superclass()) all.add(0, c);
      return all;
    }

    @Override void write(Out out) throws IOException {
      Vm vm = out.vm();
      out.writeUTF(object.type);
      if (vm.isInstance(object, EXTERNAL)) {
        call(vm, object, "writeExternal", "(Ljava/io/ObjectOutput;)V", vm.bridge.toGuest(out));
        return;
      }
      library(out, vm);
      List<DexClass> levels = levels(vm, object.cls);
      out.writeInt(levels.size());
      for (DexClass c : levels) out.writeObject(new LevelForm(object, c));
    }

    /** What a serializable library superclass holds: an exception's message, a list's elements. */
    private void library(Out out, Vm vm) throws IOException {
      String parent = object.cls.platformParent;
      if (parent.equals(OBJECT) || !HostApi.boot(parent) || !vm.assignable(parent, SERIALIZABLE)) return;
      Object data = Bridge.data(object);
      if (data instanceof Throwable t) {
        out.writeObject(own(vm, t, "getMessage()Ljava/lang/String;"));
        out.writeObject(own(vm, t, "getCause()Ljava/lang/Throwable;"));
        out.writeObject(t.getSuppressed());
      } else if (data instanceof Collection<?> c) {
        out.writeObject(data instanceof SortedSet<?> s ? s.comparator() : data instanceof PriorityQueue<?> q ? q.comparator() : null);
        out.writeObject(own(vm, c, "toArray()[Ljava/lang/Object;"));
      } else if (data instanceof Map<?, ?> m) {
        out.writeObject(data instanceof SortedMap<?, ?> s ? s.comparator() : null);
        List<Object> all = new ArrayList<>();
        for (Object e : (Set<?>) own(vm, m, "entrySet()Ljava/util/Set;")) { all.add(((Map.Entry<?, ?>) e).getKey()); all.add(((Map.Entry<?, ?>) e).getValue()); }
        out.writeObject(all.toArray());
      } else if (data instanceof Date d) out.writeLong(d.getTime());
      else if (!stateless(parent)) throw new UnsupportedOperationException("serializing the state of " + parent);
    }

    private static boolean stateless(String parent) { return parent.equals("Ljava/lang/Number;") || parent.equals("Ljava/lang/Record;") || parent.equals("Ljava/util/EventObject;"); }

    private static Object own(Vm vm, Object peer, String key) {
      PeerClass type = vm.bridge.shape(((HostPeer) peer).apksim$guest().type).peers;
      try { return vm.bridge.parent((HostPeer) peer, type, type.entry(key), new Object[0]); }
      catch (Throwable t) { throw sneak(t); }
    }

    @Override void read(In in) throws IOException, ClassNotFoundException {
      Vm vm = in.vm();
      String type = in.type(in.readUTF());
      Inst made = (Inst) vm.allocate(type);
      value(made);
      if (vm.isInstance(made, EXTERNAL)) {
        construct(vm, made.cls, made);
        call(vm, made, "readExternal", "(Ljava/io/ObjectInput;)V", vm.bridge.toGuest(in));
      } else {
        DexClass plain = made.cls;
        while (plain != null && vm.assignable(plain.type, SERIALIZABLE)) plain = plain.superclass();
        if (plain != null) construct(vm, plain, made);
        else library(in, vm, made);
        in.levels.push(new Level(made, made.cls));
        try { for (int n = in.readInt(); n > 0; n--) in.readObject(); } finally { in.levels.pop(); }
      }
      if (vm.hasMethod(made, "readResolve", "()" + OBJECT)) value(call(vm, made, "readResolve", "()" + OBJECT));
    }

    private static void construct(Vm vm, DexClass c, Inst object) throws IOException {
      DexMethod m = c.methods.get(vm.key("<init>", "()V"));
      if (m == null) throw new InvalidClassException(vm.binaryName(object.type), "no valid constructor");
      direct(vm, c.type, object, "<init>", "()V");
    }

    @SuppressWarnings("unchecked") private static void library(In in, Vm vm, Inst made) throws IOException, ClassNotFoundException {
      String parent = made.cls.platformParent;
      if (parent.equals(OBJECT) || !HostApi.boot(parent) || !vm.assignable(parent, SERIALIZABLE)) { direct(vm, parent, made, "<init>", "()V"); return; }
      Class<?> c = HostApi.type(parent);
      if (Throwable.class.isAssignableFrom(c)) {
        Object message = in.readObject();
        Throwable cause = (Throwable) in.readObject();
        Throwable[] suppressed = (Throwable[]) in.readObject();
        if (message == null) direct(vm, parent, made, "<init>", "()V");
        else direct(vm, parent, made, "<init>", "(Ljava/lang/String;)V", message);
        Throwable t = (Throwable) Bridge.data(made);
        if (cause != null) t.initCause(cause);
        for (Throwable s : suppressed) t.addSuppressed(s);
      } else if (Collection.class.isAssignableFrom(c) || Map.class.isAssignableFrom(c)) {
        Object order = in.value(in.readObject());
        Object[] all = (Object[]) in.readObject();
        if (order == null) direct(vm, parent, made, "<init>", "()V");
        else direct(vm, parent, made, "<init>", "(Ljava/util/Comparator;)V", order);
        for (int i = 0; i < all.length; i++)
          if (Collection.class.isAssignableFrom(c)) direct(vm, parent, made, "add", "(" + OBJECT + ")Z", in.value(all[i]));
          else direct(vm, parent, made, "put", "(" + OBJECT + OBJECT + ")" + OBJECT, in.value(all[i]), in.value(all[++i]));
      } else if (Date.class.isAssignableFrom(c)) direct(vm, parent, made, "<init>", "(J)V", in.readLong());
      else direct(vm, parent, made, "<init>", "()V");
    }
  }

  // ---- calls into the guest, whose exceptions are the stream's ----

  private static RuntimeException sneak(Throwable t) { throw GuestSerial.<RuntimeException>as(t); }
  @SuppressWarnings("unchecked") private static <T extends Throwable> T as(Throwable t) throws T { throw (T) t; }

  private static Object call(Vm vm, Object self, String name, String desc, Object... args) {
    try { return Vm.ref(vm.call(self, name, desc, args)); }
    catch (Vm.Thrown t) { throw sneak(vm.bridge.thrown(t)); }
  }

  /** A method of one class, whatever a subclass has. */
  private static void direct(Vm vm, String owner, Object self, String name, String desc, Object... args) {
    MethodKey key = vm.key(name, desc);
    Object[] words = new Object[key.words.length + 1];
    words[0] = self;
    int at = 1;
    for (int i = 0; i < args.length; i++) { words[at] = args[i]; at += Vm.wide(key.params[i]) ? 2 : 1; }
    try { vm.dispatch(owner, key, self, words, null); }
    catch (Vm.Thrown t) { throw sneak(vm.bridge.thrown(t)); }
  }

  // ---- fields by name ----

  private static final class PutForm extends ObjectOutputStream.PutField {
    private final Vm vm;
    private final Map<String, Object> values = new LinkedHashMap<>();
    PutForm(Vm vm) { this.vm = vm; }
    private void set(String name, String type, Object v) { values.put(name + ":" + type, Core.guest(vm, v, type)); }
    @Override public void put(String name, boolean v) { set(name, "Z", v); }
    @Override public void put(String name, byte v) { set(name, "B", v); }
    @Override public void put(String name, char v) { set(name, "C", v); }
    @Override public void put(String name, short v) { set(name, "S", v); }
    @Override public void put(String name, int v) { set(name, "I", v); }
    @Override public void put(String name, long v) { set(name, "J", v); }
    @Override public void put(String name, float v) { set(name, "F", v); }
    @Override public void put(String name, double v) { set(name, "D", v); }
    @Override public void put(String name, Object v) { values.put(name + ":" + OBJECT, v); }
    @Deprecated @Override public void write(ObjectOutput out) throws IOException {
      out.writeInt(values.size());
      for (var e : values.entrySet()) {
        int colon = e.getKey().lastIndexOf(':');
        String type = e.getKey().substring(colon + 1);
        out.writeUTF(e.getKey().substring(0, colon));
        out.writeUTF(type);
        if (Vm.reference(type)) out.writeObject(e.getValue()); else out.writeLong(((Number) e.getValue()).longValue());
      }
    }
  }

  private static final class GetForm extends ObjectInputStream.GetField {
    private final Vm vm;
    private final Map<String, Object> values;
    GetForm(Vm vm, Map<String, Object> values) { this.vm = vm; this.values = values; }
    @Override public ObjectStreamClass getObjectStreamClass() { throw new UnsupportedOperationException("GetField.getObjectStreamClass()"); }
    @Override public boolean defaulted(String name) { return values.keySet().stream().noneMatch(k -> k.startsWith(name + ":")); }
    private Object number(String name, String type, Object other) {
      Object v = values.get(name + ":" + type);
      return v == null ? other : Core.host(Vm.wide(type) ? v : (Object) (int) (long) v, type);
    }
    @Override public boolean get(String name, boolean v) { return (boolean) number(name, "Z", v); }
    @Override public byte get(String name, byte v) { return (byte) number(name, "B", v); }
    @Override public char get(String name, char v) { return (char) number(name, "C", v); }
    @Override public short get(String name, short v) { return (short) number(name, "S", v); }
    @Override public int get(String name, int v) { Object n = values.get(name + ":I"); return n == null ? v : (int) (long) n; }
    @Override public long get(String name, long v) { Object n = values.get(name + ":J"); return n == null ? v : (long) n; }
    @Override public float get(String name, float v) { return (float) number(name, "F", v); }
    @Override public double get(String name, double v) { return (double) number(name, "D", v); }
    @Override public Object get(String name, Object v) { String k = name + ":" + OBJECT; return values.containsKey(k) ? vm.bridge.toHost(values.get(k), Object.class) : v; }
  }

  /** JUnit Result looks up its serialized form as the class initializes. A caller gets its own array. */
  private static Object serialFields(Vm vm, DexClass c) {
    String array = "[Ljava/io/ObjectStreamField;";
    List<Object> fields = new ArrayList<>();
    if (c != null && vm.assignable(c.type, SERIALIZABLE) && !vm.assignable(c.type, EXTERNAL)) {
      DexClass.Field declared = c.own("serialPersistentFields", array);
      if (declared != null && (declared.access() & 0x1a) == 0x1a) { // private static final
        c.initialize();
        if (c.staticRefs[declared.slot()] instanceof Object[] explicit) {
          Object copy = Interpreter.newArray(vm, array, explicit.length);
          System.arraycopy(explicit, 0, copy, 0, explicit.length);
          return copy;
        }
      }
      // The stream descriptor orders primitive fields first, then references, each by name.
      Map<String, String> names = new TreeMap<>();
      c.instanceFields((name, field) -> {
        if ((field.access() & 0x80) == 0) names.put(name, field.type());
      });
      for (boolean reference : new boolean[]{false, true}) names.forEach((name, type) -> {
        if (Vm.reference(type) == reference) fields.add(vm.construct("Ljava/io/ObjectStreamField;",
            "(Ljava/lang/String;Ljava/lang/Class;)V", name, vm.classObject(type)));
      });
    }
    Object out = Interpreter.newArray(vm, array, fields.size());
    for (int i = 0; i < fields.size(); i++) Interpreter.arrayPut(vm, out, i, fields.get(i));
    return out;
  }

  /** ObjectStreamClass of a guest class. */
  private record Description(Vm vm, Vm.Type type) implements Dynamic.Target {
    public boolean matches(String key) { return !Monitors.handles(key) && !key.startsWith("getClass(") && !key.startsWith("equals(") && !key.startsWith("hashCode("); }
    public Object call(Vm vm, String key, Object[] words) {
      DexClass c = vm.definition(type.descriptor());
      return switch (key) {
        case "getName()Ljava/lang/String;" -> vm.binaryName(type.descriptor());
        case "forClass()Ljava/lang/Class;" -> type;
        case "getFields()[Ljava/io/ObjectStreamField;" -> serialFields(vm, c);
        case "getSerialVersionUID()J" -> {
          DexClass.Field f = c == null ? null : c.field("serialVersionUID", "J", true);
          if (f == null || f.owner() != c) throw new UnsupportedOperationException("the default serialVersionUID of " + type.descriptor());
          c.initialize();
          yield c.staticPrims[f.slot()];
        }
        case "toString()Ljava/lang/String;" -> vm.binaryName(type.descriptor()) + ";";
        default -> throw new UnsupportedOperationException("ObjectStreamClass." + key);
      };
    }
  }

  private static Obj description(Vm vm, Vm.Type type) {
    Obj o = vm.valueObject(DESCRIPTION);
    o.data = new Description(vm, type);
    return o;
  }

  static void install(HostHooks.Table t) {
    String output = "Ljava/io/OutputStream;", input = "Ljava/io/InputStream;";
    t.on(OUT, "<init>(" + output + ")V", (vm, self, a) -> {
      Obj o = (Obj) self;
      OutputStream to = (OutputStream) vm.bridge.toHost(Objects.requireNonNull(a[0]), OutputStream.class);
      if (!o.type.equals(OUT)) { o.data = vm.bridge.construct(o, "(" + output + ")V", new Object[]{to}); return null; }
      Out made = new Out(to);
      made.vm = vm;
      o.data = made;
      return null;
    });
    t.on(IN, "<init>(" + input + ")V", (vm, self, a) -> {
      Obj o = (Obj) self;
      InputStream from = (InputStream) vm.bridge.toHost(Objects.requireNonNull(a[0]), InputStream.class);
      if (!o.type.equals(IN)) { o.data = vm.bridge.construct(o, "(" + input + ")V", new Object[]{from}); return null; }
      In made = new In(from);
      made.vm = vm;
      o.data = made;
      return null;
    });
    t.on(OUT, "defaultWriteObject()V", (vm, self, a) -> { out(self).defaults(); return null; });
    t.on(OUT, "putFields()Ljava/io/ObjectOutputStream$PutField;", (vm, self, a) -> {
      Out out = out(self);
      out.level();
      return out.put == null ? out.put = new PutForm(vm) : out.put;
    });
    t.on(OUT, "writeFields()V", (vm, self, a) -> {
      Out out = out(self);
      if (out.put == null) throw new NotActiveException("no current PutField object");
      out.put.write(out);
      return null;
    });
    t.on(IN, "defaultReadObject()V", (vm, self, a) -> { in(self).defaults(); return null; });
    t.on(IN, "readFields()Ljava/io/ObjectInputStream$GetField;", (vm, self, a) -> { In in = in(self); in.level(); return new GetForm(vm, in.fields()); });
    t.on(IN, "registerValidation(Ljava/io/ObjectInputValidation;I)V", (vm, self, a) -> {
      In in = in(self);
      in.level();
      if (a[0] == null) throw new InvalidObjectException("null callback");
      in.validations.computeIfAbsent((int) a[1], k -> new ArrayList<>()).add(() -> call(vm, a[0], "validateObject", "()V"));
      return null;
    });
    t.on(IN, "resolveClass(" + DESCRIPTION + ")" + CLASS, (vm, self, a) -> a[0] instanceof Obj o && o.data instanceof Description d
        ? vm.classObject(d.type.descriptor()) : vm.classObject(In.host(null, ((ObjectStreamClass) vm.bridge.toHost(a[0], ObjectStreamClass.class)).getName()).descriptorString()));
    for (String name : new String[]{"lookup", "lookupAny"}) {
      Core.Op plain = Core.library(ObjectStreamClass.class, DESCRIPTION, name, "(" + CLASS + ")" + DESCRIPTION);
      t.on(DESCRIPTION, name + "(" + CLASS + ")" + DESCRIPTION, (vm, self, a) -> {
        Vm.Type type = (Vm.Type) Objects.requireNonNull(a[0]);
        if (HostApi.type(type.descriptor()) != null) return plain.call(vm, self, a);
        return name.equals("lookup") && !vm.assignable(type.descriptor(), SERIALIZABLE) ? null : description(vm, type);
      });
    }
  }
  private static Out out(Object self) { return (Out) (self instanceof Obj o ? Bridge.data(o) : self); }
  private static In in(Object self) { return (In) (self instanceof Obj o ? Bridge.data(o) : self); }

  private GuestSerial() {}
}
