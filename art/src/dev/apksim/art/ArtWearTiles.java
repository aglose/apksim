package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.awt.Color;
import java.awt.Font;
import java.awt.FontMetrics;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Wear OS tiles and widgets in ART:
 * <ol>
 *   <li>Delegates first to {@link ServicePlugins} renderer hooks ({@code showTile}/{@code renderWear}/{@code wearAction})
 *       when a plugin claims the tile or widget.</li>
 *   <li>Otherwise binds the app's guest {@code TileService} via {@link Services#bindLocal} and speaks the real
 *       {@code androidx.wear.tiles.TileProvider} / {@code TileCallback} / {@code ResourcesCallback} /
 *       {@code TileUpdateRequesterService} AIDL parcel + protobuf protocol, decoding and rendering the returned
 *       ProtoLayout tree with clickable {@code LoadAction}, {@code LaunchAction}, and {@code PendingIntent} actions.</li>
 *   <li>Validates the tile host APK ({@code -Dapksim.tileHost} or {@code work/runtime/wear-tile-host.apk}) when configured.</li>
 * </ol>
 */
final class ArtWearTiles {
  static final String ACTION_TILE = "androidx.wear.tiles.action.BIND_TILE_PROVIDER";
  static final String ACTION_WIDGET = "androidx.glance.wear.action.BIND_WIDGET_PROVIDER";
  static final String ACTION_UPDATE_REQUESTER = "androidx.wear.tiles.action.BIND_UPDATE_REQUESTER";
  private static final String DESC_PROVIDER = "androidx.wear.tiles.TileProvider";
  private static final String DESC_TILE_CB = "androidx.wear.tiles.TileCallback";
  private static final String DESC_RES_CB = "androidx.wear.tiles.ResourcesCallback";
  private static final String DESC_UPDATER = "androidx.wear.tiles.TileUpdateRequesterService";

  private static final int TX_TILE_REQUEST = 2;
  private static final int TX_RESOURCES_REQUEST = 3;
  private static final int TX_TILE_ADD = 6;
  private static final int TX_TILE_REMOVE = 7;
  private static final int TX_TILE_ENTER = 8;
  private static final int TX_TILE_LEAVE = 9;
  private static final int TX_UPDATE_TILE_DATA = 1;
  private static final int TX_UPDATE_RESOURCES = 1;
  private static final int TX_UPDATER_API_VERSION = 1;
  private static final int TX_UPDATER_REQUEST_UPDATE = 2;

  private static final List<String> CONTAINERS = List.of("tile", "large", "small");
  private static final long ANSWER_TIMEOUT_MS = 10_000;

  private final Framework fw;
  private final Vm vm;
  private int nextId = 1;
  private final Map<String, Integer> tileIds = new HashMap<>();
  private final Map<String, Integer> activeContainers = new HashMap<>();
  private final Set<String> addedSent = new HashSet<>();
  private final Set<String> removed = new HashSet<>();
  private Active current;
  private String lastTile;
  private int lastContainer = -1;
  String startedFrom;
  private Obj updaterBinder;

  ArtWearTiles(Framework fw) {
    this.fw = fw;
    this.vm = fw.vm;
  }

  static ArtWearTiles of(Vm vm) {
    return vm.state(ArtWearTiles.class, v -> new ArtWearTiles(v.framework));
  }

  /** Intercepts {@code TileService.getUpdater(context).requestUpdate(...)} and Glance Wear widget update binds. */
  static Obj systemBinder(Vm vm, Obj intent) {
    String action = Intents.of(intent).action;
    if (ACTION_UPDATE_REQUESTER.equals(action)) return of(vm).updaterBinder();
    if (ArtWearWidgets.ACTION_WIDGET_UPDATER.equals(action)) return ArtWearWidgets.of(vm).updaterBinder();
    return null;
  }

  static boolean isSystemUpdaterIntent(Obj intent) {
    if (intent == null) return false;
    String action = Intents.of(intent).action;
    return ACTION_UPDATE_REQUESTER.equals(action) || ArtWearWidgets.ACTION_WIDGET_UPDATER.equals(action);
  }

  private void syncTilesManager() {
    Map<String, Integer> activeIds = new HashMap<>();
    for (String svc : addedSent) {
      Integer id = tileIds.get(svc);
      if (id != null) activeIds.put(svc, id);
    }
    ArtWearWidgets.of(vm).syncTilesManager(activeIds, activeContainers);
  }

