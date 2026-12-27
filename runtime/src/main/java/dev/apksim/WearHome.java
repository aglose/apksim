package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.util.TypedValue;
import android.view.ContextThemeWrapper;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextClock;
import android.widget.TextView;
import java.util.List;
import java.util.function.Consumer;

/**
 * What a watch shows when no app is in front ({@code --launcher}): a watch face with the time, the list of the app's
 * launcher activities, and its tiles ({@link WearTiles}). Nothing here is loaded without the option, or before the app is left.
 *
 * <p>It is a window, not an activity: the app's activities are stopped below it, as they are for `home` without the option,
 * and the app's lifecycle callbacks see nothing of it. Host draws it and sends it input as it does any window, so `tap`,
 * `nodes`, `shot`, `settle` and `rotary` work on it. docs/internals/wear-home.md.
 */
final class WearHome {
  static final String FACE = "face";
  static final String APPS = "apps";
  static final String TILES = "tiles";

  private final Application app;
  private final Consumer<Intent> start;
  private final Context context;
  private View window;
  private String screen;
  /** The tile on the screen, and the one {@link #TILES} leads to: the last one shown, or null for the first. */
  private WearTiles.Shown tile;
  private ComponentName lastTile;
  /** Of {@link #lastTile}: the container a widget was asked for in, or -1 for the one it prefers. */
  private int lastContainer = -1;

  /** {@code start}: what a tap on an app in the list does with its launcher intent. */
  WearHome(Application app, Consumer<Intent> start) {
    this.app = app;
    this.start = start;
    // Not the app's theme. The package is what the home screen's window has without the option (ShadowSimUiAutomation).
    context = new ContextThemeWrapper(app, android.R.style.Theme_DeviceDefault) {
      @Override
      public String getPackageName() {
        return "com.android.launcher3";
      }

      @Override
      public String getOpPackageName() {
        return getPackageName();
      }
    };
  }

  /** The screen shown: {@link #FACE}, {@link #APPS} or {@link #TILES}. */
  String screen() {
    return screen;
  }

  /** What to show again to get back to the tile on the screen, or null. */
  WearTiles.Asked tile() {
    return tile == null ? null : tile.asked;
  }

  /** One of the app's tiles, or a widget in CONTAINER, -1 for the one it prefers. */
  void show(ComponentName which, int container) {
    lastTile = which;
    lastContainer = container;
    show(TILES);
  }

  /** The tile {@code by} places from the one shown, or from the face: before the first one is the face, after the last one nothing. */
  private void swipe(int by) {
    List<ComponentName> tiles = WearTiles.carousel(app);
    int to = (tile == null ? -1 : tiles.indexOf(tile.asked.tile())) + by;
    if (to < 0) show(FACE);
    else if (to < tiles.size()) show(tiles.get(to), -1);
  }

