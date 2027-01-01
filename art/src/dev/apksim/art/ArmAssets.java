package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.util.HashMap;
import java.util.Map;

/** AAsset buffers live in the guest address space until AAsset_close. */
final class ArmAssets {
  private final ArmRuntime rt;
  private final Map<Long, Integer> open = new HashMap<>();
  private final Map<Long, Integer> positions = new HashMap<>();
  private record Source(Vm.Obj manager, String path) {}
  private final Map<Long, Source> sources = new HashMap<>();
  // Each configuration context can own its own manager. Keep it alive while an asset is open.
  private final Map<Long, WeakReference<Vm.Obj>> managers = new HashMap<>();

  ArmAssets(ArmRuntime rt) { this.rt = rt; }

  private Vm.Obj peer(long manager) {
    WeakReference<Vm.Obj> ref = managers.get(manager);
    return ref == null ? null : ref.get();
  }

  synchronized int[] configuration(long manager) {
    Vm.Obj peer = peer(manager);
    return peer == null ? null : ArtConfiguration.snapshot(rt.vm, peer);
  }

  synchronized boolean isStored(long asset) {
    Source source = sources.get(asset);
    if (source == null) return false;
    try {
      Object afd = rt.vm.call(source.manager, "openFd", "(Ljava/lang/String;)Landroid/content/res/AssetFileDescriptor;", source.path);
      if (afd != null) rt.vm.call(afd, "close", "()V");
      return afd != null;
    } catch (Vm.Thrown e) {
      return false;
    }
  }

  synchronized long call(String name, long[] x, ArmRuntime.State state) {
    ArmMemory mem = rt.mem;
    long a = x[0];
    if (name.equals("AAssetManager_fromJava")) {
      if (a != state.env || !(state.refs.ref(x[1]) instanceof Vm.Obj o)
          || !o.type.equals("Landroid/content/res/AssetManager;")) return 0;
      long existing = 0;
      for (var it = managers.entrySet().iterator(); it.hasNext();) {
        var entry = it.next();
        Vm.Obj manager = entry.getValue().get();
        if (manager == o) existing = entry.getKey();
        if (manager == null) {
          mem.free(entry.getKey());
          it.remove();
        }
      }
      if (existing != 0) return existing;
      long handle = mem.allocate(8);
      managers.put(handle, new WeakReference<>(o));
      return handle;
    }
    if (name.equals("AAssetManager_open")) {
      Vm.Obj peer = peer(a);
      if (peer == null || open.size() >= 1024) return 0;
      String path = mem.string(x[1], 4096);
      try (InputStream in = (InputStream) rt.vm.call(peer, "open", "(Ljava/lang/String;)Ljava/io/InputStream;", path)) {
        byte[] bytes = in.readAllBytes();
        long addr = mem.allocateAligned(Math.max(1, bytes.length), bytes.length < ArmMemory.PAGE ? 16 : ArmMemory.PAGE);
        mem.put(addr, bytes);
        open.put(addr, bytes.length);
        sources.put(addr, new Source(peer, path));
        return addr;
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof IOException)) throw e;
        return 0;
      } catch (IOException e) { return 0; }
    }
    Integer length = open.get(a);
    if (length == null) throw new IllegalArgumentException("invalid ARM64 asset");
    return switch (name) {
      case "AAsset_getLength", "AAsset_getLength64" -> length;
      case "AAsset_getBuffer" -> a;
      case "AAsset_isAllocated" -> 1;
      case "AAsset_read" -> {
        int at = positions.getOrDefault(a, 0), n = (int) Math.min(x[2], length - at);
        if (n > 0) mem.copy(x[1], a + at, n);
        positions.put(a, at + Math.max(0, n));
        yield n;
      }
      case "AAsset_seek", "AAsset_seek64" -> {
        long to = x[1] + (switch ((int) x[2]) { case 0 -> 0; case 1 -> positions.getOrDefault(a, 0); case 2 -> length; default -> Long.MIN_VALUE / 2; });
        if (to < 0 || to > length) yield -1;
        positions.put(a, (int) to);
        yield to;
      }
      case "AAsset_getRemainingLength", "AAsset_getRemainingLength64" -> length - positions.getOrDefault(a, 0);
      case "AAsset_close" -> { open.remove(a); positions.remove(a); sources.remove(a); mem.free(a); yield 0; }
      default -> throw new UnsupportedOperationException("ARM64 asset " + name);
    };
  }

  /** The files, not the folders, in a folder, and an empty name behind them. */
  synchronized java.util.ArrayDeque<String> files(long of, String folder) {
    Vm.Obj peer = peer(of);
    if (peer == null) throw new IllegalArgumentException("invalid ARM64 asset manager");
    var files = new java.util.ArrayDeque<String>();
    for (String name : names(peer, folder)) if (names(peer, folder.isEmpty() ? name : folder + "/" + name).length == 0) files.add(name);
    files.add("");
    return files;
  }

  private String[] names(Vm.Obj peer, String folder) {
    Object[] names = (Object[]) rt.vm.call(peer, "list", "(Ljava/lang/String;)[Ljava/lang/String;", folder);
    return names == null ? new String[0] : java.util.Arrays.copyOf(names, names.length, String[].class);
  }
}
