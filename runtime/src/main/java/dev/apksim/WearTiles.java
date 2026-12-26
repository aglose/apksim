package dev.apksim;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.res.ApkAssets;
import android.content.res.AssetManager;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.graphics.Color;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import android.view.Gravity;
import android.view.View;
import android.widget.TextView;
import com.google.wear.services.tiles.TileInstance;
import com.google.wear.services.tiles.TileProvider;
import com.google.wear.services.tiles.TilesManager;
import dev.apksim.plugin.TileRenderer.Tile;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.BiConsumer;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import org.robolectric.Shadows;

/**
 * Wear OS tiles: the `tile` control command. On a watch the system UI, another app, binds an app's {@code TileService},
 * asks it for a layout and draws that; the app has no renderer. Here that part is the tile host (wear-tile-host/), an APK
 * of ours in a class loader that sees nothing of the app, so the two exchange parcels as two processes do and an app
 * shrunk by R8, or built with another version of the tiles library, works like any other.
 *
 * <p>A Wear widget (Glance Wear) is shown the same way: its service answers with a Remote Compose document, which the host
 * plays in a container of the watch's.
 *
 * <p>The tile is shown in an activity of this class, on the app's stack, or with --launcher beside the watch face ({@link WearHome}): input, screenshots, `nodes` and `settle` treat it
 * as they do any screen, an activity the tile opens goes above it, and Back returns. Nothing here is loaded before the
 * command is used. docs/internals/wear-tiles.md.
 */
final class WearTiles {
  private static final String ACTION = "androidx.wear.tiles.action.BIND_TILE_PROVIDER";
  private static final String UPDATE_ACTION = "androidx.wear.tiles.action.BIND_UPDATE_REQUESTER";
  /** A Wear widget's service, and what its library binds to send new content (Glance Wear). */
  private static final String WIDGET_ACTION = "androidx.glance.wear.action.BIND_WIDGET_PROVIDER";
  private static final String WIDGET_UPDATE_ACTION = "androidx.glance.wear.action.BIND_UPDATE_REQUESTER";
  /** The containers a widget can be shown in, by TilesManager's numbers. */
  private static final List<String> CONTAINER_NAMES = List.of("tile", "large", "small");
  private static final String TILE = "dev.apksim.tile", CONTAINER = "dev.apksim.container";
  /** The tile host's APK: read by DexLoading too, as one of the system's files. */
  private static final String HOST_APK = "apksim.tileHost";

  private static ClassLoader hostLoader;
  private static AssetManager hostAssets;
  private static ClassLoader faceLoader;
  /** The ids of the tiles the user "has": the first `tile show` of one adds it, `tile remove` takes it away. */
  private static final Map<ComponentName, Integer> ADDED = new ConcurrentHashMap<>();
  /** The container each widget was last shown in. */
  private static final Map<ComponentName, Integer> CONTAINERS = new ConcurrentHashMap<>();
  /** The ids of those being added: a service that was never bound has not heard of it, so the next `tile show` adds the same one. */
  private static final Map<ComponentName, Integer> ADDING = new ConcurrentHashMap<>();
  private static int nextId = 1;
  private static Binder updates;
  /** The service of the last widget's renderer for what its app sends, or null, as nobody answers. The app binds from any thread. */
  private static volatile IBinder widgetUpdates;
  /** The tile shown, or null. */
  private static Shown current;
  /** The tiles the user has taken away: the carousel leaves them out ({@link #carousel}). */
  private static final Set<ComponentName> TAKEN = new HashSet<>();

  private WearTiles() {}

