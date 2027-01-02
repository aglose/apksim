package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtInspector.Json;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.awt.Color;
import java.awt.Font;
import java.awt.FontMetrics;
import java.awt.GradientPaint;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.TimeZone;

/**
 * Host-rendered launcher surface for {@code --launcher} in the ART engine:
 * <ul>
 *   <li>On Wear OS ({@code --device watch} / {@code --device-kind watch}): watch face (clock, bound {@code WallpaperService},
 *       or Watch Face Format APK via {@link ArtWearWatchFaces}), app list with live binary-decoded {@link ArtWearOngoing}
 *       activities, notifications stream with detail view and inline {@code RemoteInput} replies, live AIDL/plugin tiles
 *       carousel ({@link ArtWearTiles}), and watch face picker.</li>
 *   <li>On phones and larger profiles: clean home screen with clock, app launcher icon(s), manifest/dynamic/pinned shortcuts
 *       from {@code ShortcutManager}, and notifications.</li>
 * </ul>
 * Nothing is allocated or rendered until {@code --launcher} is enabled. The app's activities stay stopped behind this surface
 * ({@link Behind#away}), so guest lifecycle callbacks and {@code dumpsys} see no synthetic activity.
 */
final class ArtLauncher {
  // Watch screens
  static final String FACE = "face";
  static final String APPS = "apps";
  static final String NOTIFICATIONS = "notifications";
  static final String TILES = "tiles";
  static final String FACES = "faces";
  // Phone screens
  static final String HOME = "home";
  static final String SHORTCUTS = "shortcuts";
  static final String WIDGETS = "widgets";

  private final Framework fw;
  private final Vm vm;
  private boolean enabled;
  private boolean shown;
  private String screen = HOME;
  private int scrollY;
  private int savedListScrollY;

  // Notification detail / inline reply state
  private String openNotifKey;
  private int replyActionIndex = -1;
  private String replyInputKey;
  private String replyLabel;
  private final StringBuilder replyDraft = new StringBuilder();

  // Pointer gesture tracking for `touch down/move/up`
  private boolean pointerDown;
  private float downX, downY;
  private long downAtMs;

  // Last laid-out items (recomputed lazily on render / nodes / input)
  private final List<Item> items = new ArrayList<>();
  private int contentHeight;

  static final class Item {
    final int x1, y1, x2, y2;
    final String text;
    final String desc;
    final boolean clickable;
    final boolean editable;
    final boolean selected;
    final boolean scrollable;
    final Runnable onTap;
    final Runnable onLongPress;

    Item(int x1, int y1, int x2, int y2, String text, String desc, boolean clickable,
         boolean editable, boolean selected, boolean scrollable, Runnable onTap, Runnable onLongPress) {
      this.x1 = x1;
      this.y1 = y1;
      this.x2 = x2;
      this.y2 = y2;
      this.text = text == null ? "" : text;
      this.desc = desc == null ? "" : desc;
      this.clickable = clickable;
      this.editable = editable;
      this.selected = selected;
      this.scrollable = scrollable;
      this.onTap = onTap;
      this.onLongPress = onLongPress;
    }

    boolean contains(float x, float y) {
      return x >= x1 && x <= x2 && y >= y1 && y <= y2;
    }
  }

  ArtLauncher(Framework fw) {
    this.fw = fw;
    this.vm = fw.vm;
  }

  void enable() {
    enabled = true;
    screen = defaultScreen();
  }

  boolean enabled() { return enabled; }

  boolean isShown() { return enabled && shown && !fw.behind.locked; }

  boolean watch() { return fw.profile != null && fw.profile.watch(); }

  String defaultScreen() { return watch() ? FACE : HOME; }

  String screen() { return screen; }

  int activeNotificationCount() { return activeNotifications().size(); }

  /** Starts the session directly on the home/watch face screen before any activity is launched. */
  void startAtHome() {
    if (!enabled) return;
    fw.behind.away = true;
    fw.behind.unlock();
    show(defaultScreen());
  }

  /** Called by {@link Behind#leave(boolean)} when the user or app leaves to the launcher. */
  void enter(boolean userLeaving) {
    if (!enabled) return;
    ArtWearTiles tiles = ArtWearTiles.of(vm);
    if (!userLeaving && tiles.startedFrom != null && watch() && tiles.carousel().contains(tiles.startedFrom)) {
      String tile = tiles.startedFrom;
      tiles.startedFrom = null;
      tiles.open(tile, -1);
      show(TILES);
      return;
    }
    tiles.startedFrom = null;
    show(defaultScreen());
  }

  void showDefault() {
    if (!enabled) return;
    fw.behind.away = true;
    fw.behind.unlock();
    show(defaultScreen());
  }

  void hideForLock() {
    if (!shown) return;
    if (watch() && FACE.equals(screen)) ArtWearWatchFaces.of(vm).setVisible(false);
    if (watch() && TILES.equals(screen)) ArtWearTiles.of(vm).closeActive();
    shown = false;
    fw.dirty = true;
  }

  void leave() {
    if (!shown) return;
    if (watch() && FACE.equals(screen)) ArtWearWatchFaces.of(vm).setVisible(false);
    if (watch() && TILES.equals(screen)) ArtWearTiles.of(vm).closeActive();
    shown = false;
    openNotifKey = null;
    replyActionIndex = -1;
    replyDraft.setLength(0);
    fw.dirty = true;
  }

  void restarted() {
    ArtWearWatchFaces.of(vm).restarted();
    ArtWearTiles.of(vm).closeActive();
    ArtWearTiles.of(vm).startedFrom = null;
    openNotifKey = null;
    replyActionIndex = -1;
    replyDraft.setLength(0);
  }

  void deviceChanged() {
    if (!enabled || !shown) return;
    if (watch() && (HOME.equals(screen) || SHORTCUTS.equals(screen) || WIDGETS.equals(screen))) show(FACE);
    else if (!watch() && (FACE.equals(screen) || APPS.equals(screen) || TILES.equals(screen) || FACES.equals(screen))) show(HOME);
    else fw.dirty = true;
  }

  void show(String target) {
    if (!enabled) return;
    String prev = screen;
    if (watch() && TILES.equals(prev) && !TILES.equals(target)) {
      ArtWearTiles.of(vm).closeActive();
    }
    if (watch() && FACE.equals(prev) && !FACE.equals(target)) {
      ArtWearWatchFaces.of(vm).setVisible(false);
    }
    screen = target;
    shown = true;
    if (!NOTIFICATIONS.equals(target)) {
      openNotifKey = null;
      replyActionIndex = -1;
      replyDraft.setLength(0);
    }
    scrollY = 0;
    if (watch() && TILES.equals(target)) {
      ArtWearTiles tiles = ArtWearTiles.of(vm);
      if (tiles.currentName() == null) tiles.openForLauncher();
    }
    if (watch() && FACE.equals(target)) {
      ArtWearWatchFaces.of(vm).setVisible(true);
    }
    fw.dirty = true;
  }

  // ---- Control commands ----

