package dev.apksim.art;

import dev.apksim.ArtInspector;
import dev.apksim.ArtInspector.Json;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/**
 * Full UI hierarchy inspection (`ui` control commands and `--ui-inspect`), matching `docs/ui-inspection.md`.
 * Gives views stable weak IDs without retaining them, walks Views and Compose LayoutNodes (falling back to
 * accessibility nodes for minified builds), and supports `ui`, `ui rev`, `ui tree`, `ui at`, `ui node`, `ui find`,
 * `ui names`, `ui recompositions`, `ui attributes`, and `ui stats reset`.
 */
final class Inspection {
  private static final int CLICKABLE = 1, LONG_CLICKABLE = 1 << 1, ON_CLICK = 1 << 2, FOCUSABLE = 1 << 3,
      FOCUSED = 1 << 4, DISABLED = 1 << 5, SELECTED = 1 << 6, A11Y = 1 << 7, UNPLACED = 1 << 8,
      INTEROP = 1 << 9, PASSWORD = 1 << 10, WINDOW_FOCUS = 1 << 11, REPORTED = 1 << 12, A11Y_HOST = 1 << 13,
      DETACHED = 1 << 14, BARE = 1 << 15;
  private static final int SEM_MERGE = 1, SEM_CLEAR = 1 << 1, SEM_CLICK = 1 << 2, SEM_LONG_CLICK = 1 << 3,
      SEM_DISABLED = 1 << 4, SEM_FOCUSED = 1 << 5, SEM_PASSWORD = 1 << 6, SEM_HEADING = 1 << 7,
      SEM_EDITABLE = 1 << 8, SEM_SCROLL = 1 << 9, SEM_SEL_TRUE = 1 << 10, SEM_SEL_FALSE = 1 << 11,
      SEM_HIDDEN = 1 << 12;
  private static final byte WINDOW = 0, VIEW = 1, COMPOSE = 2, VIRTUAL = 3;
  private static final int TEXT_LIMIT = 300;
  private static final String NAMES_UNAVAILABLE = "Compose slot-table names are not yet supported on the art engine";
  private static final String COUNTS_UNAVAILABLE = "Compose recomposition counts are not yet supported on the art engine";

  private final WeakHashMap<View, Integer> viewIds = new WeakHashMap<>();
  private final WeakHashMap<Object, Integer> composeFallbackIds = new WeakHashMap<>();
  private int nextViewId;
  private int nextComposeId;

  private long revBumps;
  private long lastRev;
  private int lastFrame = -1;
  private int lastWinHash;

  private long captures;
  private long totalCaptureUs;
  private long lastCaptureUs;
  private long maxCaptureUs;
  private long lastJsonUs;
  private int lastNodeCount;

  private String namesMode = "off";
  private String recompositionsMode = "off";

  private final Map<String, ComposeApi> composeApis = new HashMap<>();

  int viewId(View view) {
    Integer known = viewIds.get(view);
    if (known != null) return known;
    int id = ++nextViewId;
    viewIds.put(view, id);
    return id;
  }

  private int composeFallbackId(Object ln) {
    Integer known = composeFallbackIds.get(ln);
    if (known != null) return known;
    int id = ++nextComposeId;
    composeFallbackIds.put(ln, id);
    return id;
  }

  void configureStartup(Framework app, Set<String> opts) {
    if (opts.contains("attributes")) app.recordAttributes = true;
    if (opts.contains("names")) namesMode = "unavailable";
    if (opts.contains("recompositions")) {
      namesMode = "unavailable";
      recompositionsMode = "unavailable";
    }
    revBumps++;
  }

  long rev(Framework app) {
    int f = app.frames();
    int wh = windowHash(app);
    if (f != lastFrame || wh != lastWinHash) {
      lastFrame = f;
      lastWinHash = wh;
      revBumps++;
    }
    long r = Math.max(lastRev, revBumps);
    lastRev = r;
    return r;
  }

  private static int windowHash(Framework app) {
    int h = app.stack.size();
    Screen top = app.stack.peek();
    if (top != null) h = h * 31 + System.identityHashCode(top) + (top.resumed ? 1 : 0);
    for (Win w : app.windows.all) {
      h = h * 31 + System.identityHashCode(w) + (w.visible ? 1 : 0) + (w.focused ? 2 : 0);
    }
    return h;
  }

  String command(Framework app, String rawArg) throws IOException {
    String trimmed = rawArg == null ? "" : rawArg.strip();
    if (trimmed.isEmpty()) return status(app);
    String[] a = trimmed.split("\\s+");
    return switch (a[0]) {
      case "rev" -> "{\"rev\":" + rev(app) + "}";
      case "stats" -> {
        if (a.length == 2 && a[1].equals("reset")) {
          captures = totalCaptureUs = lastCaptureUs = maxCaptureUs = lastJsonUs = 0;
          lastNodeCount = 0;
          yield "{\"ok\":true}";
        }
        yield "error: usage: ui stats reset";
      }
      case "names" -> {
        if (a.length != 2 || (!a[1].equals("on") && !a[1].equals("off")))
          yield "error: usage: ui names on|off";
        revBumps++;
        if (a[1].equals("off")) {
          namesMode = "off";
          yield "{\"names\":\"off\"}";
        }
        namesMode = "unavailable";
        yield "{\"names\":\"unavailable\",\"note\":" + Json.quote(NAMES_UNAVAILABLE) + "}";
      }
      case "recompositions" -> {
        if (a.length != 2) yield "error: usage: ui recompositions on|off|reset";
        yield switch (a[1]) {
          case "on" -> {
            revBumps++;
            namesMode = "unavailable";
            recompositionsMode = "unavailable";
            yield "{\"recompositions\":\"unavailable\",\"note\":" + Json.quote(COUNTS_UNAVAILABLE) + "}";
          }
          case "off" -> {
            revBumps++;
            recompositionsMode = "off";
            yield "{\"recompositions\":\"off\"}";
          }
          case "reset" -> "{\"recompositions\":" + Json.quote(recompositionsMode) + ",\"reset\":true}";
          default -> "error: usage: ui recompositions on|off|reset";
        };
      }
      case "attributes" -> {
        if (a.length != 2 || (!a[1].equals("on") && !a[1].equals("off")))
          yield "error: usage: ui attributes on|off";
        app.recordAttributes = a[1].equals("on");
        revBumps++;
        yield "{\"attributes\":\"" + a[1] + "\",\"note\":\"views inflated from now on record their XML attributes: `recreate` for the current screen\"}";
      }
      case "tree" -> treeCommand(app, a);
      case "at" -> atCommand(app, a);
      case "node" -> nodeCommand(app, a);
      case "find" -> findCommand(app, a);
      default -> "error: usage: ui [rev | tree [all] [since=REV] [FILE] | at X Y | node ID | find KEY=VALUE... | names on|off | recompositions on|off|reset | attributes on|off | stats reset]";
    };
  }

  private String status(Framework app) {
    Json j = new Json(256);
    long avg = captures == 0 ? 0 : totalCaptureUs / captures;
    j.obj().kv("rev", rev(app))
        .kv("names", namesMode)
        .kv("recompositions", recompositionsMode)
        .kv("attributes", app.recordAttributes ? "on" : "off")
        .key("captures").obj()
        .kv("count", captures)
        .kv("afterAFrame", 0)
        .kv("putOff", 0)
        .kv("lastUs", lastCaptureUs)
        .kv("avgUs", avg)
        .kv("maxUs", maxCaptureUs)
        .kv("lastJsonUs", lastJsonUs)
        .kv("avgWaitUs", 0)
        .kv("nodes", lastNodeCount)
        .endObj().endObj();
    return j.toString();
  }

