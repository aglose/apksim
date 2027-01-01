package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import dev.apksim.dex.DexFile;
import java.lang.reflect.Modifier;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/** Guest metadata is decoded directly from DEX, without exposing host Class or ClassLoader objects. */
final class GuestReflection {
  private final Vm vm;
  private static final String SYSTEM = "Ldalvik/annotation/";
  private static final String ANNOTATION = "Ljava/lang/annotation/Annotation;";

  private final Map<String, Obj> packages = new java.util.concurrent.ConcurrentHashMap<>();

  private record GuestPackage(String name) implements Dynamic.Target {
    public boolean matches(String key) { return !key.startsWith("getClass(") && !Monitors.handles(key); }
    public Object call(Vm vm, String key, Object[] words) {
      return switch (key) {
        case "getName()Ljava/lang/String;" -> name;
        case "toString()Ljava/lang/String;" -> "package " + name;
        case "hashCode()I" -> name.hashCode();
        case "equals(Ljava/lang/Object;)Z" -> Vm.ref(words[1]) instanceof Obj o && o.data instanceof GuestPackage p && p.name.equals(name) ? 1 : 0;
        case "isSealed()Z", "isSealed(Ljava/net/URL;)Z", "isAnnotationPresent(Ljava/lang/Class;)Z" -> 0;
        // An APK has no manifest entries for packages, so Android knows no more than the name.
        case "getImplementationTitle()Ljava/lang/String;", "getImplementationVendor()Ljava/lang/String;", "getImplementationVersion()Ljava/lang/String;",
            "getSpecificationTitle()Ljava/lang/String;", "getSpecificationVendor()Ljava/lang/String;", "getSpecificationVersion()Ljava/lang/String;",
            "getAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;", "getDeclaredAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;" -> null;
        case "getAnnotations()[Ljava/lang/annotation/Annotation;", "getDeclaredAnnotations()[Ljava/lang/annotation/Annotation;" -> {
          Object[] none = new Object[0];
          vm.registerArray(none, "[Ljava/lang/annotation/Annotation;");
          yield none;
        }
        default -> throw new UnsupportedOperationException("Ljava/lang/Package;." + key);
      };
    }
  }

  GuestReflection(Vm vm) { this.vm = vm; }

  record Annotation(String type, Map<String, Object> values) implements Dynamic.Target {
    public boolean matches(String key) {
      return key.contains("()") && !key.startsWith("getClass(") && !Monitors.handles(key) || key.equals("equals(Ljava/lang/Object;)Z");
    }

    public Object call(Vm vm, String key, Object[] words) {
      if (key.equals("annotationType()Ljava/lang/Class;")) return vm.classObject(type);
      if (key.startsWith("equals("))
        return Vm.ref(words[1]) instanceof Obj o && o.data instanceof Annotation other && type.equals(other.type) && all(vm).equals(other.all(vm)) ? 1 : 0;
      if (key.equals("hashCode()I")) return all(vm).hashCode();
      if (key.equals("toString()Ljava/lang/String;")) return "@" + type + values;
      int end = key.indexOf('(');
      String name = key.substring(0, end);
      Object value = values.get(name);
      if (value == null) {
        Annotation defaults = vm.reflection.system(type, "AnnotationDefault");
        if (defaults != null && defaults.values.get("value") instanceof Annotation nested)
          value = nested.values.get(name);
      }
      if (value == null) throw new Vm.Thrown(new IllegalStateException(type + " missing annotation value " + name));
      return materialize(vm, value, key.substring(end + 2));
    }
    private Map<String, Object> all(Vm vm) {
      Annotation defaults = vm.reflection.system(type, "AnnotationDefault");
      Map<String, Object> all = new HashMap<>();
      if (defaults != null && defaults.values.get("value") instanceof Annotation nested) all.putAll(nested.values);
      all.putAll(values);
      return all;
    }
    static Obj peer(Vm vm, Annotation value) {
      Obj obj = vm.valueObject(value.type);
      obj.data = value;
      return obj;
    }
  }