  /**
   * Handles {@code launcher [status|face|apps|notifications|tiles|faces|home|shortcuts|widgets]}, and as the default engine
   * {@code launcher list|open N|COMPONENT|LABEL} and, on a phone, {@code launcher info|shortcut ID}.
   */
  String launcherCommand(String arg) {
    String trimmed = arg.trim();
    String to = trimmed.isEmpty() ? "status" : trimmed;
    if (!enabled) return "error: no launcher (start with --launcher)";
    if (to.equals("status")) {
      if (fw.behind.locked && fw.behind.away) return "lock";
      if (!shown) return fw.behind.away ? "home" : "app";
      return screen;
    }
    if (to.equals("list")) return listed();
    if (to.equals("info") && !watch()) return info();
    if (to.startsWith("open ")) return openListed(to.substring(5).trim());
    if (to.startsWith("shortcut ") && !watch()) return openShortcut(to.substring(9).trim());
    boolean valid = watch()
        ? List.of(FACE, APPS, NOTIFICATIONS, TILES, FACES).contains(to)
        : List.of(HOME, SHORTCUTS, WIDGETS, NOTIFICATIONS).contains(to);
    if (!valid) {
      return watch()
          ? "error: usage: launcher [status|face|apps|notifications|tiles|faces|list|open N|COMPONENT|LABEL]"
          : "error: usage: launcher [status|home|shortcuts|widgets|notifications|list|info|open N|COMPONENT|LABEL|shortcut ID]";
    }
    if (fw.behind.locked) return "error: behind the lock screen";
    if (!fw.behind.away) fw.behind.leave(true);
    if (NOTIFICATIONS.equals(to) && NOTIFICATIONS.equals(screen) && openNotifKey != null) {
      openNotifKey = null;
      replyActionIndex = -1;
      replyDraft.setLength(0);
      scrollY = savedListScrollY;
      fw.dirty = true;
      return "ok";
    }
    show(to);
    return "ok";
  }

  private String component(String name) {
    String pkg = fw.manifest.packageName();
    return pkg + "/" + (name.startsWith(pkg + ".") ? name.substring(pkg.length()) : name);
  }

  /** The app's entries, numbered as {@link #openListed} takes them. */
  private String listed() {
    StringBuilder out = new StringBuilder();
    int i = 0;
    for (LauncherApp app : launcherActivities()) {
      out.append(out.isEmpty() ? "" : " ; ").append(++i).append(": ").append(component(app.name)).append(" \"").append(app.label).append('"');
    }
    return out.isEmpty() ? "none" : out.toString();
  }

  /** By its number, its component or class, or its label. */
  private LauncherApp find(String which) {
    String cls = which.startsWith(fw.manifest.packageName() + "/") ? which.substring(which.indexOf('/') + 1) : which;
    LauncherApp named = null, labelled = null;
    int i = 0, simple = 0;
    for (LauncherApp app : launcherActivities()) {
      if (which.equals(String.valueOf(++i)) || app.name.equals(cls)
          || cls.startsWith(".") && app.name.equals(fw.manifest.packageName() + cls)) return app;
      if (app.name.endsWith("." + cls) && simple++ == 0) named = app;
      if (labelled == null && which.equalsIgnoreCase(app.label)) labelled = app;
    }
    return simple == 1 ? named : labelled;
  }

  private String openListed(String which) {
    LauncherApp app = find(which);
    if (app == null) return "error: no such app in the list (launcher list)";
    if (fw.behind.locked) return "error: behind the lock screen";
    if (!fw.behind.away) fw.behind.leave(true);
    if (watch() && !APPS.equals(screen)) show(APPS);  // not from a tile, which Back would lead to
    launchFromLauncher(app.info);
    return "ok";
  }

  private String openShortcut(String id) {
    for (ShortcutEntry s : allShortcuts()) {
      if (!s.id.equals(id)) continue;
      if (!s.enabled) return "error: the shortcut " + id + " is disabled";
      if (fw.behind.locked) return "error: behind the lock screen";
      if (!fw.behind.away) fw.behind.leave(true);
      String failed = launchShortcut(s);
      return failed == null ? "ok" : "error: " + failed;
    }
    return "error: no shortcut " + id + " (launcher info)";
  }

  /** What is there, as one line of JSON, as the default engine has it: bounds are those of what the screen shows now. */
  private String info() {
    boolean here = isShown();
    if (here) layout();
    Json j = new Json(512);
    j.obj().key("screen").str(fw.behind.locked && fw.behind.away ? "lock" : here ? screen : fw.behind.away ? HOME : "app").key("apps").arr();
    for (LauncherApp app : launcherActivities()) {
      j.obj().key("component").str(component(app.name)).key("label").str(app.label);
      bounds(j, here && HOME.equals(screen) ? app.name : null);
      j.endObj();
    }
    j.endArr().key("shortcuts").arr();
    for (ShortcutEntry s : allShortcuts()) {
      j.obj().key("id").str(s.id).key("label").str(s.label);
      if (!s.longLabel.isEmpty()) j.key("longLabel").str(s.longLabel);
      if (!s.activity.isEmpty()) j.key("activity").str(component(s.activity));
      j.key("enabled").bool(s.enabled).key("pinned").bool(s.pinned);
      bounds(j, here && SHORTCUTS.equals(screen) ? s.id : null);
      j.endObj();
    }
    return j.endArr().endObj().toString();
  }

  private void bounds(Json j, String desc) {
    if (desc == null) return;
    for (Item item : items) {
      if (!item.clickable || !item.desc.equals(desc)) continue;
      j.ints("bounds", item.x1, item.y1, item.x2, item.y2);
      return;
    }
  }

  /** Handles {@code key HOME} and {@code key STEM_PRIMARY} when {@code --launcher} is enabled. */
  boolean handleSystemKey(int code) {
    if (!enabled || fw.behind.locked && fw.behind.away) return false;
    if (code == 3) { // KEYCODE_HOME
      if (!fw.behind.away) fw.behind.leave(true);
      else show(defaultScreen());
      return true;
    }
    if (code == 264 && watch()) { // KEYCODE_STEM_PRIMARY (watch crown button)
      if (!fw.behind.away) fw.behind.leave(true);
      else if (FACE.equals(screen)) show(APPS);
      else show(FACE);
      return true;
    }
    return false;
  }

  /** Handles {@code notifications [clear|dismiss N|open N|action N M|reply N M TEXT|ongoing [N]]}. */
  String notificationsCommand(String arg) {
    String trimmed = arg.trim();
    List<NotifEntry> list = activeNotifications();
    if (trimmed.isEmpty()) {
      if (list.isEmpty()) return "none";
      StringBuilder sb = new StringBuilder();
      for (int i = 0; i < list.size(); i++) {
        if (i > 0) sb.append("; ");
        NotifEntry n = list.get(i);
        sb.append(i + 1).append(": ").append(n.title.isEmpty() ? "(untitled)" : n.title);
        if (!n.text.isEmpty()) sb.append(" — ").append(n.text);
      }
      return sb.toString();
    }
    String[] parts = trimmed.split("\\s+", 4);
    switch (parts[0]) {
      case "clear" -> {
        clearAllNotifications();
        fw.dirty = true;
        return "ok";
      }
      case "ongoing" -> {
        List<NotifEntry> ongoing = ongoingNotifications(list);
        if (parts.length == 1) {
          if (ongoing.isEmpty()) return "none";
          StringBuilder sb = new StringBuilder();
          for (int i = 0; i < ongoing.size(); i++) {
            if (i > 0) sb.append("; ");
            NotifEntry o = ongoing.get(i);
            String title = o.ongoingTitle();
            String status = o.ongoingStatus(fw.now());
            sb.append(i + 1).append(": ").append(title);
            if (!status.isEmpty()) sb.append(" — ").append(status);
          }
          return sb.toString();
        }
        int idx = parseIndex(parts[1], ongoing.size());
        if (idx < 0) return "error: no ongoing notification " + parts[1];
        openOngoingIntent(ongoing.get(idx));
        return "ok";
      }
      case "dismiss" -> {
        if (parts.length < 2) return "error: usage: notifications dismiss N";
        int idx = parseIndex(parts[1], list.size());
        if (idx < 0) return "error: no notification " + parts[1];
        dismissNotification(list.get(idx));
        fw.dirty = true;
        return "ok";
      }
      case "open" -> {
        if (parts.length < 2) return "error: usage: notifications open N";
        int idx = parseIndex(parts[1], list.size());
        if (idx < 0) return "error: no notification " + parts[1];
        openNotificationIntent(list.get(idx));
        return "ok";
      }
      case "action" -> {
        if (parts.length < 3) return "error: usage: notifications action N M";
        int idx = parseIndex(parts[1], list.size());
        if (idx < 0) return "error: no notification " + parts[1];
        NotifEntry n = list.get(idx);
        int aIdx = parseIndex(parts[2], n.actions.size());
        if (aIdx < 0) return "error: no action " + parts[2];
        fireAction(n, n.actions.get(aIdx), null, null);
        return "ok";
      }
      case "reply" -> {
        if (parts.length < 4) return "error: usage: notifications reply N M TEXT";
        int idx = parseIndex(parts[1], list.size());
        if (idx < 0) return "error: no notification " + parts[1];
        NotifEntry n = list.get(idx);
        int aIdx = parseIndex(parts[2], n.actions.size());
        if (aIdx < 0) return "error: no action " + parts[2];
        NotifAction act = n.actions.get(aIdx);
        if (act.remoteInputKey == null) return "error: action has no RemoteInput";
        fireAction(n, act, act.remoteInputKey, parts[3]);
        return "ok";
      }
      default -> { return "error: usage: notifications [clear|dismiss N|open N|action N M|reply N M TEXT|ongoing [N]]"; }
    }
  }

