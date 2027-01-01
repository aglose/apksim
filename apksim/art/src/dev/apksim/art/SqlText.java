package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** SQL as text: DatabaseUtils and SQLiteQueryBuilder. */
final class SqlText {
  static final String BUILDER = "Landroid/database/sqlite/SQLiteQueryBuilder;";
  private static final String S = "Ljava/lang/String;", DB = Database.DB, VALUES = GuestValues.TYPE, CURSOR = Cursors.CURSOR;
  private static final java.util.regex.Pattern LIMIT = java.util.regex.Pattern.compile("\\s*\\d+\\s*(,\\s*\\d+\\s*)?");

  private SqlText() {}

  static String select(boolean distinct, String tables, Object[] columns, String where, String group, String having, String order, String limit) {
    if ((group == null || group.isEmpty()) && having != null && !having.isEmpty())
      throw new Vm.Thrown(new IllegalArgumentException("HAVING clauses are only permitted when using a groupBy clause"));
    if (limit != null && !limit.isEmpty() && !LIMIT.matcher(limit).matches()) throw new Vm.Thrown(new IllegalArgumentException("invalid LIMIT clauses:" + limit));
    StringBuilder sql = new StringBuilder("SELECT ");
    if (distinct) sql.append("DISTINCT ");
    if (columns.length == 0) sql.append("* ");
    else sql.append(String.join(", ", Arrays.stream(columns).filter(java.util.Objects::nonNull).map(String::valueOf).toList())).append(' ');
    sql.append("FROM ").append(tables);
    clause(sql, " WHERE ", where);
    clause(sql, " GROUP BY ", group);
    clause(sql, " HAVING ", having);
    clause(sql, " ORDER BY ", order);
    clause(sql, " LIMIT ", limit);
    return sql.toString();
  }
  private static void clause(StringBuilder sql, String name, String clause) {
    if (clause != null && !clause.isEmpty()) sql.append(name).append(clause);
  }

