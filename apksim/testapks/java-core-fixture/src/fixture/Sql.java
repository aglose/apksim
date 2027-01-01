package fixture;

import static fixture.Check.*;

import android.content.ContentValues;
import android.content.Context;
import android.database.*;
import android.database.sqlite.*;
import android.os.CancellationSignal;
import android.os.OperationCanceledException;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;

/** SQLite as Room, SQLDelight and plain SQLiteOpenHelper apps use it. */
public final class Sql {
  static final class Helper extends SQLiteOpenHelper {
    final List<String> calls = new ArrayList<>();
    final int version;
    Helper(Context c, String name, int version) { super(c, name, null, version); this.version = version; }
    @Override public void onConfigure(SQLiteDatabase db) { calls.add("configure"); db.setForeignKeyConstraintsEnabled(true); }
    @Override public void onCreate(SQLiteDatabase db) {
      calls.add("create " + db.inTransaction());
      db.execSQL("CREATE TABLE person (_id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE, height REAL, photo BLOB)");
      db.execSQL("CREATE TABLE pet (_id INTEGER PRIMARY KEY, owner INTEGER REFERENCES person(_id) ON DELETE CASCADE, name TEXT)");
      db.execSQL("CREATE TABLE log (what TEXT)");
      db.execSQL("CREATE TRIGGER person_added AFTER INSERT ON person BEGIN INSERT INTO log VALUES ('added ' || NEW.name); END");
    }
    @Override public void onUpgrade(SQLiteDatabase db, int from, int to) {
      calls.add("upgrade " + from + " " + to);
      db.execSQL("ALTER TABLE person ADD COLUMN city TEXT DEFAULT 'Oslo'");
    }
    @Override public void onOpen(SQLiteDatabase db) { calls.add("open"); }
  }

  private static ContentValues person(String name, Double height) {
    ContentValues v = new ContentValues();
    v.put("name", name);
    v.put("height", height);
    return v;
  }

  private static String one(SQLiteDatabase db, String sql, String... args) {
    try (Cursor c = db.rawQuery(sql, args)) { return c.moveToFirst() ? c.getString(0) : "nothing"; }
  }

  public static void run(Context context) throws Exception {
    helper(context);
    cursors(context);
    transactions(context);
    log(context);
    files(context);
    large(context);
    text(context);
    custom();
  }

  private static void helper(Context context) {
    Helper helper = new Helper(context, "people.db", 1);
    SQLiteDatabase db = helper.getWritableDatabase();
    same(Arrays.asList("configure", "create true", "open"), helper.calls);
    yes(db == helper.getReadableDatabase(), "one database per helper");
    same(1, db.getVersion());
    long ada = db.insert("person", null, person("Ada", 1.65));
    same(1L, ada);
    same("added Ada", one(db, "SELECT what FROM log"));
    same(-1L, db.insert("person", null, person("Ada", 1.7))); // logged, not thrown
    SQLiteConstraintException twice = fails(SQLiteConstraintException.class, () -> db.insertOrThrow("person", null, person("Ada", 1.7)));
    yes(twice.getMessage().startsWith("UNIQUE constraint failed: person.name (code 2067 SQLITE_CONSTRAINT_UNIQUE"), twice.getMessage());
    same(-1L, db.insertWithOnConflict("person", null, person("Ada", 1.7), SQLiteDatabase.CONFLICT_IGNORE));
    long replaced = db.insertWithOnConflict("person", null, person("Ada", 1.8), SQLiteDatabase.CONFLICT_REPLACE);
    yes(replaced > ada, "replace makes a new row");
    same("1.8", one(db, "SELECT height FROM person WHERE name = ?", "Ada"));
    ContentValues pet = new ContentValues();
    pet.put("owner", replaced);
    pet.put("name", "Rex");
    db.insertOrThrow("pet", null, pet);
    pet.put("owner", 99);
    pet.remove("_id");
    fails(SQLiteConstraintException.class, () -> db.insertOrThrow("pet", null, pet));
    same(1, db.delete("person", "name = ?", new String[]{"Ada"}));
    same("0", one(db, "SELECT count(*) FROM pet")); // the cascade
    same(0, db.update("person", person("Bob", 2.0), "_id = ?", new String[]{"5"}));
    fails(IllegalArgumentException.class, () -> db.update("person", new ContentValues(), null, null));
    helper.close();
    yes(!db.isOpen(), "closed with its helper");
    fails(IllegalStateException.class, () -> db.rawQuery("SELECT 1", null));

    Helper next = new Helper(context, "people.db", 3);
    next.getWritableDatabase().insert("person", null, person("Cat", null));
    same(Arrays.asList("configure", "upgrade 1 3", "open"), next.calls);
    same("Oslo", one(next.getWritableDatabase(), "SELECT city FROM person"));
    next.close();
    SQLiteException down = fails(SQLiteException.class, () -> new Helper(context, "people.db", 2).getWritableDatabase());
    same("Can't downgrade database from version 3 to 2", down.getMessage());
    yes(Arrays.asList(context.databaseList()).contains("people.db"), "listed");
    yes(context.deleteDatabase("people.db") && !context.getDatabasePath("people.db").exists(), "deleted");
  }

