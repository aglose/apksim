package dev.apksim;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Application;
import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetHostView;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.res.Resources;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.util.SizeF;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * The launcher's part of app widgets: the `widget` control command, and the home screen its widgets are on. The widgets
 * are the app's, drawn from what it sends by the framework's AppWidgetHost and AppWidgetHostView.
 *
 * <p>The home screen is an activity of this class on the app's stack, as a Wear tile's is (WearTiles): input, screenshots,
 * `nodes` and `settle` treat it as any screen, what a widget opens goes above it, and Back returns. On a phone with
 * --launcher they are on its own home screen instead ({@link Launcher}). Nothing here is loaded
 * before the command is used or the app asks to pin a widget. docs/internals/app-widgets.md.
 *
 * <p>Both engines have this very file: the ART one runs it as it runs the app (art/kit/build.sh compiles it, so run that after
 * a change). So it uses the public Android API, and what differs between the engines is in {@link WidgetSystem}.
 */
final class WidgetScreen {
  /** {@link HomeActivity}: a constant, so that asking whether it is on top loads none of this. */
  static final String HOME = "dev.apksim.WidgetScreen$HomeActivity";
  /** No number an app takes for a host of its own. This one is another app's on a device: what the app does to all of its hosts leaves it alone. */
  static final int HOST_ID = Integer.MIN_VALUE;
  private static final int CONFIGURE = 1;
  /** Cells of 72 dp, 8 dp apart: the cells of a widget's @Preview, so that a 4x2 widget is 312x152 dp here too. */
  private static final int CELL = 72, GAP = 8, SIDE = 8, ROUND = 16;

  /** A widget the user has. */
  private static final class Placed {
    final int id;
    AppWidgetProviderInfo info;
    /** Where it is, in cells. */
    int x, y, w, h;
    /** Where the user put it: x, y, w and h, to go back to when the home screen has that size again ({@link #arrange}). */
    int[] own;
    /** False: the home screen as it is now has no room for it. */
    boolean fits;
    /** False until its configure activity returned OK. */
    boolean shown;

    Placed(int id, AppWidgetProviderInfo info) {
      this.id = id;
      this.info = info;
    }

    boolean covers(int cx, int cy) {
      return cx >= x && cx < x + w && cy >= y && cy < y + h;
    }

    void at(int x, int y, int w, int h) {
      this.x = x;
      this.y = y;
      this.w = w;
      this.h = h;
      fits = true;
    }
  }

  /** What shows them: {@link HomeActivity}, or the phone's home screen. */
  interface Home {
    Grid grid();

    /** False while a widget's settings or something else covers it. */
    boolean inFront();

    /** The widgets have changed. */
    void refresh();

    /** Starts INTENT, whose result goes to {@link #settled}. */
    void configure(Intent intent, int widget);

    /** Asks the user about the {@link #pin} request, if it does not already. */
    void ask();

    void closeDialog();
  }

  /** The phone's home screen behind the app (--launcher, {@link WidgetSystem#launcher}), which shows them in place of {@link HomeActivity}. */
  interface Launcher {
    /** What its icons take below the widgets, in dp. */
    int below();

    boolean appInFront();

    /** Behind the lock screen, which only the user leaves. */
    boolean locked();

    /** Brings it to the front; its {@link Home} is then {@link #current}. */
    void showHome();

    void showApp();

    /** Starts INTENT for a result, which SETTLED hears (true: RESULT_OK), and is in front again after it. */
    void configure(Intent intent, Consumer<Boolean> settled);
  }

  /** (No record: the ART engine's build takes none.) */
  private static final class PinRequest {
    final ComponentName provider;
    final Bundle extras;
    final IntentSender result;
    /** It waits for a widget's settings to be answered. */
    boolean waits;

    PinRequest(ComponentName provider, Bundle extras, IntentSender result) {
      this.provider = provider;
      this.extras = extras;
      this.result = result;
    }
  }

  private static final Map<Integer, Placed> PLACED = new LinkedHashMap<>();
  /** The columns and rows the widgets are arranged for, or null: they are arranged anew. */
  private static int[] arranged;
  private static AppWidgetHost host;
  private static Home current;
  private static volatile PinRequest pin;
  /** The app was in front when it asked: it is again once that is answered. */
  private static boolean pinOverApp;
  /** The widget whose configure activity starts once the home screen is there. */
  private static Placed toConfigure;
  /** The widget whose settings are open. */
  private static Placed configuring;

  static {
    WidgetSystem.hearRestarts();  // before the first request, which a restart in the same turn ends
  }

  private WidgetScreen() {}

  private static final String USAGE = "usage: widget [status | info | list | show | add PROVIDER [WxH] [X,Y] | resize ID WxH | move ID X,Y"
      + " | update [ID] | configure ID | remove ID | pin accept|reject]";

  private static String usage() {
    return Answers.failed(USAGE);
  }

