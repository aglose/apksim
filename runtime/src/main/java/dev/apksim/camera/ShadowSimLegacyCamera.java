package dev.apksim.camera;

import android.graphics.Bitmap;
import android.graphics.SurfaceTexture;
import android.hardware.Camera;
import android.hardware.Camera.*;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import android.view.SurfaceHolder;
import dev.apksim.Cameras;
import dev.apksim.video.SurfaceTarget;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowCamera;

/** The pre-Camera2 API uses the same cameras, simulated scene, sensor thread and availability callbacks as Camera2. */
@SuppressWarnings("deprecation")
@Implements(Camera.class)
public class ShadowSimLegacyCamera extends ShadowCamera {
  private Camera camera;
  private String id;
  private Handler handler;
  private Parameters parameters;
  private boolean released = true, previewing;
  private int orientation;
  private SurfaceTarget.Producer surface;
  private SurfaceTarget texture;
  private ErrorCallback error;
  private PreviewCallback preview;
  private boolean buffered, oneShot, pending;
  private final ArrayDeque<byte[]> buffers = new ArrayDeque<>();
  private long generation, focus, timestamp;
  private record Picture(ShutterCallback shutter, PictureCallback raw, PictureCallback postview, PictureCallback jpeg) {}
  private Picture picture;

  @Implementation protected static int getNumberOfCameras() { return Cameras.fake() ? 2 : 0; }

  private static void checkId(int id) {
    if (id < 0 || id >= getNumberOfCameras()) throw new RuntimeException("Unknown camera ID " + id);
  }

  @Implementation protected static void getCameraInfo(int id, CameraInfo info) {
    checkId(id);
    info.facing = id == 0 ? CameraInfo.CAMERA_FACING_BACK : CameraInfo.CAMERA_FACING_FRONT;
    info.orientation = id == 0 ? 90 : 270;
    info.canDisableShutterSound = true;
  }

  @Implementation protected static Camera open() { return Cameras.fake() ? open(0) : null; }

  @Implementation protected static Camera open(int index) {
    checkId(index);
    String id = Integer.toString(index);
    ShadowSimCameraManager.checkPermission(id);
    Camera camera = Shadow.newInstanceOf(Camera.class);
    ShadowSimLegacyCamera device = Shadow.extract(camera);
    device.id = id;
    device.camera = camera;
    device.handler = new Handler(Looper.myLooper() != null ? Looper.myLooper() : Looper.getMainLooper());
    device.parameters = device.defaults();
    device.released = false;
    ShadowSimCameraManager.announce(id, device, false);
    return camera;
  }

  private static List<String> sizes() {
    return java.util.Arrays.stream(FakeCamera.sizes()).map(s -> s[0] + "x" + s[1]).toList();
  }

  private Parameters defaults() {
    Parameters p = super.getParameters();
    List<String> sizes = sizes();
    String all = String.join(",", sizes);
    p.unflatten("preview-size=" + sizes.getLast() + ";preview-size-values=" + all
        + ";picture-size=" + sizes.getFirst() + ";picture-size-values=" + all
        + ";video-size=" + sizes.getLast() + ";video-size-values=" + all
        + ";preview-format=yuv420sp;preview-format-values=yuv420sp;picture-format=jpeg;picture-format-values=jpeg"
        + ";jpeg-quality=95;rotation=0;preview-frame-rate=30;preview-frame-rate-values=30"
        + ";preview-fps-range=30000,30000;preview-fps-range-values=(15000,30000),(30000,30000)"
        + ";focus-mode=auto;focus-mode-values=auto,continuous-picture,continuous-video,fixed"
        + ";whitebalance=auto;whitebalance-values=auto;flash-mode=off;flash-mode-values=off");
    return p;
  }

  private void checkOpen() {
    if (released) throw new RuntimeException("Camera was released");
  }

  private static int degrees(int angle) {
    if (angle < 0 || angle >= 360 || angle % 90 != 0) throw new IllegalArgumentException("Invalid rotation " + angle);
    return angle;
  }

