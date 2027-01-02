package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.art.Vm.Obj;
import java.awt.Color;
import java.awt.Font;
import java.awt.FontMetrics;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * Native Glance Wear widget host and Remote Compose document player in ART (without an external plugin).
 * Speaks {@code IWearWidgetProvider} / {@code IWearWidgetCallback} / {@code IWearWidgetUpdateRequester} /
 * {@code IExecutionCallback} directly to the guest {@code GlanceWearWidgetService}, inflates the returned
 * Remote Compose document via {@code RemoteComposeBuffer}, rejects disallowed profile operations such as
 * {@code DrawTextOnCircle}, renders the container background and text (with document colors) onto the watch
 * canvas, and dispatches {@code SendPendingIntent} click actions on both text nodes and clickable containers.
 *
 * <p>Limitation: text lines are laid out as equal-height centered rows inside the container bounds rather than
 * running full Remote Compose constraint layout; complex draw/layout documents still use the plugin renderer
 * when installed.
 */
final class ArtWearWidgets {
  static final String ACTION_WIDGET = "androidx.glance.wear.action.BIND_WIDGET_PROVIDER";
  static final String ACTION_WIDGET_UPDATER = "androidx.glance.wear.action.BIND_UPDATE_REQUESTER";

  private static final String DESC_CALLBACK = "androidx.glance.wear.parcel.IWearWidgetCallback";
  private static final String DESC_EXEC_CB = "androidx.glance.wear.parcel.IExecutionCallback";
  private static final String DESC_UPDATER = "androidx.glance.wear.parcel.IWearWidgetUpdateRequester";

  private static final String I_PROVIDER_STUB = "Landroidx/glance/wear/parcel/IWearWidgetProvider$Stub;";
  private static final String I_PROVIDER = "Landroidx/glance/wear/parcel/IWearWidgetProvider;";
  private static final String I_CALLBACK_STUB = "Landroidx/glance/wear/parcel/IWearWidgetCallback$Stub;";
  private static final String I_CALLBACK = "Landroidx/glance/wear/parcel/IWearWidgetCallback;";
  private static final String I_EXEC_STUB = "Landroidx/glance/wear/parcel/IExecutionCallback$Stub;";
  private static final String I_EXEC = "Landroidx/glance/wear/parcel/IExecutionCallback;";
  private static final String PARCEL_REQ = "Landroidx/glance/wear/parcel/WearWidgetRequestParcel;";
  private static final String PARCEL_HANDLE = "Landroidx/glance/wear/parcel/ActiveWearWidgetHandleParcel;";
  private static final String PARCEL_RAW = "Landroidx/glance/wear/parcel/WearWidgetRawContentParcel;";
  private static final String PARCEL_UPDATE_REQ = "Landroidx/glance/wear/parcel/WearWidgetUpdateRequestParcel;";
  private static final String CORE_PARAMS = "Landroidx/glance/wear/core/WearWidgetParams;";
  private static final String CORE_HANDLE = "Landroidx/glance/wear/core/ActiveWearWidgetHandle;";
  private static final String CORE_INSTANCE_ID = "Landroidx/glance/wear/core/WidgetInstanceId;";
  private static final String CORE_RENDERER_VER = "Landroidx/glance/wear/core/RendererVersion;";
  private static final String CORE_RENDERER_COMP = "Landroidx/glance/wear/core/RendererVersion$Companion;";
  private static final String CORE_RAW = "Landroidx/glance/wear/core/WearWidgetRawContent;";
  private static final String CORE_RAW_COMP = "Landroidx/glance/wear/core/WearWidgetRawContent$Companion;";
  private static final String CORE_UPDATE_REQ = "Landroidx/glance/wear/core/WearWidgetUpdateRequest;";
  private static final String CORE_UPDATE_REQ_COMP = "Landroidx/glance/wear/core/WearWidgetUpdateRequest$Companion;";
  private static final String CORE_PROVIDER_INFO = "Landroidx/glance/wear/core/WearWidgetProviderInfo;";
  private static final String CORE_PROVIDER_INFO_COMP = "Landroidx/glance/wear/core/WearWidgetProviderInfo$Companion;";