  static String command(Application app, Consumer<Intent> start, String[] a) {
    String sub = a.length > 1 ? a[1] : "status";
    try {
      renew(app);
      arrange(app);
      return switch (sub) {
        case "status" -> status(app);
        case "info" -> info(app);
        case "list" -> list(app);
        case "show" -> {
          show(app, start);
          yield "ok";
        }
        case "add" -> a.length < 3 ? usage() : add(app, start, a);
        case "resize" -> a.length != 4 ? usage() : resize(app, widget(a[2]), pair(a[3], "x"));
        case "move" -> a.length != 4 ? usage() : move(app, widget(a[2]), pair(a[3], ","));
        case "update" -> update(app, a.length > 2 ? List.of(widget(a[2])) : List.copyOf(PLACED.values()));
        case "configure" -> a.length != 3 ? usage() : configure(app, start, widget(a[2]));
        case "remove" -> {
          if (a.length != 3) yield usage();
          remove(widget(a[2]));
          yield "ok";
        }
        case "pin" -> a.length != 3 || !List.of("accept", "reject").contains(a[2]) ? usage() : answerPin(app, start, a[2].equals("accept"));
        default -> usage();
      };
    } catch (IllegalArgumentException | IllegalStateException e) {
      return Answers.failed("error: " + e.getMessage());
    }
  }

  /** The app may have changed what a widget is since it was placed (AppWidgetManager.updateAppWidgetProviderInfo), or deleted it. */
  private static void renew(Context c) {
    if (PLACED.isEmpty()) return;
    AppWidgetManager manager = AppWidgetManager.getInstance(c);
    if (manager == null) return;
    for (Placed p : List.copyOf(PLACED.values())) {
      AppWidgetProviderInfo now = manager.getAppWidgetInfo(p.id);
      if (now != null) p.info = now;
      else if (PLACED.containsKey(p.id)) deleted(p);
    }
  }

  // What there is

  private static AppWidgetManager manager(Application app) {
    AppWidgetManager manager = AppWidgetManager.getInstance(app);
    if (manager == null) throw new IllegalStateException("the device has no app widgets");
    return manager;
  }

  /** The app's widgets for a home screen, sizes in pixels. */
  private static List<AppWidgetProviderInfo> providers(Application app) {
    return manager(app).getInstalledProviders();
  }

  private static String list(Application app) {
    List<AppWidgetProviderInfo> all = providers(app);
    if (all.isEmpty()) return "widgets: none (no receiver of " + AppWidgetManager.ACTION_APPWIDGET_UPDATE + " with a provider's meta-data)";
    StringBuilder b = new StringBuilder("widgets:");
    for (AppWidgetProviderInfo p : all) {
      int[] size = size(app, p);
      b.append(b.length() == 8 ? " " : "; ").append(p.provider.flattenToShortString()).append(' ').append(size[0]).append('x').append(size[1])
          .append(" \"").append(p.loadLabel(app.getPackageManager())).append('"');
    }
    return b.toString();
  }

  private static String status(Application app) {
    if (PLACED.isEmpty() && pin == null) return "no widgets";
    StringBuilder b = new StringBuilder();
    for (Placed p : PLACED.values()) {
      b.append(b.length() == 0 ? "" : "; ").append(p.id).append(' ').append(p.info.provider.flattenToShortString())
          .append(' ').append(p.w).append('x').append(p.h).append(" at ").append(p.x).append(',').append(p.y)
          .append(p.shown ? "" : " configuring").append(p.fits ? "" : " no room").append(" updates=").append(WidgetSystem.updates(app, p.id));
    }
    if (pin != null) b.append(b.length() == 0 ? "" : "; ").append("asks to pin ").append(pin.provider.flattenToShortString());
    return b.toString();
  }