  private static int parseIndex(String s, int size) {
    try {
      int n = Integer.parseInt(s);
      return n >= 1 && n <= size ? n - 1 : -1;
    } catch (NumberFormatException e) {
      return -1;
    }
  }

  // ---- Input routing when launcher is shown ----

  void tap(float x, float y) {
    if (watch() && TILES.equals(screen) && ArtWearTiles.of(vm).hasPluginActive()) {
      ArtWearTiles.of(vm).tapPlugin(x, y);
      return;
    }
    layout();
    for (int i = items.size() - 1; i >= 0; i--) {
      Item item = items.get(i);
      if (item.clickable && item.contains(x, y) && item.onTap != null) {
        item.onTap.run();
        fw.dirty = true;
        return;
      }
    }
    if (watch() && FACE.equals(screen) && ArtWearWatchFaces.of(vm).hasPicked()) {
      ArtWearWatchFaces.of(vm).tap(x, y);
    }
  }

  void swipe(float x1, float y1, float x2, float y2, int ms) {
    float dx = x2 - x1, dy = y2 - y1;
    int threshold = dp(40);
    if (Math.max(Math.abs(dx), Math.abs(dy)) < threshold) {
      if (ms >= 500) longPress(x1, y1);
      else tap(x1, y1);
      return;
    }
    boolean sideways = Math.abs(dx) > Math.abs(dy);
    if (watch()) {
      if (FACE.equals(screen)) {
        if (sideways && dx < 0) {
          show(TILES);
          return;
        }
        if (!sideways && dy < 0) {
          show(NOTIFICATIONS);
          return;
        }
      } else if (TILES.equals(screen) && sideways) {
        if (!ArtWearTiles.of(vm).swipe(dx < 0 ? 1 : -1)) show(FACE);
        else fw.dirty = true;
        return;
      }
    } else {
      if (HOME.equals(screen) && !sideways && dy > 0) {
        show(NOTIFICATIONS);
        return;
      }
    }
    if (!sideways) scrollBy(Math.round(-dy));
  }

  void longPress(float x, float y) {
    layout();
    for (int i = items.size() - 1; i >= 0; i--) {
      Item item = items.get(i);
      if (item.onLongPress != null && item.contains(x, y)) {
        item.onLongPress.run();
        fw.dirty = true;
        return;
      }
    }
    if (watch() && FACE.equals(screen)) show(FACES);
  }

  String touch(String[] a) {
    if (a.length < 3) return "error: usage: touch down|move|up|cancel X Y";
    try {
      float x = Float.parseFloat(a[1]), y = Float.parseFloat(a[2]);
      switch (a[0]) {
        case "down" -> {
          if (pointerDown) return "error: a touch is already down";
          pointerDown = true;
          downX = x;
          downY = y;
          downAtMs = fw.now();
        }
        case "move" -> {
          if (!pointerDown) return "error: no touch is down";
        }
        case "up" -> {
          if (!pointerDown) return "error: no touch is down";
          pointerDown = false;
          long heldMs = Math.max(0L, fw.now() - downAtMs);
          float dist = (float) Math.hypot(x - downX, y - downY);
          if (dist >= dp(40)) swipe(downX, downY, x, y, (int) heldMs);
          else if (heldMs >= 500) longPress(downX, downY);
          else tap(x, y);
        }
        case "cancel" -> pointerDown = false;
        default -> { return "error: usage: touch down|move|up|cancel X Y"; }
      }
      return "ok";
    } catch (NumberFormatException e) {
      return "error: invalid touch arguments";
    }
  }

  void rotary(float delta) { scrollBy(Math.round(delta * dp(36))); }

  private void scrollBy(int dy) {
    layout();
    int maxScroll = Math.max(0, contentHeight - fw.height);
    int next = Math.max(0, Math.min(maxScroll, scrollY + dy));
    if (next != scrollY) {
      scrollY = next;
      fw.dirty = true;
    }
  }

  boolean type(String text) {
    if (!NOTIFICATIONS.equals(screen) || replyActionIndex < 0) return false;
    replyDraft.append(text);
    fw.dirty = true;
    return true;
  }

  boolean key(int code) {
    if (code == 4) { back(); return true; }
    if (NOTIFICATIONS.equals(screen) && replyActionIndex >= 0) {
      if (code == 67 && replyDraft.length() > 0) {
        replyDraft.deleteCharAt(replyDraft.length() - 1);
        fw.dirty = true;
        return true;
      }
      if (code == 66) {
        sendActiveReply(replyDraft.toString());
        return true;
      }
    }
    return false;
  }

  void back() {
    if (NOTIFICATIONS.equals(screen)) {
      if (replyActionIndex >= 0) {
        replyActionIndex = -1;
        replyDraft.setLength(0);
        fw.dirty = true;
        return;
      }
      if (openNotifKey != null) {
        openNotifKey = null;
        scrollY = savedListScrollY;
        fw.dirty = true;
        return;
      }
      show(defaultScreen());
      return;
    }
    if (watch()) {
      if (!FACE.equals(screen)) show(FACE);
    } else {
      if (!HOME.equals(screen)) show(HOME);
    }
  }

  // ---- Nodes & hit matching ----

  String nodes() {
    layout();
    StringBuilder out = new StringBuilder();
    for (Item item : items) {
      if (item.y2 < 0 || item.y1 > fw.height) continue;
      if (item.text.isEmpty() && item.desc.isEmpty() && !item.clickable && !item.scrollable) continue;
      out.append('[').append(item.x1).append(',').append(item.y1).append(',')
          .append(item.x2).append(',').append(item.y2).append("] ");
      if (item.editable) out.append("field ");
      if (item.clickable) out.append("clickable ");
      if (item.selected) out.append("selected ");
      if (!item.text.isEmpty()) appendAttr(out, "text", item.text);
      if (!item.desc.isEmpty()) appendAttr(out, "desc", item.desc);
      List<String> actions = new ArrayList<>();
      if (item.clickable) actions.add("click");
      if (item.onLongPress != null) actions.add("long-click");
      if (item.editable) actions.add("set-text");
      if (item.scrollable) actions.add("scroll");
      if (!actions.isEmpty()) appendAttr(out, "actions", String.join(",", actions));
      out.append('\n');
    }
    return out.toString();
  }

