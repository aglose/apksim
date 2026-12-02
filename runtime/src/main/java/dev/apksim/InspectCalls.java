package dev.apksim;

import android.view.View;
import java.lang.invoke.MethodHandle;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.Set;

/**
 * Which composable calls a Compose host's layout nodes came from: names, call sites, and the recompose scopes that
 * InspectCounts counts. One per host view (InspectCompose.HostState); main thread.
 *
 * <p>Compose keeps this in each composition's slot table, and gives it to tools as CompositionData (the same interface
 * Android Studio's inspector reads): a tree of groups, where a group may carry source information ("C(Text)P(...)
 * 120@4321L18:Home.kt#w65oax": a call, its name, the places of the calls inside it, its file and its package's hash),
 * a layout node, and the RecomposeScope of a restartable function. The tables of a host and of its subcompositions are
 * the set Compose puts in the host view's `inspection_slot_table_set` tag, which exists only for hosts composed while
 * Compose's own inspector switch is on (`ui names on` sets it; Inspect.names), and source information is recorded only
 * then and only where the build kept it (a debug build: R8 removes it).
 *
 * <p>Walking a table costs about a microsecond a group, and a screen has thousands of groups, so a table is walked
 * only when it has changed AND the host shows a layout node nobody has named yet (or counting met a scope nobody has
 * placed): what a node came from never changes while it lives. A walk stops at the snapshot's deadline and goes on in
 * the next snapshot if the table is still the same, so no snapshot spends more than its budget here; the nodes waiting
 * are reported as `namesPending`.
 */
final class InspectCalls {
  /** A composable call (or, without source information, a recompose scope) that has a layout node somewhere inside it. */
  static final class Entry {
    int id;
    Entry parent;
    /** The call it sits in when that is in another composition (a subcomposition's top calls): a call id, or 0. */
    int cross;
    String name, file, pkg;
    int line, key;
    boolean inline, kept, hasKey;
    /** The call's RecomposeScope, held weakly: it holds its composition, which this must not keep past its disposal. */
    java.lang.ref.WeakReference<Object> scope;

    Object scope() {
      return scope == null ? null : scope.get();
    }
    Object identity;
    /** The group, until the entry is kept or dropped. */
    Object group;
  }

  /** What a layout node came from. */
  static final class Attr {
    final Entry call;
    final Entry top;
    /** The call `name` and `src` are of, or null. */
    final Entry pick;
    final String name, src;

    Attr(Entry call, Entry top, Entry pick, String name, String src) {
      this.call = call;
      this.top = top;
      this.pick = pick;
      this.name = name;
      this.src = src;
    }
  }

  private static final class Frame {
    Iterator<?> groups;
    final Cursor cursor;
    final Entry enclosing, segmentStop;
    /** How many groups this frame took from [groups]; the group they are the children of (null at the top). */
    int taken;
    Object parent;
    /** [parent]'s identity, read when a walk pauses: how a walk finds its place again in a table that changed. */
    Object parentIdentity;

    Frame(Iterator<?> groups, Cursor cursor, Entry enclosing, Entry segmentStop, Object parent) {
      this.groups = groups;
      this.cursor = cursor;
      this.enclosing = enclosing;
      this.segmentStop = segmentStop;
      this.parent = parent;
    }
  }

  private static final class Table {
    int version = Integer.MIN_VALUE;
    long walkedAt;
    HashMap<Integer, Attr> nodes = new HashMap<>();
    ArrayList<Entry> kept = new ArrayList<>();
    // A walk under way.
    ArrayDeque<Frame> stack;
    HashMap<Integer, Attr> newNodes;
    ArrayList<Entry> newKept;
    int walkVersion;
    int restarts;
    /** The walk under way went on in a table that changed meanwhile: what it read first may be out of date. */
    boolean resumed;
    boolean seen;
    java.lang.ref.WeakReference<Object> data;
  }

