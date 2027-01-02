package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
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
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

/**
 * Wear OS watch faces in ART:
 * <ul>
 *   <li>Watch Face Format (WFF) APKs ({@code watchface show FACE.apk}): delegates to {@link ServicePlugins#showFace}
 *       when a plugin claims it, otherwise copies the APK into {@code <dataSlot>/watch-faces/<pkg>-<sha256>.apk},
 *       parses {@code res/raw/watchface.xml}, and renders the WFF {@code <Scene>}, {@code <DigitalClock>},
 *       {@code <PartText>}, {@code <PartDraw>}, {@code <UserConfiguration>} styles, and {@code <ComplicationSlot>}s.</li>
 *   <li>Code watch faces ({@code WallpaperService} / {@code WatchFaceService}): binds
 *       {@code com.google.android.wearable.action.WATCH_FACE_CONTROL} ({@code IWatchFaceControlService}) and
 *       attaches a {@link GuestSurface}-backed {@code WallpaperService.Engine} so the guest face renders real
 *       interactive pixels onto a canvas, handles {@code IInteractiveWatchFace} style/ambient/tap/complication
 *       updates, and manages complication slots via {@link ArtWearComplications}.</li>
 * </ul>
 */
final class ArtWearWatchFaces {
  static final String ACTION_WALLPAPER = "android.service.wallpaper.WallpaperService";
  static final String ACTION_WATCH_FACE_CONTROL = "com.google.android.wearable.action.WATCH_FACE_CONTROL";
  static final String CAT_WATCH_FACE = "com.google.android.wearable.watchface.category.WATCH_FACE";
  static final String CAT_RUNTIME_FACE = "com.google.android.wearable.watchface.category.RUNTIME_WATCH_FACE_SERVICE";

  private static final String I_CONTROL_STUB = "Landroidx/wear/watchface/control/IWatchFaceControlService$Stub;";
  private static final String I_CONTROL = "Landroidx/wear/watchface/control/IWatchFaceControlService;";
  private static final String I_PENDING_DESC = "androidx.wear.watchface.control.IPendingInteractiveWatchFace";
  private static final String I_PENDING_STUB = "Landroidx/wear/watchface/control/IPendingInteractiveWatchFace$Stub;";
  private static final String I_PENDING = "Landroidx/wear/watchface/control/IPendingInteractiveWatchFace;";
  private static final String I_INTERACTIVE_STUB = "Landroidx/wear/watchface/control/IInteractiveWatchFace$Stub;";
  private static final String I_INTERACTIVE = "Landroidx/wear/watchface/control/IInteractiveWatchFace;";
  private static final String PARAMS_TYPE = "Landroidx/wear/watchface/control/data/WallpaperInteractiveWatchFaceInstanceParams;";
  private static final String DEVICE_CONFIG_TYPE = "Landroidx/wear/watchface/data/DeviceConfig;";
  private static final String WATCH_UI_STATE_TYPE = "Landroidx/wear/watchface/data/WatchUiState;";
  private static final String USER_STYLE_WIRE_TYPE = "Landroidx/wear/watchface/style/data/UserStyleWireFormat;";
  private static final String ID_COMP_DATA_TYPE = "Landroidx/wear/watchface/data/IdAndComplicationDataWireFormat;";
  private static final String COMP_DATA_TYPE = "Landroid/support/wearable/complications/ComplicationData;";
  private static final String COMP_TEXT_TYPE = "Landroid/support/wearable/complications/ComplicationText;";
  private static final int PENDING_TX_API_VERSION = 2;
  private static final int PENDING_TX_CREATED = 3;
  private static final int PENDING_TX_CRASHED = 4;
  private static final int FILTER_ALL = 1;