  /** All of it for a program, as one line of JSON. Sizes are in dp and cells; -1: no limit. */
  private static String info(Application app) {
    JsonOut o = new JsonOut(1024).obj().key("providers").arr();
    float density = app.getResources().getDisplayMetrics().density;
    for (AppWidgetProviderInfo p : providers(app)) {
      o.obj().key("provider").str(p.provider.getClassName()).key("label").str(p.loadLabel(app.getPackageManager()));
      CharSequence description = p.loadDescription(app);
      if (description != null) o.key("description").str(description.toString());
      o.key("minWidthDp").num(Math.round(p.minWidth / density)).key("minHeightDp").num(Math.round(p.minHeight / density));
      cells(o, "span", size(app, p));
      cells(o, "minSpan", least(app, p));
      cells(o, "maxSpan", most(app, p));
      boolean wide = (p.resizeMode & AppWidgetProviderInfo.RESIZE_HORIZONTAL) != 0, tall = (p.resizeMode & AppWidgetProviderInfo.RESIZE_VERTICAL) != 0;
      o.key("resizeMode").str(wide && tall ? "horizontal|vertical" : wide ? "horizontal" : tall ? "vertical" : "none")
          .key("updatePeriodMillis").num(p.updatePeriodMillis);
      resource(app, o, "initialLayout", p.initialLayout);
      resource(app, o, "previewLayout", p.previewLayout);
      resource(app, o, "previewImage", p.previewImage);
      if (p.configure != null) o.key("configure").str(p.configure.getClassName());
      o.key("features").arr();
      if ((p.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_RECONFIGURABLE) != 0) o.str("reconfigurable");
      if ((p.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_HIDE_FROM_PICKER) != 0) o.str("hideFromPicker");
      if ((p.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_CONFIGURATION_OPTIONAL) != 0) o.str("configurationOptional");
      o.endArr().key("generatedPreview").bool(p.generatedPreviewCategories != 0)
          .key("placed").num(manager(app).getAppWidgetIds(p.provider).length).endObj();
    }
    o.endArr().key("widgets").arr();
    for (Placed p : PLACED.values()) {
      o.obj().key("widgetId").num(p.id).key("provider").str(p.info.provider.getClassName())
          .key("label").str(p.info.loadLabel(app.getPackageManager())).key("state").str(!p.shown ? "configuring" : p.fits ? "placed" : "noRoom")
          .key("cellX").num(p.x).key("cellY").num(p.y).key("spanX").num(p.w).key("spanY").num(p.h)
          .key("widthDp").num(dp(p.w)).key("heightDp").num(dp(p.h));
      o.key("updates").num(WidgetSystem.updates(app, p.id));
      if (WidgetSystem.lastUpdate(app, p.id) >= 0) o.key("lastUpdateUptimeMs").num(WidgetSystem.lastUpdate(app, p.id));
      resource(app, o, "layout", WidgetSystem.layout(app, p.id, new SizeF(dp(p.w), dp(p.h))));
      AppWidgetHostView view = current == null ? null : current.grid().views.get(p.id);
      if (view != null && p.fits && view.isLaidOut()) {
        int[] at = new int[2];
        view.getLocationInWindow(at);
        o.ints("bounds", at[0], at[1], at[0] + view.getWidth(), at[1] + view.getHeight());
      }
      o.endObj();
    }
    o.endArr();
    if (pin != null) o.key("pinRequest").str(pin.provider.getClassName());
    return o.key("shown").bool(current != null).endObj().b.toString();
  }

  private static void cells(JsonOut o, String key, int[] span) {
    o.ints(key, span[0] == Integer.MAX_VALUE ? -1 : span[0], span[1] == Integer.MAX_VALUE ? -1 : span[1]);
  }

  private static void resource(Application app, JsonOut o, String key, int id) {
    if (id == 0) return;
    String name;
    try {
      name = isResourceId(id) ? app.getResources().getResourceEntryName(id) : "0x" + Integer.toHexString(id);
    } catch (Resources.NotFoundException e) {
      name = "0x" + Integer.toHexString(id);
    }
    o.key(key).str(name);
  }

  /** {@link Nodes#isResourceId}, which the ART engine's build of this file does not have. */
  private static boolean isResourceId(int id) {
    int pkg = id >>> 24;
    return pkg != 0 && pkg != 0xff && (id & 0x00ff0000) != 0;
  }

  /** PROVIDER as --activity takes one: PKG/.Widget, .Widget, a full class name, or a simple name only one has. */
  private static AppWidgetProviderInfo find(Application app, String asked) {
    String pkg = app.getPackageName();
    String wanted = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (wanted.startsWith(".")) wanted = pkg + wanted;
    List<AppWidgetProviderInfo> simple = new ArrayList<>();
    List<String> all = new ArrayList<>();
    for (AppWidgetProviderInfo p : providers(app)) {
      String name = p.provider.getClassName();
      if (name.equals(wanted)) return p;
      if (name.endsWith("." + wanted)) simple.add(p);
      all.add(p.provider.flattenToShortString());
    }
    if (simple.size() == 1) return simple.get(0);
    throw new IllegalArgumentException(simple.size() > 1 ? asked + " could be more than one of " + String.join(", ", all)
        : "no widget " + asked + (all.isEmpty() ? " (the app has none)" : "; the app has " + String.join(", ", all)));
  }

  private static Placed widget(String id) {
    Placed p = id.matches("\\d{1,9}") ? PLACED.get(Integer.parseInt(id)) : null;
    if (p == null) throw new IllegalArgumentException("no widget " + id + (PLACED.isEmpty() ? ": none is placed" : "; there are " + PLACED.keySet()));
    return p;
  }

  private static int[] pair(String text, String separator) {
    String[] parts = text.split(separator);
    if (parts.length != 2 || !parts[0].matches("\\d{1,3}") || !parts[1].matches("\\d{1,3}")) throw new IllegalArgumentException(USAGE);
    return new int[] {Integer.parseInt(parts[0]), Integer.parseInt(parts[1])};
  }

  // Cells

  static int dp(int cells) {
    return cells * CELL + (cells - 1) * GAP;
  }

  /** The fewest cells that hold a size: a launcher gives no widget less than its minimum. */
  private static int cells(int px, float density) {
    return Math.max(1, (int) Math.ceil((px / density + GAP) / (CELL + GAP) - 0.01));
  }

  /** The size a new widget gets: the target cells it names (Android 12), or what holds its minimum. */
  private static int[] size(Context c, AppWidgetProviderInfo p) {
    float density = c.getResources().getDisplayMetrics().density;
    return new int[] {p.targetCellWidth > 0 ? p.targetCellWidth : cells(p.minWidth, density),
        p.targetCellHeight > 0 ? p.targetCellHeight : cells(p.minHeight, density)};
  }

