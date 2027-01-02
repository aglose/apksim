package dev.apksim.camera;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.os.Process;
import android.os.Handler;
import android.os.Looper;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executor;
import org.robolectric.annotation.Implementation;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowCameraManager;

/**
 * Opening a camera needs the CAMERA permission, as the camera service checks it: without it openCamera throws
 * SecurityException (Robolectric opened it anyway). Availability callbacks are reported as CameraService reports them
 * (Robolectric only stores them): on the first registration every listed camera, unavailable while a client has it
 * open; unavailable when one opens, available when it closes. The rest is Robolectric's CameraManager.
 */
@Implements(value = CameraManager.class, minSdk = 28)
public class ShadowSimCameraManager extends ShadowCameraManager {
  /** Registered availability callbacks and the executor each hears on. */
  private static final Map<CameraManager.AvailabilityCallback, Executor> CALLBACKS = new LinkedHashMap<>();
  /** The cameras a client has open, by id: the device, so that closing an older one does not free a camera opened since. */
  private static final Map<String, Object> OPEN = new LinkedHashMap<>(); // CameraDevice or ShadowSimLegacyCamera

  static int legacyCount() {
    synchronized (CALLBACKS) {
      return (int) OPEN.values().stream().filter(d -> d instanceof ShadowSimLegacyCamera).count();
    }
  }

  /** Which cameras are open, in CameraFeed's words. */
  static String open() {
    synchronized (CALLBACKS) {
      return dev.apksim.CameraFeed.open(OPEN.containsKey("0"), OPEN.containsKey("1"));
    }
  }

  /** What the app asked of CameraManager, shown by the `camera` command and logged on stderr (issue 402). */
  private static final java.util.concurrent.atomic.AtomicInteger ID_LISTS = new java.util.concurrent.atomic.AtomicInteger();
  private static final java.util.concurrent.atomic.AtomicInteger REGISTERED = new java.util.concurrent.atomic.AtomicInteger();
  private static final java.util.concurrent.atomic.AtomicInteger TOLD = new java.util.concurrent.atomic.AtomicInteger();
  private static final java.util.concurrent.atomic.AtomicInteger OPENS = new java.util.concurrent.atomic.AtomicInteger();

  private static void log(String line) {
    if (System.getProperty("apksim.instrument") == null) System.err.println("[apksim] camera: " + line);
  }

  /** One line for the `camera` command: calls made, callbacks held and how many announcements were delivered. */
  public static String report() {
    synchronized (CALLBACKS) {
      return "manager: idLists " + ID_LISTS.get() + " availabilityCallbacks " + CALLBACKS.size() + " (registered "
          + REGISTERED.get() + ") announced " + TOLD.get() + " opens " + OPENS.get() + " open " + OPEN.keySet();
    }
  }

  @Implementation
  @Override
  protected String[] getCameraIdList() throws android.hardware.camera2.CameraAccessException {
    String[] ids = super.getCameraIdList();
    if (ID_LISTS.incrementAndGet() <= 3) log("getCameraIdList -> " + java.util.Arrays.toString(ids));
    return ids;
  }

  /**
   * Between tests (SimRunner's reset calls it: Robolectric runs the resetters of its own shadows alone). A camera a test
   * left open stayed unavailable for the rest of the process. CameraX 1.6 can leave one: its shutdown walks its controllers
   * while one of them removes itself, and the ConcurrentModificationException skips closing the cameras. The callbacks stay,
   * as in a device's process, and hear that it is free: CameraX registers one per process and waits for that before it
   * opens the camera again.
   */
  public static void reset() {
    List<Object> left;
    synchronized (CALLBACKS) {
      left = new ArrayList<>(OPEN.values());
    }
    for (Object device : left) {
      try {
        if (device instanceof ShadowSimLegacyCamera legacy) legacy.release();
        else closed((CameraDevice) device);
      } catch (java.util.concurrent.RejectedExecutionException e) {
        log("a callback's executor has ended: " + e);
      }
    }
    synchronized (CALLBACKS) {
      ID_LISTS.set(0);
      REGISTERED.set(0);
      TOLD.set(0);
      OPENS.set(0);
    }
  }

  @Implementation
  @Override
  protected void registerAvailabilityCallback(CameraManager.AvailabilityCallback callback, Handler handler) {
    // No Handler means the calling thread's Looper (CameraManager's checkHandler), else the main one.
    Looper looper = handler != null ? handler.getLooper()
        : Looper.myLooper() != null ? Looper.myLooper() : Looper.getMainLooper();
    Handler h = handler != null ? handler : new Handler(looper);
    register(callback, h::post);
  }

