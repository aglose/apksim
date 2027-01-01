package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.dex.DexFile.MethodRef;
import java.lang.reflect.Modifier;
import java.util.*;

/** Reflection is limited to the guest member table. Calls stay in Vm dispatch. */
final class GuestMember implements Dynamic.Target {
  private record Signature(String owner, String name, String[] params, String ret) {
    String descriptor() { return DexFile.descriptor(params, ret); }
    @Override public String toString() { return owner + "." + name + descriptor(); }
  }

  private final Signature method;
  private final FieldRef field;
  // Each Field has its own copy of accessFlags. Its declaration still
  // decides visibility, where to find the value and whether a static is immutable.
  private final int flags;
  volatile int accessFlags;
  private volatile boolean accessible;

  GuestMember(MethodRef method, FieldRef field, int flags) {
    this.method = method == null ? null : new Signature(method.owner(), method.name(), method.params(), method.ret());
    this.field = field;
    this.flags = accessFlags = flags;
  }

  GuestMember(int flags, String owner, String name, String ret, String... params) {
    this.flags = accessFlags = flags;
    method = new Signature(owner, name, params, ret);
    field = null;
  }

  private static final String CLASS = "Ljava/lang/Class;", LOADER = "Ljava/lang/ClassLoader;", STRING = "Ljava/lang/String;";
  // Reflectable boot signatures are explicit. Never turn the DEX query into a host method lookup.
  private static final List<GuestMember> BOOT = List.of(
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, Loopers.HANDLER, "createAsync", Loopers.HANDLER, Loopers.LOOPER),
      // UiAutomator selects the target display through the event's hidden accessors.
      new GuestMember(Modifier.PUBLIC, Motion.TYPE, "setDisplayId", "V", "I"),
      new GuestMember(Modifier.PUBLIC, Motion.TYPE, "getDisplayId", "I"),
      new GuestMember(Modifier.PUBLIC | Modifier.FINAL, Keys.TYPE, "setDisplayId", "V", "I"),
      new GuestMember(Modifier.PUBLIC | Modifier.FINAL, Keys.TYPE, "getDisplayId", "I"),
      // API 31's hidden overload lets a test driver skip the animation wait.
      new GuestMember(Modifier.PUBLIC, "Landroid/app/UiAutomation;", "injectInputEvent", "Z", "Landroid/view/InputEvent;", "Z", "Z"),
      // How apps load the resources of another APK.
      new GuestMember(Modifier.PUBLIC, Resources.ASSETS, "<init>", "V"),
      new GuestMember(Modifier.PUBLIC, Resources.ASSETS, "addAssetPath", "I", STRING),
      new GuestMember(Modifier.PUBLIC, Resources.ASSETS, "getApkAssets", "[" + Resources.APK),
      new GuestMember(Modifier.PUBLIC, Resources.APK, "getAssetPath", STRING),
      new GuestMember(Modifier.PUBLIC, Configs.CONFIG, "getGrammaticalGender", "I"),
      new GuestMember(Modifier.PUBLIC, Configs.CONFIG, "setGrammaticalGender", "V", "I"),
      // Not public API, but every device answers it and native library loaders ask.
      new GuestMember(Modifier.PUBLIC, "Ldalvik/system/BaseDexClassLoader;", "getLdLibraryPath", STRING),
      new GuestMember(Modifier.PUBLIC, "Landroid/content/pm/ApplicationInfo;", "isOnBackInvokedCallbackEnabled", "Z"),
      new GuestMember(Modifier.PUBLIC, "Landroid/content/pm/ActivityInfo;", "isOnBackInvokedCallbackEnabled", "Z"),
      // Hidden or system API of BluetoothDevice that apps call by reflection.
      new GuestMember(Modifier.PUBLIC, Bluetooth.DEVICE, "createRfcommSocket", ClassicPeers.SOCKET, "I"),
      new GuestMember(Modifier.PUBLIC, Bluetooth.DEVICE, "createInsecureRfcommSocket", ClassicPeers.SOCKET, "I"),
      new GuestMember(Modifier.PUBLIC, Bluetooth.DEVICE, "getBatteryLevel", "I"),
      new GuestMember(Modifier.PUBLIC, Bluetooth.DEVICE, "isConnected", "Z"),
      new GuestMember(Modifier.PUBLIC, Bluetooth.DEVICE, "removeBond", "Z"),
      // System API that reflection finds, and that throws without its permission.
      new GuestMember(Modifier.PUBLIC, "Landroid/content/pm/PackageManager;", "getDeclaredSharedLibraries", "Ljava/util/List;", STRING, "I"),
      new GuestMember(Modifier.PUBLIC, "Landroid/content/pm/PackageManager;", "getDeclaredSharedLibraries", "Ljava/util/List;", STRING,
          "Landroid/content/pm/PackageManager$PackageInfoFlags;"),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, CLASS, "forName", CLASS, STRING),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, CLASS, "forName", CLASS, STRING, "Z", LOADER),
      new GuestMember(Modifier.PUBLIC, LOADER, "loadClass", CLASS, STRING),
      new GuestMember(Modifier.PROTECTED, LOADER, "loadClass", CLASS, STRING, "Z"),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, Compat.CHANGES, "isChangeEnabled", "Z", "J"),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, Compat.CHANGES, "isChangeEnabled", "Z", "J", STRING, "Landroid/os/UserHandle;"),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, Compat.CHANGES, "isChangeEnabled", "Z", "J", "I"),
      new GuestMember(Modifier.PUBLIC | Modifier.STATIC, Compat.COMPAT, "isChangeEnabled", "Z", "J"));

  // Calls on these answer for the guest. Other library members are listed from the JDK's public API.
  /** A method or constructor with code, as a class's own list has it. */
  boolean concrete() { return method != null && !Modifier.isAbstract(flags); }
  String signature() { return method.descriptor(); }

  static List<GuestMember> library(String owner, String target, boolean declared) {
    List<GuestMember> found = new ArrayList<>();
    if (declared && target.equals(FIELD) && owner.equals(FIELD))
      found.add(new GuestMember(null, DexFile.fieldRef(owner, "I", "accessFlags"), Modifier.PRIVATE));
    if (declared && target.equals(FIELD) && SpanTypes.handles(owner))
      SpanTypes.declaredFields(owner, found);
    if (declared && target.equals(FIELD) && owner.equals(GuestDexFile.TYPE))
      found.add(new GuestMember(null, DexFile.fieldRef(owner, "Ljava/lang/Object;", "mInternalCookie"), Modifier.PRIVATE));
    if (declared && target.equals(FIELD) && owner.equals(GuestLoaders.BASE))
      found.add(new GuestMember(null, DexFile.fieldRef(owner, GuestPathList.TYPE, "pathList"), Modifier.PRIVATE | Modifier.FINAL));
    if (declared && target.equals(FIELD) && owner.equals(Descriptors.JAVA))
      found.add(new GuestMember(null, DexFile.fieldRef(owner, "I", "descriptor"), Modifier.PRIVATE));
    if (declared && target.equals(FIELD) && owner.equals(GuestPathList.TYPE)) {
      found.add(new GuestMember(null, DexFile.fieldRef(owner, "[" + GuestPathList.ELEMENT, "dexElements"), Modifier.PRIVATE));
      found.add(new GuestMember(null, DexFile.fieldRef(owner, "Ljava/util/List;", "nativeLibraryDirectories"), Modifier.PRIVATE));
    }
    Class<?> c = HostApi.boot(owner) ? HostApi.type(owner) : null;
    if (c == null && !HostApi.boot(owner)) for (Members.Member m : Members.of(owner)) {
      boolean call = m.type().startsWith("(");
      if (call == target.equals(FIELD) || call && m.name().equals("<init>") != target.equals(CONSTRUCTOR) || !declared && !Modifier.isPublic(m.flags())) continue;
      if (call) {
        MethodKey type = new MethodKey(m.name(), m.type());
        found.add(new GuestMember(m.flags(), owner, m.name(), type.ret, type.params));
      } else {
        GuestMember member = new GuestMember(null, DexFile.fieldRef(owner, m.type(), m.name()), m.flags());
        if (m.constant() != null) member.constant = Members.value(m);
        found.add(member);
      }
    }
    if (c == null || c.isPrimitive() || c.isArray()) return found;
    if (target.equals(FIELD)) {
      for (var f : declared ? c.getDeclaredFields() : c.getFields())
        if (visible(f.getModifiers()) && HostApi.type(f.getType().descriptorString()) != null)
          found.add(new GuestMember(null, DexFile.fieldRef(f.getDeclaringClass().descriptorString(), f.getType().descriptorString(), f.getName()), f.getModifiers()));
      return found;
    }
    java.lang.reflect.Executable[] all = target.equals(METHOD) ? declared ? c.getDeclaredMethods() : c.getMethods()
        : declared ? c.getDeclaredConstructors() : c.getConstructors();
    for (var m : all) {
      Class<?> ret = m instanceof java.lang.reflect.Method method ? method.getReturnType() : void.class;
      String[] params = Arrays.stream(m.getParameterTypes()).map(Class::descriptorString).toArray(String[]::new);
      if (!visible(m.getModifiers()) || HostApi.type(ret.descriptorString()) == null
          || Arrays.stream(params).anyMatch(p -> HostApi.type(p) == null)) continue;
      String at = HostApi.type(m.getDeclaringClass().descriptorString()) == null ? owner : m.getDeclaringClass().descriptorString();
      GuestMember member = new GuestMember(m.getModifiers(), at, target.equals(METHOD) ? m.getName() : "<init>", ret.descriptorString(), params);
      member.library = m;
      found.add(member);
    }
    if (target.equals(METHOD)) for (Newer.Method m : Newer.METHODS) if (m.owner().equals(owner)) {
      MethodKey type = new MethodKey(m.name(), m.descriptor());
      found.add(new GuestMember(Modifier.PUBLIC | (m.isStatic() ? Modifier.STATIC : 0), owner, m.name(), type.ret, type.params));
    }
    return found;
  }

  /** A platform or library class's own member, as JNI looks it up. */
  static GuestMember platform(String owner, String name, String descriptor, boolean isField, boolean isStatic) {
    String target = isField ? FIELD : name.equals("<init>") ? CONSTRUCTOR : METHOD;
    List<GuestMember> all = library(owner, target, true);
    all.addAll(owner.equals(GuestAtomics.TYPE) ? UnsafeMemory.MEMBERS : BOOT);
    for (GuestMember m : all)
      if (m.owner().equals(owner) && m.isField() == isField && m.name().equals(name) && m.descriptorText().equals(descriptor)
          && Modifier.isStatic(m.flags) == isStatic) return m;
    return null;
  }

  // Android hides everything else from reflection too.
  private static boolean visible(int flags) { return (flags & (Modifier.PUBLIC | Modifier.PROTECTED)) != 0; }

  private java.lang.reflect.Executable library;
  private Object constant;
  private Object read(Vm vm, Object receiver) { return constant != null ? constant : vm.get(field, receiver(vm, receiver)); }
  java.lang.reflect.Executable library() { return library; }

  String[] params() { return method == null ? new String[0] : method.params(); }
  String returnType() { return method == null ? field.type() : method.ret(); }
  String descriptorText() { return method == null ? field.type() : method.descriptor(); }
  boolean isField() { return field != null; }

  boolean same(GuestMember m) {
    return owner().equals(m.owner()) && name().equals(m.name()) && isField() == m.isField() && descriptorText().equals(m.descriptorText());
  }

  /** The public or declared method an interface or class has for a DEX signature, or null. */
  static Obj find(Vm vm, String owner, String key) {
    String name = key.substring(0, key.indexOf('('));
    for (String query : new String[]{"getDeclaredMethods", "getMethods"})
      for (Object m : (Object[]) lookup(vm, owner, query + "()[" + METHOD, new Object[0])) {
        GuestMember member = (GuestMember) ((Obj) m).data;
        if (member.name().equals(name) && (name + member.descriptorText()).equals(key)) return (Obj) m;
      }
    return null;
  }

  private static final String METHOD = "Ljava/lang/reflect/Method;";
  private static final String CONSTRUCTOR = "Ljava/lang/reflect/Constructor;";
  private static final String FIELD = "Ljava/lang/reflect/Field;";

  static GuestMember flagsOwner(FieldRef f, Object receiver) {
    return FIELD.equals(f.owner()) && f.name().equals("accessFlags") && f.type().equals("I")
        && receiver instanceof Obj o && o.data instanceof GuestMember m && m.isField() ? m : null;
  }

  FieldUpdater instanceUpdater() {
    if (field == null || Modifier.isStatic(flags))
      throw new Vm.Thrown(new IllegalArgumentException("expected a guest instance field"));
    return new FieldUpdater(field.owner(), field.name(), field.type());
  }

  String owner() { return field == null ? method.owner() : field.owner(); }
  String name() { return field == null ? method.name() : field.name(); }
  private String descriptor() {
    return field != null ? FIELD : method.name().equals("<init>") ? CONSTRUCTOR : METHOD;
  }

  Obj peer(Vm vm) {
    Obj peer = vm.valueObject(descriptor());
    peer.data = this;
    return peer;
  }

  static Object lookup(Vm vm, String owner, String key, Object[] args) {
    boolean single = args.length != 0;
    boolean declared = key.startsWith("getDeclared");
    String target = key.contains("Constructor") ? CONSTRUCTOR : key.contains("Field") ? FIELD : METHOD;
    List<Object> found = new ArrayList<>();
    Set<String> seen = new HashSet<>();
    // Interfaces contribute their public members to getMethod and getField, after the class and its parents.
    Deque<String> pending = new ArrayDeque<>();
    for (String d = owner; d != null; d = vm.superType(d)) {
      pending.add(d);
      if (declared || target.equals(CONSTRUCTOR)) break;
    }
    if (!declared && !target.equals(CONSTRUCTOR)) {
      Set<String> faces = new LinkedHashSet<>();
      for (String d : pending) interfaces(vm, d, faces);
      pending.addAll(faces);
    }
    for (String d : pending) {
      DexFile file = vm.declaringDex(d);
      if (file == null) {
        if (target.equals(FIELD) && declared && d.equals(GuestAtomics.TYPE)
            && (!single || "theUnsafe".equals(args[0]))) {
          Obj field = vm.atomics.singletonField();
          if (single) return field;
          found.add(field);
        }
        List<GuestMember> members = library(d, target, declared);
        if (!target.equals(FIELD)) for (GuestMember boot : d.equals(GuestAtomics.TYPE) ? UnsafeMemory.MEMBERS : BOOT)
          if (boot.owner().equals(d) && boot.descriptor().equals(target) && (declared || Modifier.isPublic(boot.flags))
              && members.stream().noneMatch(m -> m.same(boot))) members.add(new GuestMember(boot.flags, d, boot.name(), boot.method.ret, boot.method.params));
        for (GuestMember m : members) {
          if (single) {
            if (!target.equals(CONSTRUCTOR) && !m.name().equals(args[0])) continue;
            if (!target.equals(FIELD) && !m.matchesParams((Object[]) args[args.length - 1])) continue;
            return m.peer(vm);
          }
          if (seen.add(m.name() + m.descriptorText())) found.add(m.peer(vm));
        }
        continue;
      }
      int def = file.classDefIndex(d.substring(1, d.length() - 1));
      int data = file.i32(file.classDefOffset(def) + 24);
      if (data != 0) {
        DexFile.Cursor cur = file.new Cursor(data);
        int[] counts = {cur.uleb(), cur.uleb(), cur.uleb(), cur.uleb()};
        for (int list = 0; list < 4; list++) {
          int index = 0;
          for (int i = 0; i < counts[list]; i++) {
            index += cur.uleb();
            int flags = cur.uleb();
            if (list >= 2) cur.uleb();
            if (!declared && !Modifier.isPublic(flags) || (list < 2) != target.equals(FIELD)) continue;
            GuestMember m = list < 2 ? new GuestMember(null, file.field(index), flags)
                : new GuestMember(file.method(index), null, flags);
            if (!m.descriptor().equals(target) || m.name().equals("<clinit>")) continue;
            if (single) {
              if (!target.equals(CONSTRUCTOR) && !m.name().equals(args[0])) continue;
              if (!target.equals(FIELD)) {
                Object[] params = (Object[]) args[args.length - 1];
                if (!m.matchesParams(params == null ? new Object[0] : params)) continue;
              }
              return m.peer(vm);
            }
            if (seen.add(m.name() + (m.method == null ? m.field.type() : m.method.descriptor()))) found.add(m.peer(vm));
          }
        }
      }
    }
    if (single) {
      if (target.equals(FIELD)) throw new Vm.Thrown(new NoSuchFieldException(owner + "." + args[0]));
      throw new Vm.Thrown(new NoSuchMethodException(owner + "." + (target.equals(CONSTRUCTOR) ? "<init>" : args[0])));
    }
    Object[] array = found.toArray();
    vm.registerArray(array, "[" + target);
    return array;
  }

  private static void interfaces(Vm vm, String type, Set<String> out) {
    for (String i : vm.interfacesOf(type)) if (out.add(i)) interfaces(vm, i, out);
  }

  private boolean matchesParams(Object[] types) {
    if (types == null) return method.params().length == 0;
    if (types.length != method.params().length) return false;
    for (int i = 0; i < types.length; i++)
      if (!(types[i] instanceof Type t) || !t.descriptor().equals(method.params()[i])) return false;
    return true;
  }

  public boolean matches(String key) {
    return !key.startsWith("getClass(") && !Monitors.handles(key);
  }

  static Object box(Object value, String type) {
    return Vm.reference(type) || value == null ? value : Interpreter.boxed(Core.host(value, type));
  }

  static Object unpack(Vm vm, Object value, String type) {
    if (Vm.reference(type)) {
      Object arg = Interpreter.boxed(value);
      if (arg == null || vm.isInstance(arg, type)) return arg;
    } else {
      Object raw = value instanceof Integer || value instanceof Long ? value : Interpreter.identity(value);
      if (raw instanceof Boolean && type.equals("Z") || raw instanceof Character && type.equals("C"))
        return Core.guest(vm, raw, type);
      if (raw instanceof Character c && "IJFD".contains(type)) raw = (int) c;
      if (raw instanceof Number n) {
        int source = "BSIJFD".indexOf(raw instanceof Byte ? 'B' : raw instanceof Short ? 'S' : raw instanceof Integer ? 'I'
            : raw instanceof Long ? 'J' : raw instanceof Float ? 'F' : 'D');
        if (source <= "BSIJFD".indexOf(type)) {
          if (type.equals("J")) return n.longValue();
          if (type.equals("D")) return Double.doubleToRawLongBits(n.doubleValue());
          if (type.equals("F")) return Float.floatToRawIntBits(n.floatValue());
          return n.intValue();
        }
      }
    }
    throw new Vm.Thrown(new IllegalArgumentException("expected " + type));
  }

  private static String packageOf(String type) {
    return type.substring(0, type.lastIndexOf('/') + 1);
  }

  // ART checks the member's visibility, including when the declaring class is
  // package-private. Recheck each caller even when the same Method is reused.
  private void checkAccess(Vm vm, String caller, Object receiver, boolean write) {
    // From target 37 ART checks the declared static final bits even on an
    // accessible Field whose copy of FINAL has been cleared.
    boolean dexWrite = write && vm.declaringDex(owner()) != null;
    if (dexWrite && Modifier.isStatic(flags) && Modifier.isFinal(flags) && vm.framework.targetSdk() >= 37)
      throw new Vm.Thrown(new IllegalAccessException(owner() + "." + name()));
    if (accessible) return;
    if (!write || !Modifier.isFinal(dexWrite ? accessFlags : flags)) {
      if (Modifier.isPublic(flags) || owner().equals(caller)) return;
      if (caller != null && !Modifier.isPrivate(flags)) {
        if (packageOf(caller).equals(packageOf(owner()))) return;
        if (Modifier.isProtected(flags) && vm.assignable(caller, owner())
            && (Modifier.isStatic(flags) || vm.isInstance(receiver, caller))) return;
      }
    }
    throw new Vm.Thrown(new IllegalAccessException(owner() + "." + name()));
  }

  /** AccessibleObject's static call: every member of the array, in order, as if each had been asked itself. */
  static Core.Op accessible(String key) {
    if (!key.equals("setAccessible([Ljava/lang/reflect/AccessibleObject;Z)V")) return null;
    return (vm, self, a) -> {
      for (Object member : (Object[]) a[0]) vm.call(member, "setAccessible", "(Z)V", a[1]);
      return null;
    };
  }

  public Object call(Vm vm, String key, Object[] words) { return call(vm, key, words, null); }

  Object call(Vm vm, String key, Object[] w, String caller) {
    switch (key) {
      case "setAccessible(Z)V": accessible = (int) w[1] != 0; return null;
      case "isAccessible()Z": return accessible ? 1 : 0;
      case "getName()Ljava/lang/String;": return descriptor().equals(CONSTRUCTOR) ?
          vm.call(vm.classObject(owner()), "getName", "()Ljava/lang/String;") : name();
      case "getDeclaringClass()Ljava/lang/Class;": return vm.classObject(owner());
      case "getModifiers()I": return accessFlags & 0xffff;
      case "isAnnotationPresent(Ljava/lang/Class;)Z":
      case "getDeclaredAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;":
      case "getAnnotation(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;":
        if (Vm.ref(w[1]) == null) throw new Vm.Thrown(new NullPointerException("annotationClass"));
        Obj annotation = vm.reflection.memberAnnotation(owner(), field != null, name(),
            field == null ? method.descriptor() : field.type(), (Type) w[1]);
        if (key.startsWith("isAnnotationPresent")) return annotation == null ? 0 : 1;
        return annotation;
      case "getAnnotations()[Ljava/lang/annotation/Annotation;":
      case "getDeclaredAnnotations()[Ljava/lang/annotation/Annotation;":
        return vm.reflection.memberAnnotations(owner(), field != null, name(), field == null ? method.descriptor() : field.type());
      case "getAnnotationsByType(Ljava/lang/Class;)[Ljava/lang/annotation/Annotation;":
      case "getDeclaredAnnotationsByType(Ljava/lang/Class;)[Ljava/lang/annotation/Annotation;":
        return GuestParameters.byType(vm, w[0], Vm.ref(w[1]), false);
      case "getParameters()[Ljava/lang/reflect/Parameter;": return GuestParameters.of(vm, this, w[0]);
      case "getParameterAnnotations()[[Ljava/lang/annotation/Annotation;": return vm.reflection.parameterAnnotations(this);
      case "getDefaultValue()Ljava/lang/Object;": return vm.reflection.defaultValue(this);
      case "getGenericType()Ljava/lang/reflect/Type;": return vm.generics.field(this);
      case "getGenericReturnType()Ljava/lang/reflect/Type;": return vm.generics.member(this, w[0]).ret();
      case "getGenericParameterTypes()[Ljava/lang/reflect/Type;": return typed(vm, vm.generics.member(this, w[0]).params(), "Type;");
      case "getGenericExceptionTypes()[Ljava/lang/reflect/Type;": return typed(vm, vm.generics.member(this, w[0]).exceptions(), "Type;");
      case "getTypeParameters()[Ljava/lang/reflect/TypeVariable;": return typed(vm, vm.generics.member(this, w[0]).variables(), "TypeVariable;");
      case "getExceptionTypes()[Ljava/lang/Class;":
        Object[] thrown = vm.generics.exceptions(owner(), name(), method.descriptor());
        vm.registerArray(thrown, "[Ljava/lang/Class;");
        return thrown;
      case "isBridge()Z": return (flags & 0x40) != 0 ? 1 : 0;
      case "isDefault()Z": return (flags & (Modifier.ABSTRACT | Modifier.PUBLIC | Modifier.STATIC)) == Modifier.PUBLIC
          && (vm.reflection.modifiers(owner()) & 0x200) != 0 ? 1 : 0;
      case "trySetAccessible()Z": accessible = true; return 1;
      case "canAccess(Ljava/lang/Object;)Z": return accessible || Modifier.isPublic(flags) ? 1 : 0;
      case "toGenericString()Ljava/lang/String;": return text(vm);
      case "getType()Ljava/lang/Class;": return vm.classObject(field.type());
      case "getReturnType()Ljava/lang/Class;": return vm.classObject(method.ret());
      case "getParameterCount()I": return method.params().length;
      case "getParameterTypes()[Ljava/lang/Class;":
        Object[] params = Arrays.stream(method.params()).map(vm::classObject).toArray();
        vm.registerArray(params, "[Ljava/lang/Class;");
        return params;
      case "isVarArgs()Z": return (flags & 0x80) != 0 ? 1 : 0;
      case "isSynthetic()Z": return (accessFlags & 0x1000) != 0 ? 1 : 0;
      case "isEnumConstant()Z": return (accessFlags & 0x4000) != 0 ? 1 : 0;
      case "equals(Ljava/lang/Object;)Z":
        if (!(w[1] instanceof Obj obj && obj.data instanceof GuestMember m)) return 0;
        return same(m) ? 1 : 0;
      case "hashCode()I": return owner().hashCode() ^ name().hashCode();
      case "toString()Ljava/lang/String;": return text(vm);
      case "get(Ljava/lang/Object;)Ljava/lang/Object;":
        checkAccess(vm, caller, w[1], false);
        return box(read(vm, w[1]), field.type());
      case "set(Ljava/lang/Object;Ljava/lang/Object;)V":
        checkAccess(vm, caller, w[1], true);
        vm.put(field, receiver(vm, w[1]), unpack(vm, Vm.ref(w[2]), field.type()));
        return null;
      case "invoke(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;":
      case "newInstance([Ljava/lang/Object;)Ljava/lang/Object;":
        boolean constructor = descriptor().equals(CONSTRUCTOR);
        // As in ART's InvokeMethod, this is no part of the call: its failure is not wrapped.
        DexClass declaring = Modifier.isStatic(flags) ? vm.definition(owner()) : null;
        if (declaring != null) declaring.initialize();
        checkAccess(vm, caller, constructor ? null : w[1], false);
        Object[] inputs = (Object[]) Vm.ref(w[constructor ? 1 : 2]);
        Object[] args = new Object[inputs == null ? 0 : inputs.length];
        if (args.length != method.params().length) throw new Vm.Thrown(new IllegalArgumentException("argument count"));
        for (int i = 0; i < args.length; i++) args[i] = unpack(vm, inputs[i], method.params()[i]);
        Object target = constructor ? vm.allocate(owner()) : receiver(vm, w[1]);
        boolean body = !constructor && vm.bundles != null && vm.bundles.isBody(owner(), name(), method.descriptor());
        if (body) vm.bundles.beforeBody(vm);
        try {
          Object result = target == null || Modifier.isPrivate(flags) || constructor
              ? vm.callback(owner(), target, name(), method.descriptor(), args) : vm.call(target, name(), method.descriptor(), args);
          if (body) vm.bundles.bodyPassed(vm);
          return constructor ? target : box(result, method.ret());
        } catch (Vm.Thrown e) {
          if (body) vm.bundles.bodyFailed(vm, e);
          throw new Vm.Thrown(new java.lang.reflect.InvocationTargetException(vm.bridge.thrown(e)));
        }
      default:
        if (field != null && (key.startsWith("get") || key.startsWith("set"))) {
          // getInt, setBoolean and the like widen as Java does.
          String type = key.startsWith("get") ? key.substring(key.indexOf(')') + 1) : key.substring(key.indexOf(";") + 1, key.indexOf(')'));
          checkAccess(vm, caller, w[1], key.startsWith("set"));
          if (key.startsWith("get")) return unpack(vm, box(read(vm, w[1]), field.type()), type);
          vm.put(field, receiver(vm, w[1]), unpack(vm, box(w[2], type), field.type()));
          return null;
        }
        throw new UnsupportedOperationException(descriptor() + "." + key);
    }
  }

  private static Object typed(Vm vm, Object[] items, String type) {
    vm.registerArray(items, "[Ljava/lang/reflect/" + type);
    return items;
  }

  private String text(Vm vm) {
    StringBuilder s = new StringBuilder();
    int shown = field != null ? accessFlags & Modifier.fieldModifiers() : descriptor().equals(METHOD) ? flags & Modifier.methodModifiers() : flags & Modifier.constructorModifiers();
    if (shown != 0) s.append(Modifier.toString(shown)).append(' ');
    if (!descriptor().equals(CONSTRUCTOR)) s.append(((Type) vm.classObject(returnType())).getTypeName()).append(' ');
    s.append(vm.binaryName(owner()));
    if (!descriptor().equals(CONSTRUCTOR)) s.append('.').append(name());
    if (field != null) return s.toString();
    StringJoiner list = new StringJoiner(",", "(", ")");
    for (String p : params()) list.add(((Type) vm.classObject(p)).getTypeName());
    return s.append(list).toString();
  }

  private Object receiver(Vm vm, Object arg) {
    if (Modifier.isStatic(flags)) return null;
    Object target = Objects.requireNonNull(Vm.ref(arg));
    if (!vm.isInstance(target, owner())) throw new Vm.Thrown(new IllegalArgumentException(owner()));
    return target;
  }
}
