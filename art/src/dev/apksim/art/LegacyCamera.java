package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayDeque;

/** android.hardware.Camera on the same devices and camera thread as Camera2. Callbacks go to the
 * looper of open(), or the main looper if the opening thread has none. */
final class LegacyCamera {
  static final String TYPE = "Landroid/hardware/Camera;";
  private final Vm vm;
  private final Camera camera;
  private final Camera.Device device;
  private final boolean front;
  private CameraParameters parameters;
  private int orientation;
  private Obj target;
  private GuestSurface producer; // the target's. The app may let go of its Surface meanwhile
  private boolean owned;
  volatile boolean previewing;
  private final ArrayDeque<byte[]> buffers = new ArrayDeque<>();
  private Object preview, error;
  private boolean buffered, oneShot, pending;
  private long generation, focus;
  private Object[] picture;

  LegacyCamera(Camera camera, Camera.Device device) {
    this.camera = camera;
    this.device = device;
    vm = camera.vm;
    front = device.id.equals("1");
    parameters = new CameraParameters(camera);
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    switch (name) {
      case "getNumberOfCameras" -> { return Camera.enabled(vm) ? 2 : 0; }
      case "getCameraInfo" -> {
        int id = (int) a[0];
        if (!Camera.enabled(vm) || id < 0 || id > 1) throw new Vm.Thrown(new RuntimeException("Unknown camera ID " + id));
        Obj info = (Obj) a[1];
        Beans.set(info, "facing", id);
        Beans.set(info, "orientation", id == 0 ? 90 : 270);
        Beans.set(info, "canDisableShutterSound", 1);
        return null;
      }
      case "open" -> {
        if (a.length == 0 && !Camera.enabled(vm)) return null;
        return Camera.of(vm).openLegacy(a.length == 0 ? 0 : (int) a[0]);
      }
    }
    if (self == null || !(self.data instanceof LegacyCamera c)) return Platform.MISSING;
    if (name.equals("release")) { c.device.release(); return null; }
    if (name.equals("setPreviewDisplay")) {
      Object surface = a[0] == null ? null : vm.call(a[0], "getSurface", "()" + GuestSurface.SURFACE);
      return c.invoke("setPreviewSurface", new Object[]{surface});
    }
    return c.invoke(name, a);
  }

