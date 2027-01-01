package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ShortcutInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * A phone's home screen ({@code --launcher}): the app's icons and the shortcuts it pinned at the bottom, and the list of
 * all its apps over it. A long press on an icon shows its shortcuts, and one on the wallpaper the app's widgets
 * ({@link WidgetScreen}), which are above the icons. docs/internals/phone-home.md.
 */
final class PhoneHome extends SystemHome implements WidgetScreen.Home {
  static final String HOME = "home";
  static final String APPS = "apps";

  /** What the icons and the way to the list of apps take below the widgets, in dp. */
  static final int BOTTOM = 124;
  private static final int SHEET = 0xFF1B1B1F, CARD = 0xFFF1F3F4, INK = 0xFF202124;
  /** A cell, and an icon in it, in dp. */
  private static final int CELL = 80, ICON = 48;

  private final Consumer<Intent> start;
  private Root window;
  private String screen;
  /** The widgets' place on {@link #HOME}, else null. */
  private WidgetScreen.Grid widgets;
  /** What the icons were when the screen was drawn ({@link #tick}). */
  private String drawn = "";
  /** The icons on the screen, by the component or the shortcut's id. */
  private final Map<Object, View> icons = new LinkedHashMap<>();
  /** The shortcuts on the card over them, by their id. */
  private final Map<String, View> menu = new LinkedHashMap<>();

  /** {@code start}: what a tap on an app does with its launcher intent. */
  PhoneHome(Application app, Consumer<Intent> start) {
    super(app);
    this.start = start;
  }

  @Override
  String screen() {
    return screen;
  }

  @Override
  String first() {
    return HOME;
  }

  @Override
  void home() {
    WidgetScreen.stay();
    window.close(true);
    if (!screen.equals(HOME)) show(HOME);
  }

