package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.IntConsumer;

/** ListView, GridView, ExpandableListView and Spinner, with the platform's adapters and filters. */
final class Lists {
  static final String GET = "(ILandroid/view/View;Landroid/view/ViewGroup;)Landroid/view/View;";
  static final String ADAPTER = "Landroid/widget/Adapter;";
  private static final String WATCH = "(Landroid/database/DataSetObserver;)V", ITEM = "(Landroid/widget/AdapterView;Landroid/view/View;IJ)";
  private Lists() {}

  static void hosts() {
    String w = "Landroid/widget/";
    Hosts.host(w + "BaseAdapter;", Base.class);
    Hosts.host(w + "BaseExpandableListAdapter;", Tree.class);
    Hosts.host(w + "ArrayAdapter;", ArrayRows.class);
    Hosts.host(w + "SimpleAdapter;", MapRows.class);
    Hosts.host(w + "CursorAdapter;", CursorRows.class);
    Hosts.host(w + "ResourceCursorAdapter;", CursorRows.class);
    Hosts.host(w + "SimpleCursorAdapter;", CursorRows.class);
    Hosts.host(w + "Filter;", Filter.class);
    Hosts.host(w + "HeaderViewListAdapter;", Headed.class);
  }

  static int count(Vm vm, Object a) { return a == null ? 0 : (int) vm.call(a, "getCount", "()I"); }
  static Object item(Vm vm, Object a, int i) { return a == null || i < 0 || i >= count(vm, a) ? null : vm.call(a, "getItem", "(I)Ljava/lang/Object;", i); }
  static long id(Vm vm, Object a, int i) { return a == null || i < 0 || i >= count(vm, a) ? Long.MIN_VALUE : (long) vm.call(a, "getItemId", "(I)J", i); }

  /** What a selected suggestion puts in the text field. */
  static Object label(Vm vm, Obj adapter, Object item) {
    if (adapter != null && vm.isInstance(adapter, "Landroid/widget/Filterable;")) {
      Obj filter = (Obj) vm.call(adapter, "getFilter", "()Landroid/widget/Filter;");
      if (filter != null) return vm.call(filter, "convertResultToString", "(Ljava/lang/Object;)Ljava/lang/CharSequence;", item);
    }
    return item == null ? "" : text(vm, item);
  }
  static Object text(Vm vm, Object item) {
    if (item == null) return "";
    if (item instanceof String || GuestText.spanned(item)) return item;
    return String.valueOf(vm.call(item, "toString", "()Ljava/lang/String;"));
  }
  static void filter(Vm vm, Obj adapter, String wanted, IntConsumer done) {
    if (adapter == null || !vm.isInstance(adapter, "Landroid/widget/Filterable;")) { if (done != null) done.accept(count(vm, adapter)); return; }
    Obj filter = (Obj) vm.call(adapter, "getFilter", "()Landroid/widget/Filter;");
    if (filter == null) return;
    ((Filter) filter.data).run(wanted, done);
  }

  // ---------------------------------------------------------------- adapters

  static class Base implements Hosts.Peer {
    final Vm vm;
    final Obj peer;
    private final List<Object> observers = new ArrayList<>();
    Base(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    void init() {}
    void registerDataSetObserver(Object o) { observers.add(o); }
    void unregisterDataSetObserver(Object o) { observers.remove(o); }
    void notifyDataSetChanged() { for (Object o : List.copyOf(observers)) vm.call(o, "onChanged", "()V"); }
    void notifyDataSetInvalidated() { for (Object o : List.copyOf(observers)) vm.call(o, "onInvalidated", "()V"); }
    boolean hasStableIds() { return false; }
    boolean areAllItemsEnabled() { return true; }
    boolean isEnabled(int i) { return true; }
    int getItemViewType(int i) { return 0; }
    int getViewTypeCount() { return 1; }
    boolean isEmpty() { return count(vm, peer) == 0; }
    Object getDropDownView(int i, View convert, View parent) { return vm.call(peer, "getView", GET, i, convert == null ? null : convert.peer, parent.peer); }
    Object[] getAutofillOptions() { return null; }
    void setAutofillOptions(Object[] v) {}
    final void changed() { vm.call(peer, "notifyDataSetChanged", "()V"); }
  }

  static final class Tree extends Base {
    Tree(Vm vm, Obj peer) { super(vm, peer); }
    @Override boolean isEmpty() { return (int) vm.call(peer, "getGroupCount", "()I") == 0; }
    void onGroupCollapsed(int g) {}
    void onGroupExpanded(int g) {}
    long getCombinedChildId(long g, long c) { return 0x8000000000000000L | (g & 0x7fffffff) << 32 | c & 0xffffffffL; }
    long getCombinedGroupId(long g) { return (g & 0x7fffffff) << 32; }
    int getChildType(int g, int c) { return 0; }
    int getChildTypeCount() { return 1; }
    int getGroupType(int g) { return 0; }
    int getGroupTypeCount() { return 1; }
  }

  static final class ArrayRows extends Base {
    private Obj context, theme;
    private int layout, dropLayout, field;
    private Object items; // java.util.List or a guest list
    private List<Object> original;
    private boolean notify = true;
    private Obj filter;
    ArrayRows(Vm vm, Obj peer) { super(vm, peer); }
    private void start(Obj context, int layout, int field, Object items) { this.context = context; this.layout = dropLayout = layout; this.field = field; this.items = items; }
    void init(Obj context, int layout) { start(context, layout, 0, new ArrayList<>()); }
    void init(Obj context, int layout, int field) { start(context, layout, field, new ArrayList<>()); }
    void init(Obj context, int layout, Object[] items) { start(context, layout, 0, fixed(items)); }
    void init(Obj context, int layout, int field, Object[] items) { start(context, layout, field, fixed(items)); }
    @Hosts.Sig("(Landroid/content/Context;ILjava/util/List;)") void init(Obj context, int layout, Object items) { start(context, layout, 0, items); }
    @Hosts.Sig("(Landroid/content/Context;IILjava/util/List;)") void init(Obj context, int layout, int field, Object items) { start(context, layout, field, items); }
    private static Object fixed(Object[] items) { return java.util.Arrays.asList(items); }
    static Obj createFromResource(Vm vm, Obj context, int array, int layout) {
      Obj out = vm.allocate("Landroid/widget/ArrayAdapter;");
      Object[] strings = (Object[]) vm.resources.lookup(null, "getTextArray(I)[Ljava/lang/CharSequence;", new Object[]{array});
      vm.call(out, "<init>", "(Landroid/content/Context;II[Ljava/lang/Object;)V", context, layout, 0, strings);
      return out;
    }
    @SuppressWarnings("unchecked") private List<Object> list() {
      if (items instanceof List<?> l) return (List<Object>) l;
      List<Object> out = new ArrayList<>();
      int n = (int) vm.call(items, "size", "()I");
      for (int i = 0; i < n; i++) out.add(vm.call(items, "get", "(I)Ljava/lang/Object;", i));
      return out;
    }
    private void edit(java.util.function.Consumer<List<Object>> change) {
      if (original != null) change.accept(original);
      else if (items instanceof List<?>) try { change.accept(list()); } catch (UnsupportedOperationException e) { throw new Vm.Thrown(e); }
      else { // a list of the app's own class: change a copy, then the list where it differs
        List<Object> now = list(), was = new ArrayList<>(now);
        change.accept(now);
        int same = 0;
        while (same < now.size() && same < was.size() && now.get(same) == was.get(same)) same++;
        for (int i = was.size() - 1; i >= Math.max(same, now.size()); i--) vm.call(items, "remove", "(I)Ljava/lang/Object;", i);
        for (int i = same; i < now.size(); i++)
          if (i >= was.size()) vm.call(items, "add", "(Ljava/lang/Object;)Z", now.get(i));
          else if (now.get(i) != was.get(i)) vm.call(items, "set", "(ILjava/lang/Object;)Ljava/lang/Object;", i, now.get(i));
      }
      if (notify) changed();
    }
    void add(Object o) { edit(l -> l.add(o)); }
    @Hosts.Sig("(Ljava/util/Collection;)") void addAll(Object c) { List<Object> more = new ArrayList<>(); for (Object it = vm.call(c, "iterator", "()Ljava/util/Iterator;"); (int) vm.call(it, "hasNext", "()Z") != 0;) more.add(vm.call(it, "next", "()Ljava/lang/Object;")); edit(l -> l.addAll(more)); }
    @Hosts.Sig("([Ljava/lang/Object;)") void addAll(Object[] v) { edit(l -> l.addAll(java.util.Arrays.asList(v))); }
    void insert(Object o, int i) { edit(l -> l.add(i, o)); }
    void remove(Object o) { edit(l -> l.remove(o)); }
    void clear() { edit(List::clear); }
    void sort(Object c) { edit(l -> l.sort((a, b) -> c == null ? (int) vm.call(a, "compareTo", "(Ljava/lang/Object;)I", b) : (int) vm.call(c, "compare", "(Ljava/lang/Object;Ljava/lang/Object;)I", a, b))); }
    void setNotifyOnChange(boolean v) { notify = v; }
    @Override void notifyDataSetChanged() { super.notifyDataSetChanged(); notify = true; }
    Obj getContext() { return context; }
    int getCount() { return items instanceof List<?> l ? l.size() : (int) vm.call(items, "size", "()I"); }
    Object getItem(int i) { return items instanceof List<?> l ? l.get(i) : vm.call(items, "get", "(I)Ljava/lang/Object;", i); }
    int getPosition(Object o) { List<Object> l = list(); for (int i = 0; i < l.size(); i++) if (Guest.equal(vm, l.get(i), o)) return i; return -1; }
    long getItemId(int i) { return i; }
    void setDropDownViewResource(int id) { dropLayout = id; }
    void setDropDownViewTheme(Obj t) { theme = t; }
    Obj getDropDownViewTheme() { return theme; }
    private Object row(int i, View convert, View parent, int layout) {
      Obj view = convert != null ? convert.peer : ((Layouts) Layouts.from(vm, context).data).inflate(layout, parent.peer, false);
      View at = field == 0 ? (View) view.data : ((View) view.data).find(field);
      if (!(at instanceof Text t)) throw new Vm.Thrown(new IllegalStateException("ArrayAdapter requires the resource ID to be a TextView"));
      Object item = vm.call(peer, "getItem", "(I)Ljava/lang/Object;", i);
      t.setText(text(vm, item));
      return view;
    }
    Object getView(int i, View convert, View parent) { return row(i, convert, parent, layout); }
    @Override Object getDropDownView(int i, View convert, View parent) { return row(i, convert, parent, dropLayout); }
    Obj getFilter() {
      if (filter == null) filter = Filter.host(vm, wanted -> {
        List<Object> all = original != null ? original : new ArrayList<>(list());
        if (wanted == null || wanted.isEmpty()) return all;
        List<Object> out = new ArrayList<>();
        String w = wanted.toLowerCase(java.util.Locale.getDefault());
        for (Object o : all) {
          String s = text(vm, o).toString().toLowerCase(java.util.Locale.getDefault());
          boolean hit = s.startsWith(w);
          if (!hit) for (String word : s.split(" ")) if (word.startsWith(w)) { hit = true; break; }
          if (hit) out.add(o);
        }
        return out;
      }, found -> {
        if (original == null) original = new ArrayList<>(list());
        items = new ArrayList<>(found);
        if (!found.isEmpty()) super.notifyDataSetChanged(); else notifyDataSetInvalidated();
      });
      return filter;
    }
  }