  private static final String RC_BUFFER = "Landroidx/compose/remote/core/RemoteComposeBuffer;";
  private static final String RC_TEXT_DATA = "Landroidx/compose/remote/core/operations/TextData;";
  private static final String RC_INT_CONST = "Landroidx/compose/remote/core/types/IntegerConstant;";
  private static final String RC_COLOR_CONST = "Landroidx/compose/remote/core/operations/ColorConstant;";
  private static final String RC_WIDTH_MOD = "Landroidx/compose/remote/core/operations/layout/modifiers/WidthModifierOperation;";
  private static final String RC_HEIGHT_MOD = "Landroidx/compose/remote/core/operations/layout/modifiers/HeightModifierOperation;";
  private static final String RC_BG_MOD = "Landroidx/compose/remote/core/operations/layout/modifiers/BackgroundModifierOperation;";
  private static final String RC_CLICK_MOD = "Landroidx/compose/remote/core/operations/layout/ClickModifierOperation;";
  private static final String RC_HOST_ACTION = "Landroidx/compose/remote/core/operations/layout/modifiers/HostNamedActionOperation;";
  private static final String RC_TEXT_LAYOUT = "Landroidx/compose/remote/core/operations/layout/managers/TextLayout;";
  private static final String RC_CORE_TEXT = "Landroidx/compose/remote/core/operations/layout/managers/CoreText;";
  private static final String RC_TEXT_STYLE = "Landroidx/compose/remote/core/operations/layout/managers/TextStyle;";
  private static final String RC_CONTAINER_END = "Landroidx/compose/remote/core/operations/layout/ContainerEnd;";
  private static final String RC_DRAW_TEXT_CIRCLE = "Landroidx/compose/remote/core/operations/DrawTextOnCircle;";
  private static final Color DEFAULT_BG = new Color(0x202124);

  private static final int TX_INTERFACE_VERSION = 16777215;
  private static final int TX_CB_UPDATE_CONTENT = 1;
  private static final int TX_UPDATER_API_VERSION = 1;
  private static final int TX_UPDATER_REQUEST_UPDATE = 2;
  private static final int TX_EXEC_ON_SUCCESS = 1;
  private static final int TX_EXEC_ON_ERROR = 2;

  private static final float PADDING_DP = 8f;
  private static final float CORNER_DP = 26f;
  private static final float BELOW = 0.1736f;
  private static final long ANSWER_TIMEOUT_MS = 10_000;