  private static int[] least(Context c, AppWidgetProviderInfo p) {
    float density = c.getResources().getDisplayMetrics().density;
    int[] size = size(c, p);
    if ((p.resizeMode & AppWidgetProviderInfo.RESIZE_HORIZONTAL) != 0) size[0] = Math.min(size[0], cells(p.minResizeWidth, density));
    if ((p.resizeMode & AppWidgetProviderInfo.RESIZE_VERTICAL) != 0) size[1] = Math.min(size[1], cells(p.minResizeHeight, density));
    return size;
  }

  private static int[] most(Context c, AppWidgetProviderInfo p) {
    float density = c.getResources().getDisplayMetrics().density;
    int[] size = size(c, p);
    if ((p.resizeMode & AppWidgetProviderInfo.RESIZE_HORIZONTAL) != 0) {
      size[0] = p.maxResizeWidth <= 0 ? Integer.MAX_VALUE : Math.max(size[0], (int) ((p.maxResizeWidth / density + GAP) / (CELL + GAP)));
    }
    if ((p.resizeMode & AppWidgetProviderInfo.RESIZE_VERTICAL) != 0) {
      size[1] = p.maxResizeHeight <= 0 ? Integer.MAX_VALUE : Math.max(size[1], (int) ((p.maxResizeHeight / density + GAP) / (CELL + GAP)));
    }
    return size;
  }

  private static void checkSize(Context c, AppWidgetProviderInfo p, int w, int h) {
    int[] least = least(c, p), most = most(c, p);
    if (w >= least[0] && h >= least[1] && w <= most[0] && h <= most[1]) return;
    throw new IllegalArgumentException(p.provider.getShortClassName() + " cannot be " + w + "x" + h + ": it goes from " + least[0] + "x" + least[1]
        + " to " + (most[0] == Integer.MAX_VALUE ? "any" : most[0]) + "x" + (most[1] == Integer.MAX_VALUE ? "any" : most[1]));
  }

  private static Rect bars(WindowInsets insets) {
    android.graphics.Insets i = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
    return new Rect(i.left, i.top, i.right, i.bottom);
  }

  /** The home screen's columns and rows, between the system bars. */
  private static int[] grid(Context c) {
    android.util.DisplayMetrics m = c.getResources().getDisplayMetrics();
    Rect bars = current == null ? bars(c.getSystemService(android.view.WindowManager.class).getCurrentWindowMetrics().getWindowInsets()) : current.grid().bars;
    Launcher launcher = WidgetSystem.launcher();
    int below = launcher == null ? 0 : launcher.below();
    int width = Math.round((m.widthPixels - bars.left - bars.right) / m.density), height = Math.round((m.heightPixels - bars.top - bars.bottom) / m.density);
    return new int[] {Math.max(1, (width - 2 * SIDE + GAP) / (CELL + GAP)), Math.max(1, (height - below - 2 * SIDE + GAP) / (CELL + GAP))};
  }

  private static boolean free(int[] grid, int x, int y, int w, int h, Placed but) {
    if (x + w > grid[0] || y + h > grid[1]) return false;
    for (Placed p : PLACED.values()) {
      if (p != but && p.fits && x < p.x + p.w && p.x < x + w && y < p.y + p.h && p.y < y + h) return false;
    }
    return true;
  }

  private static int[] place(Context c, int w, int h, int[] at, Placed but) {
    int[] grid = grid(c);
    if (at != null) {
      if (free(grid, at[0], at[1], w, h, but)) return at;
      throw new IllegalStateException("no room for " + w + "x" + h + " at " + at[0] + "," + at[1] + " (the home screen is " + grid[0] + "x" + grid[1] + ")");
    }
    for (int y = 0; y < grid[1]; y++) {
      for (int x = 0; x < grid[0]; x++) if (free(grid, x, y, w, h, but)) return new int[] {x, y};
    }
    throw new IllegalStateException("no room for " + w + "x" + h + " on the home screen, which is " + grid[0] + "x" + grid[1] + " (widget remove ID)");
  }

  /**
   * Where each widget is once the home screen has another size, as when it is turned: where the user put it, if that is on it, and else
   * at the first free place, smaller if it resizes and has no other. One without any is not shown until there is room.
   */
  private static void arrange(Context c) {
    if (PLACED.isEmpty()) return;
    int[] grid = grid(c);
    if (Arrays.equals(grid, arranged)) return;
    arranged = grid;
    Map<Placed, int[]> sizes = new LinkedHashMap<>();
    for (Placed p : PLACED.values()) {
      sizes.put(p, new int[] {p.w, p.h});
      p.fits = false;
    }
    for (Placed p : PLACED.values()) if (free(grid, p.own[0], p.own[1], p.own[2], p.own[3], p)) p.at(p.own[0], p.own[1], p.own[2], p.own[3]);
    for (Placed p : PLACED.values()) if (!p.fits) findPlace(c, grid, p);
    // (Later: this may be a layout pass.)
    sizes.forEach((p, was) -> {
      if (was[0] != p.w || was[1] != p.h) main().post(() -> tellSize(c, p));
    });
  }

