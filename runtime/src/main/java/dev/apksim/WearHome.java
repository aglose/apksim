package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.ContextThemeWrapper;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextClock;
import android.widget.TextView;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.function.Supplier;

/**
 * What a watch shows when no app is in front ({@code --launcher}): a watch face with the time, the list of the app's
 * launcher activities, its notifications ({@link WearNotifications}), its tiles ({@link WearTiles}) and
 * the choice of its watch faces ({@link WearWatchFaces}), one of which can take the place of the time. Without the option none of it is
 * shown, and only a {@code watchface} command loads this class, to ask which face is the watch's.
 *
 * <p>It is a window, not an activity: the app's activities are stopped below it, as they are for `home` without the option,
 * and the app's lifecycle callbacks see nothing of it. Host draws it and sends it input as it does any window, so `tap`,
 * `nodes`, `shot`, `settle` and `rotary` work on it. docs/internals/wear-home.md.
 */
final class WearHome {
  static final String FACE = "face";
  static final String APPS = "apps";
  static final String NOTIFICATIONS = "notifications";
  static final String TILES = "tiles";
  static final String FACES = "faces";

  private static final int CHIP = 0xFF2A2B2E;

  /**
   * The app's watch face that the user has picked, or null for the clock here. It outlives the screens, as a watch's
   * wallpaper stays bound while an app is in front.
   */
  private static WearWatchFaces.Face picked;
  private static WearWatchFaces.Shown live;
  /** What {@link #live} was made for: with another language or size there is a new one. */
  private static Configuration madeFor;
  /** Where {@link #live} is drawn: on the last screen with it, which another one may cover. */
  private static FrameLayout place;
  /** The one of these that has a window, or null while the app is in front. */
  private static WearHome shown;

  private final Application app;
  private final Consumer<Intent> start;
  private final Supplier<Notifications> notifications;
  final Context context;
  private View window;
  private String screen;
  /** The notifications' screen once it has been shown; it knows which of its own parts it is on. */
  private WearNotifications stream;
  /** The tile on the screen, and the one {@link #TILES} leads to: the last one shown, or null for the first. */
  private WearTiles.Shown tile;
  private ComponentName lastTile;
  /** Of {@link #lastTile}: the container a widget was asked for in, or -1 for the one it prefers. */
  private int lastContainer = -1;
  /** What was posted when the screen was drawn ({@link #tick}). */
  private String posted = "";
  /** What is over the app's watch face, or null while no such face is on the screen. */
  private LinearLayout over;
  /** The statuses of ongoing activities on the screen, with what each is of. */
  private final Map<TextView, WearOngoing> counting = new HashMap<>();

