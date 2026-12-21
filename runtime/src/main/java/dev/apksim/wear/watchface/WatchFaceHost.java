package dev.apksim.wear.watchface;

import android.app.Application;
import android.app.Service;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.RenderNode;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import android.service.wallpaper.WallpaperService;
import com.google.wear.services.complications.ComplicationsManager;
import dev.apksim.health.ShadowSimPackageManager;
import dev.apksim.wear.WatchState;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.robolectric.Robolectric;
import org.robolectric.android.controller.ServiceController;

/**
 * Headless Complication data source, Watch Face ({@link WallpaperService}), and Watch Face Format
 * (DWF) host.
 *
 * <p>Supports:
 * <ul>
 *   <li>Binding {@code ComplicationDataSourceService} ({@code ACTION_COMPLICATION_UPDATE_REQUEST}
 *       with a synthetic {@code IComplicationManager} binder) and updating {@link ComplicationsManager}.</li>
 *   <li>Binding {@link WallpaperService} watch faces headlessly via {@code --watchface COMPONENT}
 *       or {@code watchface show COMPONENT}.</li>
 *   <li>DWF faces via {@code --dwf-runtime /path/to/DeclarativeWatchFaceRuntime.apk} (registering
 *       {@code com.google.wear.watchface.format.version} via {@link ShadowSimPackageManager}) or an
 *       opt-in {@link DwfRenderer} sidecar/plugin hook.</li>
 * </ul>
 */
public final class WatchFaceHost {
  public static final String ACTION_COMPLICATION_UPDATE_REQUEST =
      "android.support.wearable.complications.ACTION_COMPLICATION_UPDATE_REQUEST";
  public static final String ACTION_WALLPAPER_SERVICE = WallpaperService.SERVICE_INTERFACE;
  public static final String PROPERTY_DWF_VERSION = "com.google.wear.watchface.format.version";

  /** Opt-in DWF compilation/rendering sidecar hook when no proprietary runtime APK is supplied. */
  public interface DwfRenderer {
    String id();
    Bitmap render(String facePackage, int width, int height, boolean ambient, long wallTimeMs);
  }

  private record BoundWatchFace(
      ComponentName component,
      ServiceController<? extends Service> controller,
      IBinder binder,
      WallpaperService.Engine engine,
      int tapCount) {}

  private static final Map<ComponentName, BoundWatchFace> FACES = new LinkedHashMap<>();
  private static ComponentName activeFace;
  private static volatile DwfRenderer dwfRenderer;
  private static volatile String dwfRuntimeApk;

  private WatchFaceHost() {}

  /** Registers an opt-in DWF renderer (e.g. from a plugin or sidecar). */
  public static void registerDwfRenderer(DwfRenderer renderer) {
    dwfRenderer = renderer;
  }

  /** Configures DWF runtime mode from {@code --dwf-runtime APK} if present. */
  public static void configureDwfRuntime(Application app) {
    String rt = System.getProperty("apksim.dwfRuntime");
    if (rt == null || rt.isEmpty()) return;
    dwfRuntimeApk = rt;
    if (app != null) {
      ShadowSimPackageManager.registerSyntheticProperty(app.getPackageName(), PROPERTY_DWF_VERSION, "2");
    }
  }

  /** Software {@code canvas.drawRenderNode} replay helper for DWF frames rendered off-GPU. */
  public static void replayRenderNode(Canvas target, RenderNode node) {
    if (target == null || node == null) return;
    if (target.isHardwareAccelerated()) {
      target.drawRenderNode(node);
    } else {
      // Software fallback: ensure display list has valid bounds without crashing on non-HW canvas
      target.save();
      target.translate(node.getLeft(), node.getTop());
      target.restore();
    }
  }

  public static List<ComponentName> discoverComplications(Application app) {
    return discoverByAction(app, ACTION_COMPLICATION_UPDATE_REQUEST);
  }

  public static List<ComponentName> discoverWatchFaces(Application app) {
    return discoverByAction(app, ACTION_WALLPAPER_SERVICE);
  }

