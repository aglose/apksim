package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.math.BigDecimal;
import java.math.MathContext;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * android.database cursors. A query keeps a window of rows and runs again for others, so it is not limited by memory
 * and runs when the app first asks for a row. An app's own AbstractCursor answers through its own methods.
 */
final class Cursors {
  private static final String P = "Landroid/database/", S = "Ljava/lang/String;";
  static final String CURSOR = P + "Cursor;", ABSTRACT = P + "AbstractCursor;", WINDOWED = P + "AbstractWindowedCursor;", WRAPPER = P + "CursorWrapper;";
  static final String SQL = P + "sqlite/SQLiteCursor;", MATRIX = P + "MatrixCursor;", ROW = P + "MatrixCursor$RowBuilder;", MERGE = P + "MergeCursor;";
  static final String WINDOW = P + "CursorWindow;";
  /** Android's window size (config_cursorWindowSize). */
  static final int WINDOW_BYTES = 2 << 20;
  private static final String CONTENT = "Landroid/database/ContentObserver;", DATA = "Landroid/database/DataSetObserver;";
  private static final String BUNDLE = "Landroid/os/Bundle;", URI = GuestUri.TYPE, RESOLVER = "Landroid/content/ContentResolver;";

  private Cursors() {}

  /** Rows in memory: a MatrixCursor's, or the part of a query's that is loaded. */
  private static final class Window {
    int start, columns, bytes;
    final List<Object[]> rows = new ArrayList<>();
    boolean add(Object[] row) {
      int size = 16 * row.length;
      for (Object value : row) size += size(value);
      if (bytes + size > WINDOW_BYTES) return false;
      bytes += size;
      return rows.add(row);
    }
    boolean has(int row) { return row >= start && row < start + rows.size(); }
    Object cell(int row, int column) {
      if (!has(row) || column < 0 || column >= rows.get(row - start).length)
        throw state("Couldn't read row " + (row - start) + ", col " + column + " from CursorWindow.  "
            + "Make sure the Cursor is initialized correctly before accessing data from it.");
      return rows.get(row - start)[column];
    }
  }

  private static class State {
    int position = -1;
    boolean closed;
    Obj extras, uri, resolver, relay, window;
    List<Object> uris = List.of();
    final List<Object> data = new ArrayList<>(), content = new ArrayList<>();
  }
  private static final class Matrix extends State {
    final String[] names;
    final List<Object[]> rows;
    Matrix(String[] names, List<Object[]> rows) { this.names = names; this.rows = rows; }
  }
  private static final class Row {
    final Matrix matrix;
    final Object[] values;
    int next;
    Row(Matrix matrix, Object[] values) { this.matrix = matrix; this.values = values; }
  }
  private static final class Query extends State {
    final Database.Program program;
    final Obj database, signal;
    final Window loaded = new Window();
    int count = -1, capacity;
    boolean forward;
    Query(Obj database, Database.Program program, Obj signal) { this.database = database; this.program = program; this.signal = signal; }

    void load(int row) {
      loaded.rows.clear();
      boolean first = count < 0;
      // A third of the window before the wanted row, for an app that walks backwards.
      int start = first || forward ? row : Math.max(0, Math.min(row - capacity / 3, count - capacity));
      Database.Fill fill = program.fill(start, row, first, loaded.rows, signal);
      loaded.start = fill.start();
      if (first) { count = fill.count(); capacity = loaded.rows.size(); }
    }
    int count() {
      if (count < 0) load(0);
      return count;
    }
  }
  private static final class Merged extends State {
    final Object[] cursors;
    Object current;
    Merged(Object[] cursors) { this.cursors = cursors; current = cursors.length == 0 ? null : cursors[0]; }
  }
  private record Wrapped(Object cursor) {}

  static Obj of(String[] names, List<Object[]> rows) {
    Obj out = new Obj(MATRIX);
    out.data = new Matrix(names, rows);
    return out;
  }