  /** {@code start} puts a tile on the screen; the number is the container of a widget, or -1 for the one it prefers. */
  static String command(Application app, BiConsumer<ComponentName, Integer> start, String[] a) {
    String sub = a.length > 1 ? a[1] : "status";
    switch (sub) {
      case "list" -> {
        List<ServiceInfo> tiles = tiles(app);
        if (tiles.isEmpty()) return "tiles: none (no service with an intent filter for " + ACTION + " or " + WIDGET_ACTION + ")";
        StringBuilder b = new StringBuilder("tiles:");
        for (ServiceInfo s : tiles) {
          b.append(b.length() == 6 ? " " : "; ").append(name(s).flattenToShortString())
              .append(" \"").append(s.loadLabel(app.getPackageManager())).append('"');
          if (isWidget(app, name(s))) b.append(" widget");
        }
        return b.toString();
      }
      case "show" -> {
        int container = a.length == 4 ? CONTAINER_NAMES.indexOf(a[3]) : -1;
        if (a.length < 3 || a.length > 4 || a.length == 4 && container < 0) {
          return Answers.failed("usage: tile show COMPONENT [large | small | tile]");
        }
        ComponentName tile;
        try {
          tile = find(app, a[2]);
        } catch (IllegalArgumentException e) {
          return Answers.failed("error: " + e.getMessage());
        }
        String missing = missing();
        if (missing != null) return Answers.failed("error: " + missing);
        if (container >= 0 && !isWidget(app, tile)) return Answers.failed("error: " + a[2] + " is a tile, which has no container");
        start.accept(tile, container);
        return "ok " + tile.flattenToShortString();
      }
      case "add" -> {
        if (a.length != 3) return Answers.failed("usage: tile add COMPONENT");
        try {
          ComponentName tile = find(app, a[2]);
          TAKEN.remove(tile);
          return "ok " + tile.flattenToShortString();
        } catch (IllegalArgumentException e) {
          return Answers.failed("error: " + e.getMessage());
        }
      }
      case "refresh" -> {
        if (current == null) return Answers.failed("error: no tile is shown (tile show COMPONENT)");
        if (current.error != null) return Answers.failed("error: " + current.error);
        current.run(Tile::refresh);
        return "ok";
      }
      case "remove" -> {
        if (a.length > 3) return Answers.failed("usage: tile remove [COMPONENT]");
        if (a.length == 3) {
          try {
            remove(app, find(app, a[2]));
          } catch (IllegalArgumentException e) {
            return Answers.failed("error: " + e.getMessage());
          }
          return "ok";
        }
        if (current == null) return Answers.failed("error: no tile is shown (tile show COMPONENT)");
        current.takeAway();
        return "ok";
      }
      case "status" -> {
        return current == null ? "no tile" : current.tile.flattenToShortString() + " " + current.status();
      }
      default -> {
        return Answers.failed("usage: tile [status | list | show COMPONENT [large | small | tile] | refresh | add COMPONENT | remove [COMPONENT]]");
      }
    }
  }

  /** Why no tile can be drawn here, or null. */
  static String missing() {
    return Files.isRegularFile(hostApk()) || !TileRenderers.none() ? null : noHost();
  }

  private static String noHost() {
    return "no tile host at " + hostApk() + ": tiles need a source checkout of apksim, where scripts/build-tile-host.sh builds it";
  }

  /** The tiles beside the watch face, in the order of `tile list`: all of the app's, its widgets last, but those the user has taken away. */
  static List<ComponentName> carousel(Application app) {
    List<ComponentName> out = new ArrayList<>();
    for (ServiceInfo s : tiles(app)) if (!TAKEN.contains(name(s))) out.add(name(s));
    return out;
  }

  /** The tile is beside the watch face again, if the user had taken it away. */
  static void bringBack(ComponentName tile) {
    TAKEN.remove(tile);
  }

  /** The user takes a tile away, on the screen or not. */
  private static void remove(Application app, ComponentName tile) {
    if (current != null && current.tile.equals(tile)) {
      current.takeAway();
      return;
    }
    Integer id = ADDED.remove(tile);
    ADDING.remove(tile);
    TAKEN.add(tile);
    if (id == null || missing() != null) return;  // the app has not heard of it
    try {
      makeTile(app, tile, id, CONTAINERS.getOrDefault(tile, -1)).remove();
    } catch (VirtualMachineError e) {
      throw e;
    } catch (Throwable e) {
      System.err.println("[apksim] tile " + tile.flattenToShortString() + " was not told that it is removed: " + e);
    }
  }

  /** The app's tiles, then its widgets. A widget's service is often a tile's too, for a watch that knows no widgets. */
  private static List<ServiceInfo> tiles(Application app) {
    List<ServiceInfo> widgets = services(app, WIDGET_ACTION, app.getPackageName()), out = new ArrayList<>();
    for (ServiceInfo s : services(app, ACTION, app.getPackageName())) if (widgets.stream().noneMatch(w -> w.name.equals(s.name))) out.add(s);
    out.addAll(widgets);
    return out;
  }

