package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Mocks of final classes, objects, static methods and constructors. On a phone MockK attaches a JVMTI agent, which has ART
 * load a class's DEX again with a few instructions ahead of each method: they ask the library's dispatcher whether the
 * object is a mock. The agent's native methods are answered here, and the engine asks that dispatcher itself.
 */
final class GuestMocks {
  /** Which methods a library's transformer changes, and the class that those ask. */
  private enum Library {
    MOCKK("Lio/mockk/proxy/android/AndroidMockKDispatcher;", true, true, true),
    DEXMAKER("Lcom/android/dx/mockito/inline/MockMethodDispatcher;", true, false, false),
    DEXMAKER_STATIC(DEXMAKER.dispatcher, false, true, false);
    final String dispatcher;
    final boolean instances, statics, constructors;
    Library(String dispatcher, boolean instances, boolean statics, boolean constructors) {
      this.dispatcher = dispatcher;
      this.instances = instances;
      this.statics = statics;
      this.constructors = constructors;
    }
  }
  /** The classes with an agent's native methods. */
  private static final Map<String, Library> NATIVES = Map.of(
      "Lio/mockk/proxy/android/JvmtiAgent;", Library.MOCKK, "Lio/mockk/proxy/android/transformation/InliningClassTransformer;", Library.MOCKK,
      "Lcom/android/dx/mockito/inline/JvmtiAgent;", Library.DEXMAKER, "Lcom/android/dx/mockito/inline/ClassTransformer;", Library.DEXMAKER,
      "Lcom/android/dx/mockito/inline/StaticJvmtiAgent;", Library.DEXMAKER_STATIC, "Lcom/android/dx/mockito/inline/StaticClassTransformer;", Library.DEXMAKER_STATIC,
      "Lcom/android/dx/mockito/inline/StaticMockMethodAdvice;", Library.DEXMAKER_STATIC);
  private static final String CLASS = "Ljava/lang/Class;", OBJECT = "Ljava/lang/Object;", STRING = "Ljava/lang/String;", METHOD = "Ljava/lang/reflect/Method;",
      CALLABLE = "Ljava/util/concurrent/Callable;";

  private final Vm vm;
  /** The class whose methods the library is asked about, on the thread that asks. */
  private final ThreadLocal<String> asked = new ThreadLocal<>();
  private final ThreadLocal<Boolean> redefined = new ThreadLocal<>();
  /** The static method a thread is asking about. */
  private final ThreadLocal<String> called = new ThreadLocal<>();

  GuestMocks(Vm vm) { this.vm = vm; }

  /** A library attaches a copy of its agent with a temporary name when that is inside the test APK. */
  static boolean agent(String path) {
    return path != null && path.substring(path.lastIndexOf('/') + 1).matches("(lib)?(mockk|dexmaker|static)jvmtiagent\\d*\\.so");
  }
  static boolean handles(String owner) { return NATIVES.containsKey(owner); }

  Object call(String owner, String key, Object[] a) {
    Library lib = NATIVES.get(owner);
    switch (key.substring(0, key.indexOf('('))) {
      case "nativeRegisterTransformerHook", "nativeUnregisterTransformerHook" -> { return null; }
      case "nativeAppendToBootstrapClassLoaderSearch" -> {
        // A dispatcher of the library's, which the changed classes must find wherever they come from.
        try { vm.appendPath(new GuestDex.Input(vm, a[0], true, true).files); }
        catch (IOException e) { throw new Vm.Thrown(new RuntimeException("Could not add " + a[0] + " to bootstrap class path: " + e.getMessage())); }
        return null;
      }
      case "nativeRetransformClasses" -> {
        for (Object c : (Object[]) a[1]) retransform(lib, (Obj) a[0], (Type) Vm.ref(c));
        return null;
      }
      case "nativeRedefine" -> {
        String type = asked.get();
        Ask ask = new Ask(lib, (String) Interpreter.identity(a[1]));
        if (type != null) advise(type, lib, lib == Library.MOCKK
            ? new Asks((int) a[3] != 0 ? ask : null, (int) a[4] != 0 ? ask : null, (int) a[5] != 0 ? ask : null) : new Asks(ask, ask, ask));
        redefined.set(true);
        return a[2];
      }
      case "nativeGetCalledClassName" -> {
        String text = called.get();
        return text == null ? null : text.substring(0, text.indexOf('#'));
      }
      default -> throw new UnsupportedOperationException(key);
    }
  }

  private void retransform(Library lib, Obj agent, Type type) {
    String name = type.descriptor();
    if (name.startsWith("[") || name.length() == 1) return;
    if ((int) vm.call(agent, "shouldTransform", "(" + CLASS + ")Z", type) == 0) return;
    asked.set(name);
    redefined.remove();
    try {
      vm.call(agent, "runTransformers", "(Ljava/lang/ClassLoader;" + STRING + CLASS + "Ljava/security/ProtectionDomain;[B)[B",
          null, vm.binaryName(name).replace('.', '/'), type, null, new byte[0]);
      if (redefined.get() == null) advise(name, lib, Asks.NONE); // its original code again
    } finally { asked.remove(); }
  }

