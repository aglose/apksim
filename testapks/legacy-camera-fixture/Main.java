package dev.apksim.legacycamera;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.ImageFormat;
import android.graphics.SurfaceTexture;
import android.hardware.Camera;
import android.os.Bundle;
import android.os.Looper;
import android.util.Log;
import java.io.IOException;

/** Run with --camera fake --camera-sizes 160x120,64x48 --permissions grant. */
@SuppressWarnings("deprecation")
public final class Main extends Activity {
  private int frames;
  private boolean shutter;
  private SurfaceTexture texture;

  private static void check(boolean ok, String message) {
    if (!ok) throw new AssertionError(message);
  }

  @Override public void onCreate(Bundle state) {
    super.onCreate(state);
    int count = Camera.getNumberOfCameras();
    Log.i("legacycamera", "cameras " + count);
    check(count == 2, "expected two cameras, got " + count);
    Camera.CameraInfo info = new Camera.CameraInfo();
    Camera.getCameraInfo(1, info);
    check(info.facing == Camera.CameraInfo.CAMERA_FACING_FRONT && info.orientation == 270, "front");
    Camera.getCameraInfo(0, info);
    check(info.facing == Camera.CameraInfo.CAMERA_FACING_BACK && info.orientation == 90, "back");
    Camera camera = Camera.open();
    Camera.Parameters p = camera.getParameters();
    Camera.Size small = p.getSupportedPreviewSizes().get(1);
    check(small.width == 64 && small.height == 48, "custom size");
    p.setPreviewSize(small.width, small.height);
    p.setPictureSize(160, 120);
    p.setPreviewFormat(ImageFormat.NV21);
    p.setRotation(90);
    p.setFocusMode(Camera.Parameters.FOCUS_MODE_AUTO);
    camera.setParameters(p);
    p.setPreviewSize(160, 120);
    check(camera.getParameters().getPreviewSize().equals(small), "parameters must be copied");
    texture = new SurfaceTexture(false);
    try { camera.setPreviewTexture(texture); }
    catch (IOException e) { throw new AssertionError(e); }
    camera.setDisplayOrientation(90);
    byte[] buffer = new byte[64 * 48 * 3 / 2];
    camera.setPreviewCallbackWithBuffer((data, c) -> {
      check(Looper.myLooper() == Looper.getMainLooper() && c == camera, "callback target");
      check(data == buffer && data[0] != 0 && data[64 * 48] != 0, "NV21 in the supplied buffer");
      if (++frames == 1) c.addCallbackBuffer(buffer);
      else {
        texture.updateTexImage();
        check(texture.getTimestamp() > 0, "texture frame");
        c.setOneShotPreviewCallback((next, cam) -> {
          check(next != buffer && next.length == buffer.length, "one shot");
          cam.autoFocus((success, focused) -> {
            check(success, "focus");
            focused.takePicture(() -> shutter = true, null, this::picture);
          });
        });
      }
    });
    camera.addCallbackBuffer(buffer);
    camera.startPreview();
  }

  private void picture(byte[] jpeg, Camera camera) {
    check(shutter && frames == 2, "callback order");
    Bitmap image = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.length);
    check(image.getWidth() == 160 && image.getHeight() == 120, "JPEG size");
    image.recycle();
    camera.setPreviewCallback((data, c) -> {
      c.stopPreview();
      c.release();
      texture.release();
      Camera.open(1).release();
      Log.i("legacycamera", "preview and JPEG passed");
      finish();
    });
    camera.startPreview();
  }
}