  /**
   * By CompositionData, through a weak number for it: Compose keeps a host's compositions in a weak set, and a strong
   * key here would hold every item composition a lazy list ever made.
   */
  private final HashMap<Integer, Table> tables = new HashMap<>();
  private final WeakIds tableIds = new WeakIds();
  private final HashMap<Integer, Attr> nodeCalls = new HashMap<>();
  /** Layout nodes no table has (the host's own root): they do not ask for another walk. */
  private final java.util.HashSet<Integer> noCall = new java.util.HashSet<>();
  private final WeakIds ids = Inspect.CALL_IDS;
  private CallsTable json;
  /** The revision the calls table last changed at: a client that has a tree at or after it has this table. */
  private long jsonRev;
  private boolean dirty = true;
  /** A walk that just completed went on through changes; how many such walks in a row (see walk). */
  private boolean walkResumed;
  private int resumedRounds;
  private long scopeGeneration = -1;
  private boolean withScopes;

  static final long BUDGET_NANOS = Long.getLong("apksim.inspectNamesBudgetUs", 1500) * 1000L;

  // ---------------------------------------------------------------------------------------------- reflection

  /** Compose runtime's tooling interfaces, per class loader. */
  static final class Tooling {
    String missing;
    MethodHandle groups, sourceInfo, node, key, data, identity, isEmpty;
    Method find;
    Class<?> scopeClass;

    Tooling(ClassLoader loader) {
      try {
        Class<?> cd = Class.forName("androidx.compose.runtime.tooling.CompositionData", false, loader);
        Class<?> cg = Class.forName("androidx.compose.runtime.tooling.CompositionGroup", false, loader);
        groups = InspectCompose.call(cd.getMethod("getCompositionGroups"), Object.class);
        isEmpty = InspectCompose.call(cd.getMethod("isEmpty"), boolean.class);
        sourceInfo = InspectCompose.call(cg.getMethod("getSourceInfo"), Object.class);
        node = InspectCompose.call(cg.getMethod("getNode"), Object.class);
        key = InspectCompose.call(cg.getMethod("getKey"), Object.class);
        data = InspectCompose.call(cg.getMethod("getData"), Object.class);
        identity = InspectCompose.call(cg.getMethod("getIdentity"), Object.class);
        try {
          find = cd.getMethod("find", Object.class);
        } catch (NoSuchMethodException e) {
          find = null;  // before Compose 1.2: no parameters in `ui node`
        }
        try {
          scopeClass = Class.forName("androidx.compose.runtime.RecomposeScopeImpl", false, loader);
        } catch (ClassNotFoundException e) {
          scopeClass = null;
        }
        if (groups == null || sourceInfo == null || node == null || identity == null) missing = "this Compose runtime's CompositionData has members apksim does not know";
      } catch (ReflectiveOperationException | LinkageError | RuntimeException e) {
        missing = "this app's Compose runtime has no CompositionData apksim can read (renamed in a minified build, or older than Compose 1.2): " + e;
      }
    }

    /** The slot table's version behind a CompositionData, which changes with every change to the table; or -1. */
    /**
     * The slot table's version (it counts the table's changes), or -1 when it cannot be found. The CompositionData is
     * the table itself (before Compose 1.6), or an object holding the composition, which holds the table (`slotTable`;
     * `slotStorage` from Compose 1.12, declared as an abstract class, so each step goes by the object's own class).
     */
    int version(Object compositionData) {
      try {
        Object o = compositionData;
        for (int hop = 0; hop < 4 && o != null; hop++) {
          MethodHandle[] step = versionSteps.get(o.getClass());
          if (step[0] != null) return (int) step[0].invokeExact(o);
          if (step[1] == null) return -1;
          o = step[1].invokeExact(o);
        }
      } catch (Throwable e) {
        // -1
      }
      return -1;
    }

    /** Per class: {the getter of its int `version`, or null; the getter of the object to look in next, or null}. */
    private static final ClassValue<MethodHandle[]> versionSteps = new ClassValue<>() {
      @Override protected MethodHandle[] computeValue(Class<?> k) {
        Field version = InspectCompose.field(k, "version");
        if (version != null && version.getType() == int.class) return new MethodHandle[] {InspectCompose.getter(version, int.class), null};
        for (String name : new String[] {"composition", "slotTable", "slotStorage", "table"}) {
          Field next = InspectCompose.field(k, name);
          if (next != null && !next.getType().isPrimitive()) return new MethodHandle[] {null, InspectCompose.getter(next, Object.class)};
        }
        return new MethodHandle[] {null, null};
      }
    };
  }