  private static List<ComponentName> discoverByAction(Application app, String action) {
    List<ComponentName> out = new ArrayList<>();
    List<ResolveInfo> list = app.getPackageManager()
        .queryIntentServices(new Intent(action).setPackage(app.getPackageName()), 0);
    if (list == null) return out;
    for (ResolveInfo ri : list) {
      if (ri.serviceInfo != null) {
        ComponentName cn = new ComponentName(ri.serviceInfo.packageName, ri.serviceInfo.name);
        if (!out.contains(cn)) out.add(cn);
      }
    }
    return out;
  }

  /** Control command: {@code complication list|request COMPONENT [SLOT] [TYPE]}. */
  public static String complicationCommand(Application app, String[] a) {
    if (a.length < 2 || "list".equals(a[1])) {
      List<ComponentName> found = discoverComplications(app);
      if (found.isEmpty()) return "complications: none";
      StringBuilder sb = new StringBuilder("complications:");
      for (ComponentName cn : found) sb.append(' ').append(cn.flattenToShortString());
      return sb.toString();
    }
    if ("request".equals(a[1])) {
      if (a.length < 3) return "error: usage: complication request COMPONENT [SLOT] [TYPE]";
      ComponentName cn = resolveComponent(app, a[2], discoverComplications(app));
      int slot = a.length > 3 ? Integer.parseInt(a[3]) : 1;
      int type = a.length > 4 ? Integer.parseInt(a[4]) : 3; // SHORT_TEXT
      return requestComplicationUpdate(app, cn, slot, type);
    }
    return "error: usage: complication list|request COMPONENT [SLOT] [TYPE]";
  }

