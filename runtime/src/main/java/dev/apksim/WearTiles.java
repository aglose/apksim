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
import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import java.util.function.Supplier;
import java.util.zip.ZipFile;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowLog;

/**
 * Wear OS tiles: the `tile` control command. On a watch the system UI, another app, binds an app's {@code TileService},
 * asks it for a layout and draws that; the app has no renderer. Here that part is the tile host (wear-tile-host/), an APK
 * of ours in a class loader that sees nothing of the app, so the two exchange parcels as two processes do and an app
 * shrunk by R8, or built with another version of the tiles library, works like any other.
 *
 * <p>A Wear widget (Glance Wear) is shown the same way: its service answers with a Remote Compose document, which the host
 * plays in a container of the watch's.
 *
 * <p>The tile is shown in an activity of this class, on the app's stack: input, screenshots, `nodes` and `settle` treat it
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
  /** The APK of a watch's own renderer, which the user brings: it draws in place of the tile host's. Unset: the host's. */
  private static final String RENDERER_APK = "apksim.tileRenderer";
  /** Where the watch's renderer says what went wrong with a tile. */
  private static final List<String> RENDERER_TAGS =
      List.of("ProtoTilesTileRendererImpl", "ProtoTilesPlTileViewInstance", "ProtoTilesPlConnection");

  private static ClassLoader hostLoader;
  private static AssetManager hostAssets;
  private static AssetManager rendererAssets;
  /** Kept after a failure: its native library can be loaded once in a process. */
  private static ClassLoader rendererLoader;
  /** The ids of the tiles the user "has": the first `tile show` of one adds it, `tile remove` takes it away. */
  private static final Map<ComponentName, Integer> ADDED = new ConcurrentHashMap<>();
  /** The container each widget was last shown in. */
  private static final Map<ComponentName, Integer> CONTAINERS = new ConcurrentHashMap<>();
  private static int nextId = 1;
  private static Binder updates;
  /** The tile shown, or null. */
  private static TileActivity current;

  private WearTiles() {}

  static String command(Application app, Consumer<Intent> start, String[] a) {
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
        Path host = hostApk();
        if (!Files.isRegularFile(host)) {
          return Answers.failed("error: no tile host at " + host + ": tiles need a source checkout of apksim, where scripts/build-tile-host.sh builds it");
        }
        Path renderer = rendererApk();
        if (renderer != null && !Files.isRegularFile(renderer)) {
          return Answers.failed("error: no tile renderer at " + renderer + ", or it may not be read there (" + RENDERER_APK + ")");
        }
        if (container >= 0 && !isWidget(app, tile)) return Answers.failed("error: " + a[2] + " is a tile, which has no container");
        answerUpdateRequests();
        start.accept(intent(app, tile).putExtra(CONTAINER, container));
        return "ok " + tile.flattenToShortString();
      }
      case "refresh" -> {
        if (current == null) return Answers.failed("error: no tile is shown (tile show COMPONENT)");
        if (current.error != null) return Answers.failed("error: " + current.error);
        current.host("refresh");
        return "ok";
      }
      case "remove" -> {
        if (current == null) return Answers.failed("error: no tile is shown (tile show COMPONENT)");
        current.takeAway();
        return "ok";
      }
      case "status" -> {
        return current == null ? "no tile" : current.tile.flattenToShortString() + " " + current.status();
      }
      default -> {
        return Answers.failed("usage: tile [status | list | show COMPONENT [large | small | tile] | refresh | remove]");
      }
    }
  }

  /** The app's tiles, then its widgets. A widget's service is often a tile's too, for a watch that knows no widgets. */
  private static List<ServiceInfo> tiles(Application app) {
    List<ServiceInfo> widgets = services(app, WIDGET_ACTION), out = new ArrayList<>();
    for (ServiceInfo s : services(app, ACTION)) if (widgets.stream().noneMatch(w -> w.name.equals(s.name))) out.add(s);
    out.addAll(widgets);
    return out;
  }

  private static List<ServiceInfo> services(Context app, String action) {
    List<ServiceInfo> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryIntentServices(
        new Intent(action).setPackage(app.getPackageName()), PackageManager.GET_META_DATA)) {
      out.add(r.serviceInfo);
    }
    return out;
  }

  private static boolean isWidget(Context app, ComponentName service) {
    return services(app, WIDGET_ACTION).stream().anyMatch(s -> name(s).equals(service));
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

  private static Intent intent(Application app, ComponentName tile) {
    ActivityInfo info = new ActivityInfo();
    info.applicationInfo = app.getApplicationInfo();
    info.packageName = app.getPackageName();
    info.name = TileActivity.class.getName();
    info.theme = android.R.style.Theme_Black_NoTitleBar;
    info.launchMode = ActivityInfo.LAUNCH_SINGLE_TASK;
    // Without it the window is a software one, which does not clip to outlines: every rounded button came out square.
    info.flags = ActivityInfo.FLAG_HARDWARE_ACCELERATED;
    Shadows.shadowOf(app.getPackageManager()).addOrUpdateActivity(info);
    return new Intent().setClassName(info.packageName, info.name).putExtra(TILE, tile).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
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
        i -> WIDGET_UPDATE_ACTION.equals(i.getAction()) ? widgetUpdates(i) : updates);
    TilesManager.added(() -> {
      List<TileInstance> out = new ArrayList<>();
      ADDED.forEach((tile, id) -> out.add(new TileInstance(id, new TileProvider(tile, CONTAINERS.getOrDefault(tile, 0)))));
      return out;
    });
  }

  /** The tile host's own: what is sent holds the widget's document. Null, as nobody answers, before the host is loaded. */
  private static IBinder widgetUpdates(Intent intent) {
    try {
      if (hostLoader != null && rendererApk() != null) {
        return (IBinder) hostLoader.loadClass("dev.apksim.tilehost.WatchView").getMethod("updates", Intent.class).invoke(null, intent);
      }
      return hostLoader == null ? null
          : (IBinder) hostLoader.loadClass("dev.apksim.tilehost.WidgetView").getMethod("updates").invoke(null);
    } catch (ReflectiveOperationException | LinkageError e) {
      System.err.println("[apksim] the tile host takes no widget updates: " + e);
      return null;
    }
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
        if (current != null && current.tile.equals(tile)) current.host("update");
      });
      return true;
    }
  }

  private static Path hostApk() {
    String set = System.getProperty(HOST_APK);
    Path apk = set != null ? Storage.absolute(set)
        : Path.of(System.getProperty("apksim.runtime"), "wear-tile-host.apk");
    System.setProperty(HOST_APK, apk.toString());
    return apk;
  }

  private static Path rendererApk() {
    String set = System.getProperty(RENDERER_APK);
    if (set == null || set.isEmpty()) return null;
    Path apk = Storage.absolute(set);
    System.setProperty(RENDERER_APK, apk.toString());
    return apk;
  }

  /**
   * What the watch's renderer has logged about TILE since the last call, or null. The log is the only place it says so; a
   * line without an exception is no failure.
   */
  private static Supplier<String> problems(ComponentName tile) {
    Map<String, ShadowLog.LogItem> seen = new HashMap<>();
    Supplier<String> problems = () -> {
      String problem = null;
      for (String tag : RENDERER_TAGS) {
        List<ShadowLog.LogItem> items = ShadowLog.getLogsForTag(tag);
        ShadowLog.LogItem last = seen.get(tag);
        for (int i = items.size() - 1; i >= 0 && items.get(i) != last; i--) {
          ShadowLog.LogItem item = items.get(i);
          if (problem != null || item.throwable == null || !item.msg.contains(tile.flattenToShortString())) continue;
          Throwable why = item.throwable;
          while (why.getCause() != null) why = why.getCause();
          problem = item.msg.replace(tile.flattenToShortString(), "").strip() + ": " + why;
        }
        if (!items.isEmpty()) seen.put(tag, items.get(items.size() - 1));
      }
      return problem;
    };
    problems.get();  // what is there already is about a time before
    return problems;
  }

  private static View makeTile(Activity activity, ComponentName tile, int id, int container) throws ReflectiveOperationException, IOException {
    String apk = hostApk().toString();
    if (hostLoader == null) {
      hostAssets = new AssetManager.Builder().addApkAssets(ApkAssets.loadFromPath(apk)).build();
      hostLoader = new dalvik.system.PathClassLoader(apk, SystemLoader.get());
    }
    Resources app = activity.getResources();
    Context renderer = new HostContext(activity, new Resources(hostAssets, app.getDisplayMetrics(), app.getConfiguration()));
    Consumer<String> failed = why -> System.err.println("[apksim] tile " + tile.flattenToShortString() + ": " + why);
    Path watch = rendererApk();
    if (watch != null) {
      String libraries = "lib/" + HostOs.apkAbi();
      try (ZipFile zip = new ZipFile(watch.toFile())) {
        if (zip.stream().noneMatch(e -> e.getName().startsWith(libraries + "/"))) {
          throw new IOException("the renderer has no " + libraries + ": take the one of an emulator image for this computer's CPU");
        }
      }
      if (rendererAssets == null) {
        rendererAssets = new AssetManager.Builder().addApkAssets(ApkAssets.loadFromPath(watch.toString())).build();
      }
      // As the system UI loads it: seeing nothing of the app, nor of the tile host.
      if (rendererLoader == null) {
        rendererLoader = new dalvik.system.PathClassLoader(watch.toString(), watch + "!/" + libraries, SystemLoader.get());
      }
      Class<?> type = hostLoader.loadClass("dev.apksim.tilehost.WatchView");
      boolean widget = isWidget(activity, tile);
      Object view = type.getConstructor(Context.class, Resources.class, ComponentName.class, int.class, Consumer.class,
              boolean.class, int.class, ClassLoader.class, Supplier.class)
          .newInstance(activity, new Resources(rendererAssets, app.getDisplayMetrics(), app.getConfiguration()), tile, id, failed,
              widget, container, rendererLoader, problems(tile));
      if (widget) CONTAINERS.put(tile, (Integer) type.getMethod("container").invoke(view));
      return (View) view;
    }
    if (isWidget(activity, tile)) {
      Class<?> type = hostLoader.loadClass("dev.apksim.tilehost.WidgetView");
      Object widget = type.getConstructor(Context.class, Context.class, ComponentName.class, int.class, Consumer.class, int.class)
          .newInstance(activity, renderer, tile, id, failed, container);
      CONTAINERS.put(tile, (Integer) type.getMethod("container").invoke(widget));
      return (View) widget;
    }
    return (View) hostLoader.loadClass("dev.apksim.tilehost.TileView")
        .getConstructor(Context.class, Context.class, ComponentName.class, int.class, Consumer.class)
        .newInstance(activity, renderer, tile, id, failed);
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

  /** The screen a tile is on. Made by Host's stack from {@link #intent}. */
  public static final class TileActivity extends Activity {
    private ComponentName tile;
    private View view;
    private boolean resumed;
    /** Why the tile host could not be used, or null. What goes wrong with a tile is the tile host's own to say. */
    private String error;

    @Override
    protected void onCreate(Bundle state) {
      super.onCreate(state);
      show();
    }

    @Override
    protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      setIntent(intent);
      close();
      show();
    }

    @Override
    protected void onResume() {
      super.onResume();
      resumed = true;
      host("enter");
    }

    @Override
    protected void onPause() {
      resumed = false;
      host("leave");
      super.onPause();
    }

    @Override
    protected void onDestroy() {
      close();
      if (current == this) current = null;
      super.onDestroy();
    }

    private void show() {
      current = this;
      error = null;
      tile = getIntent().getParcelableExtra(TILE, ComponentName.class);
      boolean first = !ADDED.containsKey(tile);
      try {
        view = makeTile(this, tile, first ? nextId : ADDED.get(tile), getIntent().getIntExtra(CONTAINER, -1));
      } catch (ReflectiveOperationException | IOException | RuntimeException | LinkageError e) {
        broken(e instanceof InvocationTargetException && e.getCause() != null ? e.getCause() : e);
        return;
      }
      setContentView(view);
      host(first ? "add" : "bind");
      if (view == null) return;
      if (first) ADDED.put(tile, nextId++);
      if (resumed) host("enter");
    }

    /**
     * The tile host does not work: a file cut short, or one built for another version of apksim. The app has no part in it,
     * so its run goes on and the reason is on the screen. The next `tile show` loads the file again.
     */
    private void broken(Throwable why) {
      Path renderer = rendererApk();
      error = ("the tile host does not work" + (renderer == null ? "" : " with the renderer " + renderer)
          + ", build it again with scripts/build-tile-host.sh: " + why).replaceAll("\\R", " ");
      System.err.println("[apksim] tile " + tile.flattenToShortString() + ": " + error);
      why.printStackTrace();
      View old = view;
      view = null;
      hostLoader = null;
      hostAssets = null;
      rendererAssets = null;
      TextView message = new TextView(this);
      message.setText("Tile error: " + error);
      message.setTextColor(Color.WHITE);
      message.setTextSize(10);
      message.setGravity(Gravity.CENTER);
      int inset = getResources().getDisplayMetrics().widthPixels / 7;
      message.setPadding(inset, inset, inset, inset);
      setContentView(message);
      if (old == null) return;
      try {
        old.getClass().getMethod("close").invoke(old);  // unbinds the service, if it can
      } catch (ReflectiveOperationException | RuntimeException | LinkageError e) {
        // It is the one that does not work.
      }
    }

    private String status() {
      Object status = error == null ? host("status") : null;
      return error != null ? "error: " + error : String.valueOf(status);
    }

    private void close() {
      host("close");
      view = null;
    }

    /** What the user does to a tile they no longer want: the app hears of it, and a later `tile show` adds a new one. */
    private void takeAway() {
      host("remove");
      view = null;
      ADDED.remove(tile);
      current = null;
      finish();
    }

    /** Calls a method of the tile host's view, if there is one: null after it failed. */
    private Object host(String method) {
      if (view == null) return null;
      try {
        return view.getClass().getMethod(method).invoke(view);
      } catch (InvocationTargetException e) {
        broken(e.getCause());
      } catch (ReflectiveOperationException | LinkageError e) {
        broken(e);
      }
      return null;
    }
  }
}
