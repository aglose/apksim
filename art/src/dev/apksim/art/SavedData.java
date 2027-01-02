package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.*;

/**
 * What an app keeps, saved in a folder and given to a later launch: `data save DIR` and `--data-from DIR`, as on the
 * default engine. The folder holds the image that a data slot is (DataSlot) and a file about it. The two engines keep an
 * app's files differently, so neither takes the other's folder.
 *
 * The Mac sandbox lets a control client's files be written by name only, so both are made here under the names it has:
 * there is no folder beside DIR that takes its place at the end.
 */
final class SavedData {
  static final String ABOUT = "apksim-data.json", IMAGE = "apksim-data.bin";
  private static final String USAGE = "error: usage: data save DIR [replace] (%20 for a space in DIR)";

  private SavedData() {}

  /** On the main thread, so that the app writes nothing from it meanwhile. */
  static String command(Vm vm, String arg) {
    String[] a = arg.strip().split("\\s+");
    if (a[0].equals("backup")) return "error: data backup is not supported by the art engine";
    boolean replace = a.length == 3 && a[2].equals("replace");
    if (!a[0].equals("save") || a.length != 2 && !replace) return USAGE;
    if (vm.processes != null) return "error: data: not with --processes declared";
    Path to = Standby.path(plain(a[1])).normalize(), image = to.resolve(IMAGE), about = to.resolve(ABOUT);
    try {
      if (Files.exists(to, LinkOption.NOFOLLOW_LINKS)) {
        if (!replace) return "error: data: " + to + " exists (`data save DIR replace` writes over saved data)";
        if (!Files.isRegularFile(image) || !Files.isRegularFile(about)) return "error: data: " + to + " is not saved data, so it is not replaced";
        try (var in = Files.list(to)) {
          Path other = in.filter(p -> !p.getFileName().toString().matches("apksim-data[.](json|bin)([.]apksim-tmp)?|[.]DS_Store")).findFirst().orElse(null);
          if (other != null) return "error: data: " + to + " has " + other.getFileName() + " too, which is not saved data, so it is not replaced";
        }
      } else {
        Files.createDirectories(to.getParent());
        // Its owner's alone: sign-in tokens and AndroidKeyStore keys are in it.
        if (FileSystems.getDefault().supportedFileAttributeViews().contains("posix"))
          Files.createDirectory(to, PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")));
        else Files.createDirectory(to);
      }
      vm.framework.context.savePreferences();
      Path written = to.resolve(IMAGE + ".apksim-tmp"), said = to.resolve(ABOUT + ".apksim-tmp");
      try {
        try (OutputStream out = new BufferedOutputStream(Files.newOutputStream(written))) { DataSlot.copy(vm, out); }
        Map<String, Object> facts = new LinkedHashMap<>();
        facts.put("package", vm.framework.context.pkg);
        facts.put("engine", "art");
        facts.put("savedAt", java.time.Instant.now().toString());
        facts.put("versionCode", vm.framework.manifest.longVersionCode());
        facts.put("permissions", new ArrayList<>(new TreeSet<>(vm.framework.context.permissions.held())));
        Files.writeString(said, BrowserJson.write(facts) + "\n");
        Files.move(written, image, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        Files.move(said, about, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        facts.put("path", to.toString());
        facts.put("bytes", Files.size(image));
        return BrowserJson.write(facts);
      } finally {
        Files.deleteIfExists(written);
        Files.deleteIfExists(said);
        if (Files.notExists(image)) Files.deleteIfExists(to); // made for this save, which failed
      }
    } catch (IOException | Database.Error e) {
      return "error: data: " + e;
    }
  }

  /** What `--data-from DIR` names, read before the slot is emptied for it. Another app's data ends the launch. */
  static Map<String, Object> about(Path dir, String pkg, long version) throws IOException {
    String from = "--data-from " + dir;
    Map<String, Object> facts;
    try { facts = BrowserJson.parseObject(Files.readString(dir.resolve(ABOUT))); }
    catch (NoSuchFileException e) { throw new IOException(from + ": no " + ABOUT + " there, so it is not what `data save` writes"); }
    if (facts == null || !(facts.get("package") instanceof String of)) throw new IOException(from + ": cannot read " + ABOUT);
    if (!"art".equals(facts.get("engine"))) throw new IOException(from + " was saved by the default engine, and is for that one");
    if (!of.equals(pkg)) throw new IOException(from + " is the data of " + of + ", not of " + pkg);
    long saved = facts.get("versionCode") instanceof Number n ? n.longValue() : version;
    if (saved != version)
      System.err.println("[apksim] --data-from: saved by versionCode " + saved + "; this app is " + version
          + (saved > version ? ", which is older: a device refuses to go back like this" : ""));
    return facts;
  }

  /** Into the empty storage of a launch, before the app starts. */
  static void take(Vm vm, Path dir) throws IOException {
    try (InputStream in = new BufferedInputStream(Files.newInputStream(dir.resolve(IMAGE)))) { DataSlot.read(vm, in); }
    vm.framework.context.preferenceFiles = true;
  }

  /** The saved runtime permissions, which no slot keeps: again when the app restarts itself. */
  static void grant(Vm vm, Map<String, Object> about) {
    if (about.get("permissions") instanceof List<?> names)
      vm.framework.context.permissions.hold(names.stream().map(String::valueOf).toList());
  }

  /** `%20` for a space, which ends a word of a command. A `%` with no two digits of hex after it is itself. */
  private static String plain(String word) {
    if (word.indexOf('%') < 0) return word;
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    byte[] b = word.getBytes(StandardCharsets.UTF_8);
    for (int i = 0; i < b.length; i++) {
      int high = i + 2 < b.length && b[i] == '%' ? Character.digit(b[i + 1], 16) : -1, low = high < 0 ? -1 : Character.digit(b[i + 2], 16);
      if (low < 0) out.write(b[i]);
      else { out.write(high << 4 | low); i += 2; }
    }
    return out.toString(StandardCharsets.UTF_8);
  }
}