  private static final java.util.WeakHashMap<ClassLoader, Tooling> TOOLING = new java.util.WeakHashMap<>();

  static Tooling tooling(ClassLoader loader) {
    return TOOLING.computeIfAbsent(loader, Tooling::new);
  }

  // ---------------------------------------------------------------------------------------------- source information

  /** A parsed source information string. Immutable; shared by every group with the same string. */
  static final class Parsed {
    boolean call, inline;
    String name, file, hash;
    int[] lines = NO_LINES;
    int repeat = -1;
    /** Parameter names, and for each its type where the compiler wrote one ("c#ui.graphics.Color"), else null. */
    String[] params, paramTypes;
  }

  private static final int[] NO_LINES = new int[0];
  private static final HashMap<String, Parsed> PARSED = new HashMap<>();

  static Parsed parse(String info) {
    Parsed p = PARSED.get(info);
    if (p == null) {
      if (PARSED.size() > 100_000) PARSED.clear();
      p = new Parsed();
      try {
        parse(info, p);
      } catch (RuntimeException e) {
        // a format this does not know: the group has no call and no places
        p = new Parsed();
      }
      PARSED.put(info, p);
    }
    return p;
  }

  /**
   * "C(Name)P(order)N(names)line@offsetLlength,...:File.kt#hash", every part optional: C a call (CC an inline one),
   * `*` before the place that repeats (calls in a loop), lines counted from 0.
   */
  private static void parse(String s, Parsed p) {
    int i = 0, n = s.length();
    if (s.startsWith("CC")) {
      p.call = p.inline = true;
      i = 2;
    } else if (s.startsWith("C")) {
      p.call = true;
      i = 1;
    }
    if (p.call && i < n && s.charAt(i) == '(') {
      int close = s.indexOf(')', i);
      if (close < 0) return;
      p.name = s.substring(i + 1, close);
      i = close + 1;
    }
    while (i + 1 < n && (s.charAt(i) == 'P' || s.charAt(i) == 'N') && s.charAt(i + 1) == '(') {
      int close = s.indexOf(')', i);
      if (close < 0) return;
      if (s.charAt(i) == 'N') paramNames(s.substring(i + 2, close), p);
      i = close + 1;
    }
    int colon = s.lastIndexOf(':');
    int end = colon >= i ? colon : n;
    if (colon >= i) {
      int hash = s.indexOf('#', colon);
      p.file = s.substring(colon + 1, hash < 0 ? n : hash);
      if (hash >= 0) p.hash = s.substring(hash + 1);
    }
    if (end > i) {
      String[] places = s.substring(i, end).split(",");
      int[] lines = new int[places.length];
      int count = 0;
      for (String place : places) {
        int k = 0;
        if (place.startsWith("*")) {
          p.repeat = count;
          k = 1;
        }
        int at = place.indexOf('@');
        String digits = at < 0 ? place.substring(k) : place.substring(k, at);
        if (digits.isEmpty() && at < 0) continue;
        lines[count++] = digits.isEmpty() ? -1 : Integer.parseInt(digits) + 1;
      }
      p.lines = count == lines.length ? lines : java.util.Arrays.copyOf(lines, count);
    }
  }

  /** "text,color:c#ui.graphics.Color,..." to names and types ("c#" stands for androidx.compose). */
  private static void paramNames(String list, Parsed p) {
    if (list.isEmpty()) {
      p.params = p.paramTypes = new String[0];
      return;
    }
    String[] parts = list.split(",");
    String[] types = new String[parts.length];
    for (int i = 0; i < parts.length; i++) {
      int colon = parts[i].indexOf(':');
      if (colon < 0) continue;
      String type = parts[i].substring(colon + 1);
      types[i] = type.startsWith("c#") ? "androidx.compose." + type.substring(2) : type;
      parts[i] = parts[i].substring(0, colon);
    }
    p.params = parts;
    p.paramTypes = types;
  }

