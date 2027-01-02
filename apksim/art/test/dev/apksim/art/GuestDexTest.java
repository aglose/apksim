package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.zip.ZipFile;

/** Run the fixture's actual DEX from a guest APK, a bare guest file, and copied byte buffers. */
public final class GuestDexTest {
  private static final String LOADER = "Ljava/lang/ClassLoader;", STRING = "Ljava/lang/String;";
  private static final String DEX = "Ldalvik/system/DexClassLoader;", MEMORY = "Ldalvik/system/InMemoryDexClassLoader;";
  private static final String FACTS = "dev.apksim.manifestfixture.Facts";
  private static final String DIR = "/data/user/0/check.client/files/";

  private static Type load(Vm vm, Obj loader, String name) {
    return (Type) vm.call(loader, "loadClass", "(" + STRING + ")Ljava/lang/Class;", name);
  }

  private static void absent(Vm vm, Obj loader, String name) {
    try { load(vm, loader, name); throw new AssertionError("found " + name); }
    catch (Vm.Thrown t) { if (!(t.value instanceof ClassNotFoundException)) throw t; }
  }

  private static Obj file(Vm vm, String paths, Obj parent) {
    return vm.construct(DEX, "(" + STRING + STRING + STRING + LOADER + ")V", paths, null, null, parent);
  }

  private static Obj memory(Vm vm, ByteBuffer buffer) {
    return vm.construct(MEMORY, "(Ljava/nio/ByteBuffer;" + LOADER + ")V", buffer, vm.loaders.app());
  }

  private static Type exercise(Vm vm, Obj loader) {
    Type facts = load(vm, loader, FACTS);
    if (vm.call(facts, "getClassLoader", "()" + LOADER) != loader) throw new AssertionError("defining loader");
    if (!FACTS.equals(vm.call(facts, "getName", "()" + STRING))) throw new AssertionError("binary name");
    if (vm.callStatic("Ljava/lang/Class;", "forName", "(" + STRING + "Z" + LOADER + ")Ljava/lang/Class;", FACTS, 1, loader) != facts)
      throw new AssertionError("class identity");
    Object array = vm.callStatic("Ljava/lang/Class;", "forName", "(" + STRING + "Z" + LOADER + ")Ljava/lang/Class;",
        "[L" + FACTS + ";", 0, loader);
    if (vm.call(array, "getComponentType", "()Ljava/lang/Class;") != facts) throw new AssertionError("array component");
    if ((int) vm.callStatic(facts.descriptor(), "count", "(" + STRING + ")I", "loaded") != 0) throw new AssertionError("shared statics");
    vm.callStatic(facts.descriptor(), "made", "(" + STRING + ")V", "loaded");
    if ((int) vm.callStatic(facts.descriptor(), "count", "(" + STRING + ")I", "loaded") != 1) throw new AssertionError("statics");
    Type child = load(vm, loader, "dev.apksim.manifestfixture.OtherProvider");
    if (vm.call(child, "getSuperclass", "()Ljava/lang/Class;") != load(vm, loader, "dev.apksim.manifestfixture.BaseProvider"))
      throw new AssertionError("parent in same DEX");
    if (load(vm, loader, "java.lang.String") != vm.classObject(STRING)) throw new AssertionError("platform");
    return facts;
  }

  private static void write(Vm vm, String name, byte[] bytes) throws Exception {
    try (var out = vm.storage.create(DIR + name)) { out.write(bytes); }
    vm.storage.mode(DIR + name, 0400);
  }

  private static void denied(Runnable load) {
    try { load.run(); throw new AssertionError("child JNI unexpectedly available"); }
    catch (Vm.Thrown failure) { if (!(failure.value instanceof UnsatisfiedLinkError)) throw failure; }
  }

