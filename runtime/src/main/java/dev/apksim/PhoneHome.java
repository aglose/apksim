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
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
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
 * all its apps over it. A long press on an icon shows its shortcuts. docs/internals/phone-home.md.
 */
final class PhoneHome extends SystemHome {
  static final String HOME = "home";
  static final String APPS = "apps";

  private static final int SHEET = 0xFF1B1B1F, CARD = 0xFFF1F3F4, INK = 0xFF202124;
  /** A cell, and an icon in it, in dp. */
  private static final int CELL = 80, ICON = 48;

  private final Consumer<Intent> start;
  private Root window;
  private String screen;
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
    window.close();
    if (!screen.equals(HOME)) show(HOME);
  }

  @Override
  void show(String which) {
    screen = which;
    drawn = entries();
    icons.clear();
    menu.clear();
    Root next = new Root();
    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.OPAQUE);
    lp.setFitInsetsTypes(0);  // the wallpaper goes on under the bars
    lp.setTitle(which.equals(APPS) ? "Apps" : "Home screen");
    app.getSystemService(WindowManager.class).addView(next, lp);
    leave();
    window = next;
  }

  @Override
  void leave() {
    if (window != null) app.getSystemService(WindowManager.class).removeViewImmediate(window);
    window = null;
  }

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

  /** The icons, in the last row. */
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
      window.card(v, shortcuts(name));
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
      View row = row(Shortcuts.label(app, s), Shortcuts.icon(app, s, false), () -> start(s.getId()));
      card.addView(row);
      menu.put(s.getId(), row);
    }
    if (card.getChildCount() == 0) card.addView(row("No shortcuts", null, null));
    return card;
  }

  /** The window's view. Back closes a card, then leads from the list of apps to the home screen, and nowhere from there. */
  private final class Root extends FrameLayout {
    private final View content;
    /** What covers the rest, with a card on it; or null. */
    private FrameLayout card;
    private float downX;
    private float downY;
    private boolean touched;

    Root() {
      super(PhoneHome.this.context);
      setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[] {0xFF3B5B7E, 0xFF7A6A8F, 0xFFC08A86}));  // the wallpaper
      content = screen.equals(APPS) ? apps() : workspace();
      addView(content);
      setFocusableInTouchMode(true);
      setDefaultFocusHighlightEnabled(false);
      requestFocus();
    }

    @Override
    public WindowInsets onApplyWindowInsets(WindowInsets insets) {
      android.graphics.Insets bars = insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
      content.setPadding(bars.left, bars.top, bars.right, bars.bottom);
      return insets;
    }

    /** Puts a card above the icon it is of, or below where there is no room. */
    void card(View of, View what) {
      close();
      card = new FrameLayout(getContext());
      card.setBackgroundColor(0x33000000);
      card.setOnClickListener(v -> close());
      int width = Math.min(dp(240), getWidth() - dp(16));
      what.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(getHeight(), MeasureSpec.AT_MOST));
      int height = what.getMeasuredHeight();
      int[] at = new int[2];
      of.getLocationInWindow(at);
      LayoutParams lp = new LayoutParams(width, height);
      lp.leftMargin = Math.max(dp(8), Math.min(at[0], getWidth() - width - dp(8)));
      int above = at[1] - height - dp(8);
      lp.topMargin = above >= dp(24) ? above : Math.max(dp(8), Math.min(at[1] + of.getHeight() + dp(8), getHeight() - height - dp(8)));
      card.addView(what, lp);
      addView(card);
    }

    /** False: there was none. */
    boolean close() {
      if (card == null) return false;
      removeView(card);
      card = null;
      menu.clear();
      return true;
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
      if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
        downX = e.getX();
        downY = e.getY();
      }
      touched = e.getActionMasked() != MotionEvent.ACTION_UP && e.getActionMasked() != MotionEvent.ACTION_CANCEL;
      return super.dispatchTouchEvent(e);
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
      return screen.equals(HOME) && card == null && up > dp(48) && up > 2 * Math.abs(e.getX() - downX);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
      if (super.dispatchKeyEvent(e)) return true;
      if (e.getKeyCode() != KeyEvent.KEYCODE_BACK) return false;
      if (e.getAction() == KeyEvent.ACTION_UP) post(() -> {
        if (window == this && !close() && !screen.equals(HOME)) PhoneHome.this.show(HOME);
      });
      return true;
    }
  }
}
