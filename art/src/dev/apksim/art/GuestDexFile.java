package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.util.*;

/** dalvik.system.DexFile opened directly. Enumeration does not define or initialize any class.
 * Closing an unused file releases its data. A defining loader keeps its opened code. */
final class GuestDexFile implements Bridge.Internal {
  static final String TYPE = "Ldalvik/system/DexFile;";
  private final String path;
  private GuestDex.Input input;
  private final Map<Obj, GuestDex> loaders = new IdentityHashMap<>();
  private boolean defined; // in the app's own loader
  Obj cookie = new Obj("Ljava/lang/Object;");

  private GuestDexFile(Vm vm, Object source) throws IOException {
    path = source instanceof String text ? text : vm.storage.pathOf(source);
    input = new GuestDex.Input(vm, path, true);
  }

  static Object invoke(Vm vm, Obj self, String key, Object[] a) throws IOException {
    if (key.startsWith("<init>(")) {
      self.data = new GuestDexFile(vm, a[0]);
      return null;
    }
    if (key.startsWith("loadDex(")) {
      Obj file = new Obj(TYPE);
      file.data = new GuestDexFile(vm, a[0]);
      return file;
    }
    if (self == null) throw Framework.unsupported(TYPE, key);
    GuestDexFile file = (GuestDexFile) self.data;
    return file.call(vm, key, a);
  }

  private synchronized Object call(Vm vm, String key, Object[] a) {
    switch (key) {
      case "getName()Ljava/lang/String;", "toString()Ljava/lang/String;": return path;
      case "close()V":
        if (loaders.isEmpty() && !defined) { input = null; cookie = null; }
        return null;
      case "entries()Ljava/util/Enumeration;":
        if (input == null) throw new Vm.Thrown(new IllegalStateException("DexFile closed"));
        Set<String> names = new LinkedHashSet<>();
        for (var file : input.files) for (int i = 0; i < file.classDefsSize; i++)
          names.add(vm.binaryName(file.className(i)));
        return Collections.enumeration(names);
      case "loadClass(Ljava/lang/String;Ljava/lang/ClassLoader;)Ljava/lang/Class;":
        if (input == null || !(a[1] instanceof Obj loader)) return null;
        String name = ((String) a[0]).replace('.', '/');
        if (input.files.stream().noneMatch(f -> f.classDefIndex(name) >= 0)) return null;
        if (loader == vm.loaders.app() && (defined || loaders.isEmpty() && vm.loaders.define(input))) {
          defined = true;
          return vm.classObject("L" + name + ";");
        }
        GuestDex dex = loaders.computeIfAbsent(loader, l -> vm.loaders.attach(l, input));
        String type = dex.local("L" + name + ";");
        return type == null ? null : vm.classObject(type);
      default: throw Framework.unsupported(TYPE, key);
    }
  }
}
