package dev.apksim.art;

import java.lang.foreign.*;
import java.lang.invoke.*;
import java.nio.file.Path;
import java.util.*;
import static java.lang.foreign.MemorySegment.NULL;
import static java.lang.foreign.ValueLayout.*;
import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * One connection to the system SQLite through the JDK 22+ foreign function API. No JDBC driver or extra process.
 * The caller names the host file. SQL cannot name one: the authorizer refuses it.
 */
final class Sqlite implements Database.Connection {
  private static final Linker LINKER = Linker.nativeLinker();
  private static final SymbolLookup LIB = library();

  private static SymbolLookup library() {
    String os = System.getProperty("os.name");
    if (os.startsWith("Windows"))
      return SymbolLookup.libraryLookup(Path.of(System.getenv("SystemRoot"), "System32", "winsqlite3.dll"), Arena.global());
    // System dylibs in the macOS dyld cache need not have a file for the Path overload to check.
    if (os.startsWith("Mac"))
      return SymbolLookup.libraryLookup("/usr/lib/libsqlite3.dylib", Arena.global());
    return SymbolLookup.libraryLookup("libsqlite3.so.0", Arena.global());
  }

  private static final int DONE = 101, ROW = 100, CACHED = 64;

  private static MethodHandle fn(String name, ValueLayout result, ValueLayout... args) {
    return LINKER.downcallHandle(LIB.find("sqlite3_" + name).orElseThrow(), FunctionDescriptor.of(result, args));
  }

  private static final MethodHandle
      OPEN = fn("open_v2", JAVA_INT, ADDRESS, ADDRESS, JAVA_INT, ADDRESS),
      RESET = fn("reset", JAVA_INT, ADDRESS),
      CLEAR = fn("clear_bindings", JAVA_INT, ADDRESS),
      CODE = fn("extended_errcode", JAVA_INT, ADDRESS),
      TOTAL = fn("total_changes", JAVA_INT, ADDRESS),
      READONLY = fn("stmt_readonly", JAVA_INT, ADDRESS),
      COLLATE = fn("create_collation_v2", JAVA_INT, ADDRESS, ADDRESS, JAVA_INT, ADDRESS, ADDRESS, ADDRESS),
      COLLATION_NEEDED = fn("collation_needed", JAVA_INT, ADDRESS, ADDRESS, ADDRESS),
      BUSY = fn("busy_timeout", JAVA_INT, ADDRESS, JAVA_INT),
      CLOSE = fn("close_v2", JAVA_INT, ADDRESS),
      AUTHORIZE = fn("set_authorizer", JAVA_INT, ADDRESS, ADDRESS, ADDRESS),
      LIMIT = fn("limit", JAVA_INT, ADDRESS, JAVA_INT, JAVA_INT),
      ERROR = fn("errmsg", ADDRESS, ADDRESS),
      PREPARE = fn("prepare_v2", JAVA_INT, ADDRESS, ADDRESS, JAVA_INT, ADDRESS, ADDRESS),
      FINALIZE = fn("finalize", JAVA_INT, ADDRESS),
      STEP = fn("step", JAVA_INT, ADDRESS),
      ARG_COUNT = fn("bind_parameter_count", JAVA_INT, ADDRESS),
      BIND_NULL = fn("bind_null", JAVA_INT, ADDRESS, JAVA_INT),
      BIND_LONG = fn("bind_int64", JAVA_INT, ADDRESS, JAVA_INT, JAVA_LONG),
      BIND_DOUBLE = fn("bind_double", JAVA_INT, ADDRESS, JAVA_INT, JAVA_DOUBLE),
      BIND_TEXT = fn("bind_text", JAVA_INT, ADDRESS, JAVA_INT, ADDRESS, JAVA_INT, ADDRESS),
      BIND_BLOB = fn("bind_blob", JAVA_INT, ADDRESS, JAVA_INT, ADDRESS, JAVA_INT, ADDRESS),
      COUNT = fn("column_count", JAVA_INT, ADDRESS),
      NAME = fn("column_name", ADDRESS, ADDRESS, JAVA_INT),
      TYPE = fn("column_type", JAVA_INT, ADDRESS, JAVA_INT),
      LONG = fn("column_int64", JAVA_LONG, ADDRESS, JAVA_INT),
      DOUBLE = fn("column_double", JAVA_DOUBLE, ADDRESS, JAVA_INT),
      BYTES = fn("column_bytes", JAVA_INT, ADDRESS, JAVA_INT),
      TEXT = fn("column_text", ADDRESS, ADDRESS, JAVA_INT),
      BLOB = fn("column_blob", ADDRESS, ADDRESS, JAVA_INT),
      ID = fn("last_insert_rowid", JAVA_LONG, ADDRESS),
      CHANGES = fn("changes", JAVA_INT, ADDRESS);
  private static final MethodHandle INTERRUPT =
      LINKER.downcallHandle(LIB.find("sqlite3_interrupt").orElseThrow(), FunctionDescriptor.ofVoid(ADDRESS));