  int[] match(String query) {
    layout();
    String q = query.trim();
    for (Item item : items) {
      if (item.y2 < 0 || item.y1 > fw.height) continue;
      if (item.text.equals(q) || item.desc.equals(q)) {
        return new int[]{(item.x1 + item.x2) / 2, (item.y1 + item.y2) / 2};
      }
    }
    String lower = q.toLowerCase(Locale.ROOT);
    for (Item item : items) {
      if (item.y2 < 0 || item.y1 > fw.height) continue;
      if (item.text.toLowerCase(Locale.ROOT).contains(lower) || item.desc.toLowerCase(Locale.ROOT).contains(lower)) {
        return new int[]{(item.x1 + item.x2) / 2, (item.y1 + item.y2) / 2};
      }
    }
    return null;
  }

  private static void appendAttr(StringBuilder out, String key, String value) {
    out.append(key).append("=\"").append(value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")).append("\" ");
  }

  // ---- Layout & Rendering ----

  BufferedImage render() {
    if (watch() && TILES.equals(screen)) {
      BufferedImage pluginImg = ArtWearTiles.of(vm).renderPlugin(fw.width, fw.height);
      if (pluginImg != null) return pluginImg;
    }
    layout();
    BufferedImage base = null;
    if (watch() && FACE.equals(screen)) {
      base = ArtWearWatchFaces.of(vm).renderBackground(fw.width, fw.height);
    }
    BufferedImage image = base != null ? base : Scratch.image(fw.width, fw.height);
    Graphics2D g = image.createGraphics();
    try {
      g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
      g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
      boolean dark = watch() || fw.context.nightMode == 2;
      if (base == null) {
        if (watch()) {
          g.setColor(Color.BLACK);
          g.fillRect(0, 0, fw.width, fw.height);
        } else {
          Color top = dark ? new Color(0x161922) : new Color(0xE8EEF7);
          Color bot = dark ? new Color(0x0E1016) : new Color(0xD3DFEF);
          g.setPaint(new GradientPaint(0, 0, top, 0, fw.height, bot));
          g.fillRect(0, 0, fw.width, fw.height);
        }
      }
      Color fg = dark ? Color.WHITE : new Color(0x1A1C1E);
      Color sub = dark ? new Color(0xB8BDC7) : new Color(0x5A616E);
      Color chip = dark ? new Color(0x2A2B2E) : new Color(0xFFFFFF);
      Color accent = dark ? new Color(0x4C8DF6) : new Color(0x2B6CE4);

      for (Item item : items) {
        if (item.y2 < 0 || item.y1 > fw.height) continue;
        // When a WFF/plugin watch face painted the background, draw only overlay items (dot, ongoing chip).
        if (base != null && !item.clickable && !"\u25CF".equals(item.text)) continue;
        int w = item.x2 - item.x1, h = item.y2 - item.y1;
        if (item.clickable || item.editable || item.selected) {
          g.setColor(item.selected ? accent : item.editable ? (dark ? new Color(0x1F2229) : Color.WHITE) : chip);
          int arc = Math.min(h, dp(24));
          g.fill(new RoundRectangle2D.Float(item.x1, item.y1, w, h, arc, arc));
          if (item.editable) {
            g.setColor(accent);
            g.draw(new RoundRectangle2D.Float(item.x1, item.y1, w - 1, h - 1, arc, arc));
          }
        }
        if (!item.text.isEmpty()) {
          boolean bigClock = (FACE.equals(screen) || HOME.equals(screen)) && h >= dp(48) && !item.clickable;
          int fontSize = bigClock ? Math.max(20, dp(watch() ? 44 : 40)) : Math.max(12, dp(14));
          g.setFont(new Font(Font.SANS_SERIF, bigClock || item.clickable ? Font.BOLD : Font.PLAIN, fontSize));
          g.setColor(item.selected ? Color.WHITE : (bigClock || item.clickable ? fg : sub));
          FontMetrics fm = g.getFontMetrics();
          String drawn = ellipsize(item.text, fm, Math.max(16, w - dp(16)));
          int tx = item.clickable && !HOME.equals(screen) ? item.x1 + dp(12) : item.x1 + (w - fm.stringWidth(drawn)) / 2;
          int ty = item.y1 + (h + fm.getAscent() - fm.getDescent()) / 2;
          g.drawString(drawn, tx, ty);
        }
      }
    } finally {
      g.dispose();
    }
    return image;
  }

  private static String ellipsize(String text, FontMetrics fm, int maxWidth) {
    if (fm.stringWidth(text) <= maxWidth) return text;
    String dots = "...";
    int avail = maxWidth - fm.stringWidth(dots);
    if (avail <= 0) return dots;
    int end = text.length();
    while (end > 0 && fm.stringWidth(text.substring(0, end)) > avail) end--;
    return text.substring(0, end) + dots;
  }

  private void layout() {
    items.clear();
    contentHeight = fw.height;
    if (!watch()) {
      switch (screen) {
        case SHORTCUTS -> layoutPhoneShortcuts();
        case WIDGETS -> layoutPhoneWidgets();
        case NOTIFICATIONS -> layoutNotifications();
        default -> layoutPhoneHome();
      }
      return;
    }
    switch (screen) {
      case APPS -> layoutWatchApps();
      case NOTIFICATIONS -> layoutNotifications();
      case TILES -> ArtWearTiles.of(vm).layoutInto(items, fw.width, fw.height, dp(20));
      case FACES -> layoutWatchFaces();
      default -> layoutWatchFace();
    }
  }

  private void layoutWatchFace() {
    int w = fw.width, h = fw.height;
    String faceDesc = "Watch face";
    ArtWearWatchFaces wf = ArtWearWatchFaces.of(vm);
    if (wf.hasPicked()) {
      String label = componentLabel(Kind.SERVICE, wf.pickedName());
      int cy = h / 2 - dp(30);
      items.add(new Item(dp(16), cy, w - dp(16), cy + dp(34), label, faceDesc, false, false, false, false, null, () -> show(FACES)));
      String status = wf.isAmbient() ? "Ambient" : "Active";
      items.add(new Item(dp(16), cy + dp(36), w - dp(16), cy + dp(56), status, "", false, false, false, false, null, null));
      int sy = cy + dp(60);
      for (String slot : wf.slotSummaries()) {
        items.add(new Item(dp(24), sy, w - dp(24), sy + dp(22), slot, slot, false, false, false, false, null, null));
        sy += dp(24);
      }
    } else {
      String time = formatClock("h:mm");
      String date = formatDate();
      int cy = h / 2 - dp(44);
      items.add(new Item(dp(12), cy, w - dp(12), cy + dp(56), time, faceDesc, false, false, false, false, null, () -> show(FACES)));
      items.add(new Item(dp(16), cy + dp(58), w - dp(16), cy + dp(80), date, "", false, false, false, false, null, null));
    }
    List<NotifEntry> active = activeNotifications();
    int bottomY = h - dp(52);
    if (!active.isEmpty()) {
      String desc = active.size() == 1 ? "1 notification" : active.size() + " notifications";
      items.add(new Item(w / 2 - dp(12), bottomY - dp(20), w / 2 + dp(12), bottomY - dp(2), "\u25CF", desc, false, false, false, false, null, null));
    }
    List<NotifEntry> ongoing = ongoingNotifications(active);
    if (!ongoing.isEmpty()) {
      NotifEntry first = ongoing.get(0);
      String title = first.ongoingTitle();
      String status = first.ongoingStatus(fw.now());
      String chipText = status.isEmpty() ? title : status;
      items.add(new Item(dp(36), bottomY, w - dp(36), bottomY + dp(32), chipText, title, true, false, false, false,
          () -> openOngoingIntent(first), null));
    }
  }

