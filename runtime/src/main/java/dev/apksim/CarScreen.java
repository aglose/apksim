package dev.apksim;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ResolveInfo;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.graphics.drawable.RippleDrawable;
import android.os.Bundle;
import android.text.Editable;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.TextPaint;
import android.text.TextWatcher;
import android.text.method.LinkMovementMethod;
import android.text.style.ClickableSpan;
import android.text.style.ForegroundColorSpan;
import android.text.style.ImageSpan;
import android.text.style.URLSpan;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.CompoundButton;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.RadioButton;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import dev.apksim.CarWire.Node;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Locale;
import java.util.function.Consumer;
import java.util.function.Supplier;
import org.robolectric.Shadows;

/**
 * The car's screen for a Car App Library app: the `car` control command, and what a car's host draws of the templates the
 * app sends. {@link CarHost} has the session. The templates are plain views, so `nodes`, `tap-text` and screenshots
 * treat it as any screen; the layout is this host's, as each car maker's host has its own.
 *
 * <p>An activity on the app's stack, as {@link WearTiles.TileActivity} is. Nothing here is loaded before the command
 * is used. docs/internals/car-apps.md.
 */
final class CarScreen {
  private static final String USAGE = "usage: car [status | info | list | show [SERVICE] | back | finish]";
  private static final int BACKGROUND = 0xFF101316, SURFACE = 0xFF22272D, ON_SURFACE = 0xFFE8EAED, SECONDARY = 0xFFA6ADB5, ACCENT = 0xFF8AB4F8,
      ERROR = 0xFFF28B82, LAND = 0xFF1B2A33;
  /** Action's types (Action.TYPE_*): a standard one has no title. */
  private static final int APP_ICON = 65538, BACK = 65539, PAN = 65540, COMPOSE = 65541;

  private static HostActivity current;
  /** In the screen's Intent, the service it shows: a checkpoint keeps it (FlightRecorder). */
  private static final String SERVICE = "dev.apksim.car";

  private CarScreen() {}

  static String command(Application app, Consumer<Intent> start, String[] a) {
    String sub = a.length > 1 ? a[1] : "status";
    try {
      return switch (sub) {
        case "status" -> current == null ? "no car screen" : current.status();
        case "info" -> info(app);
        case "list" -> list(app);
        case "show" -> show(app, start, a.length > 2 ? a[2] : null);
        case "back" -> {
          shown().onBackPressed();
          yield "ok";
        }
        case "finish" -> {
          shown().finish();
          yield "ok";
        }
        default -> Answers.failed(USAGE);
      };
    } catch (IllegalArgumentException | IllegalStateException e) {
      return Answers.failed("error: " + e.getMessage());
    }
  }

  private static HostActivity shown() {
    if (current == null) throw new IllegalStateException("no car screen (car show)");
    return current;
  }

