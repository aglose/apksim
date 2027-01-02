package dev.apksim;

import android.app.Application;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * What an app keeps, saved in a folder and given to a later launch: `data save DIR` and {@code --data-from DIR}
 * (-Dapksim.dataFrom). Get an app to a state once (signed in, set up), save it, and start any number of launches there.
 *
 * <p>The folder holds the slot (`data`), what the device keeps beside it (`device`: /sdcard, Settings, Health Connect,
 * see {@link SlotDevice}) and {@value #ABOUT}, with the app's version and the runtime permissions it had. The slot is
 * cloned as the flight recorder's checkpoints clone it ({@link FlightRecorder#cloneSlot}): each open database as of one
 * commit. `data backup DIR` keeps of that only what Android's auto backup would take ({@link Backups}), and the launch is
 * then a new phone that the app was restored on. The launch starts on a copy, in the slot it would have had, emptied first as {@code --fresh} does.
 */
final class SavedData {
  static final String ABOUT = "apksim-data.json";
  private static final String USAGE = "error: usage: data save DIR [replace] | data backup DIR [cloud|d2d] [replace] (%20 for a space in DIR)";

  private SavedData() {}

  // ---------------------------------------------------------------------------------------------- saving

  /** `data save DIR [replace]`, on the main thread, so that the app writes nothing from it meanwhile. */
  static String command(Application app, String[] a) {
    List<String> options = new ArrayList<>(List.of(a).subList(Math.min(3, a.length), a.length));
    boolean backup = a.length > 1 && a[1].equals("backup");
    boolean replace = options.remove("replace");
    boolean transfer = backup && options.remove("d2d");
    if (backup && !transfer) options.remove("cloud");
    if (a.length < 3 || !backup && !a[1].equals("save") || !options.isEmpty()) return Answers.failed(USAGE);
    Path to = Storage.absolute(plain(a[2])).normalize();
    Path slot = Host.dataDir();
    if (slot == null) return Answers.failed("error: data: the app has no data folder yet");
    if (AppProcesses.other()) return Answers.failed("error: data: ask the app's default process");
    if (Files.exists(to, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
      if (!replace) return Answers.failed("error: data: " + to + " exists (`data save DIR replace` writes over saved data)");
      if (!Files.isRegularFile(to.resolve(ABOUT))) return Answers.failed("error: data: " + to + " is not saved data, so it is not replaced");
      try (Stream<Path> in = Files.list(to)) {
        Path other = in.filter(p -> !List.of(ABOUT, "data", "device", ".DS_Store").contains(p.getFileName().toString())).findFirst().orElse(null);
        if (other != null) return Answers.failed("error: data: " + to + " has " + other.getFileName() + " too, which is not saved data, so it is not replaced");
      } catch (IOException e) {
        return Answers.failed("error: data: " + e);
      }
    }
    if (to.startsWith(slot) || to.startsWith(SlotDevice.dirFor(slot))) {
      return Answers.failed("error: data: " + to + " is in the app's own data");
    }
    // Written beside it first, so a save that fails leaves what was there.
    Path beside = null;
    try {
      if (Files.exists(to)) to = to.toRealPath();  // a link's target is what is replaced
      beside = to.resolveSibling(to.getFileName() + Storage.tmpTag());
      List<String> notes = new ArrayList<>();
      writePreferences();
      Files.createDirectories(to.getParent());
      // Its owner's alone: sign-in tokens and AndroidKeyStore keys are in it.
      if (java.nio.file.FileSystems.getDefault().supportedFileAttributeViews().contains("posix")) {
        Files.createDirectory(beside, PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")));
      } else {
        Files.createDirectory(beside);
      }
      for (int tries = 1; ; tries++) {
        FlightRecorder.cloneSlot(slot, beside.resolve("data"), beside.resolve("device"), notes);
        // A file that goes while `cp` walks the folder (a cache's, a temporary one) fails it, and the copy made
        // instead has none of the databases that are open: tried again, and never passed off as the app's data.
        String gone = notes.stream().filter(n -> n.contains(FlightRecorder.LEFT_OUT)).findFirst().orElse(null);
        if (gone == null) break;
        if (tries == 3) return Answers.failed("error: data: not saved, " + gone);
        notes.clear();
        Storage.deleteTree(beside.resolve("data"));
        Storage.deleteTree(beside.resolve("device"));
      }
      Files.deleteIfExists(beside.resolve("data").resolve(".lock"));
      if (AppProcesses.anyOther()) notes.add("the app's other processes were running, and may have been writing");
      JSONObject about = about(app);
      if (backup) {
        int left;
        try {
          left = keepOnly(app, !transfer, slot, beside, notes);
        } catch (Backups.Disabled e) {
          return Answers.failed("error: data: nothing is backed up: " + e.getMessage());
        }
        about.remove("permissions");  // a new phone asks again
        about.put("backup", transfer ? "d2d" : "cloud").put("rules", Backups.rules(app)).put("notTaken", left);
      }
      Files.writeString(beside.resolve(ABOUT), about.toString(2) + "\n");
      long[] size = size(beside);
      Path old = to.resolveSibling(to.getFileName() + ".old" + Storage.tmpTag());
      boolean replaced = Files.exists(to);
      if (replaced) Files.move(to, old);
      try {
        Files.move(beside, to, StandardCopyOption.ATOMIC_MOVE);
      } catch (IOException e) {
        if (replaced) Files.move(old, to);
        throw e;
      }
      if (replaced) Storage.deleteTree(old);
      about.put("path", to.toString()).put("files", size[0]).put("bytes", size[1]);
      if (!notes.isEmpty()) about.put("notes", new JSONArray(notes));
      return about.toString();
    } catch (IOException | JSONException | RuntimeException e) {
      return Answers.failed("error: data: " + e);
    } finally {
      if (beside != null && Files.exists(beside)) Storage.deleteTree(beside);
    }
  }

  /**
   * Puts in DIR what a backup takes, in place of the copy of everything: the app's data, its device protected storage and
   * its own external files. Answers how many of the app's files are not in it.
   */
  private static int keepOnly(Application app, boolean cloud, Path slot, Path dir, List<String> notes) throws Backups.Disabled, IOException {
    Path all = dir.resolve("all"), data = dir.resolve("data"), device = dir.resolve("device");
    Path realSlot = slot.toRealPath(), beside = SlotDevice.dirFor(realSlot), sdcard = beside.resolve("sdcard"), locked = beside.resolve(DEVICE_PROTECTED);
    Files.createDirectory(all);
    Files.move(data, all.resolve("data"));
    if (Files.isDirectory(device)) Files.move(device, all.resolve("device"));
    Files.createDirectory(data);
    Backups.run(app, cloud, f -> {
      Path real = f.toRealPath();
      String name;
      if (real.startsWith(realSlot)) {
        String in = realSlot.relativize(real).toString();
        if (notTheApps(in)) return 0;
        name = "data/" + in;
      } else if (real.startsWith(locked)) {
        name = "device/" + DEVICE_PROTECTED + "/" + locked.relativize(real);
      } else {
        Path shown = real.startsWith(sdcard) ? sdcard.relativize(real)
            : f.startsWith(DevicePaths.ROOT) ? Path.of(DevicePaths.ROOT).relativize(f) : null;
        if (shown == null) return 0;
        name = "device/sdcard/" + shown;
      }
      if (name.endsWith("-shm")) return 0;  // made again from the -wal
      Path to = dir.resolve(name), copy = all.resolve(name);
      Files.createDirectories(to.getParent());
      String of = name.replaceFirst("-(wal|journal)$", "");
      if (!of.equals(name)) {  // a log comes with its database, as it was when that was copied
        Path live = real.resolveSibling(Path.of(of).getFileName().toString());
        if (FlightRecorder.sqlite(all.resolve(of))) return 0;
        if (Files.isRegularFile(live) && !Files.exists(all.resolve(of))) {
          Path probe = all.resolve("probe");
          FlightRecorder.cloneTree(live, probe, List.of(live), notes);
          boolean database = FlightRecorder.sqlite(probe);
          Files.deleteIfExists(probe);
          if (database) return 0;
        }
      }
      // No live file is opened here, as closing one that is a database would drop the app's locks. What is as it was comes from the copy, a database
      // with the log that it had then. What the agent wrote since, for this backup, is copied from its place, a database as of one commit again.
      for (String log : List.of("-wal", "-journal")) Files.deleteIfExists(to.resolveSibling(to.getFileName() + log));
      if (changed(real, copy)) {
        Files.deleteIfExists(to);  // taken before, in this backup: the last one counts, as in a device's archive
        FlightRecorder.cloneFile(real, to, notes);
        return withLogs(to);
      }
      Files.copy(copy, to, StandardCopyOption.REPLACE_EXISTING);
      for (String log : FlightRecorder.sqlite(copy) ? List.of("-wal", "-journal") : List.<String>of()) {
        Path with = copy.resolveSibling(copy.getFileName() + log);
        if (Files.isRegularFile(with)) Files.copy(with, to.resolveSibling(with.getFileName().toString()), StandardCopyOption.REPLACE_EXISTING);
      }
      return withLogs(to);
    });
    int left = 0;
    for (String part : List.of("data", "device/" + DEVICE_PROTECTED)) {
      Path from = all.resolve(part);
      if (!Files.isDirectory(from)) continue;
      try (Stream<Path> files = Files.walk(from)) {
        for (Path p : (Iterable<Path>) files::iterator) {
          String name = from.relativize(p).toString();
          if (Files.isRegularFile(p) && !(part.equals("data") && notTheApps(name)) && !Files.exists(dir.resolve(part).resolve(name))) left++;
        }
      }
    }
    Storage.deleteTree(all);
    return left;
  }

  /** A file of the backup, and the logs that came with it when it is a database: the sink leaves those out when they are offered themselves. */
  private static long withLogs(Path file) throws IOException {
    long size = Files.size(file);
    for (String log : FlightRecorder.sqlite(file) ? List.of("-wal", "-journal") : List.<String>of()) {
      Path with = file.resolveSibling(file.getFileName() + log);
      if (Files.exists(with)) size += Files.size(with);
    }
    return size;
  }

  /** Whether the file is another than when it was copied: a database also when only its log is. */
  private static boolean changed(Path file, Path copy) throws IOException {
    if (differs(file, copy)) return true;
    for (String log : FlightRecorder.sqlite(copy) ? List.of("-wal", "-journal") : List.<String>of()) {
      Path now = file.resolveSibling(file.getFileName() + log), then = copy.resolveSibling(copy.getFileName() + log);
      if (Files.exists(now) ? differs(now, then) : Files.exists(then)) return true;
    }
    return false;
  }

  private static boolean differs(Path file, Path copy) throws IOException {
    return !Files.exists(copy) || Files.size(file) != Files.size(copy) || !Files.getLastModifiedTime(file).equals(Files.getLastModifiedTime(copy));
  }

  /** The device protected storage, in the slot's device folder (Host.usePersistentDataDir). */
  static final String DEVICE_PROTECTED = "user_de";

  /** What the slot's folder has that is no file of the app's: a device keeps its keys to itself, so a new phone has none. */
  private static boolean notTheApps(String name) {
    return name.equals(".lock") || name.startsWith(SimKeyStore.FILE);
  }

  /** SharedPreferences.apply() writes later, on a thread of its own: waits for those, as an activity's stop does on a device. */
  private static void writePreferences() {
    org.robolectric.util.ReflectionHelpers.callStaticMethod(android.app.QueuedWork.class, "waitToFinish");
  }

  private static JSONObject about(Application app) throws JSONException {
    JSONObject o = new JSONObject().put("package", app.getPackageName()).put("savedAt", java.time.Instant.now().toString());
    try {
      PackageInfo info = app.getPackageManager().getPackageInfo(app.getPackageName(), 0);
      o.put("versionCode", info.getLongVersionCode());
      if (info.versionName != null) o.put("versionName", info.versionName);
    } catch (PackageManager.NameNotFoundException e) {
      // without them
    }
    JSONArray permissions = new JSONArray();
    for (String p : InstallState.runtime(app)) {
      if (app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED) permissions.put(p);
    }
    return o.put("permissions", permissions);
  }

  private static long[] size(Path dir) throws IOException {
    long[] n = new long[2];
    try (Stream<Path> all = Files.walk(dir)) {
      for (Path p : (Iterable<Path>) all::iterator) {
        BasicFileAttributes at = Files.readAttributes(p, BasicFileAttributes.class, java.nio.file.LinkOption.NOFOLLOW_LINKS);
        if (!at.isRegularFile()) continue;
        n[0]++;
        n[1] += at.size();
      }
    }
    return n;
  }

  // ---------------------------------------------------------------------------------------------- starting from it

  /**
   * The folder this launch starts from, or null. Not for an app that restarted its process, was updated or was stopped,
   * nor for another of its processes: those go on with what the app wrote since.
   */
  static Path from() {
    String from = System.getProperty("apksim.dataFrom", "");
    return from.isEmpty() || Restarts.restarted() || AppProcesses.other() ? null : Path.of(from);
  }

  private static JSONObject about(Path from) throws IOException {
    try {
      return new JSONObject(Files.readString(from.resolve(ABOUT)));
    } catch (java.nio.file.NoSuchFileException e) {
      throw new IOException("--data-from " + from + ": no " + ABOUT + " there, so it is not what `data save` writes");
    } catch (JSONException e) {
      throw new IOException("--data-from " + from + ": " + ABOUT + ": " + e.getMessage());
    }
  }

  /** Before the slot is emptied for it: another app's data ends the launch, another version's is what an update finds. */
  static void check(Path from, Path slot, android.content.Context app) throws IOException {
    JSONObject about = about(from);
    Path real = from.toRealPath();
    if (real.startsWith(slot.toRealPath()) || real.startsWith(SlotDevice.dirFor(slot.toRealPath()))) {
      throw new IOException("--data-from " + from + " is in the data slot that this launch would empty for it");
    }
    String pkg = about.optString("package");
    if (!pkg.equals(app.getPackageName())) {
      throw new IOException("--data-from " + from + " is the data of " + pkg + ", not of " + app.getPackageName());
    }
    if (about.optString("engine").equals("art")) throw new IOException("--data-from " + from + " was saved by the art engine, and is for that one");
    if (!Files.isDirectory(from.resolve("data"))) throw new IOException("--data-from " + from + " has no data folder");
    long now;
    try {
      now = app.getPackageManager().getPackageInfo(app.getPackageName(), 0).getLongVersionCode();
    } catch (PackageManager.NameNotFoundException e) {
      return;
    }
    long saved = about.optLong("versionCode", now);
    if (saved != now) {
      System.err.println("[apksim] --data-from: saved by versionCode " + saved + "; this app is " + now
          + (saved > now ? ", which is older: a device refuses to go back like this" : ""));
    }
  }

  /** Copies it into the emptied slot and device folder (SlotDevice.take), before anything is read from them. */
  static void copyInto(Path from, Path slot, Path device) throws IOException {
    copyChildren(from.resolve("data"), slot);
    if (Files.isDirectory(from.resolve("device"))) copyChildren(from.resolve("device"), device);
  }

  /** The backup that this launch, a new phone's first, starts from; null for any other launch. */
  private static JSONObject backup() {
    Path from = from();
    try {
      JSONObject about = from == null ? null : about(from);
      return about != null && about.has("backup") ? about : null;
    } catch (IOException e) {
      throw new IllegalStateException(e);
    }
  }

  /** A launch on what `data backup` wrote: the app's backup agent is told that its files are back, before the app starts. */
  static void restored(Application app) {
    JSONObject backup = backup();
    if (backup != null) Backups.restored(app, !backup.optString("backup").equals("d2d"));
  }

  /** What makes a new phone's ANDROID_ID another than the old one's in the same slot (InstallState), or "". */
  static String newPhone() {
    JSONObject backup = backup();
    return backup == null ? "" : ":" + backup.optString("savedAt");
  }

  private static void copyChildren(Path from, Path to) throws IOException {
    Files.createDirectories(to);
    List<Path> children;
    try (Stream<Path> l = Files.list(from)) {
      children = l.filter(p -> !p.getFileName().toString().equals(".lock")).toList();  // the slot's own, held by this instance
    }
    for (Path p : children) FlightRecorder.cloneTree(p, to.resolve(p.getFileName().toString()), List.of(), new ArrayList<>());
  }

  /**
   * The runtime permissions the app had, which it starts with (InstallState). Again when it restarts its process, since
   * no slot keeps them; an updated or stopped app is handed the ones it had by then (Updates).
   */
  static List<String> permissions() {
    String from = System.getProperty("apksim.dataFrom", "");
    List<String> out = new ArrayList<>();
    if (from.isEmpty() || TestActivities.testRun() || Updates.justInstalled() || Restarts.stopped()) return out;
    try {
      JSONArray saved = about(Path.of(from)).optJSONArray("permissions");
      for (int i = 0; saved != null && i < saved.length(); i++) out.add(saved.optString(i));
    } catch (IOException e) {
      // check() ends the launch with it; a restart goes on without
    }
    return out;
  }

  /** `%20` for a space, which ends a word of a command; a `%` with no two digits of hex after it is itself. */
  static String plain(String word) {
    if (word.indexOf('%') < 0) return word;
    java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
    byte[] b = word.getBytes(StandardCharsets.UTF_8);
    for (int i = 0; i < b.length; i++) {
      int high = i + 2 < b.length && b[i] == '%' ? Character.digit(b[i + 1], 16) : -1, low = high < 0 ? -1 : Character.digit(b[i + 2], 16);
      if (low < 0) {
        out.write(b[i]);
      } else {
        out.write(high << 4 | low);
        i += 2;
      }
    }
    return out.toString(StandardCharsets.UTF_8);
  }
}