  private final Framework fw;
  private final Vm vm;
  private final ThreadPoolExecutor calls = new ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS,
      new LinkedBlockingQueue<>(), r -> {
        Thread t = new Thread(r, "apksim-wear-widget");
        t.setDaemon(true);
        return t;
      });
  private Obj updaterBinder;
  private ActiveWidget current;

  ArtWearWidgets(Framework fw) {
    this.fw = fw;
    this.vm = fw.vm;
    calls.allowCoreThreadTimeOut(true);
  }

  static ArtWearWidgets of(Vm vm) {
    return vm.state(ArtWearWidgets.class, v -> new ArtWearWidgets(v.framework));
  }

  /** Syncs the active widget/tile instances into guest {@code com.google.wear.services.tiles.TilesManager}. */
  void syncTilesManager(Map<String, Integer> activeIds, Map<String, Integer> containers) {
    try {
      String pkg = fw.manifest == null ? "" : fw.manifest.packageName();
      Obj list = vm.construct("Ljava/util/ArrayList;", "()V");
      for (var entry : activeIds.entrySet()) {
        Obj comp = vm.construct("Landroid/content/ComponentName;", "(Ljava/lang/String;Ljava/lang/String;)V", pkg, entry.getKey());
        int container = containers.getOrDefault(entry.getKey(), 0);
        Obj tp = vm.construct("Lcom/google/wear/services/tiles/TileProvider;", "(Landroid/content/ComponentName;I)V", comp, container);
        Obj ti = vm.construct("Lcom/google/wear/services/tiles/TileInstance;", "(ILcom/google/wear/services/tiles/TileProvider;)V",
            entry.getValue(), tp);
        vm.call(list, "add", "(Ljava/lang/Object;)Z", ti);
      }
      vm.callStatic("Lcom/google/wear/services/tiles/TilesManager;", "setActive", "(Ljava/util/List;)V", list);
    } catch (RuntimeException ignored) {}
  }

  Obj updaterBinder() {
    if (updaterBinder != null) return updaterBinder;
    updaterBinder = Binders.host(vm, DESC_UPDATER, (code, data, reply, flags) -> {
      if (code == TX_UPDATER_API_VERSION || code == TX_INTERFACE_VERSION) {
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_UPDATER);
        if (reply != null) {
          vm.call(reply, "writeNoException", "()V");
          vm.call(reply, "writeInt", "(I)V", 1);
        }
        return true;
      }
      if (code == TX_UPDATER_REQUEST_UPDATE) {
        vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_UPDATER);
        Obj reqParcel = readParcelable(data, PARCEL_UPDATE_REQ);
        Obj rawParcel = readParcelable(data, PARCEL_RAW);
        Obj doneBinder = (Obj) vm.call(data, "readStrongBinder", "()Landroid/os/IBinder;");
        if (reply != null) vm.call(reply, "writeNoException", "()V");
        try {
          int targetId = -1;
          if (reqParcel != null) {
            Obj comp = staticObj(CORE_UPDATE_REQ, "Companion");
            Obj req = (Obj) vm.call(comp, "fromParcel", "(" + PARCEL_UPDATE_REQ + ")" + CORE_UPDATE_REQ, reqParcel);
            Obj instId = (Obj) vm.call(req, "getInstanceId", "()" + CORE_INSTANCE_ID);
            targetId = (int) vm.call(instId, "getId", "()I");
          }
          byte[] rcBytes = null;
          Obj extras = null;
          if (rawParcel != null) {
            Obj comp = staticObj(CORE_RAW, "Companion");
            Obj raw = (Obj) vm.call(comp, "fromParcel", "(" + PARCEL_RAW + ")" + CORE_RAW, rawParcel);
            rcBytes = (byte[]) vm.call(raw, "getRcDocument", "()[B");
            extras = (Obj) vm.call(raw, "getExtras", "()Landroid/os/Bundle;");
          }
          int finalId = targetId;
          byte[] finalRc = rcBytes;
          Obj finalExtras = extras;
          fw.loopers.postMain(() -> {
            ActiveWidget w = current;
            if (w != null && !w.closed && (finalId < 0 || w.id == finalId)) {
              w.onContent(finalRc, finalExtras);
            }
          });
        } catch (RuntimeException ignored) {}
        if (doneBinder != null) {
          sendExecSuccess(doneBinder);
        }
        return true;
      }
      return false;
    });
    return updaterBinder;
  }

  private void sendExecSuccess(Obj doneBinder) {
    Obj out = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    Obj rep = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    try {
      vm.call(out, "writeInterfaceToken", "(Ljava/lang/String;)V", DESC_EXEC_CB);
      vm.call(doneBinder, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", TX_EXEC_ON_SUCCESS, out, rep, 0);
    } catch (RuntimeException ignored) {
    } finally {
      vm.call(out, "recycle", "()V");
      vm.call(rep, "recycle", "()V");
    }
  }

  private Obj readParcelable(Obj parcel, String type) {
    if ((int) vm.call(parcel, "readInt", "()I") == 0) return null;
    Obj creator = staticObj(type, "CREATOR");
    if (creator == null) return null;
    return (Obj) vm.call(creator, "createFromParcel", "(" + Parcels.TYPE + ")Ljava/lang/Object;", parcel);
  }

  private Object staticValue(String type, String name) {
    DexClass cls = vm.definition(type);
    return cls != null ? cls.staticValue(name) : null;
  }

  private Obj staticObj(String type, String name) {
    Object v = staticValue(type, name);
    return v instanceof Obj o ? o : null;
  }

  private static final class WidgetLine {
    final String text;
    String pendingIntentKey;
    final Color textColor;
    int x1, y1, x2, y2;

    WidgetLine(String text, String pendingIntentKey, Color textColor) {
      this.text = text;
      this.pendingIntentKey = pendingIntentKey;
      this.textColor = textColor != null ? textColor : Color.WHITE;
    }
  }

  private static final class ComponentFrame {
    final String type;
    final int lineIdx;
    final int firstChildLine;
    String pendingIntentKey;
    boolean fillsWidth, fillsHeight;

    ComponentFrame(String type, int lineIdx, int firstChildLine) {
      this.type = type;
      this.lineIdx = lineIdx;
      this.firstChildLine = firstChildLine;
    }
  }

  ActiveWidget open(String serviceName, int id, int requestedContainer, boolean newlyAdded) {
    ActiveWidget w = new ActiveWidget(serviceName, id, requestedContainer, newlyAdded);
    current = w;
    w.start();
    return w;
  }

  final class ActiveWidget {
    final String serviceName;
    final int id;
    int container;
    private final boolean newlyAdded;
    private Obj provider;
    private boolean bound, closed, waiting;
    private int requests, answers;
    private String error;
    private Color bgColor = DEFAULT_BG;
    private String containerPendingIntentKey;
    private Obj pendingIntentsBundle;
    private final List<WidgetLine> lines = new ArrayList<>();
    private final Services.Listener listener;

    ActiveWidget(String serviceName, int id, int requestedContainer, boolean newlyAdded) {
      this.serviceName = serviceName;
      this.id = id;
      this.container = requestedContainer;
      this.newlyAdded = newlyAdded;
      this.listener = (what, binder) -> {
        if (closed) return;
        if (what == Services.CONNECTED && binder instanceof Obj b) {
          provider = (Obj) vm.callStatic(I_PROVIDER_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_PROVIDER, b);
          if (newlyAdded) sendAdded();
          requestContent();
        } else if (what == Services.NULL) {
          fail("its onBind returned null");
        } else {
          provider = null;
        }
      };
    }

    int resolvedContainer() { return container < 0 ? 1 : container; }

    boolean hasRenderedContent() { return error == null && (!lines.isEmpty() || containerPendingIntentKey != null); }

    void start() {
      if (container < 0) {
        try {
          Obj comp = vm.construct("Landroid/content/ComponentName;", "(Ljava/lang/String;Ljava/lang/String;)V",
              fw.manifest.packageName(), serviceName);
          Obj infoComp = staticObj(CORE_PROVIDER_INFO, "Companion");
          Obj info = (Obj) vm.call(infoComp, "parseFromService",
              "(Landroid/content/Context;Landroid/content/ComponentName;)" + CORE_PROVIDER_INFO, fw.app, comp);
          container = (int) vm.call(info, "getPreferredContainerType", "()I");
        } catch (RuntimeException e) {
          container = 1;
          fail("its metadata names no container (one can be given: large, small or tile): " + e.getMessage());
          return;
        }
      }
      waiting = true;
      error = null;
      Obj intent = vm.allocate(Intents.TYPE);
      vm.call(intent, "<init>", "(Ljava/lang/String;)V", ACTION_WIDGET);
      Intents.of(intent).component = new Component(fw.manifest.packageName(), serviceName);
      bound = Services.of(vm).bindLocal(intent, listener, 1, null);
      if (!bound) fail("it could not be bound");
      else scheduleTimeout();
    }

    private void scheduleTimeout() {
      int req = requests;
      fw.loopers.postMain(() -> {
        if (!closed && waiting && requests == req) {
          fail("no answer to the widget request in " + (ANSWER_TIMEOUT_MS / 1000) + " s");
        }
      }, ANSWER_TIMEOUT_MS);
    }

    private float screenDp() {
      return fw.width / (fw.dpi / 160f);
    }

    private boolean isLargeScreen() {
      return screenDp() >= 225f;
    }

    private float[] sizeDp() {
      float screen = screenDp();
      if (container == 0 /* CONTAINER_TYPE_TILE_COMPAT */) {
        return new float[] {
            screen * 0.8f - 2 * PADDING_DP,
            screen * (1f - BELOW) - (isLargeScreen() ? 57.5f : 53.5f) - 2 * PADDING_DP
        };
      }
      return new float[] {
          screen * 0.896f - 2 * PADDING_DP,
          container == 2 /* SMALL */ ? 72f : isLargeScreen() ? 112f : 96f
      };
    }

    private Obj makeInstanceId() {
      Object nsObj = staticValue(CORE_INSTANCE_ID, "WIDGET_CAROUSEL_NAMESPACE");
      String ns = nsObj != null ? String.valueOf(Vm.ref(nsObj)) : "carousel";
      return vm.construct(CORE_INSTANCE_ID, "(Ljava/lang/String;I)V", ns, id);
    }

    private Obj makeHandleParcel() {
      Obj comp = vm.construct("Landroid/content/ComponentName;", "(Ljava/lang/String;Ljava/lang/String;)V",
          fw.manifest.packageName(), serviceName);
      Obj handle = vm.construct(CORE_HANDLE, "(Landroid/content/ComponentName;" + CORE_INSTANCE_ID + "I)V",
          comp, makeInstanceId(), container);
      return (Obj) vm.call(handle, "toParcel", "()" + PARCEL_HANDLE);
    }

    private Obj makeExecCallback(Runnable onDone) {
      Obj host = Binders.host(vm, DESC_EXEC_CB, (code, data, reply, flags) -> {
        if (code == TX_INTERFACE_VERSION) {
          vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_EXEC_CB);
          if (reply != null) {
            vm.call(reply, "writeNoException", "()V");
            vm.call(reply, "writeInt", "(I)V", 1);
          }
          return true;
        }
        if (code == TX_EXEC_ON_SUCCESS || code == TX_EXEC_ON_ERROR) {
          vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_EXEC_CB);
          if (reply != null) vm.call(reply, "writeNoException", "()V");
          if (onDone != null) fw.loopers.postMain(onDone);
          return true;
        }
        return false;
      });
      return (Obj) vm.callStatic(I_EXEC_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_EXEC, host);
    }

    private void sendAdded() {
      Obj p = provider;
      if (p == null) return;
      Obj handleParcel = makeHandleParcel();
      Obj cb = makeExecCallback(null);
      calls.execute(() -> {
        if (closed) return;
        try {
          vm.call(p, "onAdded", "(" + PARCEL_HANDLE + I_EXEC + ")V", handleParcel, cb);
        } catch (RuntimeException ignored) {}
      });
    }

    void refresh() {
      if (!closed && provider != null) requestContent();
    }

    private void requestContent() {
      Obj p = provider;
      if (p == null) return;
      waiting = true;
      error = null;
      requests++;
      scheduleTimeout();
      float[] sz = sizeDp();
      Obj rvComp = staticObj(CORE_RENDERER_VER, "Companion");
      Obj rv = (Obj) vm.call(rvComp, "getSAFE_FALLBACK_VERSION", "()" + CORE_RENDERER_VER);
      Obj params = vm.construct(CORE_PARAMS, "(" + CORE_INSTANCE_ID + "IFFFFF" + CORE_RENDERER_VER + ")V",
          makeInstanceId(), container,
          Float.floatToRawIntBits(sz[0]), Float.floatToRawIntBits(sz[1]),
          Float.floatToRawIntBits(PADDING_DP), Float.floatToRawIntBits(PADDING_DP),
          Float.floatToRawIntBits(CORNER_DP), rv);
      Obj reqParcel = (Obj) vm.call(params, "toParcel", "()" + PARCEL_REQ);
      Obj cbHost = Binders.host(vm, DESC_CALLBACK, (code, data, reply, flags) -> {
        if (code == TX_INTERFACE_VERSION) {
          vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_CALLBACK);
          if (reply != null) {
            vm.call(reply, "writeNoException", "()V");
            vm.call(reply, "writeInt", "(I)V", 1);
          }
          return true;
        }
        if (code == TX_CB_UPDATE_CONTENT) {
          vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", DESC_CALLBACK);
          Obj rawParcel = readParcelable(data, PARCEL_RAW);
          if (reply != null) vm.call(reply, "writeNoException", "()V");
          byte[] rcBytes = null;
          Obj extras = null;
          if (rawParcel != null) {
            Obj rawComp = staticObj(CORE_RAW, "Companion");
            Obj raw = (Obj) vm.call(rawComp, "fromParcel", "(" + PARCEL_RAW + ")" + CORE_RAW, rawParcel);
            rcBytes = (byte[]) vm.call(raw, "getRcDocument", "()[B");
            extras = (Obj) vm.call(raw, "getExtras", "()Landroid/os/Bundle;");
          }
          byte[] finalRc = rcBytes;
          Obj finalExtras = extras;
          fw.loopers.postMain(() -> onContent(finalRc, finalExtras));
          return true;
        }
        return false;
      });
      Obj cb = (Obj) vm.callStatic(I_CALLBACK_STUB, "asInterface", "(Landroid/os/IBinder;)" + I_CALLBACK, cbHost);
      calls.execute(() -> {
        if (closed) return;
        try {
          vm.call(p, "onWidgetRequest", "(" + PARCEL_REQ + I_CALLBACK + ")V", reqParcel, cb);
        } catch (RuntimeException e) {
          fw.loopers.postMain(() -> fail("widget request failed: " + e.getMessage()));
        }
      });
    }

    void onContent(byte[] rcBytes, Obj extras) {
      if (closed) return;
      waiting = false;
      answers++;
      error = null;
      lines.clear();
      bgColor = DEFAULT_BG;
      containerPendingIntentKey = null;
      pendingIntentsBundle = null;
      if (extras != null) {
        Object sub = vm.call(extras, "getBundle", "(Ljava/lang/String;)Landroid/os/Bundle;", "pending_intents");
        if (sub instanceof Obj o) pendingIntentsBundle = o;
      }
      if (rcBytes == null || rcBytes.length == 0) {
        fail("empty Remote Compose document");
        return;
      }
      try {
        parseRemoteCompose(rcBytes);
      } catch (RuntimeException e) {
        String why = e.getMessage() != null ? e.getMessage() : e.toString();
        int idx = why.indexOf("Unknown operation encountered ");
        if (idx >= 0) {
          why = "its document has Remote Compose operation "
              + why.substring(idx + "Unknown operation encountered ".length()).trim()
              + ", which the player does not draw";
        }
        fail(why);
        return;
      }
      fw.dirty = true;
    }

    @SuppressWarnings("unchecked")
    private void parseRemoteCompose(byte[] rcBytes) {
      Obj bais = vm.construct("Ljava/io/ByteArrayInputStream;", "([B)V", (Object) rcBytes);
      Obj rcBuf = (Obj) vm.callStatic(RC_BUFFER, "fromInputStream", "(Ljava/io/InputStream;)" + RC_BUFFER, bais);
      Obj opsObj = vm.construct("Ljava/util/ArrayList;", "()V");
      vm.call(rcBuf, "inflateFromBuffer", "(Ljava/util/ArrayList;)V", opsObj);
      int size = (int) vm.call(opsObj, "size", "()I");
      List<Obj> ops = new ArrayList<>(size);
      for (int i = 0; i < size; i++) {
        Object item = vm.call(opsObj, "get", "(I)Ljava/lang/Object;", i);
        if (item instanceof Obj o) ops.add(o);
      }

      // Pass 1: reject disallowed Glance Wear profile operations and collect all constants regardless of nesting.
      Map<Integer, String> texts = new HashMap<>();
      Map<Integer, Integer> ints = new HashMap<>();
      Map<Integer, Integer> colors = new HashMap<>();
      Map<Integer, Integer> styleColors = new HashMap<>();
      for (Obj op : ops) {
        String t = op.type;
        if (RC_DRAW_TEXT_CIRCLE.equals(t)) {
          throw new IllegalStateException("its document has Remote Compose operation DrawTextOnCircle, which the player does not draw");
        }
        if (RC_TEXT_DATA.equals(t)) {
          int tid = intField(op, RC_TEXT_DATA, "mTextId", -1);
          String txt = strField(op, RC_TEXT_DATA, "mText");
          if (tid >= 0 && txt != null) texts.put(tid, txt);
        } else if (RC_INT_CONST.equals(t)) {
          int iid = intField(op, RC_INT_CONST, "mId", -1);
          int val = intField(op, RC_INT_CONST, "mValue", 0);
          if (iid >= 0) ints.put(iid, val);
        } else if (RC_COLOR_CONST.equals(t)) {
          int cid = intField(op, RC_COLOR_CONST, "mColorId", -1);
          int argb = intField(op, RC_COLOR_CONST, "mColor", 0);
          if (cid >= 0) colors.put(cid, argb);
        }
      }
      for (Obj op : ops) {
        if (RC_TEXT_STYLE.equals(op.type)) {
          int sid = intField(op, RC_TEXT_STYLE, "mId", -1);
          Integer c = resolveTextStyleColor(op, colors);
          if (sid >= 0 && c != null) styleColors.put(sid, c);
        }
      }

      // Pass 2: walk operations in order with a component stack; extract background color, text lines with
      // document text colors, and click actions on both text nodes and enclosing clickable containers.
      Color foundBg = null;
      ComponentFrame card = null;
      int cardLines = 0;
      Deque<ComponentFrame> stack = new ArrayDeque<>();
      stack.push(new ComponentFrame("<root>", -1, 0));
      for (Obj op : ops) {
        String t = op.type;
        if (RC_BG_MOD.equals(t) && foundBg == null) {
          Color c = extractBgColor(op, colors);
          if (c != null) foundBg = c;
        } else if (RC_TEXT_LAYOUT.equals(t) || RC_CORE_TEXT.equals(t)) {
          int tid = intField(op, t, "mTextId", -1);
          String txt = texts.getOrDefault(tid, "");
          int lineIdx = -1;
          if (!txt.isEmpty()) {
            Color textColor = extractTextColor(op, t, colors, styleColors);
            String inheritedClick = nearestClickKey(stack);
            lines.add(new WidgetLine(txt, inheritedClick, textColor));
            lineIdx = lines.size() - 1;
          }
          stack.push(new ComponentFrame(t, lineIdx, lines.size()));
        } else if (RC_HOST_ACTION.equals(t)) {
          int actionNameId = intField(op, RC_HOST_ACTION, "mTextId", -1);
          int valueId = intField(op, RC_HOST_ACTION, "mValueId", -1);
          String actionName = texts.getOrDefault(actionNameId, "");
          if ("SendPendingIntent".equals(actionName)) {
            Integer keyVal = ints.get(valueId);
            String key = keyVal != null ? String.valueOf(keyVal) : String.valueOf(valueId);
            ComponentFrame owner = nearestComponentFrame(stack);
            if (owner != null) {
              owner.pendingIntentKey = key;
              if (owner.lineIdx >= 0) {
                lines.get(owner.lineIdx).pendingIntentKey = key;
              } else {
                for (int i = owner.firstChildLine; i < lines.size(); i++) {
                  if (lines.get(i).pendingIntentKey == null) lines.get(i).pendingIntentKey = key;
                }
              }
            }
          }
        } else if (RC_WIDTH_MOD.equals(t) || RC_HEIGHT_MOD.equals(t)) {
          ComponentFrame owner = nearestComponentFrame(stack);
          if (owner != null && (int) vm.call(op, "isFill", "()Z") != 0) {
            if (RC_WIDTH_MOD.equals(t)) owner.fillsWidth = true;
            else owner.fillsHeight = true;
          }
        } else if (RC_CONTAINER_END.equals(t)) {
          if (stack.size() > 1) {
            ComponentFrame closed = stack.pop();
            if (closed.pendingIntentKey != null && closed.lineIdx < 0 && closed.fillsWidth && closed.fillsHeight && closed.firstChildLine == 0) {
              card = closed;
              cardLines = lines.size();
            }
          }
        } else if (isContainerOp(t)) {
          stack.push(new ComponentFrame(t, -1, lines.size()));
        }
      }
      // Its click takes the whole card: a layout that fills it and has all of its text.
      if (card != null && cardLines == lines.size()) containerPendingIntentKey = card.pendingIntentKey;
      if (foundBg != null) bgColor = foundBg;
    }

    private static ComponentFrame nearestComponentFrame(Deque<ComponentFrame> stack) {
      for (ComponentFrame f : stack) {
        if (!RC_CLICK_MOD.equals(f.type)) return f;
      }
      return null;
    }

    private static String nearestClickKey(Deque<ComponentFrame> stack) {
      for (ComponentFrame f : stack) {
        if (f.pendingIntentKey != null) return f.pendingIntentKey;
      }
      return null;
    }

    private Integer resolveTextStyleColor(Obj styleOp, Map<Integer, Integer> colors) {
      Integer cid = boxedIntField(styleOp, RC_TEXT_STYLE, "mColorId");
      if (cid != null && colors.containsKey(cid)) return colors.get(cid);
      Integer c = boxedIntField(styleOp, RC_TEXT_STYLE, "mColor");
      return c != null && (c >>> 24) != 0 ? c : null;
    }

    private Color extractTextColor(Obj op, String owner, Map<Integer, Integer> colors, Map<Integer, Integer> styleColors) {
      boolean dynamic = boolField(op, owner, "mIsDynamicColorEnabled");
      if (dynamic) {
        int cid = RC_CORE_TEXT.equals(owner)
            ? intField(op, owner, "mColorId", -1)
            : intField(op, owner, "mColor", -1);
        Integer argb = colors.get(cid);
        if (argb != null) return new Color(argb, true);
      }
      if (RC_CORE_TEXT.equals(owner)) {
        int styleId = intField(op, owner, "mTextStyleId", -1);
        Integer argb = styleColors.get(styleId);
        if (argb != null) return new Color(argb, true);
      }
      int c = intField(op, owner, "mColor", 0);
      if ((c >>> 24) != 0) return new Color(c, true);
      int cv = intField(op, owner, "mColorValue", 0);
      if ((cv >>> 24) != 0) return new Color(cv, true);
      return Color.WHITE;
    }

    private boolean boolField(Obj obj, String owner, String name) {
      try {
        Object v = vm.get(DexFile.fieldRef(owner, "Z", name), obj);
        if (v instanceof Boolean b) return b;
        if (v instanceof Integer i) return i != 0;
        return false;
      } catch (RuntimeException e) {
        return false;
      }
    }

    private Integer boxedIntField(Obj obj, String owner, String name) {
      try {
        Object v = vm.get(DexFile.fieldRef(owner, "Ljava/lang/Integer;", name), obj);
        if (v instanceof Integer i) return i;
        if (v instanceof Obj o) return (Integer) vm.call(o, "intValue", "()I");
        return null;
      } catch (RuntimeException e) {
        return null;
      }
    }

    private boolean isContainerOp(String t) {
      return t.contains("Layout") || t.contains("Component") || t.equals(RC_CLICK_MOD);
    }

    private Color extractBgColor(Obj op, Map<Integer, Integer> colors) {
      try {
        int useId = (int) vm.call(op, "getUseColorId", "()Z");
        if (useId != 0) {
          int cid = (int) vm.call(op, "getColorId", "()I");
          Integer argb = colors.get(cid);
          if (argb != null) return new Color(argb, true);
        }
      } catch (RuntimeException ignored) {}
      float r = floatField(op, RC_BG_MOD, "mR", -1f);
      float g = floatField(op, RC_BG_MOD, "mG", -1f);
      float b = floatField(op, RC_BG_MOD, "mB", -1f);
      float a = floatField(op, RC_BG_MOD, "mA", 1f);
      if (r >= 0f && g >= 0f && b >= 0f) {
        return new Color(clamp01(r), clamp01(g), clamp01(b), clamp01(a));
      }
      return null;
    }

    private float clamp01(float v) { return Math.max(0f, Math.min(1f, v)); }

    private int intField(Obj obj, String owner, String name, int def) {
      try {
        Object v = vm.get(DexFile.fieldRef(owner, "I", name), obj);
        return v instanceof Integer i ? i : def;
      } catch (RuntimeException e) {
        return def;
      }
    }

    private float floatField(Obj obj, String owner, String name, float def) {
      try {
        Object v = vm.get(DexFile.fieldRef(owner, "F", name), obj);
        if (v instanceof Float f) return f;
        if (v instanceof Integer i) return Float.intBitsToFloat(i);
        return def;
      } catch (RuntimeException e) {
        return def;
      }
    }

    private String strField(Obj obj, String owner, String name) {
      try {
        Object v = vm.get(DexFile.fieldRef(owner, "Ljava/lang/String;", name), obj);
        return v == null ? null : String.valueOf(Vm.ref(v));
      } catch (RuntimeException e) {
        return null;
      }
    }

    private void onClick(String pendingIntentKey) {
      if (pendingIntentKey == null || pendingIntentsBundle == null) return;
      Object pi = vm.call(pendingIntentsBundle, "getParcelable", "(Ljava/lang/String;)Landroid/os/Parcelable;", pendingIntentKey);
      if (pi instanceof Obj o) {
        PendingIntents.of(vm).send(o, 0, null, null, null, false);
        fw.behind.open();
      }
    }

    void layoutInto(List<ArtLauncher.Item> items, int w, int h, int dpPad) {
      if (error != null) {
        items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(24), w - dpPad, h / 2 + dp(24),
            "Tile error: " + error, "Tile error", false, false, false, false, null, null));
        return;
      }
      if (lines.isEmpty() && containerPendingIntentKey == null) {
        String label = waiting ? "Loading widget..." : serviceName;
        items.add(new ArtLauncher.Item(dpPad, h / 2 - dp(20), w - dpPad, h / 2 + dp(20),
            label, serviceName, false, false, false, false, null, null));
        return;
      }
      computeLineBounds(w, h);
      // Add card-wide hit target BEFORE line items because ArtLauncher.tap hit-tests last-to-first,
      // so inner buttons and clickable text lines always take precedence over the enclosing card.
      if (containerPendingIntentKey != null) {
        int[] rect = containerRect(w, h);
        String key = containerPendingIntentKey;
        items.add(new ArtLauncher.Item(rect[0], rect[1], rect[0] + rect[2], rect[1] + rect[3],
            "", serviceName, true, false, false, false, () -> onClick(key), null));
      }
      for (WidgetLine line : lines) {
        boolean clickable = line.pendingIntentKey != null;
        Runnable tap = clickable ? () -> onClick(line.pendingIntentKey) : null;
        items.add(new ArtLauncher.Item(line.x1, line.y1, line.x2, line.y2,
            line.text, line.text, clickable, false, false, false, tap, null));
      }
    }

    private int[] containerRect(int w, int h) {
      float density = fw.dpi / 160f;
      float[] sz = sizeDp();
      int cw = Math.min(w - dp(8), Math.round((sz[0] + 2 * PADDING_DP) * density));
      int ch = Math.min(h - dp(8), Math.round((sz[1] + 2 * PADDING_DP) * density));
      int cx = (w - cw) / 2;
      int cy = container == 0
          ? Math.max(dp(40), h - Math.round(screenDp() * BELOW * density) - ch)
          : (h - ch) / 2;
      return new int[] {cx, cy, cw, ch};
    }

    private void computeLineBounds(int w, int h) {
      int[] rect = containerRect(w, h);
      int cx = rect[0], cy = rect[1], cw = rect[2], ch = rect[3];
      int pad = dp(8);
      int availH = Math.max(dp(20), ch - 2 * pad);
      int n = Math.max(1, lines.size());
      int rowH = Math.max(dp(16), availH / n);
      int startY = cy + pad + Math.max(0, (availH - rowH * n) / 2);
      for (int i = 0; i < lines.size(); i++) {
        WidgetLine line = lines.get(i);
        line.x1 = cx + pad;
        line.x2 = cx + cw - pad;
        line.y1 = startY + i * rowH;
        line.y2 = line.y1 + rowH;
      }
    }

    BufferedImage renderWidget(int w, int h) {
      if (!hasRenderedContent()) return null;
      computeLineBounds(w, h);
      BufferedImage img = Scratch.image(w, h);
      Graphics2D g = img.createGraphics();
      try {
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
        g.setColor(Color.BLACK);
        g.fillRect(0, 0, w, h);

        int[] rect = containerRect(w, h);
        float arc = CORNER_DP * (fw.dpi / 160f) * 2f;
        g.setColor(bgColor);
        g.fill(new RoundRectangle2D.Float(rect[0], rect[1], rect[2], rect[3], arc, arc));

        int fontSize = Math.max(11, Math.round(12 * fw.dpi / 160f));
        g.setFont(new Font(Font.SANS_SERIF, Font.PLAIN, fontSize));
        FontMetrics fm = g.getFontMetrics();
        for (WidgetLine line : lines) {
          g.setColor(line.textColor);
          int tx = line.x1 + ((line.x2 - line.x1) - fm.stringWidth(line.text)) / 2;
          int ty = line.y1 + ((line.y2 - line.y1) + fm.getAscent() - fm.getDescent()) / 2;
          g.drawString(line.text, tx, ty);
        }
      } finally {
        g.dispose();
      }
      return img;
    }

    void remove() {
      if (closed) return;
      closed = true;
      if (current == this) current = null;
      Obj p = provider;
      if (p != null) {
        Obj handleParcel = makeHandleParcel();
        Obj cb = makeExecCallback(this::unbind);
        fw.loopers.postMain(this::unbind, 2000);
        calls.execute(() -> {
          try {
            vm.call(p, "onRemoved", "(" + PARCEL_HANDLE + I_EXEC + ")V", handleParcel, cb);
          } catch (RuntimeException ignored) {}
        });
      } else {
        unbind();
      }
    }

    void close() {
      if (closed) return;
      closed = true;
      if (current == this) current = null;
      unbind();
    }

    private void unbind() {
      provider = null;
      if (bound) Services.of(vm).unbind(listener);
      bound = false;
    }

    private void fail(String why) {
      waiting = false;
      error = why == null ? "widget error" : why.replaceAll("\\R", " ");
      fw.dirty = true;
    }

    private int dp(int n) { return Math.round(n * fw.dpi / 160f); }

    String status() {
      if (error != null) return "error: " + error;
      if (waiting) return "loading";
      return "shown requests=" + requests + " answers=" + answers + " elements=" + lines.size();
    }
  }
}