  /** Where a group's child calls are written, one after the other (ui-tooling-data's nextSourceLocation). */
  private static final class Cursor {
    final Parsed p;
    final String file, hash;
    int next;

    Cursor(Parsed p, Cursor parent) {
      this.p = p;
      this.file = p.file != null ? p.file : parent == null ? null : parent.file;
      this.hash = p.file != null ? p.hash : parent == null ? null : parent.hash;
    }

    /** The next call's line, or 0 when this group lists no more places. */
    int nextLine() {
      if (next >= p.lines.length && p.repeat >= 0) next = p.repeat;
      return next < p.lines.length ? p.lines[next++] : 0;
    }
  }

  // Package names by the hash source information carries (|String.hashCode| in base 36), from the packages the app's
  // class loader has defined: a composable that ran has its file's class loaded.
  private static final HashMap<String, String> PACKAGES = new HashMap<>();
  private static int packagesKnown = -1;

  static String packageOf(String hash, ClassLoader loader) {
    if (hash == null) return null;
    String name = PACKAGES.get(hash);
    if (name == null && !PACKAGES.containsKey(hash)) {
      try {
        Package[] defined = loader.getDefinedPackages();
        if (defined.length != packagesKnown) {
          packagesKnown = defined.length;
          for (Package p : defined) PACKAGES.putIfAbsent(hash(p.getName()), p.getName());
          name = PACKAGES.get(hash);
        }
      } catch (RuntimeException e) {
        // no package list: the hash is given as it is
      }
      if (name == null) PACKAGES.put(hash, null);
    }
    return name;
  }

  static String hash(String packageName) {
    return Integer.toString(Math.abs(packageName.hashCode()), 36);
  }

  private static boolean library(String pkg) {
    return pkg != null && (pkg.startsWith("androidx.") || pkg.startsWith("kotlin.") || pkg.startsWith("kotlinx.") || pkg.startsWith("com.google.accompanist"));
  }

  // ---------------------------------------------------------------------------------------------- per snapshot

  /** Names the nodes under [root] (a host's captured Compose tree) and gives [info] the host's calls and counts. */
  void attach(View host, InspectCompose.Api api, InspectTree.N root, InspectCompose.HostInfo info, InspectTree.Ctx c) {
    boolean names = Inspect.names, counting = InspectCounts.on();
    if (!names && !counting) {
      if (!tables.isEmpty()) forget();
      return;
    }
    try {
      Tooling t = tooling(api.loader);
      if (t.missing != null) {
        InspectCompose.note(c, "compose names: " + t.missing);
        return;
      }
      if (counting) InspectCounts.observe(host, api.loader);
      Object tag = slotTables(host);
      if (!(tag instanceof Set<?> set)) {
        InspectCompose.note(c, "compose names: a Compose host was composed before `ui names on` (or `ui recompositions on`): `recreate` composes it again with names");
        return;
      }
      boolean scopesChanged = counting && (scopeGeneration != InspectCounts.generation() || !withScopes);
      if (scopesChanged || unnamed(root)) {
        boolean complete = walk(t, api, set, counting, c.deadline(BUDGET_NANOS));
        if (complete) {
          scopeGeneration = InspectCounts.generation();
          withScopes = counting;
          if (walkResumed && resumedRounds < 2) {
            resumedRounds++;  // a node still without a name asks for the tables once more
          } else {
            remember(root);
            resumedRounds = 0;
          }
          walkResumed = false;
        } else {
          c.snap.namesPending = true;
        }
      }
      fill(root, 0, null);
      if (dirty) {
        json = new CallsTable(tables.values());
        dirty = false;
        jsonRev = c.snap.rev;  // this snapshot's: whoever has it has the table
      }
      info.calls = json;
      info.callsRev = jsonRev;
      if (counting) info.counts = counts();
    } catch (Throwable e) {
      InspectCompose.note(c, "compose names: reading the composition failed: " + e);
    }
  }