  static String escape(String value) { return "'" + value.replace("'", "''") + "'"; }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    return builder(vm, name, method, self, a);
  }


  private static String row(Vm vm, Object cursor) {
    Object[] names = (Object[]) vm.call(cursor, "getColumnNames", "()[" + S);
    StringBuilder out = new StringBuilder().append((int) vm.call(cursor, "getPosition", "()I")).append(" {\n");
    for (int i = 0; i < names.length; i++)
      out.append("   ").append(names[i]).append('=').append((int) vm.call(cursor, "getType", "(I)I", i) == 4 ? "<unprintable>" : vm.call(cursor, "getString", "(I)" + S, i)).append('\n');
    return out.append("}\n").toString();
  }

  private static String dump(Vm vm, Object cursor) {
    StringBuilder out = new StringBuilder(">>>>> Dumping cursor " + cursor + "\n");
    if (cursor != null) {
      Object before = vm.call(cursor, "getPosition", "()I");
      vm.call(cursor, "moveToPosition", "(I)Z", -1);
      while ((int) vm.call(cursor, "moveToNext", "()Z") != 0) out.append(row(vm, cursor));
      vm.call(cursor, "moveToPosition", "(I)Z", before);
    }
    return out.append("<<<<<\n").toString();
  }

  // ---- SQLiteQueryBuilder ----

  private static final class Builder {
    String tables = "";
    Object map;
    Obj factory;
    final StringBuilder where = new StringBuilder();
    boolean distinct, strict, columns, grammar;
  }

  private static Vm.Thrown argument(String message) { return new Vm.Thrown(new IllegalArgumentException(message)); }

  private static String[] projection(Vm vm, Builder b, Object[] wanted) {
    if (b.map == null) return wanted == null ? new String[0] : Arrays.copyOf(wanted, wanted.length, String[].class);
    List<String> out = new ArrayList<>();
    if (wanted != null && wanted.length > 0) {
      for (Object column : wanted) {
        String mapped = (String) vm.call(b.map, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", column);
        if (mapped != null) out.add(mapped);
        else if (!b.strict && (((String) column).contains(" AS ") || ((String) column).contains(" as "))) out.add((String) column);
        else throw argument("Invalid column " + column);
      }
    } else {
      Object each = vm.call(vm.call(b.map, "entrySet", "()Ljava/util/Set;"), "iterator", "()Ljava/util/Iterator;");
      while ((int) vm.call(each, "hasNext", "()Z") != 0) {
        Object entry = vm.call(each, "next", "()Ljava/lang/Object;");
        if (!"_count".equals(vm.call(entry, "getKey", "()Ljava/lang/Object;"))) out.add((String) vm.call(entry, "getValue", "()Ljava/lang/Object;"));
      }
    }
    return out.toArray(String[]::new);
  }

  private static String where(Builder b, Object selection) {
    String mine = b.where.toString(), other = selection == null ? "" : (String) selection;
    if (mine.isEmpty()) return other.isEmpty() ? null : "(" + other + ")";
    return "(" + mine + ")" + (other.isEmpty() ? "" : " AND (" + other + ")");
  }

  private static Object builder(Vm vm, String name, String method, Obj self, Object[] a) {
    if (name.equals("<init>")) { self.data = new Builder(); return null; }
    if (name.equals("buildQueryString")) return select((int) a[0] != 0, (String) a[1], a[2] == null ? new Object[0] : (Object[]) a[2],
        (String) a[3], (String) a[4], (String) a[5], (String) a[6], (String) a[7]);
    if (name.equals("appendColumns")) {
      vm.call(a[0], "append", "(" + S + ")Ljava/lang/StringBuilder;",
          String.join(", ", Arrays.stream((Object[]) a[1]).filter(java.util.Objects::nonNull).map(String::valueOf).toList()) + " ");
      return null;
    }
    Builder b = (Builder) self.data;
    switch (name) {
      case "setTables" -> b.tables = (String) a[0];
      case "getTables" -> { return b.tables; }
      case "setDistinct" -> b.distinct = (int) a[0] != 0;
      case "isDistinct" -> { return b.distinct ? 1 : 0; }
      case "setStrict" -> b.strict = (int) a[0] != 0;
      case "isStrict" -> { return b.strict ? 1 : 0; }
      case "setProjectionMap" -> b.map = a[0];
      case "getProjectionMap" -> { return b.map; }
      case "setCursorFactory" -> b.factory = (Obj) a[0];
      case "getCursorFactory" -> { return b.factory; }
      case "appendWhere" -> b.where.append(vm.call(a[0], "toString", "()" + S));
      case "appendWhereEscapeString" -> b.where.append(escape((String) a[0]));
      case "appendWhereStandalone" -> b.where.append(b.where.isEmpty() ? "" : " AND ").append('(').append(vm.call(a[0], "toString", "()" + S)).append(')');
      case "buildQuery" -> {
        int skip = a.length - 6; // the deprecated form also takes arguments it never used
        return select(b.distinct, b.tables, projection(vm, b, (Object[]) a[0]), where(b, a[1]), (String) a[2 + skip], (String) a[3 + skip],
            (String) a[4 + skip], (String) a[5 + skip]);
      }
      case "query" -> {
        // db, projection, selection, args, groupBy, having, sortOrder [, limit [, signal]]
        String sql = select(b.distinct, b.tables, projection(vm, b, (Object[]) a[1]), where(b, a[2]), (String) a[4], (String) a[5], (String) a[6],
            a.length > 7 ? (String) a[7] : null);
        return vm.call(a[0], "rawQueryWithFactory", "(Landroid/database/sqlite/SQLiteDatabase$CursorFactory;" + S + "[" + S + S + Cancellation.TYPE + ")" + CURSOR,
            b.factory, sql, a[3], b.tables, a.length > 8 ? a[8] : null);
      }
      case "insert" -> { return vm.call(a[0], "insert", "(" + S + S + VALUES + ")J", b.tables, null, a[1]); }
      case "update" -> { return vm.call(a[0], "update", "(" + S + VALUES + S + "[" + S + ")I", b.tables, a[1], where(b, a[2]), a[3]); }
      case "delete" -> { return vm.call(a[0], "delete", "(" + S + S + "[" + S + ")I", b.tables, where(b, a[1]), a[2]); }
      case "buildUnionQuery" -> {
        StringBuilder sql = new StringBuilder(String.join(b.distinct ? " UNION " : " UNION ALL ", Arrays.stream((Object[]) a[0]).map(String::valueOf).toList()));
        clause(sql, " ORDER BY ", (String) a[1]);
        clause(sql, " LIMIT ", (String) a[2]);
        return sql.toString();
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