  private static Object materialize(Vm vm, Object value, String type) {
    if (value instanceof List<?> list) {
      Object array = Interpreter.newArray(vm, type, list.size());
      for (int i = 0; i < list.size(); i++)
        Interpreter.arrayPut(vm, array, i, materialize(vm, list.get(i), type.substring(1)));
      return array;
    }
    if (value instanceof Annotation annotation) return Annotation.peer(vm, annotation);
    if (value instanceof DexFile.FieldRef field) return vm.get(field, null);
    return value;
  }

  private Annotation decode(DexFile f, DexFile.Cursor c, String type) {
    Map<String, Object> values = new LinkedHashMap<>();
    for (int n = c.uleb(); n > 0; n--) values.put(f.string(c.uleb()), value(f, c));
    return new Annotation(type, values);
  }

  private Object value(DexFile f, DexFile.Cursor c) {
    int header = c.u1(), tag = header & 31;
    if (tag == 28) {
      List<Object> elements = new ArrayList<>();
      for (int n = c.uleb(); n > 0; n--) elements.add(value(f, c));
      return elements;
    }
    if (tag == 29) return decode(f, c, f.type(c.uleb()));
    if (tag == 30) return null;
    if (tag == 31) return header >>> 5;
    int width = 1 + (header >>> 5), shift = 64 - width * 8;
    long bits = 0;
    for (int i = 0; i < width; i++) bits |= (long) c.u1() << (i * 8);
    return switch (tag) {
      case 0, 2, 4 -> (int) (bits << shift >> shift);
      case 3 -> (int) bits;
      case 6 -> bits << shift >> shift;
      case 16 -> (int) (bits << (shift - 32));
      case 17 -> bits << shift;
      case 23 -> f.string((int) bits).intern();
      case 24 -> vm.classObject(f.type((int) bits));
      case 25, 27 -> f.field((int) bits);
      case 26 -> f.method((int) bits);
      default -> throw new UnsupportedOperationException("annotation value " + tag);
    };
  }

  private Map<String, Annotation> annotations(String type, int visibility, String filter) {
    DexFile f = vm.declaringDex(type);
    if (f == null) return Map.of();
    int index = f.classDefIndex(type.substring(1, type.length() - 1));
    int dir = f.i32(f.classDefOffset(index) + 20);
    if (dir == 0) return Map.of();
    return annotations(f, f.i32(dir), visibility, filter);
  }

  Map<String, Annotation> annotations(DexFile f, int set, int visibility, String filter) {
    if (set == 0) return Map.of();
    Map<String, Annotation> out = new LinkedHashMap<>();
    for (int i = 0; i < f.i32(set); i++) {
      DexFile.Cursor c = f.new Cursor(f.i32(set + 4 + i * 4));
      if (c.u1() != visibility) continue;
      String name = f.type(c.uleb());
      if (filter == null || name.equals(filter)) out.put(name, decode(f, c, name));
    }
    return out;
  }

  boolean hasMethodAnnotation(String owner, String name, String descriptor, String annotationType) {
    DexFile f = vm.declaringDex(owner);
    if (f == null) return false;
    int def = f.classDefIndex(owner.substring(1, owner.length() - 1));
    if (def < 0) return false;
    int dir = f.i32(f.classDefOffset(def) + 20);
    if (dir == 0) return false;
    int nFields = f.i32(dir + 4), count = f.i32(dir + 8);
    int entries = dir + 16 + 8 * nFields;
    for (int i = 0; i < count; i++) {
      int entry = entries + i * 8;
      DexFile.MethodRef ref = f.method(f.i32(entry));
      if (!ref.name().equals(name) || !ref.descriptor().equals(descriptor)) continue;
      int set = f.i32(entry + 4);
      if (set == 0) return false;
      for (int k = 0; k < f.i32(set); k++) {
        DexFile.Cursor c = f.new Cursor(f.i32(set + 4 + k * 4));
        c.u1(); // any visibility (BUILD, RUNTIME, or SYSTEM)
        if (f.type(c.uleb()).equals(annotationType)) return true;
      }
      return false;
    }
    return false;
  }

