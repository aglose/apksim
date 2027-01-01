package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.file.InvalidPathException;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

/**
 * AndroidX Test Storage in ART instrumentation runs. Answers the five androidx.test.services.storage
 * content authorities in-process: files under --test-outputs DIR (default: cache/test-outputs in the state folder),
 * and the instrumentation's effective arguments under testargs.
 */
final class TestStorageProvider {
  private static final Map<String, String> FOLDERS = Map.of(
      "androidx.test.services.storage.outputfiles", "test_outputfiles",
      "androidx.test.services.storage.runfiles", "test_runfiles",
      "androidx.test.services.storage._internal_use_files", "internal_use",
      "androidx.test.services.storage.properties", "internal_use");
  private static final String TEST_ARGS = "androidx.test.services.storage.testargs";
  private static final String S = "Ljava/lang/String;";

  private TestStorageProvider() {}

  static boolean handles(Vm vm, String authority) {
    return vm.instrumentation != null && authority != null
        && (FOLDERS.containsKey(authority) || TEST_ARGS.equals(authority));
  }

  static Path root(Vm vm) {
    Path dir = vm.instrumentation != null ? vm.instrumentation.testOutputs : null;
    if (dir != null) return dir;
    String state = System.getProperty("apksim.state", System.getProperty("java.io.tmpdir"));
    return Path.of(state, "cache", "test-outputs");
  }

  static Obj provider(Vm vm, String authority) {
    Obj out = new Obj(Providers.PROVIDER);
    out.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        int open = key.indexOf('(');
        String name = open < 0 ? key : key.substring(0, open);
        return switch (name) {
          case "openFile", "openAssetFile", "openTypedAssetFile", "query",
              "getType", "insert", "delete", "update", "shutdown" -> true;
          default -> false;
        };
      }

      @Override public Object call(Vm guest, String key, Object[] words) {
        String name = key.substring(0, key.indexOf('('));
        return switch (name) {
          case "openFile" -> openFile(guest, (Obj) words[1], (String) words[2]);
          case "openAssetFile" -> Descriptors.asset(openFile(guest, (Obj) words[1], (String) words[2]), 0, -1);
          case "openTypedAssetFile" -> Descriptors.asset(openFile(guest, (Obj) words[1], "r"), 0, -1);
          case "query" -> query(guest, (Obj) words[1]);
          case "getType", "insert", "shutdown" -> null;
          case "delete", "update" -> 0;
          default -> throw new UnsupportedOperationException(key);
        };
      }
    };
    return out;
  }

  private static Obj openFile(Vm vm, Obj uriPeer, String mode) {
    GuestUri uri = GuestUri.of(uriPeer);
    String folder = FOLDERS.get(uri.authority());
    if (folder == null) throw new Vm.Thrown(new FileNotFoundException(uri.text()));
    String raw = uri.path();
    String rel = raw == null ? "" : raw.replaceFirst("^/+", "");
    int parsed = Descriptors.parse(mode);
    try {
      // Checked before it is a Path: Windows takes a backslash for a separator.
      if (rel.isBlank() || rel.endsWith("/") || rel.contains("\\")) throw new IOException("invalid test storage name");
      // Windows cannot store the colon in JUnit names like adds[0: 1, 2]. Escape literal
      // %3A (either case) and %25 first so distinct guest names stay distinct.
      if (java.io.File.separatorChar == '\\')
        rel = rel.replaceAll("%(?=25|3[aA])", "%25").replace(":", "%3A");
      Path path = Path.of("googletest", folder).resolve(rel);
      if (!TestFiles.named(path.getFileName().toString())) throw new IOException("invalid test storage name");
      Path parent = TestFiles.directory(root(vm), path.getParent(), !mode.equals("r"));
      return Descriptors.openHostFile(vm, parent.resolve(path.getFileName()), parsed);
    } catch (IOException | InvalidPathException e) {
      throw new Vm.Thrown(new FileNotFoundException(uri.text() + ": " + e.getMessage()));
    }
  }

  private static Obj query(Vm vm, Obj uriPeer) {
    GuestUri uri = GuestUri.of(uriPeer);
    if (!TEST_ARGS.equals(uri.authority())) {
      Object[] cols = (Object[]) Interpreter.newArray(vm, "[" + S, 4);
      cols[0] = "name";
      cols[1] = "type";
      cols[2] = "size";
      cols[3] = "_data";
      return vm.construct("Landroid/database/MatrixCursor;", "([" + S + ")V", (Object) cols);
    }
    Object[] cols = (Object[]) Interpreter.newArray(vm, "[" + S, 2);
    cols[0] = "name";
    cols[1] = "value";
    Obj cursor = vm.construct("Landroid/database/MatrixCursor;", "([" + S + ")V", (Object) cols);
    List<String> segments = uri.segments();
    String only = segments.isEmpty() ? null : segments.get(segments.size() - 1);
    Map<String, Object> args = vm.instrumentation.argumentMap();
    for (var entry : args.entrySet()) {
      String key = entry.getKey();
      if (only != null && !only.equals(key)) continue;
      Object[] row = (Object[]) Interpreter.newArray(vm, "[Ljava/lang/Object;", 2);
      row[0] = key;
      row[1] = String.valueOf(entry.getValue());
      vm.call(cursor, "addRow", "([Ljava/lang/Object;)V", (Object) row);
    }
    return cursor;
  }
}