  private static void cursors(Context context) {
    SQLiteDatabase db = SQLiteDatabase.create(null);
    db.execSQL("CREATE TABLE t (a, B, c)");
    db.execSQL("INSERT INTO t VALUES (?, ?, ?)", new Object[]{1L << 40, 1234567.891, new byte[]{1, 2}});
    db.execSQL("INSERT INTO t VALUES (?, ?, ?)", new Object[]{"12abc", null, true});
    Cursor c = db.query("t", null, null, null, null, null, "rowid");
    same(2, c.getCount());
    same(-1, c.getPosition());
    CursorIndexOutOfBoundsException before = fails(CursorIndexOutOfBoundsException.class, () -> c.getString(0));
    same("Index -1 requested, with a size of 2", before.getMessage());
    yes(c.moveToNext(), "first row");
    same(1L << 40, c.getLong(0));
    same(0, c.getInt(0));
    same("1099511627776", c.getString(0));
    same("1.23457e+06", c.getString(1)); // a window prints reals with %g
    same(1234567.891, c.getDouble(1));
    same(1234567L, c.getLong(1));
    same(new byte[]{1, 2}, c.getBlob(2));
    same(Cursor.FIELD_TYPE_BLOB, c.getType(2));
    fails(SQLiteException.class, () -> c.getString(2));
    same(1, c.getColumnIndex("B"));
    same(-1, c.getColumnIndex("b")); // SQLiteCursor compares names exactly
    same(1, c.getColumnIndex("t.B"));
    fails(IllegalArgumentException.class, () -> c.getColumnIndexOrThrow("none"));
    yes(c.moveToNext() && c.isLast(), "second row");
    same(12, c.getInt(0));
    same(12.0, c.getDouble(0));
    yes(c.isNull(1), "null");
    same(0L, c.getLong(1));
    same(null, c.getString(1));
    same(1, c.getInt(2));
    same(new byte[]{'1', '2', 'a', 'b', 'c', 0}, c.getBlob(0));
    fails(IllegalStateException.class, () -> c.getString(7));
    yes(!c.moveToNext() && c.isAfterLast(), "the end");
    CursorWrapper wrapper = new CursorWrapper(c) {
      @Override public String getString(int column) { return "<" + super.getString(column) + ">"; }
    };
    yes(wrapper.moveToFirst(), "wrapped");
    same("<1099511627776>", wrapper.getString(0));
    List<String> events = new ArrayList<>();
    c.registerDataSetObserver(new DataSetObserver() {
      @Override public void onChanged() { events.add("changed"); }
      @Override public void onInvalidated() { events.add("invalidated"); }
    });
    c.requery();
    c.close();
    c.close();
    same(Arrays.asList("changed", "invalidated"), events);
    yes(c.isClosed(), "closed");
    fails(IllegalStateException.class, c::getCount);
    SQLiteException missing = fails(SQLiteException.class, () -> db.rawQuery("SELECT * FROM nowhere", null));
    same("no such table: nowhere (code 1 SQLITE_ERROR[1]): , while compiling: SELECT * FROM nowhere", missing.getMessage());
    IllegalArgumentException many = fails(IllegalArgumentException.class, () -> db.rawQuery("SELECT 1", new String[]{"x"}));
    same("Too many bind arguments.  1 arguments were provided but the statement needs 0 arguments.", many.getMessage());
    fails(SQLiteException.class, () -> db.execSQL("SELECT 1"));

    SQLiteStatement s = db.compileStatement("INSERT INTO t (a, c) VALUES (?, ?)");
    s.bindString(1, "x");
    long id = s.executeInsert();
    same(3L, id);
    fails(IllegalArgumentException.class, () -> s.bindLong(3, 1));
    s.close();
    SQLiteStatement u = db.compileStatement("UPDATE t SET b = 1 WHERE a = ?");
    u.bindString(1, "x");
    same(1, u.executeUpdateDelete());
    same(3L, DatabaseUtils.queryNumEntries(db, "t"));
    same(1L, DatabaseUtils.longForQuery(db, "SELECT count(*) FROM t WHERE a = ?", new String[]{"x"}));
    fails(SQLiteDoneException.class, () -> db.compileStatement("SELECT a FROM t WHERE 0").simpleQueryForString());
    db.execSQL("CREATE VIRTUAL TABLE notes USING fts4(body)");
    db.execSQL("INSERT INTO notes VALUES ('the quick brown fox')");
    same("the quick brown fox", one(db, "SELECT body FROM notes WHERE notes MATCH ?", "quick"));

    CancellationSignal signal = new CancellationSignal();
    signal.cancel();
    fails(OperationCanceledException.class, () -> db.rawQuery("SELECT 1", null, signal));
    db.close();

    MatrixCursor m = new MatrixCursor(new String[]{"id", "name"});
    m.addRow(new Object[]{1, "a"});
    m.addRow(Arrays.asList(2L, null));
    m.newRow().add(3).add("c");
    m.newRow().add("name", "d");
    MergeCursor both = new MergeCursor(new Cursor[]{m, null, new MatrixCursor(new String[]{"id", "name"})});
    same(4, both.getCount());
    StringBuilder out = new StringBuilder();
    while (both.moveToNext()) out.append(both.getInt(0)).append(both.getString(both.getColumnIndexOrThrow("name"))).append(' ');
    same("1a 2null 3c 0d ", out.toString());
  }

