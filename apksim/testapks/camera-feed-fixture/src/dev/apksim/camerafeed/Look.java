package dev.apksim.camerafeed;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.ImageFormat;
import android.hardware.Camera;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.media.Image;
import android.media.ImageReader;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.provider.MediaStore;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.nio.ByteBuffer;
import java.util.List;

/** Looks through a camera and shows the mean colour of what it sees, for scripts/camera-check.py. */
public final class Look extends Activity {
  private static final int WIDTH = 640, HEIGHT = 480;
  private TextView shown;
  private Handler worker;
  private CameraDevice device;
  private ImageReader reader;
  private Camera old;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    HandlerThread thread = new HandlerThread("frames");
    thread.start();
    worker = new Handler(thread.getLooper());
    LinearLayout column = new LinearLayout(this);
    column.setOrientation(LinearLayout.VERTICAL);
    button(column, "Back", () -> camera2("0"));
    button(column, "Front", () -> camera2("1"));
    button(column, "Old", this::old);
    button(column, "Close", this::close);
    button(column, "Photo", () -> startActivityForResult(new Intent(MediaStore.ACTION_IMAGE_CAPTURE), 1));
    shown = new TextView(this);
    shown.setText("nothing");
    column.addView(shown);
    setContentView(column);
  }

  private void button(LinearLayout column, String text, Runnable pressed) {
    Button b = new Button(this);
    b.setAllCaps(false);
    b.setText(text);
    b.setOnClickListener(v -> pressed.run());
    column.addView(b);
  }

  private void show(String text) {
    runOnUiThread(() -> shown.setText(text));
  }

  private void close() {
    if (device != null) device.close();
    if (reader != null) reader.close();
    if (old != null) old.release();
    device = null;
    reader = null;
    old = null;
    worker.post(() -> show("nothing"));
  }

  private void camera2(String id) {
    close();
    ImageReader frames = reader = ImageReader.newInstance(WIDTH, HEIGHT, ImageFormat.YUV_420_888, 2);
    frames.setOnImageAvailableListener(r -> {
      try (Image image = r.acquireLatestImage()) {
        if (image == null) return;
        Image.Plane[] p = image.getPlanes();
        show("camera " + id + " " + colour(mean(p[0], WIDTH, HEIGHT), mean(p[1], WIDTH / 2, HEIGHT / 2), mean(p[2], WIDTH / 2, HEIGHT / 2)));
      } catch (IllegalStateException e) {
        // closed meanwhile
      }
    }, worker);
    try {
      getSystemService(CameraManager.class).openCamera(id, new CameraDevice.StateCallback() {
        @Override public void onOpened(CameraDevice camera) {
          device = camera;
          try {
            camera.createCaptureSession(List.of(frames.getSurface()), new CameraCaptureSession.StateCallback() {
              @Override public void onConfigured(CameraCaptureSession session) {
                try {
                  CaptureRequest.Builder request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
                  request.addTarget(frames.getSurface());
                  session.setRepeatingRequest(request.build(), null, null);
                } catch (Exception e) {
                  show(e.toString());
                }
              }

              @Override public void onConfigureFailed(CameraCaptureSession session) { show("not configured"); }
            }, null);
          } catch (Exception e) {
            show(e.toString());
          }
        }

        @Override public void onDisconnected(CameraDevice camera) { camera.close(); }
        @Override public void onError(CameraDevice camera, int error) { show("error " + error); }
      }, null);
    } catch (Exception e) {
      show(e.toString());
    }
  }

  /** android.hardware.Camera, whose preview frames are NV21. */
  private void old() {
    close();
    old = Camera.open(0);
    Camera.Parameters p = old.getParameters();
    p.setPreviewSize(WIDTH, HEIGHT);
    old.setParameters(p);
    old.setPreviewCallback((data, camera) -> {
      int n = WIDTH * HEIGHT;
      long y = 0, u = 0, v = 0;
      for (int i = 0; i < n; i++) y += data[i] & 255;
      for (int i = n; i < data.length; i += 2) {
        v += data[i] & 255;
        u += data[i + 1] & 255;
      }
      show("old camera " + colour((double) y / n, u / (n / 4.0), v / (n / 4.0)));
    });
    old.startPreview();
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    Bitmap photo = data == null ? null : data.getParcelableExtra("data");
    if (photo == null) {
      show("no photo");
      return;
    }
    int p = photo.getPixel(photo.getWidth() / 2, photo.getHeight() / 2);
    show(String.format("photo #%06x", p & 0xffffff));
  }

  private static double mean(Image.Plane plane, int width, int height) {
    ByteBuffer bytes = plane.getBuffer();
    long sum = 0;
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) sum += bytes.get(y * plane.getRowStride() + x * plane.getPixelStride()) & 255;
    }
    return (double) sum / (width * height);
  }

  /** Limited-range BT.601. */
  private static String colour(double y, double u, double v) {
    double l = 1.164 * (y - 16), cb = u - 128, cr = v - 128;
    return String.format("#%02x%02x%02x", level(l + 1.596 * cr), level(l - 0.813 * cr - 0.392 * cb), level(l + 2.017 * cb));
  }

  private static int level(double v) {
    return (int) Math.max(0, Math.min(255, Math.round(v)));
  }
}
