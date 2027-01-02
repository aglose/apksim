package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Part.log;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.media.Image;
import android.media.ImageReader;
import android.media.ImageWriter;
import android.os.Bundle;
import android.os.Handler;
import android.view.PixelCopy;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.TextureView;
import android.widget.FrameLayout;
import java.nio.ByteBuffer;

/** A game's way to draw: a thread that paints a SurfaceView, a Surface over a TextureView, and frames through an image reader and writer. */
public class Draws extends Activity {
  private final Handler handler = new Handler();
  private SurfaceView view;
  private TextureView texture;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    FrameLayout all = new FrameLayout(this);
    view = new SurfaceView(this);
    texture = new TextureView(this);
    all.addView(view, new FrameLayout.LayoutParams(200, 100));
    all.addView(texture, new FrameLayout.LayoutParams(60, 40, 0x55));
    setContentView(all);
    log("before " + view.getHolder().lockCanvas() + " " + view.getHolder().getSurface().isValid());
    view.getHolder().addCallback(new SurfaceHolder.Callback() {
      @Override public void surfaceCreated(SurfaceHolder h) { log("created " + h.getSurface().isValid() + " " + h.isCreating()); }
      @Override public void surfaceChanged(SurfaceHolder h, int format, int width, int height) {
        log("changed " + width + "x" + height + " " + h.getSurfaceFrame());
        new Thread(() -> game(h)).start();
      }
      @Override public void surfaceDestroyed(SurfaceHolder h) { log("destroyed"); }
    });
  }

  private void game(SurfaceHolder h) {
    for (int i = 0; i < 3; i++) {
      Canvas c = h.lockCanvas();
      if (i == 0) log("canvas " + c.getWidth() + "x" + c.getHeight() + " " + c.isHardwareAccelerated());
      c.drawColor(Color.rgb(i * 40, 0, 200));
      h.unlockCanvasAndPost(c);
    }
    Rect dirty = new Rect(10, 10, 20, 20);
    Canvas c = h.lockCanvas(dirty);
    c.drawColor(Color.GREEN); // only inside the rectangle
    h.unlockCanvasAndPost(c);
    log("dirty " + dirty);
    Canvas hard = h.getSurface().lockHardwareCanvas();
    log("hard " + hard.isHardwareAccelerated());
    hard.drawColor(Color.rgb(80, 0, 200));
    Paint green = new Paint();
    green.setColor(Color.GREEN);
    hard.drawRect(10, 10, 20, 20, green);
    h.getSurface().unlockCanvasAndPost(hard);
    handler.post(this::look);
  }

  private void look() {
    Bitmap b = Bitmap.createBitmap(200, 100, Bitmap.Config.ARGB_8888);
    PixelCopy.request(view, b, result -> {
      log("copied " + result + " " + Integer.toHexString(b.getPixel(5, 5)) + " " + Integer.toHexString(b.getPixel(15, 15)) + " " + Integer.toHexString(b.getPixel(190, 90)));
      window();
    }, handler);
  }

  private void window() {
    texture.getRootView().setBackgroundColor(Color.rgb(1, 2, 3));
    Bitmap b = Bitmap.createBitmap(50, 50, Bitmap.Config.ARGB_8888);
    texture.post(() -> PixelCopy.request(getWindow(), new Rect(300, 600, 400, 700), b, result -> {
      log("window " + result + " " + Integer.toHexString(b.getPixel(25, 25)));
      texture();
    }, handler));
  }

  private void texture() {
    texture.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
      @Override public void onSurfaceTextureAvailable(SurfaceTexture t, int w, int h) {}
      @Override public void onSurfaceTextureSizeChanged(SurfaceTexture t, int w, int h) {}
      @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { return true; }
      @Override public void onSurfaceTextureUpdated(SurfaceTexture t) {
        texture.setSurfaceTextureListener(null);
        log("updated " + Integer.toHexString(texture.getBitmap().getPixel(3, 3)));
        handler.post(Draws.this::images);
      }
    });
    Surface s = new Surface(texture.getSurfaceTexture());
    Canvas c = s.lockCanvas(null);
    log("texture " + c.getWidth() + "x" + c.getHeight() + " " + s.isValid());
    c.drawColor(Color.YELLOW);
    s.unlockCanvasAndPost(c);
    texture.invalidate();
  }

  private void images() {
    ImageReader r = ImageReader.newInstance(4, 2, PixelFormat.RGBA_8888, 2);
    r.setOnImageAvailableListener(from -> {
      Image i = from.acquireNextImage();
      ByteBuffer b = i.getPlanes()[0].getBuffer();
      int second = i.getPlanes()[0].getRowStride();
      log("image " + i.getWidth() + "x" + i.getHeight() + " " + b.get(0) + " " + b.get(1) + " " + b.get(second) + " " + b.get(3));
      i.close();
      from.close();
      finish();
    }, handler);
    ImageWriter w = ImageWriter.newInstance(r.getSurface(), 1);
    Image i = w.dequeueInputImage();
    ByteBuffer b = i.getPlanes()[0].getBuffer();
    int stride = i.getPlanes()[0].getRowStride();
    for (int y = 0; y < 2; y++) for (int x = 0; x < 4; x++) {
      b.put(y * stride + x * 4, (byte) (y == 0 ? 9 : 7));
      b.put(y * stride + x * 4 + 1, (byte) 5);
      b.put(y * stride + x * 4 + 3, (byte) -1);
    }
    w.queueInputImage(i);
  }
}