  @Override
  void show(String which) {
    screen = which;
    drawn = entries();
    icons.clear();
    menu.clear();
    widgets = null;
    Root next = new Root();
    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.OPAQUE);
    lp.setFitInsetsTypes(0);  // the wallpaper goes on under the bars
    lp.setTitle(which.equals(APPS) ? "Apps" : "Home screen");
    app.getSystemService(WindowManager.class).addView(next, lp);
    close();
    window = next;
    if (widgets != null) WidgetScreen.shownOn(app, this);
  }

  /** The app is in front of a question that has no answer yet: at the next visit it is the user who came. */
  @Override
  void leave() {
    WidgetScreen.stay();
    close();
  }

  private void close() {
    if (window != null) {
      WidgetScreen.shownOn(app, null);
      app.getSystemService(WindowManager.class).removeViewImmediate(window);
    }
    window = null;
  }

  // The widgets on it

  @Override
  public WidgetScreen.Grid grid() {
    return widgets;
  }

  @Override
  public boolean inFront() {
    return window != null;
  }

  @Override
  public void refresh() {
    WidgetScreen.refresh(app, widgets);
  }

  @Override
  public void configure(Intent intent, int widget) {
    WidgetScreen.configure(intent, widget);
  }

  @Override
  public void ask() {
    CharSequence what = WidgetScreen.asked(app);
    LinearLayout card = card();
    card.addView(row("Add to home screen?", null, null));
    card.addView(row(what, null, null));
    card.addView(row("Add", null, () -> widget("pin", "accept")));
    card.addView(row("Cancel", null, () -> widget("pin", "reject")));
    window.card(null, card, () -> widget("pin", "reject"));
  }

  @Override
  public void closeDialog() {
    if (window != null) window.close(false);
  }

  /** What the user does to a widget, as the command; what does not work is said on a card. */
  private void widget(String... args) {
    String[] line = new String[args.length + 1];
    line[0] = "widget";
    System.arraycopy(args, 0, line, 1, args.length);
    if (window != null && !args[0].equals("pin")) window.close(false);
    String answer = WidgetScreen.command(app, app::startActivity, line);
    if (!answer.startsWith("error: ") || window == null) return;
    LinearLayout card = card();
    card.addView(row(answer.substring(answer.indexOf(' ') + 1), null, null));
    window.card(null, card, args[0].equals("pin") ? () -> widget("pin", "reject") : null);
  }

  /** The app's widgets, to add one. */
  private View choices(Map<String, CharSequence> all) {
    LinearLayout card = card();
    card.addView(row("Widgets", null, null));
    all.forEach((provider, label) -> card.addView(row(label, null, () -> widget("add", provider))));
    return card;
  }

  private View widgetCard(int id) {
    LinearLayout card = card();
    if (WidgetScreen.reconfigurable(app, id)) card.addView(row("Settings", null, () -> widget("configure", String.valueOf(id))));
    card.addView(row("Remove", null, () -> widget("remove", String.valueOf(id))));
    return card;
  }

  // What is there

  private String entries() {
    StringBuilder out = new StringBuilder();
    for (ResolveInfo r : launchable(app)) out.append(r.activityInfo.name).append('\n');
    for (ShortcutInfo s : Shortcuts.pinned(app)) {
      out.append(s.getId()).append(' ').append(Shortcuts.enabled(s)).append(' ').append(Shortcuts.label(app, s)).append('\n');
    }
    return out.toString();
  }

  /** The icons follow what the app pins, disables and renames behind the home screen, not under a finger or a card. */
  @Override
  void tick() {
    if (!window.touched && window.card == null && !entries().equals(drawn)) show(screen);
  }

  /** {@code launcher info}: what is there, as one line of JSON. SHOWN is null while the app is in front. */
  static String info(Application app, String screen, PhoneHome shown) {
    JsonOut o = new JsonOut(512).obj().key("screen").str(screen).key("apps").arr();
    PackageManager pm = app.getPackageManager();
    List<ResolveInfo> apps = launchable(app);
    for (ResolveInfo r : apps) {
      o.obj().key("component").str(name(r).flattenToShortString()).key("label").str(r.loadLabel(pm));
      bounds(o, shown, name(r));
      o.endObj();
    }
    o.endArr().key("shortcuts").arr();
    List<ShortcutInfo> pinned = new ArrayList<>(Shortcuts.pinned(app));
    for (ResolveInfo r : apps) {
      for (ShortcutInfo s : Shortcuts.of(app, name(r))) {
        boolean pin = pinned.removeIf(p -> p.getId().equals(s.getId()));
        shortcut(app, o, s, name(r), pin, shown);
      }
    }
    for (ShortcutInfo s : pinned) shortcut(app, o, s, s.getActivity(), true, shown);
    return o.endArr().endObj().b.toString();
  }

  private static void shortcut(Application app, JsonOut o, ShortcutInfo s, ComponentName activity, boolean pinned, PhoneHome shown) {
    o.obj().key("id").str(s.getId()).key("label").str(Shortcuts.label(app, s));
    if (s.getLongLabel() != null) o.key("longLabel").str(s.getLongLabel());
    if (activity != null) o.key("activity").str(activity.flattenToShortString());
    o.key("enabled").bool(Shortcuts.enabled(s)).key("pinned").bool(pinned);
    bounds(o, shown, s.getId());
    o.endObj();
  }

  private static void bounds(JsonOut o, PhoneHome shown, Object what) {
    View v = shown == null ? null : shown.menu.getOrDefault(what, shown.icons.get(what));
    if (v == null || !v.isLaidOut()) return;
    int[] at = new int[2];
    v.getLocationInWindow(at);
    o.ints("bounds", at[0], at[1], at[0] + v.getWidth(), at[1] + v.getHeight());
  }

  // The screens

  /** The wallpaper, with the icons in the last row. */
  private View workspace() {
    FrameLayout home = new FrameLayout(context);
    LinearLayout bottom = new LinearLayout(context);
    bottom.setOrientation(LinearLayout.VERTICAL);
    bottom.setGravity(Gravity.CENTER_HORIZONTAL);
    TextView all = new TextView(context);
    all.setText("⌃  Apps");
    all.setContentDescription("Apps");
    text(all, 13, Color.WHITE);
    all.setShadowLayer(4, 0, 1, 0x99000000);
    all.setPadding(dp(16), dp(8), dp(16), dp(8));
    all.setOnClickListener(v -> show(APPS));
    bottom.addView(all);
    LinearLayout row = new LinearLayout(context);
    int room = columns();
    for (ResolveInfo r : launchable(app)) if (row.getChildCount() < room) row.addView(icon(r), cell());
    for (ShortcutInfo s : Shortcuts.pinned(app)) if (row.getChildCount() < room) row.addView(icon(s), cell());
    bottom.addView(row);
    home.addView(bottom, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
        Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL));
    return home;
  }

  /** Every app and pinned shortcut, in rows. */
  private View apps() {
    LinearLayout list = new LinearLayout(context);
    list.setOrientation(LinearLayout.VERTICAL);
    list.setGravity(Gravity.CENTER_HORIZONTAL);
    TextView title = new TextView(context);
    title.setText("Apps");
    text(title, 16, 0xFFC4C7C5);
    title.setPadding(0, dp(16), 0, dp(16));
    list.addView(title);
    List<View> all = new ArrayList<>();
    for (ResolveInfo r : launchable(app)) all.add(icon(r));
    for (ShortcutInfo s : Shortcuts.pinned(app)) all.add(icon(s));
    int columns = columns();
    LinearLayout row = null;
    for (int i = 0; i < all.size(); i++) {
      if (i % columns == 0) list.addView(row = new LinearLayout(context), new LinearLayout.LayoutParams(columns * dp(CELL), dp(CELL + 8)));
      row.addView(all.get(i), cell());
    }
    ScrollView scroll = new ScrollView(context);
    scroll.setBackgroundColor(SHEET);
    scroll.addView(list);
    return scroll;
  }

  private int columns() {
    return Math.max(1, app.getResources().getDisplayMetrics().widthPixels / dp(CELL));
  }

  private LinearLayout.LayoutParams cell() {
    return new LinearLayout.LayoutParams(dp(CELL), dp(CELL + 8));
  }

  private View icon(ResolveInfo r) {
    ComponentName name = name(r);
    View v = icon(r.loadLabel(app.getPackageManager()), drawable(r), () -> start.accept(intent(name)));
    v.setOnLongClickListener(x -> {
      window.card(v, shortcuts(name), null);
      return true;
    });
    icons.put(name, v);
    return v;
  }

  private View icon(ShortcutInfo s) {
    View v = icon(Shortcuts.label(app, s), Shortcuts.icon(app, s, true), () -> start(s.getId()));
    if (!Shortcuts.enabled(s)) v.setAlpha(0.4f);
    icons.put(s.getId(), v);
    return v;
  }

  private void start(String shortcut) {
    String failed = Shortcuts.start(app, shortcut);
    if (failed != null) System.err.println("[apksim] launcher: " + failed);
  }

  private View icon(CharSequence label, Drawable picture, Runnable tapped) {
    TextView v = new TextView(context);
    v.setText(label);
    text(v, 12, Color.WHITE);
    v.setGravity(Gravity.CENTER_HORIZONTAL);
    v.setSingleLine(true);
    v.setEllipsize(TextUtils.TruncateAt.END);
    v.setShadowLayer(4, 0, 1, 0xCC000000);
    v.setPadding(dp(2), dp(6), dp(2), 0);
    v.setCompoundDrawablePadding(dp(4));
    v.setCompoundDrawables(null, sized(picture == null ? round(0xFF5F6368, dp(ICON) / 2f) : picture, ICON), null, null);
    v.setOnClickListener(x -> tapped.run());
    return v;
  }

  private Drawable sized(Drawable d, int size) {
    // Its own copy: the app may draw the same one with bounds of its own.
    if (d.getConstantState() != null) d = d.getConstantState().newDrawable(app.getResources()).mutate();
    if (d instanceof AdaptiveIconDrawable) d = circle(d, dp(size));
    d.setBounds(0, 0, dp(size), dp(size));
    return d;
  }

  /** The activity's icon in the app's theme, which the PackageManager's answer is not in. */
  private Drawable drawable(ResolveInfo r) {
    try {
      int id = r.getIconResource();
      Drawable d = id == 0 ? null : app.getResources().getDrawable(id, app.getTheme());
      return d != null ? d : r.loadIcon(app.getPackageManager());
    } catch (RuntimeException e) {
      return null;  // one the framework cannot load here: the name is enough
    }
  }

  /** An adaptive icon in the circle a Pixel's launcher has it in, where the framework's own mask is a rounded square. */
  private Drawable circle(Drawable icon, int px) {
    Bitmap b = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Path clip = new Path();
    clip.addCircle(px / 2f, px / 2f, px / 2f, Path.Direction.CW);
    c.clipPath(clip);
    icon.setBounds(0, 0, px, px);
    icon.draw(c);
    return new BitmapDrawable(app.getResources(), b);
  }

  // Cards over them

  private LinearLayout card() {
    LinearLayout card = new LinearLayout(context);
    card.setOrientation(LinearLayout.VERTICAL);
    card.setPadding(0, dp(8), 0, dp(8));
    card.setBackground(round(CARD, dp(20)));
    card.setClickable(true);
    return card;
  }

  private TextView row(CharSequence label, Drawable picture, Runnable tapped) {
    TextView row = new TextView(context);
    row.setText(label);
    text(row, 15, INK);
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setPadding(dp(16), dp(12), dp(16), dp(12));
    row.setCompoundDrawablePadding(dp(12));
    if (picture != null) row.setCompoundDrawables(sized(picture, 24), null, null, null);
    if (tapped != null) row.setOnClickListener(v -> tapped.run());
    return row;
  }

  /** What a long press on an app's icon shows. */
  private View shortcuts(ComponentName activity) {
    LinearLayout card = card();
    for (ShortcutInfo s : Shortcuts.shown(app, activity)) {
      View row = row(Shortcuts.label(app, s), Shortcuts.icon(app, s, false), () -> {
        window.close(false);  // also when nothing opens
        start(s.getId());
      });
      card.addView(row);
      menu.put(s.getId(), row);
    }
    Map<String, CharSequence> widgets = WidgetScreen.choices(app);
    if (!widgets.isEmpty()) card.addView(row("Widgets", null, () -> window.card(null, choices(widgets), null)));
    if (card.getChildCount() == 0) card.addView(row("No shortcuts", null, null));
    return card;
  }

  /** The window's view. Back closes a card, then leads from the list of apps to the home screen, and nowhere from there. */
  private final class Root extends FrameLayout {
    private final View content;
    /** What covers the rest, with a card on it; or null. */
    private FrameLayout card;
    /** What happens when it is closed without an answer, or null. */
    private Runnable dismissed;
    private float downX;
    private float downY;
    private boolean touched;
    /** The widget the finger came down on, or 0. */
    private int on;
    /** A finger that stays on a widget or the wallpaper: what it is on hears that the touch is over. */
    private final Runnable held = () -> {
      if (window != this) return;
      MotionEvent none = MotionEvent.obtain(SystemClock.uptimeMillis(), SystemClock.uptimeMillis(), MotionEvent.ACTION_CANCEL, downX, downY, 0);
      super.dispatchTouchEvent(none);
      none.recycle();
      Map<String, CharSequence> all = on != 0 ? Map.of() : WidgetScreen.choices(app);
      if (on != 0) card(widgets.view(on), widgetCard(on), null);
      else if (!all.isEmpty()) card(null, choices(all), null);
    };

    Root() {
      super(PhoneHome.this.context);
      content = screen.equals(APPS) ? apps() : workspace();
      if (screen.equals(HOME)) addView(widgets = new WidgetScreen.Grid(getContext()));  // with the wallpaper
      addView(content);
      setFocusableInTouchMode(true);
      setDefaultFocusHighlightEnabled(false);
      requestFocus();
    }

    @Override
    public WindowInsets onApplyWindowInsets(WindowInsets insets) {
      android.graphics.Insets bars = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
      if (widgets != null) widgets.onApplyWindowInsets(insets);
      content.setPadding(bars.left, bars.top, bars.right, bars.bottom);
      return insets;
    }

    /** Puts a card above what it is of, or below where there is no room; in the middle, of nothing. */
    void card(View of, View what, Runnable dismissed) {
      close(false);
      this.dismissed = dismissed;
      card = new FrameLayout(getContext());
      card.setBackgroundColor(0x33000000);
      card.setOnClickListener(v -> close(true));
      // An app's request to pin opens the home screen with its card: there is no layout yet, and the window is all of the screen.
      DisplayMetrics screen = app.getResources().getDisplayMetrics();
      int screenWidth = getWidth() > 0 ? getWidth() : screen.widthPixels;
      int screenHeight = getHeight() > 0 ? getHeight() : screen.heightPixels;
      int width = Math.min(dp(240), screenWidth - dp(16));
      ScrollView rows = new ScrollView(getContext());  // an app may have many widgets, and a turned phone little room
      rows.addView(what);
      rows.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(screenHeight - 2 * dp(32), MeasureSpec.AT_MOST));
      int height = rows.getMeasuredHeight();
      int[] at = {(screenWidth - width) / 2, (screenHeight + height) / 2};
      if (of != null) of.getLocationInWindow(at);
      LayoutParams lp = new LayoutParams(width, height);
      lp.leftMargin = Math.max(dp(8), Math.min(at[0], screenWidth - width - dp(8)));
      int above = at[1] - height - dp(8);
      lp.topMargin = above >= dp(24) ? above : Math.max(dp(8), Math.min(at[1] + (of == null ? 0 : of.getHeight()) + dp(8), screenHeight - height - dp(8)));
      card.addView(rows, lp);
      addView(card);
    }

    /** False: there was none. {@code user}: the user left it, without an answer. */
    boolean close(boolean user) {
      if (card == null) return false;
      removeView(card);
      card = null;
      menu.clear();
      if (user && dismissed != null) dismissed.run();
      return true;
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
      int what = e.getActionMasked();
      if (what == MotionEvent.ACTION_DOWN) {
        downX = e.getX();
        downY = e.getY();
        on = widgets == null ? 0 : widgets.at(downX, downY);
        if (widgets != null && card == null && !onIcons()) postDelayed(held, ViewConfiguration.getLongPressTimeout());
      } else if (what != MotionEvent.ACTION_MOVE
          || Math.hypot(e.getX() - downX, e.getY() - downY) > ViewConfiguration.get(getContext()).getScaledTouchSlop()) {
        removeCallbacks(held);
      }
      touched = what != MotionEvent.ACTION_UP && what != MotionEvent.ACTION_CANCEL;
      return super.dispatchTouchEvent(e);
    }

    /** Whether the finger came down on what is below the widgets, which hears of a long press itself. */
    private boolean onIcons() {
      View bottom = ((ViewGroup) content).getChildAt(0);
      return downX >= bottom.getLeft() && downX < bottom.getRight() && downY >= bottom.getTop();
    }

    /** A swipe up on the home screen leads to the list of apps, also one that starts on an icon. */
    @Override
    public boolean onInterceptTouchEvent(MotionEvent e) {
      return e.getActionMasked() != MotionEvent.ACTION_DOWN && swipedUp(e);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
      if (e.getActionMasked() == MotionEvent.ACTION_UP && swipedUp(e)) {
        post(() -> {
          if (window == this) PhoneHome.this.show(APPS);
        });
      }
      return true;
    }

    private boolean swipedUp(MotionEvent e) {
      float up = downY - e.getY();
      return screen.equals(HOME) && card == null && on == 0 && up > dp(48) && up > 2 * Math.abs(e.getX() - downX);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
      if (super.dispatchKeyEvent(e)) return true;
      if (e.getKeyCode() != KeyEvent.KEYCODE_BACK) return false;
      if (e.getAction() == KeyEvent.ACTION_UP) post(() -> {
        if (window == this && !close(true) && !screen.equals(HOME)) PhoneHome.this.show(HOME);
      });
      return true;
    }
  }
}