  @Implementation @Override protected synchronized Parameters getParameters() {
    checkOpen();
    return Camera.getParametersCopy(parameters);
  }

  @Implementation @Override protected synchronized void setParameters(Parameters values) {
    checkOpen();
    // Validate the snapshot against the device, never against a caller's editable lists of supported sizes.
    Parameters p = Camera.getParametersCopy(values);
    List<String> sizes = sizes();
    if (!sizes.contains(p.get("preview-size")) || !sizes.contains(p.get("picture-size"))
        || !"yuv420sp".equals(p.get("preview-format")) || !"jpeg".equals(p.get("picture-format"))
        || !List.of("auto", "continuous-picture", "continuous-video", "fixed").contains(p.getFocusMode())
        || !"off".equals(p.getFlashMode()) || p.getJpegQuality() < 1 || p.getJpegQuality() > 100
        || p.getPreviewFrameRate() != FakeCamera.FPS
        || !List.of("15000,30000", "30000,30000").contains(p.get("preview-fps-range"))) {
      throw new RuntimeException("setParameters failed");
    }
    degrees(p.getInt("rotation"));
    parameters = p;
  }

  @Implementation @Override protected synchronized void setDisplayOrientation(int angle) {
    checkOpen();
    orientation = degrees(angle);
  }

  @Implementation @Override protected void setPreviewDisplay(SurfaceHolder holder) {
    setPreviewSurface(holder == null ? null : holder.getSurface());
  }

  @Implementation protected synchronized void setPreviewSurface(Surface target) {
    checkOpen();
    surface = target == null ? null : new SurfaceTarget.Producer(target);
    texture = null;
  }

  @Implementation protected synchronized void setPreviewTexture(SurfaceTexture target) {
    checkOpen();
    surface = null;
    texture = target == null ? null : new SurfaceTarget(null, target);
  }

  @Implementation @Override protected void setPreviewCallback(PreviewCallback cb) { callback(cb, false, false); }
  @Implementation @Override protected void setOneShotPreviewCallback(PreviewCallback cb) { callback(cb, true, false); }
  @Implementation @Override protected void setPreviewCallbackWithBuffer(PreviewCallback cb) { callback(cb, false, true); }

  private synchronized void callback(PreviewCallback cb, boolean once, boolean withBuffer) {
    checkOpen();
    preview = cb;
    oneShot = once;
    buffered = withBuffer;
    if (!buffered || cb == null) buffers.clear();
    generation++;
    pending = false;
  }

  @Implementation @Override protected synchronized void addCallbackBuffer(byte[] buffer) {
    checkOpen();
    if (buffer != null) buffers.add(buffer);
  }

  @Implementation @Override protected synchronized void startPreview() {
    checkOpen();
    if (picture != null) throw new RuntimeException("Capture in progress");
    previewing = true;
    FakeCamera.streaming(this, true);
  }

  @Implementation protected synchronized boolean previewEnabled() { checkOpen(); return previewing; }

  private void stop() {
    previewing = pending = false;
    generation++;
    focus++;
  }

  @Implementation @Override protected synchronized void stopPreview() {
    checkOpen();
    stop();
    picture = null;
    FakeCamera.streaming(this, false);
  }

  @Implementation @Override protected void release() {
    synchronized (this) {
      if (released) return;
      stopPreview();
      released = true;
      preview = null;
      error = null;
      surface = null;
      texture = null;
      buffers.clear();
    }
    ShadowSimCameraManager.announce(id, this, true);
  }

  synchronized void disconnected() {
    ErrorCallback cb = error;
    release();
    if (cb != null) handler.post(() -> cb.onError(Camera.CAMERA_ERROR_SERVER_DIED, camera));
  }

  @Implementation protected synchronized void setErrorCallback(ErrorCallback cb) { checkOpen(); error = cb; }
  @Implementation protected synchronized void lock() { checkOpen(); }
  @Implementation @Override protected synchronized void unlock() { checkOpen(); }
  @Implementation @Override protected synchronized void reconnect() { checkOpen(); }
  @Implementation @Override protected synchronized boolean enableShutterSound(boolean on) { checkOpen(); return true; }