  private void layoutWatchApps() {
    int w = fw.width, pad = dp(20), y = fw.height / 6 - scrollY;
    items.add(new Item(pad, y, w - pad, y + dp(24), "Apps", "", false, false, false, true, null, null));
    y += dp(30);
    for (NotifEntry o : ongoingNotifications(activeNotifications())) {
      String title = o.ongoingTitle();
      String status = o.ongoingStatus(fw.now());
      String rowText = status.isEmpty() ? title : title + " — " + status;
      items.add(new Item(pad, y, w - pad, y + dp(44), rowText, title, true, false, false, false,
          () -> openOngoingIntent(o), null));
      y += dp(50);
    }
    for (LauncherApp app : launcherActivities()) {
      items.add(new Item(pad, y, w - pad, y + dp(44), app.label, app.name, true, false, false, false,
          () -> launchFromLauncher(app.info), null));
      y += dp(50);
    }
    contentHeight = y + scrollY + fw.height / 3;
  }

  private void layoutWatchFaces() {
    int w = fw.width, pad = dp(20), y = fw.height / 6 - scrollY;
    ArtWearWatchFaces wf = ArtWearWatchFaces.of(vm);
    items.add(new Item(pad, y, w - pad, y + dp(24), "Watch faces", "", false, false, false, true, null, null));
    y += dp(30);
    items.add(new Item(pad, y, w - pad, y + dp(44), "Clock", "Clock", true, false, !wf.hasPicked(), false, () -> {
      wf.pickService(null);
      show(FACE);
    }, null));
    y += dp(50);
    for (String face : wf.declaredFaces()) {
      String label = componentLabel(Kind.SERVICE, face);
      boolean sel = face.equals(wf.pickedName());
      items.add(new Item(pad, y, w - pad, y + dp(44), label, face, true, false, sel, false, () -> {
        wf.pickService(face);
        show(FACE);
      }, null));
      y += dp(50);
    }
    contentHeight = y + scrollY + fw.height / 3;
  }

  private void layoutNotifications() {
    int w = fw.width, pad = dp(18), y = (watch() ? fw.height / 6 : dp(48)) - scrollY;
    List<NotifEntry> active = activeNotifications();
    if (openNotifKey != null) {
      NotifEntry found = null;
      for (NotifEntry n : active) if (n.key.equals(openNotifKey)) { found = n; break; }
      if (found == null) {
        openNotifKey = null;
        replyActionIndex = -1;
        replyDraft.setLength(0);
        scrollY = savedListScrollY;
      } else if (replyActionIndex >= 0 && replyActionIndex < found.actions.size()) {
        layoutNotificationReply(found, found.actions.get(replyActionIndex), pad, y);
        return;
      } else {
        layoutNotificationDetail(found, pad, y);
        return;
      }
    }
    items.add(new Item(pad, y, w - pad, y + dp(24), "Notifications", "", false, false, false, true, null, null));
    y += dp(30);
    if (active.isEmpty()) {
      items.add(new Item(pad, y + dp(12), w - pad, y + dp(40), "No notifications", "", false, false, false, false, null, null));
      contentHeight = y + scrollY + dp(80);
      return;
    }
    for (NotifEntry n : active) {
      String summary = n.title.isEmpty() ? n.text : (n.text.isEmpty() ? n.title : n.title + ": " + n.text);
      items.add(new Item(pad, y, w - pad, y + dp(48), summary, n.title, true, false, false, false, () -> {
        savedListScrollY = scrollY;
        openNotifKey = n.key;
        replyActionIndex = -1;
        scrollY = 0;
        fw.dirty = true;
      }, null));
      y += dp(54);
    }
    items.add(new Item(pad, y + dp(6), w - pad, y + dp(46), "Clear all", "Clear all", true, false, false, false, () -> {
      clearClearableNotifications();
      fw.dirty = true;
    }, null));
    y += dp(56);
    contentHeight = y + scrollY + (watch() ? fw.height / 3 : dp(48));
  }

  private void layoutNotificationDetail(NotifEntry n, int pad, int y) {
    int w = fw.width;
    if (!n.title.isEmpty()) {
      items.add(new Item(pad, y, w - pad, y + dp(26), n.title, "", false, false, false, true, null, null));
      y += dp(30);
    }
    if (!n.fullText.isEmpty()) {
      items.add(new Item(pad, y, w - pad, y + dp(40), n.fullText, "", false, false, false, false, null, null));
      y += dp(46);
    }
    if (n.contentIntent != null) {
      items.add(new Item(pad, y, w - pad, y + dp(42), "Open", "Open", true, false, false, false, () -> openNotificationIntent(n), null));
      y += dp(48);
    }
    for (int i = 0; i < n.actions.size(); i++) {
      final int actionIdx = i;
      NotifAction act = n.actions.get(i);
      items.add(new Item(pad, y, w - pad, y + dp(42), act.title, act.title, true, false, false, false, () -> {
        if (act.remoteInputKey != null) {
          replyActionIndex = actionIdx;
          replyInputKey = act.remoteInputKey;
          replyLabel = act.remoteInputLabel != null && !act.remoteInputLabel.isEmpty() ? act.remoteInputLabel : act.title;
          replyDraft.setLength(0);
          scrollY = 0;
          fw.dirty = true;
        } else {
          fireAction(n, act, null, null);
        }
      }, null));
      y += dp(48);
    }
    items.add(new Item(pad, y, w - pad, y + dp(42), "Dismiss", "Dismiss", true, false, false, false, () -> {
      dismissNotification(n);
      openNotifKey = null;
      scrollY = savedListScrollY;
      fw.dirty = true;
    }, null));
    y += dp(50);
    contentHeight = y + scrollY + (watch() ? fw.height / 3 : dp(48));
  }

  private void layoutNotificationReply(NotifEntry n, NotifAction act, int pad, int y) {
    int w = fw.width;
    String header = replyLabel != null && !replyLabel.isEmpty() ? replyLabel : "Reply";
    items.add(new Item(pad, y, w - pad, y + dp(26), header, "", false, false, false, true, null, null));
    y += dp(32);
    items.add(new Item(pad, y, w - pad, y + dp(40), replyDraft.toString(), header, false, true, false, false, null, null));
    y += dp(46);
    items.add(new Item(pad, y, w - pad, y + dp(42), "Send", "Send", true, false, false, false,
        () -> sendActiveReply(replyDraft.toString()), null));
    y += dp(48);
    for (String choice : act.choices) {
      items.add(new Item(pad, y, w - pad, y + dp(40), choice, choice, true, false, false, false,
          () -> sendActiveReply(choice), null));
      y += dp(46);
    }
    contentHeight = y + scrollY + (watch() ? fw.height / 3 : dp(48));
  }

  private void sendActiveReply(String text) {
    List<NotifEntry> active = activeNotifications();
    for (NotifEntry n : active) {
      if (n.key.equals(openNotifKey) && replyActionIndex >= 0 && replyActionIndex < n.actions.size()) {
        NotifAction act = n.actions.get(replyActionIndex);
        replyActionIndex = -1;
        replyDraft.setLength(0);
        fireAction(n, act, replyInputKey != null ? replyInputKey : act.remoteInputKey, text);
        fw.dirty = true;
        return;
      }
    }
    replyActionIndex = -1;
    replyDraft.setLength(0);
    fw.dirty = true;
  }

