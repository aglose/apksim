package android.content;

import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.Map;
import java.util.TreeMap;

/** One step of a batch of provider changes. Its values may point back at the results of earlier steps. */
public class ContentProviderOperation implements Parcelable {
  public static final int TYPE_INSERT = 1, TYPE_UPDATE = 2, TYPE_DELETE = 3, TYPE_ASSERT = 4, TYPE_CALL = 5;
  private static final String[] NAMES = {"", "insert", "update", "delete", "assert", "call"};

  /** The result of an earlier step: its count, the number at the end of its address, or an extra by key. */
  private static final class Back {
    final int step;
    final String key;
    Back(int step, String key) { this.step = step; this.key = key; }
    Object of(ContentProviderResult[] results, int done) {
      if (step >= done) throw new ArrayIndexOutOfBoundsException("asked for back ref " + step + " but there are only " + done + " back refs");
      ContentProviderResult r = results[step];
      if (r.extras != null) return r.extras.get(key);
      return r.uri != null ? (Object) ContentUris.parseId(r.uri) : (Object) (long) r.count;
    }
    @Override public String toString() { return "back(" + step + (key == null ? "" : "," + key) + ")"; }
  }

  private final int type;
  private final Uri uri;
  private final String method, arg, selection;
  private final TreeMap<String, Object> values, extras;
  private final TreeMap<Integer, Object> arguments;
  private final Integer expected;
  private final boolean yield, excused;

  private ContentProviderOperation(Builder b) {
    type = b.type;
    uri = b.uri;
    method = b.method;
    arg = b.arg;
    selection = b.selection;
    values = b.values;
    extras = b.extras;
    arguments = b.arguments;
    expected = b.expected;
    yield = b.yield;
    excused = b.excused;
  }

  public static Builder newInsert(Uri uri) { return new Builder(TYPE_INSERT, uri, null, null); }
  public static Builder newUpdate(Uri uri) { return new Builder(TYPE_UPDATE, uri, null, null); }
  public static Builder newDelete(Uri uri) { return new Builder(TYPE_DELETE, uri, null, null); }
  public static Builder newAssertQuery(Uri uri) { return new Builder(TYPE_ASSERT, uri, null, null); }
  public static Builder newCall(Uri uri, String method, String arg) { return new Builder(TYPE_CALL, uri, method, arg); }

  public Uri getUri() { return uri; }
  public boolean isInsert() { return type == TYPE_INSERT; }
  public boolean isDelete() { return type == TYPE_DELETE; }
  public boolean isUpdate() { return type == TYPE_UPDATE; }
  public boolean isAssertQuery() { return type == TYPE_ASSERT; }
  public boolean isCall() { return type == TYPE_CALL; }
  public boolean isWriteOperation() { return type == TYPE_DELETE || type == TYPE_INSERT || type == TYPE_UPDATE; }
  public boolean isReadOperation() { return type == TYPE_ASSERT; }
  public boolean isYieldAllowed() { return yield; }
  public boolean isExceptionAllowed() { return excused; }

  private static Object real(Object o, ContentProviderResult[] results, int done) { return o instanceof Back ? ((Back) o).of(results, done) : o; }
  static void put(ContentValues to, String key, Object v) {
    if (v == null) to.putNull(key);
    else if (v instanceof String) to.put(key, (String) v);
    else if (v instanceof Byte) to.put(key, (Byte) v);
    else if (v instanceof Short) to.put(key, (Short) v);
    else if (v instanceof Integer) to.put(key, (Integer) v);
    else if (v instanceof Long) to.put(key, (Long) v);
    else if (v instanceof Float) to.put(key, (Float) v);
    else if (v instanceof Double) to.put(key, (Double) v);
    else if (v instanceof Boolean) to.put(key, (Boolean) v);
    else if (v instanceof byte[]) to.put(key, (byte[]) v);
    else throw new IllegalArgumentException("bad value type: " + v.getClass().getName());
  }
  public ContentValues resolveValueBackReferences(ContentProviderResult[] results, int done) {
    if (values == null) return null;
    ContentValues out = new ContentValues();
    for (Map.Entry<String, Object> e : values.entrySet()) put(out, e.getKey(), real(e.getValue(), results, done));
    return out;
  }
  public Bundle resolveExtrasBackReferences(ContentProviderResult[] results, int done) {
    if (extras == null) return null;
    Bundle out = new Bundle();
    for (Map.Entry<String, Object> e : extras.entrySet()) {
      Object v = real(e.getValue(), results, done);
      if (v == null || v instanceof String) out.putString(e.getKey(), (String) v);
      else if (v instanceof Integer) out.putInt(e.getKey(), (Integer) v);
      else if (v instanceof Long) out.putLong(e.getKey(), (Long) v);
      else if (v instanceof Boolean) out.putBoolean(e.getKey(), (Boolean) v);
      else if (v instanceof Double) out.putDouble(e.getKey(), (Double) v);
      else if (v instanceof Bundle) out.putBundle(e.getKey(), (Bundle) v);
      else if (v instanceof Parcelable) out.putParcelable(e.getKey(), (Parcelable) v);
      else if (v instanceof java.io.Serializable) out.putSerializable(e.getKey(), (java.io.Serializable) v);
      else throw new IllegalArgumentException("bad value type: " + v.getClass().getName());
    }
    return out;
  }
  public String[] resolveSelectionArgsBackReferences(ContentProviderResult[] results, int done) {
    if (arguments == null) return null;
    String[] out = new String[arguments.isEmpty() ? 0 : arguments.lastKey() + 1];
    for (Map.Entry<Integer, Object> e : arguments.entrySet()) {
      Object v = real(e.getValue(), results, done);
      out[e.getKey()] = v == null ? null : String.valueOf(v);
    }
    return out;
  }

