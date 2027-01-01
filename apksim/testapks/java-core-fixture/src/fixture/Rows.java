package fixture;

import static fixture.Check.*;

import android.content.*;
import android.database.*;
import android.database.sqlite.*;
import android.net.Uri;
import java.util.*;

/** Observers, DatabaseUtils, joined cursors and what cursors do besides reading. */
public final class Rows {
  /** As libraries with their own SQLite have it. */
  static final class Own extends android.database.Observable<Runnable> {
    void tell() { for (Runnable r : new ArrayList<>(mObservers)) r.run(); }
  }

  public static void run(Context context) throws Throwable {
    observers(context);
    SQLiteDatabase db = SQLiteDatabase.create(null);
    db.execSQL("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, size REAL DEFAULT 1.5, data BLOB)");
    utils(db);
    joiner(db);
    db.close();
  }

  private static void observers(Context context) {
    List<String> log = new ArrayList<>();
    Own own = new Own();
    Runnable r = () -> log.add("run");
    own.registerObserver(r);
    fails(IllegalStateException.class, () -> own.registerObserver(r));
    fails(IllegalArgumentException.class, () -> own.registerObserver(null));
    own.tell();
    own.unregisterObserver(r);
    fails(IllegalStateException.class, () -> own.unregisterObserver(r));
    own.registerObserver(r);
    own.unregisterAll();
    own.tell();
    same(List.of("run"), log);

    log.clear();
    DataSetObservable data = new DataSetObservable();
    data.registerObserver(new DataSetObserver() { @Override public void onChanged() { log.add("changed"); } });
    data.notifyChanged();
    data.notifyInvalidated();
    ContentObservable content = new ContentObservable();
    ContentObserver simple = new ContentObserver(null) { @Override public void onChange(boolean self) { log.add("simple " + self); } };
    ContentObserver flags = new ContentObserver(null) {
      @Override public boolean deliverSelfNotifications() { return true; }
      @Override public void onChange(boolean self, Uri uri, int flags) { log.add(self + " " + uri + " " + flags); }
    };
    content.registerObserver(simple);
    content.registerObserver(flags);
    content.dispatchChange(false, Uri.parse("content://a/1"));
    content.dispatchChange(true, null);
    same(List.of("changed", "simple false", "false content://a/1 0", "true null 0"), log);

    log.clear();
    Uri one = Uri.parse("content://rows.test/one"), two = Uri.parse("content://rows.test/two");
    ContentObserver many = new ContentObserver(null) {
      @Override public void onChange(boolean self, Collection<Uri> uris, int flags) { log.add(uris + " " + flags); }
    };
    ContentResolver resolver = context.getContentResolver();
    resolver.registerContentObserver(one, false, many);
    resolver.notifyChange(one, null, ContentResolver.NOTIFY_UPDATE);
    resolver.unregisterContentObserver(many);
    same(List.of("[content://rows.test/one] " + ContentResolver.NOTIFY_UPDATE), log);

    log.clear();
    MatrixCursor c = new MatrixCursor(new String[]{"a"});
    c.addRow(new Object[]{"text"});
    c.setNotificationUris(resolver, List.of(one, two));
    same(one, c.getNotificationUri());
    same(List.of(one, two), c.getNotificationUris());
    c.registerContentObserver(simple);
    resolver.notifyChange(two, null);
    same(List.of("simple false"), log);
    c.moveToFirst();
    CharArrayBuffer b = new CharArrayBuffer(2);
    c.copyStringToBuffer(0, b);
    same("text", new String(b.data, 0, b.sizeCopied));
    CrossProcessCursorWrapper w = new CrossProcessCursorWrapper(c);
    CursorWindow window = new CursorWindow("w");
    w.fillWindow(0, window);
    same(1, window.getNumRows());
    same("text", window.getString(0, 0));
    c.close();
  }

  private static void utils(SQLiteDatabase db) {
    DatabaseUtils.InsertHelper insert = new DatabaseUtils.InsertHelper(db, "t");
    int name = insert.getColumnIndex("name");
    for (String s : new String[]{"Ada", "Bob"}) {
      insert.prepareForInsert();
      insert.bind(name, s);
      check(insert.execute() > 0);
    }
    ContentValues v = new ContentValues();
    v.put("name", "O'Hara");
    v.put("data", new byte[]{1, 2});
    same(3L, insert.insert(v));
    fails(IllegalArgumentException.class, () -> insert.getColumnIndex("nope"));
    insert.close();
    same(3L, DatabaseUtils.queryNumEntries(db, "t"));
    same(1L, DatabaseUtils.queryNumEntries(db, "t", "name=?", new String[]{"Bob"}));
    same("Bob", DatabaseUtils.stringForQuery(db, "SELECT name FROM t WHERE id=?", new String[]{"2"}));
    same("'O''Hara'", DatabaseUtils.sqlEscapeString("O'Hara"));
    StringBuilder sql = new StringBuilder();
    DatabaseUtils.appendValueToSql(sql, true);
    DatabaseUtils.appendValueToSql(sql, null);
    DatabaseUtils.appendValueToSql(sql, 5);
    same("1NULL'5'", sql.toString());
    same("(a) AND (b)", DatabaseUtils.concatenateWhere("a", "b"));
    same(new String[]{"1", "2"}, DatabaseUtils.appendSelectionArgs(new String[]{"1"}, new String[]{"2"}));
    same(DatabaseUtils.STATEMENT_PRAGMA, DatabaseUtils.getSqlStatementType(" pragma x"));
    try (Cursor c = db.rawQuery("SELECT id, name, size, data FROM t ORDER BY id", null)) {
      c.moveToLast();
      ContentValues row = new ContentValues();
      DatabaseUtils.cursorRowToContentValues(c, row);
      same("O'Hara", row.getAsString("name"));
      same(new byte[]{1, 2}, row.getAsByteArray("data"));
      row.clear();
      DatabaseUtils.cursorIntToContentValues(c, "id", row, "k");
      DatabaseUtils.cursorDoubleToContentValuesIfPresent(c, row, "size");
      DatabaseUtils.cursorStringToContentValuesIfPresent(c, row, "none");
      same(3, row.getAsInteger("k"));
      same(1.5, row.getAsDouble("size"));
      same(2, row.size());
      c.moveToFirst();
      same("0 {\n   id=1\n   name=Ada\n   size=1.5\n   data=null\n}\n", DatabaseUtils.dumpCurrentRowToString(c));
    }
  }

  private static void joiner(SQLiteDatabase db) {
    try (Cursor a = db.rawQuery("SELECT name FROM t ORDER BY name", null); Cursor b = db.rawQuery("SELECT 'Bob' AS n UNION SELECT 'Zoe' ORDER BY n", null)) {
      StringBuilder out = new StringBuilder();
      for (CursorJoiner.Result r : new CursorJoiner(a, new String[]{"name"}, b, new String[]{"n"})) out.append(r).append(' ');
      same("LEFT BOTH LEFT RIGHT ", out.toString());
    }
  }
  private static void check(boolean ok) { yes(ok, "a check failed"); }
}