  private static String string(MemorySegment address) {
    return address.equals(NULL) ? "" : address.reinterpret(1 << 20).getString(0);
  }

  private static final Set<String> FUNCTIONS = Set.of("load_extension", "fts3_tokenizer", "readfile", "writefile", "edit");
  // Search tables keep their contents in the database. Other modules may read host files.
  private static final Set<String> MODULES = Set.of("fts3", "fts4", "fts4aux", "fts5", "fts5vocab", "rtree", "rtree_i32", "geopoly");

  /**
   * The SQL an app may run. ATTACH would name a host file, so only this class attaches, after Database has turned
   * the app's path into a store of its own (userdata 1). An empty name is what VACUUM uses for its own copy.
   */
  private static int authorize(MemorySegment userdata, int op, MemorySegment a, MemorySegment b,
                               MemorySegment db, MemorySegment source) {
    try {
      return switch (op) {
        case 24 -> userdata.address() == 1 || !a.equals(NULL) && (string(a).isEmpty() || string(a).equals(":memory:")) ? 0 : 1;
        case 29, 30 -> MODULES.contains(string(b).toLowerCase(Locale.ROOT)) ? 0 : 1;
        case 19 -> switch (string(a).toLowerCase(Locale.ROOT)) {
          case "temp_store_directory", "data_store_directory" -> 1;
          case "writable_schema" -> b.equals(NULL) ? 0 : 1; // A wrong schema can crash the library, and with it this process.
          case "max_page_count" -> b.equals(NULL) || Long.parseLong(string(b).strip()) <= Database.MAX_PAGES ? 0 : 1;
          // Android's build always keeps temporary tables in memory and ignores the pragma.
          case "temp_store" -> b.equals(NULL) || "MEMORY".equalsIgnoreCase(string(b)) || "2".equals(string(b)) ? 0 : 2;
          default -> 0;
        };
        case 31 -> FUNCTIONS.contains(string(b).toLowerCase(Locale.ROOT)) ? 1 : 0;
        default -> 0;
      };
    } catch (Throwable ignored) { return 1; } // No exception can cross the native callback boundary.
  }

  // Android orders by the collations LOCALIZED (the device language) and UNICODE.
  private static final ThreadLocal<java.text.Collator> COLLATOR = ThreadLocal.withInitial(() -> {
    var collator = java.text.Collator.getInstance(Locale.getDefault());
    collator.setStrength(java.text.Collator.PRIMARY);
    return collator;
  });
  private static int compare(MemorySegment data, int n, MemorySegment a, int m, MemorySegment b) {
    try {
      return Integer.signum(COLLATOR.get().compare(new String(a.reinterpret(n).toArray(JAVA_BYTE), UTF_8),
          new String(b.reinterpret(m).toArray(JAVA_BYTE), UTF_8)));
    } catch (Throwable ignored) { return 0; }
  }
  private static void needed(MemorySegment data, MemorySegment db, int encoding, MemorySegment name) {
    try {
      String wanted = string(name).toUpperCase(Locale.ROOT);
      if (wanted.equals("LOCALIZED") || wanted.equals("UNICODE") || wanted.equals("PHONEBOOK")) {
        int code = (int) COLLATE.invokeExact(db, name, 1, NULL, Callbacks.COMPARE, NULL); // 1 is UTF-8
      }
    } catch (Throwable ignored) {} // The statement then reports an unknown collation.
  }