  @Implementation @Override protected synchronized void autoFocus(AutoFocusCallback cb) {
    checkOpen();
    long ticket = ++focus;
    if (cb != null) handler.post(() -> {
      synchronized (this) { if (released || ticket != focus) return; }
      cb.onAutoFocus(true, camera);
    });
  }

  @Implementation @Override protected synchronized void cancelAutoFocus() { checkOpen(); focus++; }

  @Implementation @Override protected void takePicture(ShutterCallback shutter, PictureCallback raw, PictureCallback jpeg) {
    takePicture(shutter, raw, null, jpeg);
  }

  @Implementation protected synchronized void takePicture(ShutterCallback shutter, PictureCallback raw,
      PictureCallback postview, PictureCallback jpeg) {
    checkOpen();
    if (!previewing) throw new RuntimeException("Camera preview not running");
    stop();
    picture = new Picture(shutter, raw, postview, jpeg);
  }

  /** Called by the camera thread. Queue at most one preview callback behind a busy app looper. */
  synchronized void frame(long n, long wall, long now) {
    if (released || (!previewing && picture == null)) return;
    FakeCamera.frames.incrementAndGet();
    int rotation = FakeCamera.imageRotation(id);
    if (picture != null) {
      FakeCamera.streaming(this, false);
      Picture shot = picture;
      byte[] jpeg = shot.jpeg == null ? null : jpeg(rotation, n, wall);
      handler.post(() -> deliver(shot, jpeg));
      return;
    }
    Size size = parameters.getPreviewSize();
    int w = size.width, h = size.height;
    SurfaceTarget target = texture != null ? texture : surface == null ? null : surface.target();
    if (target != null && target.texture() != null && target.open()) {
      int turn = Math.floorMod((id.equals("1") ? -orientation : orientation) - rotation, 360);
      timestamp = Math.max(now, timestamp + 1);
      FakeCamera.preview(target.texture(), id, w, h, turn, n, wall, timestamp);
    }
    if (preview == null || pending || (buffered && buffers.isEmpty())) return;
    int length = w * h + 2 * ((w + 1) / 2) * ((h + 1) / 2);
    byte[] buffer = buffered ? buffers.remove() : new byte[length];
    byte[] data = buffer.length < length ? null : buffer;
    if (data != null) ShadowSimImageReader.yuv(FakeCamera.raw(w, h, rotation, n, wall), w, h, ByteBuffer.wrap(data));
    long ticket = generation;
    pending = handler.post(() -> {
      PreviewCallback cb;
      synchronized (this) {
        if (ticket != generation) return;
        pending = false;
        cb = preview;
        if (oneShot) preview = null;
      }
      cb.onPreviewFrame(data, camera);
    });
  }

  private byte[] jpeg(int rotation, long n, long wall) {
    Size size = parameters.getPictureSize();
    Bitmap raw = FakeCamera.raw(size.width, size.height, rotation, n, wall);
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    if (!raw.compress(Bitmap.CompressFormat.JPEG, parameters.getJpegQuality(), out)) return null;
    FakeCamera.images.incrementAndGet();
    return ShadowSimImageReader.withOrientation(out.toByteArray(), parameters.getInt("rotation"));
  }

  private void deliver(Picture shot, byte[] jpeg) {
    synchronized (this) { if (shot != picture) return; }
    if (shot.shutter != null) shot.shutter.onShutter();
    synchronized (this) { if (shot != picture) return; }
    if (shot.raw != null) shot.raw.onPictureTaken(null, camera);
    synchronized (this) { if (shot != picture) return; }
    if (shot.postview != null) shot.postview.onPictureTaken(null, camera);
    synchronized (this) {
      if (shot != picture) return;
      picture = null; // The JPEG callback can restart preview.
    }
    if (shot.jpeg != null) shot.jpeg.onPictureTaken(jpeg, camera);
  }
}
