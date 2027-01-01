package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** Runs checked-in D8 fixtures without the SDK. Run from the checkout root. */
public final class InterpreterTest {
  private static DexFile fixture(String path) throws Exception {
    return new DexFile(ByteBuffer.wrap(Files.readAllBytes(Path.of("testapks/translator-fixture", path))));
  }

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  /** One key for each name and descriptor, whichever thread asks first and however often the table grows. */
  private static void methodKeys() throws Exception {
    MethodKey.Table table = new MethodKey.Table();
    MethodKey[][] seen = new MethodKey[4][20_000];
    Thread[] threads = new Thread[seen.length];
    for (int t = 0; t < threads.length; t++) {
      MethodKey[] mine = seen[t];
      (threads[t] = new Thread(() -> {
        for (int i = 0; i < mine.length; i++) mine[i] = table.key("name" + i / 3, i % 3 == 0 ? "()V" : i % 3 == 1 ? "(IJ)V" : "(I" + "J".repeat(i % 50) + ")V");
      })).start();
    }
    for (Thread t : threads) t.join();
    for (int i = 0; i < seen[0].length; i++) for (MethodKey[] s : seen) {
      if (s[i] != seen[0][i]) throw new AssertionError("two keys for " + s[i]);
      if (!s[i].text().equals(s[i].name + s[i].descriptor) || !s[i].name.equals("name" + i / 3)) throw new AssertionError("wrong key " + s[i]);
    }
    expect(true, table.key("wait", "(J)V").intrinsic && table.key("getClass", "()Ljava/lang/Class;").intrinsic);
    expect(false, table.key("wait", "(I)V").intrinsic || table.key("name0", "()V").intrinsic);
  }

  private static boolean thrown(Runnable r) {
    try { r.run(); return false; } catch (RuntimeException e) { return true; }
  }

  private static void finalFields() throws Exception {
    Vm vm = new Vm(List.of(fixture("fixture-d8-debug.dex")), "fixture");
    // The fixture exercises per-Field flags, caller visibility and primitive writes for target 36.
    vm.framework.manifest = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk")).manifest();
    expect(36, vm.framework.targetSdk());
    StringBuilder errors = new StringBuilder();
    vm.callStatic("Lfixture/FinalFields;", "run", "(Ljava/lang/StringBuilder;)V", errors);
    expect("", errors.toString());

    // At target 37 a copy of the flags cannot make a static final writable.
    Vm current = new Vm(List.of(fixture("fixture-d8-debug.dex")), "fixture");
    String field = "(Ljava/lang/String;)Ljava/lang/reflect/Field;";
    Object value = current.call(current.classObject("Lfixture/hidden/Finals;"), "getDeclaredField", field, "I");
    Object flags = current.call(current.classObject("Ljava/lang/reflect/Field;"), "getDeclaredField", field, "accessFlags");
    current.call(value, "setAccessible", "(Z)V", 1);
    current.call(flags, "setAccessible", "(Z)V", 1);
    String set = "(Ljava/lang/Object;I)V";
    current.call(flags, "setInt", set, value, java.lang.reflect.Modifier.PRIVATE | java.lang.reflect.Modifier.STATIC);
    try {
      current.call(value, "setInt", set, null, 42);
      throw new AssertionError("wrote a static final field at target 37");
    } catch (Vm.Thrown t) { if (!(t.value instanceof IllegalAccessException)) throw t; }
    expect(1, current.call(value, "getInt", "(Ljava/lang/Object;)I", (Object) null));
  }

