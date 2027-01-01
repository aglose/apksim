package check;

import android.content.ComponentName;
import android.service.wallpaper.WallpaperService;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.WatchFaceRenderer;

/** A nested renderer that declines the format APK, leaving it to a bound wallpaper. */
public final class Wallpaper extends WallpaperService implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) {
    context.addBoundService(new ComponentName("check.wallpaper", getClass().getName()),
        i -> SERVICE_INTERFACE.equals(i.getAction()), this::onBind);
    context.addWatchFaceRenderer((app, resources) -> {
      if (resources.read("res/raw/watchface.xml") != null) return null;
      var root = new FrameLayout(app);
      root.setBackgroundColor(0xff000040);
      var group = new LinearLayout(app);
      group.setOrientation(LinearLayout.VERTICAL);
      root.addView(group, new FrameLayout.LayoutParams(200, 100, Gravity.CENTER));
      var child = new TextView(app);
      child.setText("Ready");
      child.setBackgroundColor(0xff00ffff);
      child.setOnClickListener(v -> {
        child.setText("Pressed");
        child.setBackgroundColor(0xff008000);
      });
      var stripe = new View(app);
      stripe.setBackgroundColor(0xffff0000);
      group.addView(stripe, new LinearLayout.LayoutParams(-1, 0, 1));
      group.addView(child, new LinearLayout.LayoutParams(300, 0, 3));
      var hidden = new TextView(app);
      hidden.setText("Hidden");
      hidden.setVisibility(View.GONE);
      group.addView(hidden);
      return new WatchFaceRenderer.Face() {
        @Override public View view() { return root; }
      };
    });
  }

  @Override public Engine onCreateEngine() {
    return new Engine() {
      private int color = 0xff000040;
      @Override public void onCreate(SurfaceHolder holder) { setTouchEventsEnabled(true); }
      @Override public void onSurfaceRedrawNeeded(SurfaceHolder holder) {
        if (!isVisible()) throw new IllegalStateException("hidden");
        var canvas = holder.lockCanvas();
        try { canvas.drawColor(color); } finally { holder.unlockCanvasAndPost(canvas); }
      }
      @Override public void onTouchEvent(MotionEvent event) {
        if (event.getAction() == MotionEvent.ACTION_UP && event.getX() == 40) {
          color = 0xff008000;
          onSurfaceRedrawNeeded(getSurfaceHolder());
        }
      }
      @Override public void onSurfaceDestroyed(SurfaceHolder holder) {
        if (!isVisible()) System.err.println("wallpaper surface released");
      }
      @Override public void onDestroy() { System.err.println("wallpaper engine released"); }
    };
  }
}