  public ContentProviderResult apply(ContentProvider provider, ContentProviderResult[] results, int done) throws OperationApplicationException {
    if (!excused) return run(provider, results, done);
    try { return run(provider, results, done); } catch (Exception e) { return new ContentProviderResult(e); }
  }
  private ContentProviderResult run(ContentProvider provider, ContentProviderResult[] results, int done) throws OperationApplicationException {
    ContentValues v = resolveValueBackReferences(results, done);
    Bundle x = resolveExtrasBackReferences(results, done);
    String[] args = resolveSelectionArgsBackReferences(results, done);
    if (type == TYPE_INSERT) {
      Uri made = x == null ? provider.insert(uri, v) : provider.insert(uri, v, x);
      if (made == null) throw new OperationApplicationException("Insert into " + uri + " returned no result");
      return new ContentProviderResult(made);
    }
    if (type == TYPE_CALL) return new ContentProviderResult(provider.call(uri.getAuthority(), method, arg, x));
    if (x != null) {
      if (selection != null) x.putString("android:query-arg-sql-selection", selection);
      if (args != null) x.putStringArray("android:query-arg-sql-selection-args", args);
    }
    int rows;
    if (type == TYPE_DELETE) rows = x == null ? provider.delete(uri, selection, args) : provider.delete(uri, x);
    else if (type == TYPE_UPDATE) rows = x == null ? provider.update(uri, v, selection, args) : provider.update(uri, v, x);
    else {
      String[] columns = null;
      if (v != null) {
        columns = values.keySet().toArray(new String[0]);
      }
      try (Cursor c = provider.query(uri, columns, selection, args, null)) {
        rows = c.getCount();
        while (columns != null && c.moveToNext())
          for (int i = 0; i < columns.length; i++)
            if (!TextUtils.equals(c.getString(i), v.getAsString(columns[i])))
              throw new OperationApplicationException("Found value " + c.getString(i) + " when expected " + v.getAsString(columns[i]) + " for column " + columns[i]);
      }
    }
    if (expected != null && expected != rows) throw new OperationApplicationException("Expected " + expected + " rows but actual " + rows);
    return new ContentProviderResult(rows);
  }
  /** What a provider that does not do better does with a batch. The engine's ContentProvider calls it. */
  static ContentProviderResult[] all(ContentProvider provider, ArrayList<ContentProviderOperation> steps) throws OperationApplicationException {
    ContentProviderResult[] out = new ContentProviderResult[steps.size()];
    for (int i = 0; i < out.length; i++) out[i] = steps.get(i).apply(provider, out, i);
    return out;
  }

  @Override public String toString() {
    return "ContentProviderOperation(type=" + NAMES[type] + " uri=" + uri + (values == null ? "" : " values=" + values) + (selection == null ? "" : " selection=" + selection)
        + (arguments == null ? "" : " selectionArgs=" + arguments) + (expected == null ? "" : " expectedCount=" + expected) + ")";
  }

  // -- In a parcel