  private synchronized Object invoke(String name, Object[] a) {
    device.checkOpen();
    switch (name) {
      case "getParameters" -> { return parameters.snapshot(vm); }
      case "setParameters" -> parameters = ((CameraParameters) ((Obj) a[0]).data).checked(camera);
      case "setDisplayOrientation" -> orientation = CameraParameters.degrees((int) a[0]);
      case "setPreviewTexture" -> {
        Obj surface = a[0] == null ? null : vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", a[0]);
        target(surface, true);
      }
      case "setPreviewSurface" -> target((Obj) a[0], false);
      case "setPreviewCallback", "setOneShotPreviewCallback", "setPreviewCallbackWithBuffer" -> {
        preview = a[0];
        oneShot = name.equals("setOneShotPreviewCallback");
        buffered = name.equals("setPreviewCallbackWithBuffer");
        if (!buffered || preview == null) buffers.clear();
        invalidatePreview();
      }
      case "addCallbackBuffer" -> { if (a[0] != null) buffers.add((byte[]) a[0]); }
      case "startPreview" -> {
        if (picture != null) throw new Vm.Thrown(new RuntimeException("Capture in progress"));
        previewing = true;
        device.streaming(true);
      }
      case "stopPreview" -> {
        stop();
        picture = null;
        device.streaming(false);
      }
      case "previewEnabled" -> { return previewing ? 1 : 0; }
      case "autoFocus" -> {
        long ticket = ++focus;
        Object cb = a[0];
        if (cb != null) device.post(() -> {
          synchronized (this) { if (device.closed || ticket != focus) return; }
          vm.call(cb, "onAutoFocus", "(Z" + TYPE + ")V", 1, device.peer);
        });
      }
      case "cancelAutoFocus" -> focus++;
      case "setErrorCallback" -> error = a[0];
      case "takePicture" -> {
        if (!previewing) throw new Vm.Thrown(new RuntimeException("Camera preview not running"));
        stop();
        picture = a.clone(); // Next tick takes a still instead of a preview frame.
      }
      case "enableShutterSound" -> { return 1; }
      case "lock", "unlock", "reconnect" -> { /* No recorder or other process takes ownership. */ }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private void target(Obj surface, boolean own) {
    if (owned && target != null) vm.call(target, "release", "()V");
    target = surface;
    producer = surface != null && surface.data instanceof GuestSurface s ? s : null;
    owned = own;
  }

  private void invalidatePreview() {
    generation++;
    pending = false;
  }

  private void stop() {
    previewing = false;
    invalidatePreview();
    focus++;
  }

  synchronized void error(int code) {
    Object cb = error;
    if (cb != null) device.post(() -> vm.call(cb, "onError", "(I" + TYPE + ")V", code, device.peer));
  }

  synchronized void close(boolean disconnected) {
    stop();
    if (disconnected) error(100); // CAMERA_ERROR_SERVER_DIED
    preview = error = picture = null;
    buffers.clear();
    target(null, false);
  }

  enum Frame { IDLE, PREVIEW, JPEG }

  // At most one preview message outstanding. Don't queue a stream of byte arrays behind a busy looper.
  synchronized Frame frame(CameraFrames source, int rotation, long frame, long time) {
    if (device.closed) return Frame.IDLE;
    int turn = CameraFrames.sensorTurn(front, rotation);
    if (picture != null) {
      device.streaming(false);
      Object[] callbacks = picture;
      CameraParameters.Size size = parameters.size("picture-size");
      byte[] jpeg = callbacks[callbacks.length - 1] == null ? null : CameraFrames.jpeg(
          source.render(size.width(), size.height(), turn, false, frame),
          parameters.number("jpeg-quality"), parameters.number("rotation"));
      device.post(() -> deliverPicture(callbacks, jpeg));
      return Frame.JPEG;
    }
    if (!previewing) return Frame.IDLE;
    CameraParameters.Size size = parameters.size("preview-size");
    int w = size.width(), h = size.height();
    GuestSurface surface = producer;
    if (surface != null && surface.valid()) {
      int display = Math.floorMod(turn + (front ? -orientation : orientation), 360);
      Bitmaps.Pixels pixels = source.render(w, h, display, front, frame);
      surface.cameraFrame = true;
      surface.post(Bitmaps.pixels(pixels), w, h, w, time, null, true);
    }
    if (preview != null && !pending && (!buffered || !buffers.isEmpty())) {
      int length = CameraFrames.yuvSize(w, h);
      byte[] buffer = buffered ? buffers.remove() : new byte[length];
      byte[] data = buffer.length < length ? null : buffer;
      if (data != null) CameraFrames.yuv(source.render(w, h, turn, false, frame), data);
      pending = true;
      long ticket = generation;
      device.post(() -> {
        Object cb;
        synchronized (this) {
          if (device.closed || ticket != generation) return;
          pending = false;
          cb = preview;
          if (oneShot) preview = null;
        }
        vm.call(cb, "onPreviewFrame", "([B" + TYPE + ")V", data, device.peer);
      });
    }
    return Frame.PREVIEW;
  }

  private void deliverPicture(Object[] callbacks, byte[] jpeg) {
    for (int i = 0; i < callbacks.length; i++) {
      boolean last = i == callbacks.length - 1;
      synchronized (this) {
        if (device.closed || callbacks != picture) return;
        if (last) picture = null; // The JPEG callback can restart preview.
      }
      if (callbacks[i] == null) continue;
      if (i == 0) vm.call(callbacks[i], "onShutter", "()V");
      else vm.call(callbacks[i], "onPictureTaken", "([B" + TYPE + ")V", last ? jpeg : null, device.peer);
    }
  }
}
