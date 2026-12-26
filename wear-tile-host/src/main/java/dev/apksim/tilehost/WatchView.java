package dev.apksim.tilehost;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.res.Resources;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Printer;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeProvider;
import android.widget.FrameLayout;
import androidx.glance.wear.core.WearWidgetProviderInfo;
import androidx.glance.wear.parcel.IWearWidgetProvider;
import androidx.wear.tiles.TileProvider;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.AbstractExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;

/**
 * A tile or a Wear widget as a watch's own renderer draws it: the package
 * {@code com.google.android.wearable.protolayout.renderer} of a Wear OS system image, whose APK the user brings.
 *
 * <p>The watch's system UI loads that package's classes and talks to them through a few interfaces that have an API
 * version and keep their names; this does the same, by reflection, as nothing of theirs is in this repository. The
 * renderer binds the app's service, asks, draws and updates by itself. It says nothing about a failure but in the log,
 * which {@code problems} reads, and what it has drawn only in its dump.
 */
@SuppressLint("ViewConstructor")
public final class WatchView extends ServiceView {
  private static final String API = "com.google.android.clockwork.prototiles.renderer.";
  /** What the renderer's own code reads for the name of the library that plays widgets, and that name. */
  private static final String LIBRARY_PROPERTY = "remote_compose.jni.lib.name", LIBRARY = "tiles_renderer";
  private static final int IN_VIEW = 0, OUT_OF_VIEW = 2;
  private static final long LOOK_MS = 100, SETTLED_MS = 500;

  /** How the renderer logs a request that failed. It asks again by itself. */
  private static final String NO_ANSWER = "Error getting tile response";

  private static ClassLoader loader;
  private static Object manager;
  private static Context managerFor;

  private final boolean widget;
  private final int container;
  private final Supplier<String> problems;
  private final Runnable look = () -> guard(this::look);
  private final FrameLayout content;
  /** What is wrong with a widget's metadata, or null. */
  private final String fault;
  private Object renderer;
  private IBinder app;
  /** When the renderer last drew an answer, as its dump has it, and the one of those that was counted. */
  private String drawn = "", seen = "";
  /** The request that is out has been given up on. */
  private boolean failedToAnswer;
  private long lookUntil;

