package android.view;

import android.graphics.Canvas;
import android.graphics.Rect;

public interface SurfaceHolder {
  interface Callback {
    void surfaceCreated(SurfaceHolder holder);
    void surfaceChanged(SurfaceHolder holder, int format, int width, int height);
    void surfaceDestroyed(SurfaceHolder holder);
  }
  interface Callback2 extends Callback { void surfaceRedrawNeeded(SurfaceHolder holder); }
  void addCallback(Callback callback);
  void removeCallback(Callback callback);
  Rect getSurfaceFrame();
  Canvas lockCanvas();
  default Canvas lockCanvas(Rect dirty) { return lockCanvas(); }
  default Canvas lockHardwareCanvas() { return lockCanvas(); }
  void unlockCanvasAndPost(Canvas canvas);
}