  static final class MapRows extends Base {
    private Obj context;
    private Object rows, binder;
    private int layout, dropLayout;
    private Object[] from;
    private int[] to;
    MapRows(Vm vm, Obj peer) { super(vm, peer); }
    void init(Obj context, Object rows, int layout, Object[] from, int[] to) { this.context = context; this.rows = rows; this.layout = dropLayout = layout; this.from = from; this.to = to; }
    int getCount() { return (int) vm.call(rows, "size", "()I"); }
    Object getItem(int i) { return vm.call(rows, "get", "(I)Ljava/lang/Object;", i); }
    long getItemId(int i) { return i; }
    void setDropDownViewResource(int id) { dropLayout = id; }
    void setViewBinder(Object b) { binder = b; }
    Object getViewBinder() { return binder; }
    Object getView(int i, View convert, View parent) { return row(i, convert, parent, layout); }
    @Override Object getDropDownView(int i, View convert, View parent) { return row(i, convert, parent, dropLayout); }
    private Object row(int i, View convert, View parent, int layout) {
      Obj view = convert != null ? convert.peer : ((Layouts) Layouts.from(vm, context).data).inflate(layout, parent.peer, false);
      Object row = getItem(i);
      for (int n = 0; n < to.length; n++) {
        View v = ((View) view.data).find(to[n]);
        if (v == null) continue;
        Object data = vm.call(row, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", from[n]);
        Object words = data == null ? "" : text(vm, data);
        if (binder != null && (int) vm.call(binder, "setViewValue", "(Landroid/view/View;Ljava/lang/Object;Ljava/lang/String;)Z", v.peer, data, words.toString()) != 0) continue;
        if (v instanceof Buttons.Compound c && Guest.flag(data) != null) c.vChecked(Guest.flag(data));
        else if (v instanceof Text t) t.setText(words);
        else if (v instanceof Image m) { if (Guest.number(data) != null) m.setImageResource(Guest.number(data).intValue()); else m.setImageURI(vm.callStatic("Landroid/net/Uri;", "parse", "(Ljava/lang/String;)Landroid/net/Uri;", words.toString())); }
        else throw new Vm.Thrown(new IllegalStateException(v.peer.type + " is not a  view that can be bounds by this SimpleAdapter"));
      }
      return view;
    }
  }

  /** CursorAdapter and the resource and column-binding kinds. */
  static final class CursorRows extends Base {
    private Obj context, cursor;
    private int layout, dropLayout;
    private String[] from;
    private int[] to;
    private Object binder, query;
    private Obj filter;
    CursorRows(Vm vm, Obj peer) { super(vm, peer); }
    void init(Obj context, Obj cursor) { this.context = context; this.cursor = cursor; }
    void init(Obj context, Obj cursor, boolean requery) { init(context, cursor); }
    void init(Obj context, Obj cursor, int flags) { init(context, cursor); }
    void init(Obj context, int layout, Obj cursor) { init(context, cursor); this.layout = dropLayout = layout; }
    void init(Obj context, int layout, Obj cursor, boolean requery) { init(context, layout, cursor); }
    void init(Obj context, int layout, Obj cursor, int flags) { init(context, layout, cursor); }
    void init(Obj context, int layout, Obj cursor, Object[] from, int[] to) {
      init(context, layout, cursor);
      this.to = to;
      if (from != null) this.from = java.util.Arrays.stream(from).map(String::valueOf).toArray(String[]::new);
    }
    void init(Obj context, int layout, Obj cursor, Object[] from, int[] to, int flags) { init(context, layout, cursor, from, to); }
    Obj getCursor() { return cursor; }
    int getCount() { return cursor == null ? 0 : (int) vm.call(cursor, "getCount", "()I"); }
    Object getItem(int i) { if (cursor == null) return null; vm.call(cursor, "moveToPosition", "(I)Z", i); return cursor; }
    long getItemId(int i) {
      if (cursor == null || (int) vm.call(cursor, "moveToPosition", "(I)Z", i) == 0) return 0;
      return (long) vm.call(cursor, "getLong", "(I)J", (int) vm.call(cursor, "getColumnIndexOrThrow", "(Ljava/lang/String;)I", "_id"));
    }
    @Override boolean hasStableIds() { return true; }
    void changeCursor(Obj c) { Obj old = swapCursor(c); if (old != null) vm.call(old, "close", "()V"); }
    Obj swapCursor(Obj c) {
      if (c == cursor) return null;
      Obj old = cursor;
      cursor = c;
      if (c != null) changed(); else vm.call(peer, "notifyDataSetInvalidated", "()V");
      return old;
    }
    void setViewResource(int id) { layout = id; }
    void setDropDownViewResource(int id) { dropLayout = id; }
    void setViewBinder(Object b) { binder = b; }
    Object getViewBinder() { return binder; }
    void setFilterQueryProvider(Object q) { query = q; }
    Object getFilterQueryProvider() { return query; }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") Object runQueryOnBackgroundThread(Object v) { return query != null ? vm.call(query, "runQuery", "(Ljava/lang/CharSequence;)Landroid/database/Cursor;", v) : cursor; }
    private Object row(int i, View convert, View parent, boolean drop) {
      if (cursor == null || (int) vm.call(cursor, "moveToPosition", "(I)Z", i) == 0) throw new Vm.Thrown(new IllegalStateException("couldn't move cursor to position " + i));
      String make = "(Landroid/content/Context;Landroid/database/Cursor;Landroid/view/ViewGroup;)Landroid/view/View;";
      Object view = convert != null ? convert.peer : vm.call(peer, drop ? "newDropDownView" : "newView", make, context, cursor, parent.peer);
      vm.call(peer, "bindView", "(Landroid/view/View;Landroid/content/Context;Landroid/database/Cursor;)V", view, context, cursor);
      return view;
    }
    Object getView(int i, View convert, View parent) { return row(i, convert, parent, false); }
    @Override Object getDropDownView(int i, View convert, View parent) { return row(i, convert, parent, true); }
    Object newView(Obj context, Obj cursor, View parent) { return ((Layouts) Layouts.from(vm, context).data).inflate(layout, parent.peer, false); }
    Object newDropDownView(Obj context, Obj cursor, View parent) {
      if (dropLayout != 0) return ((Layouts) Layouts.from(vm, context).data).inflate(dropLayout, parent.peer, false);
      return vm.call(peer, "newView", "(Landroid/content/Context;Landroid/database/Cursor;Landroid/view/ViewGroup;)Landroid/view/View;", context, cursor, parent.peer);
    }
    void bindView(View view, Obj context, Obj cursor) {
      for (int n = 0; to != null && n < to.length; n++) {
        View v = view.find(to[n]);
        if (v == null) continue;
        int column = (int) vm.call(cursor, "getColumnIndexOrThrow", "(Ljava/lang/String;)I", from[n]);
        if (binder != null && (int) vm.call(binder, "setViewValue", "(Landroid/view/View;Landroid/database/Cursor;I)Z", v.peer, cursor, column) != 0) continue;
        String s = (String) vm.call(cursor, "getString", "(I)Ljava/lang/String;", column);
        if (v instanceof Text t) t.setText(s == null ? "" : s);
        else if (v instanceof Image m) { try { m.setImageResource(Integer.parseInt(s)); } catch (NumberFormatException e) { m.setImageURI(vm.callStatic("Landroid/net/Uri;", "parse", "(Ljava/lang/String;)Landroid/net/Uri;", s)); } }
      }
    }
    Object convertToString(Obj cursor) { return cursor == null ? "" : cursor.toString(); }
    Obj getFilter() {
      if (filter == null) filter = Filter.host(vm, wanted -> {
        List<Object> out = new ArrayList<>();
        out.add(vm.call(peer, "runQueryOnBackgroundThread", "(Ljava/lang/CharSequence;)Landroid/database/Cursor;", wanted));
        return out;
      }, found -> vm.call(peer, "changeCursor", "(Landroid/database/Cursor;)V", found.get(0)));
      return filter;
    }
  }

  static final class Filter implements Hosts.Peer {
    static final String TYPE = "Landroid/widget/Filter;", RESULTS = "Landroid/widget/Filter$FilterResults;";
    private final Vm vm;
    private final Obj peer;
    private java.util.function.Function<String, List<Object>> find;
    private java.util.function.Consumer<List<Object>> publish;
    private int generation;
    Filter(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    void init() {}
    static Obj host(Vm vm, java.util.function.Function<String, List<Object>> find, java.util.function.Consumer<List<Object>> publish) {
      Obj out = vm.allocate(TYPE);
      Filter f = new Filter(vm, out);
      out.data = f;
      f.find = find;
      f.publish = publish;
      return out;
    }
    Object convertResultToString(Object item) { return item == null ? "" : text(vm, item); }
    void setDelayer(Object v) {}
    @Hosts.Sig("(Ljava/lang/CharSequence;)V") void filter(Object v) { filter(v, null); }
    @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/widget/Filter$FilterListener;)V") void filter(Object v, Object listener) {
      run(v == null ? null : v.toString(), listener == null ? null : n -> vm.call(listener, "onFilterComplete", "(I)V", n));
    }
    /** Android filters on a worker thread and publishes on the main one. The app's own filter does the same here. */
    void run(String wanted, IntConsumer done) {
      int mine = ++generation;
      if (find != null) {
        vm.framework.loopers.postMain(() -> {
          if (mine != generation) return;
          List<Object> found = find.apply(wanted);
          publish.accept(found);
          if (done != null) done.accept(found.size());
        });
        return;
      }
      Guest.thread(vm, () -> {
        Obj results = (Obj) vm.call(peer, "performFiltering", "(Ljava/lang/CharSequence;)" + RESULTS, wanted);
        vm.framework.loopers.postMain(() -> {
          if (mine != generation) return;
          vm.call(peer, "publishResults", "(Ljava/lang/CharSequence;" + RESULTS + ")V", wanted, results);
          if (done != null) done.accept(results == null ? -1 : (int) Beans.value(results, "count", "I"));
        });
      });
    }
  }