  Obj memberAnnotation(String owner, boolean field, String name, String descriptor, Type annotation) {
    Annotation value = memberAnnotations(owner, field, name, descriptor, annotation.descriptor()).get(annotation.descriptor());
    return value == null ? null : Annotation.peer(vm, value);
  }

  Object memberAnnotations(String owner, boolean field, String name, String descriptor) {
    Object[] result = memberAnnotations(owner, field, name, descriptor, null).values().stream().map(a -> Annotation.peer(vm, a)).toArray();
    vm.registerArray(result, "[" + ANNOTATION);
    return result;
  }

  private Map<String, Annotation> memberAnnotations(String owner, boolean field, String name, String descriptor, String type) {
    DexFile f = vm.declaringDex(owner);
    if (f == null) return Map.of();
    int def = f.classDefIndex(owner.substring(1, owner.length() - 1));
    int dir = f.i32(f.classDefOffset(def) + 20);
    if (dir == 0) return Map.of();
    int nFields = f.i32(dir + 4), count = field ? nFields : f.i32(dir + 8);
    int entries = dir + 16 + (field ? 0 : 8 * nFields);
    for (int i = 0; i < count; i++) {
      int entry = entries + i * 8;
      int id = f.i32(entry);
      if (field) {
        DexFile.FieldRef ref = f.field(id);
        if (!ref.name().equals(name) || !ref.type().equals(descriptor)) continue;
      } else {
        DexFile.MethodRef ref = f.method(id);
        if (!ref.name().equals(name) || !ref.descriptor().equals(descriptor)) continue;
      }
      return annotations(f, f.i32(entry + 4), 1, type);
    }
    return Map.of();
  }

  /** System annotations of a member: Signature, Throws and MethodParameters, and its parameters' annotations. */
  private Map<String, Annotation> memberSystem(String owner, boolean field, String name, String descriptor, String annotation) {
    int set = memberEntry(owner, field ? 0 : 1, name, descriptor);
    return set == 0 ? Map.of() : annotations(vm.declaringDex(owner), set, 2, SYSTEM + annotation + ";");
  }

  /** The value word of a member's entry in the annotations directory: 0 fields, 1 methods, 2 parameters. */
  private int memberEntry(String owner, int kind, String name, String descriptor) {
    DexFile f = vm.declaringDex(owner);
    if (f == null) return 0;
    int dir = f.i32(f.classDefOffset(f.classDefIndex(owner.substring(1, owner.length() - 1))) + 20);
    if (dir == 0) return 0;
    int entry = dir + 16;
    for (int i = 0; i < kind; i++) entry += 8 * f.i32(dir + 4 + 4 * i);
    for (int end = entry + 8 * f.i32(dir + 4 + 4 * kind); entry < end; entry += 8) {
      int id = f.i32(entry);
      boolean match = kind == 0 ? f.field(id).name().equals(name) && f.field(id).type().equals(descriptor)
          : f.method(id).name().equals(name) && f.method(id).descriptor().equals(descriptor);
      if (match) return f.i32(entry + 4);
    }
    return 0;
  }

  // D8 splits a long signature into an array of strings.
  private static String join(Annotation signature) {
    if (signature == null || !(signature.values.get("value") instanceof List<?> parts)) return null;
    StringBuilder text = new StringBuilder();
    parts.forEach(text::append);
    return text.toString();
  }

  String signature(String type) { return type.startsWith("L") ? join(system(type, "Signature")) : null; }

  String memberSignature(GuestMember m) {
    return join(memberSystem(m.owner(), m.isField(), m.name(), m.descriptorText(), "Signature").get(SYSTEM + "Signature;"));
  }