  private static void transactions(Context context) throws Exception {
    SQLiteDatabase db = context.openOrCreateDatabase("tx.db", Context.MODE_PRIVATE, null);
    db.execSQL("CREATE TABLE t (a)");
    List<String> events = new ArrayList<>();
    SQLiteTransactionListener listener = new SQLiteTransactionListener() {
      @Override public void onBegin() { events.add("begin"); }
      @Override public void onCommit() { events.add("commit"); }
      @Override public void onRollback() { events.add("rollback"); }
    };
    db.beginTransactionWithListener(listener);
    db.execSQL("INSERT INTO t VALUES (1)");
    db.beginTransactionNonExclusive();
    db.execSQL("INSERT INTO t VALUES (2)");
    db.setTransactionSuccessful();
    db.endTransaction();
    yes(db.inTransaction(), "the outer one goes on");
    db.setTransactionSuccessful();
    fails(IllegalStateException.class, db::setTransactionSuccessful);
    db.endTransaction();
    same("2", one(db, "SELECT count(*) FROM t"));
    db.beginTransactionWithListener(listener);
    db.beginTransaction();
    db.execSQL("DELETE FROM t");
    db.endTransaction(); // not successful, so neither is the outer one
    db.setTransactionSuccessful();
    db.endTransaction();
    same("2", one(db, "SELECT count(*) FROM t"));
    same(Arrays.asList("begin", "commit", "begin", "rollback"), events);
    fails(IllegalStateException.class, db::endTransaction);
    db.execSQL("BEGIN IMMEDIATE TRANSACTION"); // as SQLDelight's and Room's drivers may
    yes(db.inTransaction(), "begun in SQL");
    db.execSQL("INSERT INTO t VALUES (3)");
    db.execSQL("SAVEPOINT one");
    db.execSQL("INSERT INTO t VALUES (4)");
    db.execSQL("ROLLBACK TO one");
    db.execSQL("COMMIT");
    same("3", one(db, "SELECT count(*) FROM t"));

    db.beginTransaction();
    ExecutorService other = Executors.newSingleThreadExecutor();
    Future<String> waiting = other.submit(() -> one(db, "SELECT count(*) FROM t"));
    db.execSQL("INSERT INTO t VALUES (5)");
    fails(TimeoutException.class, () -> waiting.get(100, TimeUnit.MILLISECONDS)); // one connection without a log
    db.setTransactionSuccessful();
    db.endTransaction();
    same("4", waiting.get(5, TimeUnit.SECONDS));
    other.shutdown();
    db.close();
  }