  static final class Headed implements Hosts.Peer {
    private final Vm vm;
    Obj inner;
    Headed(Vm vm, Obj peer) { this.vm = vm; }
    Obj getWrappedAdapter() { return inner; }
    private Rows rows;
    static Obj make(Vm vm, Rows rows, Obj inner) {
      Obj out = vm.allocate("Landroid/widget/HeaderViewListAdapter;");
      Headed h = new Headed(vm, out);
      out.data = h;
      h.rows = rows;
      h.inner = inner;
      return out;
    }
    int getHeadersCount() { return rows.headers.size(); }
    int getFootersCount() { return rows.footers.size(); }
    int getCount() { return rows.count(); }
    boolean isEmpty() { return inner == null || (int) vm.call(inner, "isEmpty", "()Z") != 0; }
    Object getItem(int i) { return rows.getItemAtPosition(i); }
    long getItemId(int i) { return rows.getItemIdAtPosition(i); }
    int getItemViewType(int i) { return rows.type(i); }
    int getViewTypeCount() { return inner == null ? 1 : (int) vm.call(inner, "getViewTypeCount", "()I"); }
    boolean hasStableIds() { return inner != null && (int) vm.call(inner, "hasStableIds", "()Z") != 0; }
    boolean areAllItemsEnabled() { return false; }
    boolean isEnabled(int i) { return rows.usable(i); }
    void registerDataSetObserver(Object o) { if (inner != null) vm.call(inner, "registerDataSetObserver", WATCH, o); }
    void unregisterDataSetObserver(Object o) { if (inner != null) vm.call(inner, "unregisterDataSetObserver", WATCH, o); }
    Object getView(int i, View convert, View parent) { Widget w = rows.obtain(i, null); return w == null ? null : w.peer; }
  }

  // ---------------------------------------------------------------- views

  /** AdapterView: the adapter, its observer, clicks, selection and the empty view. */
  static class Adapted extends Group {
    Obj adapter, observer;
    Object itemClick, itemLong, itemSelected;
    View empty;
    int selectedPosition = -1;
    boolean dataChanged;
    Adapted(Vm vm, Obj peer) { super(vm, peer); }
    @Override Object getAccessibilityClassName() { return "android.widget.AdapterView"; }
    Obj getAdapter() { return adapter; }
    final void watch(Obj next) {
      if (adapter != null && observer != null) vm.call(adapter, "unregisterDataSetObserver", WATCH, observer);
      adapter = next;
      if (next == null) return;
      observer = Guest.callback("Landroid/database/DataSetObserver;", (name, args) -> { if (name.equals("onChanged") || name.equals("onInvalidated")) dataChanged(); return null; });
      vm.call(next, "registerDataSetObserver", WATCH, observer);
    }
    void dataChanged() { dataChanged = true; emptyState(); vRequestLayout(); invalidate(); }
    int count() { return Lists.count(vm, adapter); }
    int getCount() { return count(); }
    Object getItemAtPosition(int i) { return item(vm, adapter, i); }
    long getItemIdAtPosition(int i) { return Lists.id(vm, adapter, i); }
    void setOnItemClickListener(Object o) { itemClick = o; }
    Object getOnItemClickListener() { return itemClick; }
    void setOnItemLongClickListener(Object o) { if (!longClickable) setLongClickable(true); itemLong = o; }
    Object getOnItemLongClickListener() { return itemLong; }
    void setOnItemSelectedListener(Object o) { itemSelected = o; }
    Object getOnItemSelectedListener() { return itemSelected; }
    @Override void setOnClickListener(Object o) { throw new Vm.Thrown(new RuntimeException("Don't call setOnClickListener for an AdapterView. You probably want setOnItemClickListener instead")); }
    boolean performItemClick(View v, int i, long id) {
      if (itemClick == null) return false;
      vm.call(itemClick, "onItemClick", ITEM + "V", peer, v == null ? null : v.peer, i, id);
      return true;
    }
    final void vItemClick(View v, int i, long id) { vm.call(peer, "performItemClick", "(Landroid/view/View;IJ)Z", v == null ? null : v.peer, i, id); }
    int getSelectedItemPosition() { return selectedPosition; }
    long getSelectedItemId() { return getItemIdAtPosition(selectedPosition); }
    Object getSelectedItem() { return getItemAtPosition(selectedPosition); }
    View getSelectedView() { return null; }
    int getFirstVisiblePosition() { return 0; }
    int getLastVisiblePosition() { return children.size() - 1; }
    int getPositionForView(View v) { while (v != null && v.parent != this) v = v.parent; int i = children.indexOf(v); return i < 0 ? -1 : getFirstVisiblePosition() + i; }
    View getEmptyView() { return empty; }
    void setEmptyView(View v) { empty = v; if (v != null && v.accessibility == 0) v.accessibility = 1; emptyState(); }
    @Override boolean speaks() { return true; }
    final void emptyState() {
      if (empty == null) return;
      boolean none = adapter == null || (int) vm.call(adapter, "isEmpty", "()Z") != 0;
      if (empty instanceof Widget w) w.setVisibility(none ? VISIBLE : GONE);
      setVisibility(none ? GONE : VISIBLE);
    }
    final void tellSelected(View v) {
      if (itemSelected == null) return;
      if (selectedPosition >= 0) vm.call(itemSelected, "onItemSelected", ITEM + "V", peer, v == null ? null : v.peer, selectedPosition, getSelectedItemId());
      else vm.call(itemSelected, "onNothingSelected", "(Landroid/widget/AdapterView;)V", peer);
    }
  }

  static final class Spin extends Adapted {
    private Popups.Rows popup;
    private Object prompt;
    private int dropWidth, offsetX, offsetY, told = Integer.MIN_VALUE;
    private Obj dropBackground;
    private boolean dialogMode, disableChildren;
    private Obj popupContext;
    Spin(Vm vm, Obj peer) { super(vm, peer); focusable = true; clickable = true; }
    @Override int defaultStyle() { return A.spinnerStyle; }
    @Override Object getAccessibilityClassName() { return "android.widget.Spinner"; }
    @Override int accessible(Obj info) { if (count() > 1) Beans.set(info, "scrollable", 1); return 0; }
    void init(Obj context, int mode) { init(context, null, A.spinnerStyle, 0, mode); }
    void init(Obj context, Obj set, int attr, int style, int mode) { init(context, set, attr, style); if (mode >= 0) dialogMode = mode == 0; }
    @Override void styled(Attrs a) {
      super.styled(a);
      gravity = a.i(A.gravity, 0x11);
      dialogMode = a.i(A.spinnerMode, 1) == 0;
      if (!dialogMode) longClickable = true; // the list follows a finger that dragged from the closed spinner
      prompt = a.text(A.prompt);
      dropWidth = a.size(A.dropDownWidth, Lp.WRAP);
      dropBackground = a.drawable(A.popupBackground);
      offsetX = a.px(A.dropDownHorizontalOffset, 0);
      offsetY = a.px(A.dropDownVerticalOffset, 0);
      disableChildren = a.b(0x0112003b, false);
      int entries = a.res(A.entries, 0);
      if (entries != 0) {
        Obj rows = ArrayRows.createFromResource(vm, (Obj) context, entries, A.simple_spinner_item);
        vm.call(rows, "setDropDownViewResource", "(I)V", A.simple_spinner_dropdown_item);
        setAdapter(rows);
      }
    }
    void setAdapter(Obj a) {
      watch(a);
      removeAllViewsInLayout();
      selectedPosition = count() > 0 ? 0 : -1;
      told = Integer.MIN_VALUE;
      dataChanged = true;
      emptyState();
      vRequestLayout();
    }
    void setSelection(int i) { setSelection(i, false); }
    @Override int getAutofillType() { return isEnabled() ? 3 : 0; }
    @Override Obj getAutofillValue() { return isEnabled() ? fills(3, selectedPosition) : null; }
    @Override void autofill(Obj value) { if (isEnabled() && kind(value) == 3) setSelection((int) Beans.value(value, "listValue", "I")); }
    void setSelection(int i, boolean animate) { if (i == selectedPosition) return; selectedPosition = i; dataChanged = true; vRequestLayout(); invalidate(); }
    @Override View getSelectedView() { return children.isEmpty() ? null : children.get(0); }
    @Override int getFirstVisiblePosition() { return selectedPosition; }
    @Override int getBaseline() { return children.isEmpty() || !(children.get(0) instanceof Widget w) ? -1 : w.vBaseline() < 0 ? -1 : w.t + w.vBaseline(); }
    int getGravity() { return gravity; }
    void setGravity(int v) { gravity = v; vRequestLayout(); }
    Object getPrompt() { return prompt; }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setPrompt(Object v) { prompt = v; }
    void setPromptId(int id) { prompt = vm.resources.text(id); }
    void setPopupBackgroundDrawable(Obj d) { dropBackground = d; if (popup != null) popup.setBackgroundDrawable(d); }
    void setPopupBackgroundResource(int id) { setPopupBackgroundDrawable(drawable(id)); }
    Obj getPopupBackground() { return dropBackground; }
    Obj getPopupContext() { return (Obj) context; }
    void setDropDownWidth(int v) { dropWidth = v; }
    int getDropDownWidth() { return dropWidth; }
    void setDropDownHorizontalOffset(int v) { offsetX = v; }
    void setDropDownVerticalOffset(int v) { offsetY = v; }
    int getDropDownHorizontalOffset() { return offsetX; }
    int getDropDownVerticalOffset() { return offsetY; }
    @Override void setEnabled(boolean v) { super.setEnabled(v); for (Widget w : widgets()) w.setEnabled(v); }