  /** Real ARM64 dependency and constructor, JNI_OnLoad, RegisterNatives and a DEX callback. */
  private static void childJni(Path installed) throws Exception {
    byte[] plugin = Files.readAllBytes(Path.of("testapks/arm64-fixture/arm64-fixture.apk"));
    Vm vm = new Vm(List.of(), "check.client");
    try (var workers = vm.threads) {
      vm.network = vm.networkAllowed = false;
      vm.storage.directory(DIR.substring(0, DIR.length() - 1));
      String path = DIR + "child.apk";
      write(vm, "child.apk", plugin);
      write(vm, "copy.apk", plugin);
      String type = "dev.apksim.armprobe.Main";
      String init = "(" + STRING + STRING + STRING + LOADER + ")V";
      Obj first = vm.construct(DEX, init, path, null, path + "!/lib/arm64-v8a", vm.loaders.app());
      String owner = load(vm, first, type).descriptor();
      denied(() -> vm.natives.loadChild(owner, "sensor", false));
      vm.natives.enable(installed, GuestNatives.Mode.INTERPRET);
      vm.networkAllowed = true;
      denied(() -> vm.natives.loadChild(owner, "sensor", false));
      vm.networkAllowed = false;
      denied(() -> vm.natives.loadChild(owner, "/tmp/libsensor.so", true));
      denied(() -> vm.natives.loadChild(owner, path + "!/../lib/arm64-v8a/libsensor.so", true));
      vm.natives.loadChild(owner, "sensor", false);
      vm.natives.loadChild(owner, "sensor", false);
      if ((int) vm.callStatic(owner, "batch", "(I)I", 3) != 18) throw new AssertionError("child JNI");
      Obj other = vm.construct(DEX, init, path, null, path + "!/lib/arm64-v8a", vm.loaders.app());
      String second = load(vm, other, type).descriptor();
      denied(() -> vm.callStatic(second, "batch", "(I)I", 4));
      denied(() -> vm.natives.loadChild(second, "sensor", false));
      String copy = DIR + "copy.apk";
      Obj duplicate = vm.construct(DEX, init, copy, null, copy + "!/lib/arm64-v8a", vm.loaders.app());
      String third = load(vm, duplicate, type).descriptor();
      vm.natives.loadChild(third, "sensor", false);
      if ((int) vm.callStatic(third, "batch", "(I)I", 5) != 30) throw new AssertionError("separate JNI");

      // The DEX and the library search path can refer to different APKs. Searching the
      // latter must neither define its classes nor borrow a loaded library from the former.
      write(vm, "natives.apk", plugin);
      String libs = DIR + "natives.apk!/lib/arm64-v8a";
      write(vm, "broken.apk", new byte[]{0});
      Obj separate = vm.construct(DEX, init, path, null, DIR + "broken.apk!/lib/arm64-v8a:" + libs, vm.loaders.app());
      String find = "(" + STRING + ")" + STRING;
      if (!(libs + "/libsensor.so").equals(vm.call(separate, "findLibrary", find, "sensor")))
        throw new AssertionError("library archive independent of DEX path");
      if (vm.call(separate, "findLibrary", find, "missing") != null) throw new AssertionError("missing library");
      String fourth = load(vm, separate, type).descriptor();
      if (fourth.equals(owner) || vm.loaders.defining(fourth) != separate) throw new AssertionError("child identity");
      vm.natives.loadChild(fourth, "sensor", false);
      if ((int) vm.callStatic(fourth, "batch", "(I)I", 4) != 24) throw new AssertionError("independent dependency");

      // An in-memory loader has no DEX path to index. The APK on its library
      // path supplies the ELF member but must not contribute its DEX classes.
      try (var zip = new ZipFile(installed.toFile())) {
        ByteBuffer dex = ByteBuffer.wrap(zip.getInputStream(zip.getEntry("classes.dex")).readAllBytes());
        Obj memory = vm.construct(MEMORY, "([Ljava/nio/ByteBuffer;" + STRING + LOADER + ")V",
            new ByteBuffer[]{dex}, libs, vm.loaders.app());
        exercise(vm, memory);
        absent(vm, memory, type);
        if (!(libs + "/libsensor.so").equals(vm.call(memory, "findLibrary", find, "sensor")))
          throw new AssertionError("in-memory loader's library path");
        denied(() -> vm.natives.loadChild(load(vm, memory, FACTS).descriptor(), "sensor", false));
      }
      vm.natives.detach();
    }
  }