  private static List<ServiceInfo> services(Context app, String action, String pkg) {
    List<ServiceInfo> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryIntentServices(
        new Intent(action).setPackage(pkg), PackageManager.GET_META_DATA)) {
      out.add(r.serviceInfo);
    }
    return out;
  }

  /** APP may be the context of the watch's own screens, which has another package's name. */
  private static boolean isWidget(Context app, ComponentName service) {
    return services(app, WIDGET_ACTION, service.getPackageName()).stream().anyMatch(s -> name(s).equals(service));
  }

  private static ComponentName name(ServiceInfo s) {
    return new ComponentName(s.packageName, s.name);
  }

  /** COMPONENT as --activity takes one: PKG/.Tile, .Tile, a full class name, or a simple name only one tile has. */
  private static ComponentName find(Application app, String asked) {
    String pkg = app.getPackageName();
    String wanted = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (wanted.startsWith(".")) wanted = pkg + wanted;
    List<ComponentName> simple = new ArrayList<>();
    StringBuilder all = new StringBuilder();
    for (ServiceInfo s : tiles(app)) {
      if (s.name.equals(wanted)) return name(s);
      if (s.name.endsWith("." + wanted)) simple.add(name(s));
      all.append(all.length() == 0 ? "" : ", ").append(name(s).flattenToShortString());
    }
    if (simple.size() == 1) return simple.get(0);
    throw new IllegalArgumentException(simple.size() > 1 ? asked + " could be any of " + simple
        : "no tile " + asked + (all.length() == 0 ? " (the app has none)" : "; the app has " + all));
  }

  static Intent intent(Application app, ComponentName tile, int container) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = TileActivity.class.getName();
    info.theme = android.R.style.Theme_Black_NoTitleBar;
    info.launchMode = ActivityInfo.LAUNCH_SINGLE_TASK;
    // Without it the window is a software one, which does not clip to outlines: every rounded button came out square.
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
    return new Intent().setClassName(info.packageName, info.name).putExtra(TILE, tile).putExtra(CONTAINER, container)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
  }

  /** What an app holds of {@link #widgetUpdates()}, for one that stays connected while another renderer's widget is shown. */
  private static final Binder WIDGET_UPDATES = new Binder() {
    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      IBinder now = widgetUpdates();
      return now != null && now.transact(code, data, reply, flags);
    }
  };

  /** Of the widget shown last; before one, the tile host's own. Null, as nobody answers, when that is not loaded. */
  private static IBinder widgetUpdates() {
    return widgetUpdates != null ? widgetUpdates : hostUpdates();
  }

  /** What is sent holds the widget's document. */
  private static IBinder hostUpdates() {
    try {
      return hostLoader == null ? null
          : (IBinder) hostLoader.loadClass("dev.apksim.tilehost.WidgetView").getMethod("updates").invoke(null);
    } catch (ReflectiveOperationException | LinkageError e) {
      System.err.println("[apksim] the tile host takes no widget updates: " + e);
      return null;
    }
  }

  /**
   * The system UI's side of {@code TileService.getUpdater(context).requestUpdate(...)}: the app binds this service of the
   * watch's system UI and names the tile whose content changed. The one shown is asked for again; for any other there is
   * nothing to do, as showing a tile asks for it. Registered with the first tile shown, so other apps never see it.
   */
  private static void answerUpdateRequests() {
    if (updates != null) return;
    updates = new UpdateRequester();
    // The package the library falls back to where Settings names no other.
    ComponentName service = new ComponentName("com.google.android.wearable.app", "dev.apksim.TileUpdates");
    ExternalBinders.register(service,
        i -> UPDATE_ACTION.equals(i.getAction()) || WIDGET_UPDATE_ACTION.equals(i.getAction()) || service.equals(i.getComponent()),
        i -> !WIDGET_UPDATE_ACTION.equals(i.getAction()) ? updates : widgetUpdates() == null ? null : WIDGET_UPDATES);
    TilesManager.added(() -> {
      List<TileInstance> out = new ArrayList<>();
      ADDED.forEach((tile, id) -> out.add(new TileInstance(id, new TileProvider(tile, CONTAINERS.getOrDefault(tile, 0)))));
      return out;
    });
  }

  /** androidx.wear.tiles.TileUpdateRequesterService, by its wire format: getApiVersion() and requestUpdate(tile, data). */
  private static final class UpdateRequester extends Binder {
    private static final String DESCRIPTOR = "androidx.wear.tiles.TileUpdateRequesterService";

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != 1 && code != 2) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(DESCRIPTOR);
      if (code == 1) {
        reply.writeNoException();
        reply.writeInt(1);
        return true;
      }
      // The data after the tile's name holds the id of one of several of that tile, and only one is shown here.
      ComponentName tile = data.readTypedObject(ComponentName.CREATOR);
      new Handler(Looper.getMainLooper()).post(() -> {
        if (current != null && current.tile.equals(tile)) current.run(Tile::update);
      });
      return true;
    }
  }

  static Path hostApk() {
    String set = System.getProperty(HOST_APK);
    Path apk = set != null ? Storage.absolute(set)
        : Path.of(System.getProperty("apksim.runtime"), "wear-tile-host.apk");
    System.setProperty(HOST_APK, apk.toString());
    return apk;
  }

  /** The host's APK did not work: the next {@link #hostClass} loads the file again. */
  static void forgetHostClasses() {
    faceLoader = null;
  }

  /** A class of the tile host's APK, which has a part for watch faces too ({@link WearWatchFaces}): no resources with it. */
  static Class<?> hostClass(String name) throws ClassNotFoundException {
    if (faceLoader == null) faceLoader = new dalvik.system.PathClassLoader(hostApk().toString(), SystemLoader.get());
    return faceLoader.loadClass(name);
  }

  /** By a plugin's renderer, if there is one that takes it, else by the tile host. */
  private static Tile makeTile(Context activity, ComponentName tile, int id, int container) throws Exception {
    boolean widget = isWidget(activity, tile);
    Tile made = TileRenderers.open(activity, tile, id, widget, container);
    if (made != null) return made;
    if (!Files.isRegularFile(hostApk())) throw new NoHost();
    try {
      return new HostTile(activity, tile, id, widget, container);
    } catch (VirtualMachineError e) {
      throw e;
    } catch (Throwable e) {
      throw new HostBroken(e);
    }
  }

  /** The plugins' renderers left a tile to the tile host, which is not there. */
  private static final class NoHost extends FileNotFoundException {
    NoHost() {
      super(noHost());
    }
  }

  /** The tile host could not be loaded or made no view, as opposed to a plugin's renderer. */
  private static final class HostBroken extends Exception {
    HostBroken(Throwable why) {
      super(why);
    }
  }

  /** A tile drawn by the tile host, whose classes are called by name: they see nothing of the runtime. */
  private static final class HostTile implements Tile {
    private final View view;
    private boolean bound;

    HostTile(Context activity, ComponentName tile, int id, boolean widget, int container) throws Exception {
      if (hostLoader == null) {
        String apk = hostApk().toString();
        hostAssets = new AssetManager.Builder().addApkAssets(ApkAssets.loadFromPath(apk)).build();
        hostLoader = new dalvik.system.PathClassLoader(apk, SystemLoader.get());
      }
      Resources app = activity.getResources();
      Context renderer = new HostContext(activity, new Resources(hostAssets, app.getDisplayMetrics(), app.getConfiguration()));
      Consumer<String> failed = why -> System.err.println("[apksim] tile " + tile.flattenToShortString() + ": " + why);
      Class<?> type = hostLoader.loadClass(widget ? "dev.apksim.tilehost.WidgetView" : "dev.apksim.tilehost.TileView");
      try {
        view = (View) (widget
            ? type.getConstructor(Context.class, Context.class, ComponentName.class, int.class, Consumer.class, int.class)
                .newInstance(activity, renderer, tile, id, failed, container)
            : type.getConstructor(Context.class, Context.class, ComponentName.class, int.class, Consumer.class)
                .newInstance(activity, renderer, tile, id, failed));
      } catch (InvocationTargetException e) {
        throw cause(e);
      }
    }

    private Object call(String method) throws Exception {
      return call(method, new Class<?>[0]);
    }

    private Object call(String method, Class<?>[] types, Object... args) throws Exception {
      try {
        return view.getClass().getMethod(method, types).invoke(view, args);
      } catch (InvocationTargetException e) {
        throw cause(e);
      }
    }

    private static Exception cause(InvocationTargetException e) {
      if (e.getCause() instanceof Error error) throw error;
      return e.getCause() instanceof Exception why ? why : e;
    }

    @Override
    public View view() {
      return view;
    }

    @Override
    public int container() {
      try {
        return (Integer) call("container");
      } catch (Exception e) {
        throw new IllegalStateException(e);
      }
    }

    @Override
    public void bind(BooleanSupplier added) throws Exception {
      bound = true;
      call("add", new Class<?>[] {BooleanSupplier.class}, added);
    }

    @Override
    public void enter() throws Exception {
      call("enter");
    }

    @Override
    public void leave() throws Exception {
      call("leave");
    }

    @Override
    public void refresh() throws Exception {
      call("refresh");
    }

    @Override
    public void update() throws Exception {
      call("update");
    }

    @Override
    public IBinder widgetUpdates() {
      return hostUpdates();
    }

    @Override
    public void remove() throws Exception {
      call(bound ? "remove" : "removeUnseen");  // its service is bound only to hear of it
    }

    @Override
    public void close() throws Exception {
      call("close");
    }

    @Override
    public String status() throws Exception {
      return String.valueOf(call("status"));
    }
  }

  /** The activity's context with the tile host's resources and classes, which protolayout's renderer looks up by id. */
  private static final class HostContext extends ContextWrapper {
    private final Resources resources;
    private final Resources.Theme theme;

    HostContext(Context base, Resources resources) {
      super(base);
      this.resources = resources;
      theme = resources.newTheme();
      theme.applyStyle(android.R.style.Theme_DeviceDefault, true);
    }

    @Override
    public Resources getResources() {
      return resources;
    }

    @Override
    public AssetManager getAssets() {
      return resources.getAssets();
    }

    @Override
    public Resources.Theme getTheme() {
      return theme;
    }

    @Override
    public ClassLoader getClassLoader() {
      return hostLoader;
    }
  }

  /** A tile that was shown, or a widget and its container: a number of {@link #CONTAINER_NAMES}, or -1 for the one it prefers. */
  record Asked(ComponentName tile, int container) {}

  /** TILE's service is there. Whether it is to hear that the user added it: not if another view of it was first. */
  private static boolean added(ComponentName tile) {
    Integer id = ADDING.remove(tile);
    if (id != null) ADDED.put(tile, id);
    return id != null;
  }

  /** One tile on the screen: in an activity of its own ({@link TileActivity}), or on the watch's own screens ({@link WearHome}). */
  static final class Shown {
    final Asked asked;
    private final ComponentName tile;
    private final Context context;
    private final Consumer<View> screen;
    private final Runnable taken;
    private Tile shown;
    /** For a widget: its renderer's side of the updates that the app sends. */
    private IBinder answers;
    /** It was told that it is in front, and not yet that it is not. */
    private boolean entered;
    /** Why the renderer could not be used, or null. What goes wrong with a tile is the renderer's own to say. */
    private String error;

    /** {@code screen} puts a view on it, the tile or why there is none; {@code taken}: the user has taken the tile away. */
    Shown(Context context, ComponentName tile, int container, Consumer<View> screen, Runnable taken) {
      this.context = context;
      this.tile = tile;
      asked = new Asked(tile, container);
      this.screen = screen;
      this.taken = taken;
    }

    void open(boolean inFront) {
      current = this;
      TAKEN.remove(tile);
      answerUpdateRequests();
      if (missing() != null) {  // a swipe asks nobody first
        failed(missing());
        return;
      }
      Integer id = ADDED.get(tile);
      if (id == null) id = ADDING.computeIfAbsent(tile, t -> nextId++);
      try {
        shown = makeTile(context, tile, id, asked.container);  // from here on, what throws has it closed
        if (WearTiles.isWidget(context, tile)) CONTAINERS.put(tile, shown.container());
        screen.accept(shown.view());
      } catch (NoHost e) {
        failed(e.getMessage());
        return;
      } catch (VirtualMachineError e) {
        throw e;
      } catch (Throwable e) {
        broken(e);
        return;
      }
      if (WearTiles.isWidget(context, tile) && call(Tile::widgetUpdates) instanceof IBinder b) widgetUpdates = answers = b;
      run(t -> t.bind(() -> added(tile)));
      if (shown == null) return;
      if (inFront) enter();
    }

    void enter() {
      current = this;  // also when its activity comes back after a tile was shown elsewhere
      entered = shown != null;
      // Another widget, or this one in another size, may have been shown since, when the user comes back to this one.
      if (answers != null) widgetUpdates = answers;
      if (WearTiles.isWidget(context, tile) && call(Tile::container) instanceof Integer c) CONTAINERS.put(tile, c);
      run(Tile::enter);
    }

    void leave() {
      entered = false;
      run(Tile::leave);
    }

    /** It is not on the screen any more, though the user still has it. */
    void close() {
      if (entered) leave();
      end(Tile::close);
      if (current == this) current = null;
    }

    /** The last call to what draws, which is let go of whatever comes of it: what it throws is only reported. */
    private void end(Tell last) {
      Tile old = shown;
      shown = null;
      if (old == null) return;
      try {
        last.to(old);
      } catch (VirtualMachineError e) {
        throw e;
      } catch (Throwable e) {
        if (old instanceof HostTile) forgetHost();
        System.err.println("[apksim] tile " + tile.flattenToShortString() + ": its renderer failed at the end: " + e);
        e.printStackTrace();
      }
    }

    /** The next tile loads the tile host again. */
    private static void forgetHost() {
      hostLoader = null;
      hostAssets = null;
    }

    /**
     * What draws does not work: a plugin's renderer that throws, or a tile host cut short or built for another version of apksim.
     * The app has no part in it, so its run goes on and the reason is on the screen. The next `tile show` loads the tile host again.
     */
    private void broken(Throwable why) {
      Tile old = shown;
      shown = null;
      boolean host = why instanceof HostBroken || old instanceof HostTile;
      if (why instanceof HostBroken) why = why.getCause();
      if (host) forgetHost();
      failed(((host ? "the tile host does not work, build it again with scripts/build-tile-host.sh: " : "its renderer failed: ") + why)
          .replaceAll("\\R", " "));
      why.printStackTrace();
      if (old == null) return;
      boolean left = !entered;
      entered = false;
      for (Tell last : left ? List.<Tell>of(Tile::close) : List.<Tell>of(Tile::leave, Tile::close)) {  // unbinds the service, if it can
        try {
          last.to(old);
        } catch (VirtualMachineError e) {
          throw e;
        } catch (Throwable e) {
          // It is the one that does not work.
        }
      }
    }

    /** Puts the reason on the screen in the tile's place. */
    private void failed(String what) {
      error = what;
      System.err.println("[apksim] tile " + tile.flattenToShortString() + ": " + error);
      TextView message = new TextView(context);
      message.setText("Tile error: " + error);
      message.setTextColor(Color.WHITE);
      message.setTextSize(10);
      message.setGravity(Gravity.CENTER);
      int inset = context.getResources().getDisplayMetrics().widthPixels / 7;
      message.setPadding(inset, inset, inset, inset);
      screen.accept(message);
    }

    private String status() {
      Object status = error == null ? call(Tile::status) : null;
      return error != null ? "error: " + error : String.valueOf(status);
    }

    /** What the user does to a tile they no longer want: the app hears of it, and a later `tile show` adds a new one. */
    private void takeAway() {
      if (entered) leave();
      end(Tile::remove);
      ADDED.remove(tile);
      ADDING.remove(tile);
      TAKEN.add(tile);
      current = null;
      taken.run();
    }

    /** Asks what draws it, if there is one: null after that failed. */
    private Object call(Ask ask) {
      if (shown == null) return null;
      try {
        return ask.of(shown);
      } catch (VirtualMachineError e) {
        throw e;
      } catch (Throwable e) {
        broken(e);
        return null;
      }
    }

    private void run(Tell tell) {
      call(t -> {
        tell.to(t);
        return null;
      });
    }
  }

  private interface Ask {
    Object of(Tile tile) throws Exception;
  }

  private interface Tell {
    void to(Tile tile) throws Exception;
  }

  /** The screen a tile is on. Made by Host's stack from {@link #intent}. */
  public static final class TileActivity extends Activity {
    private Shown shown;
    private boolean resumed;

    @Override
    protected void onCreate(Bundle state) {
      super.onCreate(state);
      open();
    }

    @Override
    protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      setIntent(intent);
      shown.close();
      open();
    }

    private void open() {
      shown = new Shown(this, getIntent().getParcelableExtra(TILE, ComponentName.class), getIntent().getIntExtra(CONTAINER, -1),
          this::setContentView, this::finish);
      shown.open(resumed);
    }

    @Override
    protected void onResume() {
      super.onResume();
      resumed = true;
      shown.enter();
    }

    @Override
    protected void onPause() {
      resumed = false;
      shown.leave();
      super.onPause();
    }

    @Override
    protected void onDestroy() {
      shown.close();
      super.onDestroy();
    }
  }
}