  public static void main(String[] args) throws Exception {
    finalFields();
    // 6,000 calls with array updates, then 40-parameter range invokes inside <clinit> and two overloads.
    for (String file : List.of("long-block.dex", "wide-calls.dex")) {
      Vm vm = new Vm(List.of(fixture(file)), "fixture");
      expect("", vm.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
      if (vm.instructions() < 6000) throw new AssertionError("missing instruction counts");
      expect(true, vm.stack.current().clean()); // the words of its calls
      vm.trim();
      expect("", vm.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
    }

    Vm elided = new Vm(List.of(fixture("elided-init.dex")), "fixture");
    expect("", elided.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
    Vm primitive = new Vm(List.of(fixture("primitive-class.dex")), "fixture");
    expect("", primitive.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
    Vm codeless = new Vm(List.of(fixture("no-code.dex")), "fixture");
    expect("", codeless.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
    // Including hot interface calls, iterator edits, forEachRemaining, overrides and super calls.
    Vm lists = new Vm(List.of(fixture("list-iterators.dex")), "fixture");
    for (int i = 0; i < 60; i++) expect("", lists.callStatic("Lfixture/Checks;", "run", "()Ljava/lang/String;"));
    Vm enums = new Vm(List.of(fixture("enum-name.dex")), "fixture");
    String mode = "Lfixture/Checks$Mode;";
    Object[] modes = (Object[]) enums.callStatic(mode, "values", "()[" + mode);
    expect("FIRST", enums.call(modes[0], "name", "()Ljava/lang/String;"));
    expect(8, enums.call(modes[8], "ordinal", "()I"));
    expect(modes[8], enums.callStatic(mode, "valueOf", "(Ljava/lang/String;)" + mode, "NINTH"));

    // A call to an indirect superinterface default method across DEX files.
    Vm multi = new Vm(List.of(fixture("multidex/classes.dex"), fixture("multidex/classes2.dex")), "fixture");
    expect("", multi.callStatic("Lfixture/MultiImpl;", "run", "()Ljava/lang/String;"));
    Vm vm = new Vm(List.of(fixture("fixture-d8-debug.dex")), "fixture");
    // Loading a class or reading stats must not parse the signatures of all its unused methods.
    DexClass shapes = vm.definition("Lfixture/Shapes;");
    String unused = "(Ljava/util/ArrayList;J)J";
    vm.instructions();
    expect(false, vm.keys.knows(unused));
    vm.trim();
    MethodKey times = vm.key("sizeTimes", unused);
    methodKeys();
    // A hash match must still check the complete name and parameter list.
    expect("sizeTimes".hashCode(), "sizeTimfT".hashCode());
    expect(null, shapes.methods.get(vm.key("sizeTimfT", unused)));
    DexMethod target = Objects.requireNonNull(shapes.methods.get(times));
    vm.trim();
    expect(target, shapes.methods.get(times));
    expect(null, shapes.methods.get(vm.key("sizeTimes", "()V")));
    expect(true, vm.bridgeMethods("Lfixture/Shapes;").containsKey(times.text()));
    Object impl = vm.construct("Lfixture/SuperCall3$Impl;");
    expect("impl+k", vm.call(impl, "who", "()Ljava/lang/String;"));
    expect("impl+k", vm.call(impl, "who", "()Ljava/lang/String;"));
    for (int i = 0; i < 2; i++) { // the second answer comes from the table of names, which has misses too
      expect(null, thrown(() -> vm.call(impl, "nobody", "()V")) ? null : "a method that is not there");
      expect(true, vm.stack.current().clean());
    }
    Object klass = vm.classObject(vm.type(impl));
    Object who = vm.call(klass, "getDeclaredMethod", "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;",
        "who", new Object[0]);
    expect(klass, vm.call(who, "getDeclaringClass", "()Ljava/lang/Class;"));
    expect("impl+k", vm.call(who, "invoke", "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;", impl, new Object[0]));

    String factory = "Lfixture/hidden/Factory;", reflect = "Lfixture/Reflect;";
    String signature = "(Ljava/lang/Object;)Ljava/lang/String;";
    expect("Hidden", vm.callStatic(reflect, "forName", "(Ljava/lang/String;)Ljava/lang/String;", "fixture.hidden.Hidden"));
    // A class from the app is visible through the application loader.
    Object loader = vm.loaders.app();
    Object system = vm.callStatic("Ljava/lang/ClassLoader;", "getSystemClassLoader", "()Ljava/lang/ClassLoader;");
    if (loader == system) throw new AssertionError("system loader is the app loader");
    try {
      vm.call(system, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;", "fixture.hidden.Hidden");
      throw new AssertionError("system loader sees the app");
    } catch (Vm.Thrown t) { if (!(t.value instanceof ClassNotFoundException)) throw t; }
    expect("Hidden IllegalAccessException Hidden IllegalArgumentException Hidden",
        vm.callStatic(reflect, "loadClass", "(Ljava/lang/ClassLoader;Ljava/lang/String;)Ljava/lang/String;",
            loader, "fixture/hidden/Hidden"));
    Object hidden = vm.callStatic(factory, "make", "()Ljava/lang/Object;");
    expect("hidden!", vm.callStatic(reflect, "invoke", signature, hidden));
    expect("Hidden", vm.callStatic(reflect, "construct", signature, hidden));
    expect("set", vm.callStatic(reflect, "field", signature, hidden));
    expect("method refused, field refused, final refused", vm.callStatic(reflect, "refused", signature, hidden));
    expect("package", vm.callStatic(factory, "packageWho", "(Ljava/lang/Object;)Ljava/lang/Object;", hidden));
    expect("secret, final refused", vm.callStatic(factory, "selfField", signature, hidden));
    StringBuilder out = new StringBuilder();
    Object secret = vm.callStatic(factory, "selfMethod",
        "(Ljava/lang/Object;Ljava/lang/StringBuilder;)Ljava/lang/reflect/Method;", hidden, out);
    expect("private", out.toString());
    expect("refused", vm.callStatic(reflect, "reuse",
        "(Ljava/lang/reflect/Method;Ljava/lang/Object;)Ljava/lang/String;", secret, hidden));

    Object cache = vm.construct("Lfixture/SyncCache;");
    expect(0, vm.call(cache, "lookup", "(I)I", 4));
    expect(0, vm.call(cache, "lookup", "(I)I", 4));
    expect(1, vm.call(cache, "computed", "()I"));
    Object updater = vm.callStatic("Ljava/util/concurrent/atomic/AtomicIntegerFieldUpdater;", "newUpdater",
        "(Ljava/lang/Class;Ljava/lang/String;)Ljava/util/concurrent/atomic/AtomicIntegerFieldUpdater;",
        vm.classObject(vm.type(cache)), "computed");
    expect(1, vm.call(updater, "compareAndSet", "(Ljava/lang/Object;II)Z", cache, 1, 3));
    expect(0, vm.call(updater, "compareAndSet", "(Ljava/lang/Object;II)Z", cache, 1, 8));
    expect(3, vm.call(cache, "computed", "()I"));

    // A synchronized D8 loop, including the catch-all monitor-exit and rethrow path on null unboxing.
    List<Integer> numbers = new ArrayList<>(List.of(1, 5, 9));
    String shape = "Lfixture/Shapes;", count = "(Ljava/util/ArrayList;I)I";
    expect(2, vm.callStatic(shape, "countUnder", count, numbers, 6));
    expect(30L, vm.callStatic(shape, "sizeTimes", "(Ljava/util/ArrayList;J)J", numbers, 10L));
    numbers.add(null);
    try {
      vm.callStatic(shape, "countUnder", count, numbers, 6);
      throw new AssertionError("unboxed null");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof NullPointerException)) throw t;
    }

    // Numeric cases and payload layouts which a compiler can fold or rewrite.
    expect(0, Arithmetic.compare(0x2d, Integer.MIN_VALUE, 0)); // -0.0f == 0.0f
    expect(-1, Arithmetic.compare(0x2f, Double.doubleToRawLongBits(Double.NaN), 0L));
    expect(1, Arithmetic.compare(0x30, Double.doubleToRawLongBits(Double.NaN), 0L));
    expect(Float.floatToRawIntBits(1.5f), Arithmetic.binary32(0xa9, Float.floatToRawIntBits(3), Float.floatToRawIntBits(2)));
    expect(Integer.MAX_VALUE, (int) Arithmetic.convert(0x8a, Double.doubleToRawLongBits(Double.POSITIVE_INFINITY)));
    expect(Long.MAX_VALUE, Arithmetic.binary64(0xa5, -1L, 65));
    expect(-1, Arithmetic.unary32(0x8d, 255));

    int[] output = new int[2];
    execute(vm, output, 0x0026, 4, 0, 0x000e, 0x0300, 4, 2, 0, 0x1234, 0xabcd, 7, 0);
    expect(0xabcd1234, output[0]);
    expect(7, output[1]);
    // Packed and sparse switches with the first key negative. A miss returns zero.
    for (int key : new int[]{-2, -1, 0}) {
      int expected = key == -2 ? 1 : key == -1 ? 2 : 0;
      expect(expected, execute(vm, key, 0x002b, 10, 0, 0x0012, 0x0f, 0x1012, 0x0f, 0x2012, 0x0f, 0,
          0x0100, 2, 0xfffe, 0xffff, 5, 0, 7, 0));
      expect(expected, execute(vm, key, 0x002c, 10, 0, 0x0012, 0x0f, 0x1012, 0x0f, 0x2012, 0x0f, 0,
          0x0200, 2, 0xfffe, 0xffff, 0xffff, 0xffff, 5, 0, 7, 0));
    }
    Object strings = Interpreter.newArray(vm, "[Ljava/lang/String;", 1);
    Interpreter.arrayPut(vm, strings, 0, "word");
    expect("word", Interpreter.arrayGet(strings, 0));
    try {
      Interpreter.arrayPut(vm, strings, 0, impl);
      throw new AssertionError("incompatible array store accepted");
    } catch (ArrayStoreException expected) {
      expect("word", Interpreter.arrayGet(strings, 0));
    }
    Object names = Interpreter.newArray(vm, "[Ljava/lang/String;", 3);
    try {
      vm.callStatic("Ljava/lang/System;", "arraycopy", "(Ljava/lang/Object;ILjava/lang/Object;II)V",
          new Object[]{"first", "second", impl}, 0, names, 0, 3);
      throw new AssertionError("incompatible arraycopy accepted");
    } catch (Vm.Thrown expected) {
      if (!(expected.value instanceof ArrayStoreException)) throw expected;
      expect("second", Interpreter.arrayGet(names, 1));
      expect(null, Interpreter.arrayGet(names, 2));
    }
    Interpreter.arrayCopy(vm, names, 0, names, 1, 2);
    expect("first", Interpreter.arrayGet(names, 1));
    expect("second", Interpreter.arrayGet(names, 2));
    references(vm);
    bootAdapters(vm);
    apkEntry();
    dynamicCalls();
    System.out.println("ART interpreter checks passed");
  }

  private static void apkEntry() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    String prefix = vm.framework.context.sourceDir() + "!/lib/arm64-v8a/";
    String owner = "Ljava/lang/System;", signature = "(Ljava/lang/String;)V";
    try (var workers = vm.threads) {
      NativeWay.enable(vm, Path.of("testapks/arm64-fixture/arm64-fixture.apk"));
      vm.callStatic(owner, "load", signature, prefix + "liboffset.so");
      for (String path : List.of("liboffset.so", "/tmp/liboffset.so", prefix + "lib../offset.so")) {
        try {
          vm.callStatic(owner, "load", signature, path);
          throw new AssertionError("accepted an invalid APK member");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof UnsatisfiedLinkError)) throw t;
        }
      }
    }
  }

  private static void bootAdapters(Vm vm) {
    Vm.Obj map = vm.allocate("Ljava/util/Map;");
    java.util.Map<String, String> backing = new java.util.LinkedHashMap<>();
    map.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("entrySet()Ljava/util/Set;") || key.equals("size()I"); }
      public Object call(Vm v, String key, Object[] words) { return key.startsWith("size") ? (Object) backing.size() : backing.entrySet(); }
    };
    Vm.Obj copy = vm.allocate("Ljava/util/LinkedHashMap;");
    vm.call(copy, "<init>", "(Ljava/util/Map;)V", map);
    expect(0, vm.call(copy, "size", "()I"));
    backing.put("a", null);
    backing.put("b", "second");
    vm.call(copy, "putAll", "(Ljava/util/Map;)V", map);
    backing.clear();
    expect("{a=null, b=second}", vm.call(copy, "toString", "()Ljava/lang/String;"));

