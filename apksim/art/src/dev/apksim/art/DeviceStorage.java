package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.os.Environment's folders and StatFs: the partitions of a phone with room left. ARM64 statfs() reports the same numbers. */
final class DeviceStorage {
  static final String ENVIRONMENT = "Landroid/os/Environment;", STATS = "Landroid/os/StatFs;";
  static final long BLOCK = 4096, BLOCKS = 16L << 20;
  private static final String FILE = ")Ljava/io/File;";

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(ENVIRONMENT)) return switch (method) {
      case "getDataDirectory(" + FILE -> vm.storage.file("/data");
      case "getRootDirectory(" + FILE -> vm.storage.file("/system");
      case "getStorageDirectory(" + FILE -> vm.storage.file("/storage");
      case "getDownloadCacheDirectory(" + FILE -> vm.storage.file("/data/cache");
      case "getExternalStorageState(Ljava/io/File;)Ljava/lang/String;", "getStorageState(Ljava/io/File;)Ljava/lang/String;" ->
          shared(vm.storage.pathOf(a[0])) ? "mounted" : "unknown";
      case "isExternalStorageEmulated(Ljava/io/File;)Z" -> check(vm.storage.pathOf(a[0]), 1);
      case "isExternalStorageRemovable(Ljava/io/File;)Z", "isExternalStorageLegacy(Ljava/io/File;)Z" -> check(vm.storage.pathOf(a[0]), 0);
      default -> Platform.MISSING;
    };
    switch (method) {
      case "<init>(Ljava/lang/String;)V", "restat(Ljava/lang/String;)V" -> {
        if (a[0] == null || vm.storage.info((String) a[0]) == null)
          throw new Vm.Thrown(new IllegalArgumentException("Invalid path: " + a[0]));
        self.data = vm.storage.freeBlocks(); // StatFs holds a snapshot until restat succeeds.
        return null;
      }
      case "getBlockSize()I", "getBlockSizeLong()J" -> { return number(method, BLOCK); }
      case "getBlockCount()I", "getBlockCountLong()J" -> { return number(method, BLOCKS); }
      case "getFreeBlocks()I", "getFreeBlocksLong()J", "getAvailableBlocks()I", "getAvailableBlocksLong()J" -> { return number(method, (long) self.data); }
      case "getFreeBytes()J", "getAvailableBytes()J" -> { return (long) self.data * BLOCK; }
      case "getTotalBytes()J" -> { return BLOCKS * BLOCK; }
      default -> { return Platform.MISSING; }
    }
  }

  private static Object number(String method, long value) { return method.endsWith("I") ? (Object) (int) value : (Object) value; }
  private static boolean shared(String path) { return (path + "/").startsWith("/storage/emulated/0/"); }
  private static Object check(String path, int answer) {
    if (!shared(path)) throw new Vm.Thrown(new IllegalArgumentException("Failed to find storage device at " + path));
    return answer;
  }
}
