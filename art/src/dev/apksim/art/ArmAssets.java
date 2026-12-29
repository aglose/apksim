package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;

/** AAsset buffers live in the guest address space until AAsset_close. */
final class ArmAssets {
  private final ArmRuntime rt;
  private final Map<Long, Integer> open = new HashMap<>();
  private final Map<Long, Integer> positions = new HashMap<>();
  private final Map<Long, String> paths = new HashMap<>();
  private long manager;
  private Vm.Obj peer;

  ArmAssets(ArmRuntime rt) { this.rt = rt; }

  synchronized boolean isStored(long asset) {
    String path = paths.get(asset);
    if (path == null || peer == null) return false;
    try {
      Object afd = rt.vm.call(peer, "openFd", "(Ljava/lang/String;)Landroid/content/res/AssetFileDescriptor;", path);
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
      if (peer == null) {
        manager = mem.allocate(8);
        peer = o;
      }
      return manager;
    }
    if (name.equals("AAssetManager_open")) {
      if (a == 0 || a != manager || open.size() >= 1024) return 0;
      String path = mem.string(x[1], 4096);
      try (InputStream in = (InputStream) rt.vm.call(peer, "open", "(Ljava/lang/String;)Ljava/io/InputStream;", path)) {
        byte[] bytes = in.readAllBytes();
        long addr = mem.allocateAligned(Math.max(1, bytes.length), bytes.length < ArmMemory.PAGE ? 16 : ArmMemory.PAGE);
        mem.put(addr, bytes);
        open.put(addr, bytes.length);
        paths.put(addr, path);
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
      case "AAsset_close" -> { open.remove(a); positions.remove(a); paths.remove(a); mem.free(a); yield 0; }
      default -> throw new UnsupportedOperationException("ARM64 asset " + name);
    };
  }

  /** The files, not the folders, in a folder, and an empty name behind them. */
  synchronized java.util.ArrayDeque<String> files(long of, String folder) {
    if (of == 0 || of != manager) throw new IllegalArgumentException("invalid ARM64 asset manager");
    var files = new java.util.ArrayDeque<String>();
    for (String name : names(folder)) if (names(folder.isEmpty() ? name : folder + "/" + name).length == 0) files.add(name);
    files.add("");
    return files;
  }

  private String[] names(String folder) {
    Object[] names = (Object[]) rt.vm.call(peer, "list", "(Ljava/lang/String;)[Ljava/lang/String;", folder);
    return names == null ? new String[0] : java.util.Arrays.copyOf(names, names.length, String[].class);
  }
}