  Object[] exceptions(String owner, String name, String descriptor) {
    Annotation thrown = memberSystem(owner, false, name, descriptor, "Throws").get(SYSTEM + "Throws;");
    return thrown == null ? new Object[0] : ((List<?>) thrown.values.get("value")).toArray();
  }

  /** The class or the class of the method around a nested type, or null. */
  String enclosing(String type) {
    if (vm.declaringDex(type) == null) {
      Class<?> host = HostApi.type(type), outer = host == null ? null : host.getEnclosingClass();
      return outer == null ? null : outer.descriptorString();
    }
    if (systemValue(type, "EnclosingMethod") instanceof DexFile.MethodRef m) return m.owner();
    return systemValue(type, "EnclosingClass") instanceof Type t ? t.descriptor() : null;
  }

  int modifiers(String d) {
    DexFile f = vm.declaringDex(d);
    if (f != null) return f.classAccess(f.classDefIndex(d.substring(1, d.length() - 1)));
    if (vm.proxies.containsKey(d)) return Modifier.PUBLIC | Modifier.FINAL;
    return Hierarchy.known(d) ? Hierarchy.type(d).modifiers() : Core.modifiers(d);
  }

  Object parameterAnnotations(GuestMember m) {
    int count = m.params().length;
    Object[] all = new Object[count];
    int list = memberEntry(m.owner(), 2, m.name(), m.descriptorText());
    DexFile f = vm.declaringDex(m.owner());
    int size = list == 0 ? 0 : f.i32(list);
    for (int i = 0; i < count; i++) {
      // The list omits leading synthetic parameters.
      int at = i - (count - size);
      Object[] own = at < 0 || size == 0 ? new Object[0]
          : annotations(f, f.i32(list + 4 + 4 * at), 1, null).values().stream().map(a -> Annotation.peer(vm, a)).toArray();
      vm.registerArray(own, "[" + ANNOTATION);
      all[i] = own;
    }
    vm.registerArray(all, "[[" + ANNOTATION);
    return all;
  }

  /** The names and flags that javac -parameters records. Empty without them. */
  List<GuestParameters.Named> parameterNames(GuestMember m) {
    Annotation recorded = memberSystem(m.owner(), false, m.name(), m.descriptorText(), "MethodParameters").get(SYSTEM + "MethodParameters;");
    if (recorded == null || !(recorded.values.get("names") instanceof List<?> names) || !(recorded.values.get("accessFlags") instanceof List<?> flags)) return List.of();
    List<GuestParameters.Named> out = new ArrayList<>();
    for (int i = 0; i < names.size(); i++) out.add(new GuestParameters.Named((String) names.get(i), (int) flags.get(i)));
    return out;
  }

  /** Method.getDefaultValue() of an annotation element. */
  Object defaultValue(GuestMember m) {
    Annotation defaults = system(m.owner(), "AnnotationDefault");
    Object value = defaults != null && defaults.values.get("value") instanceof Annotation nested ? nested.values.get(m.name()) : null;
    return value == null ? null : GuestMember.box(materialize(vm, value, m.returnType()), m.returnType());
  }

  private Annotation system(String type, String name) {
    String filter = SYSTEM + name + ";";
    return annotations(type, 2, filter).get(filter);
  }

  private Object systemValue(String type, String name) {
    Annotation item = system(type, name);
    return item == null ? null : item.values.get("value");
  }

  private Map<String, Annotation> runtime(String type, boolean inherited) {
    var all = new LinkedHashMap<>(annotations(type, 1, null));
    if (inherited) {
      for (String parent = vm.superType(type); parent != null; parent = vm.superType(parent)) {
        for (Annotation candidate : annotations(parent, 1, null).values())
          if (!annotations(candidate.type, 1, "Ljava/lang/annotation/Inherited;").isEmpty())
            all.putIfAbsent(candidate.type, candidate);
      }
    }
    return all;
  }

  private final Map<String, Map<String, Optional<String>>> displayNames = new ConcurrentHashMap<>();