  private void forget() {
    tables.clear();
    nodeCalls.clear();
    noCall.clear();
    json = null;
    dirty = true;
    scopeGeneration = -1;
    withScopes = false;
  }

  /** The set Compose keeps a host's CompositionData in (R.id.inspection_slot_table_set), or null. */
  static Object slotTables(View host) {
    int id = tagId(host, "inspection_slot_table_set");
    if (id == 0) return null;
    Object tag = host.getTag(id);
    if (tag == null && host.getParent() instanceof View parent) tag = parent.getTag(id);
    return tag;
  }

  private static final HashMap<String, Integer> TAG_IDS = new HashMap<>();

  static int tagId(View v, String name) {
    Integer id = TAG_IDS.get(name);
    if (id == null) {
      android.content.Context c = v.getContext().getApplicationContext();
      id = c == null ? 0 : c.getResources().getIdentifier(name, "id", c.getPackageName());
      if (c != null) TAG_IDS.put(name, id);
    }
    return id;
  }

  private boolean unnamed(InspectTree.N n) {
    if (n.type == InspectTree.COMPOSE && !nodeCalls.containsKey(n.id) && !noCall.contains(n.id)) return true;
    if (n.kids != null) {
      for (InspectTree.N k : n.kids) {
        if (k.type == InspectTree.COMPOSE && unnamed(k)) return true;
      }
    }
    return false;
  }

  /** After a complete walk: the nodes still without a call have none to find. */
  private void remember(InspectTree.N n) {
    if (n.type != InspectTree.COMPOSE) return;
    if (!nodeCalls.containsKey(n.id)) noCall.add(n.id);
    if (n.kids != null) for (InspectTree.N k : n.kids) remember(k);
    if (noCall.size() > 20_000) noCall.clear();
  }

  /**
   * Gives each node its call. A node whose calls are in another composition than its parent node's (a
   * subcomposition: SubcomposeLayout, a lazy list's items) has that composition's outermost call continue at the
   * parent node's call, so that a client can follow `parent` from any call to the root.
   */
  private void fill(InspectTree.N n, int parentCall, Entry parentTop) {
    if (n.type != InspectTree.COMPOSE) return;  // an AndroidView's views: their own Compose hosts fill themselves
    Attr a = nodeCalls.get(n.id);
    int call = parentCall;
    Entry top = parentTop;
    if (a != null) {
      n.call = a.call.id;
      n.name = a.name;
      n.src = a.src;
      call = n.call;
      top = a.top;
      if (parentTop != null && parentTop != a.top && a.top.cross != parentCall) {
        a.top.cross = parentCall;
        dirty = true;
      }
    }
    if (n.kids != null) for (InspectTree.N k : n.kids) fill(k, call, top);
  }

  // ---------------------------------------------------------------------------------------------- the walk

