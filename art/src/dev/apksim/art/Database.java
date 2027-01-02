package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;
import java.util.function.Function;

/**
 * SQLiteDatabase, its statements and SQLiteOpenHelper. A database file is a guest file whose bytes live in a private
 * host file with a name of its own, so the app can copy, replace, list and delete it like any other, and the
 * library's own locks and write-ahead log work between two open databases. The host never sees a guest path.
 */
final class Database implements AutoCloseable {
  private static final String PREFIX = "Landroid/database/sqlite/SQLite", S = "Ljava/lang/String;", O = "Ljava/lang/Object;";
  static final String DB = PREFIX + "Database;", PROGRAM = PREFIX + "Program;", STATEMENT = PREFIX + "Statement;";
  static final String QUERY = PREFIX + "Query;", DRIVER = PREFIX + "CursorDriver;", HELPER = PREFIX + "OpenHelper;";
  private static final String CLOSEABLE = PREFIX + "Closable;", FACTORY = PREFIX + "Database$CursorFactory;";
  private static final String PARAMS = PREFIX + "Database$OpenParams;", PARAMS_BUILDER = PREFIX + "Database$OpenParams$Builder;";
  private static final String LISTENER = PREFIX + "TransactionListener;", VALUES = GuestValues.TYPE, CURSOR = Cursors.CURSOR;
  private static final String FILE = "Ljava/io/File;", CONTEXT = "Landroid/content/Context;", ERRORS = "Landroid/database/DatabaseErrorHandler;";
  private static final String SIGNAL = Cancellation.TYPE;
  private static final int READONLY = 1, NO_COLLATORS = 0x10, CREATE = 0x10000000, WAL = 0x20000000;
  /** 1 GiB of 4 KiB pages: the space of the guest's whole storage. */
  static final long MAX_PAGES = 1 << 18;
  private static final int READERS = 3;

  record Table(String[] names, List<Object[]> rows, long lastId, int changes) {}
  record Info(boolean readOnly, int parameters, String[] names) {}
  record Fill(int start, int count) {}

  interface Connection extends AutoCloseable {
    Info info(String sql);
    /** Rows from start until limit bytes, but always the required one. Answers where they start and the rows seen. */
    Fill fill(String sql, Object[] args, int start, int required, int limit, boolean count, List<Object[]> out);
    void execute(String sql, Object... args);
    /** The first column of the first row, as Android's simpleQueryFor... calls read it. */
    Object one(String sql, Object[] args, boolean text);
    long lastId();
    int changes();
    long totalChanges();
    void schemaChanged();
    void attach(String file, String name);
    void interrupt();
    @Override void close();
    default Table run(String sql, Object... args) {
      List<Object[]> rows = new ArrayList<>();
      fill(sql, args, 0, 0, 64 << 20, false, rows);
      return new Table(info(sql).names(), rows, lastId(), changes());
    }
  }

  static Connection connect() { return connect(null, 2 | 4 | 0x10000); }

  private static java.lang.reflect.Constructor<?> library;
  private static Connection connect(String file, int flags) {
    try {
      if (library == null) library = Class.forName("dev.apksim.art.Sqlite").getDeclaredConstructor(String.class, int.class);
      return (Connection) library.newInstance(file, flags);
    } catch (ReflectiveOperationException | LinkageError error) {
      Throwable cause = error.getCause() == null ? error : error.getCause();
      if (cause instanceof Error e) throw e;
      throw new UnsupportedOperationException("SQLite needs a JDK 22+ build and system SQLite library: " + cause, cause);
    }
  }

  /** What the library reports. The message may carry the statement after a NUL. */
  static final class Error extends RuntimeException {
    final int code;
    private final String sql;
    Error(int code, String message) {
      super(message.indexOf('\0') < 0 ? message : message.substring(0, message.indexOf('\0')));
      this.code = code;
      sql = message.indexOf('\0') < 0 ? null : message.substring(message.indexOf('\0') + 1);
    }

    /** The exception and text Android gives for this code. */
    Vm.Thrown guest(Vm vm) {
      String type = switch (code & 255) {
        case 3 -> "SQLiteAccessPermException";
        case 4 -> "SQLiteAbortException";
        case 5 -> "SQLiteDatabaseLockedException";
        case 6 -> "SQLiteTableLockedException";
        case 7 -> "SQLiteOutOfMemoryException";
        case 8 -> "SQLiteReadOnlyDatabaseException";
        case 9 -> null;
        case 10 -> "SQLiteDiskIOException";
        case 11, 26 -> "SQLiteDatabaseCorruptException";
        case 13 -> "SQLiteFullException";
        case 14 -> "SQLiteCantOpenDatabaseException";
        case 18 -> "SQLiteBlobTooBigException";
        case 19 -> "SQLiteConstraintException";
        case 20 -> "SQLiteDatatypeMismatchException";
        case 21 -> "SQLiteMisuseException";
        case 25 -> "SQLiteBindOrColumnIndexOutOfRangeException";
        case 101 -> "SQLiteDoneException";
        default -> "SQLiteException";
      };
      String text = getMessage() + " (code " + code + " " + name(code) + "[" + code + "])" + (sql == null ? "" : ": , while compiling: " + sql);
      if (code == 18 && sql == null) text = getMessage();
      return Platform.error(vm, type == null ? "Landroid/os/OperationCanceledException;" : "Landroid/database/sqlite/" + type + ";", text);
    }

    private static String name(int code) {
      String base = switch (code & 255) {
        case 0 -> "OK"; case 1 -> "ERROR"; case 2 -> "INTERNAL"; case 3 -> "PERM"; case 4 -> "ABORT"; case 5 -> "BUSY"; case 6 -> "LOCKED";
        case 7 -> "NOMEM"; case 8 -> "READONLY"; case 9 -> "INTERRUPT"; case 10 -> "IOERR"; case 11 -> "CORRUPT"; case 12 -> "NOTFOUND";
        case 13 -> "FULL"; case 14 -> "CANTOPEN"; case 15 -> "PROTOCOL"; case 17 -> "SCHEMA"; case 18 -> "TOOBIG"; case 19 -> "CONSTRAINT";
        case 20 -> "MISMATCH"; case 21 -> "MISUSE"; case 23 -> "AUTH"; case 25 -> "RANGE"; case 26 -> "NOTADB"; case 100 -> "ROW"; case 101 -> "DONE";
        default -> "UNKNOWN";
      };
      String detail = switch (code) {
        case 275 -> "_CHECK"; case 531 -> "_COMMITHOOK"; case 787 -> "_FOREIGNKEY"; case 1299 -> "_NOTNULL"; case 1555 -> "_PRIMARYKEY";
        case 1811 -> "_TRIGGER"; case 2067 -> "_UNIQUE"; case 2579 -> "_ROWID"; case 3091 -> "_DATATYPE"; case 517 -> "_SNAPSHOT";
        default -> "";
      };
      return "SQLITE_" + base + detail;
    }
  }