    Vm.Obj comparator = vm.allocate("Ljava/util/Comparator;");
    comparator.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("compare(Ljava/lang/Object;Ljava/lang/Object;)I"); }
      public Object call(Vm v, String key, Object[] words) {
        if (words[1] == null || words[2] == null) throw new Vm.Thrown(new IllegalArgumentException("null sort key"));
        return ((String) words[2]).compareTo((String) words[1]);
      }
    };
    String[] names = {"a", "c", "b"};
    vm.callStatic("Ljava/util/Arrays;", "sort", "([Ljava/lang/Object;Ljava/util/Comparator;)V", names, comparator);
    expect(List.of("c", "b", "a"), List.of(names));
    try {
      vm.callStatic("Ljava/util/Arrays;", "sort", "([Ljava/lang/Object;Ljava/util/Comparator;)V", new String[]{"a", null}, comparator);
      throw new AssertionError("guest exception lost");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalArgumentException)) throw t;
    }
    Object builder = vm.construct("Ljava/lang/StringBuilder;");
    expect(builder, vm.call(builder, "append", "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;", "text"));
    expect("UTF-8", vm.call(java.nio.charset.StandardCharsets.UTF_8, "name", "()Ljava/lang/String;"));
    expect("2.1.0", vm.callStatic("Ljava/lang/System;", "getProperty", "(Ljava/lang/String;)Ljava/lang/String;", "java.vm.version"));

    Object field = vm.allocate("Ljava/io/ObjectStreamField;");
    Object type = vm.classObject("[Lfixture/SyncCache;");
    vm.call(field, "<init>", "(Ljava/lang/String;Ljava/lang/Class;Z)V", "cache", type, 1);
    expect(type, vm.call(field, "getType", "()Ljava/lang/Class;"));
    expect(1, vm.call(field, "isUnshared", "()Z"));
    expect("[Lfixture/SyncCache;", vm.call(field, "getTypeString", "()Ljava/lang/String;"));
    expect("a%20%2B%2F%C3%A9", vm.callStatic(Extras.URI_TYPE, "encode", "(Ljava/lang/String;)Ljava/lang/String;", "a +/é"));
    expect("a/%20b", vm.callStatic(Extras.URI_TYPE, "encode", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", "a/ b", "/"));
    Object uri = vm.construct(Extras.URI_BUILDER);
    String part = "(Ljava/lang/String;)" + Extras.URI_BUILDER;
    vm.call(uri, "scheme", part, "content");
    vm.call(uri, "authority", part, "fixture");
    vm.call(uri, "appendPath", part, "a/b");
    Object first = vm.call(uri, "build", "()" + Extras.URI_TYPE);
    vm.call(uri, "appendPath", part, "c d");
    expect("content://fixture/a%2Fb", vm.call(first, "toString", "()Ljava/lang/String;"));
    expect("content://fixture/a%2Fb/c%20d", vm.call(uri, "toString", "()Ljava/lang/String;"));
  }

  private static void references(Vm vm) {
    // List.toArray produces host boxed values. aget-object must never read Integer(0) as null
    // or clear a second register when reading a Long.
    Object list = new ArrayList<>(List.of(0, 9L));
    Object array = vm.call(list, "toArray", "()[Ljava/lang/Object;");
    Object zero = code(vm, new Object[]{array, 0}, 0x0146, 0x0100, 0x0111);
    expect("Ljava/lang/Integer;", vm.type(Objects.requireNonNull(zero)));
    expect(0, vm.call(zero, "intValue", "()I"));
    Object nine = code(vm, new Object[]{array, 1}, 0x0146, 0x0100, 0x0111);
    expect(9L, vm.call(nine, "longValue", "()J"));
    Object integers = Interpreter.newArray(vm, "[Ljava/lang/Integer;", 1);
    Interpreter.arrayCopy(vm, array, 0, integers, 0, 1);
    Object copied = Interpreter.arrayGet(integers, 0);
    Integer[] library = {null};
    Interpreter.arrayCopy(vm, integers, 0, library, 0, 1);
    expect(0, library[0]);
    Object cached = vm.callStatic("Ljava/lang/Integer;", "valueOf", "(I)Ljava/lang/Integer;", 0);
    Object distinct = vm.allocate("Ljava/lang/Integer;");
    vm.call(distinct, "<init>", "(I)V", 0);
    // if-eq v0,v1 returns 1 on equality. Primitives compare bits, references compare identity.
    int[] equal = {0x1032, 4, 0x0012, 0x0f, 0x1012, 0x0f};
    expect(1, code(vm, new Object[]{copied, cached}, equal));
    expect(0, code(vm, new Object[]{cached, distinct}, equal));
    expect(0, code(vm, new Object[]{cached, 0}, equal));
    expect(1, code(vm, new Object[]{null, 0}, equal));
    expect(1, code(vm, new Object[]{123456, 123456}, equal));
    expect(0, code(vm, new Object[]{new String("x"), new String("x")}, equal));

    String atomic = "Ljava/util/concurrent/atomic/AtomicReferenceFieldUpdater;";
    Object ref = vm.construct("Lfixture/Animate$Ref;");
    Object updater = vm.callStatic(atomic, "newUpdater",
        "(Ljava/lang/Class;Ljava/lang/Class;Ljava/lang/String;)" + atomic,
        vm.classObject(vm.type(ref)), vm.classObject("Ljava/lang/Object;"), "element");
    vm.call(updater, "set", "(Ljava/lang/Object;Ljava/lang/Object;)V", ref, cached);
    String cas = "(Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)Z";
    expect(0, vm.call(updater, "compareAndSet", cas, ref, distinct, nine));
    expect(1, vm.call(updater, "compareAndSet", cas, ref, copied, nine));
    loweredAtomics(vm, ref, nine, copied, updater);
    startupServices(vm);

    Object strings = Interpreter.newArray(vm, "[Ljava/lang/String;", 2);
    Object constructed = vm.allocate("Ljava/lang/String;");
    vm.call(constructed, "<init>", "(Ljava/lang/String;)V", "second");
    Interpreter.arrayPut(vm, strings, 0, "first");
    Interpreter.arrayPut(vm, strings, 1, constructed);
    expect("first,second", vm.callStatic("Ljava/lang/String;", "join",
        "(Ljava/lang/CharSequence;[Ljava/lang/CharSequence;)Ljava/lang/String;", ",", strings));
    expect(1, code(vm, new Object[]{constructed, Interpreter.arrayGet(strings, 1)}, equal));
    Object values = Interpreter.newArray(vm, "[Ljava/lang/Object;", 2);
    Interpreter.arrayPut(vm, values, 0, cached);
    Interpreter.arrayPut(vm, values, 1, nine);
    expect("0/9", vm.callStatic("Ljava/lang/String;", "format",
        "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;", "%x/%x", values));

    String type = "[Lfixture/SuperCall3$Impl;";
    Object impl = vm.construct(type.substring(1));
    Object[] empty = (Object[]) Interpreter.newArray(vm, type, 0);
    String toArray = "([Ljava/lang/Object;)[Ljava/lang/Object;";
    Object listOfImpl = new ArrayList<>(List.of(impl));
    Object[] typed = (Object[]) vm.call(listOfImpl, "toArray", toArray, (Object) empty);
    expect(type, vm.type(typed));
    expect(impl, typed[0]);
    String arrays = "Ljava/util/Arrays;";
    Object[] copy = (Object[]) vm.callStatic(arrays, "copyOf", "([Ljava/lang/Object;I)[Ljava/lang/Object;", typed, 3);
    expect(type, vm.type(copy));
    expect(3, copy.length);
    copy[1] = copy[2] = impl;
    expect(copy, vm.call(listOfImpl, "toArray", toArray, (Object) copy));
    if (copy[1] != null || copy[2] != impl) throw new AssertionError("toArray terminator");
    Object[] range = (Object[]) vm.callStatic(arrays, "copyOfRange",
        "([Ljava/lang/Object;IILjava/lang/Class;)[Ljava/lang/Object;", new Object[]{null, impl}, 1, 3, vm.classObject(type));
    expect(type, vm.type(range));
    expect(impl, range[0]);
    if (range[1] != null) throw new AssertionError("copyOfRange padding");
  }

  /** A single DEX code_item with no references to DEX tables. */
  private static Object execute(Vm vm, Object value, int... units) {
    return code(vm, new Object[]{value}, units);
  }

  private static Object code(Vm vm, Object[] words, int... units) {
    ByteBuffer bytes = ByteBuffer.allocate(144 + units.length * 2).order(ByteOrder.LITTLE_ENDIAN);
    bytes.putInt(0, 0x0a786564).putInt(0x34, 112);
    bytes.putShort(128, (short) words.length).putShort(130, (short) words.length).putInt(140, units.length);
    for (int i = 0; i < units.length; i++) bytes.putShort(144 + i * 2, (short) units[i]);
    return Interpreter.run(vm, new DexFile(bytes), 128, words);
  }

  /** DEX 039 tables used by the opcodes below. No classes or boot implementation in this file. */
  private static void dynamicCalls() {
    ByteBuffer bytes = ByteBuffer.allocate(2048).order(ByteOrder.LITTLE_ENDIAN);
    String[] pool = {"Ljava/lang/invoke/LambdaMetafactory;", "Ljava/lang/invoke/StringConcatFactory;",
        "Ljava/lang/Math;", "Ljava/lang/invoke/MethodHandle;", "I", "Ljava/util/function/IntUnaryOperator;",
        "Ljava/lang/String;", "J", "Z", "metafactory", "makeConcatWithConstants", "addExact", "invokeExact",
        "applyAsInt", "makeConcatWithConstants", "\1 + \1 = \1\2", "!"};
    bytes.putInt(0, 0x0a786564).putInt(0x34, 480).putInt(0x38, pool.length).putInt(0x3c, 128)
        .putInt(0x40, 9).putInt(0x44, 224).putInt(0x48, 4).putInt(0x4c, 288)
        .putInt(0x58, 4).putInt(0x5c, 384);
    bytes.position(480).putInt(2).putInt(7).putInt(2).putInt(464).putInt(8).putInt(3).putInt(432);
    bytes.position(512);
    for (int i = 0; i < pool.length; i++) {
      bytes.putInt(128 + 4 * i, bytes.position());
      bytes.put((byte) pool[i].length()).put(pool[i].getBytes(java.nio.charset.StandardCharsets.US_ASCII)).put((byte) 0);
      if (i < 9) bytes.putInt(224 + 4 * i, i);
    }
    // Prototypes for the captured lambda, its SAM, its implementation and the concatenation site.
    int[][] protos = {{5, 4}, {4, 4}, {4, 4, 4}, {6, 4, 7, 8}};
    for (int i = 0; i < protos.length; i++) {
      int[] types = protos[i];
      bytes.position((bytes.position() + 3) & ~3);
      bytes.putInt(288 + 12 * i + 4, types[0]).putInt(288 + 12 * i + 8, bytes.position());
      bytes.putInt(types.length - 1);
      for (int j = 1; j < types.length; j++) bytes.putShort((short) types[j]);
      bytes.putInt(384 + i * 8, i | i << 16).putInt(384 + i * 8 + 4, i + 9);
      if (i < 3) bytes.putInt(432 + 8 * i, 4).putInt(432 + 8 * i + 4, i); // invoke-static
    }
    bytes.putInt(464, bytes.position()).put(new byte[]{6, 22, 0, 23, 13, 21, 0, 21, 1, 22, 2, 21, 1});
    bytes.putInt(468, bytes.position()).put(new byte[]{5, 22, 1, 23, 14, 21, 3, 23, 15, 23, 16});
    DexFile dex = new DexFile(bytes.rewind());
    Vm vm = new Vm(List.of(), "fixture");
    Object plus41 = dynamic(vm, bytes, dex, new Object[]{41}, 0x10fc, 0, 0, 0x0c, 0x11);
    expect(42, vm.call(plus41, "applyAsInt", "(I)I", 1));
    expect(39, vm.call(plus41, "applyAsInt", "(I)I", -2));
    expect("1 + 2 = true!", dynamic(vm, bytes, dex, new Object[]{1, 2L, null, 1}, 0x04fd, 1, 0, 0x0c, 0x11));
    // const-method-handle, invoke-polymorphic, move-result, return.
    expect(42, dynamic(vm, bytes, dex, new Object[]{null, 5, 37}, 0xfe, 2, 0x30fa, 3, 0x210, 2, 0x0a, 0x0f));
    Object type = dynamic(vm, bytes, dex, new Object[]{null}, 0xff, 2, 0x11);
    expect("(II)I", vm.call(type, "toMethodDescriptorString", "()Ljava/lang/String;"));
    try {
      dynamic(vm, bytes, dex, new Object[]{null, 5}, 0xfe, 2, 0x02fb, 3, 0, 1, 0x0a, 0x0f);
      throw new AssertionError("invokeExact accepted wrong signature");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof java.lang.invoke.WrongMethodTypeException)) throw t;
    }
  }

  private static Object dynamic(Vm vm, ByteBuffer bytes, DexFile dex, Object[] args, int... units) {
    int off = 1800;
    bytes.putShort(off, (short) args.length).putShort(off + 2, (short) args.length).putInt(off + 12, units.length);
    for (int i = 0; i < units.length; i++) bytes.putShort(off + 16 + i * 2, (short) units[i]);
    return Interpreter.run(vm, dex, off, args);
  }

  private static void loweredAtomics(Vm vm, Object ref, Object nine, Object copied, Object updater) {
    String field = "(Ljava/lang/String;)Ljava/lang/reflect/Field;";
    Object type = vm.findClass("sun.misc.Unsafe", true);
    Object singleton = vm.call(type, "getDeclaredField", field, "theUnsafe");
    vm.call(singleton, "setAccessible", "(Z)V", 1);
    Object operations = vm.call(singleton, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", (Object) null);
    if (!(operations instanceof Vm.Obj)) throw new AssertionError("host Unsafe must never be exposed");
    Object element = vm.call(vm.classObject(vm.type(ref)), "getDeclaredField", field, "element");
    String offsetType = "(Ljava/lang/reflect/Field;)J";
    Object offset = vm.call(operations, "objectFieldOffset", offsetType, element);
    expect(offset, vm.call(operations, "objectFieldOffset", offsetType, element));
    String cas = "(Ljava/lang/Object;JLjava/lang/Object;Ljava/lang/Object;)Z";
    expect(0, vm.call(operations, "compareAndSwapObject", cas, ref, offset, copied, nine));
    expect(1, vm.call(operations, "compareAndSwapObject", cas, ref, offset, nine, copied));
    expect(copied, vm.call(updater, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", ref));
    Object cache = vm.construct("Lfixture/SyncCache;");
    Object count = vm.call(vm.classObject(vm.type(cache)), "getDeclaredField", field, "computed");
    Object intOffset = vm.call(operations, "objectFieldOffset", offsetType, count);
    expect(1, vm.call(operations, "compareAndSwapInt", "(Ljava/lang/Object;JII)Z", cache, intOffset, 0, 4));
    expect(0, vm.call(operations, "compareAndSwapInt", "(Ljava/lang/Object;JII)Z", cache, intOffset, 0, 5));
    expect(4, vm.call(operations, "getAndAddInt", "(Ljava/lang/Object;JI)I", cache, intOffset, -1));
    expect(3, vm.call(cache, "computed", "()I"));
    try {
      vm.call(operations, "getObjectVolatile", "(Ljava/lang/Object;J)Ljava/lang/Object;", cache, intOffset);
      throw new AssertionError("read primitive field as a reference");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalArgumentException)) throw t;
    }
    Object table = Interpreter.newArray(vm, "[Ljava/lang/Object;", 2);
    Object tableType = vm.classObject(vm.type(table));
    int base = (int) vm.call(operations, "arrayBaseOffset", "(Ljava/lang/Class;)I", tableType);
    int scale = (int) vm.call(operations, "arrayIndexScale", "(Ljava/lang/Class;)I", tableType);
    long index = (long) base + scale;
    expect(8, scale);
    try {
      vm.call(operations, "getObject", "(Ljava/lang/Object;J)Ljava/lang/Object;", table, index - 1);
      throw new AssertionError("accepted an unaligned array offset");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalArgumentException)) throw t;
    }
    expect(1, vm.call(operations, "compareAndSwapObject", cas, table, index, null, ref));
    expect(0, vm.call(operations, "compareAndSwapObject", cas, table, index, null, nine));
    expect(ref, Interpreter.arrayGet(table, 1));
    expect(null, Interpreter.arrayGet(table, 0));
    try {
      vm.call(operations, "objectFieldOffset", offsetType, singleton);
      throw new AssertionError("accepted a platform field");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalArgumentException)) throw t;
    }
    try {
      vm.call(operations, "getObjectVolatile", "(Ljava/lang/Object;J)Ljava/lang/Object;", ref, Long.MAX_VALUE);
      throw new AssertionError("accepted a raw address");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof IllegalArgumentException)) throw t;
    }
  }

  private static void startupServices(Vm vm) {
    Object type = vm.generics.new Parser("Ljava/util/List<+Ljava/lang/String;>;", "Lfixture/None;", null).read();
    expect(vm.classObject("Ljava/util/List;"), vm.call(type, "getRawType", "()Ljava/lang/reflect/Type;"));
    String types = "()[Ljava/lang/reflect/Type;";
    Object bound = ((Object[]) vm.call(type, "getActualTypeArguments", types))[0];
    Object upper = ((Object[]) vm.call(bound, "getUpperBounds", types))[0];
    expect(vm.classObject("Ljava/lang/String;"), upper);
    if (!vm.isInstance(upper, "Ljava/lang/reflect/Type;")) throw new AssertionError("class must implement Type");

    Object cache = vm.allocate("Landroid/util/LruCache;");
    vm.call(cache, "<init>", "(I)V", 2);
    String put = "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;";
    String get = "(Ljava/lang/Object;)Ljava/lang/Object;";
    vm.call(cache, "put", put, "a", "one");
    vm.call(cache, "put", put, "b", "two");
    expect("one", vm.call(cache, "get", get, "a"));
    vm.call(cache, "put", put, "c", "three");
    expect(null, vm.call(cache, "get", get, "b"));
    expect(1, vm.call(cache, "evictionCount", "()I"));

    Object matcher = vm.allocate("Landroid/content/UriMatcher;");
    vm.call(matcher, "<init>", "(I)V", -1);
    vm.call(matcher, "addURI", "(Ljava/lang/String;Ljava/lang/String;I)V", "media", "*/images/#", 7);
    for (String id : List.of("23", "x")) {
      Object uri = vm.callStatic(Extras.URI_TYPE, "parse", "(Ljava/lang/String;)" + Extras.URI_TYPE,
          "content://media/external/images/" + id);
      expect(id.equals("23") ? 7 : -1, vm.call(matcher, "match", "(" + Extras.URI_TYPE + ")I", uri));
    }

    Object handler = vm.construct(Loopers.HANDLER);
    Object message = vm.call(handler, "obtainMessage", "(I)" + Loopers.MESSAGE, 42);
    expect(handler, vm.call(message, "getTarget", "()" + Loopers.HANDLER));
    Object copy = vm.callStatic(Loopers.MESSAGE, "obtain", "(" + Loopers.MESSAGE + ")" + Loopers.MESSAGE, message);
    vm.call(message, "recycle", "()V");
    expect(handler, vm.call(copy, "getTarget", "()" + Loopers.HANDLER));
    expect(42, ((Vm.Obj) copy).fields.get("what"));
    message = copy;
    expect(1, vm.call(handler, "sendMessageDelayed", "(" + Loopers.MESSAGE + "J)Z", message, 100L));
    if (!vm.framework.loopers.dispatch(vm.framework.now() + 200)) throw new AssertionError("message missing");
  }
}