  /** Walks the tables that changed; false when the deadline came first (the rest waits for the next snapshot). */
  private boolean walk(Tooling t, InspectCompose.Api api, Set<?> set, boolean scopes, long deadline) throws Throwable {
    Object[] all;
    try {
      all = set.toArray();
    } catch (RuntimeException e) {
      return false;  // changed under us (a weak set losing entries): the next snapshot
    }
    for (Table table : tables.values()) table.seen = false;
    long now = System.nanoTime();
    boolean complete = true, changed = false;
    for (Object data : all) {
      if (data == null) continue;
      int tableId = tableIds.of(data);
      Table table = tables.get(tableId);
      if (table == null) {
        tables.put(tableId, table = new Table());
        table.data = new java.lang.ref.WeakReference<>(data);
      }
      table.seen = true;
      if (!complete) continue;  // out of time: only marked as still there
      int version = t.version(data);
      boolean fresh = table.stack == null && table.version == version && (version != -1 || now - table.walkedAt < 300_000_000L)
          && !(scopes && !withScopes);
      if (fresh) continue;
      if (table.stack != null && version != -1 && table.walkVersion != version && resume(t, table, data)) {
        // The table changed during its walk (a screen that recomposes every frame would otherwise never be read in
        // slices): the walk goes on from the same group, found again by its place and checked by its identity.
        table.walkVersion = version;
        table.resumed = true;
      } else if (table.stack == null || table.walkVersion != version || version == -1) {
        // From the top: never walked, changed since the last walk, or changed during one beyond finding the place.
        if (table.stack != null) table.restarts++;
        table.stack = new ArrayDeque<>();
        table.newNodes = new HashMap<>();
        table.newKept = new ArrayList<>();
        table.walkVersion = version;
        table.resumed = false;
        if (!(boolean) t.isEmpty.invokeExact(data)) {
          Object groups = t.groups.invokeExact(data);
          table.stack.push(new Frame(((Iterable<?>) groups).iterator(), null, null, null, null));
        }
      }
      // A table that keeps changing faster than its walk gets one walk without the deadline.
      boolean done;
      try {
        done = walk(t, api, table, scopes, table.restarts >= 3 ? Long.MAX_VALUE : deadline);
      } catch (java.util.ConcurrentModificationException e) {
        table.stack = null;  // the table changed between two snapshots of one walk
        done = false;
      }
      if (done) {
        table.nodes = table.newNodes;
        table.kept = table.newKept;
        table.stack = null;
        table.newNodes = null;
        table.newKept = null;
        // A walk that went on through changes is read once more when a node turns out to have no name (twice at
        // most: resumedRounds), since a call added behind it was missed.
        table.version = table.resumed && resumedRounds < 2 ? Integer.MIN_VALUE : version;
        walkResumed |= table.resumed;
        table.resumed = false;
        table.walkedAt = now;
        table.restarts = 0;
        changed = true;
      } else {
        complete = false;
      }
    }
    if (tables.values().removeIf(table -> !table.seen)) changed = true;
    if (changed) {
      nodeCalls.clear();
      for (Table table : tables.values()) nodeCalls.putAll(table.nodes);
      dirty = true;
    }
    return complete;
  }

  private boolean walk(Tooling t, InspectCompose.Api api, Table table, boolean scopes, long deadline) throws Throwable {
    ArrayDeque<Frame> stack = table.stack;
    int steps = 0;
    while (!stack.isEmpty()) {
      Frame f = stack.peek();
      if (!f.groups.hasNext()) {
        stack.pop();
        continue;
      }
      if ((++steps & 63) == 0 && System.nanoTime() > deadline) {
        // What the rest of the walk needs of the groups it holds is read now: a group cannot be asked anything once
        // its table has changed.
        for (Frame x : stack) {
          if (x.parent != null && x.parentIdentity == null) x.parentIdentity = t.identity.invokeExact(x.parent);
          for (Entry e = x.enclosing; e != null && !e.kept && e.group != null; e = e.parent) {
            e.identity = t.identity.invokeExact(e.group);
            e.group = null;
          }
        }
        return false;
      }
      Object g = f.groups.next();
      f.taken++;
      Object info = t.sourceInfo.invokeExact(g);
      Parsed p = info instanceof String s ? parse(s) : null;
      Cursor cursor = p == null ? null : new Cursor(p, f.cursor);
      int line = 0;
      if (p != null && p.call && f.cursor != null) line = f.cursor.nextLine();
      Object scope = scopes && t.scopeClass != null && t.data != null ? scope(t, g) : null;
      Entry e = f.enclosing;
      if ((p != null && p.call && p.name != null) || scope != null) {
        e = new Entry();
        e.parent = f.enclosing;
        e.scope = scope == null ? null : new java.lang.ref.WeakReference<>(scope);
        e.group = g;
        if (p != null && p.call && p.name != null) {
          e.name = p.name;
          e.inline = p.inline;
          if (f.cursor != null && line > 0) {
            e.file = f.cursor.file;
            e.line = line;
            e.pkg = f.cursor.hash;
          }
        } else if (t.key != null) {
          Object key = t.key.invokeExact(g);
          if (key instanceof Integer k) {
            e.key = k;
            e.hasKey = true;
          }
        }
      }
      Object node = t.node.invokeExact(g);
      Entry stop = f.segmentStop;
      if (node != null && api.layoutNode.isInstance(node)) {
        if (e != null) attribute(t, api, table, node, e, f.segmentStop);
        stop = e;
      }
      Object kids = t.groups.invokeExact(g);
      stack.push(new Frame(((Iterable<?>) kids).iterator(), cursor, e, stop, g));
    }
    return true;
  }