  private static MemorySegment stub(String method, FunctionDescriptor signature) {
    try {
      return LINKER.upcallStub(MethodHandles.lookup().findStatic(Sqlite.class, method, signature.toMethodType()), signature, Arena.global());
    } catch (ReflectiveOperationException e) { throw new ExceptionInInitializerError(e); }
  }
  private static final class Callbacks { // Made when a schema first names a collation.
    static final MemorySegment COMPARE = stub("compare", FunctionDescriptor.of(JAVA_INT, ADDRESS, JAVA_INT, ADDRESS, JAVA_INT, ADDRESS));
  }
  private static final MemorySegment POLICY = stub("authorize",
      FunctionDescriptor.of(JAVA_INT, ADDRESS, JAVA_INT, ADDRESS, ADDRESS, ADDRESS, ADDRESS));
  private static final MemorySegment NEEDED = stub("needed", FunctionDescriptor.ofVoid(ADDRESS, ADDRESS, JAVA_INT, ADDRESS));

  private record Prepared(MemorySegment stmt, Database.Info info) {}

  private volatile MemorySegment db = NULL;
  private final LinkedHashMap<String, Prepared> statements = new LinkedHashMap<>(16, 0.75f, true);

  /** Only host files allocated by Database reach here. Allow for journal suffixes before reaching MAX_PATH. */
  private static String filename(String file) {
    if (java.io.File.separatorChar != '\\') return file;
    String path = Path.of(file).toAbsolutePath().normalize().toString();
    if (path.length() < 248) return file;
    return path.startsWith("\\\\") ? "\\\\?\\UNC\\" + path.substring(2) : "\\\\?\\" + path;
  }

  /** The prefix lifts Windows' limit. Some builds also have a VFS with a larger filename buffer. */
  private static MemorySegment vfs(Arena arena, String path) throws Throwable {
    if (java.io.File.separatorChar != '\\' || !path.startsWith("\\\\?\\")) return NULL;
    MemorySegment name = arena.allocateFrom("win32-longpath");
    MemorySegment found = (MemorySegment) fn("vfs_find", ADDRESS, ADDRESS).invokeExact(name);
    return found.equals(NULL) ? NULL : name;
  }