  /** The app's CarAppServices. */
  private static List<ComponentName> services(Application app) {
    List<ComponentName> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryIntentServices(new Intent(CarHost.SERVICE).setPackage(app.getPackageName()), 0)) {
      out.add(new ComponentName(r.serviceInfo.packageName, r.serviceInfo.name));
    }
    return out;
  }

  private static String list(Application app) {
    List<ComponentName> all = services(app);
    if (all.isEmpty()) return "car: none (no service of " + CarHost.SERVICE + ")";
    return "car: " + String.join("; ", all.stream().map(c -> c.flattenToShortString()).toList());
  }

  private static String info(Application app) {
    JsonOut o = new JsonOut(256).obj().key("services").arr();
    for (ComponentName c : services(app)) o.str(c.getClassName());
    o.endArr().key("shown").bool(current != null);
    if (current != null) {
      o.key("service").str(current.service.getClassName()).key("templates").num(current.host.templates);
      if (current.kind != null) o.key("template").str(current.kind);
      if (current.title != null) o.key("title").str(current.title);
      if (current.error != null) o.key("error").str(current.error);
      if (current.alert != null) o.key("alert").str(String.valueOf(current.plain(current.alert.node("mTitle"))));
      o.key("drawsMap").bool(current.host.drawsMap());
    }
    return o.endObj().b.toString();
  }

  private static String show(Application app, Consumer<Intent> start, String asked) {
    List<ComponentName> all = services(app);
    if (all.isEmpty()) throw new IllegalStateException("the app has no car app (no service of " + CarHost.SERVICE + ")");
    ComponentName found = asked == null ? all.get(0) : null;
    for (ComponentName c : all) {
      if (found == null && (c.getClassName().equals(asked) || c.flattenToShortString().equals(asked) || c.getShortClassName().equals(asked)
          || c.getClassName().endsWith("." + asked))) found = c;
    }
    if (found == null) throw new IllegalArgumentException("no car app " + asked + "; the app has " + list(app).substring(5));
    if (current != null && current.isResumed() && current.error == null && current.service.equals(found)) return "ok";
    if (current != null) {
      current.host.stop();  // now, not when the screen goes: the service bound again before that would go on with its old session
      current.finish();
    }
    start.accept(new Intent().setComponent(register(app)).putExtra(SERVICE, found).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    return "ok";
  }

  /** Tells the package manager of the screen, as an activity of the app's; also in a process that restores it. */
  private static ComponentName register(Application app) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = HostActivity.class.getName();
    info.theme = android.R.style.Theme_DeviceDefault_NoActionBar;
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;
    info.privateFlags = ActivityInfo.PRIVATE_FLAG_DISABLE_ON_BACK_INVOKED_CALLBACK;  // Back is onBackPressed's, whatever the app has
    info.configChanges = -1;  // the session is told of a change, as a car's host tells it; the screen stays
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
    return new ComponentName(info.packageName, info.name);
  }

  /** The car's screen. Made by Host's stack from {@link #show}. */
  public static final class HostActivity extends Activity implements CarHost.Screen, SurfaceHolder.Callback {
    private ComponentName service;
    private CarHost host;
    private FrameLayout root;
    private SurfaceView map;
    /** What the template is drawn in, over the map. */
    private FrameLayout stage;
    private LinearLayout body;
    private ScrollView scroll;
    private String kind, title, error;
    private Node template, alert;
    /** The app's screens when the template came ({@link CarHost#screens}). */
    private int screens;
    private View alertView, toast;
    private EditText search;
    /** A sign-in's field. */
    private EditText input;
    /** What the field of either had in it, its first text included. */
    private java.util.Set<String> typed = java.util.Set.of();
    private LinearLayout results;
    private boolean panning;
    /** The tabs as they are on the screen, and the one they show. */
    private HorizontalScrollView tabs;
    private String tab;
    /** The car's own navigation or phone, over the app's template. */
    private View carApp;

    @Override
    protected void onCreate(Bundle state) {
      setTheme(android.R.style.Theme_DeviceDefault_NoActionBar);  // a process that restores the screen makes it before register
      super.onCreate(state);
      service = getIntent().getParcelableExtra(SERVICE, ComponentName.class);
      register(getApplication());
      root = new FrameLayout(this);
      root.setBackgroundColor(BACKGROUND);
      stage = new FrameLayout(this);
      root.addView(stage, new FrameLayout.LayoutParams(-1, -1));
      root.setOnApplyWindowInsetsListener((v, insets) -> {
        android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
        stage.setPadding(bars.left, bars.top, bars.right, bars.bottom);
        return insets;
      });
      setContentView(root);
      current = this;
      message("Starting the car app…", null);
      host = new CarHost(getApplication(), service, this);
      host.start();
    }

    @Override
    protected void onStart() {
      super.onStart();
      host.shown(true);
    }

    @Override
    protected void onResume() {
      super.onResume();
      host.resumed(true);
    }

    @Override
    protected void onPause() {
      host.resumed(false);
      super.onPause();
    }

    @Override
    protected void onStop() {
      host.shown(false);
      super.onStop();
    }

    @Override
    protected void onDestroy() {
      closeAlert();
      host.stop();
      if (current == this) current = null;
      super.onDestroy();
    }

    @Override
    public void onConfigurationChanged(Configuration configuration) {
      super.onConfigurationChanged(configuration);
      host.configurationChanged(configuration);
      tabs = null;  // of another width now
      if (template != null && error == null) template(template);
    }

    @Override
    public void onBackPressed() {
      if (carApp != null) closeCarApp();
      else if (error != null) finish();
      else host.back();
    }

    private String status() {
      StringBuilder b = new StringBuilder(service.flattenToShortString());
      if (error != null) return b.append(" error: ").append(error).toString();
      if (kind == null) return b.append(" starting").toString();
      b.append(' ').append(kind);
      if (title != null) b.append(" \"").append(title).append('"');
      if (alert != null) b.append(" alert \"").append(plain(alert.node("mTitle"))).append('"');
      return b.append(" templates=").append(host.templates).toString();
    }

    // CarHost.Screen

    @Override
    public void template(Node t) {
      boolean same = t.kind().equals(kind);
      Node last = template;
      int lastScreens = screens;
      screens = host.screens;
      if (!same || screens != lastScreens) tabs = null;
      // Pan mode is of the screen that was there, and of a template with a button that can end it.
      if (panning && (screens != lastScreens || !same || !canPan(t))) {
        host.send(panDelegate(last), 2, false);
        panning = false;
      }
      String before = title;
      error = null;
      template = t;
      kind = t.kind();
      title = plain(titleOf(card(t)));
      showMap(kind.equals("NavigationTemplate") || kind.startsWith("Map") || kind.endsWith("NavigationTemplate"));
      if (same && search != null && lastScreens == screens && sameSearch(last, t)) {  // the field stays, with the user's text and focus
        ViewGroup page = (ViewGroup) scroll.getParent();
        page.removeViewAt(0);
        page.addView(header(t), 0);
        found(searchOf(t));
        return;
      }
      if (same && kind.equals("SignInTemplate") && input != null && lastScreens == screens && sameInput(last.node("mSignInMethod"), t.node("mSignInMethod"))) {
        ViewGroup page = (ViewGroup) scroll.getParent();
        page.removeViewAt(0);
        page.addView(header(t), 0);
        LinearLayout to = (LinearLayout) input.getParent();
        int field = to.indexOfChild(input);
        to.removeViews(field + 1, to.getChildCount() - field - 1);
        to.removeViews(0, field);
        LinearLayout above = column();
        add(above, t.node("mInstructions"), 20, ON_SURFACE);
        to.addView(above, 0);
        afterInput(to, t);
        return;
      }
      // The same screen's stays where it was scrolled to: one pushed or popped under the same title starts at its top, and so does another tab, or a pane in a list's place.
      if (same && lastScreens == screens && Objects.equals(before, title)
          && Objects.equals(last.string("mActiveTabContentId"), t.string("mActiveTabContentId")) && scrolls(last).equals(scrolls(t))) redraw(t);
      else draw(t);
    }

    /** What the template's part that scrolls shows: the kind of the one in a map's card or in a tab, and of a MapTemplate its pane or its list. */
    private static String scrolls(Node t) {
      Node shown = t.kind().equals("TabTemplate") && tabContents(t) != null ? tabContents(t) : card(t);
      return shown.kind() + (shown.node("mPane") != null ? " pane" : "");
    }

    /** Draws a template again, scrolled to where it is. */
    private void redraw(Node t) {
      int at = scroll == null ? 0 : scroll.getScrollY();
      draw(t);
      ScrollView now = scroll;
      if (now != null) now.post(() -> now.scrollTo(0, at));
    }

    /**
     * Whether a search template updates the one on the screen, whose field then stays. Another screen's is deeper in the app's
     * stack, or less deep, or asks for something else, or starts with a text of its own: not one it sends back as it was typed.
     */
    private boolean sameSearch(Node last, Node t) {
      Node was = searchOf(last), now = searchOf(t);
      return was != null && now != null && Objects.equals(was.string("mSearchHint"), now.string("mSearchHint"))
          && Objects.equals(last.string("mActiveTabContentId"), t.string("mActiveTabContentId"))
          && !another(was.string("mInitialSearchText"), now.string("mInitialSearchText"));
    }

    /**
     * Whether a template's first text is that of another field: new, and never in this one. All that tells a screen put in
     * the place of the last one, as deep in the stack: the library gives each template a new id, a refresh too.
     */
    private boolean another(String was, String now) {
      return now != null && !now.isEmpty() && !now.equals(was) && !typed.contains(now);
    }

    /** The search of a template: itself, or what its tab shows. */
    private static Node searchOf(Node t) {
      Node search = t.kind().equals("TabTemplate") ? tabContents(t) : t;
      return search != null && search.kind().equals("SearchTemplate") ? search : null;
    }

    private static Node tabContents(Node t) {
      Node contents = t.node("mTabContents");
      return contents == null ? null : contents.node("mTemplate");
    }

    /** Likewise of a sign-in's field: an error the app adds as the user types leaves the text. */
    private boolean sameInput(Node last, Node method) {
      return last != null && method != null && last.kind().equals(method.kind())
          && Objects.equals(plain(last.node("mHint")), plain(method.node("mHint"))) && last.integer("mInputType", 1) == method.integer("mInputType", 1)
          && !another(plain(last.node("mDefaultValue")), plain(method.node("mDefaultValue")));
    }

    @Override
    public void failed(String why) {
      error = why;
      kind = null;
      showMap(false);
      message("The car app failed", why);
    }

    @Override
    public void finished() {
      finish();
    }

    @Override
    public void carApp(String name, String detail) {
      closeCarApp();
      LinearLayout page = column();
      page.setBackgroundColor(BACKGROUND);
      page.setClickable(true);
      LinearLayout header = row();
      header.setPadding(dp(16), dp(12), dp(16), dp(12));
      header.addView(icon(back(), 28, ON_SURFACE, v -> closeCarApp(), "Back"));
      header.addView(text(name, 24, ON_SURFACE), new LinearLayout.LayoutParams(0, -2, 1));
      page.addView(header);
      LinearLayout card = column();
      card.setPadding(dp(32), dp(16), dp(32), dp(16));
      card.addView(text(detail, 22, ON_SURFACE));
      card.addView(text("The car's own app opens here.", 16, SECONDARY));
      page.addView(card);
      carApp = page;
      stage.addView(page, new FrameLayout.LayoutParams(-1, -1));
    }

    private void closeCarApp() {
      if (carApp != null) stage.removeView(carApp);
      carApp = null;
    }

    @Override
    public void toast(CharSequence text, boolean isLong) {
      if (toast != null) stage.removeView(toast);
      TextView view = text(text, 18, BACKGROUND);
      view.setBackground(rounded(ON_SURFACE, 24));
      view.setPadding(dp(24), dp(12), dp(24), dp(12));
      FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
      at.bottomMargin = dp(32);
      stage.addView(view, at);
      toast = view;
      view.postDelayed(() -> {
        if (toast != view) return;
        stage.removeView(view);
        toast = null;
      }, isLong ? 3500 : 2000);  // NotificationManagerService's times
    }

    @Override
    public void alert(Node a) {
      // One with the same id is that alert, updated; another takes its place, which the app hears of.
      if (alert != null && alert.integer("mId", -1) != a.integer("mId", -1)) endAlert(alert, 0);
      closeAlert();
      alert = a;
      LinearLayout card = card();
      LinearLayout line = row();
      image(line, a.node("mIcon"), 40, ON_SURFACE);
      LinearLayout words = column();
      add(words, a.node("mTitle"), 20, ON_SURFACE);
      add(words, a.node("mSubtitle"), 16, SECONDARY);
      line.addView(words, new LinearLayout.LayoutParams(0, -2, 1));
      card.addView(line);
      card.addView(buttons(a.nodes("mActions"), () -> endAlert(a, 0)));
      card.setBackground(rounded(SURFACE, 20));
      alertView = card;
      FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(Math.min(dp(640), getResources().getDisplayMetrics().widthPixels), -2,
          Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
      at.bottomMargin = dp(16);
      stage.addView(card, at);
      if (a.get("mDuration") instanceof Long ms && ms > 0 && ms < Integer.MAX_VALUE) card.postDelayed(() -> endAlert(a, 1), ms);
    }

    @Override
    public void dismissAlert(int id) {
      if (alert != null && alert.integer("mId", -1) == id) endAlert(alert, 0);
    }

    /** 0: dismissed, else AlertCallback's reason for a cancel (1 the time ran out). */
    private void endAlert(Node a, int cancelled) {
      if (alert != a) return;
      closeAlert();
      Node callback = a.node("mCallbackDelegate");
      if (cancelled != 0) host.send(callback, 2, cancelled);
      host.send(callback, 3);
    }

    private void closeAlert() {
      if (alertView != null) stage.removeView(alertView);
      alertView = null;
      alert = null;
    }

    // The map's surface

    private void showMap(boolean app) {
      if (app && map == null) {
        map = new SurfaceView(this);
        map.getHolder().addCallback(this);
        map.setOnTouchListener(new MapTouch());
        root.addView(map, 0, new FrameLayout.LayoutParams(-1, -1));
      } else if (!app && map != null) {
        root.removeView(map);
        map = null;
        panning = false;
      }
    }

    @Override
    public void surfaceCreated(SurfaceHolder holder) {}

    @Override
    public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
      host.surface(holder.getSurface(), width, height, getResources().getDisplayMetrics().densityDpi);
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder holder) {
      host.surfaceGone();
    }

    /** A tap is the app's; a drag is, once the pan action put the map in pan mode. */
    private final class MapTouch implements View.OnTouchListener {
      private float downX, downY, x, y;
      private boolean moved;

      @Override
      public boolean onTouch(View v, MotionEvent e) {
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
          downX = x = e.getX();
          downY = y = e.getY();
          moved = false;
        } else if (action == MotionEvent.ACTION_MOVE) {
          moved |= Math.hypot(e.getX() - downX, e.getY() - downY) > dp(8);
          if (moved && panning) host.mapScroll(x - e.getX(), y - e.getY());
          x = e.getX();
          y = e.getY();
        } else if (action == MotionEvent.ACTION_UP && !moved) {
          host.mapClick(e.getX(), e.getY());
        }
        return true;
      }
    }

    private void togglePan() {
      panning = !panning;
      host.send(panDelegate(template), 2, panning);
      redraw(template);
    }

    private static Node mapStrip(Node t) {
      Node controller = t.node("mMapController");
      return t.node("mMapActionStrip") != null || controller == null ? t.node("mMapActionStrip") : controller.node("mMapActionStrip");
    }

    private static boolean canPan(Node t) {
      Node strip = mapStrip(t);
      return strip != null && strip.nodes("mActions").stream().anyMatch(a -> a.integer("mType", 1) == PAN && enabled(a));
    }

    private static boolean enabled(Node item) {
      return !Boolean.FALSE.equals(item.get("mIsEnabled"));
    }

    private static Node panDelegate(Node t) {
      return t.node("mPanModeDelegate") != null ? t.node("mPanModeDelegate")
          : t.node("mMapController") == null ? null : t.node("mMapController").node("mPanModeDelegate");
    }

    // Templates

    /** What a map's card shows, which has the title: a template within the template, or itself. */
    private static Node card(Node t) {
      return t.kind().equals("MapWithContentTemplate") && t.node("mContentTemplate") != null ? t.node("mContentTemplate") : t;
    }

    private static Node titleOf(Node t) {
      Node header = t.node("mHeader");
      return header != null && header.node("mTitle") != null ? header.node("mTitle") : t.node("mTitle");
    }

    private void message(String title, String detail) {
      LinearLayout page = page();
      page.addView(text(title, 24, ON_SURFACE));
      if (detail != null) page.addView(text(detail, 16, SECONDARY));
    }

    /** A page that fills the screen, its body scrolling; what was there goes. */
    private LinearLayout page() {
      clear();
      body = column();
      body.setPadding(dp(32), dp(8), dp(32), dp(24));
      scroll = new ScrollView(this);
      scroll.addView(body);
      LinearLayout page = column();
      page.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
      stage.addView(page, new FrameLayout.LayoutParams(-1, -1));
      restack();
      return body;
    }

    private void clear() {
      stage.removeAllViews();
      search = null;
      results = null;
      scroll = null;
    }

    /** What is over the template stays over it. */
    private void restack() {
      if (alertView != null) stage.addView(alertView);
      if (carApp != null) stage.addView(carApp);
      if (toast != null) stage.addView(toast);
    }

    private void draw(Node t) {
      input = null;
      switch (kind) {
        case "PlaceListMapTemplate" -> placeList(t);
        case "NavigationTemplate" -> navigation(t);
        case "MapTemplate", "MapWithContentTemplate", "PlaceListNavigationTemplate", "RoutePreviewNavigationTemplate" -> overMap(t);
        default -> {
          LinearLayout page = page();
          ((ViewGroup) scroll.getParent()).addView(header(t), 0);
          content(page, t);
        }
      }
    }

    private View header(Node t) {
      LinearLayout line = row();
      line.setPadding(dp(16), dp(12), dp(16), dp(12));
      Node header = t.node("mHeader");
      Node start = header != null && header.node("mStartHeaderAction") != null ? header.node("mStartHeaderAction") : t.node("mHeaderAction");
      if (start != null) line.addView(action(start, false, null));
      TextView title = text(styled(titleOf(t)), 24, ON_SURFACE);
      title.setPadding(dp(12), 0, dp(12), 0);
      title.setMaxLines(2);
      line.addView(title, new LinearLayout.LayoutParams(0, -2, 1));
      if (header != null) for (Node a : header.nodes("mEndHeaderActions")) line.addView(action(a, true, null));
      Node strip = t.node("mActionStrip");
      if (strip != null) for (Node a : strip.nodes("mActions")) line.addView(action(a, true, null));
      line.setMinimumHeight(dp(72));
      if (!t.kind().equals("TabTemplate")) return line;
      LinearLayout both = column();  // the tabs stay as what they show is scrolled
      both.addView(line);
      both.addView(tabBar(t));
      return both;
    }

    /** The template under its header. */
    private void content(LinearLayout to, Node t) {
      if (t.is("mIsLoading") && !t.kind().equals("SearchTemplate")) to.addView(text("Loading…", 20, SECONDARY));
      switch (t.kind()) {
        case "ListTemplate" -> {
          list(to, t.node("mSingleList"), Integer.MAX_VALUE);
          for (Node section : t.nodes("mSectionedLists")) {
            section(to, section.node("mHeader"));
            list(to, section.node("mItemList"), Integer.MAX_VALUE);
          }
          to.addView(buttons(t.nodes("mActions"), null));
        }
        case "GridTemplate" -> {
          grid(to, t.node("mSingleList"));
          to.addView(buttons(t.nodes("mActions"), null));
        }
        case "PaneTemplate" -> pane(to, t.node("mPane"));
        case "MessageTemplate", "LongMessageTemplate" -> {
          image(to, t.node("mIcon"), 72, ACCENT);
          add(to, t.node("mMessage"), 22, ON_SURFACE);
          add(to, t.node("mDebugMessage"), 14, SECONDARY);
          to.addView(buttons(t.nodes(t.nodes("mActionList").isEmpty() ? "mActions" : "mActionList"), null));
        }
        case "TabTemplate" -> {
          if (tabContents(t) != null) content(to, tabContents(t));
        }
        case "SearchTemplate" -> search(to, t);
        case "SignInTemplate" -> signIn(to, t);
        case "SectionedItemTemplate" -> {
          for (Node section : t.nodes("mSections")) section(to, section);
          to.addView(buttons(t.nodes("mActions"), null));
        }
        case "PlaceListMapTemplate", "PlaceListNavigationTemplate" -> list(to, t.node("mItemList"), 6);
        case "RoutePreviewNavigationTemplate" -> {
          list(to, t.node("mItemList"), 3);
          if (t.node("mNavigateAction") != null) to.addView(buttons(List.of(t.node("mNavigateAction")), null));
        }
        case "MapTemplate" -> {
          pane(to, t.node("mPane"));
          list(to, t.node("mItemList"), Integer.MAX_VALUE);
        }
        default -> {  // newer than this, or MediaPlaybackTemplate, whose controls are the car's own media app's
          to.addView(text(t.kind() + " is not drawn by apksim's car host", 16, SECONDARY));
          list(to, t.node("mSingleList") != null ? t.node("mSingleList") : t.node("mItemList"), Integer.MAX_VALUE);
          to.addView(buttons(t.nodes("mActions"), null));
        }
      }
    }

    private void pane(LinearLayout to, Node pane) {
      if (pane == null) return;
      if (pane.is("mIsLoading")) to.addView(text("Loading…", 20, SECONDARY));
      LinearLayout rows = column();
      for (Node r : pane.nodes("mRows")) rows.addView(item(r));
      Node image = pane.node("mImage");
      if (image != null && wide()) {
        LinearLayout line = row();
        line.addView(rows, new LinearLayout.LayoutParams(0, -2, 3));
        image(line, image, 320, ON_SURFACE);
        to.addView(line);
      } else {
        image(to, image, 200, ON_SURFACE);
        to.addView(rows);
      }
      to.addView(buttons(pane.nodes("mActionList"), null));
    }

    private View tabBar(Node t) {
      LinearLayout bar = row();
      bar.setPadding(dp(32), 0, dp(32), dp(12));
      for (Node tab : t.nodes("mTabs")) {
        String id = tab.string("mContentId");
        boolean active = id != null && id.equals(t.string("mActiveTabContentId"));
        LinearLayout one = row();
        one.setPadding(dp(20), dp(10), dp(20), dp(10));
        one.setBackground(pressable(active ? ACCENT : SURFACE, 28));
        image(one, tab.node("mIcon"), 24, active ? BACKGROUND : ON_SURFACE);
        one.addView(text(styled(tab.node("mTitle")), 18, active ? BACKGROUND : ON_SURFACE));
        one.setSelected(active);
        one.setOnClickListener(v -> host.send(t.node("mTabCallbackDelegate"), 2, id));
        margin(one, 0, 0, 8, 0);
        bar.addView(one);
      }
      HorizontalScrollView across = new HorizontalScrollView(this);  // four tabs are wider than a phone
      across.setHorizontalScrollBarEnabled(false);
      across.addView(bar);
      String shown = t.string("mActiveTabContentId");
      // Where the user scrolled them to, while the same tab is shown; another is brought to the middle.
      int at = tabs != null && Objects.equals(tab, shown) ? tabs.getScrollX() : -1;
      tabs = across;
      tab = shown;
      across.post(() -> {
        if (at >= 0) {
          across.scrollTo(at, 0);
          return;
        }
        for (int i = 0; i < bar.getChildCount(); i++) {
          View one = bar.getChildAt(i);
          if (one.isSelected()) across.scrollTo((one.getLeft() + one.getRight() - across.getWidth()) / 2, 0);
        }
      });
      return across;
    }

    private void search(LinearLayout to, Node t) {
      search = field(t.string("mSearchHint") == null ? "Search" : t.string("mSearchHint"), t.string("mInitialSearchText"),
          () -> searchOf(template) == null ? null : searchOf(template).node("mSearchCallbackDelegate"));  // the template shown now, as the field outlives the one it came with
      to.addView(search);
      results = column();
      to.addView(results);
      found(t);
    }

    private void found(Node t) {
      results.removeAllViews();
      if (t.is("mIsLoading")) results.addView(text("Loading…", 20, SECONDARY));
      list(results, t.node("mItemList"), Integer.MAX_VALUE);
    }

    /** A text field that tells the app of each change, and of Enter: ISearchCallback and IInputCallback are alike. */
    private EditText field(String hint, String text, Supplier<Node> delegate) {
      EditText field = new EditText(this);
      field.setSingleLine(true);
      field.setTextColor(ON_SURFACE);
      field.setHintTextColor(SECONDARY);
      field.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
      field.setPadding(dp(20), dp(14), dp(20), dp(14));
      field.setBackground(rounded(SURFACE, 28));
      field.setHint(hint);
      if (text != null) field.setText(text);
      typed = new java.util.HashSet<>();
      typed.add(field.getText().toString());
      java.util.Set<String> had = typed;
      field.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH);
      field.setOnEditorActionListener((v, id, event) -> {
        if (event == null || event.getAction() == android.view.KeyEvent.ACTION_DOWN) host.send(delegate.get(), 3, field.getText().toString());
        return true;
      });
      field.addTextChangedListener(new TextWatcher() {
        @Override
        public void beforeTextChanged(CharSequence s, int start, int count, int after) {}

        @Override
        public void onTextChanged(CharSequence s, int start, int before, int count) {}

        @Override
        public void afterTextChanged(Editable s) {
          had.add(s.toString());
          host.send(delegate.get(), 2, s.toString());
        }
      });
      margin(field, 0, 4, 0, 12);
      return field;
    }

    private void signIn(LinearLayout to, Node t) {
      add(to, t.node("mInstructions"), 20, ON_SURFACE);
      Node method = t.node("mSignInMethod");
      switch (method == null ? "" : method.kind()) {
        case "PinSignInMethod" -> {
          TextView pin = text(styled(method.node("mPinCode")), 40, ACCENT);
          pin.setTypeface(Typeface.MONOSPACE);
          to.addView(pin);
        }
        case "QRCodeSignInMethod" -> to.addView(text(String.valueOf(method.get("mUri")), 20, ACCENT));  // a car draws its QR code
        case "ProviderSignInMethod" -> to.addView(buttons(List.of(method.node("mAction")), null));
        case "InputSignInMethod" -> {
          input = field(plain(method.node("mHint")), plain(method.node("mDefaultValue")),
              () -> template.node("mSignInMethod").node("mInputCallbackDelegate"));
          if (method.integer("mInputType", 1) == 2) {
            input.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
          }
          to.addView(input);
        }
        default -> {}
      }
      afterInput(to, t);
    }

    private void afterInput(LinearLayout to, Node t) {
      Node method = t.node("mSignInMethod");
      if (method != null && method.kind().equals("InputSignInMethod")) add(to, method.node("mErrorMessage"), 16, ERROR);
      add(to, t.node("mAdditionalText"), 16, SECONDARY);
      to.addView(buttons(t.nodes("mActionList"), null));
    }

    /** A section of a SectionedItemTemplate: its items come from the app when asked for. A CarText is a title alone. */
    private void section(LinearLayout to, Node section) {
      if (section == null) return;
      if (section.type.endsWith("CarText")) {
        add(to, section, 16, ACCENT);
        return;
      }
      add(to, section.node("mTitle"), 16, ACCENT);
      LinearLayout place = column();
      to.addView(place);
      Node items = section.node("mItemsDelegate");
      if (items == null) return;
      host.items(items, all -> {
        List<Node> nodes = new ArrayList<>();
        if (all instanceof List<?> l) for (Object o : l) if (o instanceof Node n) nodes.add(n);
        if (nodes.isEmpty()) add(place, section.node("mNoItemsMessage"), 18, SECONDARY);
        else if (section.kind().equals("GridSection")) grid(place, nodes);
        else for (Node n : nodes) place.addView(item(n));
      });
    }

    // Templates over a map

    private boolean wide() {
      return getResources().getConfiguration().screenWidthDp >= 720;
    }

    /** The template in a card at the side of a map, or below it on a narrow screen. Returns the stage's part that is not covered. */
    private void beside(Node t, View behind) {
      clear();
      if (behind != null) stage.addView(behind, new FrameLayout.LayoutParams(-1, -1));
      Node header = card(t);
      LinearLayout card = card();
      card.addView(header(header));
      body = column();
      scroll = new ScrollView(this);
      scroll.addView(body);
      content(body, header);
      card.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
      int width = getResources().getDisplayMetrics().widthPixels, height = getResources().getDisplayMetrics().heightPixels;
      FrameLayout.LayoutParams at = wide() ? new FrameLayout.LayoutParams(Math.max(dp(360), width * 2 / 5), -1, Gravity.START)
          : new FrameLayout.LayoutParams(-1, height / 2, Gravity.BOTTOM);
      at.setMargins(dp(12), dp(12), dp(12), dp(12));
      stage.addView(card, at);
      uncovered(card);
      mapButtons(mapStrip(t));
      if (header != t) strip(t.node("mActionStrip"));
      restack();
    }

    private void overMap(Node t) {
      beside(t, null);
    }

    private void placeList(Node t) {
      List<Marker> markers = new ArrayList<>();
      Node anchor = t.node("mAnchor");
      if (anchor != null) marker(markers, anchor, "");
      List<Node> rows = t.node("mItemList") == null ? List.of() : t.node("mItemList").nodes("mItems");
      for (int i = 0; i < Math.min(6, rows.size()); i++) {
        Node place = rows.get(i).node("mMetadata") == null ? null : rows.get(i).node("mMetadata").node("mPlace");
        if (place != null) marker(markers, place, String.valueOf(i + 1));
      }
      beside(t, new Places(this, markers));
    }

    private record Marker(double x, double y, CharSequence label, int color, Drawable icon) {}

    private void marker(List<Marker> to, Node place, String otherwise) {
      Node at = place.node("mLocation"), marker = place.node("mMarker");
      if (at == null || !(at.get("mLat") instanceof Double lat) || !(at.get("mLng") instanceof Double lng)) return;
      String label = marker == null ? null : plain(marker.node("mLabel"));
      Drawable icon = marker == null || marker.node("mIcon") == null ? null : drawable(marker.node("mIcon"), Color.WHITE);
      // Mercator, whose y grows downwards as the screen's does.
      double y = -Math.log(Math.tan(Math.PI / 4 + Math.toRadians(Math.max(-85, Math.min(85, lat))) / 2));
      to.add(new Marker(Math.toRadians(lng), y, label == null ? otherwise : label, marker == null ? ACCENT : color(marker.node("mColor"), ACCENT), icon));
    }

    /** The host's own map: the places where they are to each other, on plain ground, as nothing here fetches map tiles. */
    private static final class Places extends View {
      private final List<Marker> markers;
      private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

      Places(HostActivity activity, List<Marker> markers) {
        super(activity);
        this.markers = markers;
        setBackgroundColor(LAND);
        setContentDescription("Map with " + markers.size() + (markers.size() == 1 ? " place" : " places"));
      }

      @Override
      protected void onDraw(Canvas canvas) {
        if (markers.isEmpty()) return;
        HostActivity a = (HostActivity) getContext();
        float d = getResources().getDisplayMetrics().density, r = 18 * d;
        double left = Double.MAX_VALUE, top = Double.MAX_VALUE, right = -Double.MAX_VALUE, bottom = -Double.MAX_VALUE;
        for (Marker m : markers) {
          left = Math.min(left, m.x);
          right = Math.max(right, m.x);
          top = Math.min(top, m.y);
          bottom = Math.max(bottom, m.y);
        }
        Rect area = a.area;
        double scale = Math.min((area.width() - 6 * r) / Math.max(right - left, 1e-5), (area.height() - 6 * r) / Math.max(bottom - top, 1e-5));
        paint.setTextAlign(Paint.Align.CENTER);
        paint.setTextSize(16 * d);
        paint.setTypeface(Typeface.DEFAULT_BOLD);
        for (int i = markers.size() - 1; i >= 0; i--) {
          Marker m = markers.get(i);
          float x = (float) (area.exactCenterX() + (m.x - (left + right) / 2) * scale), y = (float) (area.exactCenterY() + (m.y - (top + bottom) / 2) * scale);
          paint.setColor(m.color);
          canvas.drawCircle(x, y, r, paint);
          if (m.icon != null) {
            m.icon.setBounds((int) (x - r * 0.6f), (int) (y - r * 0.6f), (int) (x + r * 0.6f), (int) (y + r * 0.6f));
            m.icon.draw(canvas);
          } else {
            paint.setColor(BACKGROUND);
            canvas.drawText(m.label.toString(), x, y - (paint.ascent() + paint.descent()) / 2, paint);
          }
        }
      }
    }

    /** The part of the screen that no card covers: where the map's middle should be. */
    private final Rect area = new Rect();

    private void uncovered(View card) {
      card.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
        boolean guidance = kind.equals("NavigationTemplate");  // its card is at the top of a narrow screen, the others' at the bottom
        area.set(wide() ? r : 0, !wide() && guidance ? b : 0, root.getWidth(), wide() || guidance ? root.getHeight() : t);
        host.visibleArea(area);
      });
    }

    private void navigation(Node t) {
      clear();
      Node info = t.node("mNavigationInfo");
      LinearLayout side = column();
      if (info != null) {
        LinearLayout card = card();
        if (t.node("mBackgroundColor") != null) card.setBackground(rounded(color(t.node("mBackgroundColor"), SURFACE), 20));
        if (info.is("mIsLoading")) card.addView(text("Loading…", 20, SECONDARY));
        step(card, info.node("mCurrentStep"), info.node("mCurrentDistance"), 72, 28);
        step(card, info.node("mNextStep"), null, 32, 18);
        image(card, info.node("mJunctionImage"), 200, ON_SURFACE);
        add(card, info.node("mTitle"), 28, ON_SURFACE);  // MessageInfo
        add(card, info.node("mText"), 18, SECONDARY);
        image(card, info.node("mImage"), 72, ON_SURFACE);
        side.addView(card);
      }
      FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(wide() ? Math.max(dp(360), getResources().getDisplayMetrics().widthPixels / 3) : -1, -2, Gravity.TOP | Gravity.START);
      at.setMargins(dp(12), dp(12), dp(12), dp(12));
      if (!wide()) at.topMargin = dp(88);  // under the action strip
      stage.addView(side, at);
      uncovered(side);
      Node estimate = t.node("mDestinationTravelEstimate");
      if (estimate != null) {
        LinearLayout card = card();
        List<String> parts = new ArrayList<>();
        if (estimate.get("mRemainingTimeSeconds") instanceof Long s && s >= 0) parts.add(duration(s));
        if (estimate.node("mRemainingDistance") != null) parts.add(distance(estimate.node("mRemainingDistance")));
        if (estimate.node("mArrivalTimeAtDestination") != null) parts.add(arrival(estimate.node("mArrivalTimeAtDestination")));
        card.addView(text(String.join(" · ", parts), 20, color(estimate.node("mRemainingTimeColor"), ON_SURFACE)));
        add(card, estimate.node("mTripText"), 16, SECONDARY);
        FrameLayout.LayoutParams low = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.START);
        low.setMargins(dp(12), dp(12), dp(12), dp(12));
        stage.addView(card, low);
      }
      strip(t.node("mActionStrip"));
      mapButtons(mapStrip(t));
      restack();
    }

    private void step(LinearLayout to, Node step, Node distance, int icon, int size) {
      if (step == null) return;
      LinearLayout line = row();
      Node maneuver = step.node("mManeuver");
      if (maneuver != null) image(line, maneuver.node("mIcon"), icon, ON_SURFACE);
      LinearLayout words = column();
      if (distance != null) words.addView(text(distance(distance), size, ON_SURFACE));
      if (maneuver != null && maneuver.node("mIcon") == null && !maneuver(maneuver).isEmpty()) words.addView(text(maneuver(maneuver), size, ON_SURFACE));
      add(words, step.node("mCue"), distance == null ? size : size - 6, ON_SURFACE);
      add(words, step.node("mRoad"), 16, SECONDARY);
      line.addView(words, new LinearLayout.LayoutParams(0, -2, 1));
      to.addView(line);
      if (step.node("mLanesImage") != null) image(to, step.node("mLanesImage"), 48, ON_SURFACE);
      else if (!step.nodes("mLanes").isEmpty()) to.addView(text(lanes(step.nodes("mLanes")), 16, SECONDARY));
    }

    /** A Maneuver without an icon of the app's, whose picture is the car's: here its type in words. */
    private static String maneuver(Node maneuver) {
      int type = maneuver.integer("mType", 0), exit = maneuver.integer("mRoundaboutExitNumber", 0);
      return switch (type) {
        case 1 -> "Depart";
        case 2 -> "Continue";  // on a road that changes its name
        case 3, 4 -> "Keep " + side(type == 3);
        case 5, 6 -> "Slight " + side(type == 5);
        case 7, 8 -> "Turn " + side(type == 7);
        case 9, 10 -> "Sharp " + side(type == 9);
        case 11, 12 -> "U-turn " + side(type == 11);
        case 13, 14 -> "Ramp, slight " + side(type == 13);
        case 15, 16 -> "Ramp, " + side(type == 15);
        case 17, 18 -> "Ramp, sharp " + side(type == 17);
        case 19, 20 -> "Ramp, U-turn " + side(type == 19);
        case 21, 22 -> "Exit, slight " + side(type == 21);
        case 23, 24 -> "Exit " + side(type == 23);
        case 25, 26 -> "Fork " + side(type == 25);
        case 27, 28 -> "Merge " + side(type == 27);
        case 29 -> "Merge";
        case 32, 33, 34, 35 -> exit > 0 ? "Roundabout, exit " + exit : "Roundabout";
        case 36 -> "Straight on";
        case 37 -> "Ferry";
        case 38 -> "Car train";
        case 39 -> "Destination";
        case 40 -> "Destination ahead";
        case 41, 42 -> "Destination on the " + side(type == 41);
        case 43, 45 -> "Enter the roundabout";
        case 44, 46 -> "Leave the roundabout";
        case 47, 48 -> "Ferry " + side(type == 47);
        case 49, 50 -> "Car train " + side(type == 49);
        default -> "";
      };
    }

    private static String side(boolean left) {
      return left ? "left" : "right";
    }

    /** Lanes without the app's image of them: where each goes, the ways to take marked. */
    private static String lanes(List<Node> lanes) {
      String[] shapes = {"", "any", "straight", "slight left", "slight right", "left", "right", "sharp left", "sharp right", "U-turn left", "U-turn right"};
      List<String> all = new ArrayList<>();
      for (Node lane : lanes) {
        List<String> ways = new ArrayList<>();
        for (Node way : lane.nodes("mDirections")) {
          int shape = way.integer("mShape", 1);
          ways.add(shapes[shape > 0 && shape < shapes.length ? shape : 1] + (way.is("mIsRecommended") ? " (take)" : ""));
        }
        all.add(String.join(" or ", ways));
      }
      return "Lanes: " + String.join(", ", all);
    }

    private void strip(Node strip) {
      if (strip == null) return;
      LinearLayout line = row();
      for (Node a : strip.nodes("mActions")) line.addView(action(a, true, null));
      FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.END);
      at.setMargins(dp(12), dp(12), dp(12), dp(12));
      stage.addView(line, at);
    }

    private void mapButtons(Node strip) {
      if (strip == null) return;
      LinearLayout all = column();
      for (Node a : strip.nodes("mActions")) {
        View button = action(a, true, null);
        margin(button, 0, 4, 0, 4);
        all.addView(button);
      }
      FrameLayout.LayoutParams at = new FrameLayout.LayoutParams(-2, -2, Gravity.END | Gravity.CENTER_VERTICAL);
      at.setMargins(dp(12), dp(12), dp(12), dp(12));
      stage.addView(all, at);
    }

    // Items

    private void list(LinearLayout to, Node list, int limit) {
      if (list == null) return;
      List<Node> items = list.nodes("mItems");
      if (items.isEmpty()) add(to, list.node("mNoItemsMessage"), 20, SECONDARY);
      Node selected = list.node("mOnSelectedDelegate");
      List<RadioButton> radios = new ArrayList<>();
      for (int i = 0; i < Math.min(limit, items.size()); i++) {
        LinearLayout row = item(items.get(i));
        if (selected != null) {
          int index = i;
          RadioButton radio = new RadioButton(this);
          radio.setButtonTintList(ColorStateList.valueOf(ACCENT));
          radio.setClickable(false);
          radio.setEnabled(enabled(items.get(i)));
          radio.setChecked(i == list.integer("mSelectedIndex", 0));
          radios.add(radio);
          row.addView(radio);
          if (radio.isEnabled()) row.setOnClickListener(v -> {
            for (RadioButton r : radios) r.setChecked(r == radio);  // the host marks it, whether or not the app sends a new template
            host.send(selected, 2, index);
          });
        }
        to.addView(row);
      }
    }

    /** A Row: its image, title, texts, and what is at its end. */
    private LinearLayout item(Node item) {
      boolean enabled = enabled(item);
      LinearLayout box = row();
      box.setPadding(dp(20), dp(14), dp(20), dp(14));
      box.setMinimumHeight(dp(72));
      box.setBackground(pressable(SURFACE, 16));
      margin(box, 0, 4, 0, 4);
      image(box, item.node("mImage"), item.integer("mRowImageType", 1) == 2 ? 64 : 40, ON_SURFACE);
      LinearLayout words = column();
      add(words, item.node("mTitle"), 20, enabled ? ON_SURFACE : SECONDARY);
      for (Node line : item.nodes("mTexts")) add(words, line, 16, SECONDARY);
      add(words, item.node("mText"), 16, SECONDARY);
      box.addView(words, new LinearLayout.LayoutParams(0, -2, 1));
      for (Node a : item.nodes("mActions")) box.addView(action(a, true, null));
      int count = item.integer("mNumericDecoration", -1);
      if (count >= 0) box.addView(text(String.valueOf(count), 16, ACCENT));
      Node toggle = item.node("mToggle");
      if (toggle != null) {
        Switch s = new Switch(this);
        s.setChecked(toggle.is("mIsChecked"));
        s.setEnabled(enabled && enabled(toggle));
        s.setOnCheckedChangeListener((CompoundButton b, boolean on) -> host.send(toggle.node("mOnCheckedChangeDelegate"), 2, on));
        box.addView(s);
        if (s.isEnabled()) box.setOnClickListener(v -> s.toggle());
      }
      if (item.is("mIsBrowsable")) box.addView(text("›", 28, SECONDARY));
      click(box, item.node("mOnClickDelegate"), enabled, null);
      return box;
    }

    private void grid(LinearLayout to, Node list) {
      if (list == null) return;
      if (list.nodes("mItems").isEmpty()) add(to, list.node("mNoItemsMessage"), 20, SECONDARY);
      grid(to, list.nodes("mItems"));
    }

    private void grid(LinearLayout to, List<Node> items) {
      int columns = Math.max(2, Math.min(6, getResources().getConfiguration().screenWidthDp / 260));
      LinearLayout line = null;
      for (int i = 0; i < items.size() || i % columns != 0; i++) {
        if (i % columns == 0) {
          line = row();
          line.setGravity(Gravity.TOP);
          to.addView(line, new LinearLayout.LayoutParams(-1, -2));
        }
        LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(0, -2, 1);
        at.setMargins(dp(6), dp(6), dp(6), dp(6));
        line.addView(i < items.size() ? gridItem(items.get(i)) : new View(this), at);
      }
    }

    private View gridItem(Node item) {
      if (item.kind().equals("Row")) return item(item);
      LinearLayout box = column();
      box.setGravity(Gravity.CENTER_HORIZONTAL);
      box.setPadding(dp(12), dp(16), dp(12), dp(16));
      box.setBackground(pressable(SURFACE, 16));
      if (item.is("mIsLoading")) box.addView(text("Loading…", 16, SECONDARY));
      image(box, item.node("mImage"), item.integer("mImageType", 2) == 1 ? 64 : 112, ON_SURFACE);
      for (String part : new String[] {"mTitle", "mText"}) {
        if (item.node(part) == null) continue;
        TextView words = text(styled(item.node(part)), part.equals("mTitle") ? 18 : 15, part.equals("mTitle") ? ON_SURFACE : SECONDARY);
        words.setGravity(Gravity.CENTER);
        box.addView(words);
      }
      click(box, item.node("mOnClickDelegate"), true, null);
      return box;
    }

    private View buttons(List<Node> actions, Runnable then) {
      LinearLayout line = row();
      for (Node a : actions) line.addView(action(a, true, then));
      if (!actions.isEmpty()) line.setPadding(0, dp(12), 0, dp(4));
      return line;
    }

    /** An Action as a button: its icon and title, or what its standard type stands for. */
    private View action(Node a, boolean filled, Runnable then) {
      int type = a.integer("mType", 1);
      boolean enabled = enabled(a);
      Node delegate = a.node("mOnClickDelegate");
      if (type == BACK) return icon(back(), 28, enabled ? ON_SURFACE : SECONDARY, enabled ? v -> onBack(delegate) : null, "Back");
      if (type == APP_ICON) return icon(getApplicationInfo().loadIcon(getPackageManager()), 40, 0, null, "App icon");
      LinearLayout box = row();
      box.setPadding(dp(18), dp(10), dp(18), dp(10));
      box.setMinimumHeight(dp(48));
      margin(box, 4, 0, 4, 0);
      int fill = color(a.node("mBackgroundColor"), type == PAN && panning ? ACCENT : (a.integer("mFlags", 0) & 1) != 0 ? 0xFF3C5A86 : 0xFF343B43);
      if (filled) box.setBackground(pressable(fill, 24));
      int on = !enabled ? SECONDARY : Color.luminance(fill) > 0.3 ? BACKGROUND : ON_SURFACE;
      String title = plain(a.node("mTitle"));
      image(box, a.node("mIcon"), 28, on);
      if (type == PAN && a.node("mIcon") == null) box.addView(text("Pan", 18, on));
      if (type == COMPOSE && a.node("mIcon") == null) box.addView(text("Compose", 18, on));
      if (title != null) box.addView(text(styled(a.node("mTitle")), 18, on));
      if (type != PAN) click(box, delegate, enabled, then);
      else if (enabled) box.setOnClickListener(v -> togglePan());
      return box;
    }

    private void onBack(Node delegate) {
      if (delegate != null) host.send(delegate, 2);
      else host.back();
    }

    private void click(View view, Node delegate, boolean enabled, Runnable then) {
      if (delegate == null && then == null || !enabled) return;
      view.setOnClickListener(v -> {
        host.send(delegate, 2);
        if (then != null) then.run();
      });
    }

    // Texts, colours, icons

    private void add(LinearLayout to, Node carText, int size, int color) {
      if (carText != null) to.addView(text(styled(carText), size, color));
    }

    private String plain(Node carText) {
      CharSequence s = styled(carText);
      return s.isEmpty() ? null : s.toString();
    }

    /** A CarText with its spans: a DistanceSpan's and a DurationSpan's text is the host's. */
    private CharSequence styled(Node carText) {
      if (carText == null) return "";
      SpannableStringBuilder b = new SpannableStringBuilder(carText.string("mText") == null ? "" : carText.string("mText"));
      List<Node> spans = new ArrayList<>(carText.nodes("mSpans"));
      spans.sort((x, y) -> y.integer("mStart", 0) - x.integer("mStart", 0));  // last first, so that the earlier places hold
      List<int[]> moved = new ArrayList<>();  // where a text replaced ended, and by how much what follows moved
      for (Node wrapper : spans) {
        Node span = wrapper.node("mCarSpan");
        int from = wrapper.integer("mStart", 0), to = wrapper.integer("mEnd", 0);
        String text = switch (span == null ? "" : span.kind()) {
          case "DistanceSpan" -> distance(span.node("mDistance"));
          case "DurationSpan" -> span.get("mDurationSeconds") instanceof Long s ? duration(s) : null;
          default -> null;
        };
        if (text == null || from < 0 || from > to || to > b.length()) continue;
        b.replace(from, to, text);
        moved.add(new int[] {to, text.length() - (to - from)});
      }
      for (Node wrapper : spans) {
        Node span = wrapper.node("mCarSpan");
        int from = wrapper.integer("mStart", 0), to = wrapper.integer("mEnd", 0), first = from, last = to;
        for (int[] m : moved) {
          if (m[0] <= first) from += m[1];
          if (m[0] <= last) to += m[1];
        }
        if (span == null || from < 0 || from > to || to > b.length()) continue;
        Object style = switch (span.kind()) {
          case "ForegroundCarColorSpan" -> new ForegroundColorSpan(color(span.node("mCarColor"), ON_SURFACE));
          case "CarIconSpan" -> {
            Drawable d = drawable(span.node("mIcon"), ON_SURFACE);
            if (d == null) yield null;
            d.setBounds(0, 0, dp(20), dp(20));
            yield new ImageSpan(d, ImageSpan.ALIGN_BOTTOM);
          }
          case "ClickableSpan" -> new URLSpan("") {
            @Override
            public void onClick(View v) {
              host.send(span.node("mOnClickDelegate"), 2);
            }

            @Override
            public void updateDrawState(TextPaint paint) {
              paint.setColor(ACCENT);
              paint.setUnderlineText(true);
            }
          };
          default -> null;
        };
        if (style != null) b.setSpan(style, from, to, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      }
      return b;
    }

    private static int color(Node carColor, int otherwise) {
      if (carColor == null) return otherwise;
      return switch (carColor.integer("mType", 1)) {
        case 0 -> carColor.integer("mColorDark", carColor.integer("mColor", otherwise));  // this screen is dark, as a car's at night
        case 2 -> ACCENT;
        case 3 -> 0xFFC58AF9;
        case 4 -> ERROR;
        case 5 -> 0xFF81C995;
        case 6 -> 0xFF8AB4F8;
        case 7 -> 0xFFFDD663;
        default -> otherwise;
      };
    }

    /** A CarIcon: the app's own, tinted as it asks, or a standard one. */
    private Drawable drawable(Node carIcon, int color) {
      if (carIcon == null) return null;
      Drawable d = switch (carIcon.integer("mType", 1)) {
        case 1 -> carIcon.get("mIcon") instanceof Icon icon ? icon.loadDrawable(getApplicationContext()) : null;
        case 3 -> back();
        case 4, 6 -> getDrawable(android.R.drawable.ic_dialog_alert);
        case 5 -> getApplicationInfo().loadIcon(getPackageManager());
        case 7 -> getDrawable(android.R.drawable.ic_menu_mylocation);
        case 8 -> getDrawable(android.R.drawable.ic_menu_edit);
        default -> null;
      };
      if (d == null || carIcon.node("mTint") == null || carIcon.integer("mType", 1) == 5) return d;
      d = d.mutate();
      d.setTint(color(carIcon.node("mTint"), color));
      return d;
    }

    private void image(LinearLayout to, Node carIcon, int size, int color) {
      Drawable d = drawable(carIcon, color);
      if (d == null) return;
      ImageView view = new ImageView(this);
      view.setImageDrawable(d);
      view.setScaleType(ImageView.ScaleType.FIT_CENTER);
      view.setAdjustViewBounds(true);
      boolean across = to.getOrientation() == LinearLayout.HORIZONTAL;
      LinearLayout.LayoutParams at = new LinearLayout.LayoutParams(across ? dp(size) : -2, dp(size));
      if (across) at.setMarginEnd(dp(12));
      else at.bottomMargin = dp(8);
      to.addView(view, at);
    }

    private Drawable back() {
      TypedValue v = new TypedValue();
      Drawable d = getTheme().resolveAttribute(android.R.attr.homeAsUpIndicator, v, true) && v.resourceId != 0 ? getDrawable(v.resourceId).mutate() : null;
      if (d != null) d.setTint(ON_SURFACE);
      return d;
    }

    private View icon(Drawable d, int size, int tint, View.OnClickListener click, String description) {
      ImageView view = new ImageView(this);
      view.setImageDrawable(d);
      if (tint != 0) view.setImageTintList(ColorStateList.valueOf(tint));
      int pad = dp((56 - size) / 2);
      view.setPadding(pad, pad, pad, pad);
      view.setContentDescription(description);
      if (click != null) {
        view.setOnClickListener(click);
        view.setBackground(pressable(Color.TRANSPARENT, 28));
      }
      view.setLayoutParams(new LinearLayout.LayoutParams(dp(56), dp(56)));
      return view;
    }

    private static String distance(Node distance) {
      if (distance == null || !(distance.get("mDisplayDistance") instanceof Double value)) return "";
      int unit = distance.integer("mDisplayUnit", 0);
      String[] units = {"", " m", " km", " km", " mi", " mi", " ft", " yd"};
      boolean one = unit == 3 || unit == 5 || (unit == 2 || unit == 4) && value != Math.rint(value);  // UNIT_KILOMETERS_P1 and UNIT_MILES_P1: always a decimal
      return String.format(Locale.getDefault(), one ? "%.1f" : "%.0f", value) + (unit > 0 && unit < units.length ? units[unit] : "");
    }

    private static String duration(long seconds) {
      long minutes = Math.max(seconds > 0 ? 1 : 0, Math.round(seconds / 60.0));
      return minutes < 60 ? minutes + " min" : minutes / 60 + " hr" + (minutes % 60 == 0 ? "" : " " + minutes % 60 + " min");
    }

    private String arrival(Node time) {
      if (!(time.get("mTimeSinceEpochMillis") instanceof Long at)) return "";
      java.time.ZoneOffset zone = java.time.ZoneOffset.ofTotalSeconds(time.integer("mZoneOffsetSeconds", 0));
      String pattern = android.text.format.DateFormat.is24HourFormat(this) ? "HH:mm" : "h:mm a";
      return java.time.Instant.ofEpochMilli(at).atOffset(zone).format(java.time.format.DateTimeFormatter.ofPattern(pattern, Locale.getDefault()));
    }

    // Views

    private TextView text(CharSequence value, int sp, int color) {
      TextView view = new TextView(this);
      view.setText(value);
      view.setTextColor(color);
      view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
      view.setPadding(0, dp(2), 0, dp(2));
      if (value instanceof Spanned s && s.getSpans(0, s.length(), ClickableSpan.class).length > 0) view.setMovementMethod(LinkMovementMethod.getInstance());
      return view;
    }

    private LinearLayout column() {
      LinearLayout view = new LinearLayout(this);
      view.setOrientation(LinearLayout.VERTICAL);
      return view;
    }

    private LinearLayout row() {
      LinearLayout view = new LinearLayout(this);
      view.setGravity(Gravity.CENTER_VERTICAL);
      return view;
    }

    private LinearLayout card() {
      LinearLayout view = column();
      view.setPadding(dp(16), dp(12), dp(16), dp(12));
      view.setBackground(rounded(0xF2161A1E, 20));
      view.setClickable(true);  // a touch on it is not the map's
      return view;
    }

    private void margin(View view, int left, int top, int right, int bottom) {
      ViewGroup.LayoutParams now = view.getLayoutParams();
      LinearLayout.LayoutParams at = now != null ? new LinearLayout.LayoutParams(now)
          : new LinearLayout.LayoutParams(left + right > 0 ? -2 : -1, -2);
      at.setMargins(dp(left), dp(top), dp(right), dp(bottom));
      view.setLayoutParams(at);
    }

    private GradientDrawable rounded(int color, int radius) {
      GradientDrawable d = new GradientDrawable();
      d.setColor(color);
      d.setCornerRadius(dp(radius));
      return d;
    }

    private Drawable pressable(int color, int radius) {
      return new RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), rounded(color, radius), rounded(Color.WHITE, radius));
    }

    private int dp(int value) {
      return Math.round(value * getResources().getDisplayMetrics().density);
    }
  }
}