  /**
   * Gives a paused walk new iterators at the same place in a table that changed: at each level the same number of
   * groups in, where the group the walk went into must be the one it was (by identity). False when it is not there.
   */
  private boolean resume(Tooling t, Table table, Object data) throws Throwable {
    if ((boolean) t.isEmpty.invokeExact(data)) return false;
    Object last = null;
    boolean top = true;
    for (Iterator<Frame> frames = table.stack.descendingIterator(); frames.hasNext(); top = false) {
      Frame f = frames.next();
      Object groups;
      if (top) {
        groups = t.groups.invokeExact(data);
      } else {
        if (last == null) return false;
        Object identity = t.identity.invokeExact(last);
        if (!java.util.Objects.equals(identity, f.parentIdentity)) return false;
        f.parent = last;
        groups = t.groups.invokeExact(last);
      }
      Iterator<?> it = ((Iterable<?>) groups).iterator();
      last = null;
      for (int k = 0; k < f.taken; k++) {
        if (!it.hasNext()) return false;
        last = it.next();
      }
      f.groups = it;
    }
    return true;
  }

  private Object scope(Tooling t, Object group) throws Throwable {
    Object data = t.data.invokeExact(group);
    for (Object o : (Iterable<?>) data) {
      if (o != null && o.getClass() == t.scopeClass) return o;
    }
    return null;
  }

  private void attribute(Tooling t, InspectCompose.Api api, Table table, Object node, Entry e, Entry segmentStop) throws Throwable {
    Entry top = e;
    for (Entry x = e; x != null; x = x.parent) {
      top = x;
      if (x.kept) continue;
      x.kept = true;
      Object identity = x.group != null ? t.identity.invokeExact(x.group) : x.identity;  // read at a pause
      x.group = null;
      // Held by the entry: the number lasts as long as some entry stands for this group (a re-walk makes its entries
      // before the old ones go).
      x.identity = ids.canonical(identity != null ? identity : x);
      x.id = ids.of(x.identity);
      x.pkg = x.pkg == null ? null : resolved(x.pkg, api.loader);
      table.newKept.add(x);
    }
    // The call a developer would name this node by, among the calls between it and the layout node around it: the
    // innermost one written outside the libraries (Text at Home.kt:120, not the Layout inside BasicText inside it); for
    // a node inside a library's composable, the outermost (the Box in FloatingActionButton.kt, not the node's own
    // ReusableComposeNode).
    Entry outer = null, own = null;
    for (Entry x = e; x != null && x != segmentStop; x = x.parent) {
      if (x.name == null) continue;
      outer = x;
      if (own == null && x.file != null && !library(x.pkg)) own = x;
    }
    Entry pick = own != null ? own : outer;
    String src = pick == null || pick.file == null ? null : pick.file + ":" + pick.line;
    table.newNodes.put(api.id(node), new Attr(e, top, pick, pick == null ? null : pick.name, src));
  }

  private static String resolved(String hash, ClassLoader loader) {
    String name = packageOf(hash, loader);
    return name != null ? name : "#" + hash;
  }

  // ---------------------------------------------------------------------------------------------- output

  /**
   * A host's calls as they were at one snapshot, copied on the main thread (a few fields a call) and written as JSON
   * by whoever sends them first: a screen's table is some hundred KB, which the main thread should not spend a frame on.
   */
  static final class CallsTable {
    private final int[] ids, lines, keys, parents;
    private final byte[] flags;
    private final String[] names, files, pkgs;
    private String json;

