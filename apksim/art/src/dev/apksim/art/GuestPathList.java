package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.net.URL;
import java.util.*;

/** The path elements seen by MultiDex and SplitCompat. Replacing the app's array changes
 * resolution for future definitions only. Code already linked in either loader keeps its identity. */
final class GuestPathList implements Bridge.Internal, Vm.Data {
  static final String TYPE = "Ldalvik/system/DexPathList;", ELEMENT = "Ldalvik/system/DexPathList$Element;";
  private record Element(GuestDex code, String path) implements Bridge.Internal, Vm.Data {
    @Override public String toString() { return path; }
  }

  private final boolean app;
  private volatile Object[] elements;
  final List<Obj> directories = new ArrayList<>();

  GuestPathList(Vm vm, boolean app, GuestDex code, String libraries) {
    this.app = app;
    if (app || code != null) {
      Obj element = new Obj(ELEMENT);
      element.data = new Element(code, app ? vm.framework.context.sourceDir() : code.toString());
      elements = new Object[]{element};
    } else elements = new Object[0];
    vm.registerArray(elements, "[" + ELEMENT);
    if (app) {
      String abi = vm.natives.abi();
      directories.add(vm.storage.file("/data/app/" + vm.framework.context.pkg + "/lib/" + (abi.equals("arm64-v8a") ? "arm64" : abi)));
    } else if (libraries != null) for (String dir : libraries.split(":")) if (!dir.isEmpty()) directories.add(vm.storage.file(dir));
  }

  Object get(String name) {
    return switch (name) {
      case "dexElements" -> elements;
      case "nativeLibraryDirectories" -> directories;
      default -> throw new Vm.Thrown(new NoSuchFieldError(name));
    };
  }

  synchronized void set(Vm vm, Object[] path) {
    if (!app) throw new Vm.Thrown(new UnsupportedOperationException("changing a child loader's path"));
    List<DexLinks> links = new ArrayList<>();
    Set<GuestDex> visited = Collections.newSetFromMap(new IdentityHashMap<>());
    for (Object item : path) {
      if (!(item instanceof Obj o && o.data instanceof Element element))
        throw new Vm.Thrown(new IllegalArgumentException("invalid path element"));
      if (!visited.add(element.code)) continue;
      if (element.code == null) vm.addOriginalPath(links);
      else for (var file : element.code.input.files) links.add(new DexLinks(vm, file));
    }
    vm.replacePath(links);
    elements = path;
  }

  void resources(Vm vm, String name, List<URL> out) throws IOException {
    for (Object item : elements) {
      if (!(item instanceof Obj o && o.data instanceof Element element)) continue;
      if (element.code == null) {
        vm.loaders.apkResources(name, out);
      } else element.code.resources(vm, name, out);
    }
  }

  @Override public String toString() { return "DexPathList" + Arrays.toString(elements); }
}