  public static void main(String[] args) throws Exception {
    Path fixture = Path.of("testapks/manifest-fixture/manifest-fixture.apk");
    byte[] dex;
    try (var zip = new ZipFile(fixture.toFile())) { dex = zip.getInputStream(zip.getEntry("classes.dex")).readAllBytes(); }
    Vm vm = new Vm(List.of(), "check.client");
    vm.network = false;
    vm.storage.directory(DIR.substring(0, DIR.length() - 1));
    write(vm, "lib.apk", Files.readAllBytes(fixture));
    write(vm, "lib.dex", dex);
    Obj scanner = vm.construct(GuestDexFile.TYPE, "(" + STRING + ")V", DIR + "lib.apk");
    var entries = (java.util.Enumeration<?>) vm.call(scanner, "entries", "()Ljava/util/Enumeration;");
    if (!java.util.Collections.list(entries).contains(FACTS)) throw new AssertionError("DexFile enumeration");
    absent(vm, vm.loaders.app(), FACTS);
    vm.call(scanner, "close", "()V");
    vm.call(scanner, "close", "()V");
    if (((GuestDexFile) scanner.data).cookie != null) throw new AssertionError("DexFile retained after close");
    Obj first = file(vm, DIR + "lib.apk", vm.loaders.app());
    Type one = exercise(vm, first);
    if (exercise(vm, file(vm, DIR + "lib.dex", null)) == one) throw new AssertionError("same class in two loaders");
    if (load(vm, file(vm, DIR + "lib.dex", first), FACTS) != one) throw new AssertionError("parent-first");
    Obj last = vm.construct("Ldalvik/system/DelegateLastClassLoader;", "(" + STRING + LOADER + ")V", DIR + "lib.apk", first);
    if (exercise(vm, last) == one) throw new AssertionError("delegate-last");
    absent(vm, vm.loaders.app(), FACTS);
    for (ByteBuffer buffer : List.of(ByteBuffer.allocate(dex.length + 4), ByteBuffer.allocateDirect(dex.length + 4))) {
      buffer.position(4).put(dex).flip().position(4);
      Obj loader = memory(vm, buffer);
      if (buffer.position() != 4) throw new AssertionError("moved caller's position");
      buffer.put(4, (byte) 0);
      exercise(vm, loader);
    }
    dex[dex.length - 1] ^= 1;
    absent(vm, memory(vm, ByteBuffer.wrap(dex)), FACTS);
    write(vm, "bad.dex", dex);
    try { vm.construct(GuestDexFile.TYPE, "(" + STRING + ")V", DIR + "bad.dex"); throw new AssertionError("bad checksum"); }
    catch (Vm.Thrown t) { if (!(t.value instanceof java.io.IOException)) throw t; }
    exercise(vm, file(vm, DIR + "bad.dex:" + DIR + "lib.dex", vm.loaders.app()));
    write(vm, "libexample.so", new byte[]{1});
    Obj child = vm.construct(DEX, "(" + STRING + STRING + STRING + LOADER + ")V", DIR + "lib.apk", null, DIR, vm.loaders.app());
    if (!(DIR + "libexample.so").equals(vm.call(child, "findLibrary", "(" + STRING + ")" + STRING, "example")))
      throw new AssertionError("guest library path");
    if (vm.call(first, "findLibrary", "(" + STRING + ")" + STRING, "example") != null)
      throw new AssertionError("another loader's library");
    GuestPathList path = (GuestPathList) vm.loaders.pathList(vm.loaders.app()).data;
    Object[] before = (Object[]) path.get("dexElements");
    GuestPathList plugin = (GuestPathList) vm.loaders.pathList(first).data;
    path.set(vm, (Object[]) plugin.get("dexElements"));
    Type added = load(vm, vm.loaders.app(), FACTS);
    if (added == one) throw new AssertionError("merged path kept child class");
    path.set(vm, before);
    if (load(vm, vm.loaders.app(), FACTS) != added) throw new AssertionError("unlinked a loaded class");
    vm.storage.mode(DIR + "lib.dex", 0600);
    try { file(vm, DIR + "lib.dex", null); throw new AssertionError("writable DEX"); }
    catch (Vm.Thrown t) { if (!(t.value instanceof SecurityException)) throw t; }
    childJni(fixture);
    System.out.println("GuestDexTest: passed");
  }
}