  private String displayName(String d, String key, String binaryName) {
    if (d.startsWith("[")) {
      Object element = vm.call(vm.classObject(d.substring(1)), key.substring(0, key.indexOf('(')), "()Ljava/lang/String;");
      return element == null ? null : element + "[]";
    }
    if (key.startsWith("getTypeName")) return binaryName;
    Class<?> library = HostApi.type(d);
    if (library != null) return key.startsWith("getSimpleName") ? library.getSimpleName() : library.getCanonicalName();
    Annotation inner = system(d, "InnerClass");
    if (key.startsWith("getSimpleName")) {
      if (inner != null) return Objects.toString(inner.values.get("name"), "");
      int offset = binaryName.lastIndexOf('.');
      if (d.startsWith("Ljava/") || Hierarchy.type(d) != null) offset = Math.max(offset, binaryName.lastIndexOf('$'));
      return binaryName.substring(offset + 1);
    }
    if (inner == null) return Hierarchy.type(d) == null ? binaryName : binaryName.replace('$', '.');
    if (inner.values.get("name") == null || system(d, "EnclosingMethod") != null) return null;
    Object parent = systemValue(d, "EnclosingClass");
    if (parent == null) return binaryName;
    String canonical = (String) vm.call(parent, "getCanonicalName", "()Ljava/lang/String;");
    return canonical == null ? null : canonical + "." + inner.values.get("name");
  }