  private String treeCommand(Framework app, String[] a) throws IOException {
    boolean all = false;
    long since = -1;
    String fileArg = null;
    for (int i = 1; i < a.length; i++) {
      String tok = a[i];
      if (tok.equals("all")) all = true;
      else if (tok.startsWith("since=")) {
        try { since = Long.parseLong(tok.substring(6)); }
        catch (NumberFormatException e) { return "error: usage: ui tree [all] [since=REV] [FILE]"; }
      } else if (fileArg == null) {
        fileArg = tok;
      } else {
        return "error: usage: ui tree [all] [since=REV] [FILE]";
      }
    }
    long r = rev(app);
    if (since >= 0 && since == r) {
      return "{\"rev\":" + r + ",\"unchanged\":true}";
    }
    Snapshot snap = capture(app, all);
    long j0 = System.nanoTime();
    String json = toJson(snap, since);
    lastJsonUs = (System.nanoTime() - j0) / 1000L;
    if (fileArg == null) return json;
    Path target = Path.of(fileArg).toAbsolutePath();
    byte[] bytes = json.getBytes(StandardCharsets.UTF_8);
    Path parent = target.getParent();
    if (parent == null || !Files.isDirectory(parent)) return "error: parent directory does not exist: " + fileArg;
    if (Files.isDirectory(target)) return "error: target is a directory: " + fileArg;
    Path tmp = null;
    try {
      tmp = Files.createTempFile(parent, ".apksim-ui-", ".tmp");
      Files.write(tmp, bytes);
      try { Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE); }
      catch (AtomicMoveNotSupportedException e) { Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING); }
      tmp = null;
    } catch (IOException e) {
      if (tmp != null) try { Files.deleteIfExists(tmp); } catch (IOException ignored) {}
      return "error: cannot write " + fileArg + ": " + e.getMessage();
    }
    Json reply = new Json(160);
    reply.obj().kv("rev", snap.rev).kv("nodes", snap.nodes).kv("bytes", bytes.length).kv("file", fileArg).endObj();
    return reply.toString();
  }

  private String atCommand(Framework app, String[] a) {
    if (a.length != 3) return "error: usage: ui at X Y";
    int x, y;
    try { x = Integer.parseInt(a[1]); y = Integer.parseInt(a[2]); }
    catch (NumberFormatException e) { return "error: usage: ui at X Y"; }
    Snapshot snap = capture(app, false);
    return hit(snap, x, y, 20);
  }

  private String nodeCommand(Framework app, String[] a) {
    if (a.length != 2) return "error: usage: ui node ID";
    String id = a[1];
    long r = rev(app);
    if (id.startsWith("v") && !id.contains(":")) {
      int num = parseInt(id.substring(1));
      if (num <= 0) return "error: no node " + id;
      Widget v = findView(app, num);
      if (v == null) return "error: no node " + id;
      Json j = new Json(2048);
      j.obj().kv("rev", r);
      viewDetails(app, j, v, num);
      return j.endObj().toString();
    }
    if (id.startsWith("c")) {
      int num = parseInt(id.substring(1));
      if (num == Integer.MIN_VALUE) return "error: no node " + id;
      Object[] found = findComposeNode(app, num);
      if (found != null) {
        Json j = new Json(2048);
        j.obj().kv("rev", r);
        composeDetails(app, j, (Widget) found[0], (Obj) found[1], (ComposeApi) found[2], num);
        return j.endObj().toString();
      }
      // Fall back to snapshot (e.g. minified Compose accessibility nodes)
      Snapshot snap = capture(app, true);
      N n = findInSnapshot(snap, id);
      if (n == null) return "error: no node " + id;
      Json j = new Json(512);
      j.obj().kv("rev", r);
      writeNodeFields(j, n, false, -1);
      j.kv("note", "read from accessibility (Compose layout node internals unavailable)");
      return j.endObj().toString();
    }
    if (id.startsWith("v") && id.contains(":")) {
      Snapshot snap = capture(app, true);
      N n = findInSnapshot(snap, id);
      if (n == null) return "error: no node " + id;
      Json j = new Json(512);
      j.obj().kv("rev", r);
      writeNodeFields(j, n, false, -1);
      return j.endObj().toString();
    }
    if (id.startsWith("w")) {
      Snapshot snap = capture(app, true);
      N n = findInSnapshot(snap, id);
      if (n == null) return "error: no node " + id;
      Json j = new Json(512);
      j.obj().kv("rev", r);
      writeNodeFields(j, n, false, -1);
      return j.endObj().toString();
    }
    return "error: no node " + id;
  }

  private String findCommand(Framework app, String[] a) {
    if (a.length < 2) return "error: usage: ui find KEY=VALUE... [limit=N]";
    // Collect Compose testTags by semanticsId so `ui find testTag=...` works even without testTagsAsResourceId.
    Map<Integer, String> composeTags = new HashMap<>();
    Snapshot snap = capture(app, false);
    collectComposeTags(snap, composeTags);
    List<ArtInspector.Node> items = new ArrayList<>();
    for (Win w : app.windows.read()) {
      for (AccessNodes.Node n : Nodes.read(w.root)) {
        View view = Framework.view(n.view());
        String key;
        String testTag = "";
        if (n.provider() == null) {
          key = "v" + viewId(view);
        } else if (isComposeHost(app.vm, view)) {
          key = "c" + n.id();
          testTag = composeTags.getOrDefault(n.id(), "");
          if (testTag.isEmpty() && !n.resource().isEmpty() && !n.resource().contains(":id/")) testTag = n.resource();
        } else {
          key = "v" + viewId(view) + ":" + n.id();
        }
        String res = n.resource();
        if (!res.contains(":id/") && testTag.isEmpty() && !res.isEmpty()) {
          testTag = res;
          res = "";
        }
        List<String> actions = new ArrayList<>();
        if (n.enabled()) {
          if (n.clickable()) actions.add("click");
          if (n.holds()) actions.add("long-click");
          if (n.editable()) actions.add("set-text");
        }
        if (n.scrollable()) actions.add("scroll");
        items.add(new ArtInspector.Node(key, "w", n.type(), n.bounds(),
            n.password() ? "" : n.text(), n.hint(), n.password() ? "" : n.description(),
            res, testTag, n.role(), n.visible(), n.enabled(),
            n.clickable(), n.editable(), n.focused(), n.selected(), actions));
      }
    }
    return ArtInspector.findJson(items, a, 1);
  }

  /** `nodes tree [ids]` matching the Robolectric tab-separated record format so `ui tree` joins cleanly. */
  String nodesTree(Framework app, boolean includeIds) {
    StringBuilder out = new StringBuilder();
    for (Win w : app.windows.read()) {
      List<AccessNodes.Node> list = Nodes.read(w.root);
      for (AccessNodes.Node n : list) {
        View view = Framework.view(n.view());
        int depth = 0;
        for (View p = view.parent; p != null; p = p.parent) depth++;
        if (n.provider() != null) depth++;
        if (out.length() > 0) out.append('\u001e');
        StringBuilder flags = new StringBuilder();
        if (n.clickable()) flags.append('c');
        if (n.editable()) flags.append('e');
        if (n.enabled()) flags.append('E');
        if (n.focused()) flags.append('f');
        if (n.selected()) flags.append('s');
        if (n.scrollable()) flags.append('S');
        if (n.visible()) flags.append('v');
        if (n.checkable()) flags.append(n.checked() ? 'K' : 'k');
        Rectangle b = n.bounds();
        out.append(depth).append('\t')
            .append(sanitizeTab(n.role())).append('\t')
            .append(sanitizeTab(n.resource())).append('\t')
            .append(flags).append('\t')
            .append(b.x).append(',').append(b.y).append(',').append(b.x + b.width).append(',').append(b.y + b.height).append('\t')
            .append(n.password() ? "" : sanitizeTab(n.text())).append('\t')
            .append(n.password() ? "" : sanitizeTab(n.description())).append('\t')
            .append(sanitizeTab(n.hint()));
        if (includeIds) {
          String id = n.provider() == null ? "v" + viewId(view)
              : isComposeHost(app.vm, view) ? "c" + n.id()
              : "v" + viewId(view) + ":" + n.id();
          out.append('\t').append(id);
        }
      }
    }
    return out.toString();
  }

  private static String sanitizeTab(String s) {
    if (s == null || s.isEmpty()) return "";
    return s.replace('\t', ' ').replace('\u001e', ' ').replace('\n', ' ').replace('\r', ' ');
  }

  private static void collectComposeTags(Snapshot snap, Map<Integer, String> out) {
    for (N w : snap.windows) collectComposeTags(w, out);
  }

  private static void collectComposeTags(N n, Map<Integer, String> out) {
    if (n.type == COMPOSE && n.sem != null && n.sem.testTag != null) out.put(n.id, n.sem.testTag);
    if (n.kids != null) for (N k : n.kids) collectComposeTags(k, out);
  }

  // ---- snapshot model ----

  private static final class Sem {
    String testTag, role, text, desc, state, toggle, pane;
    int flags;

    void json(Json j, boolean inner) {
      if (!inner) j.key("semantics");
      j.obj();
      if (testTag != null) j.kv("testTag", testTag);
      if (role != null) j.kv("role", role);
      if (text != null) j.kv("text", text);
      if (desc != null) j.kv("desc", desc);
      if (state != null) j.kv("stateDesc", state);
      if (toggle != null) j.kv("toggle", toggle);
      if (pane != null) j.kv("paneTitle", pane);
      if ((flags & SEM_SEL_TRUE) != 0) j.kv("selected", true);
      if ((flags & SEM_SEL_FALSE) != 0) j.kv("selected", false);
      if ((flags & SEM_CLICK) != 0) j.kv("clickable", true);
      if ((flags & SEM_LONG_CLICK) != 0) j.kv("longClickable", true);
      if ((flags & SEM_DISABLED) != 0) j.kv("enabled", false);
      if ((flags & SEM_FOCUSED) != 0) j.kv("focused", true);
      if ((flags & SEM_EDITABLE) != 0) j.kv("editable", true);
      if ((flags & SEM_PASSWORD) != 0) j.kv("password", true);
      if ((flags & SEM_HEADING) != 0) j.kv("heading", true);
      if ((flags & SEM_SCROLL) != 0) j.kv("scrollable", true);
      if ((flags & SEM_HIDDEN) != 0) j.kv("hidden", true);
      if ((flags & SEM_MERGE) != 0) j.kv("merges", true);
      if ((flags & SEM_CLEAR) != 0) j.kv("clears", true);
      j.endObj();
    }
  }

  private static final class HostInfo {
    String source;
    String note;

    void json(Json j) {
      j.key("compose").obj().kv("source", source);
      if (note != null) j.kv("note", note);
      j.endObj();
    }
  }

  private static final class N {
    byte type;
    int id;
    String cls;
    int l, t, r, b;
    int flags;
    int visibility;
    float alpha = 1, tx, ty, z, elevation, sx = 1, sy = 1, rot;
    String resId, layout, text, desc, hint;
    String title, activity, state;
    int windowType;
    String[] mods;
    Sem sem;
    int hostId;
    HostInfo host;
    ArrayList<N> kids;

    void add(N kid) {
      if (kids == null) kids = new ArrayList<>(4);
      kids.add(kid);
    }

    String key() {
      return type == VIRTUAL ? "v" + hostId + ":" + id
          : (type == WINDOW ? "w" : type == VIEW ? "v" : "c") + id;
    }
  }

  private static final class Snapshot {
    long rev;
    int frame;
    int width, height;
    float density;
    String activity;
    final ArrayList<N> windows = new ArrayList<>();
    int nodes;
    boolean all;
    String names, counts, namesNote, countsNote;
    final ArrayList<String> unavailable = new ArrayList<>();
    final IdentityHashMap<View, Boolean> interop = new IdentityHashMap<>();

    void note(String s) {
      if (s != null && !unavailable.contains(s)) unavailable.add(s);
    }
  }

  // ---- capture ----

  private Snapshot capture(Framework app, boolean all) {
    long t0 = System.nanoTime();
    Snapshot snap = new Snapshot();
    snap.rev = rev(app);
    snap.frame = app.frames();
    snap.width = app.width;
    snap.height = app.height;
    snap.density = app.dpi / 160f;
    Screen top = app.stack.peek();
    snap.activity = top == null ? null : top.name();
    snap.all = all;
    snap.names = namesMode;
    snap.counts = recompositionsMode;
    if (namesMode.equals("unavailable")) snap.namesNote = NAMES_UNAVAILABLE;
    if (recompositionsMode.equals("unavailable")) snap.countsNote = COUNTS_UNAVAILABLE;

    List<Win> reported = app.windows.read();
    for (Win w : app.windows.all) {
      N wn = new N();
      wn.type = WINDOW;
      wn.id = viewId(w.root);
      wn.cls = className(app.vm, w.root);
      wn.l = w.x;
      wn.t = w.y;
      wn.r = w.x + w.width;
      wn.b = w.y + w.height;
      wn.visibility = w.visible ? 0 : 4;
      if (w.focused) wn.flags |= WINDOW_FOCUS;
      if (reported.contains(w)) wn.flags |= REPORTED;
      wn.windowType = w.params.type;
      String title = w.params.title == null ? "" : w.params.title.toString();
      if (!title.isEmpty()) wn.title = title;
      if (w.owner != null) {
        String name = w.owner.name();
        String pkg = app.context.pkg;
        wn.activity = name.startsWith(pkg + ".") ? name.substring(pkg.length()) : name;
        wn.state = w.owner.resumed ? "resumed" : w.owner.started ? "paused" : "stopped";
      }
      snap.nodes++;
      if (w.visible || all) wn.add(captureView(app, w.root, w, snap, w.visible));
      snap.windows.add(wn);
    }

    long us = (System.nanoTime() - t0) / 1000L;
    captures++;
    lastCaptureUs = us;
    totalCaptureUs += us;
    if (us > maxCaptureUs) maxCaptureUs = us;
    lastNodeCount = snap.nodes;
    return snap;
  }

  private N captureView(Framework app, Widget v, Win win, Snapshot snap, boolean a11y) {
    N n = new N();
    n.type = VIEW;
    n.id = viewId(v);
    n.cls = className(app.vm, v);
    snap.nodes++;
    int[] box = screenBounds(v, win);
    n.l = box[0]; n.t = box[1]; n.r = box[2]; n.b = box[3];
    n.visibility = v.visibility;
    boolean vis = a11y && v.visibility == 0;
    int f = vis && v.accessibility != 2 ? A11Y : 0;
    if (v.clickable) f |= CLICKABLE;
    else if (v instanceof Group && v.skipDraw && !v.longClickable && v.backgroundDrawable == null) f |= BARE;
    if (v.longClickable) f |= LONG_CLICKABLE;
    if (v.hasOnClickListeners()) f |= ON_CLICK;
    if (v.focusable) f |= FOCUSABLE;
    if (v.focused) f |= FOCUSED;
    if (!v.enabled) f |= DISABLED;
    if (v.selected) f |= SELECTED;
    n.alpha = v.alphaF;
    n.tx = v.tx;
    n.ty = v.ty;
    n.elevation = v.elev;
    n.z = v.elev + v.tz;
    n.sx = v.scaleXf;
    n.sy = v.scaleYf;
    n.rot = v.rotation;
    n.resId = resIdName(app.vm, v.id);
    n.layout = layoutName(app.vm, v.sourceLayout, false);
    if (v.description != null && !v.description.isEmpty()) n.desc = clip(v.description);
    if (v instanceof Text tv) {
      if (!tv.text.isEmpty()) {
        if (tv.password) { f |= PASSWORD; n.text = "\u2022\u2022\u2022"; }
        else n.text = clip(tv.text);
      }
      if (!tv.hint.isEmpty()) n.hint = clip(tv.hint);
    }
    n.flags = f;

    if (isComposeHost(app.vm, v)) {
      captureComposeHost(app, v, win, n, snap, vis);
      if (v instanceof Group g) {
        for (Widget kid : g.widgets()) {
          if (snap.interop.containsKey(kid) || holdsOnlyInterop(app.vm, kid, snap)) continue;
          n.add(captureView(app, kid, win, snap, vis));
        }
      }
    } else {
      if (v instanceof Group g) {
        List<Widget> kids = g.widgets();
        if (!kids.isEmpty()) {
          n.kids = new ArrayList<>(kids.size());
          for (Widget kid : kids) n.kids.add(captureView(app, kid, win, snap, vis));
        }
      }
      if (vis) captureVirtualProvider(app, v, n, snap);
    }
    return n;
  }

  private boolean holdsOnlyInterop(Vm vm, Widget v, Snapshot snap) {
    if (!(v instanceof Group g) || !className(vm, v).endsWith("AndroidViewsHandler")) return false;
    List<Widget> kids = g.widgets();
    if (kids.isEmpty()) return false;
    for (Widget kid : kids) if (!snap.interop.containsKey(kid)) return false;
    return true;
  }

  private void captureVirtualProvider(Framework app, Widget v, N parent, Snapshot snap) {
    try {
      Object provider = AccessNodes.provider(app.vm, v.peer, v.accessibilityDelegate);
      if (provider == null) return;
      Obj root = (Obj) app.vm.call(provider, "createAccessibilityNodeInfo", "(I)" + AccessNodes.INFO, -1);
      if (root == null) return;
      walkProviderTree(app.vm, provider, root, parent, parent.id, VIRTUAL, snap, new HashSet<>(), true);
    } catch (Throwable e) {
      snap.note("a view: " + className(app.vm, v) + " threw as its accessibility nodes were read (" + e.getMessage() + ")");
    }
  }

  private void walkProviderTree(Vm vm, Object provider, Obj info, N parent, int hostId, byte type,
      Snapshot snap, Set<Integer> seen, boolean a11y) {
    for (Object child : new ArrayList<>(AccessNodes.children(info))) {
      if (!(child instanceof Integer cid) || cid == -1 || !seen.add(cid)) continue;
      Obj cinfo = (Obj) vm.call(provider, "createAccessibilityNodeInfo", "(I)" + AccessNodes.INFO, cid);
      if (cinfo == null) continue;
      N cn = fromAccessInfo(cinfo, cid, hostId, type, a11y);
      parent.add(cn);
      snap.nodes++;
      walkProviderTree(vm, provider, cinfo, cn, hostId, type, snap, seen, a11y);
    }
  }

  private static N fromAccessInfo(Obj info, int cid, int hostId, byte type, boolean a11y) {
    N n = new N();
    n.type = type;
    n.id = cid;
    n.hostId = hostId;
    Rectangle r = (Rectangle) Beans.value(info, "BoundsInScreen", "Landroid/graphics/Rect;");
    if (r != null) { n.l = r.x; n.t = r.y; n.r = r.x + r.width; n.b = r.y + r.height; }
    if (a11y) n.flags |= A11Y;
    Sem s = new Sem();
    n.sem = s;
    String cls = Framework.text(Beans.value(info, "className", "Ljava/lang/CharSequence;"));
    if (!cls.isEmpty() && !cls.equals("android.view.View")) s.role = cls;
    boolean pw = (int) Beans.value(info, "password", "Z") != 0;
    String txt = Framework.text(Beans.value(info, "text", "Ljava/lang/CharSequence;"));
    if (!txt.isEmpty()) s.text = pw ? "\u2022\u2022\u2022" : clip(txt);
    String desc = Framework.text(Beans.value(info, "contentDescription", "Ljava/lang/CharSequence;"));
    if (!desc.isEmpty()) s.desc = clip(desc);
    String state = Framework.text(Beans.value(info, "stateDescription", "Ljava/lang/CharSequence;"));
    if (!state.isEmpty()) s.state = state;
    String res = Framework.text(Beans.value(info, "viewIdResourceName", "Ljava/lang/CharSequence;"));
    if (!res.isEmpty()) s.testTag = res;
    if ((int) Beans.value(info, "clickable", "Z") != 0) s.flags |= SEM_CLICK;
    if ((int) Beans.value(info, "longClickable", "Z") != 0) s.flags |= SEM_LONG_CLICK;
    if ((int) Beans.value(info, "enabled", "Z") == 0) s.flags |= SEM_DISABLED;
    if ((int) Beans.value(info, "focused", "Z") != 0) s.flags |= SEM_FOCUSED;
    if ((int) Beans.value(info, "editable", "Z") != 0) s.flags |= SEM_EDITABLE;
    if (pw) s.flags |= SEM_PASSWORD;
    if ((int) Beans.value(info, "heading", "Z") != 0) s.flags |= SEM_HEADING;
    if ((int) Beans.value(info, "scrollable", "Z") != 0) s.flags |= SEM_SCROLL;
    if ((int) Beans.value(info, "selected", "Z") != 0) s.flags |= SEM_SEL_TRUE;
    if ((int) Beans.value(info, "checkable", "Z") != 0)
      s.toggle = (int) Beans.value(info, "checked", "I") == 1 ? "On" : "Off";
    if (type == VIRTUAL && s.text == null && s.desc == null
        && (s.flags & (SEM_CLICK | SEM_LONG_CLICK | SEM_EDITABLE | SEM_SCROLL)) == 0) {
      n.flags |= BARE;
    }
    return n;
  }

  // ---- Compose structural inspection over ART Vm ----

  private static boolean isComposeHost(Vm vm, View v) {
    String name = className(vm, v);
    return name.equals("androidx.compose.ui.platform.AndroidComposeView")
        || name.endsWith(".AndroidComposeView");
  }

  private static final class ComposeApi {
    String missing;
    int failures;
    DexMethod getRoot;
    DexClass.Field foldedChildren, trackingVector, vecContent, vecSize;
    DexClass.Field isVirtual, semanticsId, isDeactivated, interopHolder, measurePolicy;
    DexMethod getWidth, getHeight, isPlaced, isAttached, getOuterCoordinator, getCoordinates, getZIndex;
    DexMethod getModifierInfo, infoGetModifier, infoGetCoordinates, coordsGetSize;
    DexMethod getSemanticsConfig, cfgMerging, cfgClearing, keyGetName, actionGetLabel;
    DexMethod localBoundingBoxOf;
    DexClass.Field rectLeft, rectTop, rectRight, rectBottom;
    DexMethod coordsPositionInWindow;
    DexClass coordsKt;
    // InspectableValue
    String inspectableType = "Landroidx/compose/ui/platform/InspectableValue;";
    DexMethod nameFallback, valueOverride, inspectableElements, elementName, elementValue;

    ComposeApi(Vm vm, Obj host) {
      try { build(vm, host); }
      catch (Throwable e) { missing = "Compose's classes could not be read: " + e.getMessage(); }
    }

    private void build(Vm vm, Obj host) {
      DexClass hostCls = vm.definition(host.type);
      if (hostCls == null) { missing = "Compose host has no DEX class"; return; }
      getRoot = hostCls.findMethod("getRoot", "()");
      if (getRoot == null || !getRoot.key.descriptor.endsWith("Landroidx/compose/ui/node/LayoutNode;")) {
        missing = "Compose's classes are renamed (a minified build): layout nodes, modifiers and composable names cannot be read";
        return;
      }
      DexClass lnCls = vm.definition("Landroidx/compose/ui/node/LayoutNode;");
      if (lnCls == null) { missing = "LayoutNode class missing"; return; }
      foldedChildren = lnCls.findInstanceField("_foldedChildren");
      if (foldedChildren != null) {
        DexClass vecCls = vm.definition(foldedChildren.type());
        if (vecCls != null) {
          DexClass.Field inner = vecCls.findInstanceField("vector");
          if (inner != null && vecCls.findInstanceField("content") == null) {
            trackingVector = inner;
            vecCls = vm.definition(inner.type());
          }
          if (vecCls != null) {
            vecContent = vecCls.findInstanceField("content");
            vecSize = vecCls.findInstanceField("size");
          }
        }
      }
      if (foldedChildren == null || vecContent == null || vecSize == null) {
        missing = "this Compose keeps a layout node's children in a way apksim does not know";
        return;
      }
      isVirtual = lnCls.findInstanceField("isVirtual");
      semanticsId = lnCls.findInstanceField("semanticsId");
      isDeactivated = lnCls.findInstanceField("isDeactivated");
      interopHolder = lnCls.findInstanceField("interopViewFactoryHolder");
      measurePolicy = lnCls.findInstanceField("measurePolicy");
      getWidth = lnCls.findMethod("getWidth", "()");
      getHeight = lnCls.findMethod("getHeight", "()");
      isPlaced = lnCls.findMethod("isPlaced", "()");
      isAttached = lnCls.findMethod("isAttached", "()");
      getOuterCoordinator = lnCls.findMethod("getOuterCoordinator", "()");
      getCoordinates = lnCls.findMethod("getCoordinates", "()");
      if (getOuterCoordinator == null) getOuterCoordinator = getCoordinates;
      getZIndex = lnCls.findMethod("getZIndex", "()");
      if (getWidth == null || getHeight == null || getOuterCoordinator == null) {
        missing = "this Compose's LayoutNode has no size or coordinates apksim can read";
        return;
      }
      DexClass coordsCls = vm.definition("Landroidx/compose/ui/layout/LayoutCoordinates;");
      if (coordsCls != null) {
        localBoundingBoxOf = coordsCls.findMethod("localBoundingBoxOf", "(Landroidx/compose/ui/layout/LayoutCoordinates;Z)");
        coordsGetSize = coordsCls.findMethod("getSize", "()");
      }
      DexClass rectCls = vm.definition("Landroidx/compose/ui/geometry/Rect;");
      if (rectCls != null) {
        rectLeft = rectCls.findInstanceField("left");
        rectTop = rectCls.findInstanceField("top");
        rectRight = rectCls.findInstanceField("right");
        rectBottom = rectCls.findInstanceField("bottom");
      }
      coordsKt = vm.definition("Landroidx/compose/ui/layout/LayoutCoordinatesKt;");
      if (coordsKt != null) {
        coordsPositionInWindow = coordsKt.declared(vm.key("positionInWindow", "(Landroidx/compose/ui/layout/LayoutCoordinates;)J"));
      }
      getModifierInfo = lnCls.findMethod("getModifierInfo", "()");
      DexClass miCls = vm.definition("Landroidx/compose/ui/layout/ModifierInfo;");
      if (miCls != null) {
        infoGetModifier = miCls.findMethod("getModifier", "()");
        infoGetCoordinates = miCls.findMethod("getCoordinates", "()");
      }
      getSemanticsConfig = lnCls.findMethod("getSemanticsConfiguration", "()");
      if (getSemanticsConfig == null) getSemanticsConfig = lnCls.findMethod("getCollapsedSemantics", "()");
      DexClass scCls = vm.definition("Landroidx/compose/ui/semantics/SemanticsConfiguration;");
      if (scCls != null) {
        cfgMerging = scCls.findMethod("isMergingSemanticsOfDescendants", "()");
        cfgClearing = scCls.findMethod("isClearingSemantics", "()");
      }
      DexClass keyCls = vm.definition("Landroidx/compose/ui/semantics/SemanticsPropertyKey;");
      if (keyCls != null) keyGetName = keyCls.findMethod("getName", "()");
      DexClass actCls = vm.definition("Landroidx/compose/ui/semantics/AccessibilityAction;");
      if (actCls != null) actionGetLabel = actCls.findMethod("getLabel", "()");
      DexClass inspCls = vm.definition(inspectableType);
      if (inspCls != null) {
        nameFallback = inspCls.findMethod("getNameFallback", "()");
        valueOverride = inspCls.findMethod("getValueOverride", "()");
        inspectableElements = inspCls.findMethod("getInspectableElements", "()");
      }
      DexClass velCls = vm.definition("Landroidx/compose/ui/platform/ValueElement;");
      if (velCls != null) {
        elementName = velCls.findMethod("getName", "()");
        elementValue = velCls.findMethod("getValue", "()");
      }
    }
  }

  private ComposeApi composeApi(Vm vm, Obj host) {
    return composeApis.computeIfAbsent(host.type, unused -> new ComposeApi(vm, host));
  }

  private void captureComposeHost(Framework app, Widget host, Win win, N hostNode, Snapshot snap, boolean a11y) {
    Vm vm = app.vm;
    HostInfo info = new HostInfo();
    hostNode.host = info;
    ComposeApi api = composeApi(vm, host.peer);
    if (api.missing == null) {
      try {
        Object rootObj = invoke(vm, host.peer, api.getRoot);
        if (rootObj instanceof Obj root) {
          int[] hostBox = screenBounds(host, win);
          Object rootCoords = api.getCoordinates != null ? invoke(vm, root, api.getCoordinates) : null;
          N rn = captureLayoutNode(app, api, root, rootCoords, hostBox[0], hostBox[1], win, snap, a11y, false);
          rn.hostId = hostNode.id;
          if ((rn.flags & A11Y) != 0) rn.flags |= A11Y_HOST;
          hostNode.add(rn);
          info.source = "layout";
          api.failures = 0;
          return;
        }
        info.note = "the host has no root layout node";
      } catch (Throwable e) {
        info.note = "reading Compose's layout nodes failed: " + e.getMessage();
        if (++api.failures >= 5) api.missing = info.note;
        hostNode.kids = null;
      }
    }
    info.note = info.note != null ? info.note : api.missing;
    snap.note("compose layout nodes: " + info.note);
    // Fallback: accessibility nodes published by Compose's provider.
    try {
      Object provider = AccessNodes.provider(vm, host.peer, host.accessibilityDelegate);
      if (provider == null) { info.source = "none"; return; }
      Obj rootInfo = (Obj) vm.call(provider, "createAccessibilityNodeInfo", "(I)" + AccessNodes.INFO, -1);
      if (rootInfo == null) { info.source = "none"; return; }
      info.source = "accessibility";
      walkProviderTree(vm, provider, rootInfo, hostNode, hostNode.id, COMPOSE, snap, new HashSet<>(), a11y);
    } catch (Throwable e) {
      info.source = "none";
      info.note = info.note + "; its accessibility nodes threw " + e.getMessage();
    }
  }

  private N captureLayoutNode(Framework app, ComposeApi api, Obj ln, Object rootCoords, int hx, int hy,
      Win win, Snapshot snap, boolean a11y, boolean dead) {
    Vm vm = app.vm;
    N n = new N();
    n.type = COMPOSE;
    n.id = api.semanticsId != null ? readInt(ln, api.semanticsId, 0) : composeFallbackId(ln);
    snap.nodes++;
    int w = toInt(invoke(vm, ln, api.getWidth));
    int h = toInt(invoke(vm, ln, api.getHeight));
    boolean attached = !dead && (api.isAttached == null || toBool(invoke(vm, ln, api.isAttached)));
    boolean placed = api.isPlaced == null || toBool(invoke(vm, ln, api.isPlaced));
    if (attached && api.isDeactivated != null && readBool(ln, api.isDeactivated)) attached = false;
    int f = 0;
    if (attached) {
      Object coords = invoke(vm, ln, api.getOuterCoordinator);
      if (!readComposeBox(vm, api, coords, w, h, rootCoords, hx, hy, win, n)) attached = false;
    }
    dead = !attached;
    if (!attached) { f |= DETACHED; placed = false; }
    if (!placed) f |= UNPLACED;
    if (api.getZIndex != null) n.z = toFloat(invoke(vm, ln, api.getZIndex));
    if (attached && api.getModifierInfo != null && api.infoGetModifier != null) {
      n.mods = readModifierNames(vm, api, ln);
    }
    if (attached && api.getSemanticsConfig != null) {
      Object cfg = invoke(vm, ln, api.getSemanticsConfig);
      if (cfg instanceof Obj cfgObj) {
        n.sem = readSemantics(vm, api, cfgObj);
        if (a11y && placed) f |= A11Y;
      }
    }
    n.flags = f;
    if (api.interopHolder != null) {
      Object holder = readRef(ln, api.interopHolder);
      if (holder instanceof Obj ho && ho.data instanceof Widget hw) {
        snap.interop.put(hw, Boolean.TRUE);
        N vn = captureView(app, hw, win, snap, a11y);
        vn.flags |= INTEROP;
        n.add(vn);
      }
    }
    walkLayoutChildren(app, api, ln, n, rootCoords, hx, hy, win, snap, a11y, dead);
    return n;
  }

  private void walkLayoutChildren(Framework app, ComposeApi api, Obj ln, N into, Object rootCoords, int hx, int hy,
      Win win, Snapshot snap, boolean a11y, boolean dead) {
    Object holder = readRef(ln, api.foldedChildren);
    Object vec = api.trackingVector != null && holder instanceof Obj ho ? readRef(ho, api.trackingVector) : holder;
    if (!(vec instanceof Obj vo)) return;
    int size = readInt(vo, api.vecSize, 0);
    if (size <= 0) return;
    Object raw = readRef(vo, api.vecContent);
    if (!(raw instanceof Object[] content)) return;
    for (int i = 0; i < size && i < content.length; i++) {
      if (!(content[i] instanceof Obj kid)) continue;
      if (api.isVirtual != null && readBool(kid, api.isVirtual)) {
        walkLayoutChildren(app, api, kid, into, rootCoords, hx, hy, win, snap, a11y, dead);
      } else {
        into.add(captureLayoutNode(app, api, kid, rootCoords, hx, hy, win, snap, a11y, dead));
      }
    }
  }

  private boolean readComposeBox(Vm vm, ComposeApi api, Object coords, int w, int h,
      Object rootCoords, int hx, int hy, Win win, N n) {
    if (!(coords instanceof Obj co)) return false;
    try {
      if (rootCoords instanceof Obj rc && api.localBoundingBoxOf != null && api.rectLeft != null) {
        Object rect = invoke(vm, rc, api.localBoundingBoxOf, co, 0);
        if (rect instanceof Obj ro) {
          n.l = hx + Math.round(readFloat(ro, api.rectLeft));
          n.t = hy + Math.round(readFloat(ro, api.rectTop));
          n.r = hx + Math.round(readFloat(ro, api.rectRight));
          n.b = hy + Math.round(readFloat(ro, api.rectBottom));
          return true;
        }
      }
      if (api.coordsPositionInWindow != null) {
        long at = toLong(vm.callStatic(api.coordsKt.type, api.coordsPositionInWindow.key.name, api.coordsPositionInWindow.key.descriptor, co));
        float x = Float.intBitsToFloat((int) (at >> 32));
        float y = Float.intBitsToFloat((int) at);
        n.l = win.x + Math.round(x);
        n.t = win.y + Math.round(y);
        n.r = n.l + w;
        n.b = n.t + h;
        return true;
      }
    } catch (Throwable ignored) {
      return false;
    }
    return false;
  }

  private static List<Object> guestList(Vm vm, Object v) {
    if (v instanceof List<?> l) return new ArrayList<>(l);
    if (v instanceof Obj o) {
      int n = toInt(vm.call(o, "size", "()I"));
      List<Object> out = new ArrayList<>(Math.max(0, n));
      for (int i = 0; i < n; i++) out.add(vm.call(o, "get", "(I)Ljava/lang/Object;", i));
      return out;
    }
    return List.of();
  }

  private static String[] readModifierNames(Vm vm, ComposeApi api, Obj ln) {
    Object list = invoke(vm, ln, api.getModifierInfo);
    List<Object> infos = guestList(vm, list);
    if (infos.isEmpty()) return new String[0];
    String[] out = new String[infos.size()];
    for (int i = 0; i < out.length; i++) {
      Object item = infos.get(i);
      Object m = item instanceof Obj o ? invoke(vm, o, api.infoGetModifier) : null;
      out[i] = m == null ? "?" : simpleClassName(vm, m);
    }
    return out;
  }

  private static Sem readSemantics(Vm vm, ComposeApi api, Obj cfg) {
    Sem s = new Sem();
    if (api.cfgMerging != null && toBool(invoke(vm, cfg, api.cfgMerging))) s.flags |= SEM_MERGE;
    if (api.cfgClearing != null && toBool(invoke(vm, cfg, api.cfgClearing))) s.flags |= SEM_CLEAR;
    Object iter = vm.call(cfg, "iterator", "()Ljava/util/Iterator;");
    if (iter == null) return s;
    while (toBool(vm.call(iter, "hasNext", "()Z"))) {
      Object entry = vm.call(iter, "next", "()Ljava/lang/Object;");
      if (entry == null) continue;
      Object keyObj = vm.call(entry, "getKey", "()Ljava/lang/Object;");
      Object val = vm.call(entry, "getValue", "()Ljava/lang/Object;");
      String key = keyObj instanceof Obj ko && api.keyGetName != null
          ? String.valueOf(invoke(vm, ko, api.keyGetName)) : String.valueOf(keyObj);
      switch (key) {
        case "TestTag" -> s.testTag = guestString(vm, val);
        case "Role" -> s.role = guestString(vm, val);
        case "Text" -> { if (s.text == null) s.text = clip(joinedGuestList(vm, val)); }
        case "EditableText" -> { s.text = clip(guestString(vm, val)); s.flags |= SEM_EDITABLE; }
        case "ContentDescription" -> s.desc = clip(joinedGuestList(vm, val));
        case "StateDescription" -> s.state = guestString(vm, val);
        case "ToggleableState" -> s.toggle = guestString(vm, val);
        case "PaneTitle" -> s.pane = guestString(vm, val);
        case "Selected" -> s.flags |= Boolean.TRUE.equals(val) || Integer.valueOf(1).equals(val) ? SEM_SEL_TRUE : SEM_SEL_FALSE;
        case "Disabled" -> s.flags |= SEM_DISABLED;
        case "Focused" -> { if (Boolean.TRUE.equals(val) || Integer.valueOf(1).equals(val)) s.flags |= SEM_FOCUSED; }
        case "Password" -> s.flags |= SEM_PASSWORD;
        case "Heading" -> s.flags |= SEM_HEADING;
        case "InvisibleToUser", "HideFromAccessibility" -> s.flags |= SEM_HIDDEN;
        case "OnClick" -> s.flags |= SEM_CLICK;
        case "OnLongClick" -> s.flags |= SEM_LONG_CLICK;
        case "ScrollBy", "VerticalScrollAxisRange", "HorizontalScrollAxisRange" -> s.flags |= SEM_SCROLL;
        default -> {}
      }
    }
    if ((s.flags & SEM_PASSWORD) != 0 && s.text != null) s.text = "\u2022\u2022\u2022";
    return s;
  }

  private static String joinedGuestList(Vm vm, Object v) {
    if (v instanceof List<?> l) {
      if (l.size() == 1) return guestString(vm, l.get(0));
      StringBuilder b = new StringBuilder();
      for (Object o : l) b.append(b.length() == 0 ? "" : "\n").append(guestString(vm, o));
      return b.toString();
    }
    return guestString(vm, v);
  }

  private static String guestString(Vm vm, Object v) {
    if (v == null) return "null";
    if (v instanceof CharSequence s) return s.toString();
    if (v instanceof Number || v instanceof Boolean) return v.toString();
    try { return vm.text(v); }
    catch (Throwable e) { return String.valueOf(v); }
  }

  // ---- JSON serialization ----

  private static String toJson(Snapshot s, long since) {
    Json j = new Json(Math.max(4096, s.nodes * 240));
    j.obj();
    j.kv("rev", s.rev).kv("frame", s.frame);
    j.key("display").obj().kv("width", s.width).kv("height", s.height).kv("density", s.density).endObj();
    if (s.activity != null) j.kv("activity", s.activity);
    j.kv("nodes", s.nodes);
    j.key("compose").obj().kv("names", s.names);
    if (s.namesNote != null) j.kv("namesNote", s.namesNote);
    j.kv("recompositions", s.counts);
    if (s.countsNote != null) j.kv("recompositionsNote", s.countsNote);
    j.endObj();
    if (!s.unavailable.isEmpty()) {
      j.key("unavailable").arr();
      for (String u : s.unavailable) j.str(u);
      j.endArr();
    }
    j.key("windows").arr();
    for (N w : s.windows) writeNode(j, w, true, since);
    j.endArr().endObj();
    return j.toString();
  }

  private static void writeNode(Json j, N n, boolean deep, long since) {
    j.obj();
    writeNodeFields(j, n, deep, since);
    j.endObj();
  }

  private static void writeNodeFields(Json j, N n, boolean deep, long since) {
    j.kv("id", n.key());
    j.kv("type", n.type == WINDOW ? "window" : n.type == VIEW ? "view" : n.type == COMPOSE ? "compose" : "virtual");
    if (n.cls != null) j.kv("class", n.cls);
    if (n.resId != null) j.kv("resId", n.resId);
    j.ints("bounds", n.l, n.t, n.r, n.b);
    if (n.type == COMPOSE) {
      if ((n.flags & UNPLACED) != 0) j.kv("placed", false);
      if ((n.flags & DETACHED) != 0) j.kv("attached", false);
    } else if (n.visibility != 0) {
      j.kv("visibility", n.visibility == 4 ? "invisible" : "gone");
    }
    if (n.type == WINDOW) {
      if ((n.flags & WINDOW_FOCUS) != 0) j.kv("focused", true);
      j.kv("windowType", n.windowType);
      if (n.title != null) j.kv("title", n.title);
      if (n.activity != null) j.kv("activity", n.activity);
      if (n.state != null) j.kv("state", n.state);
      if ((n.flags & REPORTED) != 0) j.kv("accessible", true);
    } else {
      if (n.alpha != 1f) j.kv("alpha", n.alpha);
      if (n.tx != 0f || n.ty != 0f) j.floats("translation", n.tx, n.ty);
      if (n.z != 0f) j.kv("z", n.z);
      if (n.elevation != 0f) j.kv("elevation", n.elevation);
      if (n.sx != 1f || n.sy != 1f) j.floats("scale", n.sx, n.sy);
      if (n.rot != 0f) j.kv("rotation", n.rot);
      int f = n.flags;
      if ((f & CLICKABLE) != 0) j.kv("clickable", true);
      if ((f & LONG_CLICKABLE) != 0) j.kv("longClickable", true);
      if ((f & ON_CLICK) != 0) j.kv("onClick", true);
      if ((f & FOCUSABLE) != 0) j.kv("focusable", true);
      if ((f & FOCUSED) != 0) j.kv("focused", true);
      if ((f & DISABLED) != 0) j.kv("enabled", false);
      if ((f & SELECTED) != 0) j.kv("selected", true);
      if ((f & PASSWORD) != 0) j.kv("password", true);
      if ((f & INTEROP) != 0) j.kv("interop", true);
      if (n.text != null) j.kv("text", n.text);
      if (n.hint != null) j.kv("hint", n.hint);
      if (n.desc != null) j.kv("desc", n.desc);
      if (n.layout != null) j.kv("layout", n.layout);
      if (n.type == COMPOSE && n.mods != null && n.mods.length > 0) {
        j.key("modifiers").arr();
        for (String m : n.mods) j.str(m);
        j.endArr();
      }
      if (n.sem != null) n.sem.json(j, false);
      if ((f & A11Y) != 0) j.kv("a11y", (f & A11Y_HOST) != 0 ? "v" + n.hostId : n.key());
      if (n.host != null && deep) n.host.json(j);
    }
    if (deep && n.kids != null) {
      j.key("children").arr();
      for (N k : n.kids) writeNode(j, k, true, since);
      j.endArr();
    }
  }

  // ---- hit testing (`ui at X Y`) ----

  private static String hit(Snapshot s, int x, int y, int limit) {
    ArrayList<N[]> hits = new ArrayList<>();
    ArrayList<N> path = new ArrayList<>();
    for (int i = s.windows.size() - 1; i >= 0; i--) {
      N w = s.windows.get(i);
      if (w.visibility != 0 || !inside(w, x, y)) continue;
      path.add(w);
      int before = hits.size();
      for (N k : drawOrder(w.kids)) hitWalk(k, x, y, path, hits, limit);
      path.remove(path.size() - 1);
      if (hits.size() > before) break;
    }
    Json j = new Json(1024);
    j.obj().kv("rev", s.rev).ints("point", x, y);
    if (hits.isEmpty()) return j.key("id").str(null).endObj().toString();
    int pick = 0;
    for (int i = 0; i < hits.size(); i++) {
      N[] h = hits.get(i);
      if ((h[h.length - 1].flags & BARE) == 0) { pick = i; break; }
    }
    N[] top = hits.remove(pick);
    hits.add(0, top);
    j.kv("id", top[top.length - 1].key());
    j.key("path").arr();
    for (N p : top) j.str(p.key());
    j.endArr();
    j.key("node");
    writeNode(j, top[top.length - 1], false, -1);
    if (hits.size() > 1) {
      j.key("others").arr();
      for (int i = 1; i < hits.size(); i++) {
        N[] h = hits.get(i);
        j.obj().kv("id", h[h.length - 1].key()).key("path").arr();
        for (N p : h) j.str(p.key());
        j.endArr().endObj();
      }
      j.endArr();
    }
    return j.endObj().toString();
  }

  private static boolean inside(N n, int x, int y) { return x >= n.l && x < n.r && y >= n.t && y < n.b; }

  private static void hitWalk(N n, int x, int y, ArrayList<N> path, ArrayList<N[]> hits, int limit) {
    if (hits.size() >= limit) return;
    if (n.type == VIEW && n.visibility != 0) return;
    if (n.type == COMPOSE && (n.flags & (UNPLACED | DETACHED)) != 0) return;
    if (!inside(n, x, y)) return;
    path.add(n);
    int before = hits.size();
    for (N k : drawOrder(n.kids)) hitWalk(k, x, y, path, hits, limit);
    if (hits.size() == before) hits.add(path.toArray(new N[0]));
    path.remove(path.size() - 1);
  }

  private static List<N> drawOrder(ArrayList<N> kids) {
    if (kids == null) return List.of();
    ArrayList<N> out = new ArrayList<>(kids);
    Collections.reverse(out);
    boolean anyZ = false;
    for (N k : out) anyZ |= k.z != 0f;
    if (anyZ) out.sort((p, q) -> Float.compare(q.z, p.z));
    return out;
  }

  private static N findInSnapshot(Snapshot s, String key) {
    for (N w : s.windows) {
      N found = findInNode(w, key);
      if (found != null) return found;
    }
    return null;
  }

  private static N findInNode(N n, String key) {
    if (n.key().equals(key)) return n;
    if (n.kids != null) {
      for (N k : n.kids) {
        N found = findInNode(k, key);
        if (found != null) return found;
      }
    }
    return null;
  }

  // ---- `ui node` details ----

  private Widget findView(Framework app, int id) {
    for (Win w : app.windows.all) {
      Widget found = findView(w.root, id);
      if (found != null) return found;
    }
    return null;
  }

  private Widget findView(Widget v, int id) {
    if (viewId(v) == id) return v;
    if (v instanceof Group g) {
      for (Widget k : g.widgets()) {
        Widget found = findView(k, id);
        if (found != null) return found;
      }
    }
    return null;
  }

  private Object[] findComposeNode(Framework app, int id) {
    for (Win w : app.windows.all) {
      Object[] found = findComposeNode(app.vm, w.root, id);
      if (found != null) return found;
    }
    return null;
  }

  private Object[] findComposeNode(Vm vm, Widget v, int id) {
    if (isComposeHost(vm, v)) {
      ComposeApi api = composeApi(vm, v.peer);
      if (api.missing == null) {
        try {
          Object root = invoke(vm, v.peer, api.getRoot);
          if (root instanceof Obj ro) {
            Obj hit = findLayoutNode(api, ro, id);
            if (hit != null) return new Object[]{v, hit, api};
          }
        } catch (Throwable ignored) {}
      }
    }
    if (v instanceof Group g) {
      for (Widget k : g.widgets()) {
        Object[] found = findComposeNode(vm, k, id);
        if (found != null) return found;
      }
    }
    return null;
  }

  private Obj findLayoutNode(ComposeApi api, Obj ln, int id) {
    int myId = api.semanticsId != null ? readInt(ln, api.semanticsId, 0) : composeFallbackId(ln);
    if (myId == id) return ln;
    Object holder = readRef(ln, api.foldedChildren);
    Object vec = api.trackingVector != null && holder instanceof Obj ho ? readRef(ho, api.trackingVector) : holder;
    if (!(vec instanceof Obj vo)) return null;
    int size = readInt(vo, api.vecSize, 0);
    Object raw = readRef(vo, api.vecContent);
    if (!(raw instanceof Object[] content)) return null;
    for (int i = 0; i < size && i < content.length; i++) {
      if (content[i] instanceof Obj kid) {
        Obj hit = findLayoutNode(api, kid, id);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  private void viewDetails(Framework app, Json j, Widget v, int num) {
    Vm vm = app.vm;
    Win win = v.attachedWin();
    int[] box = screenBounds(v, win);
    j.kv("id", "v" + num).kv("type", "view").kv("class", className(vm, v));
    j.key("classes").arr();
    for (String sup = vm.superType(v.peer.type); sup != null && !sup.equals("Ljava/lang/Object;"); sup = vm.superType(sup)) {
      j.str(vm.binaryName(sup));
    }
    j.endArr();
    String rid = resIdName(vm, v.id);
    if (rid != null) j.kv("resId", rid);
    String layout = layoutName(vm, v.sourceLayout, true);
    if (layout != null) j.kv("layout", layout);
    j.ints("bounds", box[0], box[1], box[2], box[3]);
    j.ints("frame", v.l, v.t, v.r, v.b);
    j.ints("measured", v.measuredWidth, v.measuredHeight);
    j.ints("padding", v.padLeft, v.padTop, v.padRight, v.padBottom);
    j.ints("scroll", v.scrollX, v.scrollY);
    j.ints("minimumSize", v.minimumWidth, v.minimumHeight);
    j.kv("visibility", v.visibility == 0 ? "visible" : v.visibility == 4 ? "invisible" : "gone");
    j.kv("shown", v.isShown());
    j.key("transform").obj()
        .kv("alpha", v.alphaF)
        .floats("translation", v.tx, v.ty, v.tz)
        .floats("scale", v.scaleXf, v.scaleYf)
        .floats("rotation", v.rotX, v.rotY, v.rotation)
        .floats("pivot", v.pivotSet ? v.pivotXf : v.width / 2f, v.pivotSet ? v.pivotYf : v.height / 2f)
        .kv("elevation", v.elev)
        .endObj();
    writeLayoutParams(vm, j, v.lp);
    j.key("background");
    writeDrawable(vm, j, v.backgroundDrawable);
    j.key("foreground");
    writeDrawable(vm, j, v.foregroundDrawable);
    j.key("flags").obj()
        .kv("clickable", v.clickable).kv("longClickable", v.longClickable).kv("onClick", v.hasOnClickListeners())
        .kv("contextClickable", v.contextClickable).kv("focusable", v.focusable).kv("focusableInTouchMode", v.focusInTouch)
        .kv("focused", v.focused).kv("enabled", v.enabled).kv("selected", v.selected).kv("activated", v.activated)
        .kv("pressed", v.pressed).kv("hovered", v.hovered).kv("laidOut", v.laidOut).kv("attached", v.attached)
        .kv("layoutRequested", v.layoutRequested).kv("dirty", v.drawDirty).kv("clipToOutline", v.clipOutline)
        .kv("fitsSystemWindows", v.fitsSystemWindows).kv("hasOverlappingRendering", !v.skipDraw)
        .kv("importantForAccessibility", v.accessibility != 2).kv("keepScreenOn", v.keepScreenOn)
        .kv("layoutDirection", v.getLayoutDirection() == 1 ? "rtl" : "ltr")
        .kv("layerType", v.layerType == 0 ? "none" : v.layerType == 1 ? "software" : "hardware");
    if (v instanceof Group g) {
      j.kv("clipChildren", g.clipChildren).kv("clipToPadding", g.clipPadding).kv("childCount", g.widgets().size());
    }
    j.endObj();
    if (v.description != null && !v.description.isEmpty()) j.kv("desc", v.description);
    if (v.tooltip != null) j.kv("tooltip", Framework.text(v.tooltip));
    if (v.tag != null) j.kv("tag", clip(guestString(vm, v.tag)));
    if (v instanceof Text tv) writeTextDetails(app, j, tv);
    if (v.xmlAttributes != null) {
      j.key("attributes").obj();
      for (Map.Entry<String, String> e : v.xmlAttributes.entrySet()) {
        j.kv(e.getKey(), formatAttrValue(vm, e.getKey(), e.getValue()));
      }
      j.endObj();
    } else if (!app.recordAttributes) {
      j.kv("attributesNote", "not recorded: `ui attributes on`, then `recreate`");
    }
  }

  private static void writeLayoutParams(Vm vm, Json j, Lp lp) {
    j.key("layoutParams");
    if (lp == null) { j.str(null); return; }
    j.obj().kv("class", vm.binaryName(lp.peer.type));
    j.key("width");
    if (lp.width == Lp.MATCH) j.str("match_parent");
    else if (lp.width == Lp.WRAP) j.str("wrap_content");
    else j.num(lp.width);
    j.key("height");
    if (lp.height == Lp.MATCH) j.str("match_parent");
    else if (lp.height == Lp.WRAP) j.str("wrap_content");
    else j.num(lp.height);
    if (lp instanceof Lp.Margin m) j.ints("margins", m.leftMargin, m.topMargin, m.rightMargin, m.bottomMargin);
    if (lp instanceof Lp.Linear lin) {
      j.kv("gravity", gravityName(lin.gravity));
      if (lin.weight != 0f) j.kv("weight", lin.weight);
    } else if (lp instanceof Lp.Frame fl) {
      j.kv("gravity", gravityName(fl.gravity));
    }
    j.endObj();
  }

  private static void writeDrawable(Vm vm, Json j, Obj d) {
    if (d == null) { j.str(null); return; }
    j.obj().kv("class", vm.binaryName(d.type));
    try {
      if (vm.isInstance(d, "Landroid/graphics/drawable/ColorDrawable;")) {
        int col = toInt(vm.call(d, "getColor", "()I"));
        j.kv("color", String.format(Locale.ROOT, "#%08x", col));
      }
      if (d.data instanceof Drawables dr) {
        if (dr.width() > 0 || dr.height() > 0) j.ints("intrinsicSize", dr.width(), dr.height());
        if (dr.alpha != 255) j.kv("alpha", dr.alpha);
      }
    } catch (Throwable ignored) {}
    j.endObj();
  }

  private static void writeTextDetails(Framework app, Json j, Text tv) {
    j.key("text").obj();
    j.kv("text", tv.password ? "\u2022\u2022\u2022" : tv.text);
    if (tv.password) j.kv("password", true);
    if (!tv.hint.isEmpty()) j.kv("hint", tv.hint);
    float px = tv.ink.textSize;
    float scaled = (app.dpi / 160f) * app.fontScale;
    j.kv("sizePx", px).kv("sizeSp", scaled > 0 ? px / scaled : px);
    j.kv("color", String.format(Locale.ROOT, "#%08x", tv.curColor));
    if (!tv.hint.isEmpty()) j.kv("hintColor", String.format(Locale.ROOT, "#%08x", tv.curHint));
    j.kv("gravity", gravityName(tv.gravity));
    j.kv("lines", tv.getLineCount());
    if (tv.maxByLines && tv.maxHeightV != Integer.MAX_VALUE && tv.maxHeightV > 0) j.kv("maxLines", tv.maxHeightV);
    if (tv.cut != null) j.kv("ellipsize", tv.cut.toLowerCase(Locale.ROOT));
    j.kv("lineSpacing", tv.spacingAdd).kv("lineSpacingMultiplier", tv.spacingMultiply);
    j.kv("allCaps", tv.allCaps).kv("selectable", tv.selectable).kv("editable", tv.edit);
    j.endObj();
  }

  private void composeDetails(Framework app, Json j, Widget host, Obj ln, ComposeApi api, int num) {
    Vm vm = app.vm;
    Win win = host.attachedWin();
    int[] hostBox = screenBounds(host, win);
    Object rootObj = invoke(vm, host.peer, api.getRoot);
    Object rootCoords = rootObj instanceof Obj ro && api.getCoordinates != null ? invoke(vm, ro, api.getCoordinates) : null;
    int w = toInt(invoke(vm, ln, api.getWidth));
    int h = toInt(invoke(vm, ln, api.getHeight));
    boolean attached = api.isAttached == null || toBool(invoke(vm, ln, api.isAttached));
    boolean placed = api.isPlaced == null || toBool(invoke(vm, ln, api.isPlaced));
    if (attached && api.isDeactivated != null && readBool(ln, api.isDeactivated)) attached = false;
    N box = new N();
    if (attached) {
      Object coords = invoke(vm, ln, api.getOuterCoordinator);
      if (!readComposeBox(vm, api, coords, w, h, rootCoords, hostBox[0], hostBox[1], win, box)) attached = false;
    }
    j.kv("id", "c" + num).kv("type", "compose");
    j.ints("bounds", box.l, box.t, box.r, box.b);
    j.ints("size", w, h);
    j.kv("placed", placed && attached).kv("attached", attached);
    if (api.getZIndex != null) {
      float z = toFloat(invoke(vm, ln, api.getZIndex));
      if (z != 0f) j.kv("z", z);
    }
    j.kv("host", "v" + viewId(host));
    if (api.measurePolicy != null) {
      Object p = readRef(ln, api.measurePolicy);
      if (p instanceof Obj po) j.kv("measurePolicy", vm.binaryName(po.type));
    }
    j.key("modifiers").arr();
    if (api.getModifierInfo != null && api.infoGetModifier != null) {
      Object list = invoke(vm, ln, api.getModifierInfo);
      for (Object item : guestList(vm, list)) {
        Object m = item instanceof Obj o ? invoke(vm, o, api.infoGetModifier) : null;
        int[] mb = null;
        if (attached && item instanceof Obj o && api.infoGetCoordinates != null && api.coordsGetSize != null) {
          Object mc = invoke(vm, o, api.infoGetCoordinates);
          if (mc instanceof Obj mco) {
            long sz = toLong(invoke(vm, mco, api.coordsGetSize));
            N tmp = new N();
            if (readComposeBox(vm, api, mco, (int) (sz >> 32), (int) sz, rootCoords, hostBox[0], hostBox[1], win, tmp)) {
              mb = new int[]{tmp.l, tmp.t, tmp.r, tmp.b};
            }
          }
        }
        writeModifier(vm, api, j, m, mb);
      }
    }
    j.endArr();
    if (attached && api.getSemanticsConfig != null) {
      Object cfg = invoke(vm, ln, api.getSemanticsConfig);
      if (cfg instanceof Obj cfgObj) {
        Sem sem = readSemantics(vm, api, cfgObj);
        j.key("semantics");
        sem.json(j, true);
        j.key("semanticsProperties").obj();
        Object iter = vm.call(cfgObj, "iterator", "()Ljava/util/Iterator;");
        while (iter != null && toBool(vm.call(iter, "hasNext", "()Z"))) {
          Object entry = vm.call(iter, "next", "()Ljava/lang/Object;");
          if (entry == null) continue;
          Object keyObj = vm.call(entry, "getKey", "()Ljava/lang/Object;");
          Object val = vm.call(entry, "getValue", "()Ljava/lang/Object;");
          String key = (keyObj instanceof Obj ko && api.keyGetName != null
              ? String.valueOf(invoke(vm, ko, api.keyGetName)) : String.valueOf(keyObj)).replace("\"", "'");
          if (key.equals("Password") || ((sem.flags & SEM_PASSWORD) != 0
              && (key.equals("Text") || key.equals("EditableText") || key.equals("InputText")))) {
            j.kv(key, "\u2022\u2022\u2022");
          } else if (val instanceof Obj vo && api.actionGetLabel != null
              && vm.binaryName(vo.type).endsWith("AccessibilityAction")) {
            Object label = invoke(vm, vo, api.actionGetLabel);
            j.kv(key, label == null ? "action" : "action: " + guestString(vm, label));
          } else {
            j.kv(key, clip(guestString(vm, val)));
          }
        }
        j.endObj();
      }
    }
    j.kv("callsNote", NAMES_UNAVAILABLE);
  }

  private static void writeModifier(Vm vm, ComposeApi api, Json j, Object m, int[] bounds) {
    j.obj();
    if (m == null) { j.kv("name", "?").endObj(); return; }
    j.kv("name", simpleClassName(vm, m)).kv("class", m instanceof Obj o ? vm.binaryName(o.type) : m.getClass().getName());
    if (bounds != null) j.ints("bounds", bounds);
    if (m instanceof Obj mo && api.nameFallback != null && vm.isInstance(mo, api.inspectableType)) {
      try {
        Object fb = invoke(vm, mo, api.nameFallback);
        if (fb != null) j.kv("inspectorName", guestString(vm, fb));
        Object vo = api.valueOverride != null ? invoke(vm, mo, api.valueOverride) : null;
        if (vo != null) j.kv("value", clip(guestString(vm, vo)));
        Object els = api.inspectableElements != null ? invoke(vm, mo, api.inspectableElements) : null;
        if (els != null && api.elementName != null && api.elementValue != null) {
          Object it = vm.call(els, "iterator", "()Ljava/util/Iterator;");
          boolean any = false;
          while (it != null && toBool(vm.call(it, "hasNext", "()Z"))) {
            Object el = vm.call(it, "next", "()Ljava/lang/Object;");
            if (!(el instanceof Obj eo)) continue;
            if (!any) { j.key("values").obj(); any = true; }
            String en = String.valueOf(invoke(vm, eo, api.elementName)).replace("\"", "'");
            Object ev = invoke(vm, eo, api.elementValue);
            j.kv(en, clip(guestString(vm, ev)));
          }
          if (any) j.endObj();
        }
      } catch (Throwable e) {
        j.kv("valuesNote", "unavailable: " + e.getMessage());
      }
    }
    j.endObj();
  }

  // ---- helpers ----

  private static int[] screenBounds(Widget v, Win win) {
    int[] at = new int[2];
    v.getLocationInWindow(at);
    int wx = win == null ? 0 : win.x;
    int wy = win == null ? 0 : win.y;
    return new int[]{wx + at[0], wy + at[1], wx + at[0] + v.width, wy + at[1] + v.height};
  }

  private static String className(Vm vm, View v) {
    if (v instanceof PhoneWindow.Decor) return "com.android.internal.policy.DecorView";
    return vm.binaryName(v.peer.type);
  }

  private static String simpleClassName(Vm vm, Object o) {
    String name = o instanceof Obj obj ? vm.binaryName(obj.type) : o.getClass().getName();
    int dot = name.lastIndexOf('.');
    return dot < 0 ? name : name.substring(dot + 1);
  }

  private static String resIdName(Vm vm, int id) {
    if (id == -1) return null;
    if (id >>> 24 != 0 && (id & 0xff0000) != 0) {
      String entry = vm.resources.entryName(id);
      if (entry != null) {
        String pkg = (id >>> 24) == 1 ? "android" : vm.framework.context.pkg;
        return pkg + ":id/" + entry;
      }
    }
    return "0x" + Integer.toHexString(id);
  }

  private static String layoutName(Vm vm, int id, boolean full) {
    if (id == 0) return null;
    if (id >>> 24 != 0 && (id & 0xff0000) != 0) {
      String entry = vm.resources.entryName(id);
      if (entry != null) {
        if (!full) return entry;
        String pkg = (id >>> 24) == 1 ? "android" : vm.framework.context.pkg;
        return pkg + ":layout/" + entry;
      }
    }
    return "0x" + Integer.toHexString(id);
  }

  private static String formatAttrValue(Vm vm, String name, String value) {
    if (value == null) return "";
    if (value.startsWith("@") && value.length() > 1) {
      try {
        int id = Integer.parseInt(value.substring(1));
        if (id == 0) return "@null";
        String entry = vm.resources.entryName(id);
        if (entry != null) {
          String pkg = (id >>> 24) == 1 ? "android" : vm.framework.context.pkg;
          return "@" + pkg + ":id/" + entry;
        }
      } catch (NumberFormatException ignored) {}
    }
    if (name.equals("layout_width") || name.equals("layout_height")) {
      if (value.equals("-1")) return "match_parent";
      if (value.equals("-2")) return "wrap_content";
    }
    return value;
  }

  private static String gravityName(int g) {
    if (g == -1 || g == 0) return "none";
    StringBuilder b = new StringBuilder();
    int h = g & 0x00800007;
    int v = g & 0x00000070;
    if ((h & 0x07) == 0x07) b.append("fill_horizontal|");
    else if ((h & 0x00800003) == 0x00800003) b.append("start|");
    else if ((h & 0x00800005) == 0x00800005) b.append("end|");
    else if ((h & 0x03) == 0x03) b.append("left|");
    else if ((h & 0x05) == 0x05) b.append("right|");
    else if ((h & 0x01) != 0) b.append("center_horizontal|");
    if ((v & 0x70) == 0x70) b.append("fill_vertical|");
    else if ((v & 0x30) == 0x30) b.append("top|");
    else if ((v & 0x50) == 0x50) b.append("bottom|");
    else if ((v & 0x10) != 0) b.append("center_vertical|");
    if (b.length() == 0) return "0x" + Integer.toHexString(g);
    b.setLength(b.length() - 1);
    return b.toString();
  }

  private static String clip(String s) {
    return s.length() <= TEXT_LIMIT ? s : s.substring(0, TEXT_LIMIT) + "\u2026";
  }

  private static int parseInt(String s) {
    try { return Integer.parseInt(s); }
    catch (NumberFormatException e) { return Integer.MIN_VALUE; }
  }

  private static Object invoke(Vm vm, Obj target, DexMethod m, Object... args) {
    return vm.call(target, m.key.name, m.key.descriptor, args);
  }

  private static Object readRef(Obj obj, DexClass.Field f) {
    return obj instanceof Inst inst && f != null && Vm.reference(f.type()) ? inst.refs[f.slot()] : null;
  }

  private static int readInt(Obj obj, DexClass.Field f, int fallback) {
    return obj instanceof Inst inst && f != null && !Vm.reference(f.type()) ? (int) inst.prims[f.slot()] : fallback;
  }

  private static boolean readBool(Obj obj, DexClass.Field f) {
    return obj instanceof Inst inst && f != null && !Vm.reference(f.type()) && inst.prims[f.slot()] != 0;
  }

  private static float readFloat(Obj obj, DexClass.Field f) {
    return obj instanceof Inst inst && f != null && !Vm.reference(f.type())
        ? Float.intBitsToFloat((int) inst.prims[f.slot()]) : 0f;
  }

  private static int toInt(Object v) { return v instanceof Number n ? n.intValue() : 0; }
  private static long toLong(Object v) { return v instanceof Number n ? n.longValue() : 0L; }
  private static float toFloat(Object v) { return v instanceof Number n ? n.floatValue() : 0f; }
  private static boolean toBool(Object v) { return v instanceof Boolean b ? b : v instanceof Number n && n.intValue() != 0; }
}
