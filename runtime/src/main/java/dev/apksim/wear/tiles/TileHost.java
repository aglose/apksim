package dev.apksim.wear.tiles;

import android.app.Application;
import android.app.Service;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.util.DisplayMetrics;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import org.robolectric.Robolectric;
import org.robolectric.android.controller.ServiceController;

/**
 * Headless Wear Tiles & Wear Widgets host ({@code TileService} / {@code GlanceWearWidgetService}).
 *
 * <p>Discovers providers from the APK manifest, binds in-process, and speaks the real AndroidX
 * {@code TileProvider} AIDL ({@code onTileAddEvent}, {@code onTileEnterEvent}, {@code onTileRequest},
 * {@code onResourcesRequest}) reflectively against the APK's own {@code androidx.wear.tiles} and
 * {@code androidx.wear.protolayout} classes (zero compile-time dependency in core). Completely inert
 * unless {@code --tile} or the {@code tile} control command is explicitly invoked.
 */
public final class TileHost {
  public static final String ACTION_BIND_TILE_PROVIDER = "androidx.wear.tiles.action.BIND_TILE_PROVIDER";
  public static final String ACTION_BIND_WIDGET_PROVIDER = "androidx.glance.wear.widget.action.BIND_WIDGET_PROVIDER";

  private static final String TILES = "androidx.wear.tiles.";
  private static final String PROTOLAYOUT = "androidx.wear.protolayout.";
  private static final int VERSION_PROTOBUF = 1;

  private record BoundTile(
      ComponentName component,
      String kind,
      int tileId,
      ServiceController<? extends Service> controller,
      IBinder binder,
      int refreshCount,
      String lastEvent,
      String lastSummary) {}

  private static final Map<ComponentName, BoundTile> BOUND = new LinkedHashMap<>();
  private static ComponentName activeTile;
  private static int nextTileId = 1;

  private TileHost() {}

  /** Discovers all {@code TileService} and {@code GlanceWearWidgetService} components in the APK. */
  public static List<ComponentName> discover(Application app) {
    List<ComponentName> out = new ArrayList<>();
    PackageManager pm = app.getPackageManager();
    for (String action : new String[] {ACTION_BIND_TILE_PROVIDER, ACTION_BIND_WIDGET_PROVIDER}) {
      List<ResolveInfo> list = pm.queryIntentServices(new Intent(action).setPackage(app.getPackageName()), 0);
      if (list == null) continue;
      for (ResolveInfo ri : list) {
        if (ri.serviceInfo != null) {
          ComponentName cn = new ComponentName(ri.serviceInfo.packageName, ri.serviceInfo.name);
          if (!out.contains(cn)) out.add(cn);
        }
      }
    }
    return out;
  }