  @Implementation
  @Override
  protected void registerAvailabilityCallback(Executor executor, CameraManager.AvailabilityCallback callback) {
    register(callback, executor);
  }

  @Implementation
  @Override
  protected void unregisterAvailabilityCallback(CameraManager.AvailabilityCallback callback) {
    super.unregisterAvailabilityCallback(callback);
    synchronized (CALLBACKS) {
      CALLBACKS.remove(callback);
    }
  }

  /** The first registration of a callback is told the state of every camera at once; a repeat is a no-op. */
  private void register(CameraManager.AvailabilityCallback callback, Executor executor) {
    List<String> ids = new ArrayList<>();
    List<Boolean> open = new ArrayList<>();
    synchronized (CALLBACKS) {
      REGISTERED.incrementAndGet();
      if (CALLBACKS.containsKey(callback)) {
        log("registerAvailabilityCallback: " + String.valueOf(callback == null ? null : callback.getClass().getName()) + " already registered");
        return;
      }
      CALLBACKS.put(callback, executor);
      try {
        for (String id : super.getCameraIdList()) {
          ids.add(id);
          open.add(OPEN.containsKey(id));
        }
      } catch (android.hardware.camera2.CameraAccessException e) {
        // no cameras listed
      }
    }
    log("registerAvailabilityCallback: " + String.valueOf(callback == null ? null : callback.getClass().getName()) + ", telling it about " + ids
        + (ids.isEmpty() ? " (no cameras listed: nothing will be announced)" : ""));
    for (int i = 0; i < ids.size(); i++) {
      String id = ids.get(i);
      boolean isOpen = open.get(i);
      executor.execute(() -> {
        TOLD.incrementAndGet();
        if (isOpen) callback.onCameraUnavailable(id);
        else callback.onCameraAvailable(id);
      });
    }
  }

  static void announce(String id, Object device, boolean available) {
    List<Map.Entry<CameraManager.AvailabilityCallback, Executor>> to;
    Object previous = null;
    synchronized (CALLBACKS) {
      if (available) {
        if (!OPEN.remove(id, device)) return;
      } else {
        // Closed in onOpened already, and opened again there: that one is listed.
        if (OPEN.containsKey(id)) {
          if (device instanceof ShadowSimLegacyCamera) throw new RuntimeException("Camera already in use");
          if (FakeCamera.closing((CameraDevice) device)) return;
        }
        previous = OPEN.put(id, device);
        if (device instanceof ShadowSimLegacyCamera) OPENS.incrementAndGet();
      }
      to = new ArrayList<>(CALLBACKS.entrySet());
    }
    FakeCamera.Live.FEED.changed();
    if (previous != null) {
      // Camera2 took the device. It is still busy, so there is no change to announce.
      if (previous instanceof ShadowSimLegacyCamera legacy) legacy.disconnected();
      return;
    }
    for (Map.Entry<CameraManager.AvailabilityCallback, Executor> e : to) {
      CameraManager.AvailabilityCallback cb = e.getKey();
      e.getValue().execute(() -> {
        TOLD.incrementAndGet();
        if (available) cb.onCameraAvailable(id);
        else cb.onCameraUnavailable(id);
      });
    }
  }

  /** ShadowSimCameraDevice: the camera was closed (or disconnected). */
  static void closed(CameraDevice device) {
    announce(device.getId(), device, true);
  }

  /** Every openCamera overload Robolectric shadows ends here. */
  @Override
  protected CameraDevice openCameraDeviceUserAsync(String cameraId, CameraDevice.StateCallback callback,
      Executor executor, int uid, int oomScoreOffset) {
    checkPermission(cameraId);
    CameraDevice device = super.openCameraDeviceUserAsync(cameraId, callback, executor, uid, oomScoreOffset);
    OPENS.incrementAndGet();
    log("openCamera " + cameraId);
    announce(cameraId, device, false);
    // onOpened may have run already, on the app's executor, and closed the camera before it was listed as open.
    if (FakeCamera.closing(device)) closed(device);
    return device;
  }

  static void checkPermission(String cameraId) {
    Context app = RuntimeEnvironment.getApplication();
    if (app != null && app.checkPermission(Manifest.permission.CAMERA, Process.myPid(), Process.myUid())
        != PackageManager.PERMISSION_GRANTED) {
      log("openCamera " + cameraId + ": denied, no CAMERA permission");
      throw new SecurityException("validateClientPermissionsLocked: Permission Denial: can't use the camera pid="
          + Process.myPid() + ", uid=" + Process.myUid());
    }
  }
}