  void show(String which) {
    if (tile != null) tile.close();
    tile = null;
    // `tile show` brings one back that was taken away.
    if (which.equals(TILES) && lastTile == null) lastTile = WearTiles.carousel(app).stream().findFirst().orElse(null);
    if (which.equals(TILES) && lastTile == null) which = FACE;
    View next = new Root(context, switch (which) {
      case APPS -> apps();
      case TILES -> new FrameLayout(context);
      default -> face();
    });
    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.OPAQUE);
    lp.setTitle(which.equals(APPS) ? "Apps" : which.equals(TILES) ? "Tile" : "Watch face");
    app.getSystemService(WindowManager.class).addView(next, lp);
    close();
    window = next;
    screen = which;
    if (!which.equals(TILES)) return;
    FrameLayout place = (FrameLayout) ((Root) next).getChildAt(0);
    tile = new WearTiles.Shown(context, lastTile, lastContainer, v -> {
      place.removeAllViews();
      place.addView(v);
    }, () -> {
      lastTile = null;
      lastContainer = -1;
      show(FACE);
    });
    tile.open(true);
  }

  void close() {
    if (tile != null) tile.close();
    tile = null;
    if (window != null) app.getSystemService(WindowManager.class).removeViewImmediate(window);
    window = null;
  }

  /** The crown's button, which on a Pixel Watch goes from the face to the apps and from anywhere else to the face. */
  void crown() {
    show(screen.equals(FACE) ? APPS : FACE);
  }

  private View face() {
    LinearLayout face = column();
    face.setGravity(Gravity.CENTER);
    face.setContentDescription("Watch face");
    TextClock time = new TextClock(context);
    time.setFormat12Hour("h:mm");  // as wide as the round screen lets it be: no AM or PM
    text(time, 56, Color.WHITE);
    face.addView(time);
    TextClock date = new TextClock(context);
    String day = android.text.format.DateFormat.getBestDateTimePattern(app.getResources().getConfiguration().getLocales().get(0), "EEEdMMM");
    date.setFormat12Hour(day);
    date.setFormat24Hour(day);
    text(date, 14, Color.LTGRAY);
    face.addView(date);
    return face;
  }

  private View apps() {
    LinearLayout list = column();
    // The first and the last row can be scrolled to the middle, where a round screen is widest.
    int height = app.getResources().getDisplayMetrics().heightPixels;
    list.setPadding(dp(20), height / 6, dp(20), height / 3);
    TextView title = new TextView(context);
    title.setText("Apps");
    text(title, 14, Color.LTGRAY);
    list.addView(title);
    PackageManager pm = app.getPackageManager();
    List<ResolveInfo> found = pm.queryIntentActivities(
        new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(app.getPackageName()), 0);
    for (ResolveInfo r : found) list.addView(row(pm, r));
    ScrollView scroll = new ScrollView(context);
    scroll.setVerticalScrollBarEnabled(false);
    scroll.addView(list);
    // The crown's turns go to the focused view.
    scroll.setFocusableInTouchMode(true);
    scroll.setDefaultFocusHighlightEnabled(false);
    return scroll;
  }

  private View row(PackageManager pm, ResolveInfo r) {
    LinearLayout row = new LinearLayout(context);
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setMinimumHeight(dp(52));
    row.setPadding(dp(8), 0, dp(8), 0);
    ImageView icon = new ImageView(context);
    try {
      icon.setImageDrawable(r.loadIcon(pm));
    } catch (RuntimeException e) {
      // An icon the framework cannot load here: the name is enough.
    }
    row.addView(icon, new LinearLayout.LayoutParams(dp(32), dp(32)));
    TextView label = new TextView(context);
    label.setText(r.loadLabel(pm));
    text(label, 15, Color.WHITE);
    label.setGravity(Gravity.START);
    label.setPadding(dp(10), 0, 0, 0);
    row.addView(label);
    ComponentName name = new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
    row.setOnClickListener(v -> start.accept(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        .setComponent(name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)));
    return row;
  }

  private LinearLayout column() {
    LinearLayout c = new LinearLayout(context);
    c.setOrientation(LinearLayout.VERTICAL);
    return c;
  }

  private static void text(TextView v, int sp, int color) {
    v.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
    v.setTextColor(color);
    v.setGravity(Gravity.CENTER);
  }

  private int dp(int n) {
    return Math.round(n * app.getResources().getDisplayMetrics().density);
  }

  /** The window's view: Back goes to the face, and nowhere from there. */
  private final class Root extends FrameLayout {
    private float downX, downY;

    Root(Context c, View content) {
      super(c);
      setBackgroundColor(Color.BLACK);
      addView(content);
      content.requestFocus();
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
      int what = e.getActionMasked();
      if (what == MotionEvent.ACTION_DOWN) {
        downX = e.getX();
        downY = e.getY();
      } else if (what == MotionEvent.ACTION_UP && swiped(e.getX() - downX, e.getY() - downY)) {
        // Seen here, so also when it starts on something to tap, which must not take it for a tap.
        MotionEvent none = MotionEvent.obtain(e);
        none.setAction(MotionEvent.ACTION_CANCEL);
        super.dispatchTouchEvent(none);
        none.recycle();
        return true;
      }
      return super.dispatchTouchEvent(e);
    }

    /** As on a Pixel Watch: the tiles are to the right of the face. */
    private boolean swiped(float x, float y) {
      if (Math.max(Math.abs(x), Math.abs(y)) < dp(40)) return false;
      if (Math.abs(x) <= Math.abs(y) || !screen.equals(TILES) && !(screen.equals(FACE) && x < 0)) return false;
      post(() -> {
        if (window == this) swipe(x < 0 ? 1 : -1);
      });
      return true;
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
      if (super.dispatchKeyEvent(e)) return true;
      if (e.getKeyCode() != KeyEvent.KEYCODE_BACK) return false;
      if (e.getAction() == KeyEvent.ACTION_UP && !screen.equals(FACE)) post(() -> {
        if (window == this) show(FACE);
      });
      return true;
    }
  }
}