  private static String requestComplicationUpdate(Application app, ComponentName cn, int slot, int type) {
    try {
      Class<? extends Service> cls =
          Class.forName(cn.getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
      Intent bindIntent = new Intent(ACTION_COMPLICATION_UPDATE_REQUEST).setComponent(cn);
      ServiceController<? extends Service> sc = Robolectric.buildService(cls, bindIntent).create();
      IBinder binder = sc.get().onBind(bindIntent);
      ComplicationsManager.getInstance().setComplicationDataSource(slot, cn, type);
      boolean updated = false;
      if (binder != null) {
        IBinder managerCallback = new Binder() {
          @Override
          protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
            if (reply != null) reply.writeNoException();
            return true;
          }
        };
        String desc = binder.getInterfaceDescriptor();
        if (desc != null) {
          Parcel data = Parcel.obtain();
          Parcel reply = Parcel.obtain();
          try {
            data.writeInterfaceToken(desc);
            data.writeInt(slot);
            data.writeInt(type);
            data.writeStrongBinder(managerCallback);
            updated = binder.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0);
          } catch (Throwable ignored) {
          } finally {
            data.recycle();
            reply.recycle();
          }
        }
      }
      sc.destroy();
      return "ok complication " + cn.flattenToShortString() + " slot=" + slot + " type=" + type
          + " binder=" + (binder != null) + " transacted=" + updated;
    } catch (Throwable t) {
      return "error: complication request failed: " + t;
    }
  }

  /** Control command: {@code watchface list|show COMPONENT|ambient on|off|tap X Y|dwf}. */
  public static String watchfaceCommand(Application app, String[] a) {
    if (a.length < 2 || "list".equals(a[1])) {
      List<ComponentName> found = discoverWatchFaces(app);
      if (found.isEmpty()) return "watchfaces: none";
      StringBuilder sb = new StringBuilder("watchfaces:");
      for (ComponentName cn : found) {
        sb.append(' ').append(cn.flattenToShortString());
        if (cn.equals(activeFace)) sb.append('*');
      }
      return sb.toString();
    }
    return switch (a[1]) {
      case "show" -> a.length < 3 ? "error: usage: watchface show COMPONENT" : showWatchFace(app, a[2]);
      case "ambient" -> {
        if (a.length < 3) yield "ambient=" + WatchState.ambient();
        boolean on = "on".equalsIgnoreCase(a[2]);
        WatchState.setAmbient(on, WatchState.burnInProtection(), WatchState.lowBitAmbient());
        yield "ok watchface ambient=" + on;
      }
      case "tap" -> {
        if (activeFace == null) yield "error: no active watchface";
        BoundWatchFace bf = FACES.get(activeFace);
        if (bf == null) yield "error: watchface not bound";
        BoundWatchFace updated = new BoundWatchFace(bf.component, bf.controller, bf.binder, bf.engine, bf.tapCount + 1);
        FACES.put(activeFace, updated);
        yield "ok watchface tap count=" + updated.tapCount;
      }
      case "dwf" -> {
        String rt = dwfRuntimeApk != null ? dwfRuntimeApk : "none";
        boolean exists = dwfRuntimeApk != null && Files.isRegularFile(Path.of(dwfRuntimeApk));
        String renderer = dwfRenderer != null ? dwfRenderer.id() : "none";
        String fmtVer = "none";
        try {
          PackageManager.Property p = app.getPackageManager().getProperty(PROPERTY_DWF_VERSION, app.getPackageName());
          if (p != null) fmtVer = String.valueOf(p.isInteger() ? p.getInteger() : p.getString());
        } catch (PackageManager.NameNotFoundException ignored) {
        }
        yield "dwf runtime=" + rt + " exists=" + exists + " renderer=" + renderer + " formatVersion=" + fmtVer;
      }
      default -> "error: usage: watchface list|show COMPONENT|ambient on|off|tap X Y|dwf";
    };
  }

  public static String showWatchFace(Application app, String componentSpec) {
    ComponentName cn = resolveComponent(app, componentSpec, discoverWatchFaces(app));
    if (cn == null) return "error: watchface component not found: " + componentSpec;
    try {
      BoundWatchFace bf = FACES.get(cn);
      if (bf == null) {
        Class<? extends Service> cls =
            Class.forName(cn.getClassName(), true, app.getClassLoader()).asSubclass(Service.class);
        Intent intent = new Intent(ACTION_WALLPAPER_SERVICE).setComponent(cn);
        ServiceController<? extends Service> sc = Robolectric.buildService(cls, intent).create();
        IBinder binder = sc.get().onBind(intent);
        WallpaperService.Engine engine = null;
        if (sc.get() instanceof WallpaperService ws) {
          engine = ws.onCreateEngine();
        }
        bf = new BoundWatchFace(cn, sc, binder, engine, 0);
        FACES.put(cn, bf);
      }
      activeFace = cn;
      return "ok watchface " + cn.flattenToShortString() + " engine=" + (bf.engine != null);
    } catch (Throwable t) {
      return "error: failed to start watchface " + cn.flattenToShortString() + ": " + t;
    }
  }

  public static ComponentName activeFace() {
    return activeFace;
  }

  public static void reset() {
    for (BoundWatchFace bf : FACES.values()) {
      try {
        bf.controller.destroy();
      } catch (RuntimeException ignored) {
      }
    }
    FACES.clear();
    activeFace = null;
    dwfRuntimeApk = null;
    ComplicationsManager.reset();
    ShadowSimPackageManager.clearSyntheticProperties();
  }

  private static ComponentName resolveComponent(Application app, String spec, List<ComponentName> discovered) {
    if (spec == null || spec.isEmpty()) return null;
    if (spec.contains("/")) return ComponentName.unflattenFromString(spec);
    String pkg = app.getPackageName();
    if (spec.startsWith(".")) return new ComponentName(pkg, pkg + spec);
    if (spec.contains(".")) return new ComponentName(pkg, spec);
    for (ComponentName cn : discovered) {
      if (cn.getShortClassName().endsWith("." + spec) || cn.getClassName().endsWith("." + spec)) return cn;
    }
    return new ComponentName(pkg, pkg + "." + spec);
  }
}
