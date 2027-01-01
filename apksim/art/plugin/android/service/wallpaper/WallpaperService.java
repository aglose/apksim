package android.service.wallpaper;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.view.MotionEvent;
import android.view.SurfaceHolder;

public abstract class WallpaperService extends Service {
  public static final String SERVICE_INTERFACE = "android.service.wallpaper.WallpaperService";
  public abstract Engine onCreateEngine();
  @Override public final IBinder onBind(Intent intent) { return new Binding(); }
  public final class Binding extends Binder {
    public Engine create() { return onCreateEngine(); }
  }

  public class Engine {
    private SurfaceHolder holder;
    private boolean visible, touch;
    public final SurfaceHolder getSurfaceHolder() { return holder; }
    public final boolean isVisible() { return visible; }
    public final boolean isPreview() { return false; }
    public final void setTouchEventsEnabled(boolean enabled) { touch = enabled; }
    public final void attach(SurfaceHolder surface) { holder = surface; onCreate(surface); }
    public final void visibility(boolean value) { visible = value; onVisibilityChanged(value); }
    public final void tap(int x, int y) {
      if (!touch) return;
      onTouchEvent(new MotionEvent(MotionEvent.ACTION_DOWN, x, y));
      onTouchEvent(new MotionEvent(MotionEvent.ACTION_UP, x, y));
    }
    public void onCreate(SurfaceHolder holder) {}
    public void onSurfaceCreated(SurfaceHolder holder) {}
    public void onSurfaceChanged(SurfaceHolder holder, int format, int width, int height) {}
    public void onSurfaceRedrawNeeded(SurfaceHolder holder) {}
    public void onVisibilityChanged(boolean visible) {}
    public void onTouchEvent(MotionEvent event) {}
    public void onSurfaceDestroyed(SurfaceHolder holder) {}
    public void onDestroy() {}
  }
}