  private Obj updaterBinder() {
    if (updaterBinder != null) return updaterBinder;
    updaterBinder = Binders.host(vm, DESC_UPDATER, (code, data, reply, flags) -> {
      if (code == TX_UPDATER_API_VERSION) {
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_UPDATER);
        if (reply != null) {
          vm.call(reply, "writeNoException", "()V");
          vm.call(reply, "writeInt", "(I)V", 1);
        }
        return true;
      }
      if (code == TX_UPDATER_REQUEST_UPDATE) {
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_UPDATER);
        Object comp = vm.call(data, "readInt", "()I");
        String target = null;
        if (comp instanceof Integer n && n != 0) {
          Object pkgObj = vm.call(data, "readString", "()Ljava/lang/String;");
          Object clsObj = vm.call(data, "readString", "()Ljava/lang/String;");
          if (clsObj != null) {
            target = String.valueOf(Vm.ref(clsObj));
          } else if (pkgObj != null) {
            target = String.valueOf(Vm.ref(pkgObj));
          }
        }
        if (reply != null) vm.call(reply, "writeNoException", "()V");
        String finalTarget = target;
        fw.loopers.postMain(() -> {
          if (current != null && !current.closed && (finalTarget == null || current.serviceName.equals(finalTarget))) {
            current.refresh();
          }
        }, 1000);
        return true;
      }
      return false;
    });
    return updaterBinder;
  }

  /** Returns the configured tile host APK path, or null if not explicitly missing. */
  static String missingHostError() {
    String prop = System.getProperty("apksim.tileHost");
    if (prop != null && !prop.isEmpty()) {
      Path p = Path.of(prop);
      if (!Files.isRegularFile(p)) {
        return "no tile host at " + prop + ": tiles need a source checkout of apksim, where scripts/build-tile-host.sh builds it";
      }
    }
    return null;
  }

  List<Info> declaredServices() {
    List<Info> widgets = new ArrayList<>();
    List<Info> tiles = new ArrayList<>();
    if (fw.manifest == null) return tiles;
    for (Info info : fw.manifest.components(Kind.SERVICE)) {
      if (!info.enabled()) continue;
      boolean isW = false, isT = false;
      for (ArtFilter f : info.filters()) {
        if (f.actions.contains(ACTION_WIDGET)) isW = true;
        if (f.actions.contains(ACTION_TILE)) isT = true;
      }
      if (isW) widgets.add(info);
      else if (isT) tiles.add(info);
    }
    tiles.addAll(widgets);
    return tiles;
  }

  boolean isWidget(String serviceName) {
    if (fw.manifest == null) return false;
    Info info = fw.manifest.component(Kind.SERVICE, serviceName);
    if (info == null) return false;
    for (ArtFilter f : info.filters()) if (f.actions.contains(ACTION_WIDGET)) return true;
    return false;
  }

  List<String> carousel() {
    List<String> out = new ArrayList<>();
    for (Info info : declaredServices()) {
      if (!removed.contains(info.name())) out.add(info.name());
    }
    return out;
  }

  String currentName() { return current == null ? null : current.serviceName; }

  boolean hasPluginActive() { return current != null && current.pluginHandled; }

  /** Handles {@code tile [status | list | show COMPONENT [large|small|tile] | refresh | remove]}. */
  String command(String arg) {
    String trimmed = arg.trim();
    String[] parts = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+");
    String sub = parts.length > 0 ? parts[0] : "status";
    switch (sub) {
      case "list" -> {
        List<Info> all = declaredServices();
        if (all.isEmpty()) return "tiles: none (no service with an intent filter for " + ACTION_TILE + " or " + ACTION_WIDGET + ")";
        StringBuilder sb = new StringBuilder("tiles:");
        for (Info s : all) {
          sb.append(sb.length() == 6 ? " " : "; ")
              .append(shortComponent(s.name())).append(" \"").append(labelOf(s)).append('"');
          if (isWidget(s.name())) sb.append(" widget");
        }
        return sb.toString();
      }
      case "show" -> {
        if (parts.length < 2 || parts.length > 3) return "error: usage: tile show COMPONENT [large | small | tile]";
        int container = parts.length == 3 ? CONTAINERS.indexOf(parts[2]) : -1;
        if (parts.length == 3 && container < 0) return "error: usage: tile show COMPONENT [large | small | tile]";
        String resolved = resolve(parts[1]);
        if (resolved == null) return "error: no tile " + parts[1];
        String hostErr = missingHostError();
        if (hostErr != null && !PluginWearBridge.hasPlugins(fw)) return "error: " + hostErr;
        if (container >= 0 && !isWidget(resolved)) return "error: " + parts[1] + " is a tile, which has no container";
        removed.remove(resolved);
        lastTile = resolved;
        lastContainer = container;
        if (fw.launcher.enabled() && fw.launcher.watch() && !fw.behind.locked) {
          if (!fw.behind.away) fw.behind.leave(true);
          // A second show while already on the carousel must replace its active service.
          closeActive();
          fw.launcher.show(ArtLauncher.TILES);
        } else {
          open(resolved, container);
        }
        return "ok " + shortComponent(resolved);
      }
      case "refresh" -> {
        if (current == null) return "error: no tile is shown (tile show COMPONENT)";
        current.refresh();
        return "ok";
      }
      case "remove" -> {
        if (current == null) return "error: no tile is shown (tile show COMPONENT)";
        String name = current.serviceName;
        removed.add(name);
        addedSent.remove(name);
        activeContainers.remove(name);
        syncTilesManager();
        current.remove();
        current = null;
        if (name.equals(lastTile)) { lastTile = null; lastContainer = -1; }
        if (fw.launcher.isShown() && ArtLauncher.TILES.equals(fw.launcher.screen())) {
          fw.launcher.show(ArtLauncher.FACE);
        }
        return "ok";
      }
      case "status" -> {
        return current == null ? "no tile" : shortComponent(current.serviceName) + " " + current.status();
      }
      default -> { return "error: usage: tile [status | list | show COMPONENT [large | small | tile] | refresh | remove]"; }
    }
  }

  /** Opens a tile for the launcher carousel (or switches to the first available tile). */
  boolean openForLauncher() {
    closeActive();
    List<String> list = carousel();
    if (lastTile == null || !list.contains(lastTile)) {
      lastTile = list.isEmpty() ? null : list.get(0);
      lastContainer = -1;
    }
    if (lastTile == null) return false;
    open(lastTile, lastContainer);
    return true;
  }

  /** Swipes to the next (+1) or previous (-1) tile in the carousel. Returns false if swiped back to face. */
  boolean swipe(int delta) {
    List<String> list = carousel();
    int idx = current == null ? -1 : list.indexOf(current.serviceName);
    int next = idx + delta;
    if (next < 0) {
      closeActive();
      return false;
    }
    if (next < list.size()) {
      lastTile = list.get(next);
      lastContainer = -1;
      open(lastTile, -1);
    }
    return true;
  }

  void open(String serviceName, int container) {
    closeActive();
    int id = tileIds.computeIfAbsent(serviceName, k -> nextId++);
    boolean widget = isWidget(serviceName);
    current = new Active(serviceName, id, widget, container);
    current.start();
    fw.dirty = true;
  }

  void closeActive() {
    if (current != null) {
      current.close();
      current = null;
    }
  }

  /** Renders the active tile or native Glance Wear widget onto a {@link BufferedImage}, or null for default launcher list. */
  BufferedImage renderPlugin(int width, int height) {
    if (current != null && current.pluginHandled) {
      return PluginWearBridge.renderWear(fw, width, height);
    }
    if (current != null && current.nativeWidget != null) {
      return current.nativeWidget.renderWidget(width, height);
    }
    return null;
  }

  /** Populates launcher layout items from the active tile's decoded ProtoLayout tree or native widget. */
  void layoutInto(List<ArtLauncher.Item> items, int w, int h, int dpPad) {
    if (current == null) {
      items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(16), w - dpPad, h / 2 + dp(16),
          "No tiles", "Tiles", false, false, false, false, null, null));
      return;
    }
    if (current.nativeWidget != null) {
      current.nativeWidget.layoutInto(items, w, h, dpPad);
      return;
    }
    String hostErr = missingHostError();
    if (hostErr != null && !current.pluginHandled) {
      items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(24), w - dpPad, h / 2 + dp(24),
          "Tile error: " + hostErr, "Tile error", false, false, false, false, null, null));
      return;
    }
    if (current.error != null) {
      items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(24), w - dpPad, h / 2 + dp(24),
          "Tile error: " + current.error, "Tile error", false, false, false, false, null, null));
      return;
    }
    if (current.pluginHandled) {
      String text = PluginWearBridge.wearAction(fw, "text", "");
      items.add(new ArtLauncher.Item(0, 0, w, h, text == null ? "" : text,
          shortComponent(current.serviceName), true, false, false, false, () -> tapPlugin(w / 2, h / 2), null));
      return;
    }
    if (current.elements.isEmpty()) {
      String label = current.waiting ? "Loading " + labelOf(current.serviceName) + "..." : labelOf(current.serviceName);
      items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(20), w - dpPad, h / 2 + dp(20),
          label, shortComponent(current.serviceName), false, false, false, false, null, null));
      return;
    }
    int totalH = current.elements.size() * dp(44);
    int y = Math.max(dp(44), (h - totalH) / 2);
    for (TileNode node : current.elements) {
      int itemH = node.clickableId != null || node.loadStateBytes != null || node.launchActivity != null ? dp(40) : dp(28);
      boolean clickable = node.clickableId != null || node.loadStateBytes != null || node.launchActivity != null;
      String text = node.text.isEmpty() ? node.desc : node.text;
      Runnable tap = clickable ? () -> current.onClick(node) : null;
      items.add(new ArtLauncher.Item(dpPad, y, w - dpPad, y + itemH, text, node.desc, clickable, false, false, false, tap, null));
      y += itemH + dp(8);
    }
  }

  void tapPlugin(float x, float y) {
    if (current != null && current.pluginHandled) {
      PluginWearBridge.wearAction(fw, "tap", Math.round(x) + " " + Math.round(y));
      fw.dirty = true;
    }
  }

  private String resolve(String asked) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    String norm = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (norm.startsWith(".") && !pkg.isEmpty()) norm = pkg + norm;
    for (Info s : declaredServices()) {
      if (s.name().equals(norm) || s.name().endsWith("." + norm)) return s.name();
    }
    return null;
  }

  private String shortComponent(String name) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    if (!pkg.isEmpty() && name.startsWith(pkg + ".")) return pkg + "/" + name.substring(pkg.length());
    return pkg.isEmpty() ? name : pkg + "/" + name;
  }

  private String labelOf(String serviceName) {
    if (fw.manifest == null) return serviceName;
    Info info = fw.manifest.component(Kind.SERVICE, serviceName);
    return info == null ? serviceName : labelOf(info);
  }

  private String labelOf(Info s) {
    String lit = s.literal("label");
    if (lit != null && !lit.isEmpty()) return lit;
    int res = s.label();
    if (res != 0) {
      try {
        CharSequence t = vm.resources.text(res);
        if (t != null && t.length() > 0) return t.toString();
      } catch (RuntimeException ignored) {}
    }
    int dot = s.name().lastIndexOf('.');
    return dot >= 0 ? s.name().substring(dot + 1) : s.name();
  }

  private int dp(int n) { return Math.round(n * fw.dpi / 160f); }

  private record TileNode(String text, String desc, String clickableId, byte[] loadStateBytes, String launchPkg, String launchActivity) {}

  /** One live tile bound either to a plugin renderer or directly to the guest {@code TileService}. */
  final class Active {
    final String serviceName;
    final int id;
    final boolean widget;
    final int container;
    boolean pluginHandled;
    ArtWearWidgets.ActiveWidget nativeWidget;
    private Obj provider;
    private boolean bound, entered, closed, waiting;
    private int requests, answers;
    private String resourcesVersion;
    private String lastClickableId;
    private byte[] currentStateBytes;
    private Obj pendingIntentsBundle;
    private String error;
    final List<TileNode> elements = new ArrayList<>();
    private final Services.Listener listener;
    private final Obj tileCallback;
    private final Obj resCallback;

    Active(String serviceName, int id, boolean widget, int container) {
      this.serviceName = serviceName;
      this.id = id;
      this.widget = widget;
      this.container = container;
      this.tileCallback = Binders.host(vm, DESC_TILE_CB, (code, data, reply, flags) -> {
        if (code != TX_UPDATE_TILE_DATA) return false;
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_TILE_CB);
        byte[] proto = null;
        Obj extras = null;
        if ((int) vm.call(data, "readInt", "()I") != 0) {
          int ver = (int) vm.call(data, "readInt", "()I");
          Object bytes = vm.call(data, "createByteArray", "()[B");
          if (bytes instanceof byte[] b) proto = b;
          if (ver >= 2) {
            Object b = vm.call(data, "readBundle", "(Ljava/lang/ClassLoader;)Landroid/os/Bundle;", (Object) null);
            if (b instanceof Obj o) extras = o;
          }
        }
        if (reply != null) vm.call(reply, "writeNoException", "()V");
        byte[] finalProto = proto;
        Obj finalExtras = extras;
        fw.loopers.postMain(() -> onTileData(finalProto, finalExtras));
        return true;
      });
      this.resCallback = Binders.host(vm, DESC_RES_CB, (code, data, reply, flags) -> {
        if (code != TX_UPDATE_RESOURCES) return false;
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_RES_CB);
        if (reply != null) vm.call(reply, "writeNoException", "()V");
        return true;
      });
      this.listener = (what, binder) -> {
        if (closed) return;
        if (what == Services.CONNECTED && binder instanceof Obj b) {
          provider = b;
          if (addedSent.add(serviceName)) {
            sendEvent(TX_TILE_ADD);
          }
          if (!entered) {
            entered = true;
            sendEvent(TX_TILE_ENTER);
          }
          requestTile();
        } else if (what == Services.NULL) {
          fail("its onBind returned null");
        } else {
          provider = null;
        }
      };
    }

    void start() {
      // 1. Plugin renderer takes priority when installed and claiming the tile.
      if (PluginWearBridge.showTile(fw, serviceName, id, widget, container)) {
        pluginHandled = true;
        // The adapter enters the tile once when it binds.
        fw.dirty = true;
        return;
      }
      // 2. Check explicit missing host error (e.g. -Dapksim.tileHost=/no-tile-host.apk).
      String hostErr = missingHostError();
      if (hostErr != null) {
        fail(hostErr);
        return;
      }
      // 3. Native Glance Wear widget playback without an external plugin.
      if (widget) {
        boolean newlyAdded = addedSent.add(serviceName);
        nativeWidget = ArtWearWidgets.of(vm).open(serviceName, id, container, newlyAdded);
        activeContainers.put(serviceName, nativeWidget.resolvedContainer());
        syncTilesManager();
        return;
      }
      // 4. Direct AIDL binding to the guest TileService.
      waiting = true;
      error = null;
      Obj intent = vm.allocate(Intents.TYPE);
      vm.call(intent, "<init>", "(Ljava/lang/String;)V", widget ? ACTION_WIDGET : ACTION_TILE);
      Intents.of(intent).component = new Component(fw.manifest.packageName(), serviceName);
      bound = Services.of(vm).bindLocal(intent, listener, 1, null);
      if (!bound) fail("it could not be bound");
      else scheduleTimeout();
    }

    private void scheduleTimeout() {
      int req = requests;
      fw.loopers.postMain(() -> {
        if (!closed && waiting && requests == req) {
          fail("no answer to the tile request in " + (ANSWER_TIMEOUT_MS / 1000) + " s");
        }
      }, ANSWER_TIMEOUT_MS);
    }

    void refresh() {
      if (closed) return;
      if (pluginHandled) {
        PluginWearBridge.wearAction(fw, "refresh", "");
        fw.dirty = true;
        return;
      }
      if (nativeWidget != null) {
        nativeWidget.refresh();
        return;
      }
      if (provider != null) requestTile();
    }

    void remove() {
      if (closed) return;
      closed = true;
      if (pluginHandled) {
        PluginWearBridge.wearAction(fw, "remove", "");
        return;
      }
      if (nativeWidget != null) {
        nativeWidget.remove();
        return;
      }
      if (provider != null) {
        if (entered) { entered = false; sendEvent(TX_TILE_LEAVE); }
        sendEvent(TX_TILE_REMOVE);
      }
      unbind();
    }

    void close() {
      if (closed) return;
      closed = true;
      if (pluginHandled) {
        PluginWearBridge.wearAction(fw, "leave", "");
        PluginWearBridge.wearAction(fw, "close", "");
        return;
      }
      if (nativeWidget != null) {
        nativeWidget.close();
        return;
      }
      if (provider != null && entered) {
        entered = false;
        sendEvent(TX_TILE_LEAVE);
      }
      unbind();
    }

    private void unbind() {
      provider = null;
      if (bound) Services.of(vm).unbind(listener);
      bound = false;
    }

    private void sendEvent(int txCode) {
      if (provider == null) return;
      byte[] eventProto = encodeTileIdProto(id);
      Obj data = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      Obj reply = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      try {
        vm.call(data, "writeInterfaceToken", "(Ljava/lang/String;)V", DESC_PROVIDER);
        vm.call(data, "writeInt", "(I)V", 1);
        vm.call(data, "writeInt", "(I)V", 1); // ProtoParcelable version 1
        vm.call(data, "writeByteArray", "([B)V", eventProto);
        vm.call(provider, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", txCode, data, reply, 0);
        vm.call(reply, "readException", "()V");
      } catch (RuntimeException ignored) {
      } finally {
        vm.call(reply, "recycle", "()V");
        vm.call(data, "recycle", "()V");
      }
    }

    private void requestTile() {
      if (provider == null || closed) return;
      waiting = true;
      error = null;
      requests++;
      byte[] reqProto = encodeTileRequestProto(id, fw.profile.widthDp(), fw.profile.heightDp(),
          fw.profile.density(), fw.fontScale, fw.profile.watch(), lastClickableId, currentStateBytes);
      lastClickableId = null; // sent only once per click
      Obj data = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      Obj reply = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      try {
        vm.call(data, "writeInterfaceToken", "(Ljava/lang/String;)V", DESC_PROVIDER);
        vm.call(data, "writeInt", "(I)V", id);
        vm.call(data, "writeInt", "(I)V", 1);
        vm.call(data, "writeInt", "(I)V", 1); // version 1
        vm.call(data, "writeByteArray", "([B)V", reqProto);
        vm.call(data, "writeStrongBinder", "(Landroid/os/IBinder;)V", tileCallback);
        vm.call(provider, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", TX_TILE_REQUEST, data, reply, 0);
        vm.call(reply, "readException", "()V");
        scheduleTimeout();
      } catch (RuntimeException e) {
        fail(e.toString());
      } finally {
        vm.call(reply, "recycle", "()V");
        vm.call(data, "recycle", "()V");
      }
    }

    private void requestResources(String version) {
      if (provider == null || closed) return;
      byte[] reqProto = encodeResourcesRequestProto(id, version, fw.profile.widthDp(), fw.profile.heightDp(),
          fw.profile.density(), fw.fontScale, fw.profile.watch());
      Obj data = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      Obj reply = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
      try {
        vm.call(data, "writeInterfaceToken", "(Ljava/lang/String;)V", DESC_PROVIDER);
        vm.call(data, "writeInt", "(I)V", id);
        vm.call(data, "writeInt", "(I)V", 1);
        vm.call(data, "writeInt", "(I)V", 1);
        vm.call(data, "writeByteArray", "([B)V", reqProto);
        vm.call(data, "writeStrongBinder", "(Landroid/os/IBinder;)V", resCallback);
        vm.call(provider, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", TX_RESOURCES_REQUEST, data, reply, 0);
        vm.call(reply, "readException", "()V");
      } catch (RuntimeException ignored) {
      } finally {
        vm.call(reply, "recycle", "()V");
        vm.call(data, "recycle", "()V");
      }
    }

    private void onTileData(byte[] proto, Obj extras) {
      if (closed) return;
      waiting = false;
      error = null;
      answers++;
      pendingIntentsBundle = extras;
      elements.clear();
      if (proto != null && proto.length > 0) {
        DecodedTile decoded = decodeTileProto(proto, vm.currentTimeMillis());
        elements.addAll(decoded.nodes);
        if (decoded.resourcesVersion != null && !decoded.resourcesVersion.isEmpty()
            && !decoded.resourcesVersion.equals(resourcesVersion)) {
          resourcesVersion = decoded.resourcesVersion;
          requestResources(resourcesVersion);
        }
        if (decoded.freshnessMs > 0) {
          long delay = Math.max(1000L, decoded.freshnessMs);
          fw.loopers.postMain(() -> { if (!closed) requestTile(); }, delay);
        }
      }
      fw.dirty = true;
    }

    void onClick(TileNode node) {
      if (closed) return;
      // Check PendingIntent in TileData extras first (keyed by clickableId)
      if (node.clickableId != null && pendingIntentsBundle != null) {
        Object piObj = vm.call(pendingIntentsBundle, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", node.clickableId);
        if (piObj instanceof Obj pi) {
          startedFrom = serviceName;
          PendingIntents.of(vm).send(pi, 0, null, null, null, false);
          fw.behind.open();
          return;
        }
      }
      // LaunchAction -> start target Activity and remember tileStartedFrom for Back
      if (node.launchActivity != null && !node.launchActivity.isEmpty()) {
        startedFrom = serviceName;
        String pkg = node.launchPkg != null && !node.launchPkg.isEmpty() ? node.launchPkg : fw.manifest.packageName();
        fw.launcher.leave();
        fw.behind.away = false;
        fw.behind.unlock();
        Obj intent = vm.allocate(Intents.TYPE);
        vm.call(intent, "<init>", "()V");
        Intents.of(intent).component = new Component(pkg, node.launchActivity);
        Intents.of(intent).flags = 0x10000000; // NEW_TASK
        Launches.start(vm, null, intent, -1);
        fw.tick();
        return;
      }
      // LoadAction -> re-request tile with request_state and lastClickableId
      if (node.clickableId != null || node.loadStateBytes != null) {
        lastClickableId = node.clickableId;
        if (node.loadStateBytes != null) currentStateBytes = node.loadStateBytes;
        requestTile();
      }
    }

    private void fail(String why) {
      waiting = false;
      error = why.replaceAll("\\R", " ");
      fw.dirty = true;
    }

    String status() {
      if (pluginHandled) {
        String s = PluginWearBridge.wearAction(fw, "status", "");
        return s != null && !s.isEmpty() ? s : "shown (plugin)";
      }
      if (nativeWidget != null) return nativeWidget.status();
      if (error != null) return "error: " + error;
      if (waiting) return "loading";
      return "shown requests=" + requests + " answers=" + answers;
    }
  }

  // ---- Minimal Protobuf wire encoder/decoder for androidx.wear.tiles.proto ----

  private static byte[] encodeTileIdProto(int tileId) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    writeTag(out, 1, 0);
    writeVarint(out, tileId);
    return out.toByteArray();
  }

  private static byte[] encodeDeviceParams(int wDp, int hDp, float density, float fontScale, boolean round) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    writeTag(out, 1, 0); writeVarint(out, wDp);
    writeTag(out, 2, 0); writeVarint(out, hDp);
    writeTag(out, 3, 5); writeFixed32(out, Float.floatToRawIntBits(density));
    writeTag(out, 4, 0); writeVarint(out, 1); // WEAR_OS
    writeTag(out, 5, 0); writeVarint(out, round ? 1 : 2); // ROUND / RECTANGLE
    ByteArrayOutputStream ver = new ByteArrayOutputStream();
    writeTag(ver, 1, 0); writeVarint(ver, 1);
    writeTag(ver, 2, 0); writeVarint(ver, 200);
    writeBytesField(out, 6, ver.toByteArray());
    writeTag(out, 7, 5); writeFixed32(out, Float.floatToRawIntBits(fontScale));
    return out.toByteArray();
  }

  private static byte[] encodeTileRequestProto(int tileId, int wDp, int hDp, float density, float fontScale, boolean round, String lastClickableId, byte[] stateBytes) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    writeBytesField(out, 1, encodeDeviceParams(wDp, hDp, density, fontScale, round));
    if ((lastClickableId != null && !lastClickableId.isEmpty()) || (stateBytes != null && stateBytes.length > 0)) {
      ByteArrayOutputStream st = new ByteArrayOutputStream();
      if (stateBytes != null && stateBytes.length > 0) st.write(stateBytes, 0, stateBytes.length);
      if (lastClickableId != null && !lastClickableId.isEmpty()) writeBytesField(st, 1, lastClickableId.getBytes(StandardCharsets.UTF_8));
      writeBytesField(out, 2, st.toByteArray());
    }
    writeTag(out, 3, 0); writeVarint(out, tileId);
    return out.toByteArray();
  }

  private static byte[] encodeResourcesRequestProto(int tileId, String version, int wDp, int hDp, float density, float fontScale, boolean round) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    if (version != null) writeBytesField(out, 1, version.getBytes(StandardCharsets.UTF_8));
    writeBytesField(out, 3, encodeDeviceParams(wDp, hDp, density, fontScale, round));
    writeTag(out, 4, 0); writeVarint(out, tileId);
    return out.toByteArray();
  }

  private static void writeTag(ByteArrayOutputStream out, int field, int wireType) { writeVarint(out, (field << 3) | wireType); }
  private static void writeVarint(ByteArrayOutputStream out, long v) {
    while ((v & ~0x7FL) != 0) { out.write((int) ((v & 0x7F) | 0x80)); v >>>= 7; }
    out.write((int) v);
  }
  private static void writeFixed32(ByteArrayOutputStream out, int v) {
    out.write(v & 0xFF); out.write((v >>> 8) & 0xFF); out.write((v >>> 16) & 0xFF); out.write((v >>> 24) & 0xFF);
  }
  private static void writeBytesField(ByteArrayOutputStream out, int field, byte[] bytes) {
    writeTag(out, field, 2); writeVarint(out, bytes.length); out.write(bytes, 0, bytes.length);
  }

  private record DecodedTile(String resourcesVersion, long freshnessMs, List<TileNode> nodes) {}

  private static DecodedTile decodeTileProto(byte[] data, long nowMs) {
    String resVer = "";
    long freshness = 0;
    List<TileNode> nodes = new ArrayList<>();
    ProtoReader r = new ProtoReader(data, 0, data.length);
    while (r.hasMore()) {
      int tag = (int) r.varint();
      int field = tag >>> 3, wire = tag & 7;
      if (field == 1 && wire == 2) resVer = r.string();
      else if (field == 2 && wire == 2) decodeTimeline(r.sub(), nowMs, nodes);
      else if (field == 3 && wire == 0) freshness = r.varint();
      else r.skip(wire);
    }
    return new DecodedTile(resVer, freshness, nodes);
  }

  private static void decodeTimeline(ProtoReader r, long nowMs, List<TileNode> out) {
    byte[] fallbackLayout = null;
    byte[] bestLayout = null;
    long shortest = Long.MAX_VALUE;
    while (r.hasMore()) {
      int tag = (int) r.varint();
      int field = tag >>> 3, wire = tag & 7;
      if (field == 1 && wire == 2) {
        ProtoReader entry = r.sub();
        long start = 0, end = Long.MAX_VALUE;
        byte[] layoutBytes = null;
        while (entry.hasMore()) {
          int et = (int) entry.varint();
          int ef = et >>> 3, ew = et & 7;
          if (ef == 1 && ew == 2) {
            ProtoReader iv = entry.sub();
            while (iv.hasMore()) {
              int it = (int) iv.varint();
              int ifd = it >>> 3, iwr = it & 7;
              if (ifd == 1 && iwr == 0) start = iv.varint();
              else if (ifd == 2 && iwr == 0) end = iv.varint();
              else iv.skip(iwr);
            }
          } else if (ef == 2 && ew == 2) {
            layoutBytes = entry.bytes();
          } else entry.skip(ew);
        }
        if (layoutBytes != null) {
          if (fallbackLayout == null) fallbackLayout = layoutBytes;
          if (nowMs >= start && nowMs <= end) {
            long span = end == Long.MAX_VALUE ? Long.MAX_VALUE - 1 : end - start;
            if (span < shortest) { shortest = span; bestLayout = layoutBytes; }
          }
        }
      } else r.skip(wire);
    }
    byte[] chosen = bestLayout != null ? bestLayout : fallbackLayout;
    if (chosen != null) {
      ProtoReader lr = new ProtoReader(chosen, 0, chosen.length);
      while (lr.hasMore()) {
        int lt = (int) lr.varint();
        if ((lt >>> 3) == 1 && (lt & 7) == 2) decodeLayoutElement(lr.sub(), null, null, null, null, out);
        else lr.skip(lt & 7);
      }
    }
  }

  private static void decodeLayoutElement(ProtoReader r, String inheritedClickId, byte[] inheritedState, String inheritedPkg, String inheritedAct, List<TileNode> out) {
    while (r.hasMore()) {
      int tag = (int) r.varint();
      int field = tag >>> 3, wire = tag & 7;
      if (wire != 2) { r.skip(wire); continue; }
      ProtoReader sub = r.sub();
      switch (field) {
        case 1, 2, 3 -> { // Column, Row, Box
          List<byte[]> children = new ArrayList<>();
          String[] mod = {inheritedClickId, inheritedPkg, inheritedAct, ""};
          byte[][] st = {inheritedState};
          while (sub.hasMore()) {
            int ct = (int) sub.varint();
            int cf = ct >>> 3, cw = ct & 7;
            if (cf == 1 && cw == 2) children.add(sub.bytes());
            else if ((cf == 3 || cf == 4 || cf == 5 || cf == 6) && cw == 2) decodeModifiers(sub.sub(), mod, st);
            else sub.skip(cw);
          }
          int before = out.size();
          for (byte[] ch : children) decodeLayoutElement(new ProtoReader(ch, 0, ch.length), mod[0], st[0], mod[1], mod[2], out);
          if (out.size() == before && (!mod[3].isEmpty() || mod[0] != null || st[0] != null || mod[2] != null)) {
            out.add(new TileNode(mod[3], mod[3], mod[0], st[0], mod[1], mod[2]));
          }
        }
        case 5 -> { // Text
          String text = "";
          String[] mod = {inheritedClickId, inheritedPkg, inheritedAct, ""};
          byte[][] st = {inheritedState};
          while (sub.hasMore()) {
            int tt = (int) sub.varint();
            int tf = tt >>> 3, tw = tt & 7;
            if (tf == 1 && tw == 2) text = decodeStringProp(sub.sub());
            else if (tf == 3 && tw == 2) decodeModifiers(sub.sub(), mod, st);
            else sub.skip(tw);
          }
          if (!text.isEmpty() || !mod[3].isEmpty()) {
            out.add(new TileNode(text, mod[3], mod[0], st[0], mod[1], mod[2]));
          }
        }
        case 8 -> { // Spannable
          StringBuilder sb = new StringBuilder();
          String[] mod = {inheritedClickId, inheritedPkg, inheritedAct, ""};
          byte[][] st = {inheritedState};
          while (sub.hasMore()) {
            int stTag = (int) sub.varint();
            int sf = stTag >>> 3, sw = stTag & 7;
            if (sf == 1 && sw == 2) {
              ProtoReader span = sub.sub();
              while (span.hasMore()) {
                int spt = (int) span.varint();
                if ((spt >>> 3) == 1 && (spt & 7) == 2) {
                  ProtoReader spText = span.sub();
                  while (spText.hasMore()) {
                    int sptt = (int) spText.varint();
                    if ((sptt >>> 3) == 1 && (sptt & 7) == 2) sb.append(decodeStringProp(spText.sub()));
                    else spText.skip(sptt & 7);
                  }
                } else span.skip(spt & 7);
              }
            } else if (sf == 2 && sw == 2) decodeModifiers(sub.sub(), mod, st);
            else sub.skip(sw);
          }
          if (sb.length() > 0) out.add(new TileNode(sb.toString(), mod[3], mod[0], st[0], mod[1], mod[2]));
        }
        default -> {}
      }
    }
  }

  private static void decodeModifiers(ProtoReader r, String[] mod, byte[][] loadState) {
    while (r.hasMore()) {
      int tag = (int) r.varint();
      int field = tag >>> 3, wire = tag & 7;
      if (field == 1 && wire == 2) { // Clickable
        ProtoReader c = r.sub();
        while (c.hasMore()) {
          int ct = (int) c.varint();
          int cf = ct >>> 3, cw = ct & 7;
          if (cf == 1 && cw == 2) mod[0] = c.string();
          else if (cf == 2 && cw == 2) { // Action
            ProtoReader a = c.sub();
            while (a.hasMore()) {
              int at = (int) a.varint();
              int af = at >>> 3, aw = at & 7;
              if (af == 1 && aw == 2) { // LaunchAction
                ProtoReader la = a.sub();
                while (la.hasMore()) {
                  int lat = (int) la.varint();
                  if ((lat >>> 3) == 1 && (lat & 7) == 2) { // AndroidActivity
                    ProtoReader act = la.sub();
                    while (act.hasMore()) {
                      int actt = (int) act.varint();
                      int actf = actt >>> 3, actw = actt & 7;
                      if (actf == 1 && actw == 2) mod[1] = act.string();
                      else if (actf == 2 && actw == 2) mod[2] = act.string();
                      else act.skip(actw);
                    }
                  } else la.skip(lat & 7);
                }
              } else if (af == 2 && aw == 2) { // LoadAction { 1: request_state(State) }
                ProtoReader ld = a.sub();
                while (ld.hasMore()) {
                  int ldt = (int) ld.varint();
                  if ((ldt >>> 3) == 1 && (ldt & 7) == 2) loadState[0] = ld.bytes();
                  else ld.skip(ldt & 7);
                }
              } else a.skip(aw);
            }
          } else c.skip(cw);
        }
      } else if (field == 2 && wire == 2) { // Semantics
        ProtoReader s = r.sub();
        while (s.hasMore()) {
          int st = (int) s.varint();
          if ((st >>> 3) == 1 && (st & 7) == 2) mod[3] = decodeStringProp(s.sub());
          else s.skip(st & 7);
        }
      } else r.skip(wire);
    }
  }

  private static String decodeStringProp(ProtoReader r) {
    String val = "";
    while (r.hasMore()) {
      int tag = (int) r.varint();
      int field = tag >>> 3, wire = tag & 7;
      if (field == 1 && wire == 2) val = r.string();
      else r.skip(wire);
    }
    return val;
  }

  private static final class ProtoReader {
    private final byte[] buf;
    private int pos;
    private final int end;

    ProtoReader(byte[] buf, int pos, int end) {
      this.buf = buf;
      this.pos = pos;
      this.end = end;
    }

    boolean hasMore() { return pos < end; }

    long varint() {
      long result = 0;
      for (int shift = 0; shift < 64 && pos < end; shift += 7) {
        int b = buf[pos++] & 0xFF;
        result |= (long) (b & 0x7F) << shift;
        if ((b & 0x80) == 0) return result;
      }
      return result;
    }

    byte[] bytes() {
      int len = (int) varint();
      if (len < 0 || pos + len > end) { pos = end; return new byte[0]; }
      byte[] out = java.util.Arrays.copyOfRange(buf, pos, pos + len);
      pos += len;
      return out;
    }

    String string() { return new String(bytes(), StandardCharsets.UTF_8); }

    ProtoReader sub() {
      int len = (int) varint();
      int to = Math.min(end, pos + Math.max(0, len));
      ProtoReader child = new ProtoReader(buf, pos, to);
      pos = to;
      return child;
    }

    void skip(int wire) {
      switch (wire) {
        case 0 -> varint();
        case 1 -> pos = Math.min(end, pos + 8);
        case 2 -> { int len = (int) varint(); pos = Math.min(end, pos + Math.max(0, len)); }
        case 5 -> pos = Math.min(end, pos + 4);
        default -> pos = end;
      }
    }
  }

  static final class PluginWearBridge {
    static boolean hasPlugins(Framework fw) { return fw.plugins != null; }

    static boolean showTile(Framework fw, String name, int id, boolean widget, int container) {
      return fw.plugins != null && fw.plugins.showTile(name, id, widget, container);
    }

    static boolean showFace(Framework fw, Path apk) {
      return fw.plugins != null && fw.plugins.showFace(apk);
    }

    static BufferedImage renderWear(Framework fw, int width, int height) {
      return fw.plugins == null ? null : fw.plugins.renderWear(width, height);
    }

    static String wearAction(Framework fw, String verb, String arg) {
      return fw.plugins == null ? null : fw.plugins.wearAction(verb, arg);
    }
  }
}
