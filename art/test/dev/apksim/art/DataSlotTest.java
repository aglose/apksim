package dev.apksim.art;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.List;
import java.util.Objects;

/** Every VM here has its own in-memory filesystem. A guest restart and a named slot can move files between them. */
public final class DataSlotTest {
  private static final String ROOT = "/data/user/0/check.client/", PREFS = "Landroid/content/SharedPreferences;";
  private static final String DB = "Landroid/database/sqlite/SQLiteDatabase";

  private static void expect(Object got, Object want) {
    if (!Objects.deepEquals(got, want)) throw new AssertionError(got + " != " + want);
  }

  private static Vm guest() {
    Vm vm = new Vm(List.of(), "check.client");
    vm.network = false;
    return vm;
  }

  private static Object prefs(Vm vm) {
    return vm.call(vm.allocate("Landroid/content/Context;"), "getSharedPreferences", "(Ljava/lang/String;I)" + PREFS, "settings", 0);
  }

  private static Object database(Vm vm) {
    return vm.call(vm.allocate("Landroid/content/Context;"), "openOrCreateDatabase",
        "(Ljava/lang/String;I" + DB + "$CursorFactory;)" + DB + ";", "data.db", 0, null);
  }

  private static void write(boolean sql) throws Exception {
    Vm vm = guest();
    try (var db = vm.framework.database; var slot = DataSlot.open(vm, "test", false); var threads = vm.threads) {
      DataSlot.seed(vm, List.of("files/folder/config=text:message", "files/blob=AAEC",
          "shared_prefs/settings.xml=text:<map><int name=\"count\" value=\"42\"/></map>"),
          List.of("/sdcard/Download/config=text:hello"));
      expect(vm.call(prefs(vm), "getInt", "(Ljava/lang/String;I)I", "count", 0), 42);
      String editor = "Landroid/content/SharedPreferences$Editor;";
      Object edit = vm.call(prefs(vm), "edit", "()" + editor);
      vm.call(edit, "putString", "(Ljava/lang/String;Ljava/lang/String;)" + editor, "text", "a & <b>");
      vm.call(edit, "putLong", "(Ljava/lang/String;J)" + editor, "time", 123456789012345L);
      expect(vm.call(edit, "commit", "()Z"), 1);
      if (sql) {
        Object database = database(vm);
        vm.call(database, "enableWriteAheadLogging", "()Z");
        for (String statement : List.of("create table sample (value int)", "insert into sample values (23)"))
          vm.call(database, "execSQL", "(Ljava/lang/String;)V", statement);
        vm.call(database, "beginTransaction", "()V");
        vm.call(database, "execSQL", "(Ljava/lang/String;)V", "insert into sample values (99)");
        // Leave the transaction open. Only the committed row may reach the next VM.
        live(vm, database);
      }
      try (var out = vm.storage.create(ROOT + "files/big")) {
        out.write(new byte[1 << 20]);
        out.write(47);
      }
      vm.storage.mode(ROOT + "files/blob", 0400);
      Vm second = guest();
      try (var other = DataSlot.open(second, "test", true)) {
        expect(second.storage.present(ROOT + "files/blob"), false);
        DataSlot.seed(second, List.of("files/other=text:next slot"), List.of());
      }
    }
  }

  /** `data save` while the app has its database open, with a row of a transaction that goes on. */
  private static void live(Vm vm, Object database) throws Exception {
    var image = new java.io.ByteArrayOutputStream();
    DataSlot.copy(vm, image);
    Vm other = guest();
    try (var db = other.framework.database; var threads = other.threads) {
      DataSlot.read(other, new java.io.ByteArrayInputStream(image.toByteArray()));
      expect(other.storage.read(ROOT + "files/blob"), new byte[]{0, 1, 2});
      expect(sum(other, database(other)), 23L);
    }
    expect(sum(vm, database), 122L); // its own transaction is as it was
  }

  private static Object sum(Vm vm, Object database) {
    Object statement = vm.call(database, "compileStatement", "(Ljava/lang/String;)Landroid/database/sqlite/SQLiteStatement;",
        "select sum(value) from sample");
    Object sum = vm.call(statement, "simpleQueryForLong", "()J");
    vm.call(statement, "close", "()V");
    return sum;
  }