  private static Vm.Thrown state(String message) { return new Vm.Thrown(new IllegalStateException(message)); }
  private static Vm.Thrown argument(String message) { return new Vm.Thrown(new IllegalArgumentException(message)); }
  private static int bit(boolean b) { return b ? 1 : 0; }
  private static Object[] params(Object args) { return args == null ? new Object[0] : (Object[]) args; }

  private final Set<Db> open = Collections.newSetFromMap(new IdentityHashMap<>());
  private Path folder;
  private Thread cleanup;
  private volatile boolean ending;
  private int serial;

  // Only the final image rename shares this monitor with shutdown. Never wait for
  // a SQLite lock or the guest filesystem while handling a signal.
  private synchronized void beginShutdown() { ending = true; }

  synchronized void checkActive() throws IOException {
    if (ending) throw new IOException("guest database storage is shutting down");
  }

  void shutdown(ArtProcesses processes) {
    beginShutdown();
    try {
      if (processes != null) processes.beforeSave();
      removeFolder();
    } catch (IOException e) { System.err.println("[apksim] keeping temporary databases: " + e.getMessage()); }
  }

  /** A new host file for a guest database. The folder and its files go away with this launch. */
  synchronized Path file(ArtProcesses processes) throws IOException {
    checkActive();
    if (folder == null) {
      // SIGTERM and --timeout skip close(). Register before creating anything. A hook
      // racing this call waits for the folder on this monitor, never for a SQLite lock.
      cleanup = new Thread(() -> shutdown(processes), "apksim-database-end");
      try { Runtime.getRuntime().addShutdownHook(cleanup); }
      catch (IllegalStateException exiting) { throw new IOException("VM shutting down", exiting); }
      try { folder = Files.createTempDirectory("apksim-art-db-"); }
      catch (IOException e) { unregister(); throw e; }
    }
    return folder.resolve(++serial + ".db");
  }

  /** Best effort for live file reads. A slot save needs the stronger guarantee below. */
  void flush(Path host, boolean shared) {
    List<Db> users;
    synchronized (open) { users = open.stream().filter(db -> host.equals(db.host)).toList(); }
    for (Db db : users) {
      // Another thread's statement keeps its log. The file then has everything written back before it.
      synchronized (db) {
        if (db.busy != null || !db.wal || db.primary == null) continue;
        try { db.primary.execute("PRAGMA wal_checkpoint(PASSIVE)"); } catch (Error ignored) {} // busy: as above
      }
      return;
    }
    if (!shared || !Files.exists(Path.of(host + "-wal"))) return;
    // Another process of the app has it open, or had it when it was killed.
    try (Connection log = connect(host.toString(), 2)) { log.execute("PRAGMA wal_checkpoint(PASSIVE)"); } catch (Error ignored) {}
  }

  /** A slot keeps only the main file. After every writer has stopped, let SQLite recover a
   * killed child's rollback journal and require a complete checkpoint of any committed WAL. */
  static void recoverForSave(Path host) throws IOException {
    Path wal = Path.of(host + "-wal");
    if (Files.notExists(wal) && Files.notExists(Path.of(host + "-journal"))) return;
    try (Connection db = connect(host.toString(), 2)) {
      // Opening alone need not read the file. The first read rolls back a hot journal.
      db.one("PRAGMA main.schema_version", new Object[0], false);
      if (!Files.notExists(wal)) {
        // TRUNCATE reports busy in the result row, even when SQLite returned no error.
        var rows = db.run("PRAGMA main.wal_checkpoint(TRUNCATE)").rows();
        if (rows.size() != 1 || !Arrays.equals(rows.get(0), new Object[]{0L, 0L, 0L}))
          throw new IOException("incomplete SQLite checkpoint for ART data slot");
      }
    } catch (Error e) {
      throw new IOException("cannot recover SQLite database for ART data slot: " + e.getMessage(), e);
    }
  }

  @FunctionalInterface
  interface SnapshotAction { void run(Set<Path> heldHosts) throws IOException; }

  boolean hasOpen(Path host) {
    synchronized (open) {
      for (Db db : open) if (host.equals(db.host)) return true;
      return false;
    }
  }

  /**
   * Hold all open file-backed SQLite databases quiescent before acquiring {@link GuestFiles}'s monitor,
   * avoiding lock-order inversion with worker statements such as {@code ATTACH DATABASE}. Fails explicitly
   * if a transaction is in progress or another reader prevents a full WAL checkpoint.
   */
  void withAllLiveSnapshots(SnapshotAction action) throws IOException {
    List<Db> users;
    synchronized (open) {
      users = open.stream().filter(db -> db.host != null)
          .sorted(Comparator.comparing((Db db) -> db.host.toString()).thenComparingInt(System::identityHashCode))
          .toList();
    }
    if (users.isEmpty()) {
      action.run(Set.of());
      return;
    }
    for (Db db : users) {
      synchronized (db) {
        if (db.busy != null && (!db.stack.isEmpty() || db.busy == Thread.currentThread())) {
          throw new IOException("cannot checkpoint while a SQLite transaction is in progress on " + db.path);
        }
      }
    }
    snapshotNested(users, 0, action);
  }