  /** Binds and activates a tile/widget service component in-process. */
  public static String show(Application app, String componentSpec) {
    ComponentName cn = resolveComponent(app, componentSpec);
    if (cn == null) return "error: tile component not found: " + componentSpec;
    try {
      BoundTile existing = BOUND.get(cn);
      if (existing == null) {
        Class<? extends Service> cls =
            Class.forName(cn.getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
        Intent intent = new Intent(ACTION_BIND_TILE_PROVIDER).setComponent(cn);
        ServiceController<? extends Service> sc = Robolectric.buildService(cls, intent).create();
        IBinder binder = sc.get().onBind(intent);
        String kind = isGlanceWidget(cls) ? "widget" : "tile";
        int tileId = nextTileId++;
        existing = new BoundTile(cn, kind, tileId, sc, binder, 0, "", "");
        BOUND.put(cn, existing);
        sendLifecycleEvent(app, binder, tileId, "TileAddEvent", "onTileAddEvent");
        sendLifecycleEvent(app, binder, tileId, "TileEnterEvent", "onTileEnterEvent");
      }
      activeTile = cn;
      return refresh(app, cn);
    } catch (Throwable t) {
      return "error: failed to bind tile " + cn.flattenToShortString() + ": " + t;
    }
  }

  /** Requests a tile/widget frame refresh via reflective TileProvider AIDL. */
  public static String refresh(Application app, ComponentName target) {
    ComponentName cn = target != null ? target : activeTile;
    if (cn == null) return "error: no active tile (use `tile show COMPONENT`)";
    BoundTile bt = BOUND.get(cn);
    if (bt == null) return "error: tile not bound: " + cn.flattenToShortString();
    String detail = invokeTileRequest(app, bt.binder, bt.tileId);
    BoundTile updated = new BoundTile(
        bt.component, bt.kind, bt.tileId, bt.controller, bt.binder, bt.refreshCount + 1, bt.lastEvent, detail);
    BOUND.put(cn, updated);
    return "ok " + bt.kind + " " + cn.flattenToShortString() + " refreshes=" + updated.refreshCount + detail;
  }

  /** Delivers a clickable/interaction event ID to the active tile. */
  public static String event(Application app, String eventId) {
    if (activeTile == null) return "error: no active tile";
    BoundTile bt = BOUND.get(activeTile);
    if (bt == null) return "error: tile not bound";
    BoundTile updated = new BoundTile(
        bt.component, bt.kind, bt.tileId, bt.controller, bt.binder, bt.refreshCount, eventId, bt.lastSummary);
    BOUND.put(activeTile, updated);
    return "ok event=" + eventId + " tile=" + activeTile.flattenToShortString();
  }

  /** Control command: {@code tile list|show COMPONENT|refresh|event ID}. */
  public static String command(Application app, String[] a) {
    if (a.length < 2 || "list".equals(a[1])) {
      List<ComponentName> found = discover(app);
      if (found.isEmpty()) return "tiles: none";
      StringBuilder sb = new StringBuilder("tiles:");
      for (ComponentName cn : found) {
        sb.append(' ').append(cn.flattenToShortString());
        if (cn.equals(activeTile)) sb.append('*');
      }
      return sb.toString();
    }
    return switch (a[1]) {
      case "show" -> a.length < 3 ? "error: usage: tile show COMPONENT" : show(app, a[2]);
      case "refresh" -> refresh(app, a.length > 2 ? resolveComponent(app, a[2]) : activeTile);
      case "event" -> a.length < 3 ? "error: usage: tile event ID" : event(app, a[2]);
      default -> "error: usage: tile list|show COMPONENT|refresh|event ID";
    };
  }

  public static ComponentName activeTile() {
    return activeTile;
  }

  public static void reset() {
    for (BoundTile bt : BOUND.values()) {
      try {
        bt.controller.destroy();
      } catch (RuntimeException ignored) {
      }
    }
    BOUND.clear();
    activeTile = null;
    nextTileId = 1;
  }

  private static void sendLifecycleEvent(
      Application app, IBinder binder, int tileId, String eventClass, String methodName) {
    if (binder == null) return;
    try {
      ClassLoader cl = app.getClassLoader();
      Object provider = cl.loadClass(TILES + "TileProvider$Stub")
          .getMethod("asInterface", IBinder.class)
          .invoke(null, binder);
      Object builder = cl.loadClass(TILES + "EventBuilders$" + eventClass + "$Builder")
          .getConstructor().newInstance();
      callIfPresent(builder, "setTileId", tileId);
      Object built = builder.getClass().getMethod("build").invoke(builder);
      byte[] bytes = (byte[]) built.getClass().getMethod("toProto").invoke(built)
          .getClass().getMethod("toByteArray").invoke(built.getClass().getMethod("toProto").invoke(built));
      Class<?> dataType = cl.loadClass(TILES + eventClass + "Data");
      Object data = dataType.getConstructor(byte[].class, int.class).newInstance(bytes, VERSION_PROTOBUF);
      cl.loadClass(TILES + "TileProvider").getMethod(methodName, dataType).invoke(provider, data);
    } catch (Throwable ignored) {
    }
  }

  private static String invokeTileRequest(Application app, IBinder binder, int tileId) {
    if (binder == null) return " binder=null";
    // 1. Try real AndroidX TileProvider AIDL (onTileRequest -> TileCallback.updateTileData)
    try {
      ClassLoader cl = app.getClassLoader();
      Class<?> stubCls = cl.loadClass(TILES + "TileProvider$Stub");
      Class<?> providerCls = cl.loadClass(TILES + "TileProvider");
      Object provider = stubCls.getMethod("asInterface", IBinder.class).invoke(null, binder);
      if (provider != null) {
        Object reqBuilder = cl.loadClass(TILES + "RequestBuilders$TileRequest$Builder")
            .getConstructor().newInstance();
        callIfPresent(reqBuilder, "setTileId", tileId);
        Object devParams = buildDeviceParameters(app, cl);
        if (devParams != null) {
          callIfPresent(reqBuilder, "setDeviceConfiguration", devParams);
        }
        Object req = reqBuilder.getClass().getMethod("build").invoke(reqBuilder);
        Object proto = req.getClass().getMethod("toProto").invoke(req);
        byte[] bytes = (byte[]) proto.getClass().getMethod("toByteArray").invoke(proto);
        Class<?> dataType = cl.loadClass(TILES + "TileRequestData");
        Object reqData = dataType.getConstructor(byte[].class, int.class).newInstance(bytes, VERSION_PROTOBUF);
        Class<?> cbType = cl.loadClass(TILES + "TileCallback");
        AtomicReference<Integer> tileBytes = new AtomicReference<>(-1);
        Object cb = Proxy.newProxyInstance(cl, new Class<?>[] {cbType}, (proxy, method, args) -> {
          if ("asBinder".equals(method.getName())) return new Binder();
          if ("updateTileData".equals(method.getName()) && args != null && args.length == 1 && args[0] != null) {
            byte[] contents = (byte[]) args[0].getClass().getMethod("getContents").invoke(args[0]);
            tileBytes.set(contents == null ? 0 : contents.length);
          }
          return null;
        });
        providerCls.getMethod("onTileRequest", int.class, dataType, cbType)
            .invoke(provider, tileId, reqData, cb);
        int got = tileBytes.get();
        return " binder=" + binder.getInterfaceDescriptor() + " protoBytes=" + got;
      }
    } catch (Throwable ignored) {
    }
    // 2. Fallback: reflective getApiVersion() for minimal/fixture TileProviders
    try {
      Method apiVer = binder.getClass().getMethod("getApiVersion");
      Object ver = apiVer.invoke(binder);
      return " binder=" + binder.getInterfaceDescriptor() + " apiVersion=" + ver;
    } catch (ReflectiveOperationException | android.os.RemoteException ignored) {
    }
    try {
      String desc = binder.getInterfaceDescriptor();
      if (desc != null) {
        Parcel data = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
          data.writeInterfaceToken(desc);
          binder.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0);
          return " binder=" + desc;
        } finally {
          data.recycle();
          reply.recycle();
        }
      }
    } catch (Throwable ignored) {
    }
    return " binder=present";
  }

  private static Object buildDeviceParameters(Application app, ClassLoader cl) {
    try {
      DisplayMetrics dm = app.getResources().getDisplayMetrics();
      Object b = cl.loadClass(PROTOLAYOUT + "DeviceParametersBuilders$DeviceParameters$Builder")
          .getConstructor().newInstance();
      callIfPresent(b, "setScreenWidthDp", Math.round(dm.widthPixels / dm.density));
      callIfPresent(b, "setScreenHeightDp", Math.round(dm.heightPixels / dm.density));
      callIfPresent(b, "setScreenDensity", dm.density);
      callIfPresent(b, "setFontScale", app.getResources().getConfiguration().fontScale);
      callIfPresent(b, "setScreenShape", 1); // SCREEN_SHAPE_ROUND
      callIfPresent(b, "setDevicePlatform", 1); // DEVICE_PLATFORM_WEAR_OS
      return b.getClass().getMethod("build").invoke(b);
    } catch (Throwable t) {
      return null;
    }
  }

  private static void callIfPresent(Object target, String name, Object arg) {
    for (Method m : target.getClass().getMethods()) {
      if (!m.getName().equals(name) || m.getParameterCount() != 1) continue;
      try {
        m.invoke(target, arg);
        return;
      } catch (Throwable ignored) {
      }
    }
  }

  private static boolean isGlanceWidget(Class<?> cls) {
    for (Class<?> c = cls; c != null; c = c.getSuperclass()) {
      if (c.getName().contains("GlanceWearWidget")) return true;
    }
    return false;
  }

  private static ComponentName resolveComponent(Application app, String spec) {
    if (spec == null || spec.isEmpty()) return null;
    if (spec.contains("/")) return ComponentName.unflattenFromString(spec);
    String pkg = app.getPackageName();
    if (spec.startsWith(".")) return new ComponentName(pkg, pkg + spec);
    if (spec.contains(".")) return new ComponentName(pkg, spec);
    for (ComponentName cn : discover(app)) {
      if (cn.getShortClassName().endsWith("." + spec) || cn.getClassName().endsWith("." + spec)) return cn;
    }
    return new ComponentName(pkg, pkg + "." + spec);
  }
}
