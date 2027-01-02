package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * Versioned ART saved-state checkpoints ({@link ArtCheckpoint}): activity stack and saved-state Bundles,
 * Widget.Saved hierarchy state, SharedPreferences, files, SQLite WAL databases, persistent Settings,
 * independent branches, process-only state loss, and explicit refusals for unsupported/corrupt cases.
 */
public final class ArtCheckpointTest {
  private static final Path PLATFORM_APK = Path.of("testapks/platform-fixture/platform-fixture.apk").toAbsolutePath();

  public static void main(String[] args) throws Exception {
    Path tmp = Files.createTempDirectory("apksim-art-checkpoint-test-");
    try {
      testSavedStackDataAndBranches(tmp);
      testNightModeAndIntentHandling(tmp);
      testWidgetSavedStateRoundTrip();
      testUnsupportedCaptureCases(tmp);
      testFormatAndApkValidation(tmp);
      testCliOptionValidation(tmp);
      System.out.println("ArtCheckpointTest: all 6 suites passed");
    } finally {
      deleteTree(tmp);
    }
  }

  /** Two branches from one checkpoint preserve saved stack, files, prefs, SQLite WAL and Settings independently while dropping process-only state. */
  private static void testSavedStackDataAndBranches(Path tmp) throws Exception {
    Path apk = tmp.resolve("platform-fixture.apk");
    Files.copy(PLATFORM_APK, apk);
    Apk archive = Apk.read(apk);
    String pkg = archive.manifest().packageName();

    Path bundle = tmp.resolve("branch.apkrec");
    Vm source = newVm(archive, apk);
    try (Database db = source.framework.database; GuestThreads threads = source.threads) {
      Framework fw = source.framework;
      fw.application(archive.manifest().application());
      fw.launch("Ldev/apksim/platformfixture/Cycle;");
      // Bottom activity: tap Count twice (count=2), then launch second Cycle on top and tap Count once (count=1).
      check(fw.command("tap-text Count").startsWith("tapped"), "tap Count 1");
      check(fw.command("tap-text Count").startsWith("tapped"), "tap Count 2");
      check(fw.command("tap-text Next").startsWith("tapped"), "push second Cycle");
      fw.tick();
      check(fw.stack.size() == 2, "stack has 2 activities: " + fw.stack.size());
      check(fw.command("tap-text Count").startsWith("tapped"), "tap top Count 1");

      // Write an internal file, SharedPreferences, a SQLite WAL database row, and a persistent Setting.
      String filesDir = "/data/user/0/" + pkg + "/files";
      source.storage.directory(filesDir);
      try (OutputStream out = source.storage.create(filesDir + "/branch.txt")) {
        out.write("checkpoint-v1".getBytes(StandardCharsets.UTF_8));
      }
      Obj prefs = (Obj) source.call(fw.app, "getSharedPreferences", "(Ljava/lang/String;I)Landroid/content/SharedPreferences;", "branch_prefs", 0);
      Obj editor = (Obj) source.call(prefs, "edit", "()Landroid/content/SharedPreferences$Editor;");
      source.call(editor, "putString", "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;", "token", "cp-val");
      source.call(editor, "commit", "()Z");

      String dbPath = "/data/user/0/" + pkg + "/databases/items.db";
      source.storage.directory("/data/user/0/" + pkg + "/databases");
      // Open with CREATE | WAL (0x30000000) so WAL checkpointing during live snapshot is exercised.
      Obj sqlDb = (Obj) source.callStatic(Database.DB, "openDatabase",
          "(Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)" + Database.DB,
          dbPath, null, 0x30000000);
      source.call(sqlDb, "execSQL", "(Ljava/lang/String;)V", "CREATE TABLE items (name TEXT)");
      source.call(sqlDb, "execSQL", "(Ljava/lang/String;)V", "INSERT INTO items VALUES ('from-checkpoint')");

      DeviceSettings.shell(source, List.of("settings", "put", "global", "branch_setting", "saved-setting"));

      // Switch display settings at runtime before capturing.
      check(fw.command("appearance dark").equals("ok"), "dark mode");
      check(fw.command("locale fr-FR").equals("ok"), "fr-FR locale");
      check(fw.command("fontscale 1.25").equals("ok"), "fontscale 1.25");

      // Take checkpoint via ArtRecorder and save a 0-second bundle.
      ArtRecorder rec = new ArtRecorder(source, apk, new ArtRecorder.Config());
      source.recorder = rec;
      String cpOut = rec.command(fw, "checkpoint now");
      check(cpOut.startsWith("checkpoint #1 "), cpOut);
      String verifyOut = rec.command(fw, "checkpoint verify");
      check(verifyOut.startsWith("checkpoint #1 ok:") && verifyOut.contains("Cycle"), verifyOut);

      // Verify spaces in rec save path work (as on macOS Library/Application Support).
      Path spacedDir = tmp.resolve("Application Support").resolve("mcp-tmp");
      Path spacedBundle = spacedDir.resolve("cp 1.apkrec");
      String sv = rec.command(fw, "save 0 " + spacedBundle);
      check(sv.startsWith("saving " + spacedBundle + " (0 s, from checkpoint #1)"), sv);
      rec.awaitSaves();
      Files.copy(spacedBundle, bundle);

      // Mutate source after checkpoint to prove source and branches diverge cleanly.
      check(fw.command("tap-text Count").startsWith("tapped"), "source post-cp tap");
      try (OutputStream out = source.storage.create(filesDir + "/branch.txt")) {
        out.write("source-mutated".getBytes(StandardCharsets.UTF_8));
      }
      source.call(sqlDb, "execSQL", "(Ljava/lang/String;)V", "UPDATE items SET name='source-mutated'");
      check(readText(source, filesDir + "/branch.txt").equals("source-mutated"), "source file mutated");
      check(querySingle(source, sqlDb, "SELECT name FROM items").equals("source-mutated"), "source db mutated");
    }

    // Source VM has exited; restore two independent branches from the single saved checkpoint.
    ArtCheckpoint.Snapshot snapA = ArtCheckpoint.read(bundle, apk, pkg);
    ArtCheckpoint.Snapshot snapB = ArtCheckpoint.read(bundle, apk, pkg);
    check(snapA.activities().size() == 2, "2 activities in snapshot");

    Vm branchA = newVm(archive, apk);
    Vm branchB = newVm(archive, apk);
    try (Database dbA = branchA.framework.database; GuestThreads tA = branchA.threads;
         Database dbB = branchB.framework.database; GuestThreads tB = branchB.threads) {
      restoreInto(branchA, archive, snapA);
      restoreInto(branchB, archive, snapB);

      // Both branches restored device config, 2-activity stack, saved state, files, prefs, SQLite and Settings.
      for (Vm branch : new Vm[]{branchA, branchB}) {
        Framework fw = branch.framework;
        check(fw.context.nightMode == 2, "dark mode restored");
        check(Configs.of(branch).locale().toLanguageTag().equals("fr-FR"), "locale restored: " + Configs.of(branch).locale());
        check(Math.abs(fw.fontScale - 1.25f) < 0.001f, "fontScale restored: " + fw.fontScale);
        check(fw.stack.size() == 2, "restored 2 activities");
        Screen top = fw.stack.peekFirst();
        Screen bottom = fw.stack.peekLast();
        check(top.resumed && top.started, "top resumed");
        check(!bottom.resumed && !bottom.started, "bottom stopped");
        check(top.retained == null && bottom.retained == null, "non-config retained state dropped");
        // Verify Cycle's saved count field (top=1, bottom=2) and fresh process-only static counter (id=1 bottom, id=2 top).
        check(intField(top.activity, "count") == 1, "top saved count=1, got " + intField(top.activity, "count"));
        check(intField(bottom.activity, "count") == 2, "bottom saved count=2, got " + intField(bottom.activity, "count"));
        check(intField(bottom.activity, "id") == 1 && intField(top.activity, "id") == 2, "fresh process-only static id");

        check(readText(branch, "/data/user/0/" + pkg + "/files/branch.txt").equals("checkpoint-v1"), "file restored");
        Obj p = (Obj) branch.call(fw.app, "getSharedPreferences", "(Ljava/lang/String;I)Landroid/content/SharedPreferences;", "branch_prefs", 0);
        check("cp-val".equals(branch.call(p, "getString", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", "token", "")), "prefs restored");
        check("saved-setting\n".equals(DeviceSettings.shell(branch, List.of("settings", "get", "global", "branch_setting"))), "setting restored");

        Obj db = (Obj) branch.callStatic(Database.DB, "openDatabase",
            "(Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)" + Database.DB,
            "/data/user/0/" + pkg + "/databases/items.db", null, 0x30000000);
        check("from-checkpoint".equals(querySingle(branch, db, "SELECT name FROM items")), "SQLite WAL row restored");
      }

      // Mutate branchA's file, prefs and SQLite DB; verify branchB stays at checkpoint state.
      try (OutputStream out = branchA.storage.create("/data/user/0/" + pkg + "/files/branch.txt")) {
        out.write("branch-a-only".getBytes(StandardCharsets.UTF_8));
      }
      Obj dbAHandle = (Obj) branchA.callStatic(Database.DB, "openDatabase",
          "(Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)" + Database.DB,
          "/data/user/0/" + pkg + "/databases/items.db", null, 0x30000000);
      branchA.call(dbAHandle, "execSQL", "(Ljava/lang/String;)V", "UPDATE items SET name='branch-a-db'");

      check(readText(branchA, "/data/user/0/" + pkg + "/files/branch.txt").equals("branch-a-only"), "branchA file updated");
      check(readText(branchB, "/data/user/0/" + pkg + "/files/branch.txt").equals("checkpoint-v1"), "branchB file isolated");
      Obj dbBHandle = (Obj) branchB.callStatic(Database.DB, "openDatabase",
          "(Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)" + Database.DB,
          "/data/user/0/" + pkg + "/databases/items.db", null, 0x30000000);
      check("from-checkpoint".equals(querySingle(branchB, dbBHandle, "SELECT name FROM items")), "branchB db isolated");
    }
  }

  /** nightMode 0 (AUTO) and 3 (CUSTOM) round-trip; implicit intents keep component==null; mismatched intent.component instantiates validated className. */
  private static void testNightModeAndIntentHandling(Path tmp) throws Exception {
    Path apk = tmp.resolve("nm-intent.apk");
    Files.copy(PLATFORM_APK, apk);
    Apk archive = Apk.read(apk);
    String pkg = archive.manifest().packageName();
    String sha = ArtRecorder.sha256Hex(apk);

    for (int mode : new int[]{0, 3}) {
      byte[] raw;
      Vm src = newVm(archive, apk);
      try (Database db = src.framework.database; GuestThreads t = src.threads) {
        src.framework.application(archive.manifest().application());
        src.framework.launch("Ldev/apksim/platformfixture/Cycle;");
        src.framework.context.nightMode = mode;
        // Case mode==0: implicit intent (component == null). Case mode==3: mismatched non-Activity component in intent.
        Screen top = src.framework.stack.peek();
        Intents launched = Intents.of(top.launched);
        if (mode == 0) {
          launched.action = "dev.apksim.ACTION_IMPLICIT";
          launched.component = null;
        } else {
          launched.action = "dev.apksim.ACTION_MISMATCH";
          launched.component = new Component(pkg, "java.lang.Object");
        }
        raw = ArtCheckpoint.capture(src, src.framework, sha, mode + 1, 100, 50);
        check(ArtCheckpoint.verify(src, raw).contains("Cycle"), "verify mode " + mode);
      }

      ArtCheckpoint.Snapshot snap = ArtCheckpoint.parse(raw, sha, pkg, true);
      check(snap.device().nightMode() == mode, "parsed nightMode=" + mode);

      Vm dst = newVm(archive, apk);
      try (Database db = dst.framework.database; GuestThreads t = dst.threads) {
        restoreInto(dst, archive, snap);
        check(dst.framework.context.nightMode == mode, "restored nightMode=" + mode);
        Screen top = dst.framework.stack.peek();
        check("dev.apksim.platformfixture.Cycle".equals(top.name()), "instantiated validated className: " + top.name());
        Intents got = Intents.of(top.intent);
        if (mode == 0) {
          check("dev.apksim.ACTION_IMPLICIT".equals(got.action), "implicit action preserved: " + got.action);
          check(got.component == null, "implicit intent component stays null: " + got.component);
        } else {
          check("dev.apksim.ACTION_MISMATCH".equals(got.action), "mismatched action preserved: " + got.action);
          check(got.component != null && "java.lang.Object".equals(got.component.name()), "intent left unmodified");
        }
      }
    }
  }

  /** Platform widget saved state (EditText text/selection via Widget.Saved) round-trips through Parcels.marshallBundle across VMs. */
  private static void testWidgetSavedStateRoundTrip() {
    Vm vm1 = new Vm(List.of(), "dev.apksim.widgettest");
    vm1.networkAllowed = vm1.network = false;
    Framework fw1 = vm1.framework;
    fw1.launch("Landroid/app/Activity;");
    Screen s1 = fw1.stack.peek();
    Obj edit1 = vm1.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", s1.activity);
    vm1.call(edit1, "setId", "(I)V", 0x7f010001);
    vm1.call(edit1, "setText", "(Ljava/lang/CharSequence;)V", "hello world");
    vm1.call(edit1, "setSelection", "(II)V", 2, 7);
    vm1.call(s1.activity, "setContentView", "(Landroid/view/View;)V", edit1);
    vm1.call(edit1, "requestFocus", "()Z");

    Obj saved1 = vm1.construct(Extras.BUNDLE);
    vm1.call(s1.activity, "onSaveInstanceState", "(Landroid/os/Bundle;)V", saved1);
    byte[] bytes = Parcels.marshallBundle(vm1, saved1);

    Vm vm2 = new Vm(List.of(), "dev.apksim.widgettest");
    vm2.networkAllowed = vm2.network = false;
    Framework fw2 = vm2.framework;
    fw2.launch("Landroid/app/Activity;");
    Screen s2 = fw2.stack.peek();
    Obj edit2 = vm2.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", s2.activity);
    vm2.call(edit2, "setId", "(I)V", 0x7f010001);
    vm2.call(s2.activity, "setContentView", "(Landroid/view/View;)V", edit2);

    Obj restoredBundle = Parcels.unmarshallBundle(vm2, bytes, vm2.loaders.app());
    vm2.call(s2.activity, "onRestoreInstanceState", "(Landroid/os/Bundle;)V", restoredBundle);
    String restoredText = String.valueOf(vm2.call(vm2.call(edit2, "getText", "()Landroid/text/Editable;"), "toString", "()Ljava/lang/String;"));
    int selStart = (int) vm2.call(edit2, "getSelectionStart", "()I");
    int selEnd = (int) vm2.call(edit2, "getSelectionEnd", "()I");
    check("hello world".equals(restoredText), "EditText text restored: " + restoredText);
    check(selStart == 2 && selEnd == 7, "EditText selection restored: " + selStart + ".." + selEnd);
  }

  /** Unsupported capture preconditions fail explicitly rather than silently dropping state. */
  private static void testUnsupportedCaptureCases(Path tmp) throws Exception {
    Vm vm = new Vm(List.of(), "dev.apksim.unsup");
    vm.networkAllowed = vm.network = false;
    Framework fw = vm.framework;
    try (Database db = fw.database; GuestThreads threads = vm.threads) {
      // 1. Empty stack
      expectIoError("no activity to checkpoint", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));

      fw.launch("Landroid/app/Activity;");

      // 2. Behind home screen
      fw.behind.leave(true);
      expectIoError("behind the home screen", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      fw.behind.back();

      // 3. Touch down
      check(fw.command("touch down 50 50").equals("ok"), "touch down");
      expectIoError("touch is down", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      check(fw.command("touch cancel 50 50").equals("ok"), "touch cancel");

      // 4. Remote multi-process screen
      Screen top = fw.stack.peek();
      top.remote = vm.allocate("Landroid/os/Binder;");
      expectIoError("multi-process", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      top.remote = null;

      // 5. Embedded child activity
      top.parent = top;
      expectIoError("NativeActivity or embedded", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      top.parent = null;

      // 6. Unmarshallable IBinder in launched intent extras
      Obj binder = vm.allocate("Landroid/os/Binder;");
      vm.call(top.launched, "putExtra", "(Ljava/lang/String;Landroid/os/Bundle;)Landroid/content/Intent;", "bad", bundleWithBinder(vm, binder));
      expectIoError("cannot save activity intent", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      vm.call(top.launched, "removeExtra", "(Ljava/lang/String;)V", "bad");

      // 7. Active SQLite transaction on open database
      String dbPath = "/data/user/0/dev.apksim.unsup/databases/tx.db";
      vm.storage.directory("/data/user/0/dev.apksim.unsup/databases");
      Obj sqlDb = (Obj) vm.callStatic(Database.DB, "openDatabase",
          "(Ljava/lang/String;Landroid/database/sqlite/SQLiteDatabase$CursorFactory;I)" + Database.DB,
          dbPath, null, 0x30000000);
      vm.call(sqlDb, "beginTransaction", "()V");
      try {
        expectIoError("SQLite transaction is in progress", () -> ArtCheckpoint.capture(vm, fw, null, 1, 1, 1));
      } finally {
        vm.call(sqlDb, "endTransaction", "()V");
      }
      // After transaction ends, capture succeeds cleanly.
      byte[] ok = ArtCheckpoint.capture(vm, fw, null, 2, 10, 20);
      check(ok.length > 32, "capture succeeds after transaction ends");
    }
  }

  /** Version header, magic, checksum, legacy missing art-state.bin, wrong package, and changed-APK refusals. */
  private static void testFormatAndApkValidation(Path tmp) throws Exception {
    Path apk = tmp.resolve("valid.apk");
    Files.copy(PLATFORM_APK, apk);
    Apk archive = Apk.read(apk);
    String pkg = archive.manifest().packageName();

    byte[] validArtState;
    Vm vm = newVm(archive, apk);
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.application(archive.manifest().application());
      vm.framework.launch("Ldev/apksim/platformfixture/Cycle;");
      validArtState = ArtCheckpoint.capture(vm, vm.framework, ArtRecorder.sha256Hex(apk), 1, 100, 50);
    }

    // Legacy / default-engine bundle lacking checkpoint/art-state.bin
    Path legacy = tmp.resolve("legacy.apkrec");
    try (ZipOutputStream zos = new ZipOutputStream(Files.newOutputStream(legacy))) {
      zos.putNextEntry(new ZipEntry("checkpoint/state.bin"));
      zos.write(new byte[]{0, 0, 0, 1});
      zos.closeEntry();
    }
    expectIoError("checkpoint/art-state.bin missing", () -> ArtCheckpoint.read(legacy, apk, pkg));

    // Valid bundle succeeds
    Path validBundle = writeZip(tmp.resolve("ok.apkrec"), validArtState);
    ArtCheckpoint.Snapshot ok = ArtCheckpoint.read(validBundle, apk, pkg);
    check(ok.pkg().equals(pkg), "valid read");

    // Wrong package refused
    expectIoError("checkpoint is for package", () -> ArtCheckpoint.read(validBundle, apk, "com.other.app"));

    // Changed APK refused
    Path changedApk = tmp.resolve("changed.apk");
    Files.write(changedApk, concat(Files.readAllBytes(apk), new byte[]{1}));
    expectIoError("original, unchanged APK", () -> ArtCheckpoint.read(validBundle, changedApk, pkg));

    // Bad magic refused
    byte[] badMagic = validArtState.clone();
    badMagic[0] = 'X';
    expectIoError("invalid ART checkpoint format", () -> ArtCheckpoint.parse(badMagic, ArtRecorder.sha256Hex(apk), pkg, true));

    // Unsupported version (2) refused
    byte[] badVersion = validArtState.clone();
    badVersion[7] = 2;
    expectIoError("unsupported ART checkpoint version: 2", () -> ArtCheckpoint.parse(badVersion, ArtRecorder.sha256Hex(apk), pkg, true));

    // Corrupt checksum (flip payload byte) refused
    byte[] corrupt = validArtState.clone();
    corrupt[corrupt.length - 1] ^= 0x55;
    expectIoError("checksum mismatch", () -> ArtCheckpoint.parse(corrupt, ArtRecorder.sha256Hex(apk), pkg, true));
  }

  /** CLI rejects incompatible options combined with --restore-checkpoint. */
  private static void testCliOptionValidation(Path tmp) throws Exception {
    Path dummyApk = tmp.resolve("app.apk");
    Path dummyTest = tmp.resolve("test.apk");
    Path dummyCp = tmp.resolve("cp.apkrec");
    Files.write(dummyApk, new byte[0]);
    Files.write(dummyTest, new byte[0]);
    Files.write(dummyCp, new byte[0]);

    // Valid restore launch
    new Main().parse(new String[]{"--headless", "--no-network", "--control", "auto",
        "--restore-checkpoint", dummyCp.toString(), dummyApk.toString()});

    expectArgError("--data-slots", "--restore-checkpoint", dummyCp.toString(), "--data-slots", "mcp", dummyApk.toString());
    expectArgError("--fresh", "--restore-checkpoint", dummyCp.toString(), "--fresh", dummyApk.toString());
    expectArgError("--activity", "--restore-checkpoint", dummyCp.toString(), "--activity", "Main", dummyApk.toString());
    expectArgError("--data-file", "--restore-checkpoint", dummyCp.toString(), "--data-file", "files/a=text:1", dummyApk.toString());
    expectArgError("--setting", "--restore-checkpoint", dummyCp.toString(), "--setting", "global:a=1", dummyApk.toString());
    expectArgError("--instrument", "--restore-checkpoint", dummyCp.toString(), "--instrument", dummyTest.toString(), dummyApk.toString());
    expectArgError("multi-process", "--restore-checkpoint", dummyCp.toString(), "--processes", "declared", dummyApk.toString());
    expectArgError("no checkpoint", "--restore-checkpoint", tmp.resolve("missing.apkrec").toString(), dummyApk.toString());
  }

  private static Vm newVm(Apk archive, Path apk) throws Exception {
    Vm vm = new Vm(archive.files(), archive.manifest().packageName());
    vm.framework.manifest = archive.manifest();
    vm.networkAllowed = vm.network = false;
    vm.resources.configure(apk, archive.index(), "en-US");
    vm.framework.manifest.resources = id -> {
      var v = vm.resources.resolve(id, 0);
      return v == null ? 0 : v.data();
    };
    DisplayControls.device(vm.framework, "phone");
    return vm;
  }

  private static void restoreInto(Vm vm, Apk archive, ArtCheckpoint.Snapshot snap) throws Exception {
    ArtCheckpoint.restoreEnvironment(vm, vm.framework, snap);
    ArtCheckpoint.restoreData(vm, snap);
    vm.framework.application(archive.manifest().application());
    ArtCheckpoint.restoreStack(vm, vm.framework, snap);
  }

  private static Obj bundleWithBinder(Vm vm, Obj binder) {
    Obj b = vm.construct(Extras.BUNDLE);
    vm.call(b, "putBinder", "(Ljava/lang/String;Landroid/os/IBinder;)V", "b", binder);
    return b;
  }

  private static int intField(Obj o, String name) {
    DexClass.Field f = ((Inst) o).cls.field(name, "I", false);
    return (int) ((Inst) o).prims[f.slot()];
  }

  private static String readText(Vm vm, String path) throws IOException {
    return new String(vm.storage.read(path), StandardCharsets.UTF_8);
  }

  private static String querySingle(Vm vm, Obj sqlDb, String sql) {
    Obj cursor = (Obj) vm.call(sqlDb, "rawQuery", "(Ljava/lang/String;[Ljava/lang/String;)" + Cursors.CURSOR, sql, null);
    try {
      check((int) vm.call(cursor, "moveToFirst", "()Z") != 0, "cursor has row");
      return (String) vm.call(cursor, "getString", "(I)Ljava/lang/String;", 0);
    } finally {
      vm.call(cursor, "close", "()V");
    }
  }

  private static Path writeZip(Path path, byte[] artState) throws IOException {
    try (ZipOutputStream zos = new ZipOutputStream(Files.newOutputStream(path))) {
      zos.putNextEntry(new ZipEntry(ArtCheckpoint.ENTRY));
      zos.write(artState);
      zos.closeEntry();
    }
    return path;
  }

  private static byte[] concat(byte[] a, byte[] b) {
    byte[] out = Arrays.copyOf(a, a.length + b.length);
    System.arraycopy(b, 0, out, a.length, b.length);
    return out;
  }

  @FunctionalInterface private interface IoRun { void run() throws Exception; }

  private static void expectIoError(String expected, IoRun r) throws Exception {
    try {
      r.run();
    } catch (IOException e) {
      check(e.getMessage() != null && e.getMessage().contains(expected), "expected '" + expected + "', got: " + e.getMessage());
      return;
    }
    throw new AssertionError("expected IOException containing: " + expected);
  }

  private static void expectArgError(String expected, String... args) {
    try {
      new Main().parse(args);
    } catch (IllegalArgumentException e) {
      check(e.getMessage() != null && e.getMessage().contains(expected), "expected '" + expected + "', got: " + e.getMessage());
      return;
    }
    throw new AssertionError("expected IllegalArgumentException containing: " + expected);
  }

  private static void check(boolean ok, String msg) {
    if (!ok) throw new AssertionError(msg);
  }

  private static void deleteTree(Path root) throws IOException {
    if (!Files.exists(root)) return;
    try (var s = Files.walk(root)) {
      s.sorted(Comparator.reverseOrder()).forEach(p -> { try { Files.deleteIfExists(p); } catch (IOException ignored) {} });
    }
  }
}