  private static void read(boolean sql) throws Exception {
    Vm vm = guest();
    try (var db = vm.framework.database; var slot = DataSlot.open(vm, "test", false); var threads = vm.threads) {
      expect(vm.storage.present(ROOT + "files/other"), false);
      expect(vm.storage.read(ROOT + "files/blob"), new byte[]{0, 1, 2});
      expect(vm.storage.info(ROOT + "files/blob").mode(), 0400);
      expect(vm.storage.read(ROOT + "files/big")[1 << 20], (byte) 47);
      expect(new String(vm.storage.read("/sdcard/Download/config")), "hello");
      expect(vm.call(prefs(vm), "getString", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", "text", null), "a & <b>");
      expect(vm.call(prefs(vm), "getLong", "(Ljava/lang/String;J)J", "time", 0L), 123456789012345L);
      if (sql) {
        Object statement = vm.call(database(vm), "compileStatement", "(Ljava/lang/String;)Landroid/database/sqlite/SQLiteStatement;",
            "select sum(value) from sample");
        expect(vm.call(statement, "simpleQueryForLong", "()J"), 23L);
        vm.call(statement, "close", "()V");
      }
    }
  }

  /** Only this child opens the database. Exit without letting SQLite clean up the transaction. */
  private static void spill(Path host, String mode) throws IOException {
    Vm vm = guest();
    var db = vm.framework.database.new Db(vm, "data.db", host, 0, null);
    db.use(false, c -> {
      expect(c.one("PRAGMA journal_mode=" + mode, new Object[0], true), mode);
      c.execute("PRAGMA wal_autocheckpoint=0");
      c.execute("PRAGMA cache_size=8");
      c.execute("PRAGMA cache_spill=8");
      c.execute("CREATE TABLE sample(value INTEGER, padding BLOB)");
      c.execute("WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<512) "
          + "INSERT INTO sample SELECT 23, zeroblob(3000) FROM n");
      return null;
    });
    // A large journal alone does not mean SQLite evicted any dirty pages.
    Path changed = mode.equals("wal") ? Path.of(host + "-wal") : host;
    byte[] committed = Files.readAllBytes(changed);
    db.use(false, c -> {
      c.execute("BEGIN IMMEDIATE");
      c.execute("UPDATE sample SET value=99");
      return null;
    });
    if (java.util.Arrays.equals(committed, Files.readAllBytes(changed)))
      throw new AssertionError("no dirty pages spilled in " + mode);
    Runtime.getRuntime().halt(0);
  }

  private static void killedWriter(String mode) throws Exception {
    Vm vm = guest();
    try (var db = vm.framework.database; var slot = DataSlot.open(vm, mode, false); var threads = vm.threads) {
      vm.processes = ArtProcesses.createHub(vm, Path.of("unused"), List.of());
      vm.storage.directory(ROOT + "databases");
      Path host = vm.storage.database(ROOT + "databases/data.db", true);
      Process child = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
          "@art/jvm.options", "-Djava.awt.headless=true", "-cp", System.getProperty("java.class.path"),
          DataSlotTest.class.getName(), host.toString(), mode).inheritIO().start();
      try {
        expect(child.waitFor(30, java.util.concurrent.TimeUnit.SECONDS), true);
        expect(child.exitValue(), 0);
      } finally { child.destroyForcibly(); }
      expect(Files.size(Path.of(host + (mode.equals("wal") ? "-wal" : "-journal"))) > 1 << 20, true);
    }
    Vm next = guest();
    try (var db = next.framework.database; var slot = DataSlot.open(next, mode, false); var threads = next.threads) {
      Object statement = next.call(database(next), "compileStatement", "(Ljava/lang/String;)Landroid/database/sqlite/SQLiteStatement;",
          "SELECT count(*) FROM sample WHERE value=23");
      expect(next.call(statement, "simpleQueryForLong", "()J"), 512L);
      next.call(statement, "close", "()V");
    }
  }

  /** An independent writer blocks recovery in DELETE mode and the checkpoint in WAL mode. */
  private static void blockedSave(Path folder, String mode) throws Exception {
    Path image = folder.resolve(mode + "-0.bin");
    byte[] previous = Files.readAllBytes(image);
    Vm vm = guest(), writer = guest();
    try (var db = vm.framework.database; var other = writer.framework.database;
         var slot = DataSlot.open(vm, mode, false)) {
      vm.processes = ArtProcesses.createHub(vm, Path.of("unused"), List.of());
      DataSlot.seed(vm, List.of("files/change=text:must not persist"), List.of());
      Path host = vm.storage.database(ROOT + "databases/data.db", false);
      other.new Db(writer, "data.db", host, 0, null).use(false, c -> {
        c.execute("PRAGMA journal_mode=" + mode);
        c.execute("BEGIN EXCLUSIVE");
        c.execute("UPDATE sample SET value=99");
        return null;
      });
      try {
        slot.close();
        throw new AssertionError("saved with a blocked " + mode + " database");
      } catch (IOException e) {
        if (!e.getMessage().contains(mode.equals("wal") ? "checkpoint" : "recover")) throw e;
      }
    }
    expect(Files.readAllBytes(image), previous);
  }

  /** One entry as GuestFiles saves it: a file or a folder has a size from -1 up in every image. */
  private static void entry(java.io.DataOutputStream out, String path, int size) throws IOException {
    out.writeUTF(path);
    out.writeInt(0700);
    out.writeLong(1000);
    out.writeLong(2000);
    out.writeInt(size);
  }

  private static void links() throws Exception {
    String shared = "/storage/emulated/0/";
    java.util.Map<String, String> links = new java.util.TreeMap<>(java.util.Map.of(
        ROOT + "files/current", "releases/v2", ROOT + "files/latest", "current/config",
        ROOT + "files/up", "../databases", ROOT + "files/gone", "nothing/there",
        ROOT + "files/loop", "loop", ROOT + "files/hosts", "/etc/hosts", ROOT + "files/host", "/home/user/.bashrc",
        ROOT + "files/shared", "/sdcard/Download", shared + "Android", ROOT + "files/releases", ROOT + "files/long", "x/".repeat(2000)));
    Vm vm = guest();
    try (var db = vm.framework.database; var slot = DataSlot.open(vm, "links", true); var threads = vm.threads) {
      DataSlot.seed(vm, List.of("files/releases/v2/config=text:two", "databases/note=text:up"), List.of("/sdcard/Download/there=text:shared"));
      for (String folder : List.of("Android/data/check.client", "Android/data", "Android"))
        if (vm.storage.info(shared + folder) != null) expect(vm.storage.remove(shared + folder), true);
      for (var link : links.entrySet()) expect(vm.storage.symlink(link.getValue(), link.getKey()), 0);
      expect(vm.storage.mkfifo(ROOT + "files/pipe", 0640), 0);
    }
    for (int launch = 0; launch < 2; launch++) {
      Vm next = guest();
      try (var db = next.framework.database; var slot = DataSlot.open(next, "links", false); var threads = next.threads) {
        for (var link : links.entrySet()) expect(next.storage.readlink(link.getKey()), link.getValue());
        expect(new String(next.storage.read(ROOT + "files/latest")), "two");
        expect(new String(next.storage.read(ROOT + "files/up/note")), "up");
        expect(new String(next.storage.read(ROOT + "files/shared/there")), "shared");
        expect(new String(next.storage.read(shared + "Android/v2/config")), "two");
        // A link out of the app's files still names a guest path: never a file of the host's.
        expect(new String(next.storage.read(ROOT + "files/hosts")).startsWith("127.0.0.1"), true);
        for (String dangling : List.of("files/gone", "files/host", "files/loop")) expect(next.storage.present(ROOT + dangling), false);
        GuestFiles.Info pipe = next.storage.info(ROOT + "files/pipe");
        expect(List.of(pipe.kind(), pipe.mode() & 0777), List.of(0010000, 0640));
        expect(next.storage.symlink("x".repeat(4096), ROOT + "files/longer"), -36); // ENAMETOOLONG
        // A seed goes into the app's own folders, as on the default engine, not where a link leads.
        for (String path : List.of("files/latest", "files/current/config", "files/hosts"))
          try { DataSlot.seed(next, List.of(path + "=text:seed"), List.of()); throw new AssertionError("seeded through " + path); }
          catch (IOException expected) {}
        expect(new String(next.storage.read(ROOT + "files/latest")), "two");
      }
    }
    // Images from before links were kept have files and folders only.
    var old = new java.io.ByteArrayOutputStream();
    var out = new java.io.DataOutputStream(old);
    entry(out, ROOT + "files", -1);
    entry(out, ROOT + "files/old", 3);
    out.writeBytes("oldlater");
    Vm vm2 = guest();
    var in = new java.io.DataInputStream(new java.io.ByteArrayInputStream(old.toByteArray(), 0, old.size() - 5));
    try { vm2.storage.restore(in); throw new AssertionError("no end"); } catch (java.io.EOFException expected) {}
    expect(new String(vm2.storage.read(ROOT + "files/old")), "old");
    // Nothing is stored below a link, where a path would mean another file.
    old.reset();
    entry(out, ROOT + "link", -2);
    out.writeUTF("/etc");
    entry(out, ROOT + "link/hosts", 0);
    out.writeUTF("");
    try { guest().storage.restore(new java.io.DataInputStream(new java.io.ByteArrayInputStream(old.toByteArray()))); throw new AssertionError("restored below a link"); }
    catch (IOException expected) { if (!expected.getMessage().contains("invalid path")) throw expected; }
  }

  private static void reject(Vm vm, String slots) throws IOException {
    try (var slot = DataSlot.open(vm, slots, false)) { throw new AssertionError("accepted " + slots); }
    catch (IOException | IllegalArgumentException expected) {}
  }

  /** Simulate a child that is still writing after Binder disconnects, including one that never exits. */
  private static final class Child extends Process {
    final java.util.concurrent.CountDownLatch stopping = new java.util.concurrent.CountDownLatch(1);
    final java.util.concurrent.CountDownLatch exited = new java.util.concurrent.CountDownLatch(1);

    @Override public long pid() { return 7; }
    @Override public void destroy() { stopping.countDown(); }
    @Override public boolean isAlive() { return exited.getCount() != 0; }
    @Override public int waitFor() throws InterruptedException { exited.await(); return 0; }
    @Override public boolean waitFor(long n, java.util.concurrent.TimeUnit unit) throws InterruptedException {
      return exited.await(n, unit);
    }
    @Override public int exitValue() { if (isAlive()) throw new IllegalThreadStateException(); return 0; }
    @Override public java.io.InputStream getInputStream() { throw new AssertionError(); }
    @Override public java.io.InputStream getErrorStream() { throw new AssertionError(); }
    @Override public java.io.OutputStream getOutputStream() { throw new AssertionError(); }
  }

  @SuppressWarnings("unchecked")
  private static void shutdown(boolean survives) throws Exception {
    Vm vm = guest();
    Child child = new Child();
    var slot = DataSlot.open(vm, "shutdown", false);
    vm.processes = ArtProcesses.createHub(vm, Path.of("unused"), List.of());
    var children = ArtProcesses.class.getDeclaredField("children");
    children.setAccessible(true);
    ((java.util.Set<Process>) children.get(vm.processes)).add(child);
    DataSlot.seed(vm, List.of("files/new=text:" + (survives ? "unsafe" : "safe")), List.of());
    Thread closing = new Thread(vm.processes::close, "apksim-test-shutdown");
    closing.start();
    try {
      expect(child.stopping.await(5, java.util.concurrent.TimeUnit.SECONDS), true);
      var saving = new java.util.concurrent.FutureTask<Void>(() -> { slot.close(); return null; });
      new Thread(saving, "apksim-test-save").start();
      try {
        saving.get(200, java.util.concurrent.TimeUnit.MILLISECONDS);
        throw new AssertionError("saved before close finished");
      } catch (java.util.concurrent.TimeoutException expected) {}
      if (!survives) child.exited.countDown();
      try {
        saving.get(10, java.util.concurrent.TimeUnit.SECONDS);
        if (survives) throw new AssertionError("saved with a live child");
      } catch (java.util.concurrent.ExecutionException e) {
        if (!survives || !(e.getCause() instanceof IOException) || !e.getCause().getMessage().contains("child process")) throw e;
      }
    } finally {
      child.exited.countDown();
      closing.join(5000);
      slot.close();
    }
    Vm next = guest();
    try (var restored = DataSlot.open(next, "shutdown", false)) {
      expect(new String(next.storage.read(ROOT + "files/new")), "safe");
    }
  }

  private static void requestRestart(Vm vm) throws IOException {
    try (var zip = new java.util.zip.ZipFile("testapks/launch-priority/launch-priority.apk")) {
      vm.framework.manifest = Apk.manifest(zip);
    }
    String name = vm.framework.manifest.launcherName();
    var launcher = Intents.launcher(name, vm.framework.context.pkg);
    Intents.of(launcher).flags |= 0x8000; // CLEAR_TASK
    vm.framework.pending.add(new Framework.Start(launcher, vm.framework.manifest.component(false, name), -1, null));
    vm.call(vm.runtime, "halt", "(I)V", 137);
    throw new AssertionError("no guest restart");
  }

  /** A failed checkpoint must not be retried when the old VM's temporary files are gone. */
  private static void failedRestart(Path folder, boolean wal) throws Exception {
    String name = wal ? "wal" : "relaunch";
    var image = folder.resolve(name + "-0.bin");
    byte[] previous = Files.readAllBytes(image);
    Vm vm = guest(), writer = guest();
    vm.system.exit = status -> { throw new AssertionError("unexpected app exit"); };
    try (var restarts = new AppRestarts()) {
      try (var db = vm.framework.database; var other = writer.framework.database;
           var data = restarts.enter(vm, name, false, null, true); var threads = vm.threads;
           AutoCloseable ending = () -> { if (!wal) throw new IOException("failed shutdown"); }) {
        DataSlot.seed(vm, List.of("files/change=text:must not persist"), List.of());
        if (wal) {
          Path host = vm.storage.database(ROOT + "databases/data.db", false);
          other.new Db(writer, "data.db", host, 0, null).use(false, c -> {
            c.execute("PRAGMA journal_mode=wal");
            c.execute("BEGIN EXCLUSIVE");
            c.execute("UPDATE sample SET value=99");
            return null;
          });
        }
        requestRestart(vm);
      } catch (AppRestarts.Restart expected) {
        var errors = expected.getSuppressed();
        expect(errors.length, 1);
        if (!(errors[0] instanceof IOException) || !errors[0].getMessage().contains(wal ? "checkpoint" : "failed shutdown"))
          throw expected;
      }
    }
    expect(java.util.Arrays.equals(previous, Files.readAllBytes(image)), true);
    Vm next = guest();
    try (var db = next.framework.database; var slot = DataSlot.open(next, name, false); var threads = next.threads) {
      expect(next.storage.present(ROOT + "files/change"), false);
      expect(next.storage.present(ROOT + (wal ? "databases/data.db" : "files/marker")), true);
    }
  }

  private static void attributes() throws Exception {
    String os = "Landroid/system/Os;", file = ROOT + "files/blob", dir = ROOT + "files";
    String set = "(Ljava/lang/String;Ljava/lang/String;[BI)V", get = "(Ljava/lang/String;Ljava/lang/String;)[B";
    String key = "user." + "é".repeat(125);
    byte[] bytes = new byte[65536];
    bytes[65535] = -1;
    Vm first = guest();
    try (var slot = DataSlot.open(first, "attrs", true)) {
      DataSlot.seed(first, List.of("files/blob=text:content"), List.of("/sdcard/Download/pushed=text:hello"));
      first.callStatic(os, "setxattr", set, file, key, bytes, 0);
      first.callStatic(os, "setxattr", set, file, "user.empty", new byte[0], 0);
      first.callStatic(os, "setxattr", set, dir, "user.folder", new byte[]{1, 0, -1}, 0);
      DeviceSettings.applySettings(first, List.of("global:attr=ok"), false, false);
    }
    Vm second = guest();
    try (var slot = DataSlot.open(second, "attrs", false)) {
      expect(second.callStatic(os, "getxattr", get, file, key), bytes);
      expect(second.callStatic(os, "getxattr", get, file, "user.empty"), new byte[0]);
      expect(second.callStatic(os, "getxattr", get, dir, "user.folder"), new byte[]{1, 0, -1});
      expect(second.storage.getAttr("/sdcard/Download/pushed", "apksim.pushed"), new byte[]{1});
      expect(second.callStatic(os, "listxattr", "(Ljava/lang/String;)[Ljava/lang/String;", "/sdcard/Download/pushed"), new String[0]);
      expect(DeviceSettings.snapshot(second).get("global.attr"), "ok");
      second.callStatic(os, "removexattr", "(Ljava/lang/String;Ljava/lang/String;)V", file, key);
    }
    Vm third = guest();
    try (var slot = DataSlot.open(third, "attrs", false)) {
      expect(third.storage.listAttrs(file), List.of("empty"));
    }
  }

  private static void settings(Path folder) throws Exception {
    String longValue = "á=".repeat(40000);
    Vm first = guest();
    try (var slot = DataSlot.open(first, "settings", true)) {
      DeviceSettings.applySettings(first, List.of("global:marker=" + longValue, "secure:empty=", "global:wifi_on=0"), false, false);
    }
    Path path = folder.resolve("settings-0.bin");
    byte[] saved = Files.readAllBytes(path);
    Vm next = guest();
    try (var slot = DataSlot.open(next, "settings", false)) {
      expect(DeviceSettings.snapshot(next), java.util.Map.of("global.marker", longValue, "secure.empty", ""));
      DeviceSettings.applySettings(next, List.of("global:marker=replaced"), false, false);
    }
    Vm third = guest();
    try (var slot = DataSlot.open(third, "settings", false)) {
      expect(DeviceSettings.snapshot(third).get("global.marker"), "replaced");
    }
    saved[saved.length - 1] ^= 1;
    Files.write(path, saved);
    Vm bad = guest();
    reject(bad, "settings");
    expect(DeviceSettings.snapshot(bad).isEmpty(), true);
    Files.write(path, java.util.Arrays.copyOf(saved, saved.length / 2));
    reject(guest(), "settings");
    Vm clean = guest();
    try (var slot = DataSlot.open(clean, "settings", true)) {
      expect(DeviceSettings.snapshot(clean).isEmpty(), true);
    }
    try (var slot = DataSlot.open(guest(), "settings", false)) { /* old format without settings */ }
  }

  private static void restart(String slots) throws Exception {
    var environment = new Main.Environment(false, 1, 1, null, List.of(), List.of(), List.of(), true,
        List.of(), List.of(), null, null, null, 1, List.of(), 120, DeviceIdentity.DEFAULT,
        List.of("secure:after_restart=initial", "global:deleted=yes", "system:font_scale=1.25"), false, false);
    try (AppRestarts restarts = new AppRestarts()) {
      Vm vm = guest();
      try (var zip = new java.util.zip.ZipFile("testapks/launch-priority/launch-priority.apk")) {
        vm.framework.manifest = Apk.manifest(zip);
      }
      int[] last = {-1};
      vm.system.exit = code -> last[0] = code;
      try (var db = vm.framework.database; var data = restarts.enter(vm, slots, true, null, true); var threads = vm.threads) {
        String name = vm.framework.manifest.launcherName();
        var launcher = Intents.launcher(name, vm.framework.context.pkg);
        vm.framework.pending.add(new Framework.Start(launcher, vm.framework.manifest.component(false, name), -1, null));
        vm.system.exit.accept(3); // NEW_TASK alone isn't a restart
        expect(last[0], 3);
        DataSlot.seed(vm, List.of("files/marker=text:kept"), List.of());
        expect(vm.storage.setAttr(ROOT + "files/marker", "restart", new byte[]{5}), true);
        expect(vm.storage.symlink("marker", ROOT + "files/link"), 0);
        environment.apply(vm, restarts.restarted());
        expect(DeviceSettings.snapshot(vm).get("secure.after_restart"), "initial");
        DeviceSettings.shell(vm, List.of("settings", "delete", "global", "deleted"));
        DeviceSettings.shell(vm, List.of("settings", "put", "secure", "after_restart", "kept"));
        String editor = "Landroid/content/SharedPreferences$Editor;";
        Object edit = vm.call(prefs(vm), "edit", "()" + editor);
        vm.call(edit, "putInt", "(Ljava/lang/String;I)" + editor, "answer", 42);
        expect(vm.call(edit, "commit", "()Z"), 1);
        vm.framework.pending.clear();
        vm.framework.noActivity = true;
        var future = new java.util.concurrent.FutureTask<Void>(() -> {
          if (slots == null) requestRestart(vm);
          else {
            var context = vm.allocate("Landroid/content/Context;");
            Object alarm = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "alarm");
            Object pending = vm.callStatic(PendingIntents.TYPE, "getActivity",
                "(Landroid/content/Context;ILandroid/content/Intent;I)" + PendingIntents.TYPE, context, 0, launcher, 0x44000000);
            vm.call(alarm, "set", "(IJ" + PendingIntents.TYPE + ")V", 2, vm.framework.now() + 500, pending);
            vm.system.exit.accept(0);
          }
          return null;
        });
        vm.framework.loopers.postMain(future);
        vm.framework.loopers.postMain(() -> { throw new AssertionError("delivered after restart"); });
        vm.framework.turn();
        throw new AssertionError("FutureTask swallowed the restart");
      } catch (AppRestarts.Restart expected) {
        expect(expected.getSuppressed().length, 0);
      }
      if (slots != null) {
        Vm other = guest();
        try (var db = other.framework.database; var slot = DataSlot.open(other, slots, false); var threads = other.threads) {
          expect(other.storage.present(ROOT + "files/marker"), false); // original slot remains locked
        }
      }
      Vm next = guest();
      try (var db = next.framework.database; var data = restarts.enter(next, slots, true, null, true); var threads = next.threads) {
        vm.system.exit.accept(7); // late callback from the previous generation
        expect(last[0], 3);
        expect(next.storage.present(ROOT + "files/marker"), true);
        expect(next.storage.getAttr(ROOT + "files/marker", "restart"), new byte[]{5});
        expect(next.storage.readlink(ROOT + "files/link"), "marker");
        environment.apply(next, restarts.restarted());
        expect(DeviceSettings.snapshot(next).containsKey("global.deleted"), false);
        expect(next.framework.fontScale, 1.25f);
        expect(DeviceSettings.shell(next, List.of("settings", "get", "secure", "after_restart")), "kept\n");
        expect(next.framework.pending.isEmpty(), true);
        expect(next.call(prefs(next), "getInt", "(Ljava/lang/String;I)I", "answer", 0), 42);
      }
    }
  }

