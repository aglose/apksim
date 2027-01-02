package android.database;

import android.content.ContentValues;
import android.content.Context;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteProgram;
import android.database.sqlite.SQLiteStatement;
import android.os.ParcelFileDescriptor;
import java.io.PrintStream;
import java.text.CollationKey;
import java.text.Collator;
import java.util.Arrays;
import java.util.Locale;
import java.util.Map;

/** Small things around SQL and cursors. */
public class DatabaseUtils {
  public static final int STATEMENT_SELECT = 1, STATEMENT_UPDATE = 2, STATEMENT_ATTACH = 3, STATEMENT_BEGIN = 4, STATEMENT_COMMIT = 5,
      STATEMENT_ABORT = 6, STATEMENT_PRAGMA = 7, STATEMENT_DDL = 8, STATEMENT_UNPREPARED = 9, STATEMENT_OTHER = 99;

  public static String sqlEscapeString(String value) {
    StringBuilder out = new StringBuilder();
    appendEscapedSQLString(out, value);
    return out.toString();
  }
  public static void appendEscapedSQLString(StringBuilder sb, String sqlString) { sb.append('\'').append(sqlString.replace("'", "''")).append('\''); }
  public static void appendValueToSql(StringBuilder sql, Object value) {
    if (value == null) sql.append("NULL");
    else if (value instanceof Boolean) sql.append((Boolean) value ? '1' : '0');
    else appendEscapedSQLString(sql, value.toString());
  }
  public static String concatenateWhere(String a, String b) {
    return a == null || a.isEmpty() ? b : b == null || b.isEmpty() ? a : "(" + a + ") AND (" + b + ")";
  }
  public static String[] appendSelectionArgs(String[] originalValues, String[] newValues) {
    if (originalValues == null || originalValues.length == 0) return newValues;
    String[] all = Arrays.copyOf(originalValues, originalValues.length + newValues.length);
    System.arraycopy(newValues, 0, all, originalValues.length, newValues.length);
    return all;
  }

  /** @hide */
  public static int getTypeOfObject(Object o) {
    return o == null ? Cursor.FIELD_TYPE_NULL : o instanceof byte[] ? Cursor.FIELD_TYPE_BLOB : o instanceof Float || o instanceof Double ? Cursor.FIELD_TYPE_FLOAT
        : o instanceof Long || o instanceof Integer || o instanceof Short || o instanceof Byte ? Cursor.FIELD_TYPE_INTEGER : Cursor.FIELD_TYPE_STRING;
  }

  public static int getSqlStatementType(String sql) {
    String start = sql.trim();
    if (start.length() < 3) return STATEMENT_OTHER;
    switch (start.substring(0, 3).toUpperCase(Locale.ROOT)) {
      case "SEL": case "WIT": return STATEMENT_SELECT;
      case "INS": case "UPD": case "REP": case "DEL": return STATEMENT_UPDATE;
      case "ATT": return STATEMENT_ATTACH;
      case "COM": case "END": return STATEMENT_COMMIT;
      case "ROL": return start.toUpperCase(Locale.ROOT).contains(" TO ") ? STATEMENT_OTHER : STATEMENT_ABORT; // to a savepoint
      case "BEG": return STATEMENT_BEGIN;
      case "PRA": return STATEMENT_PRAGMA;
      case "CRE": case "DRO": case "ALT": return STATEMENT_DDL;
      case "ANA": case "DET": return STATEMENT_UNPREPARED;
      default: return STATEMENT_OTHER;
    }
  }

  public static void bindObjectToProgram(SQLiteProgram prog, int index, Object value) {
    if (value == null) prog.bindNull(index);
    else if (value instanceof Double || value instanceof Float) prog.bindDouble(index, ((Number) value).doubleValue());
    else if (value instanceof Number) prog.bindLong(index, ((Number) value).longValue());
    else if (value instanceof Boolean) prog.bindLong(index, (Boolean) value ? 1 : 0);
    else if (value instanceof byte[]) prog.bindBlob(index, (byte[]) value);
    else prog.bindString(index, value.toString());
  }