  private void snapshotNested(List<Db> users, int index, SnapshotAction action) throws IOException {
    if (index == users.size()) {
      Map<Path, Db> primaryByHost = new LinkedHashMap<>();
      Set<Path> heldHosts = new HashSet<>();
      for (Db db : users) {
        heldHosts.add(db.host);
        if (db.primary != null && !db.readOnly()) primaryByHost.putIfAbsent(db.host, db);
      }
      for (Path host : heldHosts) {
        Db primary = primaryByHost.get(host);
        if (primary != null && primary.wal) {
          try {
            var rows = primary.primary.run("PRAGMA main.wal_checkpoint(TRUNCATE)").rows();
            if (rows.size() != 1 || !Arrays.equals(rows.get(0), new Object[]{0L, 0L, 0L})) {
              throw new IOException("cannot checkpoint busy SQLite database: " + primary.path);
            }
          } catch (Error e) {
            throw new IOException("cannot checkpoint SQLite database " + primary.path + ": " + e.getMessage(), e);
          }
        } else if (Files.exists(Path.of(host + "-wal")) || Files.exists(Path.of(host + "-journal"))) {
          recoverForSave(host);
        }
      }
      action.run(heldHosts);
      return;
    }
    Db db = users.get(index);
    long deadline = System.nanoTime() + 500_000_000L;
    synchronized (db) {
      while (db.busy != null || db.readers > db.idle.size()) {
        if (db.busy == Thread.currentThread()) {
          throw new IOException("cannot checkpoint while a SQLite transaction is in progress on " + db.path);
        }
        if (db.busy != null && !db.busy.isAlive()) {
          db.abandon();
          continue;
        }
        long remMs = (deadline - System.nanoTime()) / 1_000_000L;
        if (remMs <= 0) {
          throw new IOException("cannot checkpoint busy SQLite database: " + db.path);
        }
        try { db.wait(Math.min(50L, remMs)); }
        catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new IOException("interrupted while checkpointing SQLite database: " + db.path, e);
        }
      }
      db.closeReaders();
      snapshotNested(users, index + 1, action);
    }
  }

  private static final class Transaction {
    final Obj listener;
    boolean marked, childFailed;
    Transaction(Obj listener) { this.listener = listener; }
  }

  /** One SQLiteDatabase: a connection for one thread at a time, and readers beside it when the log allows them. */
  final class Db {
    final Vm vm;
    final String path;
    final Path host;
    final Obj factory;
    int flags;
    boolean wal;
    private Connection primary;
    private final ArrayDeque<Connection> idle = new ArrayDeque<>();
    private int readers;
    private final List<String> setup = new ArrayList<>(); // what every connection of this database runs first
    private Thread busy;
    private int depth;
    final ArrayDeque<Transaction> stack = new ArrayDeque<>(); // of the busy thread

    Db(Vm vm, String path, Path host, int flags, Obj factory) {
      this.vm = vm;
      this.path = path;
      this.host = host;
      this.flags = flags;
      this.factory = factory;
      primary = connection(readOnly());
      try {
        if (host != null && !readOnly()) {
          // Nothing outlives the launch, so there is no power loss to flush the host's disk for.
          setup("PRAGMA synchronous=OFF");
          journal((flags & WAL) != 0);
        }
        if ((flags & NO_COLLATORS) == 0 && !readOnly()) {
          primary.execute("CREATE TABLE IF NOT EXISTS android_metadata (locale TEXT)");
          if ((long) primary.one("SELECT count(*) FROM android_metadata", new Object[0], false) == 0)
            primary.execute("INSERT INTO android_metadata VALUES (?)", Locale.getDefault().toString());
        }
      } catch (RuntimeException e) { primary.close(); throw e; }
      synchronized (open) { open.add(this); }
    }

    boolean readOnly() { return (flags & READONLY) != 0; }

    private Connection connection(boolean readOnly) {
      if (ending) throw state("guest database storage is shutting down");
      Connection made = connect(host == null ? null : host.toString(), (readOnly ? 1 : 2 | ((flags & CREATE) != 0 || host == null ? 4 : 0)) | 0x10000);
      for (String sql : setup) made.execute(sql);
      return made;
    }

    private void setup(String sql) {
      primary.execute(sql);
      setup.add(sql);
      closeReaders();
    }

    private void closeReaders() {
      readers -= idle.size();
      for (Connection reader; (reader = idle.poll()) != null;) reader.close();
    }

    private void journal(boolean log) {
      try { primary.execute("PRAGMA journal_mode=" + (log ? "WAL" : "TRUNCATE")); }
      catch (Error e) { if (vm.processes == null || (e.code & 255) != 5) throw e; } // another process has it open: as it is
      wal = log;
    }

    <T> T use(boolean reading, Function<Connection, T> work) {
      Connection connection;
      boolean interrupted = false, main = false;
      synchronized (this) {
        for (;;) {
          if (primary == null) throw state("attempt to re-open an already-closed object: SQLiteDatabase: " + path);
          if (busy == null || busy == Thread.currentThread()) { enter(); main = true; connection = primary; break; }
          if (!busy.isAlive()) { abandon(); continue; }
          if (reading && wal && (!idle.isEmpty() || readers < READERS)) {
            connection = idle.poll();
            if (connection == null) { connection = connection(true); readers++; }
            break;
          }
          try { wait(250); } catch (InterruptedException e) { interrupted = true; }
        }
      }
      try { return work.apply(connection); }
      finally {
        synchronized (this) {
          if (main) { if (depth > 0) leave(); } // unless it closed the database
          else if (primary == null || !wal) { connection.close(); readers--; }
          else idle.add(connection);
          notifyAll();
        }
        if (interrupted) Thread.currentThread().interrupt(); // a phone waits for its turn too
      }
    }

    private void enter() { busy = Thread.currentThread(); depth++; }
    private void leave() { if (--depth == 0) { busy = null; notifyAll(); } }

    /** The thread ended inside its transaction. Nothing can commit it any more. */
    private void abandon() {
      stack.clear();
      depth = 0;
      busy = null;
      try { primary.execute("ROLLBACK"); } catch (Error ignored) {} // It had none open.
    }

    synchronized boolean mine() { return busy == Thread.currentThread() && !stack.isEmpty(); }

    void begin(String mode, Obj listener) {
      use(false, c -> {
        if (stack.isEmpty()) c.execute("BEGIN " + mode);
        Transaction next = new Transaction(listener);
        if (listener != null) {
          try { vm.call(listener, "onBegin", "()V"); }
          catch (RuntimeException e) { if (stack.isEmpty()) c.execute("ROLLBACK"); throw e; }
        }
        synchronized (this) { stack.push(next); depth++; } // held until the matching end
        return null;
      });
    }

    void successful() {
      Transaction top = top();
      if (top.marked) throw state("Cannot perform this operation because the transaction has already been marked successful.  The only thing you can do now is call endTransaction().");
      top.marked = true;
    }

    private Transaction top() {
      if (!mine()) {
        if (primary == null) throw state("attempt to re-open an already-closed object: SQLiteDatabase: " + path);
        throw state("Cannot perform this operation because there is no current transaction.");
      }
      return stack.peek();
    }

    void end() {
      Transaction top = top();
      boolean good = top.marked && !top.childFailed;
      RuntimeException failed = null;
      if (top.listener != null) {
        try { vm.call(top.listener, good ? "onCommit" : "onRollback", "()V"); }
        catch (RuntimeException e) { failed = e; good = false; }
      }
      stack.pop();
      try {
        if (!stack.isEmpty()) { if (!good) stack.peek().childFailed = true; }
        else if (good) {
          try { primary.execute("COMMIT"); }
          catch (Error e) {
            try { primary.execute("ROLLBACK"); } catch (Error ignored) {} // SQLite already did.
            throw e;
          }
        } else {
          try { primary.execute("ROLLBACK"); }
          catch (Error e) { if (!String.valueOf(e.getMessage()).contains("no transaction")) throw e; } // A failed statement already did.
        }
      } finally { synchronized (this) { leave(); } }
      if (failed != null) throw failed;
    }

    /** Runs one statement that answers no rows. Android keeps its own count of transactions begun in SQL. */
    <T> T execute(String sql, Object[] args, Function<Connection, T> then) {
      if (ArtRecorder.dbOn && vm.recorder != null) vm.recorder.recordDb(path, "exec", sql, args);
      String start = sql.strip();
      start = start.substring(0, Math.min(8, start.length())).toUpperCase(Locale.ROOT);
      if (start.startsWith("BEG")) begin(sql.toUpperCase(Locale.ROOT).contains("IMMEDIATE") ? "IMMEDIATE" : sql.toUpperCase(Locale.ROOT).contains("DEFERRED") ? "DEFERRED" : "EXCLUSIVE", null);
      else if (start.startsWith("COM") || start.startsWith("END")) { successful(); end(); }
      else if (start.startsWith("ROL") && !sql.toUpperCase(Locale.ROOT).contains(" TO ")) end();
      else return use(false, c -> {
        if (sql.strip().regionMatches(true, 0, "ATTACH", 0, 6) && attach(c, sql, args)) return then.apply(c);
        c.execute(sql, args);
        return then.apply(c);
      });
      return use(false, then);
    }

    private static final java.util.regex.Pattern ATTACH = java.util.regex.Pattern.compile(
        "(?is)\\s*ATTACH\\s+(?:DATABASE\\s+)?(\\?1?|'(?:[^']|'')*'|\"(?:[^\"]|\"\")*\")\\s+AS\\s+(\\?|\\w+|'[^']*'|\"[^\"]*\"|\\[[^\\]]*\\]|`[^`]*`)\\s*;?\\s*");
    private boolean attach(Connection c, String sql, Object[] args) {
      var match = ATTACH.matcher(sql);
      if (!match.matches()) return false; // The library parses it and refuses its file.
      int used = 0;
      String file = match.group(1).startsWith("?") ? String.valueOf(args[used++]) : unquote(match.group(1)), name = match.group(2);
      if (name.equals("?")) name = "\"" + String.valueOf(args[used]).replace("\"", "\"\"") + "\"";
      if (file.isEmpty() || file.equals(":memory:")) return false;
      Path target = vm.storage.database(file, true);
      if (target == null) throw new Error(14, "unable to open database: " + file);
      if (wal) { closeReaders(); journal(false); } // As Android: a reader would not see the attached file.
      c.attach(target.toString(), name);
      return true;
    }
    private static String unquote(String text) {
      char quote = text.charAt(0);
      return text.substring(1, text.length() - 1).replace("" + quote + quote, "" + quote);
    }

    private void idle(String what) {
      if (!stack.isEmpty()) throw state("Write Ahead Logging (WAL) mode cannot be " + what + " while there are transactions in progress.  "
          + "Finish all transactions and release all active database connections first.");
    }

    boolean enableLog() {
      if (wal) return true;
      if (host == null || readOnly() || attached().size() > 1) return false;
      idle("enabled or disabled");
      return use(false, c -> { synchronized (this) { journal(true); } return true; });
    }
    void disableLog() {
      if (!wal) return;
      idle("enabled or disabled");
      use(false, c -> { synchronized (this) { closeReaders(); journal(false); } return null; });
    }

    List<Object[]> attached() {
      return use(true, c -> c.run("PRAGMA database_list")).rows();
    }

    long pragma(String name) { return (long) use(true, c -> c.one("PRAGMA " + name, new Object[0], false)); }

    synchronized boolean isOpen() { return primary != null; }

    synchronized void close() {
      if (primary == null) return;
      closeReaders();
      Connection closing = primary;
      primary = null;
      stack.clear();
      busy = null;
      depth = 0;
      synchronized (open) { open.remove(this); }
      notifyAll();
      closing.close();
    }

    Program program(String sql, Object[] args) {
      Info info = use(true, c -> c.info(sql));
      if (args.length > info.parameters) throw argument("Too many bind arguments.  " + args.length
          + " arguments were provided but the statement needs " + info.parameters + " arguments.");
      return new Program(this, sql, info, Arrays.copyOf(args, info.parameters, Object[].class));
    }

    @Override public String toString() { return "SQLiteDatabase: " + path; }
  }

  /** A statement with its arguments: SQLiteStatement and SQLiteQuery. */
  static final class Program {
    final Db db;
    final String sql;
    final Info info;
    final Object[] args;
    private boolean closed;
    Program(Db db, String sql, Info info, Object[] args) { this.db = db; this.sql = sql; this.info = info; this.args = args; }

    void check() { if (closed) throw state("attempt to re-open an already-closed object: SQLiteProgram: " + sql); }

    Fill fill(int start, int required, boolean count, List<Object[]> out, Obj signal) {
      check();
      if (ArtRecorder.dbOn && start == 0 && db.vm.recorder != null) db.vm.recorder.recordDb(db.path, "query", sql, args);
      return db.use(info.readOnly, c -> Cancellation.during(db.vm, signal, c::interrupt,
          () -> c.fill(sql, args, start, required, Cursors.WINDOW_BYTES, count, out)));
    }

    private void bind(int index, Object value) {
      check();
      if (index < 1 || index > args.length) throw argument("Cannot bind argument at index " + index
          + " because the index is out of range.  The statement has " + args.length + " parameters.");
      args[index - 1] = value;
    }

    Object invoke(String name, Object[] a) {
      switch (name) {
        case "close", "releaseReference", "releaseReferenceFromContainer" -> closed = true;
        case "bindNull" -> bind((int) a[0], null);
        case "bindString", "bindBlob" -> {
          if (a[1] == null) throw argument("the bind value at index " + a[0] + " is null");
          bind((int) a[0], a[1] instanceof byte[] bytes ? bytes.clone() : a[1]);
        }
        case "bindLong" -> bind((int) a[0], a[1]);
        case "bindDouble" -> bind((int) a[0], Double.longBitsToDouble((long) a[1]));
        case "bindAllArgsAsStrings" -> { if (a[0] != null) for (int i = params(a[0]).length; i > 0; i--) bind(i, params(a[0])[i - 1]); }
        case "clearBindings" -> { check(); Arrays.fill(args, null); }
        case "getUniqueId" -> { return -1; }
        case "acquireReference" -> check();
        case "execute" -> run(c -> null);
        case "executeInsert" -> { return run(c -> c.changes() == 0 ? -1L : c.lastId()); }
        case "executeUpdateDelete" -> { return run(Connection::changes); }
        case "simpleQueryForLong", "simpleQueryForString" -> {
          check();
          if (ArtRecorder.dbOn && db.vm.recorder != null) db.vm.recorder.recordDb(db.path, "query", sql, args);
          return db.use(info.readOnly, c -> c.one(sql, args, name.endsWith("String")));
        }
        case "toString" -> { return db == null ? sql : (info.names.length > 0 ? "SQLiteQuery: " : "SQLiteProgram: ") + sql; }
        default -> { return Platform.MISSING; }
      }
      return null;
    }

    private <T> T run(Function<Connection, T> then) {
      check();
      return db.execute(sql, args, then);
    }
  }

  // ---- opening ----

  private Obj open(Vm vm, String path, int flags, Obj factory, Obj errors) {
    if (path == null) throw new Vm.Thrown(new NullPointerException("path"));
    boolean memory = path.equals(":memory:");
    for (int attempt = 0;; attempt++) {
      Path host = memory ? null : vm.storage.database(path, (flags & CREATE) != 0 && (flags & READONLY) == 0);
      if (!memory && host == null) throw Platform.error(vm, "Landroid/database/sqlite/SQLiteCantOpenDatabaseException;",
          "Cannot open database '" + path + "' with flags 0x" + Integer.toHexString(flags) + ": File " + path + " doesn't exist");
      Obj result = vm.allocate(DB);
      try {
        result.data = new Db(vm, path, host, flags, factory);
        return result;
      } catch (Error e) {
        if ((e.code & 255) != 11 && (e.code & 255) != 26 || attempt > 0) throw e;
        // The file is not a database. Android's own handler removes it, and the app gets an empty one.
        if (errors != null) vm.call(errors, "onCorruption", "(" + DB + ")V", result);
        else delete(vm, path);
      }
    }
  }

  private static boolean delete(Vm vm, String path) {
    boolean deleted = vm.storage.remove(path);
    for (String suffix : new String[]{"-journal", "-shm", "-wal"}) deleted |= vm.storage.remove(path + suffix);
    return deleted;
  }

  private record Options(int flags, Obj factory, Obj errors, String journal, String sync, long idle) {}
  private static final Options DEFAULTS = new Options(CREATE, null, null, null, null, -1);
  private static final class Building { Options value = DEFAULTS; }

  private Obj open(Vm vm, String path, Options o) {
    int flags = o.flags | ("WAL".equalsIgnoreCase(o.journal) ? WAL : 0);
    Obj made = open(vm, path, flags, o.factory, o.errors);
    Db db = (Db) made.data;
    if (o.journal != null && !o.journal.equalsIgnoreCase("WAL") && db.host != null && !db.readOnly())
      db.use(false, c -> { c.execute("PRAGMA journal_mode=" + word(o.journal)); return null; });
    return made;
  }
  private static String word(String mode) {
    if (!mode.matches("\\w+")) throw argument(mode);
    return mode;
  }

  private static Object params(Vm vm, String owner, String name, String method, Obj self, Object[] a) {
    if (owner.equals(PARAMS)) {
      Options o = (Options) self.data;
      return switch (name) {
        case "getOpenFlags" -> o.flags;
        case "getCursorFactory" -> o.factory;
        case "getErrorHandler" -> o.errors;
        case "getJournalMode" -> o.journal;
        case "getSynchronousMode" -> o.sync;
        case "getIdleConnectionTimeout" -> o.idle;
        case "getLookasideSlotSize", "getLookasideSlotCount" -> -1;
        default -> Platform.MISSING;
      };
    }
    if (name.equals("<init>")) {
      Building b = new Building();
      if (a.length == 1) b.value = (Options) ((Obj) a[0]).data;
      self.data = b;
      return null;
    }
    Building b = (Building) self.data;
    Options o = b.value;
    switch (name) {
      case "build" -> {
        Obj out = vm.allocate(PARAMS);
        out.data = o;
        return out;
      }
      case "setOpenFlags" -> b.value = new Options((int) a[0], o.factory, o.errors, o.journal, o.sync, o.idle);
      case "addOpenFlags" -> b.value = new Options(o.flags | (int) a[0], o.factory, o.errors, o.journal, o.sync, o.idle);
      case "removeOpenFlags" -> b.value = new Options(o.flags & ~(int) a[0], o.factory, o.errors, o.journal, o.sync, o.idle);
      case "setCursorFactory" -> b.value = new Options(o.flags, (Obj) a[0], o.errors, o.journal, o.sync, o.idle);
      case "setErrorHandler" -> b.value = new Options(o.flags, o.factory, (Obj) a[0], o.journal, o.sync, o.idle);
      case "setJournalMode" -> b.value = new Options(o.flags, o.factory, o.errors, (String) a[0], o.sync, o.idle);
      case "setSynchronousMode" -> b.value = new Options(o.flags, o.factory, o.errors, o.journal, (String) a[0], o.idle);
      case "setIdleConnectionTimeout" -> b.value = new Options(o.flags, o.factory, o.errors, o.journal, o.sync, (long) a[0]);
      case "setLookasideConfig" -> {} // Only the size of the library's own allocations.
      default -> { return Platform.MISSING; }
    }
    return self;
  }

  // ---- SQLiteDatabase ----

  private static final String[] CONFLICT = {"", " OR ROLLBACK", " OR ABORT", " OR FAIL", " OR IGNORE", " OR REPLACE"};

  private long insert(Db db, String table, String hack, Obj values, int conflict) {
    GuestValues v = GuestValues.of(values);
    StringBuilder sql = new StringBuilder("INSERT").append(CONFLICT[conflict]).append(" INTO ").append(table).append('(');
    Object[] bind = v == null ? new Object[0] : v.map().values().toArray();
    if (bind.length > 0) sql.append(String.join(",", v.map().keySet())).append(") VALUES (").append("?,".repeat(bind.length - 1)).append("?)");
    else sql.append(hack).append(") VALUES (NULL)");
    return db.execute(sql.toString(), bind, c -> c.changes() == 0 ? -1L : c.lastId());
  }

  private int update(Db db, String table, Obj values, Object where, Object args, int conflict) {
    GuestValues v = GuestValues.of(values);
    if (v == null || v.map().isEmpty()) throw argument("Empty values");
    StringJoiner sets = new StringJoiner(",");
    for (String key : v.map().keySet()) sets.add(key + "=?");
    List<Object> bind = new ArrayList<>(v.map().values());
    Collections.addAll(bind, params(args));
    return db.execute("UPDATE" + CONFLICT[conflict] + " " + table + " SET " + sets + where(where), bind.toArray(), Connection::changes);
  }
  private static String where(Object clause) { return clause == null || clause.equals("") ? "" : " WHERE " + clause; }

  Obj query(Vm vm, Obj self, Db db, Object factory, String sql, Object args, Object table, Obj signal) {
    if (signal != null) Cancellation.check(vm, signal);
    Program program = db.program(sql, params(args));
    if (factory == null) factory = db.factory;
    Obj query = vm.allocate(QUERY);
    query.data = program;
    if (factory == null) return Cursors.query(vm, self, program, signal);
    Obj driver = vm.allocate(DRIVER);
    return (Obj) vm.call(factory, "newCursor", "(" + DB + DRIVER + S + QUERY + ")" + CURSOR, self, driver, table, query);
  }

  private Object database(Vm vm, Obj self, Db db, String name, String method, Object[] a) {
    switch (name) {
      case "compileStatement" -> {
        Obj statement = vm.allocate(STATEMENT);
        statement.data = db.program((String) a[0], new Object[0]);
        return statement;
      }
      case "execSQL", "execPerConnectionSQL" -> {
        String sql = (String) a[0], start = sql.stripLeading();
        db.execute(sql, params(a.length == 1 ? null : a[1]), c -> {
          if (start.regionMatches(true, 0, "ALTER", 0, 5) || start.regionMatches(true, 0, "CREATE", 0, 6) || start.regionMatches(true, 0, "DROP", 0, 4)) c.schemaChanged();
          return null;
        });
      }
      case "insert", "replace" -> {
        try { return insert(db, (String) a[0], (String) a[1], (Obj) a[2], name.equals("insert") ? 0 : 5); }
        catch (Error e) {
          vm.callStatic("Landroid/util/Log;", "e", "(" + S + S + ")I", "SQLiteDatabase", "Error inserting " + vm.call(a[2], "toString", "()" + S) + ": " + e.getMessage());
          return -1L;
        }
      }
      case "insertOrThrow", "replaceOrThrow" -> { return insert(db, (String) a[0], (String) a[1], (Obj) a[2], name.equals("insertOrThrow") ? 0 : 5); }
      case "insertWithOnConflict" -> { return insert(db, (String) a[0], (String) a[1], (Obj) a[2], (int) a[3]); }
      case "update" -> { return update(db, (String) a[0], (Obj) a[1], a[2], a[3], 0); }
      case "updateWithOnConflict" -> { return update(db, (String) a[0], (Obj) a[1], a[2], a[3], (int) a[4]); }
      case "delete" -> { return db.execute("DELETE FROM " + a[0] + where(a[1]), params(a[2]), Connection::changes); }
      case "query", "queryWithFactory" -> {
        // [factory,] [distinct,] table, columns, selection, args, groupBy, having, orderBy [, limit [, signal]]
        int i = name.equals("query") ? 0 : 1;
        Object factory = i == 0 ? null : a[0];
        boolean distinct = a[i] instanceof Integer;
        if (distinct) i++;
        Obj signal = method.contains(SIGNAL) ? (Obj) a[a.length - 1] : null;
        String sql = SqlText.select(distinct && (int) a[i - 1] != 0, (String) a[i], params(a[i + 1]), (String) a[i + 2], (String) a[i + 4],
            (String) a[i + 5], (String) a[i + 6], a.length > i + 7 ? (String) a[i + 7] : null);
        return query(vm, self, db, factory, sql, a[i + 3], a[i], signal);
      }
      case "rawQuery" -> { return query(vm, self, db, null, (String) a[0], a[1], null, a.length > 2 ? (Obj) a[2] : null); }
      case "rawQueryWithFactory" -> { return query(vm, self, db, a[0], (String) a[1], a[2], a[3], a.length > 4 ? (Obj) a[4] : null); }
      case "validateSql" -> db.program((String) a[0], new Object[0]);
      case "beginTransaction" -> db.begin("EXCLUSIVE", null);
      case "beginTransactionNonExclusive" -> db.begin("IMMEDIATE", null);
      case "beginTransactionReadOnly" -> db.begin("DEFERRED", null);
      case "beginTransactionWithListener" -> db.begin("EXCLUSIVE", (Obj) a[0]);
      case "beginTransactionWithListenerNonExclusive" -> db.begin("IMMEDIATE", (Obj) a[0]);
      case "beginTransactionWithListenerReadOnly" -> db.begin("DEFERRED", (Obj) a[0]);
      case "setTransactionSuccessful" -> db.successful();
      case "endTransaction" -> db.end();
      case "inTransaction" -> { return bit(db.mine()); }
      case "isDbLockedByCurrentThread" -> { synchronized (db) { return bit(db.busy == Thread.currentThread()); } }
      case "isDbLockedByOtherThreads" -> { return 0; } // What Android always answers.
      case "yieldIfContended", "yieldIfContendedSafely" -> { db.top(); return 0; } // Waiting threads get their turn at the end.
      case "getVersion" -> { return (int) db.pragma("user_version"); }
      case "setVersion" -> db.execute("PRAGMA user_version = " + a[0], new Object[0], c -> null);
      case "needUpgrade" -> { return bit((int) a[0] > (int) db.pragma("user_version")); }
      case "getPageSize" -> { return db.pragma("page_size"); }
      case "setPageSize" -> db.execute("PRAGMA page_size = " + a[0], new Object[0], c -> null);
      case "getMaximumSize" -> { return db.pragma("max_page_count") * db.pragma("page_size"); }
      case "setMaximumSize" -> {
        long page = db.pragma("page_size"), pages = Math.min(MAX_PAGES, ((long) a[0] + page - 1) / page);
        return db.pragma("max_page_count = " + pages) * page;
      }
      case "getPath" -> { return db.path; }
      case "isReadOnly" -> { return bit(db.readOnly()); }
      case "isOpen" -> { return bit(db.isOpen()); }
      case "close", "releaseReference" -> db.close();
      case "acquireReference" -> { if (!db.isOpen()) throw state("attempt to re-open an already-closed object: " + db); }
      case "enableWriteAheadLogging" -> { return bit(db.enableLog()); }
      case "disableWriteAheadLogging" -> db.disableLog();
      case "isWriteAheadLoggingEnabled" -> { return bit(db.wal); }
      case "setForeignKeyConstraintsEnabled" -> {
        if (!db.stack.isEmpty()) throw state("Foreign Key Constraints cannot be enabled or disabled while there are transactions in progress.  "
            + "Finish all transactions and release all active database connections first.");
        db.use(false, c -> { synchronized (db) { db.setup("PRAGMA foreign_keys=" + ((int) a[0] != 0 ? "ON" : "OFF")); } return null; });
      }
      case "setMaxSqlCacheSize" -> {
        if ((int) a[0] < 0 || (int) a[0] > 100) throw state("expected value between 0 and 100");
      }
      case "setLocale" -> db.use(false, c -> { c.execute("UPDATE android_metadata SET locale = ?", String.valueOf(a[0])); return null; });
      case "setLockingEnabled" -> {} // Android ignores it.
      case "isDatabaseIntegrityOk" -> {
        return bit("ok".equalsIgnoreCase((String) db.use(false, c -> c.one("PRAGMA integrity_check(1)", new Object[0], true))));
      }
      case "getLastInsertRowId" -> { return db.use(false, Connection::lastId); }
      case "getLastChangedRowCount" -> { return (long) db.use(false, Connection::changes); }
      case "getTotalChangedRowCount" -> { return db.use(false, Connection::totalChanges); }
      case "getAttachedDbs" -> {
        List<Object> pairs = new ArrayList<>();
        for (Object[] row : db.attached()) {
          Obj pair = vm.allocate("Landroid/util/Pair;");
          vm.call(pair, "<init>", "(" + O + O + ")V", row[1], row[1].equals("main") ? db.path : row[2]);
          pairs.add(pair);
        }
        return pairs;
      }
      case "toString" -> { return db.toString(); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private Object open(Vm vm, String name, String method, Object[] a) {
    switch (name) {
      case "create" -> { return open(vm, ":memory:", CREATE, (Obj) a[0], null); }
      case "createInMemory" -> { return open(vm, ":memory:", (Options) ((Obj) a[0]).data); }
      case "openOrCreateDatabase" -> {
        return open(vm, path(vm, a[0]), CREATE, (Obj) a[1], a.length > 2 ? (Obj) a[2] : null);
      }
      case "openDatabase" -> {
        if (method.contains(PARAMS)) return open(vm, path(vm, a[0]), (Options) ((Obj) a[1]).data);
        return open(vm, (String) a[0], (int) a[2], (Obj) a[1], a.length > 3 ? (Obj) a[3] : null);
      }
      case "deleteDatabase" -> {
        if (a[0] == null) throw argument("file must not be null");
        return bit(delete(vm, path(vm, a[0])));
      }
      case "releaseMemory" -> { return 0; }
      case "findEditTable" -> {
        String tables = (String) a[0];
        if (tables == null || tables.isEmpty()) throw state("Invalid tables");
        return tables.split("[ ,]", 2)[0];
      }
      default -> { return Platform.MISSING; }
    }
  }
  private static String path(Vm vm, Object file) {
    return file == null || file instanceof String ? (String) file : (String) vm.call(file, "getPath", "()" + S);
  }

  /** Context.openOrCreateDatabase, deleteDatabase and databaseList. */
  static Object context(Vm vm, String method, Object[] a) {
    Database all = vm.framework.database;
    if (method.startsWith("databaseList(")) return vm.storage.databases();
    String path = path(vm, vm.storage.context("getDatabasePath(" + S + ")" + FILE, new Object[]{a[0]}));
    if (method.startsWith("deleteDatabase(")) return bit(delete(vm, path));
    int mode = (int) a[1], flags = CREATE | ((mode & 8) != 0 ? WAL : 0) | ((mode & 16) != 0 ? NO_COLLATORS : 0);
    try { return all.open(vm, path, flags, (Obj) a[2], a.length > 3 ? (Obj) a[3] : null); }
    catch (Error e) { throw e.guest(vm); }
  }
  static boolean contextMethod(String method) {
    return method.equals("deleteDatabase(" + S + ")Z") || method.equals("databaseList()[" + S)
        || method.equals("openOrCreateDatabase(" + S + "I" + FACTORY + ")" + DB) || method.equals("openOrCreateDatabase(" + S + "I" + FACTORY + ERRORS + ")" + DB);
  }

  // ---- SQLiteOpenHelper ----

  private static final class Helper {
    final Obj context;
    final String name;
    final int version;
    Options options;
    Obj handle;
    boolean opening;

    Helper(Obj context, String name, int version, Options options) {
      if (version < 1) throw argument("Version must be >= 1, was " + version);
      this.context = context;
      this.name = name;
      this.version = version;
      this.options = options;
    }
    Db db() { return handle == null ? null : (Db) handle.data; }
  }

  private Obj open(Vm vm, Obj owner, Helper helper, boolean writable) {
    synchronized (helper) {
      if (helper.db() != null) {
        if (!helper.db().isOpen()) helper.handle = null;
        else if (!writable || !helper.db().readOnly()) return helper.handle;
      }
      if (helper.opening) throw state("getDatabase called recursively");
      helper.opening = true;
      Obj db = null;
      try {
        String path = helper.name == null ? ":memory:" : path(vm, helper.context == null || helper.name.startsWith("/")
            ? vm.storage.context("getDatabasePath(" + S + ")" + FILE, new Object[]{helper.name})
            : vm.call(helper.context, "getDatabasePath", "(" + S + ")" + FILE, helper.name));
        db = open(vm, path, helper.options);
        String one = "(" + DB + ")V", versions = "(" + DB + "II)V";
        vm.call(owner, "onConfigure", one, db);
        int version = (int) ((Db) db.data).pragma("user_version");
        if (version != helper.version) {
          if (((Db) db.data).readOnly()) throw Platform.error(vm, "Landroid/database/sqlite/SQLiteException;",
              "Can't upgrade read-only database from version " + version + " to " + helper.version + ": " + helper.name);
          vm.call(db, "beginTransaction", "()V");
          try {
            if (version == 0) vm.call(owner, "onCreate", one, db);
            else vm.call(owner, version > helper.version ? "onDowngrade" : "onUpgrade", versions, db, version, helper.version);
            vm.call(db, "setVersion", "(I)V", helper.version);
            vm.call(db, "setTransactionSuccessful", "()V");
          } finally { vm.call(db, "endTransaction", "()V"); }
        }
        vm.call(owner, "onOpen", one, db);
        return helper.handle = db;
      } finally {
        helper.opening = false;
        if (db != null && db != helper.handle) ((Db) db.data).close();
      }
    }
  }

  private Object helper(Vm vm, String name, String method, Obj self, Object[] a) {
    if (name.equals("<init>")) {
      if (method.contains(PARAMS)) self.data = new Helper((Obj) a[0], (String) a[1], (int) a[2], (Options) ((Obj) a[3]).data);
      else self.data = new Helper((Obj) a[0], (String) a[1], (int) a[3], new Options(CREATE, (Obj) a[2], a.length > 4 ? (Obj) a[4] : null, null, null, -1));
      return null;
    }
    if (name.equals("onConfigure") || name.equals("onOpen")) return null;
    if (name.equals("onDowngrade")) throw Platform.error(vm, "Landroid/database/sqlite/SQLiteException;",
        "Can't downgrade database from version " + a[1] + " to " + a[2]);
    Helper h = (Helper) self.data;
    switch (name) {
      case "getDatabaseName" -> { return h.name; }
      case "getReadableDatabase" -> { return open(vm, self, h, false); }
      case "getWritableDatabase" -> { return open(vm, self, h, true); }
      case "setWriteAheadLoggingEnabled" -> {
        synchronized (h) {
          boolean on = (int) a[0] != 0;
          if (h.db() != null && h.db().isOpen() && !h.db().readOnly()) { if (on) h.db().enableLog(); else h.db().disableLog(); }
          Options o = h.options;
          h.options = new Options(on ? o.flags | WAL : o.flags & ~WAL, o.factory, o.errors, o.journal, o.sync, o.idle);
        }
      }
      case "setOpenParams" -> {
        if (h.db() != null && h.db().isOpen()) throw state("OpenParams cannot be set after opening the database");
        h.options = (Options) ((Obj) a[0]).data;
      }
      case "setIdleConnectionTimeout", "setLookasideConfig" -> {
        if (h.db() != null && h.db().isOpen()) throw state("Connection timeout setting cannot be changed after opening the database");
      }
      case "close" -> {
        synchronized (h) {
          if (h.opening) throw state("Closed during initialization");
          if (h.db() != null) h.db().close();
          h.handle = null;
        }
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    Database all = vm.framework.database;
    try {
      return switch (owner) {
        case DB -> self == null ? all.open(vm, name, method, a) : all.database(vm, self, (Db) self.data, name, method, a);
        case PROGRAM, STATEMENT, QUERY -> self.data instanceof Program p ? p.invoke(name, a) : Platform.MISSING;
        case HELPER -> all.helper(vm, name, method, self, a);
        case PARAMS, PARAMS_BUILDER -> params(vm, owner, name, method, self, a);
        // The cursor a factory makes keeps its driver only to requery, which this one's query can do itself.
        case DRIVER -> name.startsWith("cursor") ? null : Platform.MISSING;
        default -> Platform.MISSING;
      };
    } catch (Error e) { throw e.guest(vm); }
  }

  /** Closing the last connection checkpoints its WAL and rolls back any unfinished transaction.
   * An ART data slot takes its snapshot after this, before the temporary files go away. */
  void closeConnections() {
    List<Db> all;
    synchronized (open) { all = List.copyOf(open); }
    for (Db db : all) db.close();
  }

  @Override public void close() {
    beginShutdown();
    closeConnections();
    removeFolder();
  }

  private void unregister() {
    // A worker can run hundreds of guests. Never retain one for the lifetime of the JVM.
    try { Runtime.getRuntime().removeShutdownHook(cleanup); }
    catch (IllegalStateException ignored) {} // already shutting down
    cleanup = null;
  }

  private synchronized void removeFolder() {
    if (folder == null) return;
    try {
      // Pending GuestFiles writes and SQLite sidecar creation use the old path.
      // Rename before listing so neither can add files after the scan. Windows
      // cannot rename an open database directory.
      if (!System.getProperty("os.name").startsWith("Windows") && !folder.getFileName().toString().endsWith(".closing")) {
        Path retired = folder.resolveSibling(folder.getFileName() + ".closing");
        folder = Files.move(folder, retired, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
      }
      if (Files.isDirectory(folder, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        try (var files = Files.list(folder)) {
          for (Path file : files.toList()) Files.deleteIfExists(file);
        }
      }
      Files.deleteIfExists(folder);
    } catch (IOException | java.io.UncheckedIOException e) {
      System.err.println("[apksim] could not remove " + folder + ": " + e.getMessage());
      return; // Keep the actual path for a retry at close or JVM shutdown.
    }
    folder = null;
    unregister();
  }
}