    private void selected() {
      if (!dataChanged && !children.isEmpty()) return;
      dataChanged = false;
      if (selectedPosition >= count()) selectedPosition = count() - 1;
      if (selectedPosition < 0 && count() > 0) selectedPosition = 0;
      View old = children.isEmpty() ? null : children.get(0);
      if (old != null) detachViewFromParent(old);
      if (selectedPosition < 0 || adapter == null) return;
      Object made = vm.call(adapter, "getView", GET, selectedPosition, old == null ? null : old.peer, peer);
      Widget w = (Widget) ((Obj) made).data;
      Lp lp = w.lp == null ? generateDefaultLayoutParams() : w.lp;
      if (w == old) attachViewToParent(w, 0, lp); else { if (old != null) removeDetachedView(old, false); addViewInLayout(w, 0, lp); }
      if (disableChildren || !enabled) w.setEnabled(enabled);
    }
    @Override Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = Lp.MATCH; lp.height = Lp.WRAP; return lp; }
    @Override void onMeasure(int ws, int hs) {
      selected();
      int[] pad = popupPad();
      int w = 0, h = 0;
      if (!children.isEmpty() && children.get(0) instanceof Widget c) {
        measureChild(c, ws, hs);
        w = c.measuredWidth;
        h = c.measuredHeight;
      }
      if (mode(ws) == AT_MOST && adapter != null) {
        // Wide enough for any of the first items, so picking one does not move the layout.
        int most = w;
        Obj convert = null;
        for (int i = Math.max(0, selectedPosition), end = Math.min(count(), i + 15); i < end; i++) {
          Obj row = (Obj) vm.call(adapter, "getView", GET, i, null, peer);
          Widget r = (Widget) row.data;
          if (r.lp == null) r.setLayoutParams(generateDefaultLayoutParams());
          Lp own = r.lp;
          r.vMeasureTo(size(ws), own.height > 0 ? spec(own.height, EXACTLY) : 0);
          most = Math.max(most, r.measuredWidth);
        }
        w = Math.max(w, most);
      }
      setMeasuredDimension(resolveSizeAndState(Math.max(w + padLeft + padRight, suggestedWidth()), ws, 0),
          resolveSizeAndState(Math.max(h + padTop + padBottom, suggestedHeight()), hs, 0));
    }
    private int[] popupPad() { return new int[4]; }
    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      if (!children.isEmpty() && children.get(0) instanceof Widget c) {
        int room = r - l - padLeft - padRight, tall = b - t - padTop - padBottom;
        c.vMeasureTo(getChildMeasureSpec(spec(r - l, EXACTLY), padLeft + padRight, c.lp.width), getChildMeasureSpec(spec(b - t, EXACTLY), padTop + padBottom, c.lp.height));
        int[] at = Gravity.apply(gravity, c.measuredWidth, c.measuredHeight, padLeft, padTop, padLeft + room, padTop + tall, rtl());
        c.vLayoutTo(at[0], at[1], at[2], at[3]);
      }
      if (told != selectedPosition) {
        told = selectedPosition;
        vm.framework.loopers.postMain(() -> { if (told == selectedPosition && attached) tellSelected(getSelectedView()); });
      }
    }
    @Override boolean performClick() {
      boolean handled = super.performClick();
      if (handled || adapter == null) return handled;
      if (dialogMode) { choose(); return true; }
      if (popup == null) {
        Obj made = vm.allocate("Landroid/widget/ListPopupWindow;");
        vm.call(made, "<init>", "(Landroid/content/Context;)V", context);
        popup = (Popups.Rows) made.data;
        popup.setModal(true);
        popup.dropRows = true;
        popup.picked = (row, i, id) -> { popup.dismiss(); pick(row, i, id); };
        if (dropBackground != null) popup.setBackgroundDrawable(dropBackground);
      }
      if (popup.isShowing()) return true;
      popup.setAdapter(adapter);
      popup.setAnchorView(this);
      popup.setHorizontalOffset(offsetX);
      popup.setVerticalOffset(offsetY);
      popup.setWidth(dropWidth == Lp.WRAP ? Math.max(width, popup.widest()) : dropWidth == Lp.MATCH ? width : dropWidth);
      popup.show();
      popup.setSelection(selectedPosition);
      return true;
    }
    private void pick(Widget row, int i, long id) { vm.call(peer, "setSelection", "(I)V", i); if (itemClick != null) vItemClick(row, i, id); }
    private void choose() {
      Dialogs.Builder b = Dialogs.Builder.make(vm, (Obj) context);
      if (prompt != null) b.setTitle(prompt);
      b.choices(i -> Lists.text(vm, item(vm, adapter, i)), count(), selectedPosition, (dialog, i) -> { pick(null, i, getItemIdAtPosition(i)); dialog.dismiss(); });
      b.show();
    }
    @Override void onDetachedFromWindow() { super.onDetachedFromWindow(); if (popup != null && popup.isShowing()) popup.dismiss(); }
    @Override Obj onSaveInstanceState() { return saved(selectedPosition); }
    @Override void onRestoreInstanceState(Obj state) {
      if (state == null || !(state.data instanceof Saved s) || !(s.values()[0] instanceof Integer i)) { super.onRestoreInstanceState(state); return; }
      if (i >= 0) { selectedPosition = i; dataChanged = true; vRequestLayout(); }
    }
    @Override boolean onTouchEvent(Motion e) { return super.onTouchEvent(e); }
    @Override boolean dispatchTouchEvent(Motion e) { return onTouch != null && enabled && (int) vm.call(onTouch, "onTouch", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0 || vOnTouch(e); }
  }

  /** AbsListView with ListView, GridView and ExpandableListView. */
  static class Rows extends Adapted {
    private final boolean grid, tree;
    private int first, offset; // offset: top of the first row less the top padding
    private int columns = 1, wantedColumns = -1, columnWidth = -1, stretch = 2, gapX, gapY, cellWidth;
    Obj divider, selector;
    int dividerHeight, choice;
    boolean headerDividers = true, footerDividers = true, drawOnTop, fast, stackBottom, topPaddingFades;
    private int transcript, cacheHint, pressedRow = -1;
    final List<Fixed> headers = new ArrayList<>(), footers = new ArrayList<>();
    Obj inner; // the app's adapter, without headers
    private final Map<Integer, List<Widget>> recycled = new HashMap<>();
    private final Map<Widget, Integer> kinds = new HashMap<>();
    private final java.util.TreeSet<Integer> checked = new java.util.TreeSet<>();
    private Object scroll, multi, recycler;
    private int scrollState, pointer = -1, last, downAt = -1, downY, jump = Integer.MIN_VALUE, jumpOffset, jumpBy;
    private boolean dragging;
    private Motion.Velocity velocity;
    private final Scrollers.Path fling = new Scrollers.Path();
    private final Scrollers.Edge near = new Scrollers.Edge(), far = new Scrollers.Edge();
    record Fixed(View view, Object data, boolean selectable) {}

    // Expandable lists: open groups, and which flat row is which.
    private Obj groups;
    private final java.util.TreeSet<Integer> open = new java.util.TreeSet<>();
    private Object groupClick, childClick, groupOpen, groupClose;
    private Obj groupIndicator, childIndicator, childDivider;
    private int indicatorLeft, indicatorRight;

    Rows(Vm vm, Obj peer) {
      super(vm, peer);
      grid = role.equals("GridView");
      tree = role.equals("ExpandableListView");
      focusable = focusInTouch = true;
      focusAuto = false;
      clickable = true;
      skipDraw = false;
      descendantFocusability = 0x40000;
    }
    @Override int defaultStyle() { return grid ? A.gridViewStyle : tree ? A.expandableListViewStyle : role.equals("ListView") ? A.listViewStyle : A.absListViewStyle; }
    @Override Object getAccessibilityClassName() { return "android.widget." + (role.equals("AbsListView") ? "AbsListView" : role); }
    @Override void styled(Attrs a) {
      super.styled(a);
      selector = a.drawable(A.listSelector);
      drawOnTop = a.b(A.drawSelectorOnTop, false);
      stackBottom = a.b(A.stackFromBottom, false);
      transcript = a.i(A.transcriptMode, 0);
      if (a.b(A.fastScrollEnabled, false)) setFastScrollEnabled(true);
      choice = a.i(A.choiceMode, 0);
      cacheHint = a.color(A.cacheColorHint, 0);
      if (grid) {
        gapX = a.px(A.horizontalSpacing, 0);
        gapY = a.px(A.verticalSpacing, 0);
        stretch = a.i(A.stretchMode, 2);
        columnWidth = a.size(A.columnWidth, -1);
        wantedColumns = a.i(A.numColumns, 1);
        gravity = a.i(A.gravity, 0x800003);
      } else {
        divider = a.drawable(A.divider);
        dividerHeight = divider == null ? 0 : Math.max(0, Drawing.intrinsic(vm, divider, false));
        if (a.has(A.dividerHeight)) dividerHeight = a.px(A.dividerHeight, 0);
        headerDividers = a.b(A.headerDividersEnabled, true);
        footerDividers = a.b(A.footerDividersEnabled, true);
      }
      if (tree) {
        groupIndicator = a.drawable(A.groupIndicator);
        childIndicator = a.drawable(A.childIndicator);
        childDivider = a.drawable(A.childDivider);
        indicatorLeft = a.px(A.indicatorLeft, 0);
        indicatorRight = a.px(A.indicatorRight, 0);
        if (indicatorRight == 0 && groupIndicator != null) indicatorRight = indicatorLeft + Math.max(0, Drawing.intrinsic(vm, groupIndicator, true));
      }
      int entries = a.res(A.entries, 0);
      if (entries != 0) setAdapter(ArrayRows.createFromResource(vm, (Obj) context, entries, A.simple_list_item_1));
    }

    // ---- data ----

