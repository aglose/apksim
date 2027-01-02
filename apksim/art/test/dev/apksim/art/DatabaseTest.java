package dev.apksim.art;

import java.util.*;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.*;

public final class DatabaseTest {
  private static void expect(Object value, Object expected) {
    if (!Objects.deepEquals(value, expected)) throw new AssertionError(value + " != " + expected);
  }
  private static void transactions(Path path) throws Exception {
    Apk apk = Apk.read(path);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.resources.configure(path, "en-US");
    try (var databases = vm.framework.database; var workers = vm.threads) {
      Vm.Obj helper = vm.allocate("Ldev/apksim/composeapp/Db;");
      vm.call(helper, "<init>", "(Landroid/content/Context;)V", vm.allocate("Landroid/content/Context;"));
      Object db = vm.call(helper, "getWritableDatabase", "()Landroid/database/sqlite/SQLiteDatabase;");
      Object query = vm.call(db, "query",
          "(Ljava/lang/String;[Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Landroid/database/Cursor;",
          "trips", new String[]{"title"}, "id = ?", new String[]{"1"}, null, null, "id DESC");
      expect(vm.call(query, "moveToFirst", "()Z"), 1);
      expect(vm.call(query, "getString", "(I)Ljava/lang/String;", 0), "Italian vacation");
      vm.call(query, "close", "()V");
      Object stmt = vm.call(db, "compileStatement", "(Ljava/lang/String;)Landroid/database/sqlite/SQLiteStatement;",
          "SELECT count(*) FROM trips WHERE id = ?");
      vm.call(stmt, "bindLong", "(IJ)V", 1, 1L);
      expect(vm.call(stmt, "simpleQueryForLong", "()J"), 1L);
      vm.call(stmt, "clearBindings", "()V");
      expect(vm.call(stmt, "simpleQueryForLong", "()J"), 0L);
      vm.call(stmt, "close", "()V");
      vm.call(db, "beginTransaction", "()V");
      vm.call(helper, "rename", "(JLjava/lang/String;)V", 1L, "uncommitted");
      CountDownLatch entered = new CountDownLatch(1);
      FutureTask<Object> task = new FutureTask<>(() -> {
        expect(vm.call(db, "inTransaction", "()Z"), 0);
        entered.countDown();
        vm.call(helper, "rename", "(JLjava/lang/String;)V", 2L, "committed");
        return vm.call(db, "rawQuery", "(Ljava/lang/String;[Ljava/lang/String;)Landroid/database/Cursor;",
            "select title from trips order by id", null);
      });
      Thread t = new Thread(task);
      t.setDaemon(true);
      t.start();
      try {
        if (!entered.await(5, TimeUnit.SECONDS)) throw new AssertionError("missing database worker");
        try { task.get(100, TimeUnit.MILLISECONDS); throw new AssertionError("cross-thread transaction"); }
        catch (TimeoutException expected) {}
      } finally {
        vm.call(db, "endTransaction", "()V"); // roll back only this thread's update
      }
      Object cursor = task.get(5, TimeUnit.SECONDS);
      for (String name : List.of("Italian vacation", "committed")) {
        expect(vm.call(cursor, "moveToNext", "()Z"), 1);
        expect(vm.call(cursor, "getString", "(I)Ljava/lang/String;", 0), name);
      }
      vm.call(cursor, "close", "()V");
    }
  }

  private static void deepDirectory() throws Exception {
    Path root = Files.createTempDirectory("art-sqlite");
    try {
      Path dir = Files.createDirectories(root.resolve("a".repeat(130)).resolve("b".repeat(130)));
      Path main = Files.createFile(dir.resolve("main.db")), other = Files.createFile(dir.resolve("other.db"));
      Vm vm = new Vm(List.of(), "guest");
      try (var databases = vm.framework.database; var threads = vm.threads) {
        databases.new Db(vm, "main.db", main, 0, null).use(false, c -> {
          expect(c.one("PRAGMA journal_mode=wal", new Object[0], true), "wal");
          c.execute("CREATE TABLE t(x)");
          c.attach(other.toString(), "other");
          c.execute("CREATE TABLE other.t(x)");
          return null;
        });
      }
      expect(Files.size(main) > 0 && Files.size(other) > 0, true);
    } finally {
      try (var files = Files.walk(root)) {
        for (Path file : files.sorted(Comparator.reverseOrder()).toList()) Files.delete(file);
      }
    }
  }

  public static void main(String[] args) throws Exception {
    if (java.io.File.separatorChar == '\\') deepDirectory();
    if (args.length != 0) transactions(Path.of(args[0]));
    try (Database.Connection db = Database.connect()) {
      db.run("CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT UNIQUE, number REAL, content BLOB)");
      byte[] bytes = {0, 1, 2, -1};
      String name = "Café\0🍏";
      expect(db.run("INSERT INTO people (name, number, content) VALUES (?, ?, ?)", name, 2.5, bytes).lastId(), 1L);
      expect(db.run("SELECT * FROM people").rows().get(0), new Object[]{1L, name, 2.5, bytes});
      db.run("BEGIN");
      expect(db.run("UPDATE people SET name=? WHERE id=?", "new", 1L).changes(), 1);
      db.run("ROLLBACK");
      expect(db.run("SELECT name FROM people").rows().get(0)[0], name);
      expect(db.run("SELECT NULL, ?, ?", "", new byte[0]).rows().get(0), new Object[]{null, "", new byte[0]});
      expect(db.run("SELECT ?, ?", 0, false).rows().get(0), new Object[]{0L, 0L}); // a boxed zero is a number, not null
      expect(db.run("PRAGMA query_only").rows().get(0)[0], 0L);
      db.run("PRAGMA temp_store = FILE"); // Android's build always keeps them in memory
      expect(db.run("PRAGMA temp_store").rows().get(0)[0], 2L);
      db.run("PRAGMA recursive_triggers = 1");
      for (String sql : List.of("ATTACH '/etc/hosts' AS second", "VACUUM INTO '/tmp/copy'", "PRAGMA temp_store_directory = '/tmp'", "PRAGMA writable_schema = ON", "select load_extension('')")) {
        try { db.run(sql); throw new AssertionError("accepted " + sql); }
        catch (Database.Error expected) {}
      }
    }
    System.out.println("SQLite checks passed");
  }
}