  Object classMethod(Type type, String key, Object[] args) {
    String d = type.descriptor();
    DexFile f = vm.declaringDex(d);
    int index = f == null ? -1 : f.classDefIndex(d.substring(1, d.length() - 1));
    int flags = modifiers(d);
    String name = d.length() == 1 ? type.getTypeName() : vm.binaryName(d);
    switch (key) {
      case "getPackage()Ljava/lang/Package;":
        if (!d.startsWith("L")) return null;
        return packages.computeIfAbsent(name.substring(0, Math.max(0, name.lastIndexOf('.'))), pkg -> {
          Obj value = new Obj("Ljava/lang/Package;");
          value.data = new GuestPackage(pkg);
          return value;
        });
      case "getPackageName()Ljava/lang/String;":
        if (d.length() == 1) return "java.lang";
        if (d.startsWith("[")) return vm.call(vm.classObject(d.substring(1)), "getPackageName", "()Ljava/lang/String;");
        return name.substring(0, Math.max(0, name.lastIndexOf('.')));
      case "getClassLoader()Ljava/lang/ClassLoader;":
        if (d.startsWith("[")) return vm.call(vm.classObject(d.substring(1)), "getClassLoader", "()Ljava/lang/ClassLoader;");
        if (d.length() == 1) return null;
        return f != null && !Kit.has(d) || vm.proxies.containsKey(d) ? vm.loaders.defining(d) : vm.loaders.boot(); // which the JVM gives as null
      case "getInterfaces()[Ljava/lang/Class;":
        Object[] types = Arrays.stream(d.length() == 1 ? new String[0] : vm.interfacesOf(d)).map(vm::classObject).toArray();
        vm.registerArray(types, "[Ljava/lang/Class;");
        return types;
      case "getDeclaredClasses()[Ljava/lang/Class;":
        Object classes = systemValue(d, "MemberClasses");
        return materialize(vm, classes == null ? List.of() : classes, "[Ljava/lang/Class;");
      case "cast(Ljava/lang/Object;)Ljava/lang/Object;":
        if (args[0] == null || vm.isInstance(args[0], d)) return args[0];
        throw new Vm.Thrown(new ClassCastException(vm.type(args[0]) + " cannot be cast to " + d));
      case "asSubclass(Ljava/lang/Class;)Ljava/lang/Class;":
        if (vm.assignable(d, ((Type) args[0]).descriptor())) return type;
        throw new Vm.Thrown(new ClassCastException(d));
      case "isInterface()Z": return Modifier.isInterface(flags) ? 1 : 0;
      case "isSynthetic()Z": return (flags & 0x1000) != 0 ? 1 : 0;
      case "isAnnotation()Z": return (flags & 0x2000) != 0 ? 1 : 0;
      case "getModifiers()I":
        // class_def omits nested-class visibility and static membership.
        // D8 records the Java modifiers on the InnerClass annotation.
        Annotation nested = system(d, "InnerClass");
        return nested == null ? flags : nested.values.getOrDefault("accessFlags", flags);
      case "toString()Ljava/lang/String;": return d.length() == 1 ? name : (Modifier.isInterface(flags) ? "interface " : "class ") + name;
      case "equals(Ljava/lang/Object;)Z": return type == args[0] ? 1 : 0;
      case "hashCode()I": return System.identityHashCode(type);
      case "getDeclaredAnnotations()[Ljava/lang/annotation/Annotation;":
      case "getAnnotations()[Ljava/lang/annotation/Annotation;":
        Object[] result = runtime(d, key.startsWith("getAnnotations")).values().stream().map(a -> Annotation.peer(vm, a)).toArray();
        vm.registerArray(result, "[" + ANNOTATION);
        return result;
      case "isAnnotationPresent(Ljava/lang/Class;)Z":
      case "getAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;":
      case "getDeclaredAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;":
        Annotation annotation = runtime(d, !key.startsWith("getDeclared")).get(((Type) args[0]).descriptor());
        if (key.startsWith("isAnnotation")) return annotation == null ? 0 : 1;
        return annotation == null ? null : Annotation.peer(vm, annotation);
      case "getAnnotationsByType(Ljava/lang/Class;)[Ljava/lang/annotation/Annotation;":
      case "getDeclaredAnnotationsByType(Ljava/lang/Class;)[Ljava/lang/annotation/Annotation;":
        return GuestParameters.byType(vm, type, args[0], key.startsWith("getAnnotations"));
      case "getEnclosingMethod()Ljava/lang/reflect/Method;":
      case "getEnclosingConstructor()Ljava/lang/reflect/Constructor;":
        if (!(systemValue(d, "EnclosingMethod") instanceof DexFile.MethodRef method)
            || key.startsWith("getEnclosingConstructor") != method.name().equals("<init>")) return null;
        DexFile enclosing = vm.declaringDex(method.owner());
        if (enclosing == null) return null;
        int parent = enclosing.classDefIndex(method.ownerInternal());
        return new GuestMember(method, null, enclosing.methodAccess(parent, method.name(), method.descriptor())).peer(vm);
      case "getDeclaringClass()Ljava/lang/Class;": return systemValue(d, "EnclosingClass");
      case "getEnclosingClass()Ljava/lang/Class;":
        String around = enclosing(d);
        return around == null ? null : vm.classObject(around);
      case "isLocalClass()Z":
        return system(d, "EnclosingMethod") != null && (int) classMethod(type, "isAnonymousClass()Z", null) == 0 ? 1 : 0;
      case "isMemberClass()Z": return systemValue(d, "EnclosingClass") != null ? 1 : 0;
      case "isAnonymousClass()Z":
        Annotation inner = system(d, "InnerClass");
        return inner != null && inner.values.get("name") == null ? 1 : 0;
      case "getSimpleName()Ljava/lang/String;", "getCanonicalName()Ljava/lang/String;", "getTypeName()Ljava/lang/String;":
        // Apps put the simple names of their classes into every other message.
        Map<String, Optional<String>> names = displayNames.computeIfAbsent(d, k -> new ConcurrentHashMap<>(4));
        Optional<String> known = names.get(key);
        if (known == null) names.put(key, known = Optional.ofNullable(displayName(d, key, name)));
        return known.orElse(null);
      default:
        if (key.matches("get(Declared)?(Field|Method|Constructor)s?\\(.*")) return GuestMember.lookup(vm, d, key, args);
        throw new UnsupportedOperationException("Ljava/lang/Class;." + key);
    }
  }
}
