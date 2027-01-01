package android.service.wallpaper;

import android.app.Service;
import android.app.WallpaperColors;
import android.content.Context;
import android.content.Intent;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.WindowInsets;
import java.io.FileDescriptor;
import java.io.PrintWriter;

/** Minimal Android WallpaperService + Engine in ART kit for live watch faces ({@code WatchFaceService}). */
public abstract class WallpaperService extends Service {
  public static final String SERVICE_INTERFACE = "android.service.wallpaper.WallpaperService";
  public static final String SERVICE_META_DATA = "android.service.wallpaper";

  private final IBinder binder = new WallpaperBinder();

  private final class WallpaperBinder extends Binder {
    WallpaperService service() { return WallpaperService.this; }
  }

  public WallpaperService() {}

  @Override
  public void onCreate() {
    super.onCreate();
  }

  @Override
  public void onDestroy() {
    super.onDestroy();
  }

  @Override
  public IBinder onBind(Intent intent) {
    return binder;
  }

  public abstract Engine onCreateEngine();

  /** Called by ART host launcher to attach a host-managed {@link SurfaceHolder} to a new engine. */
  public Engine createAttachedEngine(SurfaceHolder holder, int width, int height) {
    return createAttachedEngine(holder, width, height, true);
  }

  /** Called by ART host launcher to attach a host-managed {@link SurfaceHolder} with the host's current visibility. */
  public Engine createAttachedEngine(SurfaceHolder holder, int width, int height, boolean visible) {
    Engine engine = onCreateEngine();
    if (engine == null) return null;
    engine.attachToSurface(holder, width, height, visible);
    return engine;
  }

  public class Engine {
    private SurfaceHolder surfaceHolder;
    private boolean visible;
    private boolean preview;
    private boolean touchEventsEnabled;
    private boolean offsetNotificationsEnabled;
    private boolean surfaceCreated;

    public Engine() {}

    public SurfaceHolder getSurfaceHolder() {
      return surfaceHolder;
    }

    public int getDesiredMinimumWidth() {
      return surfaceHolder != null && surfaceHolder.getSurfaceFrame() != null
          ? surfaceHolder.getSurfaceFrame().width() : 0;
    }

    public int getDesiredMinimumHeight() {
      return surfaceHolder != null && surfaceHolder.getSurfaceFrame() != null
          ? surfaceHolder.getSurfaceFrame().height() : 0;
    }

    public boolean isVisible() {
      return visible;
    }

    public boolean isPreview() {
      return preview;
    }

    public boolean isInAmbientMode() {
      return false;
    }

    public Context getDisplayContext() {
      return WallpaperService.this;
    }

    public void setTouchEventsEnabled(boolean enabled) {
      this.touchEventsEnabled = enabled;
    }

    public void setOffsetNotificationsEnabled(boolean enabled) {
      this.offsetNotificationsEnabled = enabled;
    }

    public void setFixedSizeAllowed(boolean allowed) {}

    public void notifyColorsChanged() {}

    public WallpaperColors onComputeColors() {
      return null;
    }

    public void onCreate(SurfaceHolder surfaceHolder) {}

    public void onDestroy() {}

    public void onVisibilityChanged(boolean visible) {}

    public void onApplyWindowInsets(WindowInsets insets) {}

    public void onTouchEvent(MotionEvent event) {}

    public void onOffsetsChanged(float xOffset, float yOffset, float xOffsetStep, float yOffsetStep,
        int xPixelOffset, int yPixelOffset) {}

    public Bundle onCommand(String action, int x, int y, int z, Bundle extras, boolean resultRequested) {
      return null;
    }

    public void onDesiredSizeChanged(int desiredWidth, int desiredHeight) {}

    public void onSurfaceChanged(SurfaceHolder holder, int format, int width, int height) {}

    public void onSurfaceRedrawNeeded(SurfaceHolder holder) {}

    public void onSurfaceCreated(SurfaceHolder holder) {}

    public void onSurfaceDestroyed(SurfaceHolder holder) {}

    protected void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {}

    /** Host-driven lifecycle entry points used by ART's {@code ArtWearWatchFaces}. */
    public void attachToSurface(SurfaceHolder holder, int width, int height) {
      attachToSurface(holder, width, height, true);
    }

    public void attachToSurface(SurfaceHolder holder, int width, int height, boolean visible) {
      this.surfaceHolder = holder;
      onCreate(holder);
      if (!surfaceCreated) {
        surfaceCreated = true;
        onSurfaceCreated(holder);
      }
      onSurfaceChanged(holder, 1 /* RGBA_8888 */, width, height);
      onSurfaceRedrawNeeded(holder);
      setHostVisible(visible);
    }

    public void setHostVisible(boolean v) {
      if (this.visible == v) return;
      this.visible = v;
      onVisibilityChanged(v);
    }

    public void detachFromSurface() {
      setHostVisible(false);
      if (surfaceCreated && surfaceHolder != null) {
        surfaceCreated = false;
        onSurfaceDestroyed(surfaceHolder);
      }
      onDestroy();
    }
  }
}