  /** Pause a slot save just before SQLite recovery. The channel can still read the main
   * file after unlink, but without the WAL that snapshot must never replace the old one. */
  private static void interruptedSave(Path folder) throws Exception {
    Path image = folder.resolve("test-0.bin");
    byte[] previous = Files.readAllBytes(image);
    Vm vm = guest();
    try (var db = vm.framework.database; var slot = DataSlot.open(vm, "test", false)) {
      DataSlot.seed(vm, List.of("files/change=text:must not persist"), List.of());
      Path host = vm.storage.database(ROOT + "databases/data.db", false);
      Path pending = db.file(null); // allocated, not yet written by GuestFiles
      var saving = new java.util.concurrent.FutureTask<Void>(() -> { slot.close(); return null; });
      synchronized (vm.storage) {
        new Thread(saving, "apksim-test-save").start();
        long deadline = System.nanoTime() + 5_000_000_000L;
        while (true) {
          try (var files = Files.newDirectoryStream(folder, "test-0.bin-*.tmp")) {
            if (files.iterator().hasNext()) break;
          }
          if (System.nanoTime() >= deadline) throw new AssertionError("slot save did not start");
          Thread.sleep(5);
        }
        db.shutdown(null);
        expect(Files.exists(host.getParent()), false);
      }
      try {
        saving.get(5, java.util.concurrent.TimeUnit.SECONDS);
        throw new AssertionError("published a slot after shutdown");
      } catch (java.util.concurrent.ExecutionException e) {
        if (!(e.getCause() instanceof IOException)) throw e;
      }
      try { Files.write(pending, new byte[1]); throw new AssertionError("late file creation"); }
      catch (java.nio.file.NoSuchFileException expected) {}
      try { db.file(null); throw new AssertionError("allocated another folder during shutdown"); }
      catch (IOException expected) {}
    }
    expect(Files.readAllBytes(image), previous);
  }