  /** {@code start}: what a tap on an app in the list does with its launcher intent. */
  WearHome(Application app, Consumer<Intent> start, Supplier<Notifications> notifications) {
    this.app = app;
    this.start = start;
    this.notifications = notifications;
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

  /** The screen shown: {@link #FACE}, {@link #APPS}, {@link #NOTIFICATIONS} or {@link #TILES}. */
  String screen() {
    return screen;
  }

  /** Whether it has a window: not once the app is in front. */
  boolean isOpen() {
    return window != null;
  }

  /** What to show again to get back to the tile on the screen, or null. */
  WearTiles.Asked tile() {
    return tile == null ? null : tile.asked;
  }

  /** One of the app's tiles, or a widget in CONTAINER, -1 for the one it prefers. */
  void show(ComponentName which, int container) {
    WearTiles.bringBack(which);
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

  /** From an open notification, or a reply to it, to the list of them. */
  void list() {
    if (stream.back()) {
      while (stream.back()) {}
      show(NOTIFICATIONS);
    }
  }

  /** The user picks one of the app's watch faces, or null for the clock. */
  void choose(WearWatchFaces.Face face) {
    if (live != null && !(live.face.equals(face) && !live.failed())) dropFace();
    picked = face;
    show(FACE);
  }

  /** The user's face, also when it is not loaded, or null for the clock. */
  static WearWatchFaces.Face picked() {
    return picked;
  }

  /** Whether one of the watch's own screens is in front. */
  static boolean front() {
    return shown != null;
  }

  static WearWatchFaces.Shown live() {
    return live;
  }

  /** FACE's package is installed: the picked face of an older build of it goes, as on a watch, and is made of the new one when it is next in front. */
  static void installed(WearWatchFaces.Face face) {
    if (live != null && live.face.name().equals(face.name()) && !live.face.equals(face)) dropFace();
  }

  /** The user has taken the face away, on whatever screen that was. */
  static void takeAway() {
    dropFace();
    picked = null;
    if (shown != null && (shown.screen.equals(FACE) || shown.screen.equals(FACES))) shown.show(shown.screen);
  }

  /** The app's process is another one: the watch still has the face, and binds it again. */
  static void restarted() {
    dropFace();
  }

  private static void dropFace() {
    WearWatchFaces.Shown old = live;
    live = null;
    if (old != null) old.close();
    place = null;  // with the face's view and what was over it
  }

  void show(String which) {
    if (tile != null) tile.close();
    tile = null;
    List<ComponentName> tiles = which.equals(TILES) ? WearTiles.carousel(app) : List.of();
    if (which.equals(TILES) && !tiles.contains(lastTile)) {
      lastTile = tiles.isEmpty() ? null : tiles.get(0);
      lastContainer = -1;
    }
    if (which.equals(TILES) && lastTile == null) which = FACE;
    boolean own = which.equals(FACE) && picked != null;
    if (own && live != null && app.getResources().getConfiguration().diff(madeFor) != 0) dropFace();
    if (!own && live != null) live.stop();
    if (!which.equals(NOTIFICATIONS)) stream = null;
    else if (stream == null) stream = new WearNotifications(this, notifications.get());
    screen = which;
    over = null;
    posted = posted();
    counting.clear();
    View next = new Root(context, switch (which) {
      case APPS -> apps();
      case NOTIFICATIONS -> stream.view();
      case TILES -> new FrameLayout(context);
      case FACES -> faces();
      default -> face();
    });
    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
        WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.OPAQUE);
    lp.setTitle(which.equals(APPS) ? "Apps" : which.equals(NOTIFICATIONS) ? "Notifications" : which.equals(TILES) ? "Tile" : which.equals(FACES) ? "Watch faces" : "Watch face");
    app.getSystemService(WindowManager.class).addView(next, lp);
    close();
    window = next;
    shown = this;
    if (over != null) live.front();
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

  /** The app's notifications as last looked at, of which the list of apps has only the ongoing activities; "" without any. Nothing of theirs is loaded for an app that posts none. */
  private String posted() {
    return LazySystemServices.isLoaded("notification") ? notifications.get().shownKeys(APPS.equals(screen)) : "";
  }

  /** A few times a second: the face, the list's ongoing activities and the notifications follow what the app posts and takes back, not under a finger. */
  void tick() {
    count();
    if (screen.equals(FACE) && live != null && live.failed() && live.view().isAttachedToWindow()) show(FACE);
    if (screen.equals(TILES) || ((Root) window).touched || posted().equals(posted) || stream != null && !stream.changed()) return;
    if (over != null && !live.failed()) {
      // The face stays as it is: moved to another window it would lose its surface each time.
      posted = posted();
      counting.clear();
      over.removeAllViews();
      waiting(over);
      return;
    }
    View before = ((Root) window).getChildAt(0);
    int down = stream != null && stream.leaves() ? 0 : before.getScrollY();  // the list has a place of its own
    show(screen);
    scrollTo(((Root) window).getChildAt(0), down);
  }

  /** Where {@code now}, a new view of what was there before, is scrolled to once it is laid out. */
  static void scrollTo(View now, int down) {
    if (down > 0) now.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
      @Override
      public void onLayoutChange(View v, int l, int t, int r, int b, int l0, int t0, int r0, int b0) {
        v.removeOnLayoutChangeListener(this);
        v.scrollTo(0, down);
      }
    });
  }

  /** The app is in front again. */
  void leave() {
    if (live != null) live.stop();
    close();
    if (shown == this) shown = null;
  }