    private int flat() {
      if (groups == null) return Lists.count(vm, inner);
      int n = (int) vm.call(groups, "getGroupCount", "()I"), total = n;
      for (int g : open) if (g < n) total += (int) vm.call(groups, "getChildrenCount", "(I)I", g);
      return total;
    }
    @Override int count() { return headers.size() + flat() + footers.size(); }
    private Fixed fixed(int i) {
      if (i < headers.size()) return i < 0 ? null : headers.get(i);
      int end = headers.size() + flat();
      return i >= end && i - end < footers.size() ? footers.get(i - end) : null;
    }
    /** Group and child of a flat row, with -1 as the child of a group's own row. */
    private int[] place(int row) {
      int at = 0, n = (int) vm.call(groups, "getGroupCount", "()I");
      for (int g = 0; g < n; g++) {
        if (at == row) return new int[]{g, -1};
        at++;
        if (!open.contains(g)) continue;
        int c = (int) vm.call(groups, "getChildrenCount", "(I)I", g);
        if (row < at + c) return new int[]{g, row - at};
        at += c;
      }
      return null;
    }
    private int row(int group, int child) {
      int at = headers.size();
      for (int g = 0; g < group; g++) at += 1 + (open.contains(g) ? (int) vm.call(groups, "getChildrenCount", "(I)I", g) : 0);
      return at + 1 + child;
    }
    int type(int i) {
      if (fixed(i) != null) return -2;
      int row = i - headers.size();
      if (groups != null) { int[] p = place(row); return p[1] < 0 ? (int) vm.call(groups, "getGroupType", "(I)I", p[0]) : 1000 + (int) vm.call(groups, "getChildType", "(II)I", p[0], p[1]); }
      return (int) vm.call(inner, "getItemViewType", "(I)I", row);
    }
    boolean usable(int i) {
      Fixed f = fixed(i);
      if (f != null) return f.selectable;
      if (groups != null) { int[] p = place(i - headers.size()); return p[1] < 0 || (int) vm.call(groups, "isChildSelectable", "(II)Z", p[0], p[1]) != 0; }
      return inner != null && ((int) vm.call(inner, "areAllItemsEnabled", "()Z") != 0 || (int) vm.call(inner, "isEnabled", "(I)Z", i - headers.size()) != 0);
    }
    @Override Object getItemAtPosition(int i) {
      Fixed f = fixed(i);
      if (f != null) return f.data;
      int row = i - headers.size();
      if (groups == null) return item(vm, inner, row);
      int[] p = row < 0 || row >= flat() ? null : place(row);
      return p == null ? null : p[1] < 0 ? vm.call(groups, "getGroup", "(I)Ljava/lang/Object;", p[0]) : vm.call(groups, "getChild", "(II)Ljava/lang/Object;", p[0], p[1]);
    }
    @Override long getItemIdAtPosition(int i) {
      if (fixed(i) != null) return -2;
      int row = i - headers.size();
      if (groups == null) return row < 0 || row >= flat() ? -1 : Lists.id(vm, inner, row);
      int[] p = place(row);
      return p == null ? -1 : p[1] < 0 ? (long) vm.call(groups, "getGroupId", "(I)J", p[0]) : (long) vm.call(groups, "getChildId", "(II)J", p[0], p[1]);
    }
    Widget obtain(int i, Widget convert) {
      Fixed f = fixed(i);
      if (f != null) return (Widget) f.view;
      int row = i - headers.size();
      Obj was = convert == null ? null : convert.peer, view;
      if (groups != null) {
        int[] p = place(row);
        view = (Obj) (p[1] < 0 ? vm.call(groups, "getGroupView", "(IZLandroid/view/View;Landroid/view/ViewGroup;)Landroid/view/View;", p[0], bit(open.contains(p[0])), was, peer)
            : vm.call(groups, "getChildView", "(IIZLandroid/view/View;Landroid/view/ViewGroup;)Landroid/view/View;", p[0], p[1], bit(p[1] == (int) vm.call(groups, "getChildrenCount", "(I)I", p[0]) - 1), was, peer));
      } else view = (Obj) vm.call(inner, dropRows ? "getDropDownView" : "getView", GET, row, was, peer);
      if (view == null) throw new Vm.Thrown(new NullPointerException("Adapter.getView returned null"));
      return (Widget) view.data;
    }
    boolean dropRows;

    void setAdapter(Obj a) {
      if (tree && a != null && vm.isInstance(a, "Landroid/widget/ExpandableListAdapter;")) { setTree(a); return; }
      reset();
      watch(a);
      inner = a;
      if (handle != null) handle.stale();
      adapter = a != null && (!headers.isEmpty() || !footers.isEmpty()) ? Headed.make(vm, this, a) : a;
      emptyState();
      vRequestLayout();
    }
    private void setTree(Obj a) {
      reset();
      open.clear();
      watch(a);
      groups = a;
      adapter = Headed.make(vm, this, null);
      emptyState();
    }
    private void reset() {
      fling.abort();
      removeAllViewsInLayout();
      recycled.clear();
      kinds.clear();
      checked.clear();
      first = offset = 0;
      selectedPosition = -1;
      dataChanged = true;
      vRequestLayout();
    }
    @Override Obj getAdapter() { return adapter; }
    Obj getExpandableListAdapter() { return groups; }
    @Override void dataChanged() { if (transcript == 2 || transcript == 1 && atEnd()) jump(count() - 1, 0); super.dataChanged(); }
    private boolean atEnd() { return children.isEmpty() || getLastVisiblePosition() >= children.size() + first - 1 && ((Widget) children.get(children.size() - 1)).b <= height - padBottom && getLastVisiblePosition() == oldCount - 1; }
    private int oldCount;
    void addHeaderView(View v) { addHeaderView(v, null, true); }
    void addHeaderView(View v, Object data, boolean selectable) { headers.add(new Fixed(v, data, selectable)); wrap(); }
    void addFooterView(View v) { addFooterView(v, null, true); }
    void addFooterView(View v, Object data, boolean selectable) { footers.add(new Fixed(v, data, selectable)); wrap(); }
    private void wrap() { if (inner != null && !(adapter.data instanceof Headed)) adapter = Headed.make(vm, this, inner); dataChanged = true; vRequestLayout(); }
    boolean removeHeaderView(View v) { boolean gone = headers.removeIf(f -> f.view == v); if (gone) { remove(v); dataChanged(); } return gone; }
    boolean removeFooterView(View v) { boolean gone = footers.removeIf(f -> f.view == v); if (gone) { remove(v); dataChanged(); } return gone; }
    int getHeaderViewsCount() { return headers.size(); }
    int getFooterViewsCount() { return footers.size(); }