  /** Whom a changed method asks: the dispatcher that a library made under a name. */
  private record Ask(Library library, String id) {}
  /** Those of a class by the kind of method. Null: its own code only. */
  private record Asks(Ask instances, Ask statics, Ask constructors) {
    static final Asks NONE = new Asks(null, null, null);
    /** What a library changes, and the rest as it was. */
    Asks with(Library lib, Asks now) {
      return new Asks(lib.instances ? now.instances : instances, lib.statics ? now.statics : statics, lib.constructors ? now.constructors : constructors);
    }
  }

  /** What the engine implements itself has no code to put a question in: {@link Vm#dispatch} asks for these classes. */
  /** The classes, and every method that one of them has code for. */
  private record Changed(Map<String, Asks> types, Set<MethodKey> methods) {}
  /** Null until a class of the platform is mocked: a run without any pays nothing. */
  private volatile Changed platform;
  private record Site(String type, MethodKey key) {}
  private final Map<Site, String> declared = new ConcurrentHashMap<>();

  /** Whether a call the platform answers may reach a mock, and so has to go through dispatch. */
  boolean asks(MethodKey k) {
    Changed now = platform;
    return now != null && now.methods.contains(k);
  }

  private void advise(String type, Library lib, Asks asks) {
    DexClass cls = vm.definition(type);
    if (cls != null) { advise(cls, lib, asks); return; }
    // Its equals and hashCode of a mock are by identity anyway, and asking for every object's would slow everything.
    if (type.equals(OBJECT)) return;
    synchronized (this) {
      Map<String, Asks> all = platform == null ? new HashMap<>() : new HashMap<>(platform.types);
      Asks before = all.getOrDefault(type, Asks.NONE), after = before.with(lib, asks);
      if (after.equals(before)) return;
      if (after.equals(Asks.NONE)) all.remove(type);
      else all.put(type, after);
      Set<MethodKey> methods = new HashSet<>();
      for (String each : all.keySet()) for (String kind : List.of(METHOD, "Ljava/lang/reflect/Constructor;"))
        for (GuestMember m : GuestMember.library(each, kind, true)) if (m.concrete()) methods.add(vm.key(m.name(), m.signature()));
      platform = all.isEmpty() ? null : new Changed(all, methods);
    }
    vm.jit.unhost();
  }

  /** The platform class whose own code for a method a call reaches, or "". */
  private String declaring(String type, MethodKey k) {
    Site site = new Site(type, k);
    String known = declared.get(site);
    if (known != null) return known;
    boolean constructor = k.name.equals("<init>");
    String found = "";
    search: for (String d = type; d != null; d = constructor ? null : vm.superType(d)) {
      if (vm.definition(d) != null) continue;
      for (GuestMember m : GuestMember.library(d, constructor ? "Ljava/lang/reflect/Constructor;" : METHOD, true))
        if (m.name().equals(k.name) && m.signature().equals(k.descriptor)) {
          if (m.concrete()) found = d;
          break search;
        }
    }
    declared.put(site, found);
    return found;
  }

  static final Object NOT_MOCKED = new Object();

  /** What a mock answers instead of the platform, as a boxed word. */
  Object ask(String owner, MethodKey k, Object receiver, Object[] words) {
    Changed now = platform;
    if (now == null || k.name.equals("getClass") || k.name.equals("<init>")) return NOT_MOCKED;
    String type = declaring(owner, k);
    Asks asks = now.types.get(type);
    Ask with = asks == null ? null : receiver == null ? asks.statics : asks.instances;
    return with == null ? NOT_MOCKED : answer(new Question(with, text(type, k), k, receiver), words);
  }

  /** After a platform constructor of a class whose new objects are mocked. */
  void made(String owner, MethodKey k, Object receiver, Object[] words) {
    Changed now = platform;
    Asks asks = now == null ? null : now.types.get(owner);
    if (asks != null && asks.constructors != null) constructed(new Question(asks.constructors, text(owner, k), k, receiver), words);
  }

  /** As the agent's canBeTransformed functions: native, abstract and bridge methods stay as they are. */
  private void advise(DexClass cls, Library lib, Asks asks) {
    Map<MethodKey, DexMethod> changed = new HashMap<>();
    for (DexMethod m : cls.methods.all()) {
      if (m.code == 0 || m.key.name.equals("<clinit>")) continue;
      boolean constructor = m.key.name.equals("<init>");
      if (!(constructor ? lib.constructors : m.isStatic() ? lib.statics : lib.instances)) continue;
      Ask ask = constructor ? asks.constructors : (m.access & 0x40) != 0 || m.key.name.equals("getClass") ? null : m.isStatic() ? asks.statics : asks.instances;
      if (Objects.equals(ask, m.advised == null ? null : m.advised.ask)) continue;
      m.advised = ask == null ? null : new Advised(m, ask);
      changed.put(m.key, m);
    }
    if (!changed.isEmpty()) vm.jit.replaced(changed.values());
  }