  private final Framework fw;
  private final Vm vm;
  private final ThreadPoolExecutor calls = new ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS,
      new LinkedBlockingQueue<>(), r -> {
        Thread t = new Thread(r, "apksim-watch-face");
        t.setDaemon(true);
        return t;
      });

  // Currently picked watch face (either a manifest service class name or a WFF APK)
  private String pickedService;
  private Path pickedWffApk;
  private WffSpec wffSpec;
  private boolean pluginHandled;
  private boolean bound;
  private boolean visible;
  private boolean ambient;
  private boolean burnIn;
  private boolean lowBit;
  private int tapCount;
  private int generation;
  private int styleSeq;
  private int styleVersion;
  private int systemRefreshGen = -1;
  private final Map<String, String> lastSystemValues = new LinkedHashMap<>();
  private String instanceId = "apksim-face";
  private GuestSurface faceSurface;
  private volatile BufferedImage canvasFrame;
  private Obj wallpaperBinder;
  private Obj wallpaperEngine;
  private volatile Obj interactiveFace;
  private Services.Listener serviceListener;
  private Services.Listener controlListener;
  private String controlError;

  // User style selections (SETTING -> OPTION)
  private final Map<String, String> styles = new LinkedHashMap<>();
  // Complication slot assignments (slotId -> SlotBinding)
  private final Map<String, SlotBinding> slots = new LinkedHashMap<>();

  private static final class SlotBinding {
    final String source;
    final String type;
    final ArtWearComplications.SystemSource system;
    final ArtWearComplications.Active active;

    SlotBinding(String source, String type, ArtWearComplications.SystemSource system, ArtWearComplications.Active active) {
      this.source = source;
      this.type = type;
      this.system = system;
      this.active = active;
    }

    String text(ArtWearComplications comps) {
      if (system != null) return comps.systemValue(system, type);
      return active != null ? active.shortText() : "";
    }

    void end() {
      if (active != null) active.end();
    }
  }

  private record WffSlot(String id, int x, int y, int w, int h, String defaultSystem) {}
  private record WffPartText(int x, int y, int w, int h, String text, String color) {}
  private record WffPartRect(int x, int y, int w, int h, String color) {}

  private static final class WffSpec {
    final String pkg;
    final int width, height;
    final Color background;
    final Map<String, List<String>> configOptions = new LinkedHashMap<>();
    final List<WffSlot> slots = new ArrayList<>();
    final List<WffPartText> texts = new ArrayList<>();
    final List<WffPartRect> rects = new ArrayList<>();
    final boolean hasDigitalClock;

    WffSpec(String pkg, int width, int height, Color background, boolean hasDigitalClock) {
      this.pkg = pkg;
      this.width = width;
      this.height = height;
      this.background = background;
      this.hasDigitalClock = hasDigitalClock;
    }
  }

  ArtWearWatchFaces(Framework fw) {
    this.fw = fw;
    this.vm = fw.vm;
    calls.allowCoreThreadTimeOut(true);
  }

  static ArtWearWatchFaces of(Vm vm) {
    return vm.state(ArtWearWatchFaces.class, v -> new ArtWearWatchFaces(v.framework));
  }

  boolean hasPicked() { return pickedService != null || pickedWffApk != null; }

  boolean hasCanvasFrame() { return canvasFrame != null; }

  String pickedName() {
    if (pickedWffApk != null) return wffSpec != null ? wffSpec.pkg : pickedWffApk.getFileName().toString();
    return pickedService;
  }

  boolean isAmbient() { return ambient; }

  List<String> declaredFaces() {
    List<String> out = new ArrayList<>();
    if (fw.manifest == null) return out;
    for (Info info : fw.manifest.components(Kind.SERVICE)) {
      if (!info.enabled()) continue;
      for (ArtFilter f : info.filters()) {
        if (f.actions.contains(ACTION_WALLPAPER)
            || f.categories.contains(CAT_WATCH_FACE)
            || f.categories.contains(CAT_RUNTIME_FACE)) {
          out.add(info.name());
          break;
        }
      }
    }
    return out;
  }

  void pickService(String serviceName) {
    dropCurrent();
    pickedService = serviceName;
    if (serviceName != null) startCodeFace(serviceName);
    fw.dirty = true;
  }

  void setVisible(boolean v) {
    visible = v;
    if (v && pickedService != null && !bound && controlListener == null) startCodeFace(pickedService);
    if (wallpaperEngine != null) {
      try {
        vm.call(wallpaperEngine, "setHostVisible", "(Z)V", v ? 1 : 0);
      } catch (RuntimeException ignored) {}
    }
    if (pluginHandled) {
      ArtWearTiles.PluginWearBridge.wearAction(fw, v ? "enter" : "leave", "");
    }
  }

  void restarted() {
    unbindService();
    visible = false;
  }

  void tap(float x, float y) {
    tapCount++;
    if (ambient) {
      ambient = false;
      pushAmbientState();
      fw.dirty = true;
      return;
    }
    if (pluginHandled) {
      ArtWearTiles.PluginWearBridge.wearAction(fw, "tap", Math.round(x) + " " + Math.round(y));
    }
    Obj face = interactiveFace;
    if (face != null) {
      int tx = Math.round(x), ty = Math.round(y);
      int gen = generation;
      calls.execute(() -> {
        if (gen != generation) return;
        try {
          vm.call(face, "sendTouchEvent", "(III)V", tx, ty, 0 /* TAP_TYPE_DOWN */);
          vm.call(face, "sendTouchEvent", "(III)V", tx, ty, 2 /* TAP_TYPE_UP */);
        } catch (RuntimeException ignored) {}
      });
    }
    fw.dirty = true;
  }

  /** Handles {@code watchface [status | list | show [NAME|FACE.apk] | remove | set SLOT SOURCE [TYPE] | style [K=V] | ambient [on|off]]}. */
  String command(String arg) {
    String trimmed = arg.trim();
    if (trimmed.isEmpty() || trimmed.equals("status")) return status();
    String[] parts = trimmed.split("\\s+");
    switch (parts[0]) {
      case "list" -> {
        List<String> all = declaredFaces();
        if (all.isEmpty()) return "none";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < all.size(); i++) {
          if (i > 0) sb.append("; ");
          sb.append(shortName(all.get(i)));
        }
        return sb.toString();
      }
      case "show" -> {
        if (parts.length >= 2 && trimmed.endsWith(".apk")) {
          return showWffApk(trimmed.substring(4).trim());
        }
        List<String> all = declaredFaces();
        if (all.isEmpty()) return "error: no watch faces declared";
        String chosen = parts.length < 2 ? all.get(0) : resolve(all, parts[1]);
        if (chosen == null) return "error: no watch face " + parts[1];
        pickService(chosen);
        if (fw.launcher.enabled() && fw.launcher.watch() && !fw.behind.locked) {
          if (!fw.behind.away) fw.behind.leave(true);
          fw.launcher.show(ArtLauncher.FACE);
        }
        return "ok";
      }
      case "remove" -> {
        dropCurrent();
        if (fw.launcher.isShown() && (ArtLauncher.FACE.equals(fw.launcher.screen()) || ArtLauncher.FACES.equals(fw.launcher.screen()))) {
          fw.launcher.show(fw.launcher.screen());
        }
        return "ok";
      }
      case "set" -> {
        if (parts.length < 3 || parts.length > 4) return "error: usage: watchface set SLOT SOURCE [TYPE]";
        return setSlot(parts[1], parts[2], parts.length == 4 ? parts[3] : null);
      }
      case "style" -> {
        if (parts.length == 1) {
          if (styles.isEmpty()) return "none";
          StringBuilder sb = new StringBuilder();
          styles.forEach((k, v) -> { if (sb.length() > 0) sb.append(' '); sb.append(k).append('=').append(v); });
          return sb.toString();
        }
        String kv = parts[1];
        int eq = kv.indexOf('=');
        if (eq <= 0 || eq == kv.length() - 1) return "error: usage: watchface style SETTING=OPTION";
        String k = kv.substring(0, eq), v = kv.substring(eq + 1);
        if (wffSpec != null && wffSpec.configOptions.containsKey(k) && !wffSpec.configOptions.get(k).contains(v)) {
          return "error: unknown option " + v + " for " + k;
        }
        styles.put(k, v);
        styleVersion++;
        pushStyleUpdate();
        fw.dirty = true;
        return "ok";
      }
      case "ambient" -> {
        if (parts.length < 2) return ambient ? "ambient on" + (burnIn ? " burnin" : "") + (lowBit ? " lowbit" : "") : "ambient off";
        if (parts[1].equals("on")) {
          boolean nextBurnIn = trimmed.contains("burnin");
          boolean nextLowBit = trimmed.contains("lowbit");
          boolean deviceChanged = pickedService != null && (nextBurnIn != burnIn || nextLowBit != lowBit);
          ambient = true;
          burnIn = nextBurnIn;
          lowBit = nextLowBit;
          if (pluginHandled) ArtWearTiles.PluginWearBridge.wearAction(fw, "ambient", "on");
          if (deviceChanged) restartCodeFacePreservingState();
          else pushAmbientState();
          fw.dirty = true;
          return "ok";
        }
        if (parts[1].equals("off")) {
          boolean deviceChanged = pickedService != null && (burnIn || lowBit);
          ambient = false;
          burnIn = false;
          lowBit = false;
          if (pluginHandled) ArtWearTiles.PluginWearBridge.wearAction(fw, "ambient", "off");
          if (deviceChanged) restartCodeFacePreservingState();
          else pushAmbientState();
          fw.dirty = true;
          return "ok";
        }
        return "error: usage: watchface ambient [on [burnin] [lowbit]|off]";
      }
      default -> {
        return "error: usage: watchface [status | list | show [NAME|FACE.apk] | remove | set SLOT SOURCE [TYPE] | style [K=V] | ambient [on|off]]";
      }
    }
  }

  private void restartCodeFacePreservingState() {
    String svc = pickedService;
    if (svc == null) return;
    unbindService();
    startCodeFace(svc);
  }

  private void startCodeFace(String serviceName) {
    unbindService();
    int gen = ++generation;
    controlError = null;
    instanceId = "apksim-face-" + gen;
    faceSurface = new GuestSurface(vm, fw.width, fw.height, frame -> {
      if (generation != gen || frame == null) return;
      canvasFrame = copyImage(frame);
      fw.dirty = true;
    }, true);

    // Bind IWatchFaceControlService first (as AndroidX WatchFaceService expects) so the control
    // service registers the pending interactive watch face before WallpaperService.Engine attaches.
    Obj controlIntent = vm.allocate(Intents.TYPE);
    vm.call(controlIntent, "<init>", "(Ljava/lang/String;)V", ACTION_WATCH_FACE_CONTROL);
    vm.call(controlIntent, "setPackage", "(Ljava/lang/String;)Landroid/content/Intent;", fw.manifest.packageName());
    controlListener = (what, binder) -> {
      if (gen != generation) return;
      if (what == Services.CONNECTED && binder instanceof Obj b) {
        requestInteractiveWatchFace(gen, serviceName, b);
      } else if (what == Services.NULL) {
        attachWallpaperEngine(gen, serviceName);
      }
    };
    if (!Services.of(vm).bindLocal(controlIntent, controlListener, 1, null)) {
      controlListener = null;
      attachWallpaperEngine(gen, serviceName);
    }
  }

  private void requestInteractiveWatchFace(int gen, String serviceName, Obj controlBinder) {
    final boolean reqLowBit = lowBit;
    final boolean reqBurnIn = burnIn;
    final boolean reqAmbient = ambient;
    final String reqInstanceId = instanceId;
    final int sentStyleVersion = styleVersion;
    final Map<String, String> initialStyles = new LinkedHashMap<>(styles);
    calls.execute(() -> {
      if (gen != generation) return;
      try {
        Obj control = (Obj) vm.callStatic(I_CONTROL_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_CONTROL, controlBinder);
        Obj device = vm.construct(DEVICE_CONFIG_TYPE, "(ZZJJ)V",
            reqLowBit ? 1 : 0, reqBurnIn ? 1 : 0, 36_600_000L, 36_600_000L);
        Obj uiState = vm.construct(WATCH_UI_STATE_TYPE, "(ZI)V", reqAmbient ? 1 : 0, FILTER_ALL);
        Obj styleWire = buildUserStyleWireFormat(initialStyles);
        Obj emptyList = vm.construct("Ljava/util/ArrayList;", "()V");
        Obj params = vm.construct(PARAMS_TYPE,
            "(Ljava/lang/String;" + DEVICE_CONFIG_TYPE + WATCH_UI_STATE_TYPE + USER_STYLE_WIRE_TYPE + "Ljava/util/List;Ljava/lang/String;Ljava/lang/String;)V",
            reqInstanceId, device, uiState, styleWire, emptyList, null, null);
        Obj pendingHost = Binders.host(vm, I_PENDING_DESC, (code, data, reply, flags) -> {
          if (code == PENDING_TX_API_VERSION) {
            if (reply != null) {
              vm.call(reply, "writeNoException", "()V");
              vm.call(reply, "writeInt", "(I)V", 1);
            }
            return true;
          }
          if (code == PENDING_TX_CREATED) {
            vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", I_PENDING_DESC);
            Obj madeBinder = (Obj) vm.call(data, "readStrongBinder", "()Landroid/os/IBinder;");
            if (reply != null) vm.call(reply, "writeNoException", "()V");
            if (madeBinder != null) {
              calls.execute(() -> onInteractiveCreated(gen, madeBinder, sentStyleVersion));
            }
            return true;
          }
          if (code == PENDING_TX_CRASHED) {
            vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", I_PENDING_DESC);
            if (reply != null) vm.call(reply, "writeNoException", "()V");
            controlError = "watch face crashed";
            return true;
          }
          return false;
        });
        Obj pending = (Obj) vm.callStatic(I_PENDING_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_PENDING, pendingHost);
        Object there = vm.call(control, "getOrCreateInteractiveWatchFace",
            "(" + PARAMS_TYPE + I_PENDING + ")" + I_INTERACTIVE, params, pending);
        if (there instanceof Obj made) {
          onInteractiveCreated(gen, made, sentStyleVersion);
        } else {
          fw.loopers.postMain(() -> attachWallpaperEngine(gen, serviceName));
        }
      } catch (RuntimeException e) {
        controlError = e.getMessage();
        fw.loopers.postMain(() -> attachWallpaperEngine(gen, serviceName));
      }
    });
  }

  private void attachWallpaperEngine(int gen, String serviceName) {
    if (gen != generation) return;
    Obj intent = vm.allocate(Intents.TYPE);
    vm.call(intent, "<init>", "(Ljava/lang/String;)V", ACTION_WALLPAPER);
    Intents.of(intent).component = new Component(fw.manifest.packageName(), serviceName);
    serviceListener = (what, binder) -> {
      if (gen != generation) return;
      if (what == Services.CONNECTED && binder instanceof Obj b) {
        wallpaperBinder = b;
        bound = true;
        try {
          Obj svc = (Obj) vm.call(b, "service", "()Landroid/service/wallpaper/WallpaperService;");
          if (svc != null && faceSurface != null) {
            boolean hostVisible = visible && (!fw.launcher.enabled() || (fw.launcher.isShown() && ArtLauncher.FACE.equals(fw.launcher.screen())));
            wallpaperEngine = (Obj) vm.call(svc, "createAttachedEngine",
                "(Landroid/view/SurfaceHolder;IIZ)Landroid/service/wallpaper/WallpaperService$Engine;",
                faceSurface.holder, fw.width, fw.height, hostVisible ? 1 : 0);
          }
        } catch (RuntimeException e) {
          controlError = e.getMessage();
        }
        fw.dirty = true;
      } else {
        wallpaperBinder = null;
        wallpaperEngine = null;
        bound = false;
      }
    };
    bound = Services.of(vm).bindLocal(intent, serviceListener, 1, null);
  }

  private void onInteractiveCreated(int gen, Obj madeOrBinder, int sentStyleVersion) {
    Obj face = madeOrBinder;
    if (!vm.hasMethod(face, "setWatchUiState", "(" + WATCH_UI_STATE_TYPE + ")V")) {
      face = (Obj) vm.callStatic(I_INTERACTIVE_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_INTERACTIVE, madeOrBinder);
    }
    if (gen != generation) {
      releaseInteractive(face);
      return;
    }
    interactiveFace = face;
    fw.loopers.postMain(() -> {
      if (gen != generation) return;
      if (styleVersion != sentStyleVersion) {
        pushStyleUpdate();
      }
      pushAmbientState();
      pushComplicationData();
      scheduleSystemComplicationRefresh(gen);
      fw.dirty = true;
    });
  }

  private void pushAmbientState() {
    Obj face = interactiveFace;
    if (face == null) return;
    int gen = generation;
    boolean isAmb = ambient;
    calls.execute(() -> {
      if (gen != generation) return;
      try {
        Obj uiState = vm.construct(WATCH_UI_STATE_TYPE, "(ZI)V", isAmb ? 1 : 0, FILTER_ALL);
        vm.call(face, "setWatchUiState", "(" + WATCH_UI_STATE_TYPE + ")V", uiState);
        if (isAmb) vm.call(face, "ambientTickUpdate", "()V");
      } catch (RuntimeException ignored) {}
    });
  }

  private void pushStyleUpdate() {
    Obj face = interactiveFace;
    if (face == null) return;
    int gen = generation;
    String nextId = instanceId + "#" + (++styleSeq);
    Map<String, String> snapshot = new LinkedHashMap<>(styles);
    calls.execute(() -> {
      if (gen != generation) return;
      try {
        Obj styleWire = buildUserStyleWireFormat(snapshot);
        vm.call(face, "updateWatchfaceInstance", "(Ljava/lang/String;" + USER_STYLE_WIRE_TYPE + ")V", nextId, styleWire);
        fw.loopers.postMain(this::pushComplicationData);
      } catch (RuntimeException ignored) {}
    });
  }

  private void pushComplicationData() {
    Obj face = interactiveFace;
    if (face == null || slots.isEmpty()) return;
    int gen = generation;
    ArtWearComplications comps = ArtWearComplications.of(vm);
    Obj list = vm.construct("Ljava/util/ArrayList;", "()V");
    int count = 0;
    for (var entry : slots.entrySet()) {
      int slotId;
      try {
        slotId = Integer.parseInt(entry.getKey());
      } catch (NumberFormatException e) {
        continue;
      }
      Obj compData = buildComplicationData(entry.getValue(), comps);
      if (compData == null) continue;
      Obj wire = vm.construct(ID_COMP_DATA_TYPE, "(I" + COMP_DATA_TYPE + ")V", slotId, compData);
      vm.call(list, "add", "(Ljava/lang/Object;)Z", wire);
      count++;
    }
    if (count == 0) return;
    calls.execute(() -> {
      if (gen != generation) return;
      try {
        vm.call(face, "updateComplicationData", "(Ljava/util/List;)V", list);
      } catch (RuntimeException ignored) {}
    });
  }

  private void scheduleSystemComplicationRefresh(int gen) {
    if (systemRefreshGen == gen || gen != generation || interactiveFace == null) return;
    boolean hasSystem = slots.values().stream().anyMatch(s -> s.system != null);
    if (!hasSystem) return;
    systemRefreshGen = gen;
    fw.loopers.postMain(() -> {
      if (gen != generation || interactiveFace == null) {
        if (systemRefreshGen == gen) systemRefreshGen = -1;
        return;
      }
      systemRefreshGen = -1;
      ArtWearComplications comps = ArtWearComplications.of(vm);
      boolean changed = false;
      for (var e : slots.entrySet()) {
        if (e.getValue().system == null) continue;
        String val = e.getValue().text(comps);
        if (!val.equals(lastSystemValues.get(e.getKey()))) {
          lastSystemValues.put(e.getKey(), val);
          changed = true;
        }
      }
      if (changed) {
        pushComplicationData();
        fw.dirty = true;
      }
      scheduleSystemComplicationRefresh(gen);
    }, 1000);
  }

  /** Builds the guest {@code ComplicationData} currently bound to {@code slotId} (package-private for tests). */
  Obj complicationDataForSlot(String slotId) {
    SlotBinding b = slots.get(slotId);
    return b == null ? null : buildComplicationData(b, ArtWearComplications.of(vm));
  }

  private Obj buildComplicationData(SlotBinding binding, ArtWearComplications comps) {
    try {
      if (binding.active != null) {
        ArtWearComplications.Data d = binding.active.currentData();
        if (d != null && d.fields() != null) {
          Obj p = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
          try {
            vm.call(p, "writeInt", "(I)V", d.type());
            vm.call(p, "writeBundle", "(Landroid/os/Bundle;)V", d.fields());
            vm.call(p, "setDataPosition", "(I)V", 0);
            DexClass compCls = vm.definition(COMP_DATA_TYPE);
            Obj creator = compCls != null ? (Obj) compCls.staticValue("CREATOR") : null;
            if (creator != null) {
              return (Obj) vm.call(creator, "createFromParcel", "(" + Parcels.TYPE + ")Ljava/lang/Object;", p);
            }
          } finally {
            vm.call(p, "recycle", "()V");
          }
        }
        // Provider has no data yet or returned null/no-data: send TYPE_NO_DATA so the face clears any stale value.
        Obj emptyBuilder = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 10 /* TYPE_NO_DATA */);
        return (Obj) vm.call(emptyBuilder, "build", "()" + COMP_DATA_TYPE);
      }
      String text = binding.text(comps);
      if (text == null || text.isEmpty()) {
        Obj emptyBuilder = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 2 /* TYPE_EMPTY */);
        return (Obj) vm.call(emptyBuilder, "build", "()" + COMP_DATA_TYPE);
      }
      String type = binding.type != null ? binding.type : "SHORT_TEXT";
      Obj ct = (Obj) vm.callStatic(COMP_TEXT_TYPE, "plainText", "(Ljava/lang/CharSequence;)" + COMP_TEXT_TYPE, text);
      if ("RANGED_VALUE".equals(type)) {
        Obj b = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 5 /* TYPE_RANGED_VALUE */);
        float val = binding.system == ArtWearComplications.SystemSource.BATTERY ? 100f : 0f;
        vm.call(b, "setRangedMinValue", "(F)Landroid/support/wearable/complications/ComplicationData$Builder;", Float.floatToRawIntBits(0f));
        vm.call(b, "setRangedMaxValue", "(F)Landroid/support/wearable/complications/ComplicationData$Builder;", Float.floatToRawIntBits(100f));
        vm.call(b, "setRangedValue", "(Ljava/lang/Float;)Landroid/support/wearable/complications/ComplicationData$Builder;", Float.valueOf(val));
        setSystemIcon(b, binding.system, type);
        vm.call(b, "setShortText", "(" + COMP_TEXT_TYPE + ")Landroid/support/wearable/complications/ComplicationData$Builder;", ct);
        return (Obj) vm.call(b, "build", "()" + COMP_DATA_TYPE);
      }
      if ("LONG_TEXT".equals(type)) {
        Obj b = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 4 /* TYPE_LONG_TEXT */);
        setSystemIcon(b, binding.system, type);
        vm.call(b, "setLongText", "(" + COMP_TEXT_TYPE + ")Landroid/support/wearable/complications/ComplicationData$Builder;", ct);
        return (Obj) vm.call(b, "build", "()" + COMP_DATA_TYPE);
      }
      if ("ICON".equals(type)) {
        Obj b = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 6 /* TYPE_ICON */);
        setSystemIcon(b, binding.system, type);
        vm.call(b, "setContentDescription", "(" + COMP_TEXT_TYPE + ")Landroid/support/wearable/complications/ComplicationData$Builder;", ct);
        return (Obj) vm.call(b, "build", "()" + COMP_DATA_TYPE);
      }
      Obj b = vm.construct("Landroid/support/wearable/complications/ComplicationData$Builder;", "(I)V", 3 /* TYPE_SHORT_TEXT */);
      setSystemIcon(b, binding.system, type);
      vm.call(b, "setShortText", "(" + COMP_TEXT_TYPE + ")Landroid/support/wearable/complications/ComplicationData$Builder;", ct);
      return (Obj) vm.call(b, "build", "()" + COMP_DATA_TYPE);
    } catch (RuntimeException e) {
      System.err.println("[apksim] complication data for the watch face failed: " + e);
      return null;
    }
  }

  /** The default engine's glyphs (WearSystemComplications), white on nothing: a watch face gives them its own colour. */
  private static String glyph(ArtWearComplications.SystemSource source) {
    return source == null ? null : switch (source) {
      case BATTERY -> "M15.67,4H14V2h-4v2H8.33C7.6,4 7,4.6 7,5.33v15.33C7,21.4 7.6,22 8.33,22h7.33c0.74,0 1.34,-0.6 1.34,-1.33V5.33C17,4.6 16.4,4 15.67,4z";
      case NOTIFICATIONS -> "M12,22c1.1,0 2,-0.9 2,-2h-4c0,1.1 0.89,2 2,2zM18,16v-5c0,-3.07 -1.64,-5.64 -4.5,-6.32V4c0,-0.83 -0.67,-1.5 -1.5,-1.5s-1.5,0.67 -1.5,1.5v0.68C7.63,5.36 6,7.92 6,11v5l-2,2v1h16v-1l-2,-2z";
      case HEART_RATE -> "M12,21.35l-1.45,-1.32C5.4,15.36 2,12.28 2,8.5 2,5.42 4.42,3 7.5,3c1.74,0 3.41,0.81 4.5,2.09C13.09,3.81 14.76,3 16.5,3 19.58,3 22,5.42 22,8.5c0,3.78 -3.4,6.86 -8.55,11.54L12,21.35z";
      case TIME -> "M11.99,2C6.47,2 2,6.48 2,12s4.47,10 9.99,10C17.52,22 22,17.52 22,12S17.52,2 11.99,2zM12,20c-4.42,0 -8,-3.58 -8,-8s3.58,-8 8,-8 8,3.58 8,8 -3.58,8 -8,8zM12.5,7H11v6l5.25,3.15 0.75,-1.23 -4.5,-2.67z";
      case DATE, DAY_OF_WEEK, DAY_AND_DATE -> "M20,3h-1V1h-2v2H7V1H5v2H4C2.9,3 2,3.9 2,5v16c0,1.1 0.9,2 2,2h16c1.1,0 2,-0.9 2,-2V5C22,3.9 21.1,3 20,3zM20,21H4V8h16V21z";
      case WORLD_CLOCK -> "M12,2a10,10 0 1,0 0,20a10,10 0 1,0 0,-20zM12,4a8,8 0 1,1 0,16a8,8 0 1,1 0,-16zM3,11h18v2h-18zM11,3h2v18h-2z";
      case STEPS -> null;
    };
  }

  /** As in the default engine, steps have no icon and a heart rate has one only without its text. */
  private void setSystemIcon(Obj builder, ArtWearComplications.SystemSource source, String type) {
    String path = glyph(source);
    if (path == null || source == ArtWearComplications.SystemSource.HEART_RATE && !type.equals("ICON")) return;
    BufferedImage image = new BufferedImage(48, 48, BufferedImage.TYPE_INT_ARGB);
    Graphics2D g = image.createGraphics();
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
    g.scale(2, 2);
    g.setColor(Color.WHITE);
    g.fill(VectorPath.parse(path));
    g.dispose();
    Obj config = (Obj) vm.callStatic("Landroid/graphics/Bitmap$Config;", "valueOf",
        "(Ljava/lang/String;)Landroid/graphics/Bitmap$Config;", "ARGB_8888");
    Obj bitmap = (Obj) vm.callStatic("Landroid/graphics/Bitmap;", "createBitmap",
        "([IIILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;", image.getRGB(0, 0, 48, 48, null, 0, 48), 48, 48, config);
    Obj icon = (Obj) vm.callStatic("Landroid/graphics/drawable/Icon;", "createWithBitmap",
        "(Landroid/graphics/Bitmap;)Landroid/graphics/drawable/Icon;", bitmap);
    vm.call(builder, "setIcon", "(Landroid/graphics/drawable/Icon;)Landroid/support/wearable/complications/ComplicationData$Builder;", icon);
  }

  private Obj buildUserStyleWireFormat() {
    return buildUserStyleWireFormat(styles);
  }

  private Obj buildUserStyleWireFormat(Map<String, String> map) {
    Obj guestMap = vm.construct("Ljava/util/LinkedHashMap;", "()V");
    for (var e : map.entrySet()) {
      byte[] val = e.getValue().getBytes(StandardCharsets.UTF_8);
      vm.call(guestMap, "put", "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", e.getKey(), val);
    }
    return vm.construct(USER_STYLE_WIRE_TYPE, "(Ljava/util/Map;)V", guestMap);
  }

  private void releaseInteractive(Obj face) {
    if (face == null) return;
    try {
      vm.call(face, "release", "()V");
    } catch (RuntimeException ignored) {}
  }

  private static BufferedImage copyImage(BufferedImage src) {
    BufferedImage out = new BufferedImage(src.getWidth(), src.getHeight(), BufferedImage.TYPE_INT_ARGB_PRE);
    Graphics2D g = out.createGraphics();
    try {
      g.drawImage(src, 0, 0, null);
    } finally {
      g.dispose();
    }
    return out;
  }

  private String showWffApk(String apkArg) {
    Path src = Path.of(apkArg).toAbsolutePath();
    if (!Files.isRegularFile(src)) return "error: watch face APK not found: " + apkArg;
    dropCurrent();
    // 1. Plugin runtime takes priority when installed and claiming the APK.
    if (ArtWearTiles.PluginWearBridge.showFace(fw, src)) {
      pickedWffApk = src;
      pluginHandled = true;
      visible = true;
      if (fw.launcher.enabled() && fw.launcher.watch() && !fw.behind.locked) {
        if (!fw.behind.away) fw.behind.leave(true);
        fw.launcher.show(ArtLauncher.FACE);
      }
      return "ok";
    }
    // 2. Copy WFF APK into data slot (<filesDir>/watch-faces/<pkg>-<sha256>.apk) and parse watchface.xml.
    try {
      WffSpec parsed = parseWffApk(src);
      Path copied = copyIntoSlot(src, parsed.pkg);
      pickedWffApk = copied;
      wffSpec = parsed;
      visible = true;
      // Wire default system complications declared by WFF slots
      for (WffSlot s : parsed.slots) {
        if (s.defaultSystem != null) {
          ArtWearComplications.SystemSource sys = ArtWearComplications.SystemSource.find(s.defaultSystem);
          if (sys != null) slots.put(s.id, new SlotBinding(sys.word(), sys.types.get(0), sys, null));
        }
      }
      if (fw.launcher.enabled() && fw.launcher.watch() && !fw.behind.locked) {
        if (!fw.behind.away) fw.behind.leave(true);
        fw.launcher.show(ArtLauncher.FACE);
      }
      fw.dirty = true;
      return "ok " + parsed.pkg;
    } catch (Exception e) {
      return "error: invalid Watch Face Format APK: " + e.getMessage();
    }
  }

  private Path copyIntoSlot(Path src, String pkg) throws Exception {
    byte[] bytes = Files.readAllBytes(src);
    byte[] digest = MessageDigest.getInstance("SHA-256").digest(bytes);
    String sha = HexFormat.of().formatHex(digest).substring(0, 16);
    Path dir = Path.of(System.getProperty("java.io.tmpdir"), "apksim-watch-faces");
    try {
      Files.createDirectories(dir);
      try (var stream = Files.list(dir)) {
        for (Path old : stream.toList()) {
          if (old.getFileName().toString().startsWith(pkg + "-")) Files.deleteIfExists(old);
        }
      }
      Path dest = dir.resolve(pkg + "-" + sha + ".apk");
      Files.write(dest, bytes);
      return dest;
    } catch (IOException sandboxed) {
      return src;
    }
  }

  private static WffSpec parseWffApk(Path apkPath) throws Exception {
    try (ZipFile zip = new ZipFile(apkPath.toFile())) {
      ZipEntry manifestEntry = zip.getEntry("AndroidManifest.xml");
      if (manifestEntry == null) throw new IOException("missing AndroidManifest.xml");
      byte[] manifestBytes = zip.getInputStream(manifestEntry).readAllBytes();
      ArtManifest manifest = new ArtManifest(manifestBytes);
      String pkg = manifest.packageName();

      ZipEntry xmlEntry = zip.getEntry("res/raw/watchface.xml");
      if (xmlEntry == null) {
        var en = zip.entries();
        while (en.hasMoreElements()) {
          ZipEntry candidate = en.nextElement();
          if (candidate.getName().startsWith("res/raw/") && candidate.getName().endsWith(".xml")) {
            xmlEntry = candidate;
            break;
          }
        }
      }
      if (xmlEntry == null) throw new IOException("missing res/raw/watchface.xml");
      byte[] xmlBytes = zip.getInputStream(xmlEntry).readAllBytes();

      DocumentBuilderFactory dbf = DocumentBuilderFactory.newInstance();
      dbf.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
      Document doc = dbf.newDocumentBuilder().parse(new ByteArrayInputStream(xmlBytes));
      Element root = doc.getDocumentElement();
      int w = intAttr(root, "width", 450);
      int h = intAttr(root, "height", 450);
      Color bg = Color.BLACK;
      NodeList scenes = doc.getElementsByTagName("Scene");
      if (scenes.getLength() > 0 && scenes.item(0) instanceof Element sc) {
        String bgStr = sc.getAttribute("backgroundColor");
        if (bgStr != null && !bgStr.isEmpty()) bg = parseColor(bgStr, Color.BLACK);
      }
      boolean hasDigital = doc.getElementsByTagName("DigitalClock").getLength() > 0;
      WffSpec spec = new WffSpec(pkg, w, h, bg, hasDigital);

      NodeList listConfigs = doc.getElementsByTagName("ListConfiguration");
      for (int i = 0; i < listConfigs.getLength(); i++) {
        if (!(listConfigs.item(i) instanceof Element lc)) continue;
        String id = lc.getAttribute("id");
        List<String> opts = new ArrayList<>();
        NodeList children = lc.getElementsByTagName("ListOption");
        for (int j = 0; j < children.getLength(); j++) {
          if (children.item(j) instanceof Element opt) opts.add(opt.getAttribute("id"));
        }
        if (!id.isEmpty()) spec.configOptions.put(id, opts);
      }

      NodeList compSlots = doc.getElementsByTagName("ComplicationSlot");
      for (int i = 0; i < compSlots.getLength(); i++) {
        if (!(compSlots.item(i) instanceof Element cs)) continue;
        String id = cs.getAttribute("slotId");
        int sx = intAttr(cs, "x", 0), sy = intAttr(cs, "y", 0), sw = intAttr(cs, "width", 120), sh = intAttr(cs, "height", 60);
        String defSys = null;
        NodeList dp = cs.getElementsByTagName("DefaultProviderPolicy");
        if (dp.getLength() > 0 && dp.item(0) instanceof Element dpe) {
          String sysName = dpe.getAttribute("defaultSystemProvider");
          if (sysName != null && !sysName.isEmpty()) defSys = sysName.toLowerCase(Locale.ROOT).replace('_', '-');
        }
        spec.slots.add(new WffSlot(id.isEmpty() ? String.valueOf(i) : id, sx, sy, sw, sh, defSys));
      }

      NodeList partTexts = doc.getElementsByTagName("PartText");
      for (int i = 0; i < partTexts.getLength(); i++) {
        if (!(partTexts.item(i) instanceof Element pt)) continue;
        int tx = intAttr(pt, "x", 0), ty = intAttr(pt, "y", 0), tw = intAttr(pt, "width", w), th = intAttr(pt, "height", 40);
        String text = pt.getTextContent() == null ? "" : pt.getTextContent().trim();
        spec.texts.add(new WffPartText(tx, ty, tw, th, text, "#FFFFFF"));
      }

      NodeList partDraws = doc.getElementsByTagName("PartDraw");
      for (int i = 0; i < partDraws.getLength(); i++) {
        if (!(partDraws.item(i) instanceof Element pd)) continue;
        int rx = intAttr(pd, "x", 0), ry = intAttr(pd, "y", 0), rw = intAttr(pd, "width", 40), rh = intAttr(pd, "height", 40);
        String color = "#FFFFFF";
        NodeList fills = pd.getElementsByTagName("Fill");
        if (fills.getLength() > 0 && fills.item(0) instanceof Element f && !f.getAttribute("color").isEmpty()) {
          color = f.getAttribute("color");
        }
        spec.rects.add(new WffPartRect(rx, ry, rw, rh, color));
      }
      return spec;
    }
  }

  private static int intAttr(Element el, String name, int def) {
    String v = el.getAttribute(name);
    if (v == null || v.isEmpty()) return def;
    try { return Math.round(Float.parseFloat(v)); } catch (NumberFormatException e) { return def; }
  }

  private static Color parseColor(String hex, Color fallback) {
    try {
      String s = hex.startsWith("#") ? hex.substring(1) : hex;
      if (s.length() == 6) return new Color(Integer.parseInt(s, 16));
      if (s.length() == 8) return new Color((int) Long.parseLong(s, 16), true);
    } catch (NumberFormatException ignored) {}
    return fallback;
  }

  private String setSlot(String slotId, String source, String type) {
    ArtWearComplications comps = ArtWearComplications.of(vm);
    SlotBinding prev = slots.remove(slotId);
    if (prev != null) prev.end();
    ArtWearComplications.SystemSource sys = ArtWearComplications.SystemSource.find(source);
    if (sys != null) {
      String chosenType = type == null ? sys.types.get(0) : type.toUpperCase(Locale.ROOT);
      if (!sys.types.contains(chosenType)) {
        return "error: " + source + " has no " + chosenType + "; it has " + String.join(", ", sys.types);
      }
      slots.put(slotId, new SlotBinding(source, chosenType, sys, null));
      lastSystemValues.put(slotId, comps.systemValue(sys, chosenType));
      pushComplicationData();
      scheduleSystemComplicationRefresh(generation);
      fw.dirty = true;
      return "ok " + slotId + "=" + source + " " + chosenType;
    }
    try {
      Info info = comps.findSource(source);
      String chosenType = comps.pickType(info, type);
      ArtWearComplications.Active act = comps.activate(info, chosenType, () -> {
        pushComplicationData();
        fw.dirty = true;
      });
      slots.put(slotId, new SlotBinding(source, chosenType, null, act));
      lastSystemValues.remove(slotId);
      // Immediately clear any previous slot value while the new provider answers.
      pushComplicationData();
      fw.dirty = true;
      return "ok " + slotId + "=" + source + " " + chosenType;
    } catch (IllegalArgumentException e) {
      return "error: " + e.getMessage();
    }
  }

  private void unbindService() {
    generation++;
    systemRefreshGen = -1;
    Obj prevFace = interactiveFace;
    interactiveFace = null;
    if (prevFace != null) {
      calls.execute(() -> releaseInteractive(prevFace));
    }
    if (wallpaperEngine != null) {
      try {
        vm.call(wallpaperEngine, "detachFromSurface", "()V");
      } catch (RuntimeException ignored) {}
      wallpaperEngine = null;
    }
    if (serviceListener != null) {
      Services.of(vm).unbind(serviceListener);
      serviceListener = null;
    }
    if (controlListener != null) {
      Services.of(vm).unbind(controlListener);
      controlListener = null;
    }
    faceSurface = null;
    canvasFrame = null;
    wallpaperBinder = null;
    bound = false;
  }

  private void dropCurrent() {
    if (pluginHandled) {
      ArtWearTiles.PluginWearBridge.wearAction(fw, "remove", "");
      pluginHandled = false;
    }
    unbindService();
    for (SlotBinding sb : slots.values()) sb.end();
    slots.clear();
    lastSystemValues.clear();
    styles.clear();
    styleVersion++;
    pickedService = null;
    pickedWffApk = null;
    wffSpec = null;
    visible = false;
    ambient = false;
    burnIn = false;
    lowBit = false;
    controlError = null;
  }

  /** Renders the picked watch face (plugin, live canvas, or WFF XML) onto a {@link BufferedImage}, or null for default clock. */
  BufferedImage renderBackground(int w, int h) {
    if (!hasPicked()) return null;
    if (pluginHandled) {
      BufferedImage img = ArtWearTiles.PluginWearBridge.renderWear(fw, w, h);
      if (img != null) return img;
    }
    BufferedImage live = canvasFrame;
    if (live != null) {
      BufferedImage out = Scratch.image(w, h);
      Graphics2D g = out.createGraphics();
      try {
        g.drawImage(live, 0, 0, w, h, null);
      } finally {
        g.dispose();
      }
      return out;
    }
    if (wffSpec != null) {
      BufferedImage img = Scratch.image(w, h);
      Graphics2D g = img.createGraphics();
      try {
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
        g.setColor(ambient ? Color.BLACK : wffSpec.background);
        g.fillRect(0, 0, w, h);
        double sx = (double) w / Math.max(1, wffSpec.width);
        double sy = (double) h / Math.max(1, wffSpec.height);
        for (WffPartRect r : wffSpec.rects) {
          g.setColor(ambient ? Color.DARK_GRAY : parseColor(r.color, Color.WHITE));
          g.fillRect((int) Math.round(r.x * sx), (int) Math.round(r.y * sy),
              (int) Math.round(r.w * sx), (int) Math.round(r.h * sy));
        }
        g.setColor(ambient ? Color.LIGHT_GRAY : Color.WHITE);
        if (wffSpec.hasDigitalClock) {
          SimpleDateFormat fmt = new SimpleDateFormat("h:mm", vm.resources.locale());
          fmt.setTimeZone(TimeZone.getDefault());
          String now = fmt.format(new Date(vm.currentTimeMillis()));
          g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, Math.max(24, Math.round(42 * fw.dpi / 160f))));
          FontMetrics fm = g.getFontMetrics();
          g.drawString(now, (w - fm.stringWidth(now)) / 2, h / 2);
        }
        for (WffPartText pt : wffSpec.texts) {
          if (pt.text.isEmpty()) continue;
          g.setFont(new Font(Font.SANS_SERIF, Font.PLAIN, Math.max(12, Math.round(14 * fw.dpi / 160f))));
          g.drawString(pt.text, (int) Math.round(pt.x * sx), (int) Math.round((pt.y + pt.h / 2) * sy));
        }
        ArtWearComplications comps = ArtWearComplications.of(vm);
        for (WffSlot s : wffSpec.slots) {
          SlotBinding b = slots.get(s.id);
          if (b == null) continue;
          String val = b.text(comps);
          if (val.isEmpty()) continue;
          int bx = (int) Math.round(s.x * sx), by = (int) Math.round(s.y * sy);
          int bw = Math.max(40, (int) Math.round(s.w * sx)), bh = Math.max(24, (int) Math.round(s.h * sy));
          g.setColor(new Color(0x33FFFFFF, true));
          g.fill(new RoundRectangle2D.Float(bx, by, bw, bh, bh / 2f, bh / 2f));
          g.setColor(Color.WHITE);
          g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, Math.max(11, Math.round(12 * fw.dpi / 160f))));
          FontMetrics fm = g.getFontMetrics();
          g.drawString(val, bx + (bw - fm.stringWidth(val)) / 2, by + (bh + fm.getAscent() - fm.getDescent()) / 2);
        }
      } finally {
        g.dispose();
      }
      return img;
    }
    return null;
  }

  /** Summary of complication slot values for accessibility nodes on the face. */
  List<String> slotSummaries() {
    List<String> out = new ArrayList<>();
    ArtWearComplications comps = ArtWearComplications.of(vm);
    slots.forEach((id, b) -> {
      String t = b.text(comps);
      if (!t.isEmpty()) out.add(id + ": " + t);
    });
    return out;
  }

  String status() {
    if (!hasPicked()) return "clock";
    if (pluginHandled) {
      String s = ArtWearTiles.PluginWearBridge.wearAction(fw, "status", "");
      if (s != null && !s.isEmpty()) return s;
    }
    StringBuilder sb = new StringBuilder();
    if (pickedWffApk != null) {
      sb.append(wffSpec != null ? wffSpec.pkg : pickedWffApk.getFileName().toString()).append(" wff");
    } else {
      sb.append(shortName(pickedService));
      if (interactiveFace != null && canvasFrame != null) sb.append(" canvas");
      else if (bound) sb.append(visible ? " visible" : " bound");
      else sb.append(" not loaded (launcher face)");
      if (controlError != null) sb.append(" error=").append(controlError);
    }
    if (ambient) {
      sb.append(" ambient");
      if (burnIn) sb.append(" burnin");
      if (lowBit) sb.append(" lowbit");
    }
    if (!styles.isEmpty()) {
      sb.append(" style=");
      boolean first = true;
      for (var e : styles.entrySet()) {
        if (!first) sb.append(',');
        first = false;
        sb.append(e.getKey()).append('=').append(e.getValue());
      }
    }
    if (!slots.isEmpty()) {
      ArtWearComplications comps = ArtWearComplications.of(vm);
      sb.append(" slots=");
      boolean first = true;
      for (var e : slots.entrySet()) {
        if (!first) sb.append(',');
        first = false;
        sb.append(e.getKey()).append(':').append(e.getValue().source).append('(').append(e.getValue().text(comps)).append(')');
      }
    }
    return sb.toString();
  }

  private String resolve(List<String> all, String asked) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    String norm = asked.startsWith(pkg + "/") ? asked.substring(pkg.length() + 1) : asked;
    if (norm.startsWith(".") && !pkg.isEmpty()) norm = pkg + norm;
    for (String c : all) if (c.equals(norm) || c.endsWith("." + norm) || shortName(c).equals(asked)) return c;
    return null;
  }

  private String shortName(String name) {
    String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
    if (!pkg.isEmpty() && name.startsWith(pkg + ".")) return name.substring(pkg.length());
    int dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1) : name;
  }
}