  private void close() {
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
    if (picked == null) return clock();
    place = new FrameLayout(context) {
      @Override
      public boolean onTouchEvent(MotionEvent event) {
        if (live != null) live.touch(event);
        return true;
      }
    };
    place.setContentDescription("Watch face");
    if (live == null) {
      madeFor = new Configuration(app.getResources().getConfiguration());
      live = new WearWatchFaces.Shown(app, context, picked, WearHome::draw, WearHome::takeAway);
      live.open();
    } else if (!live.failed()) {
      draw(live.view());
    }
    if (live.failed()) return clock();  // the log and `watchface` say why
    // Over the face, as the system draws them on a watch.
    over = column();
    over.setPadding(0, 0, 0, dp(10));
    waiting(over);
    place.addView(over, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT,
        Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL));
    return place;
  }

  /** The face's view, below what is over it. It is another one when the face has been made again. */
  private static void draw(View face) {
    if (face.getParent() instanceof ViewGroup old) old.removeView(face);
    if (place.getChildAt(0) instanceof SurfaceView) place.removeViewAt(0);
    place.addView(face, 0);
  }

  private View clock() {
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
    waiting(face);
    return face;
  }

  /** What waits for the user and what goes on, at the bottom of a face. */
  private void waiting(LinearLayout face) {
    int waiting = posted().isEmpty() ? 0 : notifications.get().shown().size();
    if (waiting > 0) {
      TextView dot = new TextView(context);
      dot.setText("\u25CF");
      dot.setContentDescription(waiting == 1 ? "1 notification" : waiting + " notifications");
      text(dot, 10, 0xFFFF9E80);
      dot.setPadding(0, dp(12), 0, 0);
      face.addView(dot);
    }
    // As on a watch: what goes on is at the bottom of the face, with its icon. The newest, when there are several.
    List<WearOngoing> ongoing = ongoing();
    if (!ongoing.isEmpty()) {
      WearOngoing first = ongoing.get(0);
      LinearLayout chip = new LinearLayout(context);
      chip.setGravity(Gravity.CENTER);
      chip.setMinimumHeight(dp(32));
      chip.setPadding(dp(12), 0, dp(12), 0);
      chip.setBackground(round(CHIP, dp(16)));
      chip.setContentDescription(first.title);
      chip.addView(icon(first), new LinearLayout.LayoutParams(dp(18), dp(18)));
      TextView status = status(first, 13);
      status.setMaxWidth(dp(96));
      status.setPadding(dp(6), 0, 0, 0);
      chip.addView(status);
      chip.setOnClickListener(v -> notifications.get().touch(first));
      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
      lp.topMargin = dp(8);
      lp.gravity = Gravity.CENTER_HORIZONTAL;
      face.addView(chip, lp);
    }
  }

  /** The watch faces to pick from: the clock and the app's own, with the pictures its manifest has for this. */
  private View faces() {
    LinearLayout list = list("Watch faces");
    list.addView(row("Clock", null, picked == null, v -> choose(null)));
    PackageManager pm = app.getPackageManager();
    for (ServiceInfo s : WearWatchFaces.faces(app)) {
      WearWatchFaces.Face face = WearWatchFaces.Face.of(WearWatchFaces.name(s));
      list.addView(row(s.loadLabel(pm), WearWatchFaces.preview(app, s), face.equals(picked), v -> choose(face)));
    }
    return scroll(list);
  }

  private View apps() {
    LinearLayout list = list("Apps");
    PackageManager pm = app.getPackageManager();
    List<ResolveInfo> found = pm.queryIntentActivities(
        new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(app.getPackageName()), 0);
    for (WearOngoing o : ongoing()) {
      LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
      lp.topMargin = dp(4);
      list.addView(row(o), lp);
    }
    for (ResolveInfo r : found) list.addView(row(pm, r));
    return scroll(list);
  }

  private List<WearOngoing> ongoing() {
    return posted().isEmpty() ? List.of() : notifications.get().ongoing();
  }

  /** Something that goes on, above the apps: its icon, its title and its status. */
  private View row(WearOngoing o) {
    LinearLayout row = new LinearLayout(context);
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setMinimumHeight(dp(52));
    row.setPadding(dp(12), dp(6), dp(12), dp(6));
    row.setBackground(round(CHIP, dp(26)));
    row.addView(icon(o), new LinearLayout.LayoutParams(dp(24), dp(24)));
    LinearLayout words = column();
    words.setPadding(dp(10), 0, 0, 0);
    TextView title = new TextView(context);
    title.setText(o.title);
    text(title, 15, Color.WHITE);
    title.setGravity(Gravity.START);
    title.setSingleLine(true);
    title.setEllipsize(TextUtils.TruncateAt.END);
    words.addView(title);
    TextView status = status(o, 13);
    status.setGravity(Gravity.START);
    words.addView(status);
    row.addView(words);
    row.setOnClickListener(v -> notifications.get().touch(o));
    return row;
  }

  private ImageView icon(WearOngoing o) {
    ImageView icon = new ImageView(context);
    try {
      Drawable d = o.icon == null ? null : notifications.get().load(o.icon);
      if (d != null) d.mutate().setTint(Color.WHITE);
      icon.setImageDrawable(d);
    } catch (RuntimeException e) {
      // An icon the framework cannot load here: the words are enough.
    }
    return icon;
  }

  /** Its status, which counts while it is on the screen ({@link #count}). */
  private TextView status(WearOngoing o, int sp) {
    TextView v = new TextView(context);
    v.setText(o.status(SystemClock.elapsedRealtime()));
    text(v, sp, Color.LTGRAY);
    v.setSingleLine(true);
    v.setEllipsize(TextUtils.TruncateAt.END);
    counting.put(v, o);
    return v;
  }

  /**
   * The timers go on. From {@link #tick} and not a message of the view's: one that is always due within a second would keep
   * `settle` waiting for as long as something goes on.
   */
  private void count() {
    long now = SystemClock.elapsedRealtime();
    counting.forEach((v, o) -> {
      String text = o.status(now);
      if (!text.contentEquals(v.getText())) v.setText(text);
    });
  }

  static GradientDrawable round(int color, float radius) {
    GradientDrawable d = new GradientDrawable();
    d.setColor(color);
    d.setCornerRadius(radius);
    return d;
  }

  /** A column under a title, whose first and last row can be scrolled to the middle, where a round screen is widest. */
  LinearLayout list(String name) {
    LinearLayout list = column();
    int height = app.getResources().getDisplayMetrics().heightPixels;
    list.setPadding(dp(20), height / 6, dp(20), height / 3);
    TextView title = new TextView(context);
    title.setText(name);
    text(title, 14, Color.LTGRAY);
    list.addView(title);
    return list;
  }

  ScrollView scroll(LinearLayout list) {
    ScrollView scroll = new ScrollView(context);
    scroll.setVerticalScrollBarEnabled(false);
    scroll.addView(list);
    // The crown's turns go to the focused view.
    scroll.setFocusableInTouchMode(true);
    scroll.setDefaultFocusHighlightEnabled(false);
    return scroll;
  }

  private View row(PackageManager pm, ResolveInfo r) {
    Drawable icon = null;
    try {
      icon = r.loadIcon(pm);
    } catch (RuntimeException e) {
      // An icon the framework cannot load here: the name is enough.
    }
    ComponentName name = new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
    return row(r.loadLabel(pm), icon, false, v -> start.accept(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        .setComponent(name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)));
  }

  private View row(CharSequence words, Drawable picture, boolean selected, View.OnClickListener tapped) {
    LinearLayout row = new LinearLayout(context);
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setMinimumHeight(dp(52));
    row.setPadding(dp(8), 0, dp(8), 0);
    if (selected) row.setBackground(round(CHIP, dp(26)));
    row.setSelected(selected);
    ImageView icon = new ImageView(context);
    icon.setImageDrawable(picture);
    row.addView(icon, new LinearLayout.LayoutParams(dp(32), dp(32)));
    TextView label = new TextView(context);
    label.setText(words);
    text(label, 15, Color.WHITE);
    label.setGravity(Gravity.START);
    label.setPadding(dp(10), 0, 0, 0);
    row.addView(label);
    row.setOnClickListener(tapped);
    return row;
  }

  LinearLayout column() {
    LinearLayout c = new LinearLayout(context);
    c.setOrientation(LinearLayout.VERTICAL);
    return c;
  }

  static void text(TextView v, int sp, int color) {
    v.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
    v.setTextColor(color);
    v.setGravity(Gravity.CENTER);
  }

  int dp(int n) {
    return Math.round(n * app.getResources().getDisplayMetrics().density);
  }

  /** The window's view: Back goes from the others to the face, by way of the list from one notification, and nowhere from the face. */
  private final class Root extends FrameLayout {
    private boolean down;
    /** A finger is down on it, or was and its click is still to come: a view posts that. */
    boolean touched;
    private float downX;
    private float downY;
    /** The finger has moved too far to be tapping the app's watch face, which has been told that the touch is over. */
    private boolean moved;
    /** A finger that stays on the face leads to the others, as on a watch: what it is on hears that the touch is over. */
    private final Runnable held = () -> {
      if (window != this) return;
      MotionEvent none = MotionEvent.obtain(SystemClock.uptimeMillis(), SystemClock.uptimeMillis(), MotionEvent.ACTION_CANCEL, downX, downY, 0);
      super.dispatchTouchEvent(none);
      none.recycle();
      WearHome.this.show(FACES);
    };

    Root(Context c, View content) {
      super(c);
      setBackgroundColor(Color.BLACK);
      addView(content);
      content.requestFocus();
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
      int what = e.getActionMasked();
      down = what != MotionEvent.ACTION_UP && what != MotionEvent.ACTION_CANCEL;
      if (down) touched = true;
      try {
        return touch(e, what);
      } finally {
        if (!down) post(() -> touched = down);
      }
    }

    private boolean touch(MotionEvent e, int what) {
      if (what == MotionEvent.ACTION_DOWN) {
        downX = e.getX();
        downY = e.getY();
        moved = false;
        if (screen.equals(FACE)) postDelayed(held, ViewConfiguration.getLongPressTimeout());
      } else {
        boolean far = Math.hypot(e.getX() - downX, e.getY() - downY) > ViewConfiguration.get(context).getScaledTouchSlop();
        if (what != MotionEvent.ACTION_MOVE || far) removeCallbacks(held);
        // Also where it goes up, which may be the first event since it came down.
        if (far && over != null && !moved && (what == MotionEvent.ACTION_MOVE || what == MotionEvent.ACTION_UP)) {
          moved = true;
          cancel(e);
        }
      }
      if (what == MotionEvent.ACTION_UP && swiped(e.getX() - downX, e.getY() - downY)) {
        // Seen here, so also when it starts on something to tap, which must not take it for a tap.
        cancel(e);
        return true;
      }
      return moved || super.dispatchTouchEvent(e);
    }

    /** What is under the finger hears that the touch is over, and that it was no tap. */
    private void cancel(MotionEvent e) {
      MotionEvent none = MotionEvent.obtain(e);
      none.setAction(MotionEvent.ACTION_CANCEL);
      super.dispatchTouchEvent(none);
      none.recycle();
    }

    /** As on a Pixel Watch: the notifications are below the face, and the tiles to its right. */
    private boolean swiped(float x, float y) {
      if (Math.max(Math.abs(x), Math.abs(y)) < dp(40)) return false;
      boolean sideways = Math.abs(x) > Math.abs(y);
      if (!screen.equals(TILES) && !(screen.equals(FACE) && (sideways ? x < 0 : y < 0)) || screen.equals(TILES) && !sideways) return false;
      post(() -> {
        if (window != this) return;
        if (sideways) swipe(x < 0 ? 1 : -1);
        else show(NOTIFICATIONS);
      });
      return true;
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
      if (super.dispatchKeyEvent(e)) return true;
      if (e.getKeyCode() != KeyEvent.KEYCODE_BACK) return false;
      if (e.getAction() == KeyEvent.ACTION_UP && !screen.equals(FACE)) post(() -> {
        if (window == this) show(stream != null && stream.back() ? NOTIFICATIONS : FACE);
      });
      return true;
    }
  }
}