  private static void write(Parcel out, Map<?, Object> map) {
    out.writeInt(map == null ? -1 : map.size());
    if (map != null) for (Map.Entry<?, Object> e : map.entrySet()) {
      out.writeValue(e.getKey());
      boolean back = e.getValue() instanceof Back;
      out.writeInt(back ? 1 : 0);
      if (back) {
        out.writeInt(((Back) e.getValue()).step);
        out.writeString(((Back) e.getValue()).key);
      } else out.writeValue(e.getValue());
    }
  }
  @SuppressWarnings("unchecked") private static <K> TreeMap<K, Object> read(Parcel in) {
    int n = in.readInt();
    if (n < 0) return null;
    TreeMap<K, Object> out = new TreeMap<>();
    for (int i = 0; i < n; i++) {
      K key = (K) in.readValue(null);
      out.put(key, in.readInt() == 1 ? new Back(in.readInt(), in.readString()) : in.readValue(null));
    }
    return out;
  }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(type);
    uri.writeToParcel(out, flags);
    out.writeString(method);
    out.writeString(arg);
    out.writeString(selection);
    write(out, values);
    write(out, extras);
    write(out, arguments);
    out.writeInt(expected == null ? 0 : 1);
    out.writeInt(expected == null ? 0 : expected);
    out.writeInt(yield ? 1 : 0);
    out.writeInt(excused ? 1 : 0);
  }
  @Override public int describeContents() { return 0; }
  public static final Parcelable.Creator<ContentProviderOperation> CREATOR = new Parcelable.Creator<>() {
    @Override public ContentProviderOperation createFromParcel(Parcel in) {
      Builder b = new Builder(in.readInt(), Uri.CREATOR.createFromParcel(in), in.readString(), in.readString());
      b.selection = in.readString();
      b.values = read(in);
      b.extras = read(in);
      b.arguments = read(in);
      boolean counted = in.readInt() == 1;
      int n = in.readInt();
      b.expected = counted ? n : null;
      b.yield = in.readInt() == 1;
      b.excused = in.readInt() == 1;
      return new ContentProviderOperation(b);
    }
    @Override public ContentProviderOperation[] newArray(int size) { return new ContentProviderOperation[size]; }
  };

  public static class Builder {
    private final int type;
    private final Uri uri;
    private final String method, arg;
    private String selection;
    private TreeMap<String, Object> values, extras;
    private TreeMap<Integer, Object> arguments;
    private Integer expected;
    private boolean yield, excused;

    private Builder(int type, Uri uri, String method, String arg) {
      if (uri == null) throw new IllegalArgumentException("uri must not be null");
      this.type = type;
      this.uri = uri;
      this.method = method;
      this.arg = arg;
    }
    public ContentProviderOperation build() {
      if (type == TYPE_UPDATE && (values == null || values.isEmpty())) throw new IllegalArgumentException("Empty values");
      if (type == TYPE_ASSERT && (values == null || values.isEmpty()) && expected == null) throw new IllegalArgumentException("Empty values");
      return new ContentProviderOperation(this);
    }
    private TreeMap<String, Object> values() {
      if (type != TYPE_INSERT && type != TYPE_UPDATE && type != TYPE_ASSERT) throw new IllegalArgumentException("Values not supported for " + NAMES[type]);
      return values == null ? values = new TreeMap<>() : values;
    }
    private TreeMap<String, Object> extras() { return extras == null ? extras = new TreeMap<>() : extras; }
    private TreeMap<Integer, Object> arguments() {
      if (type != TYPE_UPDATE && type != TYPE_DELETE && type != TYPE_ASSERT) throw new IllegalArgumentException("Selection not supported for " + NAMES[type]);
      return arguments == null ? arguments = new TreeMap<>() : arguments;
    }
    public Builder withValue(String key, Object value) {
      put(new ContentValues(), key, value); // a type that cannot be stored is refused here
      values().put(key, value);
      return this;
    }
    public Builder withValues(ContentValues from) {
      for (String k : from.keySet()) values().put(k, from.get(k));
      values();
      return this;
    }
    public Builder withValueBackReference(String key, int step) { return withValueBackReference(key, step, null); }
    public Builder withValueBackReference(String key, int step, String extra) { values().put(key, new Back(step, extra)); return this; }
    public Builder withValueBackReferences(ContentValues steps) {
      for (String k : steps.keySet()) withValueBackReference(k, steps.getAsInteger(k));
      return this;
    }
    public Builder withExtra(String key, Object value) { extras().put(key, value); return this; }
    public Builder withExtras(Bundle from) {
      for (String k : from.keySet()) extras().put(k, from.get(k));
      extras();
      return this;
    }
    public Builder withExtraBackReference(String key, int step) { return withExtraBackReference(key, step, null); }
    public Builder withExtraBackReference(String key, int step, String extra) { extras().put(key, new Back(step, extra)); return this; }
    public Builder withSelection(String selection, String[] args) {
      if (args != null) for (int i = 0; i < args.length; i++) arguments().put(i, args[i]); else arguments();
      if (args == null) arguments = null;
      this.selection = selection;
      return this;
    }
    public Builder withSelectionBackReference(int index, int step) { return withSelectionBackReference(index, step, null); }
    public Builder withSelectionBackReference(int index, int step, String extra) { arguments().put(index, new Back(step, extra)); return this; }
    public Builder withExpectedCount(int n) {
      if (type != TYPE_UPDATE && type != TYPE_DELETE && type != TYPE_ASSERT) throw new IllegalArgumentException("Expected count not supported for " + NAMES[type]);
      expected = n;
      return this;
    }
    public Builder withYieldAllowed(boolean allowed) { yield = allowed; return this; }
    public Builder withExceptionAllowed(boolean allowed) { excused = allowed; return this; }
  }
}
