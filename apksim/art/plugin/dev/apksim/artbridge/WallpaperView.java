package dev.apksim.artbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.os.IBinder;
import android.service.wallpaper.WallpaperService;
import android.view.SurfaceHolder;
import android.view.View;
import dalvik.system.PathClassLoader;
import dev.apksim.art.PluginWallpaper;
import dev.apksim.plugin.WatchFaceRenderer;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.file.Path;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** A plugin's bound wallpaper draws to a persistent surface. A runtime APK draws
 * through its AndroidX CanvasRenderer2 in a separate interpreter. */
final class WallpaperView extends View implements WatchFaceRenderer.Face, SurfaceHolder {
  final String packageName;
  private final Set<Callback> callbacks = new LinkedHashSet<>();
  private final WallpaperService.Engine engine;
  private final PluginWallpaper runtime;
  private BufferedImage frame;
  private Canvas locked;
  private boolean ambient;

  WallpaperView(Context app, IBinder binder, Path apk, String packageName, int w, int h) throws IOException {
    super(app);
    this.packageName = packageName;
    if (binder instanceof PathClassLoader.Binding dex) {
      runtime = dex.runtime.open(dex.name, apk, w, h);
      engine = null;
    } else if (binder instanceof WallpaperService.Binding service) {
      runtime = null;
      engine = service.create();
      frame = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB_PRE);
      try {
        engine.attach(this);
        engine.onSurfaceCreated(this);
        for (Callback c : List.copyOf(callbacks)) c.surfaceCreated(this);
        changed(w, h);
        engine.visibility(true);
        refresh();
      } catch (Throwable t) {
        close();
        throw t;
      }
    } else throw new IllegalArgumentException("unsupported wallpaper binding");
  }

  @Override public View view() { return this; }
  @Override public void ambient(boolean enabled) { ambient = enabled; refresh(); }
  @Override public void refresh() {
    if (engine != null) {
      engine.onSurfaceRedrawNeeded(this);
      for (Callback c : List.copyOf(callbacks)) if (c instanceof Callback2 cb) cb.surfaceRedrawNeeded(this);
    }
    invalidate();
  }
  @Override protected void onDraw(Canvas canvas) {
    canvas.post(runtime == null ? frame : runtime.render(getWidth(), getHeight(), ambient));
  }
  private void changed(int w, int h) {
    engine.onSurfaceChanged(this, 1, w, h);
    for (Callback c : List.copyOf(callbacks)) c.surfaceChanged(this, 1, w, h);
  }
  @Override protected void onSizeChanged(int w, int h, int oldWidth, int oldHeight) {
    if (engine == null || w == frame.getWidth() && h == frame.getHeight()) return;
    frame = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB_PRE);
    changed(w, h);
    refresh();
  }
  @Override public boolean clickAt(int x, int y) {
    if (engine != null) engine.tap(x, y);
    return engine != null;
  }
  @Override public void addCallback(Callback callback) { callbacks.add(callback); }
  @Override public void removeCallback(Callback callback) { callbacks.remove(callback); }
  @Override public Rect getSurfaceFrame() { return new Rect(0, 0, frame.getWidth(), frame.getHeight()); }
  @Override public synchronized Canvas lockCanvas() {
    if (locked != null) throw new IllegalStateException("surface already locked");
    return locked = new Canvas(frame);
  }
  @Override public synchronized void unlockCanvasAndPost(Canvas canvas) {
    if (canvas == null || canvas != locked) throw new IllegalArgumentException("not the locked canvas");
    locked.close();
    locked = null;
    invalidate();
  }
  @Override public void close() {
    if (runtime != null) { runtime.close(); return; }
    try {
      engine.visibility(false);
      engine.onSurfaceDestroyed(this);
      for (Callback c : List.copyOf(callbacks)) c.surfaceDestroyed(this);
    } finally {
      if (locked != null) locked.close();
      engine.onDestroy();
    }
  }
}