  /**
   * RENDERER has the classes and libraries of its APK, RESOURCES what else is there; CONTAINER is as {@link WidgetView} has it.
   * PROBLEMS gives what the renderer logged about this service since it was last asked, or null.
   */
  public WatchView(Context activity, Resources resources, ComponentName service, int id, Consumer<String> failed, boolean widget,
      int container, ClassLoader renderer, Supplier<String> problems) throws ReflectiveOperationException {
    super(activity, service, widget ? WearWidgetProviderInfo.ACTION_BIND_WIDGET_PROVIDER : TileView.ACTION, id, failed);
    this.widget = widget;
    this.problems = problems;
    content = new FrameLayout(activity);
    content.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> watch());
    addView(content, fill());
    int type = widget ? container : 0;
    String wrong = null;
    try {
      if (type < 0) type = WidgetView.preferred(activity, service);
    } catch (Exception e) {
      type = 1;
      wrong = WidgetView.noContainer(e);
    }
    this.container = type;
    fault = wrong;
    if (loader == null) loader = load(renderer);
    if (managerFor != activity) {
      manager = manager(activity, resources);
      managerFor = activity;
    }
  }

  public int container() {
    return container;
  }

  private static ClassLoader load(ClassLoader made) throws ReflectiveOperationException {
    // It loads its library itself but where Build.FINGERPRINT is Robolectric's: there a class of its does, by this name.
    String before = System.getProperty(LIBRARY_PROPERTY);
    System.setProperty(LIBRARY_PROPERTY, LIBRARY);
    try {
      Class.forName("com.google.rc.Bridge", true, made);
    } catch (ClassNotFoundException e) {
      // One from before widgets.
    } finally {
      if (before == null) System.clearProperty(LIBRARY_PROPERTY);
      else System.setProperty(LIBRARY_PROPERTY, before);
    }
    return made;
  }

  private static Object manager(Context activity, Resources resources) throws ReflectiveOperationException {
    ThreadFactory threads = r -> {
      Thread t = new Thread(r, "apksim-tile-renderer");
      t.setDaemon(true);
      return t;
    };
    // Nothing shuts these down, so their threads end by themselves.
    Object executors = answers("ProtoTilesExecutors", Map.of(
        "getBackgroundExecutor", a -> Executors.newCachedThreadPool(threads),
        "getScheduledBackgroundExecutor", a -> ending(new ScheduledThreadPoolExecutor(1, threads)),
        "newSingleThreadBackgroundExecutor",
        a -> ending(new ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, new LinkedBlockingQueue<>(), threads)),
        "newUiExecutor", a -> new MainExecutor()));
    Object launch = answers("ProtoTilesLaunchActionCallback", Map.of("onAppLaunch", a -> {
      launch(activity, a[1]);
      return null;
    }));
    Object launches = answers("ProtoTilesLaunchActionCallback$ProtoTilesLaunchActionCallbackFactory",
        Map.of("getLaunchCallbackFor", a -> launch));
    // The rest of it (flags, a theme, sensors, a vendor's extension) is null, for which the renderer has defaults.
    Object config = answers("ProtoTilesManager$ProtoTilesManagerConfig", Map.of(
        "getExecutors", a -> executors, "getUiContext", a -> activity, "getLaunchCallbackFactory", a -> launches));
    Object entry = loader.loadClass(API + "proxy.ProtoTilesManagerProxyEntryPoint").getConstructor().newInstance();
    int version = (Integer) entry.getClass().getMethod("getApiVersion").invoke(entry);
    Class<?> type = (Class<?>) entry.getClass().getMethod("getMainApi", int.class).invoke(entry, version);
    return type.getConstructor(loader.loadClass(API + "ProtoTilesManager$ProtoTilesManagerConfig"), Resources.class)
        .newInstance(config, resources);
  }

  private static ThreadPoolExecutor ending(ThreadPoolExecutor pool) {
    pool.setKeepAliveTime(10, TimeUnit.SECONDS);
    pool.allowCoreThreadTimeOut(true);
    return pool;
  }

  /** An object of the renderer's interface TYPE, whose methods answer by name; one that is not there answers null. */
  private static Object answers(String type, Map<String, Function<Object[], Object>> methods) throws ClassNotFoundException {
    return Proxy.newProxyInstance(loader, new Class<?>[] {loader.loadClass(API + type)}, (self, method, a) -> {
      switch (method.getName()) {
        case "equals":
          return self == a[0];
        case "hashCode":
          return System.identityHashCode(self);
        case "toString":
          return type;
        default:
          Function<Object[], Object> answer = methods.get(method.getName());
          return answer == null ? null : answer.apply(a);
      }
    });
  }

  private static void launch(Context activity, Object intent) {
    try {
      if (intent instanceof PendingIntent) ((PendingIntent) intent).send();
      else activity.startActivity((Intent) intent);
    } catch (PendingIntent.CanceledException | RuntimeException e) {
      android.util.Log.w("TileView", "a click's intent", e);
    }
  }

  private static Object call(Object on, String type, String method, Class<?>[] types, Object... a) throws Exception {
    try {
      return loader.loadClass(API + type).getMethod(method, types).invoke(on, a);
    } catch (InvocationTargetException e) {
      if (e.getCause() instanceof Exception) throw (Exception) e.getCause();
      throw e;
    }
  }

  private void tell(String method, Class<?> type, Object value) throws Exception {
    call(renderer, "ProtoTilesTileRenderer", method, new Class<?>[] {type}, value);
  }

  @Override
  public void bind() {
    if (fault == null) super.bind();
    else fail(fault);
  }

  /** Bound here too: the renderer has no part in adding and removing one, which the system UI tells the app itself. */
  @Override
  void connected(IBinder binder, boolean added) {
    app = binder;
    if (added) {
      event(true, () -> {
        if (widget) WidgetView.added(IWearWidgetProvider.Stub.asInterface(app), WidgetView.handle(service, id, container));
        else TileView.added(TileProvider.Stub.asInterface(app), id);
      });
    }
    if (renderer != null) return;
    guard(() -> {
      renderer = call(manager, "ProtoTilesManager", "getTileRendererFor",
          new Class<?>[] {int.class, ComponentName.class, int.class}, id, service, container);
      tell("attach", ViewGroup.class, content);
      tell("setUpdatesEnabled", boolean.class, true);
      if (entered) entered();
    });
    if (failed()) renderer = null;  // half set up: a refresh would put "no answer" in the place of the reason
  }

  @Override
  void disconnected() {
    app = null;
  }

  @Override
  public void refresh() {
    if (renderer == null) return;
    expectAnswer(widget ? "widget request" : "tile request");
    failedToAnswer = false;
    problems.get();  // about a request the renderer made by itself
    guard(() -> tell("fetchTileContents", boolean.class, true));
    watch();
  }

  /** The app says its content has changed: when it is asked for again is the renderer's to decide, as on a watch. */
  @Override
  public void update() {
    if (renderer == null) return;
    guard(() -> call(call(manager, "ProtoTilesManager", "getUpdateRequester", new Class<?>[0]), "ProtoTilesUpdateRequester",
        "requestTileContentsUpdate", new Class<?>[] {ComponentName.class}, service));
    watch();
  }

  @Override
  public void enter() {
    if (entered) return;
    entered = true;
    if (renderer != null) entered();
  }

  private void entered() {
    guard(() -> tell("setTileVisibility", int.class, IN_VIEW));
    visibilityEvent("sendTileEnterEvent");
  }

  @Override
  public void leave() {
    if (!entered) return;
    entered = false;
    if (renderer == null) return;
    guard(() -> tell("setTileVisibility", int.class, OUT_OF_VIEW));
    visibilityEvent("sendTileLeaveEvent");
  }

  private void visibilityEvent(String method) {
    event(true, () -> call(call(manager, "ProtoTilesManager", "getVisibilityEventSender", new Class<?>[0]),
        "ProtoTilesVisibilityEventSender", method, new Class<?>[] {int.class, ComponentName.class}, id, service));
  }

  @Override
  public void close() {
    super.close();
    Object old = renderer;
    renderer = null;
    event(old != null, () -> call(old, "ProtoTilesTileRenderer", "destroy", new Class<?>[0]));
  }

  @Override
  public void remove() {
    leave();
    IBinder to = app;
    if (to == null || !widget) {
      event(to != null, () -> TileView.removed(TileProvider.Stub.asInterface(to), id));
      close();
      return;
    }
    main.postDelayed(this::close, ANSWER_MS);
    event(true, () -> WidgetView.removed(IWearWidgetProvider.Stub.asInterface(to), WidgetView.handle(service, id, container),
        () -> main.post(this::close)));
  }

  /** Looks at what the renderer does, for as long as it may be asking: a click makes it ask, as a refresh does. */
  private void watch() {
    lookUntil = SystemClock.uptimeMillis() + SETTLED_MS;
    main.removeCallbacks(look);
    main.post(look);
  }

  /**
   * What it logged since the last look takes the content's place, and what it drew since then takes a failure's. No look
   * follows once it has nothing to answer, so the screen can be still.
   */
  private void look() throws Exception {
    if (renderer == null) return;
    main.removeCallbacks(look);
    String problem = problems.get();
    boolean asking = readDump();
    // An earlier request's, if one after it was answered and drawn.
    if (problem != null && problem.startsWith(NO_ANSWER) && !asking && !drawn.equals(seen)) problem = null;
    if (problem != null) {
      seen = drawn;
      fail(problem);
    } else if (!drawn.equals(seen)) {
      seen = drawn;
      renders++;
      answer();
      String refused = refused(content);
      if (refused != null) {
        fail(refused);
        return;
      }
      for (int i = getChildCount() - 1; i >= 0; i--) if (getChildAt(i) != content) removeViewAt(i);
      if (content.getParent() == null) addView(content, fill());
      content.setVisibility(VISIBLE);
    }
    if (asking || waiting() || SystemClock.uptimeMillis() < lookUntil) main.postDelayed(look, LOOK_MS);
  }

  /**
   * Why the player in VIEW has no document, or null. It draws nothing for one with an operation it lacks, logs nothing, and
   * throws when it is asked for its texts, which would be the app's crash.
   */
  private static String refused(View view) {
    AccessibilityNodeProvider nodes = view.getAccessibilityNodeProvider();
    try {
      if (nodes != null) nodes.createAccessibilityNodeInfo(AccessibilityNodeProvider.HOST_VIEW_ID);
    } catch (RuntimeException e) {
      return "the renderer could not read its document, which may have a Remote Compose operation it lacks: " + e.getMessage();
    }
    if (!(view instanceof ViewGroup)) return null;
    for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) {
      String why = refused(((ViewGroup) view).getChildAt(i));
      if (why != null) return why;
    }
    return null;
  }

  /** Reads when it last drew an answer into {@link #drawn}. Whether a request is out, which the app has not answered. */
  private boolean readDump() throws Exception {
    List<String> lines = new ArrayList<>();
    call(manager, "ProtoTilesManager", "dump", new Class<?>[] {Printer.class}, (Printer) lines::add);
    boolean mine = false;
    String asked = "", answered = "";
    for (String line : lines) {
      if (line.contains("TileHandle(")) mine = line.contains(service.flattenToShortString() + ":" + id + " ");
      if (!mine) continue;
      int at = line.indexOf(": ");
      if (at < 0) continue;
      String value = line.substring(at + 2);
      switch (line.substring(0, at).trim()) {
        case "lastOnFetchContent":
          asked = value;
          break;
        case "lastContentReceived":
          answered = value;
          break;
        case "lastInflationFinished":
          drawn = value;
          break;
        default:
      }
    }
    return asked.compareTo(answered) > 0 && !failedToAnswer;
  }

  /** The failure hides the content, which stays where the renderer draws: what it draws next is seen by its layout. */
  @Override
  void discard() {
    failedToAnswer = true;
    content.setVisibility(INVISIBLE);
    addView(content, fill());
  }

  @Override
  public boolean dispatchTouchEvent(MotionEvent e) {
    boolean up = e.getActionMasked() == MotionEvent.ACTION_UP;
    if (up) problems.get();
    boolean taken = super.dispatchTouchEvent(e);
    if (up) watch();
    return taken;
  }

  @Override
  public String status() {
    String status = super.status();
    return status.startsWith("shown") ? "shown by the watch's renderer renders=" + renders : status;
  }

  /** The service {@code triggerUpdate} binds, or null before a tile was shown. */
  public static IBinder updates(Intent intent) throws Exception {
    return manager == null ? null
        : (IBinder) call(manager, "ProtoTilesManager", "getUpdateRequesterBinder", new Class<?>[] {Intent.class}, intent);
  }

  private static final class MainExecutor extends AbstractExecutorService {
    private final android.os.Handler main = new android.os.Handler(Looper.getMainLooper());

    @Override
    public void execute(Runnable r) {
      main.post(r);
    }

    @Override
    public void shutdown() {}

    @Override
    public List<Runnable> shutdownNow() {
      return List.of();
    }

    @Override
    public boolean isShutdown() {
      return false;
    }

    @Override
    public boolean isTerminated() {
      return false;
    }

    @Override
    public boolean awaitTermination(long timeout, TimeUnit unit) {
      return false;
    }
  }
}