  private void layoutPhoneHome() {
    int w = fw.width, pad = dp(24);
    int y = dp(56) - scrollY;
    items.add(new Item(pad, y, w - pad, y + dp(56), formatClock("h:mm"), "Home screen", false, false, false, false, null, null));
    y += dp(58);
    items.add(new Item(pad, y, w - pad, y + dp(24), formatDate(), "", false, false, false, false, null, null));
    y += dp(38);

    List<NotifEntry> active = activeNotifications();
    if (!active.isEmpty()) {
      String pill = active.size() == 1 ? "1 notification" : active.size() + " notifications";
      items.add(new Item(pad, y, w - pad, y + dp(38), pill, pill, true, false, false, false, () -> show(NOTIFICATIONS), null));
      y += dp(48);
    }

    List<LauncherApp> apps = launcherActivities();
    int cols = Math.max(1, Math.min(4, (w - pad * 2) / dp(84)));
    int cellW = (w - pad * 2) / cols;
    int cellH = dp(84);
    for (int i = 0; i < apps.size(); i++) {
      LauncherApp app = apps.get(i);
      int col = i % cols;
      int row = i / cols;
      int x1 = pad + col * cellW + dp(6);
      int y1 = y + row * (cellH + dp(12));
      int x2 = x1 + cellW - dp(12);
      int y2 = y1 + cellH;
      items.add(new Item(x1, y1, x2, y2, app.label, app.name, true, false, false, false,
          () -> launchFromLauncher(app.info), () -> show(SHORTCUTS)));
    }
    int rows = (apps.size() + cols - 1) / cols;
    y += rows * (cellH + dp(12)) + dp(20);

    List<ShortcutEntry> shortcuts = activeShortcuts();
    if (!shortcuts.isEmpty()) {
      items.add(new Item(pad, y, w - pad, y + dp(40), "Shortcuts (" + shortcuts.size() + ")", "Shortcuts", true, false, false, false,
          () -> show(SHORTCUTS), null));
      y += dp(48);
    }
    int widgets = ArtWidgets.choices(vm).size() / 2;
    if (widgets > 0) {
      items.add(new Item(pad, y, w - pad, y + dp(40), "Widgets (" + widgets + ")", "Widgets", true, false, false, false,
          () -> show(WIDGETS), null));
      y += dp(48);
    }
    contentHeight = y + scrollY + dp(48);
  }

  private void layoutPhoneShortcuts() {
    int w = fw.width, pad = dp(24), y = dp(48) - scrollY;
    items.add(new Item(pad, y, w - pad, y + dp(28), "Shortcuts", "", false, false, false, true, null, null));
    y += dp(36);
    List<ShortcutEntry> shortcuts = activeShortcuts();
    if (shortcuts.isEmpty()) {
      items.add(new Item(pad, y + dp(8), w - pad, y + dp(38), "No shortcuts", "", false, false, false, false, null, null));
      y += dp(48);
    } else {
      for (ShortcutEntry s : shortcuts) {
        items.add(new Item(pad, y, w - pad, y + dp(48), s.label, s.id, true, false, false, false, () -> {
          String failed = launchShortcut(s);
          if (failed != null) System.err.println("[apksim] launcher: " + failed);
        }, null));
        y += dp(56);
      }
    }
    contentHeight = y + scrollY + dp(48);
  }

  /** The app's widgets, to add one. They are views, which this launcher does not draw: ArtWidgets' home screen does, over the app. */
  private void layoutPhoneWidgets() {
    int w = fw.width, pad = dp(24), y = dp(48) - scrollY;
    items.add(new Item(pad, y, w - pad, y + dp(28), "Widgets", "", false, false, false, true, null, null));
    y += dp(36);
    items.add(new Item(pad, y, w - pad, y + dp(48), "Those added", "Those added", true, false, false, false, () -> widget("show"), null));
    y += dp(56);
    List<String> all = ArtWidgets.choices(vm);
    for (int i = 0; i < all.size(); i += 2) {
      String provider = all.get(i), label = all.get(i + 1);
      items.add(new Item(pad, y, w - pad, y + dp(48), label, provider, true, false, false, false, () -> widget("add " + provider), null));
      y += dp(56);
    }
    contentHeight = y + scrollY + dp(48);
  }

  private void widget(String command) {
    String answer = ArtWidgets.command(vm, command);
    if (answer.startsWith("error: the settings of widget ")) fw.behind.back(); // they are the app's, and wait for the user
    if (answer.startsWith("error: ")) System.err.println("[apksim] launcher: " + answer.substring(7));
  }

  // ---- Manifest & Guest inspection helpers ----

  private Obj launchIntent(Info info) {
    String category = fw.manifest == null ? null : fw.manifest.startCategory(info);
    Obj intent = Intents.launcher(info.name(), fw.context.pkg, category == null ? "android.intent.category.LAUNCHER" : category);
    Intents.of(intent).flags = 0x10200000; // NEW_TASK | RESET_TASK_IF_NEEDED
    return intent;
  }

  private record LauncherApp(Info info, String name, String label) {}

  private List<LauncherApp> launcherActivities() {
    List<LauncherApp> out = new ArrayList<>();
    if (fw.manifest == null) return out;
    for (Info info : fw.manifest.components(Kind.ACTIVITY)) {
      if (!Packages.of(vm).enabled(info)) continue;  // an app may switch its icon's alias
      boolean isLauncher = false;
      for (ArtFilter f : info.filters()) {
        if (f.actions.contains("android.intent.action.MAIN")
            && (f.categories.contains("android.intent.category.LAUNCHER")
                || f.categories.contains("android.intent.category.LEANBACK_LAUNCHER"))) {
          isLauncher = true;
          break;
        }
      }
      if (isLauncher) out.add(new LauncherApp(info, info.name(), componentLabel(Kind.ACTIVITY, info.name())));
    }
    return out;
  }

  /** The app's own name. */
  String appLabel() {
    Info app = fw.manifest == null ? null : fw.manifest.appInfo();
    String label = app == null ? null : resolveInfoLabel(app);
    return label == null ? fw.context.pkg : label;
  }

  private String componentLabel(Kind kind, String name) {
    if (name == null) return "";
    if (fw.manifest == null) return shortName(name);
    Info info = fw.manifest.component(kind, name);
    if (info != null) {
      String label = resolveInfoLabel(info);
      if (label != null && !label.isEmpty()) return label;
    }
    Info app = fw.manifest.appInfo();
    if (app != null) {
      String label = resolveInfoLabel(app);
      if (label != null && !label.isEmpty()) return label;
    }
    return shortName(name);
  }