  static Obj query(Vm vm, Obj database, Database.Program program, Obj signal) {
    Obj out = vm.allocate(SQL);
    out.data = new Query(database, program, signal);
    return out;
  }

  private static Vm.Thrown state(String message) { return new Vm.Thrown(new IllegalStateException(message)); }
  private static int bit(boolean b) { return b ? 1 : 0; }

  // ---- cell values ----

  /** C's %g, which is how a window turns a real number into text. */
  static String general(double value) {
    if (value == 0) return 1 / value < 0 ? "-0" : "0";
    if (Double.isNaN(value) || Double.isInfinite(value)) return Double.isNaN(value) ? "nan" : value > 0 ? "inf" : "-inf";
    BigDecimal rounded = new BigDecimal(value).round(new MathContext(6, java.math.RoundingMode.HALF_EVEN)).stripTrailingZeros();
    int exponent = rounded.precision() - rounded.scale() - 1;
    if (exponent >= -4 && exponent < 6) return rounded.toPlainString();
    String digits = rounded.unscaledValue().abs().toString();
    return (value < 0 ? "-" : "") + digits.charAt(0) + (digits.length() > 1 ? "." + digits.substring(1) : "")
        + "e" + (exponent < 0 ? "-" : "+") + (Math.abs(exponent) < 10 ? "0" : "") + Math.abs(exponent);
  }

  private static final java.util.regex.Pattern INTEGER = java.util.regex.Pattern.compile("\\s*([+-]?\\d+)"),
      REAL = java.util.regex.Pattern.compile("\\s*([+-]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][+-]?\\d+)?)");

  private static Object convert(Vm vm, String getter, Object v) {
    if (v instanceof byte[] && !getter.equals("getBlob") && !getter.equals("getType"))
      throw Platform.error(vm, "Landroid/database/sqlite/SQLiteException;", "Unable to convert BLOB to "
          + (getter.equals("getString") ? "string" : getter.equals("getDouble") || getter.equals("getFloat") ? "double" : "long"));
    switch (getter) {
      case "getString": return v == null || v instanceof String ? v : v instanceof Double d ? general(d) : v.toString();
      case "getType": return v == null ? 0 : v instanceof Long ? 1 : v instanceof Double ? 2 : v instanceof String ? 3 : 4;
      case "getBlob":
        if (v instanceof String text) { // with the terminator the window stores
          byte[] utf = text.getBytes(StandardCharsets.UTF_8);
          return Arrays.copyOf(utf, utf.length + 1);
        }
        if (v instanceof Number) throw Platform.error(vm, "Landroid/database/sqlite/SQLiteException;",
            (v instanceof Long ? "INTEGER" : "FLOAT") + " data in nativeGetBlob ");
        return v == null ? null : ((byte[]) v).clone();
      case "getDouble": case "getFloat": {
        double d = 0;
        if (v instanceof Number n) d = n.doubleValue();
        else if (v instanceof String text) { var m = REAL.matcher(text); if (m.lookingAt()) d = Double.parseDouble(m.group(1)); }
        return getter.equals("getFloat") ? (Object) Float.floatToRawIntBits((float) d) : (Object) Double.doubleToRawLongBits(d);
      }
      default: {
        long n = 0;
        if (v instanceof Number number) n = number.longValue();
        else if (v instanceof String text) {
          var m = INTEGER.matcher(text);
          if (m.lookingAt()) {
            var big = new java.math.BigInteger(m.group(1));
            n = big.bitLength() < 64 ? big.longValue() : big.signum() < 0 ? Long.MIN_VALUE : Long.MAX_VALUE;
          }
        }
        return getter.equals("getLong") ? (Object) n : getter.equals("getInt") ? (Object) (int) n : (Object) (int) (short) n;
      }
    }
  }