  /** @param file the host file, or null for a database in memory */
  Sqlite(String file, int flags) {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment handle = arena.allocate(ADDRESS);
      String path = file == null ? ":memory:" : filename(file);
      int code = (int) OPEN.invokeExact(arena.allocateFrom(path), handle, flags, vfs(arena, path));
      db = handle.get(ADDRESS, 0);
      if (db.equals(NULL)) throw new Database.Error(7, "SQLite allocation failed");
      check(code, null);
      check((int) BUSY.invokeExact(db, 2500), null);
      check((int) COLLATION_NEEDED.invokeExact(db, NULL, NEEDED), null);
      int previous = (int) LIMIT.invokeExact(db, 0, 128 << 20); // SQLITE_LIMIT_LENGTH
      execute("PRAGMA temp_store=MEMORY");
      execute("PRAGMA max_page_count=" + Database.MAX_PAGES);
      check((int) AUTHORIZE.invokeExact(db, POLICY, NULL), null);
    } catch (Throwable t) {
      close();
      throw failure(t);
    }
  }

  private static RuntimeException failure(Throwable t) {
    if (t instanceof RuntimeException e) return e;
    if (t instanceof Error e) throw e;
    return new IllegalStateException(t);
  }

  private void check(int code, String sql) throws Throwable {
    if (code != 0) throw new Database.Error((int) CODE.invokeExact(db),
        string((MemorySegment) ERROR.invokeExact(db)) + (sql == null ? "" : "\0" + sql));
  }

  private MemorySegment prepare(Arena arena, String sql) throws Throwable {
    MemorySegment handle = arena.allocate(ADDRESS);
    int end = sql.indexOf('\0'); // where the native library stops reading
    check((int) PREPARE.invokeExact(db, arena.allocateFrom(end < 0 ? sql : sql.substring(0, end)), -1, handle, NULL), sql);
    return handle.get(ADDRESS, 0);
  }

  private Prepared statement(Arena arena, String sql) throws Throwable {
    if (db.equals(NULL)) throw new Database.Error(21, "SQLite closed");
    Prepared known = statements.get(sql);
    if (known != null) return known;
    MemorySegment stmt = prepare(arena, sql);
    if (stmt.equals(NULL)) return new Prepared(NULL, new Database.Info(true, 0, new String[0])); // only a comment
    String[] names = new String[(int) COUNT.invokeExact(stmt)];
    for (int i = 0; i < names.length; i++) names[i] = string((MemorySegment) NAME.invokeExact(stmt, i));
    known = new Prepared(stmt, new Database.Info((int) READONLY.invokeExact(stmt) != 0, (int) ARG_COUNT.invokeExact(stmt), names));
    statements.put(sql, known);
    if (statements.size() > CACHED) {
      var oldest = statements.entrySet().iterator();
      int code = (int) FINALIZE.invokeExact(oldest.next().getValue().stmt);
      oldest.remove();
    }
    return known;
  }

  private void forget() throws Throwable {
    for (Prepared known : statements.values()) { int code = (int) FINALIZE.invokeExact(known.stmt); }
    statements.clear();
  }

  private void bind(Arena arena, MemorySegment stmt, int i, Object value) throws Throwable {
    if (value == null) check((int) BIND_NULL.invokeExact(stmt, i), null);
    else if (value instanceof Double || value instanceof Float)
      check((int) BIND_DOUBLE.invokeExact(stmt, i, ((Number) value).doubleValue()), null);
    else if (value instanceof Number n) check((int) BIND_LONG.invokeExact(stmt, i, n.longValue()), null);
    else if (value instanceof Boolean b) check((int) BIND_LONG.invokeExact(stmt, i, b ? 1L : 0L), null);
    else {
      boolean blob = value instanceof byte[];
      byte[] bytes = blob ? (byte[]) value : value.toString().getBytes(UTF_8);
      MemorySegment data = bytes.length == 0 ? arena.allocate(1) : arena.allocateFrom(JAVA_BYTE, bytes);
      MethodHandle fn = blob ? BIND_BLOB : BIND_TEXT;
      check((int) fn.invokeExact(stmt, i, data, bytes.length, NULL), null); // Bindings are cleared before the arena closes.
    }
  }

  private interface Work<T> { T run(Prepared statement) throws Throwable; }

  private synchronized <T> T with(String sql, Object[] args, Work<T> work) {
    try (Arena arena = Arena.ofConfined()) {
      Prepared statement = statement(arena, sql);
      MemorySegment stmt = statement.stmt;
      if (stmt.equals(NULL)) return work.run(statement);
      if (args.length > statement.info.parameters()) throw new Database.Error(25, "incorrect SQL argument count");
      try {
        for (int i = 0; i < args.length; i++) {
          // Only a guest object is unwrapped: an Integer here is a number already, and a zero must stay one.
          bind(arena, stmt, i + 1, args[i] instanceof Vm.Obj ? Interpreter.identity(args[i]) : args[i]);
        }
        return work.run(statement);
      } finally {
        int code = (int) RESET.invokeExact(stmt); // Repeats the error the step already reported.
        code = (int) CLEAR.invokeExact(stmt);
      }
    } catch (Throwable t) { throw failure(t); }
  }

  private boolean step(Prepared statement, String sql) throws Throwable {
    if (statement.stmt.equals(NULL)) return false;
    int code = (int) STEP.invokeExact(statement.stmt);
    if (code != ROW && code != DONE) check(code, sql);
    return code == ROW;
  }

  private Object[] row(MemorySegment stmt, int[] size) throws Throwable {
    Object[] row = new Object[(int) COUNT.invokeExact(stmt)];
    for (int i = 0; i < row.length; i++) {
      int type = (int) TYPE.invokeExact(stmt, i);
      size[0] += 16;
      if (type == 1) row[i] = (long) LONG.invokeExact(stmt, i);
      else if (type == 2) row[i] = (double) DOUBLE.invokeExact(stmt, i);
      else if (type == 3 || type == 4) {
        MethodHandle fn = type == 3 ? TEXT : BLOB;
        MemorySegment data = (MemorySegment) fn.invokeExact(stmt, i);
        int n = (int) BYTES.invokeExact(stmt, i);
        size[0] += n + (type == 3 ? 1 : 0);
        byte[] bytes = n == 0 ? new byte[0] : data.reinterpret(n).toArray(JAVA_BYTE);
        row[i] = type == 3 ? new String(bytes, UTF_8) : bytes;
      }
    }
    return row;
  }

  @Override public synchronized Database.Info info(String sql) {
    try (Arena arena = Arena.ofConfined()) { return statement(arena, sql).info; }
    catch (Throwable t) { throw failure(t); }
  }

  @Override public Database.Fill fill(String sql, Object[] args, int start, int required, int limit, boolean count, List<Object[]> out) {
    return with(sql, args, statement -> {
      int first = start, at = 0, used = 0;
      boolean full = false;
      while (step(statement, sql)) {
        if (at >= first && !full) {
          int[] size = {0};
          Object[] row = row(statement.stmt, size);
          if (size[0] > limit) {
            if (at >= required) {
              if (out.isEmpty()) throw new Database.Error(18, "Row too big to fit into CursorWindow requiredPos=" + required + ", totalPos=" + (at + 1));
              full = true;
            } else { out.clear(); first = at + 1; used = 0; }
          } else {
            if (used + size[0] > limit) {
              if (at > required) full = true;
              else { out.clear(); first = at; used = 0; } // Start again so that the wanted row fits.
            }
            if (!full) { out.add(row); used += size[0]; }
          }
          if (full && !count) break;
        }
        at++;
      }
      return new Database.Fill(first, at);
    });
  }

  @Override public void execute(String sql, Object... args) {
    boolean pragma = sql.stripLeading().regionMatches(true, 0, "PRAGMA", 0, 6);
    with(sql, args, statement -> {
      if (step(statement, sql)) {
        if (!pragma) throw new Database.Error(0, "Queries can be performed using SQLiteDatabase query or rawQuery methods only.");
        while (step(statement, sql)) {}
      }
      return null;
    });
  }

  @Override public Object one(String sql, Object[] args, boolean text) {
    return with(sql, args, statement -> {
      if (!step(statement, sql)) throw new Database.Error(DONE, "no more rows available\0" + sql);
      if (!text) return (long) LONG.invokeExact(statement.stmt, 0);
      MemorySegment data = (MemorySegment) TEXT.invokeExact(statement.stmt, 0);
      if (data.equals(NULL)) return null;
      int n = (int) BYTES.invokeExact(statement.stmt, 0);
      return new String(data.reinterpret(n).toArray(JAVA_BYTE), UTF_8);
    });
  }

  @Override public synchronized void schemaChanged() {
    try { if (!db.equals(NULL)) forget(); } catch (Throwable t) { throw failure(t); }
  }

  @Override public synchronized void attach(String file, String name) {
    try {
      check((int) AUTHORIZE.invokeExact(db, POLICY, MemorySegment.ofAddress(1)), null);
      try { execute("ATTACH DATABASE ? AS " + name, filename(file)); }
      finally { check((int) AUTHORIZE.invokeExact(db, POLICY, NULL), null); }
    } catch (Throwable t) { throw failure(t); }
  }

  private synchronized long counter(MethodHandle handle) {
    try {
      if (db.equals(NULL)) return 0;
      return handle == ID ? (long) ID.invokeExact(db) : handle == CHANGES ? (int) CHANGES.invokeExact(db) : (int) TOTAL.invokeExact(db);
    } catch (Throwable t) { throw failure(t); }
  }
  @Override public long lastId() { return counter(ID); }
  @Override public int changes() { return (int) counter(CHANGES); }
  @Override public long totalChanges() { return counter(TOTAL); }

  /** From another thread, while a statement runs. */
  @Override public void interrupt() {
    try { if (!db.equals(NULL)) INTERRUPT.invokeExact(db); } catch (Throwable t) { throw failure(t); }
  }

  @Override public synchronized void close() {
    if (db.equals(NULL)) return;
    try {
      forget();
      MemorySegment closing = db;
      db = NULL;
      int code = (int) CLOSE.invokeExact(closing);
      if (code != 0) throw new Database.Error(code, "SQLite did not close");
    } catch (Throwable t) { throw failure(t); }
  }
}