  private static void findPlace(Context c, int[] grid, Placed p) {
    int[] least = least(c, p.info);
    for (int h = p.own[3]; h >= Math.min(least[1], p.own[3]); h--) {
      for (int w = p.own[2]; w >= Math.min(least[0], p.own[2]); w--) {
        for (int y = 0; y + h <= grid[1]; y++) {
          for (int x = 0; x + w <= grid[0]; x++) {
            if (!free(grid, x, y, w, h, p)) continue;
            p.at(x, y, w, h);
            return;
          }
        }
      }
    }
  }

  /** Room was made, which a widget without any may take. */
  private static void roomMade() {
    for (Placed p : PLACED.values()) if (!p.fits) arranged = null;
  }

  private static android.os.Handler main() {
    return new android.os.Handler(android.os.Looper.getMainLooper());
  }

  private static void tellSize(Context c, Placed p) {
    if (PLACED.containsKey(p.id)) AppWidgetManager.getInstance(c).updateAppWidgetOptions(p.id, options(p.w, p.h));
  }

  /** What a launcher tells the widget about its size: one size, as the cells do not change with the orientation here. */
  private static Bundle options(int w, int h) {
    Bundle b = new Bundle();
    b.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, dp(w));
    b.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, dp(w));
    b.putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, dp(h));
    b.putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, dp(h));
    b.putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, new ArrayList<>(List.of(new SizeF(dp(w), dp(h)))));
    return b;
  }

  // What the user does

  private static AppWidgetHost host(Application app) {
    if (host == null) {
      host = new AppWidgetHost(app, HOST_ID) {
        @Override
        public void onAppWidgetRemoved(int id) {
          Placed p = PLACED.get(id);
          if (p != null) deleted(p);
        }
      };
    }
    return host;
  }

  private static String add(Application app, Consumer<Intent> start, String[] a) {
    AppWidgetProviderInfo p = find(app, a[2]);
    int[] size = null, at = null;
    for (int i = 3; i < a.length; i++) {
      if (a[i].contains("x") && size == null) size = pair(a[i], "x");
      else if (at == null) at = pair(a[i], ",");
      else return usage();
    }
    return "ok " + add(app, start, p, size, at, false).id;
  }

  private static Placed add(Application app, Consumer<Intent> start, AppWidgetProviderInfo p, int[] size, int[] at, boolean pinned) {
    checkSettingsAnswered();
    if (size == null) size = size(app, p);
    checkSize(app, p, size[0], size[1]);
    int[] cell = place(app, size[0], size[1], at, null);
    int id = host(app).allocateAppWidgetId();
    if (!manager(app).bindAppWidgetIdIfAllowed(id, p.provider, options(size[0], size[1]))) {
      host(app).deleteAppWidgetId(id);
      throw new IllegalStateException("the widget could not be bound");
    }
    Placed placed = new Placed(id, p);
    placed.at(cell[0], cell[1], size[0], size[1]);
    placed.own = new int[] {cell[0], cell[1], size[0], size[1]};
    placed.shown = pinned || !WidgetSystem.configuresFirst(p);  // no settings for one the app pins, as requestPinAppWidget's documentation has it
    PLACED.put(id, placed);
    if (pinned) WidgetSystem.configured(id);
    if (!placed.shown) toConfigure = placed;
    show(app, start);
    return placed;
  }

  private static String resize(Application app, Placed p, int[] size) {
    checkSize(app, p.info, size[0], size[1]);
    place(app, size[0], size[1], new int[] {p.x, p.y}, p);
    p.at(p.x, p.y, size[0], size[1]);
    p.own = new int[] {p.x, p.y, p.w, p.h};
    tellSize(app, p);
    roomMade();
    if (current != null) current.refresh();
    return "ok";
  }

  private static String move(Application app, Placed p, int[] at) {
    place(app, p.w, p.h, at, p);
    p.at(at[0], at[1], p.w, p.h);
    p.own = new int[] {p.x, p.y, p.own[2], p.own[3]};
    roomMade();
    if (current != null) current.refresh();
    return "ok";
  }

  private static String update(Application app, Collection<Placed> widgets) {
    if (widgets.isEmpty()) return Answers.failed("error: no widget is placed (widget add PROVIDER)");
    Map<ComponentName, List<Integer>> ids = new LinkedHashMap<>();
    for (Placed p : widgets) ids.computeIfAbsent(p.info.provider, k -> new ArrayList<>()).add(p.id);
    ids.forEach((provider, its) -> WidgetSystem.askForUpdate(app, provider, its.stream().mapToInt(i -> i).toArray()));
    return "ok";
  }

  /** The widget's settings again, which a launcher offers for one that is reconfigurable. */
  private static String configure(Application app, Consumer<Intent> start, Placed p) {
    if (p.info.configure == null) return Answers.failed("error: " + p.info.provider.getShortClassName() + " has no configure activity");
    if (p.shown && (p.info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_RECONFIGURABLE) == 0) {
      return Answers.failed("error: " + p.info.provider.getShortClassName() + " is not reconfigurable");
    }
    checkSettingsAnswered();
    toConfigure = p;
    show(app, start);
    return "ok";
  }

  /** By the app: a provider may delete its own. That does not unlock the phone: settings behind the lock screen stay until the user leaves them. */
  private static void deleted(Placed p) {
    Launcher launcher = WidgetSystem.launcher();
    if (configuring == p && launcher != null && launcher.locked()) configuring = null;
    remove(p);
  }

  private static void remove(Placed p) {
    PLACED.remove(p.id);
    roomMade();
    if (toConfigure == p) toConfigure = null;
    if (host != null) host.deleteAppWidgetId(p.id);
    if (current != null) current.refresh();
    if (configuring != p) return;
    configuring = null;
    Launcher launcher = WidgetSystem.launcher();
    if (launcher != null) launcher.showHome();  // which leaves them
    else if (current instanceof HomeActivity) WidgetSystem.finishChild((HomeActivity) current, CONFIGURE + p.id);
  }

  /** The app's activities are gone, and those that were to start: a widget still without its settings goes, too, and so does a request to pin one. */
  static void restarted() {
    pin = null;
    settingsGone();
  }

  /** Nobody hears of the answer to a widget's settings any more. */
  private static void settingsGone() {
    toConfigure = configuring = null;
    for (Placed p : List.copyOf(PLACED.values())) if (!p.shown) remove(p);
  }

  /** A home screen under a widget's settings waits for their answer: a new one would never get it. */
  private static void checkSettingsAnswered() {
    if (toConfigure != null) throw new IllegalStateException("the settings of widget " + toConfigure.id + " are about to open");
    checkSettingsOpen();
  }

  private static void checkSettingsOpen() {
    for (Placed p : PLACED.values()) {
      if ((!p.shown || p == configuring) && p != toConfigure) {
        throw new IllegalStateException("the settings of widget " + p.id + " are open: save them, leave them with Back, or widget remove " + p.id);
      }
    }
  }

  /** The user is through with widget ID's settings. */
  private static void settled(int id, boolean ok) {
    if (configuring != null && configuring.id == id) configuring = null;
    Placed p = PLACED.get(id);
    if (p == null || p.shown) return;
    if (ok) {
      p.shown = true;
      WidgetSystem.configured(p.id);
      if (current != null) current.refresh();
    } else {
      remove(p);  // Back out of the settings: a launcher drops the widget
    }
  }

  private static void startConfigure() {
    Placed p = toConfigure;
    toConfigure = null;
    if (p == null) return;
    if (p.info.configure == null) settled(p.id, true);  // the app took them away meanwhile
    else {
      configuring = p;
      current.configure(WidgetSystem.configureIntent(p.info, p.id), p.id);
    }
  }

  private static void show(Application app, Consumer<Intent> start) {
    checkSettingsOpen();
    Launcher launcher = WidgetSystem.launcher();
    if (launcher != null) launcher.showHome();
    if (current != null && current.inFront()) {
      current.refresh();
      startConfigure();
      if (pin != null) current.ask();
      return;
    }
    // One that the app's screens cover comes up anew: a launcher's own task would come over them and leave them as they are.
    if (current instanceof HomeActivity) {
      current.closeDialog();  // the new one asks again
      ((HomeActivity) current).finish();
      current = null;
    }
    WidgetSystem.declare(app, HomeActivity.class);
    start.accept(new Intent().setClassName(app.getPackageName(), HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
  }

  /** The app's requestPinAppWidget: the launcher asks the user. False while it asks already. Called on any thread. */
  static boolean requestPin(Application app, ComponentName provider, Bundle extras, IntentSender result) {
    PinRequest asked = new PinRequest(provider, extras, result);
    synchronized (WidgetScreen.class) {
      if (pin != null) return false;
      pin = asked;
    }
    main().post(() -> {
      if (pin != asked) return;  // a restart came first
      try {
        Launcher launcher = WidgetSystem.launcher();
        pinOverApp = launcher != null && launcher.appInFront();
        if (launcher != null && launcher.locked()) return;  // asked at the next visit to the home screen (shownOn)
        show(app, app::startActivity);
      } catch (IllegalStateException e) {
        stay();
        asked.waits = true;
        System.err.println("[apksim] widget: asked to pin " + provider.flattenToShortString() + ", but " + e.getMessage());  // asked once they are answered
      }
    });
    return true;
  }

  private static String answerPin(Application app, Consumer<Intent> start, boolean yes) {
    PinRequest asked = pin;
    if (asked == null) return Answers.failed("error: the app asked to pin no widget");
    Placed placed = yes ? add(app, start, find(app, asked.provider.getClassName()), null, null, true) : null;  // no room: the request stays
    pin = null;
    if (current != null) current.closeDialog();
    Launcher launcher = WidgetSystem.launcher();
    if (pinOverApp && launcher != null) launcher.showApp();
    if (!yes) return "ok";
    if (asked.result != null) {
      Intent fill = new Intent();
      if (asked.extras != null) fill.putExtras(asked.extras);
      try {
        asked.result.sendIntent(app, 0, fill.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, placed.id), null, null);
      } catch (IntentSender.SendIntentException e) {
        System.err.println("[apksim] widget: the app's answer to a pinned widget could not be sent: " + e);
      }
    }
    return "ok " + placed.id;
  }

  /** The widget the app asks to pin, or null. */
  static CharSequence asked(Application app) {
    PinRequest asked = pin;
    if (asked == null) return null;
    for (AppWidgetProviderInfo p : providers(app)) if (p.provider.equals(asked.provider)) return p.loadLabel(app.getPackageManager());
    return asked.provider.getClassName();
  }

  // On the phone's home screen (--launcher)

  /** HOME is on the screen now, or none is any more. */
  static void shownOn(Application app, Home home) {
    if (home == null && current != null && !PLACED.isEmpty()) host(app).stopListening();
    current = home;
    if (home == null) return;
    home.refresh();
    if (pin != null) home.ask();  // one that waited for a widget's settings, or whose question went with the screen it was on
  }

  /** The user is on the home screen of their own accord, and stays there whatever the answer is. */
  static void stay() {
    pinOverApp = false;
  }

  /** What HOME's refresh does. */
  static void refresh(Application app, Grid grid) {
    if (grid.refresh()) host(app).startListening();
  }

  /** HOME's {@link Home#configure}. */
  static void configure(Intent intent, int widget) {
    WidgetSystem.launcher().configure(intent, ok -> settled(widget, ok));
  }

  /** The names of the app's widgets to choose from, by what `widget add` takes. */
  static Map<String, CharSequence> choices(Application app) {
    Map<String, CharSequence> out = new LinkedHashMap<>();
    for (AppWidgetProviderInfo p : providers(app)) {
      if ((p.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_HIDE_FROM_PICKER) == 0) out.put(p.provider.getClassName(), p.loadLabel(app.getPackageManager()));
    }
    return out;
  }

  static boolean reconfigurable(Context c, int id) {
    renew(c);
    Placed p = PLACED.get(id);
    return p != null && p.info.configure != null && (p.info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_RECONFIGURABLE) != 0;
  }

  /** The home screen. Made by Host's stack from {@link #show}. */
  public static final class HomeActivity extends Activity implements Home {
    private Grid grid;
    /** False while a widget's settings or something else covers it. */
    private boolean inFront;
    private AlertDialog dialog;
    /** What {@link #dialog} asks about. */
    private PinRequest asking;

    @Override
    protected void onCreate(Bundle state) {
      super.onCreate(state);
      grid = new Grid(this);
      setContentView(grid);
      if (current != null && state == null) finish();  // two were asked for at the same moment: the first shows what both did
      else current = this;
    }

    @Override
    protected void onStart() {
      super.onStart();
      if (current != this) return;
      refresh();
      host(getApplication()).startListening();
    }

    @Override
    protected void onResume() {
      super.onResume();
      if (current != this) return;
      inFront = true;
      startConfigure();
      ask();
    }

    @Override
    protected void onPause() {
      inFront = false;
      super.onPause();
    }

    @Override
    protected void onStop() {
      if (current == this || current == null) host(getApplication()).stopListening();
      super.onStop();
    }

    @Override
    protected void onDestroy() {
      if (dialog != null && pin == asking && !isChangingConfigurations()) pin = null;  // left without an answer: the launcher's "Cancel"
      closeDialog();
      if (current == this) {
        current = null;
        // Gone with a widget's settings above it (the app cleared its task), and with a request that waited for them. Another
        // one is of an activity that is in front again already.
        if (isFinishing()) {
          if (pin != null && pin.waits) pin = null;
          settingsGone();
        }
      }
      super.onDestroy();
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
      super.onActivityResult(request, result, data);
      if (request > CONFIGURE) settled(request - CONFIGURE, result == RESULT_OK);
    }

    @Override
    public Grid grid() {
      return grid;
    }

    @Override
    public boolean inFront() {
      return inFront && !isFinishing();
    }

    @Override
    public void configure(Intent intent, int widget) {
      startActivityForResult(intent, CONFIGURE + widget);
    }

    @Override
    public void ask() {
      if (pin == null) return;
      if (dialog != null) {
        if (pin != asking) pin.waits = true;  // for the user to read why the last one had no room
        return;
      }
      asking = pin;
      dialog = new AlertDialog.Builder(this).setTitle("Add to home screen?")
          .setMessage(asked(getApplication()))
          .setPositiveButton("Add", (d, which) -> {
            String answer = command(getApplication(), this::startActivity, new String[] {"widget", "pin", "accept"});
            if (!answer.startsWith("error")) return;
            pin = null;  // the question is gone, and the app may ask again
            dialog = new AlertDialog.Builder(this).setMessage(answer.substring(answer.indexOf(' ') + 1)).setPositiveButton(android.R.string.ok, null)
                .setOnDismissListener(this::dismissed).show();
          })
          .setNegativeButton("Cancel", (d, which) -> pin = null)
          .setOnCancelListener(d -> pin = null)
          .setOnDismissListener(this::dismissed)
          .show();
    }

    private void dismissed(android.content.DialogInterface d) {
      if (dialog != d) return;
      dialog = null;
      if (inFront()) ask();
    }

    @Override
    public void closeDialog() {
      if (dialog != null) dialog.dismiss();
      dialog = null;
    }

    @Override
    public void refresh() {
      grid.refresh();
    }
  }

  static final class Grid extends FrameLayout {
    private final Rect bars = new Rect();
    private final Map<Integer, AppWidgetHostView> views = new LinkedHashMap<>();

    Grid(Context context) {
      super(context);
      setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[] {0xFF3B5B7E, 0xFF7A6A8F, 0xFFC08A86}));
    }

    @Override
    public WindowInsets onApplyWindowInsets(WindowInsets insets) {
      android.graphics.Insets now = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
      bars.set(now.left, now.top, now.right, now.bottom);
      requestLayout();
      return insets;
    }

    /** The widget under a point of this view, or 0. */
    int at(float x, float y) {
      for (Map.Entry<Integer, AppWidgetHostView> e : views.entrySet()) {
        View v = e.getValue();
        if (x >= v.getLeft() && x < v.getRight() && y >= v.getTop() && y < v.getBottom()) return e.getKey();
      }
      return 0;
    }

    View view(int id) {
      return views.get(id);
    }

    /** False: there is no widget. */
    boolean refresh() {
      renew(getContext());
      views.entrySet().removeIf(e -> {
        Placed p = PLACED.get(e.getKey());
        if (p != null && p.shown) return false;
        removeView(e.getValue());
        return true;
      });
      for (Placed p : PLACED.values()) {
        if (!p.shown || views.containsKey(p.id)) continue;
        AppWidgetHostView view = host.createView(getContext(), p.id, p.info);
        view.setPadding(0, 0, 0, 0);  // the cell is the widget's, as in the launchers of Android 12 and later
        views.put(p.id, view);
        addView(view);
      }
      requestLayout();
      return !views.isEmpty();
    }

    @Override
    protected void onMeasure(int width, int height) {
      float density = getResources().getDisplayMetrics().density;
      if (current != null && current.grid() == this) arrange(getContext());
      views.forEach((id, view) -> {
        Placed p = PLACED.get(id);
        view.setVisibility(p.fits ? VISIBLE : INVISIBLE);
        view.measure(MeasureSpec.makeMeasureSpec(p.fits ? Math.round(dp(p.w) * density) : 0, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(p.fits ? Math.round(dp(p.h) * density) : 0, MeasureSpec.EXACTLY));
      });
      setMeasuredDimension(MeasureSpec.getSize(width), MeasureSpec.getSize(height));
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
      float density = getResources().getDisplayMetrics().density;
      int[] grid = grid(getContext());
      int left = bars.left + Math.round((r - l - bars.left - bars.right - dp(grid[0]) * density) / 2);
      int top = bars.top + Math.round(SIDE * density);
      views.forEach((id, view) -> {
        Placed p = PLACED.get(id);
        int x = left + Math.round(p.x * (CELL + GAP) * density), y = top + Math.round(p.y * (CELL + GAP) * density);
        view.layout(x, y, x + view.getMeasuredWidth(), y + view.getMeasuredHeight());
        round(view, ROUND * density);
      });
    }

    /**
     * Android 12 and later: the launcher rounds the corners of a widget's background, the one view with that id or else
     * what is drawn ({@link #drawn}). One that has the id and clips to its outline has round corners of its own. As
     * Launcher3's RoundedCornerEnforcement does.
     */
    private static void round(AppWidgetHostView widget, float radius) {
      List<View> named = new ArrayList<>();
      named(widget, named);
      View background = named.size() == 1 ? named.get(0) : widget.getChildCount() == 0 ? null : drawn(widget.getChildAt(0));
      if (background == null) background = widget;
      boolean own = background.getId() == android.R.id.background && background.getClipToOutline();
      widget.setClipToOutline(!own);
      if (own) return;
      Rect bounds = new Rect(0, 0, background.getWidth(), background.getHeight());
      if (background != widget) widget.offsetDescendantRectToMyCoords(background, bounds);
      widget.setOutlineProvider(WidgetSystem.rounded(bounds, radius));
    }

    private static void named(View view, List<View> out) {
      if (view.getId() == android.R.id.background) out.add(view);
      else if (view instanceof ViewGroup group) for (int i = 0; i < group.getChildCount(); i++) named(group.getChildAt(i), out);
    }

    /** The view that draws something, the nearest one around them if several do, or null. */
    private static View drawn(View view) {
      if (view.getVisibility() != VISIBLE) return null;
      if (!view.willNotDraw() || view.getForeground() != null || view.getBackground() != null) return view;
      View found = null;
      if (view instanceof ViewGroup group) {
        for (int i = 0; i < group.getChildCount(); i++) {
          View child = drawn(group.getChildAt(i));
          if (child != null && found != null) return group;
          if (child != null) found = child;
        }
      }
      return found;
    }
  }
}