  /** A MatrixCursor holds Java objects and converts with their own methods. */
  private static Object plain(String getter, Object v) {
    if (v instanceof Boolean && !getter.equals("getString") && !getter.equals("getType")) v = v.toString();
    Number n = v instanceof Number number ? number : null;
    return switch (getter) {
      case "getString" -> v == null ? null : v.toString();
      case "getBlob" -> (byte[]) v;
      case "getType" -> v == null ? 0 : v instanceof byte[] ? 4 : v instanceof Float || v instanceof Double ? 2
          : v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte ? 1 : 3;
      case "getLong" -> v == null ? 0L : n != null ? n.longValue() : Long.parseLong(v.toString());
      case "getInt" -> v == null ? 0 : n != null ? n.intValue() : Integer.parseInt(v.toString());
      case "getShort" -> v == null ? 0 : n != null ? (int) n.shortValue() : (int) Short.parseShort(v.toString());
      case "getDouble" -> Double.doubleToRawLongBits(v == null ? 0 : n != null ? n.doubleValue() : Double.parseDouble(v.toString()));
      default -> Float.floatToRawIntBits(v == null ? 0 : n != null ? n.floatValue() : Float.parseFloat(v.toString()));
    };
  }

  private static boolean getter(String name) {
    return switch (name) {
      case "getString", "getBlob", "getType", "getLong", "getInt", "getShort", "getDouble", "getFloat" -> true;
      default -> false;
    };
  }

  // ---- positions ----

  private static int count(Vm vm, Obj self, State s) {
    if (self instanceof Inst) return (int) vm.call(self, "getCount", "()I");
    if (s instanceof Query q) return q.count();
    if (s instanceof Matrix m) return m.rows.size();
    int sum = 0;
    for (Object cursor : ((Merged) s).cursors) if (cursor != null) sum += (int) vm.call(cursor, "getCount", "()I");
    return sum;
  }

  private static String[] names(Vm vm, Obj self, State s) {
    if (self instanceof Inst) return strings(vm.call(self, "getColumnNames", "()[" + S));
    if (s instanceof Query q) return q.program.info.names();
    if (s instanceof Matrix m) return m.names;
    Object current = ((Merged) s).current;
    return current == null ? new String[0] : strings(vm.call(current, "getColumnNames", "()[" + S));
  }
  private static String[] strings(Object array) {
    return array instanceof String[] names ? names : Arrays.copyOf((Object[]) array, ((Object[]) array).length, String[].class);
  }

  private static boolean moved(Vm vm, State s, int row) {
    if (s instanceof Query q) { if (!q.loaded.has(row)) q.load(row); }
    else if (s instanceof Merged m) {
      m.current = null;
      int start = 0;
      for (Object cursor : m.cursors) {
        if (cursor == null) continue;
        int size = (int) vm.call(cursor, "getCount", "()I");
        if (row < start + size) {
          m.current = cursor;
          return (int) vm.call(cursor, "moveToPosition", "(I)Z", row - start) != 0;
        }
        start += size;
      }
      return false;
    }
    return true;
  }

  private static int move(Vm vm, Obj self, State s, int to) {
    open(s);
    int count = count(vm, self, s);
    if (to >= count) { s.position = count; return 0; }
    if (to < 0) { s.position = -1; return 0; }
    if (to == s.position) return 1;
    boolean result = self instanceof Inst ? (int) vm.call(self, "onMove", "(II)Z", s.position, to) != 0 : moved(vm, s, to);
    s.position = result ? to : -1;
    return bit(result);
  }

  private static void open(State s) { if (s instanceof Query q && s.closed) q.program.check(); }

  private static void check(Vm vm, Obj self, State s) {
    int count = count(vm, self, s);
    if (s.position == -1 || s.position == count) throw Platform.error(vm, "Landroid/database/CursorIndexOutOfBoundsException;",
        "Index " + s.position + " requested, with a size of " + count);
  }