  public static String getCollationKey(String name) {
    try { return new String(key(name), "ISO-8859-1"); } catch (java.io.UnsupportedEncodingException e) { return ""; }
  }
  public static String getHexCollationKey(String name) {
    StringBuilder out = new StringBuilder();
    for (byte b : key(name)) out.append(String.format(Locale.ROOT, "%02x", b & 255));
    return out.toString();
  }
  private static byte[] key(String name) {
    Collator collator = Collator.getInstance();
    collator.setStrength(Collator.PRIMARY);
    CollationKey key = collator.getCollationKey(name);
    byte[] bytes = key.toByteArray();
    return bytes.length > 0 && bytes[bytes.length - 1] == 0 ? Arrays.copyOf(bytes, bytes.length - 1) : bytes;
  }

  // Queries for one value

  public static long queryNumEntries(SQLiteDatabase db, String table) { return queryNumEntries(db, table, null, null); }
  public static long queryNumEntries(SQLiteDatabase db, String table, String selection) { return queryNumEntries(db, table, selection, null); }
  public static long queryNumEntries(SQLiteDatabase db, String table, String selection, String[] selectionArgs) {
    return longForQuery(db, "select count(*) from " + table + (selection == null || selection.isEmpty() ? "" : " where " + selection), selectionArgs);
  }
  public static long longForQuery(SQLiteDatabase db, String query, String[] selectionArgs) {
    SQLiteStatement s = db.compileStatement(query);
    try { return longForQuery(s, selectionArgs); } finally { s.close(); }
  }
  public static long longForQuery(SQLiteStatement prog, String[] selectionArgs) { prog.bindAllArgsAsStrings(selectionArgs); return prog.simpleQueryForLong(); }
  public static String stringForQuery(SQLiteDatabase db, String query, String[] selectionArgs) {
    SQLiteStatement s = db.compileStatement(query);
    try { return stringForQuery(s, selectionArgs); } finally { s.close(); }
  }
  public static String stringForQuery(SQLiteStatement prog, String[] selectionArgs) { prog.bindAllArgsAsStrings(selectionArgs); return prog.simpleQueryForString(); }
  public static ParcelFileDescriptor blobFileDescriptorForQuery(SQLiteDatabase db, String query, String[] selectionArgs) {
    SQLiteStatement s = db.compileStatement(query);
    try { return blobFileDescriptorForQuery(s, selectionArgs); } finally { s.close(); }
  }
  public static ParcelFileDescriptor blobFileDescriptorForQuery(SQLiteStatement prog, String[] selectionArgs) { prog.bindAllArgsAsStrings(selectionArgs); return prog.simpleQueryForBlobFileDescriptor(); }

  public static void createDbFromSqlStatements(Context context, String dbName, int dbVersion, String sqlStatements) {
    SQLiteDatabase db = context.openOrCreateDatabase(dbName, 0, null);
    for (String statement : sqlStatements.split(";\n")) if (!statement.trim().isEmpty()) db.execSQL(statement);
    db.setVersion(dbVersion);
    db.close();
  }

  // Rows to values