    CallsTable(java.util.Collection<Table> tables) {
      int n = 0;
      for (Table table : tables) n += table.kept.size();
      ids = new int[n];
      lines = new int[n];
      keys = new int[n];
      parents = new int[n];
      flags = new byte[n];
      names = new String[n];
      files = new String[n];
      pkgs = new String[n];
      int i = 0;
      for (Table table : tables) {
        for (Entry e : table.kept) {
          ids[i] = e.id;
          lines[i] = e.line;
          keys[i] = e.key;
          parents[i] = e.parent != null ? e.parent.id : e.cross;
          flags[i] = (byte) ((e.inline ? 1 : 0) | (e.hasKey ? 2 : 0) | (e.scope != null ? 4 : 0));
          names[i] = e.name;
          files[i] = e.file;
          pkgs[i] = e.pkg;
          i++;
        }
      }
    }

    synchronized String json() {
      if (json != null) return json;
      JsonOut j = new JsonOut(64 + ids.length * 140);
      j.obj();
      for (int i = 0; i < ids.length; i++) {
        j.key("g" + ids[i]).obj();
        if (names[i] != null) j.kv("name", names[i]);
        if (files[i] != null) j.kv("file", files[i]).kv("line", lines[i]);
        if (pkgs[i] != null) j.kv("pkg", pkgs[i]);
        if ((flags[i] & 1) != 0) j.kv("inline", true);
        if ((flags[i] & 2) != 0) j.kv("key", keys[i]);
        if ((flags[i] & 4) != 0) j.kv("scope", true);
        if (parents[i] != 0) j.kv("parent", "g" + parents[i]);
        j.endObj();
      }
      return json = j.endObj().toString();
    }
  }

  private int[] counts() {
    int n = 0;
    int[] out = new int[96];
    for (Table table : tables.values()) {
      for (Entry e : table.kept) {
        Object scope = e.scope();
        if (scope == null) continue;
        int[] c = InspectCounts.of(scope);
        if (c == null || (c[0] | c[1]) == 0) continue;
        if (n + 3 > out.length) out = java.util.Arrays.copyOf(out, out.length * 2);
        out[n++] = e.id;
        out[n++] = c[0];
        out[n++] = c[1];
      }
    }
    return java.util.Arrays.copyOf(out, n);
  }

  /** `ui node`: the calls around a layout node, outermost first, and the innermost named call's parameters. */
  void details(JsonOut j, View host, InspectCompose.Api api, int nodeId) {
    Attr a = nodeCalls.get(nodeId);
    if (a == null) {
      j.kv("callsNote", Inspect.names || InspectCounts.on()
          ? "no call is known for this node (composed before `ui names on`, or not in a snapshot yet: ask `ui tree` first)"
          : "off: `ui names on`, then `recreate`");
      return;
    }
    ArrayList<Entry> chain = new ArrayList<>();
    for (Entry e = a.call; e != null; e = e.parent) chain.add(e);
    j.key("calls").arr();
    for (int i = chain.size() - 1; i >= 0; i--) {
      Entry e = chain.get(i);
      j.obj().kv("id", "g" + e.id);
      if (e.name != null) j.kv("name", e.name);
      if (e.file != null) j.kv("file", e.file).kv("line", e.line);
      if (e.pkg != null) j.kv("pkg", e.pkg);
      if (e.inline) j.kv("inline", true);
      if (e.hasKey) j.kv("key", e.key);
      Object scope = e.scope();
      int[] c = scope == null ? null : InspectCounts.of(scope);
      if (c != null) j.kv("compositions", c[0]).kv("skips", c[1]);
      j.endObj();
    }
    j.endArr();
    if (a.top.cross != 0) j.kv("callsContinueAt", "g" + a.top.cross);
    if (a.name != null) j.kv("name", a.name);
    if (a.src != null) j.kv("src", a.src);
    InspectParams.write(j, tooling(api.loader), tableOf(a), a);
  }

  private Object tableOf(Attr a) {
    for (Table t : tables.values()) {
      if (t.nodes.containsValue(a)) return t.data.get();
    }
    return null;
  }
}