  /** Force a failed first scan. A late SQLite write must not be able to use the
   * old pathname, and the next close must still know which directory it owns. */
  private static void retryCleanup() throws Exception {
    try (var db = new Database()) {
      Path host = db.file(null);
      Path folder = host.getParent();
      Path retired = folder.resolveSibling(folder.getFileName() + ".closing");
      Files.createDirectory(folder.resolve("busy"));
      Files.createFile(folder.resolve("busy/marker"));
      db.shutdown(null);
      expect(Files.exists(folder), false);
      try { Files.createFile(Path.of(host + "-wal")); throw new AssertionError("late WAL creation"); }
      catch (java.nio.file.NoSuchFileException expected) {}
      Files.delete(retired.resolve("busy/marker"));
      db.close();
      expect(Files.exists(retired), false);
    }
  }

  /** System.exit (as in --timeout) skips close. Drop the live database, leave the last slot image alone. */
  private static void timeout(Path tmp, String mode, int status) throws Exception {
    Path scratch = Files.createDirectory(tmp.resolve(mode));
    Process child = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
        "@art/jvm.options", "-Djava.awt.headless=true", "-Dapksim.state=" + tmp, "-Djava.io.tmpdir=" + scratch,
        "-cp", System.getProperty("java.class.path"), DataSlotTest.class.getName(), mode).inheritIO().start();
    try {
      expect(child.waitFor(30, java.util.concurrent.TimeUnit.SECONDS), true);
      expect(child.exitValue(), status);
    } finally { child.destroyForcibly(); }
    try (var files = Files.list(scratch)) {
      expect(files.filter(p -> p.getFileName().toString().startsWith("apksim-art-db-")).toList(), List.of());
    }
  }

  public static void main(String[] args) throws Exception {
    if (args.length == 1 && (args[0].equals("timeout") || args[0].equals("stuck"))) {
      Vm vm = guest();
      vm.processes = ArtProcesses.createHub(vm, Path.of("unused"), List.of());
      try (var slot = DataSlot.open(vm, "test", false)) {
        Object db = database(vm);
        vm.call(db, "enableWriteAheadLogging", "()Z");
        vm.call(db, "execSQL", "(Ljava/lang/String;)V", "insert into sample values (42)");
        Path host = vm.storage.database(ROOT + "databases/data.db", false);
        expect(Files.size(Path.of(host + "-wal")) > 0, true);
        if (args[0].equals("stuck")) InstrumentationRun.haltStuckTest(vm);
        System.exit(124);
      }
    }
    if (args.length == 2) { spill(Path.of(args[0]), args[1]); return; }
    Path tmp = Files.createTempDirectory("art-slot-test");
    String old = System.setProperty("apksim.state", tmp.toString());
    try {
      boolean sql = DataSlotTest.class.getResource("Sqlite.class") != null;
      try (Control control = new Control(-1, null)) {
        var wait = new Control.Request("checked settle");
        control.requests.add(wait);
        control.requests.add(new Control.Request(null));
        expect(control.poll(0), wait);
        control.restarted();
        expect(wait.answer().getNow(null), "failed error: app restarted");
        expect(control.poll(0), null);
      }
      attributes();
      settings(tmp.resolve("cache/art-data/pkg-check.client"));
      links();
      restart(null);
      restart("relaunch");
      try (AppRestarts loop = new AppRestarts()) {
        for (long now : List.of(0L, 1L, 2L)) expect(loop.permit(now), true);
        expect(loop.permit(3L), false);
        expect(loop.permit(60_000_000_000L), true);
      }
      write(sql);
      if (sql && !System.getProperty("os.name").startsWith("Windows")) {
        timeout(tmp, "timeout", 124);
        timeout(tmp, "stuck", 1);
      }
      read(sql);
      Path folder = tmp.resolve("cache/art-data/pkg-check.client");
      if (!System.getProperty("os.name").startsWith("Windows")) {
        retryCleanup();
        if (sql) interruptedSave(folder);
      }
      if (sql) for (String mode : List.of("delete", "wal")) {
        killedWriter(mode);
        blockedSave(folder, mode);
      }
      failedRestart(folder, false);
      if (sql) failedRestart(folder, true);
      shutdown(false);
      shutdown(true);
      Vm vm = guest();
      try (var slot = DataSlot.open(vm, "test", true)) {
        expect(vm.storage.present(ROOT + "files/blob"), false);
        expect(vm.storage.present("/storage/emulated/0/Download/config"), false);
        expect(vm.call(prefs(vm), "contains", "(Ljava/lang/String;)Z", "count"), 0);
      }
      reject(guest(), "instance");
      reject(guest(), "../bad");
      Files.write(folder.resolve("test-0.bin"), new byte[]{1, 2});
      reject(guest(), "test");
      if (!System.getProperty("os.name").startsWith("Windows")) {
        Path untouched = Files.writeString(tmp.resolve("untouched"), "original");
        Files.createSymbolicLink(folder.resolve("linked-0.bin"), untouched);
        Files.createSymbolicLink(folder.resolve("marker-0.lock"), untouched);
        reject(guest(), "linked");
        reject(guest(), "marker");
        expect(Files.readString(untouched), "original");
      }
      System.out.println("DataSlotTest: passed (SQLite " + sql + ")");
    } finally {
      if (old == null) System.clearProperty("apksim.state"); else System.setProperty("apksim.state", old);
      try (var paths = Files.walk(tmp)) {
        for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(path);
      }
    }
  }
}