  private static void log(Context context) throws Exception {
    File file = context.getDatabasePath("log.db");
    SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null);
    yes(db.enableWriteAheadLogging() && db.isWriteAheadLoggingEnabled(), "WAL");
    same("wal", one(db, "PRAGMA journal_mode"));
    db.execSQL("CREATE TABLE t (a)");
    db.beginTransactionNonExclusive();
    db.execSQL("INSERT INTO t VALUES (1)");
    ExecutorService other = Executors.newSingleThreadExecutor();
    same("0", other.submit(() -> one(db, "SELECT count(*) FROM t")).get(5, TimeUnit.SECONDS)); // reads what was committed
    db.setTransactionSuccessful();
    db.endTransaction();
    same("1", other.submit(() -> one(db, "SELECT count(*) FROM t")).get(5, TimeUnit.SECONDS));
    other.shutdown();
    // A second database on the same file sees the first one's rows.
    SQLiteDatabase second = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READONLY);
    same("1", one(second, "SELECT count(*) FROM t"));
    yes(second.isReadOnly(), "read only");
    fails(SQLiteReadOnlyDatabaseException.class, () -> second.execSQL("INSERT INTO t VALUES (2)"));
    second.close();
    yes(!SQLiteDatabase.create(null).enableWriteAheadLogging(), "none in memory");
    db.close();
  }

  private static byte[] read(File file) throws IOException {
    try (InputStream in = new FileInputStream(file)) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      byte[] buffer = new byte[4096];
      for (int n; (n = in.read(buffer)) > 0;) out.write(buffer, 0, n);
      return out.toByteArray();
    }
  }

  /** A database is a file: copied from assets, backed up, attached, damaged. */
  private static void files(Context context) throws Exception {
    File log = context.getDatabasePath("log.db"), copy = context.getDatabasePath("copy.db");
    byte[] bytes = read(log);
    yes(bytes.length > 0 && new String(bytes, 0, 15, "US-ASCII").equals("SQLite format 3"), "a database file");
    try (OutputStream out = new FileOutputStream(copy)) { out.write(bytes); }
    SQLiteDatabase db = SQLiteDatabase.openDatabase(copy.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
    same("1", one(db, "SELECT count(*) FROM t"));
    db.execSQL("ATTACH DATABASE '" + log.getPath() + "' AS other");
    db.execSQL("INSERT INTO other.t VALUES (7)");
    same("2", one(db, "SELECT count(*) FROM other.t"));
    same(2, db.getAttachedDbs().size());
    db.execSQL("DETACH DATABASE other");
    same("android_metadata", one(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'android%'"));
    db.close();
    fails(SQLiteException.class, () -> SQLiteDatabase.openDatabase(copy.getPath() + ".none", null, SQLiteDatabase.OPEN_READWRITE));
    try (OutputStream out = new FileOutputStream(copy)) { out.write(new byte[8192]); out.write(1); }
    same(0, new Helper(context, "copy.db", 1).getWritableDatabase().rawQuery("SELECT * FROM person", null).getCount()); // replaced by an empty one
    yes(SQLiteDatabase.deleteDatabase(copy) && !copy.exists(), "deleted");
  }

  private static void large(Context context) {
    SQLiteDatabase db = context.openOrCreateDatabase("large.db", 0, null);
    db.execSQL("CREATE TABLE t (n INTEGER, s TEXT)");
    db.beginTransaction();
    SQLiteStatement insert = db.compileStatement("INSERT INTO t VALUES (?, ?)");
    char[] pad = new char[1000];
    Arrays.fill(pad, 'x');
    String text = new String(pad);
    for (int i = 0; i < 6000; i++) {
      insert.bindLong(1, i);
      insert.bindString(2, text);
      insert.executeInsert();
    }
    db.setTransactionSuccessful();
    db.endTransaction();
    Cursor c = db.query("t", new String[]{"n", "s"}, null, null, null, null, "n");
    same(6000, c.getCount()); // three windows
    long sum = 0;
    while (c.moveToNext()) sum += c.getLong(0) + c.getString(1).length() - 1000;
    same(6000L * 5999 / 2, sum);
    yes(c.moveToPosition(10), "back");
    same(10, c.getInt(0));
    yes(c.moveToLast() && c.moveToPrevious(), "from the end");
    same(5998, c.getInt(0));
    c.close();
    db.execSQL("INSERT INTO t VALUES (-1, ?)", new Object[]{new byte[3 << 20]});
    fails(SQLiteBlobTooBigException.class, () -> one(db, "SELECT s FROM t WHERE n = -1"));
    db.close();
  }

  private static void text(Context context) {
    same("'it''s'", DatabaseUtils.sqlEscapeString("it's"));
    same("(a) AND (b)", DatabaseUtils.concatenateWhere("a", "b"));
    SQLiteQueryBuilder q = new SQLiteQueryBuilder();
    q.setTables("t");
    q.setDistinct(true);
    q.appendWhere("a=1");
    Map<String, String> map = new HashMap<>();
    map.put("x", "a AS x");
    q.setProjectionMap(map);
    same("SELECT DISTINCT a AS x FROM t WHERE (a=1) AND (b=2) ORDER BY a LIMIT 5",
        q.buildQuery(new String[]{"x"}, "b=2", null, null, "a", "5"));
    fails(IllegalArgumentException.class, () -> q.buildQuery(new String[]{"y"}, null, null, null, null, null));
    ContentValues v = new ContentValues();
    v.put("n", "17");
    v.put("flag", true);
    same(17, v.getAsInteger("n"));
    same(true, v.getAsBoolean("flag"));
    same(null, v.getAsInteger("flag"));
    int count = 0;
    for (Map.Entry<String, Object> e : v.valueSet()) count += e.getKey().length();
    same(5, count);
    same(v, new ContentValues(v));
    SQLiteDatabase db = SQLiteDatabase.create(null);
    db.execSQL("CREATE TABLE w (s TEXT COLLATE LOCALIZED)");
    for (String s : new String[]{"b", "\u00c4", "a", "c"}) db.execSQL("INSERT INTO w VALUES (?)", new Object[]{s});
    StringBuilder order = new StringBuilder();
    try (Cursor c = db.rawQuery("SELECT s FROM w ORDER BY s, rowid", null)) { while (c.moveToNext()) order.append(c.getString(0)); }
    same("\u00c4abc", order.toString());
  }

  /** An app's own cursor gets its positions from AbstractCursor. */
  private static void custom() {
    AbstractCursor c = new AbstractCursor() {
      @Override public int getCount() { return 3; }
      @Override public String[] getColumnNames() { return new String[]{"Square"}; }
      @Override public String getString(int column) { return "" + mPos * mPos; }
      @Override public short getShort(int column) { return 0; }
      @Override public int getInt(int column) { return mPos * mPos; }
      @Override public long getLong(int column) { return getInt(column); }
      @Override public float getFloat(int column) { return getInt(column); }
      @Override public double getDouble(int column) { return getInt(column); }
      @Override public boolean isNull(int column) { return false; }
    };
    int sum = 0;
    while (c.moveToNext()) sum += c.getInt(c.getColumnIndex("square"));
    same(5, sum);
    yes(c.moveToFirst() && c.isFirst() && c.getColumnCount() == 1, "positions");
    CursorWindow window = new CursorWindow("copy");
    c.fillWindow(1, window);
    same(2, window.getNumRows());
    same("4", window.getString(2, 0));
  }
}