  private String shortName(String name) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    if (!pkg.isEmpty() && name.startsWith(pkg + ".")) return name.substring(pkg.length());
    int dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1) : name;
  }

  private String resolveInfoLabel(Info info) {
    String literal = info.literal("label");
    if (literal != null && !literal.isEmpty()) return literal;
    int res = info.label();
    if (res != 0) {
      try {
        CharSequence text = vm.resources.text(res);
        if (text != null && text.length() > 0) return text.toString();
      } catch (RuntimeException ignored) {}
    }
    return null;
  }

  // ---- Launching app / tasks / shortcuts from launcher ----

  private void launchFromLauncher(Info info) {
    String pkg = fw.manifest.packageName();
    String targetName = info.target() != null ? info.target() : info.name();
    String wantedAffinity = affinityOf(info);
    Screen match = null;
    for (Screen s : fw.stack) {
      if (s.finishing) continue;
      if (s.name().equals(targetName) || wantedAffinity.equals(affinityOf(s.info))) {
        match = s;
        break;
      }
    }
    if (match != null) {
      bringTaskToFront(match);
      Obj intent = launchIntent(info);
      int mode = info.launchMode();
      Screen top = fw.stack.peek();
      if (mode == 2 && top != null) { // singleTask
        Screen targetScreen = null;
        for (Screen s : fw.stack) if (!s.finishing && s.name().equals(targetName)) { targetScreen = s; break; }
        if (targetScreen != null) {
          List<Screen> above = new ArrayList<>();
          for (Screen s : fw.stack) {
            if (s == targetScreen) break;
            Launches.end(s);
            above.add(s);
          }
          for (Screen gone : above) fw.destroy(gone);
          Screen same = targetScreen;
          fw.behind.back(() -> Launches.renew(fw, same, new Framework.Start(intent, info, -1, null), List.of()));
          return;
        }
      }
      fw.behind.back(() -> {
        if (mode == 1 && top != null && top.name().equals(targetName)) Launches.renew(fw, top, new Framework.Start(intent, info, -1, null), List.of());
      });
      return;
    }
    leave();
    fw.behind.away = false;
    fw.behind.unlock();
    Obj intent = launchIntent(info);
    Launches.start(vm, null, intent, -1);
    fw.tick();
  }

  private String affinityOf(Info info) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    if (info == null) return pkg;
    String a = info.attribute("taskAffinity");
    return a == null || a.isEmpty() ? pkg : a;
  }

  private void bringTaskToFront(Screen match) {
    String affinity = affinityOf(match.info);
    List<Screen> moving = new ArrayList<>();
    List<Screen> others = new ArrayList<>();
    for (Screen s : fw.stack) {
      if (affinity.equals(affinityOf(s.info))) moving.add(s);
      else others.add(s);
    }
    if (moving.isEmpty() || others.isEmpty()) return;
    moving.addAll(others);
    fw.change(s -> { s.clear(); s.addAll(moving); });
  }

  private record ShortcutEntry(String id, String label, String longLabel, String activity, boolean enabled, boolean pinned, int place, Obj[] intents) {}

  private Obj systemService(String name) {
    Object ctx = fw.app != null ? fw.app : vm.allocate("Landroid/content/Context;");
    Object svc = vm.call(ctx, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", name);
    return svc instanceof Obj o ? o : null;
  }

  private List<ShortcutEntry> activeShortcuts() {
    List<ShortcutEntry> out = allShortcuts();
    out.removeIf(s -> !s.enabled);
    return out;
  }

  /** Also the pinned ones the app has disabled: the manifest's, then the dynamic ones by rank, then those that are only pinned. */
  private List<ShortcutEntry> allShortcuts() {
    List<ShortcutEntry> out = new ArrayList<>();
    try {
      Obj mgr = systemService("shortcut");
      if (mgr == null) return out;
      List<?> all = Beans.list(vm, vm.call(mgr, "getShortcuts", "(I)Ljava/util/List;", 1 | 2 | 4));
      for (Object s : all) {
        String id = ObjectsToString(vm.call(s, "getId", "()Ljava/lang/String;"));
        String label = ObjectsToString(vm.call(s, "getShortLabel", "()Ljava/lang/CharSequence;"));
        String longer = ObjectsToString(vm.call(s, "getLongLabel", "()Ljava/lang/CharSequence;"));
        if (label.isEmpty()) label = longer;
        if (label.isEmpty()) label = id;
        Object rawIntents = vm.call(s, "getIntents", "()[Landroid/content/Intent;");
        Obj[] intents = toObjArray(rawIntents);
        if (intents.length > 0) {
          Object under = vm.call(s, "getActivity", "()Landroid/content/ComponentName;");
          String activity = under == null ? "" : ObjectsToString(vm.call(under, "getClassName", "()Ljava/lang/String;"));
          out.add(new ShortcutEntry(id, label, longer, activity, (int) vm.call(s, "isEnabled", "()Z") != 0,
              (int) vm.call(s, "isPinned", "()Z") != 0,
              (int) vm.call(s, "isDeclaredInManifest", "()Z") != 0 ? -1 : (int) vm.call(s, "isDynamic", "()Z") != 0 ? (int) vm.call(s, "getRank", "()I") : Integer.MAX_VALUE, intents));
        }
      }
    } catch (RuntimeException ignored) {}
    out.sort(Comparator.comparingInt(ShortcutEntry::place));
    return out;
  }

  /** Null, or why it did not start: an intent may name an activity the app no longer has, or has switched off. Then none starts. */
  private String launchShortcut(ShortcutEntry s) {
    int before = fw.pending.size();
    try {
      Launches.background(vm, s.intents);  // checked now, started on the next turn
    } catch (Vm.Thrown e) {
      while (fw.pending.size() > before) fw.pending.removeLast();
      return "the shortcut " + s.id + " names no activity there is: " + Intents.of(s.intents[s.intents.length - 1]);
    }
    leave();
    fw.behind.away = false;
    fw.behind.unlock();
    fw.tick();
    return null;
  }

  // ---- Notifications bridge (reads guest NotificationManager + ArtWearOngoing) ----

  private record NotifAction(String title, Obj pendingIntent, Object remoteInputs, String remoteInputKey, String remoteInputLabel, List<String> choices) {}

  private record NotifEntry(String key, String tag, int id, long postTime, String title, String text, String fullText,
                            boolean ongoing, ArtWearOngoing wearOngoing, boolean autoCancel, boolean groupSummary, String group,
                            Obj contentIntent, List<NotifAction> actions) {
    String ongoingTitle() { return wearOngoing != null && !wearOngoing.title.isEmpty() ? wearOngoing.title : title; }
    String ongoingStatus(long elapsedMs) { return wearOngoing != null ? wearOngoing.status(elapsedMs) : text; }
    Obj ongoingTouch() { return wearOngoing != null && wearOngoing.touchIntent != null ? wearOngoing.touchIntent : contentIntent; }
  }

  private List<NotifEntry> activeNotifications() {
    List<NotifEntry> raw = new ArrayList<>();
    try {
      Obj nm = systemService("notification");
      if (nm == null) return raw;
      Object arr = vm.call(nm, "getActiveNotifications", "()[Landroid/service/notification/StatusBarNotification;");
      if (!(arr instanceof Object[] sbns) || sbns.length == 0) return raw;
      for (Object sbn : sbns) {
        if (!(sbn instanceof Obj)) continue;
        String tag = ObjectsToString(vm.call(sbn, "getTag", "()Ljava/lang/String;"));
        int id = (int) vm.call(sbn, "getId", "()I");
        long postTime = (long) vm.call(sbn, "getPostTime", "()J");
        Object nObj = vm.call(sbn, "getNotification", "()Landroid/app/Notification;");
        if (!(nObj instanceof Obj notif)) continue;
        int flags = fieldInt(notif, "Landroid/app/Notification;", "flags");
        boolean ongoing = (flags & 2) != 0; // FLAG_ONGOING_EVENT
        boolean autoCancel = (flags & 16) != 0; // FLAG_AUTO_CANCEL
        boolean groupSummary = (flags & 512) != 0; // FLAG_GROUP_SUMMARY
        String group = ObjectsToString(vm.call(notif, "getGroup", "()Ljava/lang/String;"));
        Object extrasObj = fieldObj(notif, "Landroid/app/Notification;", "Landroid/os/Bundle;", "extras");
        String title = bundleText(extrasObj, "android.title");
        String text = bundleText(extrasObj, "android.text");
        String bigText = bundleText(extrasObj, "android.bigText");
        String fullText = !bigText.isEmpty() ? bigText : text;
        Obj contentIntent = fieldObj(notif, "Landroid/app/Notification;", "Landroid/app/PendingIntent;", "contentIntent") instanceof Obj pi ? pi : null;
        ArtWearOngoing wearOngoing = ongoing ? ArtWearOngoing.decode(vm, notif, title, text, contentIntent) : null;
        List<NotifAction> actions = extractActions(notif);
        String key = id + "|" + (tag.isEmpty() ? "null" : tag);
        raw.add(new NotifEntry(key, tag.isEmpty() ? null : tag, id, postTime, title, text, fullText,
            ongoing, wearOngoing, autoCancel, groupSummary, group, contentIntent, actions));
      }
    } catch (RuntimeException ignored) {}
    Set<String> groupsWithChildren = new HashSet<>();
    for (NotifEntry n : raw) if (!n.groupSummary && !n.group.isEmpty()) groupsWithChildren.add(n.group);
    List<NotifEntry> out = new ArrayList<>();
    for (NotifEntry n : raw) {
      if (n.groupSummary && groupsWithChildren.contains(n.group)) continue;
      out.add(n);
    }
    out.sort(Comparator.comparingLong(NotifEntry::postTime).reversed());
    return out;
  }

  private List<NotifEntry> ongoingNotifications(List<NotifEntry> active) {
    List<NotifEntry> out = new ArrayList<>();
    for (NotifEntry n : active) if (n.ongoing) out.add(n);
    return out;
  }

  private List<NotifAction> extractActions(Obj notif) {
    List<NotifAction> out = new ArrayList<>();
    Object actionsArr = fieldObj(notif, "Landroid/app/Notification;", "[Landroid/app/Notification$Action;", "actions");
    if (!(actionsArr instanceof Object[] arr)) return out;
    for (Object a : arr) {
      if (!(a instanceof Obj act)) continue;
      String title = ObjectsToString(fieldObj(act, "Landroid/app/Notification$Action;", "Ljava/lang/CharSequence;", "title"));
      Obj pi = fieldObj(act, "Landroid/app/Notification$Action;", "Landroid/app/PendingIntent;", "actionIntent") instanceof Obj p ? p : null;
      String riKey = null, riLabel = null;
      List<String> choices = new ArrayList<>();
      Object ris = vm.call(act, "getRemoteInputs", "()[Landroid/app/RemoteInput;");
      if (ris instanceof Object[] riArr && riArr.length > 0 && riArr[0] instanceof Obj ri) {
        riKey = ObjectsToString(vm.call(ri, "getResultKey", "()Ljava/lang/String;"));
        riLabel = ObjectsToString(vm.call(ri, "getLabel", "()Ljava/lang/CharSequence;"));
        Object ch = vm.call(ri, "getChoices", "()[Ljava/lang/CharSequence;");
        if (ch instanceof Object[] chArr) {
          for (Object c : chArr) {
            String s = ObjectsToString(c);
            if (!s.isEmpty()) choices.add(s);
          }
        }
      }
      out.add(new NotifAction(title, pi, ris, riKey != null && riKey.isEmpty() ? null : riKey, riLabel, choices));
    }
    return out;
  }

  private void openNotificationIntent(NotifEntry n) {
    if (n.contentIntent == null) return;
    if (n.autoCancel) dismissNotification(n);
    if (fw.behind.locked) fw.behind.back(); // whatever it starts; a button only for an activity
    PendingIntents.of(vm).send(n.contentIntent, 0, null, null, null, false);
    fw.behind.open();
  }

  private void openOngoingIntent(NotifEntry n) {
    Obj touch = n.ongoingTouch();
    if (touch == null) return;
    PendingIntents.of(vm).send(touch, 0, null, null, null, false);
    fw.behind.open();
  }

  private void fireAction(NotifEntry n, NotifAction act, String remoteKey, String replyText) {
    if (act.pendingIntent == null) return;
    Obj fill = null;
    if (remoteKey != null && replyText != null) {
      fill = vm.allocate(Intents.TYPE);
      vm.call(fill, "<init>", "()V");
      Obj bundle = vm.construct("Landroid/os/Bundle;");
      vm.call(bundle, "putCharSequence", "(Ljava/lang/String;Ljava/lang/CharSequence;)V", remoteKey, replyText);
      if (act.remoteInputs != null) {
        vm.callStatic("Landroid/app/RemoteInput;", "addResultsToIntent",
            "([Landroid/app/RemoteInput;Landroid/content/Intent;Landroid/os/Bundle;)V", act.remoteInputs, fill, bundle);
      } else {
        vm.call(fill, "putExtra", "(Ljava/lang/String;Landroid/os/Bundle;)Landroid/content/Intent;", "android.remoteinput.resultsData", bundle);
      }
    }
    PendingIntents.of(vm).send(act.pendingIntent, 0, fill, null, null, false);
    fw.behind.open();
  }

  private void dismissNotification(NotifEntry n) {
    try {
      Obj nm = systemService("notification");
      if (nm != null) vm.call(nm, "cancel", "(Ljava/lang/String;I)V", n.tag, n.id);
    } catch (RuntimeException ignored) {}
  }

  private void clearClearableNotifications() {
    for (NotifEntry n : activeNotifications()) {
      if (!n.ongoing) dismissNotification(n);
    }
  }

  private void clearAllNotifications() {
    try {
      Obj nm = systemService("notification");
      if (nm != null) vm.call(nm, "cancelAll", "()V");
    } catch (RuntimeException ignored) {}
  }

  // ---- Utilities ----

  private int dp(int n) { return Math.round(n * fw.dpi / 160f); }

  private String formatClock(String pattern) {
    SimpleDateFormat fmt = new SimpleDateFormat(pattern, vm.resources.locale());
    fmt.setTimeZone(TimeZone.getDefault());
    return fmt.format(new Date(vm.currentTimeMillis()));
  }

  private String formatDate() {
    SimpleDateFormat fmt = new SimpleDateFormat("EEE, MMM d", vm.resources.locale());
    fmt.setTimeZone(TimeZone.getDefault());
    return fmt.format(new Date(vm.currentTimeMillis()));
  }

  private String bundleText(Object bundle, String key) {
    if (bundle == null) return "";
    try {
      Object v = vm.call(bundle, "getCharSequence", "(Ljava/lang/String;)Ljava/lang/CharSequence;", key);
      return ObjectsToString(v);
    } catch (RuntimeException e) {
      return "";
    }
  }

  private Object fieldObj(Obj obj, String owner, String type, String name) {
    try { return vm.get(DexFile.fieldRef(owner, type, name), obj); }
    catch (RuntimeException e) { return null; }
  }

  private int fieldInt(Obj obj, String owner, String name) {
    Object v = fieldObj(obj, owner, "I", name);
    return v instanceof Number n ? n.intValue() : 0;
  }

  private static String ObjectsToString(Object v) {
    Object ref = Vm.ref(v);
    return ref == null ? "" : ref.toString();
  }

  private static Obj[] toObjArray(Object raw) {
    if (raw instanceof Obj[] oa) return oa;
    if (raw instanceof Object[] arr) {
      Obj[] out = new Obj[arr.length];
      int n = 0;
      for (Object o : arr) if (o instanceof Obj obj) out[n++] = obj;
      return n == out.length ? out : java.util.Arrays.copyOf(out, n);
    }
    return new Obj[0];
  }
}