  public static void cursorStringToContentValues(Cursor cursor, String field, ContentValues values) { cursorStringToContentValues(cursor, field, values, field); }
  public static void cursorStringToContentValues(Cursor cursor, String field, ContentValues values, String key) { values.put(key, cursor.getString(cursor.getColumnIndexOrThrow(field))); }
  public static void cursorStringToInsertHelper(Cursor cursor, String field, InsertHelper inserter, int index) { inserter.bind(index, cursor.getString(cursor.getColumnIndexOrThrow(field))); }
  public static void cursorIntToContentValues(Cursor cursor, String field, ContentValues values) { cursorIntToContentValues(cursor, field, values, field); }
  public static void cursorIntToContentValues(Cursor cursor, String field, ContentValues values, String key) {
    int column = cursor.getColumnIndex(field);
    values.put(key, cursor.isNull(column) ? null : (Integer) cursor.getInt(column));
  }
  public static void cursorLongToContentValues(Cursor cursor, String field, ContentValues values) { cursorLongToContentValues(cursor, field, values, field); }
  public static void cursorLongToContentValues(Cursor cursor, String field, ContentValues values, String key) {
    int column = cursor.getColumnIndex(field);
    values.put(key, cursor.isNull(column) ? null : (Long) cursor.getLong(column));
  }
  public static void cursorDoubleToCursorValues(Cursor cursor, String field, ContentValues values) { cursorDoubleToContentValues(cursor, field, values, field); }
  public static void cursorDoubleToContentValues(Cursor cursor, String field, ContentValues values, String key) {
    int column = cursor.getColumnIndex(field);
    values.put(key, cursor.isNull(column) ? null : (Double) cursor.getDouble(column));
  }
  private static boolean there(Cursor cursor, String column) { int i = cursor.getColumnIndex(column); return i >= 0 && !cursor.isNull(i); }
  public static void cursorStringToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getString(cursor.getColumnIndex(column))); }
  public static void cursorLongToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getLong(cursor.getColumnIndex(column))); }
  public static void cursorShortToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getShort(cursor.getColumnIndex(column))); }
  public static void cursorIntToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getInt(cursor.getColumnIndex(column))); }
  public static void cursorFloatToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getFloat(cursor.getColumnIndex(column))); }
  public static void cursorDoubleToContentValuesIfPresent(Cursor cursor, ContentValues values, String column) { if (there(cursor, column)) values.put(column, cursor.getDouble(cursor.getColumnIndex(column))); }
  public static void cursorRowToContentValues(Cursor cursor, ContentValues values) {
    String[] columns = cursor.getColumnNames();
    for (int i = 0; i < columns.length; i++) {
      if (cursor.getType(i) == Cursor.FIELD_TYPE_BLOB) values.put(columns[i], cursor.getBlob(i));
      else values.put(columns[i], cursor.getString(i));
    }
  }

  static void fill(Cursor cursor, int position, CursorWindow window) {
    if (position < 0 || position >= cursor.getCount()) return;
    int before = cursor.getPosition(), columns = cursor.getColumnCount();
    window.clear();
    window.setStartPosition(position);
    window.setNumColumns(columns);
    if (cursor.moveToPosition(position)) {
      rows:
      do {
        if (!window.allocRow()) break;
        for (int i = 0; i < columns; i++) {
          boolean fits;
          switch (cursor.getType(i)) {
            case Cursor.FIELD_TYPE_NULL: fits = window.putNull(position, i); break;
            case Cursor.FIELD_TYPE_INTEGER: fits = window.putLong(cursor.getLong(i), position, i); break;
            case Cursor.FIELD_TYPE_FLOAT: fits = window.putDouble(cursor.getDouble(i), position, i); break;
            case Cursor.FIELD_TYPE_BLOB: { byte[] v = cursor.getBlob(i); fits = v != null ? window.putBlob(v, position, i) : window.putNull(position, i); break; }
            default: { String v = cursor.getString(i); fits = v != null ? window.putString(v, position, i) : window.putNull(position, i); }
          }
          if (!fits) { window.freeLastRow(); break rows; }
        }
        position++;
      } while (cursor.moveToNext());
    }
    cursor.moveToPosition(before);
  }

  // For logs

  public static void dumpCursor(Cursor cursor) { dumpCursor(cursor, System.out); }
  public static void dumpCursor(Cursor cursor, PrintStream stream) { stream.print(dumpCursorToString(cursor)); }
  public static void dumpCursor(Cursor cursor, StringBuilder sb) {
    sb.append(">>>>> Dumping cursor ").append(cursor).append('\n');
    if (cursor != null) {
      int before = cursor.getPosition();
      cursor.moveToPosition(-1);
      while (cursor.moveToNext()) dumpCurrentRow(cursor, sb);
      cursor.moveToPosition(before);
    }
    sb.append("<<<<<\n");
  }
  public static String dumpCursorToString(Cursor cursor) { StringBuilder sb = new StringBuilder(); dumpCursor(cursor, sb); return sb.toString(); }
  public static void dumpCurrentRow(Cursor cursor) { dumpCurrentRow(cursor, System.out); }
  public static void dumpCurrentRow(Cursor cursor, PrintStream stream) { stream.print(dumpCurrentRowToString(cursor)); }
  public static void dumpCurrentRow(Cursor cursor, StringBuilder sb) {
    String[] names = cursor.getColumnNames();
    sb.append(cursor.getPosition()).append(" {\n");
    for (int i = 0; i < names.length; i++) {
      String value;
      try { value = cursor.getString(i); } catch (SQLException e) { value = "<unprintable>"; } // a blob
      sb.append("   ").append(names[i]).append('=').append(value).append('\n');
    }
    sb.append("}\n");
  }
  public static String dumpCurrentRowToString(Cursor cursor) { StringBuilder sb = new StringBuilder(); dumpCurrentRow(cursor, sb); return sb.toString(); }

  /** Many inserts into one table with one statement. */
  @Deprecated public static class InsertHelper {
    private final SQLiteDatabase db;
    private final String table;
    private java.util.HashMap<String, Integer> columns;
    private String sql;
    private SQLiteStatement insert, replace, current;

    public InsertHelper(SQLiteDatabase db, String tableName) { this.db = db; table = tableName; }

    private void read() {
      if (columns != null) return;
      java.util.HashMap<String, Integer> found = new java.util.HashMap<>();
      StringBuilder names = new StringBuilder(), values = new StringBuilder();
      try (Cursor c = db.rawQuery("PRAGMA table_info(" + table + ")", null)) {
        while (c.moveToNext()) {
          String name = c.getString(1), standard = c.getString(4);
          found.put(name, c.getPosition() + 1);
          names.append(c.getPosition() == 0 ? "" : ", ").append('\'').append(name).append('\'');
          values.append(c.getPosition() == 0 ? "" : ", ").append(standard == null ? "?" : "COALESCE(?, " + standard + ")");
        }
      }
      sql = " INTO " + table + " (" + names + ") VALUES (" + values + ");";
      columns = found;
    }
    private SQLiteStatement statement(boolean allowReplace) {
      read();
      if (allowReplace) return replace != null ? replace : (replace = db.compileStatement("INSERT OR REPLACE" + sql));
      return insert != null ? insert : (insert = db.compileStatement("INSERT" + sql));
    }
    private long put(ContentValues values, boolean allowReplace) {
      db.beginTransactionNonExclusive();
      try {
        SQLiteStatement s = statement(allowReplace);
        s.clearBindings();
        for (Map.Entry<String, Object> e : values.valueSet()) bindObjectToProgram(s, getColumnIndex(e.getKey()), e.getValue());
        long row = s.executeInsert();
        db.setTransactionSuccessful();
        return row;
      } catch (SQLException e) {
        android.util.Log.e("DatabaseUtils", "Error inserting " + values + " into table  " + table, e);
        return -1;
      } finally { db.endTransaction(); }
    }
    private SQLiteStatement prepared() {
      if (current == null) throw new IllegalStateException("you must prepare this inserter before calling execute");
      return current;
    }

    public int getColumnIndex(String key) {
      read();
      Integer index = columns.get(key);
      if (index == null) throw new IllegalArgumentException("column '" + key + "' is invalid");
      return index;
    }
    public void bind(int index, double value) { current.bindDouble(index, value); }
    public void bind(int index, float value) { current.bindDouble(index, value); }
    public void bind(int index, long value) { current.bindLong(index, value); }
    public void bind(int index, int value) { current.bindLong(index, value); }
    public void bind(int index, boolean value) { current.bindLong(index, value ? 1 : 0); }
    public void bindNull(int index) { current.bindNull(index); }
    public void bind(int index, byte[] value) { if (value == null) current.bindNull(index); else current.bindBlob(index, value); }
    public void bind(int index, String value) { if (value == null) current.bindNull(index); else current.bindString(index, value); }
    public long insert(ContentValues values) { return put(values, false); }
    public long replace(ContentValues values) { return put(values, true); }
    public void prepareForInsert() { current = statement(false); current.clearBindings(); }
    public void prepareForReplace() { current = statement(true); current.clearBindings(); }
    public long execute() {
      SQLiteStatement s = prepared();
      try { return s.executeInsert(); }
      catch (SQLException e) {
        android.util.Log.e("DatabaseUtils", "Error executing InsertHelper with table " + table, e);
        return -1;
      } finally { current = null; }
    }
    public void close() {
      if (insert != null) insert.close();
      if (replace != null) replace.close();
      insert = replace = null;
      columns = null;
    }
  }
}