  /** A method with the library's question ahead of it. */
  final class Advised {
    private final DexMethod m;
    private final Ask ask;
    /** As MethodDescriptor reads it: pkg.Type#name(int,java.lang.String[]). */
    private final String text;

    Advised(DexMethod m, Ask ask) {
      this.m = m;
      this.ask = ask;
      text = GuestMocks.text(m.owner.type, m.key);
    }

    /** p and r have the argument words from index 0. A primitive result goes to p[0]. */
    Object run(long[] p, Object[] r) {
      Question q = new Question(ask, text, m.key, m.isStatic() ? null : r[0]);
      Object[] words = Interpreter.box(m.key, !m.isStatic(), p, r);
      if (m.key.name.equals("<init>")) {
        m.original(vm, p, r);
        constructed(q, words);
        return null;
      }
      Object result = answer(q, words);
      return result == NOT_MOCKED ? m.original(vm, p, r) : Vm.store(result, m.key.returns, p, m);
    }
  }

  private static String text(String owner, MethodKey k) {
    List<String> params = new ArrayList<>();
    for (String p : k.params) params.add(readable(p));
    return readable(owner) + "#" + k.name + "(" + String.join(",", params) + ")";
  }
  private static String readable(String type) {
    int rank = type.lastIndexOf('[') + 1;
    String element = type.substring(rank);
    return (element.length() == 1 ? HostApi.type(element).getName() : element.substring(1, element.length() - 1).replace('/', '.')) + "[]".repeat(rank);
  }

  /** One call of a changed method. Self is null for a static one. */
  private record Question(Ask ask, String text, MethodKey key, Object self) {}

  private Object dispatcher(Question q, Object self) {
    String type = q.ask.library.dispatcher;
    return vm.callStatic(type, "get", "(" + STRING + OBJECT + ")" + type, q.ask.id, self);
  }

  private void constructed(Question q, Object[] words) {
    Object dispatcher = dispatcher(q, null);
    Object made = dispatcher == null ? null
        : vm.call(dispatcher, "handleConstructor", "(" + OBJECT + STRING + "[" + OBJECT + ")" + CALLABLE, q.self, q.text, arguments(q, words));
    if (made != null) vm.call(made, "call", "()" + OBJECT);
  }

  /** The boxed word that a mock answers, or NOT_MOCKED. */
  private Object answer(Question q, Object[] words) {
    if (q.self != null) return asked(q, words);
    String outer = called.get();
    called.set(q.text);
    try { return asked(q, words); } finally { called.set(outer); }
  }

  private Object asked(Question q, Object[] words) {
    Object dispatcher = dispatcher(q, q.self);
    if (dispatcher == null) return NOT_MOCKED;
    MethodKey k = q.key;
    if (q.self != null && (k == vm.equalsKey || k == vm.hashKey)) {
      if ((int) vm.call(dispatcher, "isMock", "(" + OBJECT + ")Z", q.self) == 0) return NOT_MOCKED;
      return k == vm.hashKey ? Header.hash(q.self) : Interpreter.identity(q.self) == Interpreter.identity(words[1]) ? 1 : 0;
    }
    Object origin = vm.call(dispatcher, "getOrigin", "(" + OBJECT + STRING + ")" + METHOD, q.self, q.text);
    if (origin == null) return NOT_MOCKED;
    // MockK's getOrigin has looked at that itself.
    if (q.ask.library == Library.DEXMAKER && (int) vm.call(dispatcher, "isOverridden", "(" + OBJECT + METHOD + ")Z", q.self, origin) != 0) return NOT_MOCKED;
    Object mocked = vm.call(dispatcher, "handle", "(" + OBJECT + METHOD + "[" + OBJECT + ")" + CALLABLE, q.self == null ? q.text : q.self, origin, arguments(q, words));
    if (mocked == null) return NOT_MOCKED;
    Object result = vm.call(mocked, "call", "()" + OBJECT);
    if (k.returns == 'V') return null;
    if (k.returns == 'L') return result;
    if (Vm.ref(result) == null) throw new Vm.Thrown(new NullPointerException("mock result for " + q.text));
    return GuestMember.unpack(vm, Vm.ref(result), k.ret);
  }

  private static Object[] arguments(Question q, Object[] words) {
    Object[] args = new Object[q.key.params.length];
    int slot = q.self == null ? 0 : 1;
    for (int i = 0; i < args.length; i++) {
      String type = q.key.params[i];
      args[i] = GuestMember.box(words[slot], type);
      if (!Vm.reference(type) && args[i] instanceof Obj o) args[i] = Bridge.value(o);
      slot += Vm.wide(type) ? 2 : 1;
    }
    return args;
  }
}