  private static Vm.Thrown stale(Vm vm) {
    return Platform.error(vm, "Landroid/database/StaleDataException;",
        "Attempting to access a closed CursorWindow.Most probable cause: cursor is deactivated prior to calling this method.");
  }

  private static Object cell(Vm vm, State s, int column) {
    if (s instanceof Matrix m) {
      String problem = column < 0 || column >= m.names.length ? "Requested column: " + column + ", # of columns: " + m.names.length
          : s.position < 0 ? "Before first row." : s.position >= m.rows.size() ? "After last row." : null;
      if (problem != null) throw Platform.error(vm, "Landroid/database/CursorIndexOutOfBoundsException;", problem);
      return m.rows.get(s.position)[column];
    }
    Query q = (Query) s;
    if (s.closed) throw stale(vm);
    if (s.position < 0 || s.position >= q.count()) throw Platform.error(vm, "Landroid/database/CursorIndexOutOfBoundsException;",
        "Index " + s.position + " requested, with a size of " + q.count());
    return q.loaded.cell(s.position, column);
  }

  // ---- calls ----

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    try {
      if (owner.equals(WINDOW)) return window(vm, name, self, a);
      if (owner.equals(ROW)) return row(vm, name, self, a);
      if (owner.equals(WRAPPER)) return wrapper(vm, name, method, self, a);
      if (owner.equals(CURSOR)) return Platform.MISSING;
      if (name.equals("<init>")) {
        self.data = switch (owner) {
          case MATRIX -> new Matrix(strings(a[0]), new ArrayList<>());
          case MERGE -> new Merged((Object[]) a[0]);
          case SQL -> new Query(a.length == 4 ? (Obj) a[0] : null, (Database.Program) ((Obj) a[a.length - 1]).data, null);
          default -> new State();
        };
        return null;
      }
      State s = (State) self.data;
      Object result = switch (owner) {
        case SQL -> query(vm, name, self, (Query) s, a);
        case MATRIX -> matrix(vm, name, method, self, (Matrix) s, a);
        case MERGE -> merged(vm, name, method, self, (Merged) s, a);
        default -> Platform.MISSING;
      };
      if (result == Platform.MISSING && (owner.equals(WINDOWED) || owner.equals(SQL))) result = windowed(vm, name, self, s, a);
      return result == Platform.MISSING ? common(vm, name, method, self, s, a) : result;
    } catch (Database.Error e) { throw e.guest(vm); }
  }

  private static Object query(Vm vm, String name, Obj self, Query q, Object[] a) {
    if (getter(name)) return convert(vm, name, cell(vm, q, (int) a[0]));
    switch (name) {
      case "getCount" -> { open(q); return q.count(); }
      case "getColumnNames" -> { return q.program.info.names().clone(); }
      case "getColumnIndex" -> {
        String column = (String) a[0];
        column = column.substring(column.lastIndexOf('.') + 1);
        String[] names = q.program.info.names();
        for (int i = names.length - 1; i >= 0; i--) if (names[i].equals(column)) return i;
        return -1;
      }
      case "getDatabase" -> { return q.database; }
      case "onMove" -> { return bit(moved(vm, q, (int) a[1])); }
      case "isNull" -> { return bit(cell(vm, q, (int) a[0]) == null); }
      case "requery" -> {
        if (q.closed) return 0;
        q.position = -1;
        q.count = -1;
        q.loaded.rows.clear();
        notify(vm, q, "onChanged");
        return 1;
      }
      case "setSelectionArguments" -> {
        Object[] args = (Object[]) a[0];
        for (int i = 0; i < args.length; i++) q.program.invoke("bindString", new Object[]{i + 1, args[i]});
      }
      case "setFillWindowForwardOnly" -> q.forward = (int) a[0] != 0;
      case "getWindow" -> {
        if (q.closed) return null;
        Obj out = vm.allocate(WINDOW);
        out.data = q.loaded;
        return out;
      }
      case "hasWindow" -> { return bit(!q.closed && !q.loaded.rows.isEmpty()); }
      case "close" -> {
        q.loaded.rows.clear();
        q.program.invoke("close", a);
        return Platform.MISSING; // and what every cursor does
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** An app's AbstractWindowedCursor reads the window it was given. */
  private static Object windowed(Vm vm, String name, Obj self, State s, Object[] a) {
    if (getter(name) || name.equals("isNull")) {
      check(vm, self, s);
      if (s.window == null) throw stale(vm);
      Object value = ((Window) s.window.data).cell(s.position, (int) a[0]);
      return name.equals("isNull") ? bit(value == null) : convert(vm, name, value);
    }
    switch (name) {
      case "isBlob" -> { return bit((int) vm.call(self, "getType", "(I)I", a[0]) == 4); }
      case "isString" -> { return bit((int) vm.call(self, "getType", "(I)I", a[0]) == 3); }
      case "isLong" -> { return bit((int) vm.call(self, "getType", "(I)I", a[0]) == 1); }
      case "isFloat" -> { return bit((int) vm.call(self, "getType", "(I)I", a[0]) == 2); }
      case "getWindow" -> { return s.window; }
      case "hasWindow" -> { return bit(s.window != null); }
      case "setWindow" -> { s.window = (Obj) a[0]; return null; }
      default -> { return Platform.MISSING; }
    }
  }

  private static Object[] values(Matrix m, Object from) {
    List<Object> values = new ArrayList<>();
    if (from instanceof Object[] array) for (Object value : array) values.add(Interpreter.identity(value));
    else for (Object value : (Iterable<?>) from) values.add(Interpreter.identity(value));
    if (values.size() != m.names.length) throw new Vm.Thrown(new IllegalArgumentException("columnNames.length = " + m.names.length
        + ", columnValues.length = " + values.size()));
    return values.toArray();
  }

  private static Object matrix(Vm vm, String name, String method, Obj self, Matrix m, Object[] a) {
    if (getter(name)) return plain(name, cell(vm, m, (int) a[0]));
    switch (name) {
      case "getCount" -> { return m.rows.size(); }
      case "getColumnNames" -> { return m.names; }
      case "isNull" -> { return bit(cell(vm, m, (int) a[0]) == null); }
      case "addRow" -> {
        if (method.contains("Iterable")) {
          var each = vm.call(a[0], "iterator", "()Ljava/util/Iterator;");
          List<Object> values = new ArrayList<>();
          while ((int) vm.call(each, "hasNext", "()Z") != 0) values.add(vm.call(each, "next", "()Ljava/lang/Object;"));
          m.rows.add(values(m, values));
        } else m.rows.add(values(m, a[0]));
        return null;
      }
      case "newRow" -> {
        Object[] values = new Object[m.names.length];
        m.rows.add(values);
        Obj out = vm.allocate(ROW);
        out.data = new Row(m, values);
        return out;
      }
      default -> { return Platform.MISSING; }
    }
  }

  private static Object row(Vm vm, String name, Obj self, Object[] a) {
    Row row = (Row) self.data;
    if (!name.equals("add")) return Platform.MISSING;
    if (a.length == 1) {
      if (row.next == row.values.length) throw Platform.error(vm, "Landroid/database/CursorIndexOutOfBoundsException;", "No more columns left.");
      row.values[row.next++] = Interpreter.identity(a[0]);
    } else for (int i = 0; i < row.values.length; i++) if (row.matrix.names[i].equals(a[0])) row.values[i] = Interpreter.identity(a[1]);
    return self;
  }

  private static Object merged(Vm vm, String name, String method, Obj self, Merged m, Object[] a) {
    if (getter(name) || name.equals("isNull")) {
      if (m.current == null) throw Platform.error(vm, "Landroid/database/CursorIndexOutOfBoundsException;",
          "Index " + m.position + " requested, with a size of " + count(vm, self, m));
      return vm.call(m.current, name, method.substring(name.length()), a);
    }
    switch (name) {
      case "getCount" -> {
        int sum = 0;
        for (Object cursor : m.cursors) if (cursor != null) sum += (int) vm.call(cursor, "getCount", "()I");
        return sum;
      }
      case "getColumnNames" -> { return m.current == null ? new String[0] : vm.call(m.current, "getColumnNames", "()[" + S); }
      case "onMove" -> { return bit(moved(vm, m, (int) a[1])); }
      case "close", "deactivate", "registerContentObserver", "unregisterContentObserver", "registerDataSetObserver", "unregisterDataSetObserver" -> {
        for (Object cursor : m.cursors) if (cursor != null) vm.call(cursor, name, method.substring(name.length()), a);
        return name.equals("close") ? Platform.MISSING : null;
      }
      case "requery" -> {
        for (Object cursor : m.cursors) if (cursor != null && (int) vm.call(cursor, "requery", "()Z") == 0) return 0;
        return 1;
      }
      default -> { return Platform.MISSING; }
    }
  }

  private static void notify(Vm vm, State s, String event) {
    for (int i = s.data.size() - 1; i >= 0; i--) vm.call(s.data.get(i), event, "()V");
  }

  private static void register(List<Object> list, Object observer, boolean add, String kind) {
    if (observer == null) throw new Vm.Thrown(new IllegalArgumentException("The observer is null."));
    if (add == list.contains(observer)) throw state("Observer " + observer + (add ? " is already registered." : " was not registered."));
    if (add) list.add(observer); else list.remove(observer);
  }

  private static Object common(Vm vm, String name, String method, Obj self, State s, Object[] a) {
    switch (name) {
      case "getPosition" -> { return s.position; }
      case "moveToPosition" -> { return move(vm, self, s, (int) a[0]); }
      case "move" -> { return move(vm, self, s, s.position + (int) a[0]); }
      case "moveToFirst" -> { return move(vm, self, s, 0); }
      case "moveToLast" -> { open(s); return move(vm, self, s, count(vm, self, s) - 1); }
      case "moveToNext" -> { return move(vm, self, s, s.position + 1); }
      case "moveToPrevious" -> { return move(vm, self, s, s.position - 1); }
      case "isFirst" -> { return bit(s.position == 0 && count(vm, self, s) != 0); }
      case "isLast" -> { int count = count(vm, self, s); return bit(s.position == count - 1 && count != 0); }
      case "isBeforeFirst" -> { return bit(count(vm, self, s) == 0 || s.position == -1); }
      case "isAfterLast" -> { int count = count(vm, self, s); return bit(count == 0 || s.position == count); }
      case "onMove" -> { return 1; }
      case "checkPosition" -> check(vm, self, s);
      case "getColumnCount" -> { return names(vm, self, s).length; }
      case "getColumnName" -> { return names(vm, self, s)[(int) a[0]]; }
      case "getColumnIndex" -> {
        String column = (String) a[0];
        column = column.substring(column.lastIndexOf('.') + 1);
        String[] names = names(vm, self, s);
        for (int i = 0; i < names.length; i++) if (names[i].equalsIgnoreCase(column)) return i;
        return -1;
      }
      case "getColumnIndexOrThrow" -> {
        int index = (int) vm.call(self, "getColumnIndex", "(" + S + ")I", a[0]);
        if (index < 0) throw new Vm.Thrown(new IllegalArgumentException("column '" + a[0] + "' does not exist. Available columns: "
            + Arrays.toString(names(vm, self, s))));
        return index;
      }
      case "getType" -> { return 3; }
      case "getBlob" -> throw new Vm.Thrown(new UnsupportedOperationException("getBlob is not supported"));
      case "isClosed" -> { return bit(s.closed); }
      case "close" -> {
        if (s.closed) return null;
        s.closed = true;
        s.content.clear();
        s.window = null;
        if (s.relay != null) vm.call(s.resolver, "unregisterContentObserver", "(" + CONTENT + ")V", s.relay);
        s.relay = null;
        notify(vm, s, "onInvalidated");
      }
      case "deactivate" -> notify(vm, s, "onInvalidated");
      case "requery" -> { notify(vm, s, "onChanged"); return 1; }
      case "registerDataSetObserver", "unregisterDataSetObserver" -> register(s.data, a[0], name.startsWith("reg"), DATA);
      case "registerContentObserver", "unregisterContentObserver" -> {
        if (name.startsWith("reg") || !s.closed) register(s.content, a[0], name.startsWith("reg"), CONTENT); // closing already dropped them
      }
      case "onChange" -> changed(vm, s, (int) a[0], null);
      case "setNotificationUri" -> notification(vm, s, (Obj) a[0], a[1] == null ? List.of() : List.of(a[1]));
      case "getNotificationUri" -> { return s.uri; }
      case "getNotificationUris" -> { return s.uri == null ? null : new ArrayList<>(s.uris); }
      case "setNotificationUris" -> notification(vm, s, (Obj) a[0], vm.bridge.items(a[1]));
      case "copyStringToBuffer" -> vm.call(a[1], "copy", "(" + S + ")V", vm.call(self, "getString", "(I)" + S, a[0]));
      case "getExtras" -> { return s.extras == null ? vm.construct(BUNDLE) : s.extras; }
      case "setExtras" -> s.extras = (Obj) a[0];
      case "respond" -> { return vm.construct(BUNDLE); }
      case "getWantsAllOnMoveCalls" -> { return 0; }
      case "getWindow" -> { return null; }
      case "fillWindow" -> fill(vm, self, (int) a[0], (Window) ((Obj) a[1]).data);
      case "finalize" -> {}
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static void changed(Vm vm, State s, int own, Object uri) {
    for (Object observer : List.copyOf(s.content)) vm.call(observer, "dispatchChange", "(Z" + URI + ")V", own, uri);
  }

  private static void notification(Vm vm, State s, Obj resolver, List<Object> uris) {
    if (s.relay != null) vm.call(s.resolver, "unregisterContentObserver", "(" + CONTENT + ")V", s.relay);
    s.uris = uris;
    s.uri = uris.isEmpty() ? null : (Obj) uris.get(0);
    s.resolver = resolver;
    s.relay = null;
    if (uris.isEmpty() || resolver == null) return;
    Obj relay = new Obj(CONTENT);
    relay.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onChange(Z" + URI + "I)V") || key.equals("deliverSelfNotifications()Z"); }
      public Object call(Vm vm, String key, Object[] words) {
        if (key.startsWith("deliver")) return 1;
        changed(vm, s, (int) words[1], words[2]);
        return null;
      }
    };
    for (Object uri : uris) vm.call(resolver, "registerContentObserver", "(" + URI + "Z" + CONTENT + ")V", uri, 1, relay);
    s.relay = relay;
  }

  /** Copies rows of any cursor into a window, as a provider in another process sends them. */
  private static void fill(Vm vm, Obj self, int position, Window to) {
    int before = (int) vm.call(self, "getPosition", "()I"), columns = (int) vm.call(self, "getColumnCount", "()I");
    to.rows.clear();
    to.start = position;
    to.columns = columns;
    to.bytes = 0;
    if ((int) vm.call(self, "moveToPosition", "(I)Z", position) != 0) do {
      Object[] row = new Object[columns];
      for (int i = 0; i < columns; i++) row[i] = switch ((int) vm.call(self, "getType", "(I)I", i)) {
        case 0 -> null;
        case 1 -> vm.call(self, "getLong", "(I)J", i);
        case 2 -> Double.longBitsToDouble((long) vm.call(self, "getDouble", "(I)D", i));
        case 4 -> vm.call(self, "getBlob", "(I)[B", i);
        default -> vm.call(self, "getString", "(I)" + S, i);
      };
      if (!to.add(row)) break;
    } while ((int) vm.call(self, "moveToNext", "()Z") != 0);
    vm.call(self, "moveToPosition", "(I)Z", before);
  }

  private static Object wrapper(Vm vm, String name, String method, Obj self, Object[] a) {
    if (name.equals("<init>")) { self.data = new Wrapped(a[0]); return null; }
    Object cursor = ((Wrapped) self.data).cursor;
    if (name.equals("getWrappedCursor")) return cursor;
    return vm.call(cursor, name, method.substring(name.length()), a);
  }

  private static Object window(Vm vm, String name, Obj self, Object[] a) {
    if (name.equals("<init>")) { self.data = new Window(); return null; }
    Window w = (Window) self.data;
    if (w == null) throw state("attempt to re-open an already-closed object: CursorWindow");
    if (getter(name)) return convert(vm, name, w.cell((int) a[0], (int) a[1]));
    if (name.startsWith("put")) {
      int row = (int) a[a.length - 2] - w.start, column = (int) a[a.length - 1];
      if (row < 0 || row >= w.rows.size() || column < 0 || column >= w.columns) return 0;
      Object value = name.equals("putNull") ? null : name.equals("putDouble") ? Double.longBitsToDouble((long) a[0]) : a[0];
      int size = size(value) - size(w.rows.get(row)[column]);
      if (w.bytes + size > WINDOW_BYTES) return 0;
      w.bytes += size;
      w.rows.get(row)[column] = value;
      return 1;
    }
    switch (name) {
      case "clear" -> { w.rows.clear(); w.start = w.bytes = 0; }
      case "getNumRows" -> { return w.rows.size(); }
      case "getStartPosition" -> { return w.start; }
      case "setStartPosition" -> w.start = (int) a[0];
      case "setNumColumns" -> { if (!w.rows.isEmpty()) return 0; w.columns = (int) a[0]; return 1; }
      case "allocRow" -> { return bit(w.add(new Object[w.columns])); }
      case "freeLastRow" -> { if (!w.rows.isEmpty()) w.rows.remove(w.rows.size() - 1); }
      case "isNull" -> { return bit(w.cell((int) a[0], (int) a[1]) == null); }
      case "isBlob" -> { Object v = w.cell((int) a[0], (int) a[1]); return bit(v == null || v instanceof byte[]); }
      case "isString" -> { Object v = w.cell((int) a[0], (int) a[1]); return bit(v == null || v instanceof String); }
      case "isLong" -> { return bit(w.cell((int) a[0], (int) a[1]) instanceof Long); }
      case "isFloat" -> { return bit(w.cell((int) a[0], (int) a[1]) instanceof Double); }
      case "close", "releaseReference" -> self.data = null;
      case "acquireReference" -> {}
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static int size(Object value) {
    return value instanceof String text ? text.length() + 1 : value instanceof byte[] bytes ? bytes.length : 0;
  }

  /** The protected fields an app's own cursor reads. */
  static Object field(FieldRef f, Object receiver) {
    if (!(receiver instanceof Obj o) || !(o.data instanceof State s) || !f.owner().equals(ABSTRACT) && !f.owner().equals(WINDOWED)) return Platform.MISSING;
    return switch (f.name()) {
      case "mPos" -> s.position;
      case "mClosed" -> bit(s.closed);
      case "mWindow" -> s.window;
      case "mContentResolver" -> s.resolver;
      default -> Platform.MISSING;
    };
  }

  static boolean put(FieldRef f, Obj o, Object value) {
    if (!(o.data instanceof State s) || !f.owner().equals(ABSTRACT) && !f.owner().equals(WINDOWED)) return false;
    switch (f.name()) {
      case "mPos" -> s.position = (int) value;
      case "mClosed" -> s.closed = (int) value != 0;
      case "mWindow" -> s.window = (Obj) value;
      default -> { return false; }
    }
    return true;
  }
}