    // ---- layout ----

    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.ListItem; }
    @Override Lp.ListItem make() { return Lp.make(vm, "Landroid/widget/AbsListView$LayoutParams;", Lp.ListItem.class); }
    @Override Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = Lp.MATCH; lp.height = Lp.WRAP; return lp; }
    @Override Lp copy(Lp src) { Lp lp = make(); lp.init(src); return lp; }

    private void sizeRow(Widget w, int room, int limit) {
      if (w.lp == null || !checkLayoutParams(w.lp)) w.setLayoutParams(w.lp == null ? generateDefaultLayoutParams() : copy(w.lp));
      int ws = getChildMeasureSpec(spec(room, EXACTLY), 0, w.lp.width);
      if (grid) ws = getChildMeasureSpec(spec(cellWidth, EXACTLY), 0, w.lp.width);
      w.vMeasureTo(ws, w.lp.height > 0 ? spec(w.lp.height, EXACTLY) : spec(limit, 0));
    }
    private void columns(int room) {
      if (!grid) { columns = 1; cellWidth = room; return; }
      columns = wantedColumns == -1 ? columnWidth > 0 ? Math.max(1, (room + gapX) / (columnWidth + gapX)) : 2 : Math.max(1, wantedColumns);
      int free = room - (columnWidth > 0 ? columnWidth * columns : 0) - gapX * (columns - 1);
      cellWidth = stretch == 0 && columnWidth > 0 ? columnWidth : stretch == 2 || columnWidth <= 0 ? (room - gapX * (columns - 1)) / columns : columnWidth;
      space = gapX;
      if (stretch == 1 && columnWidth > 0) space = columns > 1 ? gapX + Math.max(0, free) / (columns - 1) : gapX + Math.max(0, free);
      if (stretch == 3 && columnWidth > 0) space = gapX + Math.max(0, free) / (columns + 1);
    }
    private int space;
    @Override void onMeasure(int ws, int hs) {
      int w = size(ws), h = size(hs), n = count();
      columns(Math.max(0, w - padLeft - padRight));
      int childW = 0, childH = 0;
      if (n > 0 && (mode(ws) == 0 || mode(hs) == 0)) {
        Widget c = obtain(0, take(0));
        sizeRow(c, Math.max(0, w - padLeft - padRight), h);
        childW = c.measuredWidth;
        childH = c.measuredHeight;
        keep(c, 0);
      }
      if (mode(ws) == 0) w = padLeft + padRight + childW + (verticalBar ? scrollBarSize : 0);
      if (mode(hs) == 0) h = padTop + padBottom + childH;
      if (mode(hs) == AT_MOST) {
        int total = padTop + padBottom, gap = gap();
        for (int i = 0; i < n && total < h; i += columns) {
          Widget c = obtain(i, take(i));
          sizeRow(c, Math.max(0, w - padLeft - padRight), h);
          total += (i > 0 ? gap : 0) + c.measuredHeight;
          keep(c, i);
        }
        h = Math.min(h, total);
      }
      setMeasuredDimension(w, h);
    }
    int gap() { return grid ? gapY : divider != null || dividerHeight > 0 ? dividerHeight : 0; }
    private Widget take(int i) {
      if (fixed(i) != null) return null;
      List<Widget> pool = recycled.get(type(i));
      return pool == null || pool.isEmpty() ? null : pool.remove(pool.size() - 1);
    }
    private void keep(Widget w, int i) { if (fixed(i) == null && w.parent == null) recycled.computeIfAbsent(type(i), k -> new ArrayList<>()).add(w); }

    private void recycle(Widget w) {
      Integer kind = kinds.remove(w);
      int at = children.indexOf(w);
      detachViewFromParent(w);
      w.attach(false);
      if (kind == null || kind < 0) return;
      recycled.computeIfAbsent(kind, k -> new ArrayList<>()).add(w);
      if (recycler != null) vm.call(recycler, "onMovedToScrapHeap", "(Landroid/view/View;)V", w.peer);
    }
    private Widget add(int i, int index) {
      Widget old = take(i), w = obtain(i, old);
      if (old != null && w != old) keep(old, i);
      kinds.put(w, type(i));
      Lp lp = w.lp == null ? generateDefaultLayoutParams() : checkLayoutParams(w.lp) ? w.lp : copy(w.lp);
      if (w.parent == this) detachViewFromParent(w);
      w.lp = lp;
      addViewInLayout(w, index, lp, true);
      if (choice != 0) mark(w, checked.contains(i));
      w.selected = false;
      sizeRow(w, width - padLeft - padRight, height);
      return w;
    }
    private void put(Widget w, int i, int top) {
      int column = grid ? i % columns : 0, x = padLeft + (stretch == 3 && grid && columnWidth > 0 ? space : 0) + column * (cellWidth + space);
      if (rtl()) x = width - padRight - w.measuredWidth - column * (cellWidth + space);
      if (w.forceLayout || w.width != w.measuredWidth || w.height != w.measuredHeight) w.vLayoutTo(x, top, x + w.measuredWidth, top + w.measuredHeight);
      else { w.offsetLeftAndRight(x - w.l); w.offsetTopAndBottom(top - w.t); }
    }
    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      columns(width - padLeft - padRight);
      int n = count();
      if (dataChanged || changed) {
        for (Widget w : widgets()) recycle(w);
        dataChanged = false;
        checked.removeIf(i -> i >= n);
      } else for (Widget w : widgets()) if (w.forceLayout) { sizeRow(w, width - padLeft - padRight, height); w.vLayoutTo(w.l, w.t, w.l + w.measuredWidth, w.t + w.measuredHeight); }
      oldCount = n;
      if (jump != Integer.MIN_VALUE) {
        first = Math.max(0, Math.min(n - 1, jump));
        offset = jumpOffset;
        if (jumpBy != 0) { offset += jumpBy; }
        jump = Integer.MIN_VALUE;
        jumpBy = 0;
        for (Widget w : widgets()) recycle(w);
      }
      if (first >= n) { first = Math.max(0, n - 1); offset = 0; }
      if (grid) first -= first % columns;
      fill();
      told();
    }
    /** Fill the view with rows from the first one, then keep the ends inside. */
    private void fill() {
      int n = count(), gap = gap(), bottom = height - (clipPadding ? padBottom : 0), start = clipPadding ? padTop : 0;
      if (n == 0) { for (Widget w : widgets()) recycle(w); return; }
      for (int pass = 0; pass < 3; pass++) {
        while (first > 0 && padTop + offset > start) {
          int tall = 0;
          for (int c = 0; c < columns; c++) {
            first--;
            Widget w = add(first, 0);
            tall = Math.max(tall, w.measuredHeight);
            if (first % columns == 0) break;
          }
          offset -= tall + gap;
        }
        int at = padTop + offset, i = first;
        while (i < n && (at < bottom || i == first)) {
          int tall = 0;
          for (int c = 0; c < columns && i < n; c++, i++) {
            Widget w = i - first < children.size() ? (Widget) children.get(i - first) : add(i, -1);
            tall = Math.max(tall, w.measuredHeight);
            put(w, i, at);
          }
          at += tall + gap;
        }
        while (children.size() > i - first) recycle((Widget) children.get(children.size() - 1));
        int end = at - gap, limit = height - padBottom, room = limit - end;
        if (i == n && room > 0 && (first > 0 || offset < 0)) { offset += room; if (first == 0) offset = Math.min(0, offset); continue; }
        if (first == 0 && offset > 0) { offset = 0; continue; }
        if (stackBottom && i == n && first == 0 && room > 0) { offset = 0; for (Widget w : widgets()) w.offsetTopAndBottom(room); return; }
        break;
      }
      // Rows above the top go to the pool.
      while (children.size() > columns) {
        int low = Integer.MIN_VALUE;
        for (int c = 0; c < columns && c < children.size(); c++) low = Math.max(low, ((Widget) children.get(c)).b);
        if (low + gap > start) break;
        int next = ((Widget) children.get(columns)).t;
        for (int c = 0; c < columns; c++) recycle((Widget) children.get(0));
        first += columns;
        offset = next - padTop;
      }
    }
    private void told() { if (handle != null) handle.scrolled(first); if (scroll != null) vm.call(scroll, "onScroll", "(Landroid/widget/AbsListView;III)V", peer, first, children.size(), count()); }

    private int move(int by) {
      if (children.isEmpty() || by == 0) return 0;
      int before = first, old = offset;
      Widget anchor = (Widget) children.get(0);
      int top = anchor.t;
      offset -= by;
      inMove = true;
      try { fill(); } finally { inMove = false; }
      int moved = anchor.parent == this ? top - anchor.t : by;
      if (moved != 0 || first != before) {
        told();
        awakenScrollBars();
        Win win = attachedWin();
        if (win != null) win.scrolled = true;
        for (Widget w : widgets()) if (w.forceLayout) w.layout(w.l, w.t, w.r, w.b);
        locate(left, this.top);
        invalidate();
      }
      return moved;
    }
    private boolean inMove;
    @Override void requestLayout() { if (!inMove) super.requestLayout(); }

    // ---- positions ----

    @Override int getFirstVisiblePosition() { return first; }
    @Override int getLastVisiblePosition() { return first + children.size() - 1; }
    private void jump(int i, int y) { jump = i; jumpOffset = y; vRequestLayout(); }
    void setSelection(int i) { if (adapter == null) return; selectedPosition = i; jump(i, 0); }
    void setSelectionFromTop(int i, int y) { if (adapter == null) return; selectedPosition = i; jump(i, y); }
    void setSelectionAfterHeaderView() { setSelection(headers.size()); }
    // Where a glide to a row ends, which its way there can only estimate: rows differ in height.
    private int landing = -1, landingY;
    private void glide(int i, int y, int duration) {
      if (children.isEmpty()) return;
      int shown = 0, rows = 0;
      for (int c = 0; c < children.size(); c += columns) { shown += ((Widget) children.get(c)).height + gap(); rows++; }
      Widget there = i >= first && i <= getLastVisiblePosition() ? (Widget) children.get(i - first) : null;
      int by = there != null ? there.t - padTop - y : (i / columns - first / columns) * shown / rows + ((Widget) children.get(0)).t - padTop - y;
      smoothScrollBy(by, duration);
      landing = i;
      landingY = y;
    }
    void smoothScrollToPosition(int i) {
      if (i < 0 || i >= count()) return;
      if (i >= first && i <= getLastVisiblePosition()) {
        Widget w = (Widget) children.get(i - first);
        if (w.t < padTop) smoothScrollBy(w.t - padTop, 200); else if (w.b > height - padBottom) smoothScrollBy(w.b - height + padBottom, 200);
      } else if (!children.isEmpty()) {
        Widget last = (Widget) children.get(children.size() - 1);
        glide(i, i < first ? 0 : height - padTop - padBottom - last.height, 400);
      }
    }
    void smoothScrollToPosition(int i, int bound) { smoothScrollToPosition(i); }
    void smoothScrollToPositionFromTop(int i, int y) { smoothScrollToPositionFromTop(i, y, 400); }
    void smoothScrollToPositionFromTop(int i, int y, int duration) { if (count() > 0) glide(Math.max(0, Math.min(count() - 1, i)), y, duration); }
    void smoothScrollByOffset(int by) { smoothScrollToPosition(by < 0 ? first + by : getLastVisiblePosition() + by); }
    void smoothScrollBy(int by, int duration) { landing = -1; fling.scroll(0, by, duration, vm.framework.now()); state(2); invalidate(); }
    void scrollListBy(int y) { move(y); }
    @Override int accessible(Obj info) { return scrollable(info); }
    boolean canScrollList(int d) { return !children.isEmpty() && (d > 0 ? getLastVisiblePosition() < count() - 1 || ((Widget) children.get(children.size() - 1)).b > height - padBottom : first > 0 || ((Widget) children.get(0)).t < padTop); }
    @Override boolean canScrollVertically(int d) { return canScrollList(d); }
    int pointToPosition(int x, int y) { for (int i = children.size() - 1; i >= 0; i--) if (children.get(i) instanceof Widget w && x >= w.l && x < w.r && y >= w.t && y < w.b) return first + i; return -1; }
    long pointToRowId(int x, int y) { int i = pointToPosition(x, y); return i < 0 ? Long.MIN_VALUE : getItemIdAtPosition(i); }
    @Override View getSelectedView() { int i = selectedPosition - first; return i >= 0 && i < children.size() ? children.get(i) : null; }
    @Override int getPositionForView(View v) { return super.getPositionForView(v); }
    void setOnScrollListener(Object o) { scroll = o; told(); }
    private void state(int v) { if (scrollState == v) return; scrollState = v; if (scroll != null) vm.call(scroll, "onScrollStateChanged", "(Landroid/widget/AbsListView;I)V", peer, v); }
    // Without a smooth bar the thumb is one row long and steps from row to row.
    @Override int computeVerticalScrollExtent() { if (!smoothBar) return children.isEmpty() ? 0 : 1; return Math.max(1, children.size() / columns * 100); }
    @Override int computeVerticalScrollOffset() { if (children.isEmpty()) return 0; if (!smoothBar) return stepped(); Widget w = (Widget) children.get(0); return Math.max(0, first / columns * 100 - (w.height > 0 ? w.t * 100 / w.height : 0)); }
    private int stepped() {
      int shown = children.size(), all = count(), at = first == 0 ? 0 : first + shown == all ? all : first + shown / 2;
      return (int) (first + shown * (at / (float) all));
    }
    @Override int computeVerticalScrollRange() { if (!smoothBar) return count(); return Math.max((count() + columns - 1) / columns * 100, 0); }

    // ---- look ----

    Obj getDivider() { return divider; }
    void setDivider(Obj d) { divider = d; dividerHeight = d == null ? 0 : Math.max(0, Drawing.intrinsic(vm, d, false)); vRequestLayout(); }
    int getDividerHeight() { return dividerHeight; }
    void setDividerHeight(int v) { dividerHeight = v; vRequestLayout(); }
    void setHeaderDividersEnabled(boolean v) { headerDividers = v; invalidate(); }
    void setFooterDividersEnabled(boolean v) { footerDividers = v; invalidate(); }
    Obj getSelector() { return selector; }
    void setSelector(int id) { setSelector(drawable(id)); }
    void setSelector(Obj d) { selector = d; if (d != null) vm.call(d, "setCallback", Progress.CALLBACK, peer); }
    void setDrawSelectorOnTop(boolean v) { drawOnTop = v; }
    void setCacheColorHint(int v) { cacheHint = v; }
    int getCacheColorHint() { return cacheHint; }
    void setScrollingCacheEnabled(boolean v) {}
    private boolean smoothBar = true;
    void setSmoothScrollbarEnabled(boolean v) { smoothBar = v; }
    boolean isSmoothScrollbarEnabled() { return smoothBar; }
    private FastScrolls handle;
    private int handleStyle;
    void setFastScrollEnabled(boolean v) { fast = v; if (!v) handle = null; else if (handle == null) handle = new FastScrolls(this); if (handle != null && handleStyle != 0) handle.style(handleStyle); invalidate(); }
    void setFastScrollAlwaysVisible(boolean v) { if (v && !fast) setFastScrollEnabled(true); if (handle != null) handle.always = v; invalidate(); }
    boolean isFastScrollAlwaysVisible() { return handle != null && handle.always; }
    void setFastScrollStyle(int v) { handleStyle = v; if (handle != null) handle.style(v); }
    boolean isFastScrollEnabled() { return handle != null && handle.on(); }
    /** The handle takes the place of the scroll bar. */
    @Override boolean barHidden() { return handle != null && handle.on(); }
    @Override int getVerticalScrollbarWidth() { return Math.max(super.getVerticalScrollbarWidth(), isFastScrollEnabled() ? handle.room() : 0); }
    void placeAt(int row) { fling.abort(); landing = -1; jump(row, 0); }
    void takenOver() { unpress(); fling.abort(); state(1); }
    boolean inScroller() { for (View v = parent; v instanceof Group g; v = v.parent) if (g.vDelayPress()) return true; return false; }
    void setStackFromBottom(boolean v) { stackBottom = v; vRequestLayout(); }
    boolean isStackFromBottom() { return stackBottom; }
    void setTranscriptMode(int v) { transcript = v; }
    int getTranscriptMode() { return transcript; }
    void setRecyclerListener(Object o) { recycler = o; }
    void setItemsCanFocus(boolean v) { descendantFocusability = v ? 0x40000 : 0x60000; }
    boolean getItemsCanFocus() { return descendantFocusability != 0x60000; }
    // Drawn past the ends of a list that scrolls beyond them. Android 12 and later stretch or glow there instead, so no pixel of these shows.
    private Obj overHead, overFoot;
    void setOverscrollHeader(Obj d) { overHead = d; }
    void setOverscrollFooter(Obj d) { overFoot = d; }
    Obj getOverscrollHeader() { return overHead; }
    Obj getOverscrollFooter() { return overFoot; }
    void setFriction(float v) { fling.friction = v; }
    private float velocityScale = 1;
    void setVelocityScale(float v) { velocityScale = v; }
    private boolean filterable;
    private ListFilters typed;
    private ListFilters typed() { return typed == null ? typed = new ListFilters(this) : typed; }
    void setTextFilterEnabled(boolean v) { filterable = v; }
    boolean isTextFilterEnabled() { return filterable; }
    boolean hasTextFilter() { return typed != null && typed.on; }
    void setFilterText(String s) { if (filterable && s != null && !s.isEmpty()) typed().set(s); }
    Object getTextFilter() { return filterable && typed != null ? typed.text() : null; }
    void clearTextFilter() { if (typed != null) typed.clear(); }
    private boolean filters(int code, Keys e, boolean press) {
      return filterable && inner != null && vm.isInstance(inner, "Landroid/widget/Filterable;") && typed().key(code, e, press);
    }
    @Override void onDetachedFromWindow() { super.onDetachedFromWindow(); if (typed != null) typed.gone(); }
    void invalidateViews() { dataChanged = true; vRequestLayout(); invalidate(); }
    void reclaimViews(Object list) { for (Widget w : widgets()) recycle(w); }
    void setEdgeEffectColor(int v) { near.color = far.color = v; }
    int getNumColumns() { return columns; }
    void setNumColumns(int v) { wantedColumns = v; dataChanged = true; vRequestLayout(); }
    int getColumnWidth() { return cellWidth; }
    int getRequestedColumnWidth() { return columnWidth; }
    void setColumnWidth(int v) { columnWidth = v; dataChanged = true; vRequestLayout(); }
    void setHorizontalSpacing(int v) { gapX = v; dataChanged = true; vRequestLayout(); }
    void setVerticalSpacing(int v) { gapY = v; dataChanged = true; vRequestLayout(); }
    int getHorizontalSpacing() { return gapX; }
    int getVerticalSpacing() { return gapY; }
    int getRequestedHorizontalSpacing() { return gapX; }
    void setStretchMode(int v) { stretch = v; vRequestLayout(); }
    int getStretchMode() { return stretch; }
    int getGravity() { return gravity; }
    void setGravity(int v) { gravity = v; vRequestLayout(); }
    int getListPaddingLeft() { return padLeft; }
    int getListPaddingTop() { return padTop; }
    int getListPaddingRight() { return padRight; }
    int getListPaddingBottom() { return padBottom; }
    int getMaxScrollAmount() { return height / 3; }
    long[] getCheckItemIds() { return getCheckedItemIds(); }

    @Override boolean verifyDrawable(Obj d) { return d != null && d == selector || super.verifyDrawable(d); }
    @Override void drawableStateChanged() { super.drawableStateChanged(); if (selector != null) Drawing.state(vm, selector, getDrawableState()); }
    @Override void dispatchDraw(Obj canvas) {
      GuestCanvas c = (GuestCanvas) canvas.data;
      if (!drawOnTop) selector(c);
      super.dispatchDraw(canvas);
      if (!grid && divider != null && dividerHeight > 0) {
        int n = count(), end = height - (clipPadding ? padBottom : 0);
        for (int i = 0; i < children.size(); i++) {
          int at = first + i;
          if (at < headers.size() && !headerDividers || at >= n - footers.size() - 1 && !footers.isEmpty() && !footerDividers) continue;
          // One below each row that can be picked if the next one can be too, and below the last with room left.
          Widget w = (Widget) children.get(i);
          if (w.b >= end || !usable(at) || i < children.size() - 1 && !usable(at + 1)) continue;
          Obj line = tree && childDivider != null && at >= headers.size() && at + 1 < n - footers.size() && place(at + 1 - headers.size())[1] >= 0 ? childDivider : divider;
          Drawing.bounds(vm, line, padLeft, w.b, width - padRight, w.b + dividerHeight);
          Drawing.draw(vm, line, c);
        }
      }
      if (tree && (groupIndicator != null || childIndicator != null)) for (int i = 0; i < children.size(); i++) {
        int row = first + i - headers.size();
        if (row < 0 || row >= flat()) continue;
        int[] p = place(row);
        Obj mark = p[1] < 0 ? groupIndicator : childIndicator;
        if (mark == null) continue;
        if (p[1] < 0) {
          boolean none = (int) vm.call(groups, "getChildrenCount", "(I)I", p[0]) == 0, on = open.contains(p[0]);
          Drawing.state(vm, mark, on ? none ? new int[]{0x010100a8, 0x010100a9} : new int[]{0x010100a8} : none ? new int[]{0x010100a9} : new int[0]);
        }
        Widget w = (Widget) children.get(i);
        int l = rtl() ? width - indicatorRight : indicatorLeft, tall = Drawing.intrinsic(vm, mark, false), y = tall > 0 && tall < w.height ? w.t + (w.height - tall) / 2 : w.t;
        Drawing.bounds(vm, mark, l, y, l + indicatorRight - indicatorLeft, tall > 0 && tall < w.height ? y + tall : w.b);
        Drawing.draw(vm, mark, c);
      }
      if (drawOnTop) selector(c);
    }
    private void selector(GuestCanvas c) {
      int row = pressedRow >= 0 ? pressedRow : focused && !isInTouchMode() ? selectedPosition : -1, i = row - first;
      if (selector == null || row < 0 || i < 0 || i >= children.size()) return;
      Widget w = (Widget) children.get(i);
      Drawing.bounds(vm, selector, w.l, w.t, w.r, w.b);
      Drawing.draw(vm, selector, c);
    }
    @Override void draw(Obj canvas) {
      super.draw(canvas);
      if (handle != null) handle.draw((GuestCanvas) canvas.data);
      if (near.idle() && far.idle()) return;
      boolean more = near.draw((GuestCanvas) canvas.data, 1, 0, 0, width, height, false, vm.framework.now());
      more |= far.draw((GuestCanvas) canvas.data, 1, 0, 0, width, height, true, vm.framework.now());
      if (more) postInvalidateOnAnimation();
    }

    // ---- choice ----

    int getChoiceMode() { return choice; }
    void setChoiceMode(int v) { choice = v; if (v != 3 && mode != null) mode.finish(); }
    private ActionModes mode;
    void setMultiChoiceModeListener(Object o) { multi = o; }
    int getCheckedItemCount() { return checked.size(); }
    int getCheckedItemPosition() { return choice == 1 && checked.size() == 1 ? checked.first() : -1; }
    boolean isItemChecked(int i) { return checked.contains(i); }
    Obj getCheckedItemPositions() {
      if (choice == 0) return null;
      Obj out = vm.construct("Landroid/util/SparseBooleanArray;");
      for (int i : checked) vm.call(out, "put", "(IZ)V", i, 1);
      return out;
    }
    long[] getCheckedItemIds() { return checked.stream().mapToLong(this::getItemIdAtPosition).toArray(); }
    void clearChoices() { checked.clear(); }
    void setItemChecked(int i, boolean v) {
      if (choice == 0) return;
      if (choice == 1) { if (v) { checked.clear(); checked.add(i); } else checked.remove(i); }
      else {
        if (v) checked.add(i); else checked.remove(i);
        if (choice == 3 && multi != null) {
          if (v && mode == null) startMode();
          if (mode != null) { vm.call(multi, "onItemCheckedStateChanged", "(Landroid/view/ActionMode;IJZ)V", mode.peer(), i, getItemIdAtPosition(i), bit(v)); if (checked.isEmpty()) mode.finish(); }
        }
      }
      for (int n = 0; n < children.size(); n++) mark((Widget) children.get(n), checked.contains(first + n));
      if (!inMove) invalidate();
    }
    private void startMode() {
      Obj out = ActionModes.start(this, wrapped(), 0);
      mode = out == null ? null : (ActionModes) out.data;
    }
    private Obj wrapped() {
      String menu = "(Landroid/view/ActionMode;Landroid/view/Menu;)Z";
      return Guest.callback("Landroid/view/ActionMode$Callback;", (name, a) -> {
        if (!name.equals("onDestroyActionMode")) return vm.call(multi, name, name.equals("onActionItemClicked") ? "(Landroid/view/ActionMode;Landroid/view/MenuItem;)Z" : menu, a);
        vm.call(multi, name, "(Landroid/view/ActionMode;)V", a);
        mode = null;
        clearChoices();
        invalidateViews();
        return null;
      });
    }
    private void mark(Widget w, boolean on) {
      if (vm.isInstance(w.peer, "Landroid/widget/Checkable;")) vm.call(w.peer, "setChecked", "(Z)V", bit(on));
      else w.vActivated(on);
    }
    @Override boolean performItemClick(View v, int i, long id) {
      if (choice == 1) setItemChecked(i, true);
      else if (choice == 2 || choice == 3 && mode != null) { setItemChecked(i, !checked.contains(i)); if (choice == 3) return true; }
      if (groups != null && fixed(i) == null) {
        int[] p = place(i - headers.size());
        if (p[1] >= 0) return childClick != null && (int) vm.call(childClick, "onChildClick", "(Landroid/widget/ExpandableListView;Landroid/view/View;IIJ)Z", peer, v == null ? null : v.peer, p[0], p[1], id) != 0;
        if (groupClick != null && (int) vm.call(groupClick, "onGroupClick", "(Landroid/widget/ExpandableListView;Landroid/view/View;IJ)Z", peer, v == null ? null : v.peer, p[0], id) != 0) return true;
        if (open.contains(p[0])) collapseGroup(p[0]); else expandGroup(p[0]);
        return true;
      }
      return super.performItemClick(v, i, id);
    }

    boolean expandGroup(int g) { return expandGroup(g, false); }
    boolean expandGroup(int g, boolean animate) {
      if (!open.add(g)) return false;
      vm.call(groups, "onGroupExpanded", "(I)V", g);
      if (groupOpen != null) vm.call(groupOpen, "onGroupExpand", "(I)V", g);
      dataChanged();
      return true;
    }
    boolean collapseGroup(int g) {
      if (!open.remove(g)) return false;
      vm.call(groups, "onGroupCollapsed", "(I)V", g);
      if (groupClose != null) vm.call(groupClose, "onGroupCollapse", "(I)V", g);
      dataChanged();
      return true;
    }
    boolean isGroupExpanded(int g) { return open.contains(g); }
    void setOnGroupClickListener(Object o) { groupClick = o; }
    void setOnChildClickListener(Object o) { childClick = o; }
    void setOnGroupExpandListener(Object o) { groupOpen = o; }
    void setOnGroupCollapseListener(Object o) { groupClose = o; }
    void setGroupIndicator(Obj d) { groupIndicator = d; if (d != null && indicatorRight == 0) indicatorRight = indicatorLeft + Math.max(0, Drawing.intrinsic(vm, d, true)); invalidate(); }
    void setChildIndicator(Obj d) { childIndicator = d; invalidate(); }
    void setChildDivider(Obj d) { childDivider = d; }
    void setIndicatorBounds(int l, int r) { indicatorLeft = l; indicatorRight = r; }
    void setIndicatorBoundsRelative(int l, int r) { setIndicatorBounds(l, r); }
    long getExpandableListPosition(int i) {
      if (fixed(i) != null) return 0xffffffffL;
      int[] p = place(i - headers.size());
      return p[1] < 0 ? getPackedPositionForGroup(p[0]) : getPackedPositionForChild(p[0], p[1]);
    }
    int getFlatListPosition(long packed) { return row(getPackedPositionGroup(packed), getPackedPositionType(packed) == 1 ? getPackedPositionChild(packed) : -1); }
    void setSelectedGroup(int g) { setSelection(row(g, -1)); }
    static long getPackedPositionForGroup(int g) { return (g & 0x7fffffffL) << 32; }
    static long getPackedPositionForChild(int g, int c) { return 1L << 63 | (g & 0x7fffffffL) << 32 | c & 0xffffffffL; }
    static int getPackedPositionGroup(long p) { return p == 0xffffffffL ? -1 : (int) (p >> 32 & 0x7fffffff); }
    static int getPackedPositionChild(long p) { return p == 0xffffffffL || p >= 0 ? -1 : (int) p; }
    static int getPackedPositionType(long p) { return p == 0xffffffffL ? 2 : p < 0 ? 1 : 0; }

    // ---- touch and keys ----

    private Runnable press, hold;
    @Override boolean onInterceptTouchEvent(Motion e) {
      if (handle != null && handle.intercepts(e)) return true;
      switch (e.masked()) {
        case 0 -> {
          boolean moving = !fling.done();
          pointer = e.id(0);
          last = downY = Math.round(e.y());
          velocity = Motion.Velocity.obtain(vm);
          velocity.addMovement(e);
          dragging = false;
          return moving;
        }
        case 2 -> {
          int i = e.findPointerIndex(pointer);
          if (i < 0) return false;
          int y = Math.round(e.y(i));
          if (velocity != null) velocity.addMovement(e);
          if (Math.abs(y - last) > 16) { begin(y); return true; }
        }
        case 1, 3 -> { pointer = -1; velocity = null; }
        default -> {}
      }
      return false;
    }
    private void begin(int y) {
      dragging = true;
      last = y > last ? last + 16 : last - 16;
      state(1);
      claim(true);
    }
    private void unpress() {
      press = hold = null;
      if (pressedRow >= 0) { int i = pressedRow - first; if (i >= 0 && i < children.size()) ((Widget) children.get(i)).vPressed(false); }
      pressedRow = -1;
      vPressed(false);
      invalidate();
    }
    @Override boolean onTouchEvent(Motion e) {
      if (!enabled) return clickable || longClickable;
      if (handle != null && handle.touched(e)) { if (e.masked() == 1) state(0); return true; }
      if (velocity == null) velocity = Motion.Velocity.obtain(vm);
      velocity.addMovement(e);
      int i = Math.max(0, e.findPointerIndex(pointer)), y = Math.round(e.y(Math.min(i, e.getPointerCount() - 1)));
      switch (e.masked()) {
        case 0 -> {
          pointer = e.id(0);
          last = downY = y;
          startNestedScroll(2);
          landing = -1;
          if (!fling.done()) { fling.abort(); dragging = true; downAt = -1; state(1); return true; }
          downAt = pointToPosition(Math.round(e.x()), y);
          if (downAt >= 0 && usable(downAt)) {
            int row = downAt;
            float px = e.x(), py = e.y();
            Runnable mine = press = () -> {};
            vm.framework.loopers.postMain(() -> { if (press == mine) press(row, px, py); }, 100);
            Runnable other = hold = () -> {};
            vm.framework.loopers.postMain(() -> { if (hold == other) hold(row); }, 400);
          }
        }
        case 2 -> {
          if (!dragging && Math.abs(y - last) > 16) { unpress(); begin(y); }
          if (dragging) {
            int by = last - y;
            int[] used = new int[2], window = new int[2];
            if (dispatchNestedPreScroll(0, by, used, window)) by -= used[1];
            last = y - window[1];
            int took = move(by);
            if (took != by && by != 0) {
              if (!dispatchNestedScroll(0, took, 0, by - took, window) && overScrollMode != 2) { (by < 0 ? near : far).pull(Math.abs(by - took) / (float) Math.max(1, height), e.x() / Math.max(1, width)); invalidate(); }
            }
          }
        }
        case 1 -> {
          if (dragging) {
            velocity.computeCurrentVelocity(1000, 16000);
            int v = -Math.round(velocity.getYVelocity(pointer));
            if (Math.abs(v) > 100 && canScrollList(v > 0 ? 1 : -1)) { if (!dispatchNestedPreFling(0, v)) { dispatchNestedFling(0, v, true); fling(v); } }
            else state(0);
          } else if (downAt >= 0 && press != null | pressedRow >= 0) {
            int row = downAt;
            if (row - first < children.size() && row >= first) {
              Widget w = (Widget) children.get(row - first);
              if (pressedRow < 0) press(row, e.x(), e.y());
              press = hold = null;
              vm.framework.loopers.postMain(() -> { unpress(); if (attached && !dataChanged && usable(row)) vItemClick(w, row, getItemIdAtPosition(row)); }, 64);
            }
          }
          finish();
        }
        case 3 -> { unpress(); if (dragging) state(0); finish(); }
        case 6 -> { if (e.id(e.actionIndex()) == pointer) { int n = e.actionIndex() == 0 ? 1 : 0; pointer = e.id(n); last = Math.round(e.y(n)); } }
        default -> {}
      }
      return true;
    }
    private void finish() { dragging = false; downAt = -1; pointer = -1; velocity = null; near.release(vm.framework.now()); far.release(vm.framework.now()); stopNestedScroll(); invalidate(); }
    private void press(int row, float x, float y) {
      press = null;
      int i = row - first;
      if (i < 0 || i >= children.size() || dragging) return;
      pressedRow = row;
      Widget w = (Widget) children.get(i);
      w.vHotspot(x - w.l, y - w.t);
      w.vPressed(true);
      vPressed(true);
      if (selector != null) vm.call(selector, "setHotspot", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y));
      invalidate();
    }
    private void hold(int row) {
      hold = null;
      int i = row - first;
      if (i < 0 || i >= children.size() || dragging) return;
      Widget w = (Widget) children.get(i);
      if (choice == 3 && multi != null) {
        if (mode == null) { startMode(); if (mode != null) { setItemChecked(row, true); downAt = -1; unpress(); } }
        return;
      }
      if (itemLong != null && (int) vm.call(itemLong, "onItemLongClick", ITEM + "Z", peer, w.peer, row, getItemIdAtPosition(row)) != 0
          || contextMenu != null && Menus.context(this, w, row, getItemIdAtPosition(row))) { downAt = -1; unpress(); }
    }
    void fling(int v) { fling.fling(0, Math.round(v * velocityScale), Integer.MIN_VALUE / 2, Integer.MAX_VALUE / 2, 0, vm.framework.now()); flung = 0; state(2); invalidate(); }
    private int flung;
    @Override void computeScroll() {
      if (fling.done()) return;
      if (fling.at == 0 && fling.from == 0) flung = 0;
      float speed = fling.speed(vm.framework.now());
      int at = fling.step(vm.framework.now()), by = at - flung;
      flung = at;
      if (by != 0 && move(by) != by && !canScrollList(by > 0 ? 1 : -1)) { fling.abort(); (by < 0 ? near : far).absorb(speed, vm.framework.now()); }
      if (fling.done()) { flung = 0; if (landing >= 0) { jump(landing, landingY); landing = -1; } state(0); }
      postInvalidateOnAnimation();
    }
    @Override boolean onGenericMotionEvent(Motion e) { return e.masked() == 8 && move(Math.round(-e.scrollY * 128)) != 0; }
    @Override boolean onKeyDown(int code, Keys e) {
      if ((code == 122 || code == 123) && e.hasNoModifiers()) { // MOVE_HOME and MOVE_END
        int n = count(), step = code == 122 ? 1 : -1;
        for (int i = step > 0 ? 0 : n - 1; i >= 0 && i < n; i += step) if (usable(i)) {
          select(i);
          return true;
        }
      }
      int step = switch (code) { case 19 -> -columns; case 20 -> columns; case 21 -> grid ? -1 : 0; case 22 -> grid ? 1 : 0; default -> 0; };
      if (step != 0 && count() > 0) {
        int next = selectedPosition < 0 ? first : selectedPosition + step;
        while (next >= 0 && next < count() && !usable(next)) next += Integer.signum(step);
        if (next < 0 || next >= count()) return super.onKeyDown(code, e);
        select(next);
        return true;
      }
      if (confirm(code) && selectedPosition >= 0 && getSelectedView() != null) { vPressed(true); return true; }
      if (code == 92 || code == 93) { smoothScrollBy(code == 92 ? -height : height, 200); return true; }
      if (filters(code, e, true)) return true;
      return super.onKeyDown(code, e);
    }
    @Override boolean onKeyUp(int code, Keys e) {
      if (confirm(code) && selectedPosition >= 0 && getSelectedView() != null) { vPressed(false); vItemClick(getSelectedView(), selectedPosition, getSelectedItemId()); return true; }
      if (filters(code, e, false)) return true;
      return super.onKeyUp(code, e);
    }
    private void select(int i) {
      selectedPosition = i;
      if (i < first || i > getLastVisiblePosition()) jump(i, i < first ? 0 : Math.max(0, height - padTop - padBottom - (children.isEmpty() ? 0 : children.get(0).height)));
      else { Widget w = (Widget) children.get(i - first); if (w.t < padTop) move(w.t - padTop); else if (w.b > height - padBottom) move(w.b - height + padBottom); }
      for (int n = 0; n < children.size(); n++) ((Widget) children.get(n)).vSelected(first + n == i);
      tellSelected(getSelectedView());
      invalidate();
    }
    @Override Obj onSaveInstanceState() { return saved(first, offset, new ArrayList<>(checked), new ArrayList<>(open)); }
    @SuppressWarnings("unchecked") @Override void onRestoreInstanceState(Obj state) {
      if (state == null || !(state.data instanceof Saved s) || s.values().length != 4) { super.onRestoreInstanceState(state); return; }
      jump = (int) s.values()[0];
      jumpOffset = (int) s.values()[1];
      checked.addAll((List<Integer>) s.values()[2]);
      open.addAll((List<Integer>) s.values()[3]);
      dataChanged = true;
      vRequestLayout();
    }
  }
}
