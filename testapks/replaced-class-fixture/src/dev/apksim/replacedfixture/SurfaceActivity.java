package dev.apksim.replacedfixture;

import android.app.Activity;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import java.util.ArrayDeque;

/**
 * What a SurfaceView's callbacks hear, and when: each hears surfaceCreated once for a surface and surfaceChanged once for a
 * size, whichever way it was added, in the frame and before anything is drawn, never inside addCallback or a draw. Each
 * step's line has what every callback heard since the step before. And the holder's Surface: one object for the view's life,
 * never null, valid only while there is a surface.
 */
public class SurfaceActivity extends Activity {
  private final Handler main = new Handler();
  private final ArrayDeque<Runnable> steps = new ArrayDeque<>();
  private final StringBuilder order = new StringBuilder();
  private boolean drawing;
  private boolean toldInDraw;

  /** Notes what it hears; [first] runs in its first surfaceCreated. */
  private class Heard implements SurfaceHolder.Callback {
    final String name;
    Runnable first;
    private String heard = "";

    Heard(String name, Runnable first) {
      this.name = name;
      this.first = first;
    }

    private void note(String what) {
      heard += " " + what;
      toldInDraw |= drawing;
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {
      note("created");
      Runnable r = first;
      first = null;
      if (r != null) r.run();
    }

    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
      note(width + "x" + height);
    }

    @Override public void surfaceDestroyed(SurfaceHolder holder) {
      note("destroyed");
    }

    String take() {
      String s = name + ":" + (heard.isEmpty() ? " nothing" : heard);
      heard = "";
      return s;
    }
  }

  /** Knows when it is drawing its views. */
  private class Root extends FrameLayout {
    Root(Context context) {
      super(context);
    }

    @Override protected void dispatchDraw(Canvas canvas) {
      if (order.length() < 40) order.append(" draw");
      boolean was = drawing;
      drawing = true;
      super.dispatchDraw(canvas);
      drawing = was;
    }
  }

  /** Reads its holder's Surface while it is attached, as Flutter's video_player does in a platform view. */
  private static class Reading extends SurfaceView {
    String attaching;

    Reading(Context context) {
      super(context);
    }

    @Override protected void onVisibilityChanged(View changed, int visibility) {
      super.onVisibilityChanged(changed, visibility);
      if (attaching == null) attaching = state(getHolder().getSurface());
    }
  }

  private static String state(Surface surface) {
    return surface == null ? "null" : surface.isValid() ? "valid" : "invalid";
  }

  /** Fills [surface] with [color]; whether [view] then shows it. */
  private static boolean shows(Surface surface, View view, int color) {
    if (surface == null || !surface.isValid()) return false;
    Canvas canvas = surface.lockCanvas(null);
    canvas.drawColor(color);
    surface.unlockCanvasAndPost(canvas);
    Bitmap picture = Bitmap.createBitmap(view.getWidth(), view.getHeight(), Bitmap.Config.ARGB_8888);
    view.draw(new Canvas(picture));
    return picture.getPixel(view.getWidth() / 2, view.getHeight() / 2) == color;
  }

  /** Lays its view out only as it is drawn, as Compose does when the size of a node cannot change its window's. */
  private static class LaidOutInDraw extends ViewGroup {
    LaidOutInDraw(Context context) {
      super(context);
    }

    @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {}

    @Override protected void dispatchDraw(Canvas canvas) {
      View view = getChildAt(0);
      view.measure(View.MeasureSpec.makeMeasureSpec(200, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(100, View.MeasureSpec.EXACTLY));
      view.layout(0, 0, 200, 100);
      super.dispatchDraw(canvas);
    }
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    Reading view = new Reading(this);
    SurfaceHolder holder = view.getHolder();
    Surface surface = holder.getSurface();
    StringBuilder life = new StringBuilder("made " + state(surface));
    Heard nested = new Heard("added in surfaceCreated", null);
    Heard early = new Heard("early", () -> {
      order.append(" created");
      main.post(() -> order.append(" message"));
      holder.addCallback(nested);
    });
    Heard twice = new Heard("added twice", null);
    Heard late = new Heard("late", null);
    Heard gone = new Heard("gone", null);
    holder.addCallback(early);
    holder.addCallback(twice);
    holder.removeCallback(twice);
    holder.addCallback(twice);
    Root root = new Root(this);
    root.addView(view, new FrameLayout.LayoutParams(400, 300));
    setContentView(root);

    step(() -> {
      say("shown", early, twice, nested);
      Say.line("order:" + order.substring(0, Math.min(order.length(), " created draw message".length())));
      life.append(" | attaching ").append(view.attaching).append(" | shown ").append(state(surface))
          .append(", the same ").append(surface == holder.getSurface()).append(", shows a drawing ").append(shows(surface, view, Color.RED));
      holder.addCallback(late);
      say("in addCallback", late);
    });
    step(() -> {
      say("added late", late, early);
      holder.removeCallback(early);
      holder.addCallback(early);
    });
    step(() -> {
      say("removed and added again", early, late);
      view.setLayoutParams(new FrameLayout.LayoutParams(500, 300));
    });
    step(() -> {
      say("resized", early, twice, nested, late);
      holder.setFixedSize(640, 480);
    });
    step(() -> {
      say("fixed size", early, twice, nested, late);
      holder.addCallback(gone);
      holder.removeCallback(gone);
      holder.removeCallback(nested);
      root.removeView(view);
      life.append(" | out of the window ").append(state(holder.getSurface()));
      root.addView(view);
      holder.addCallback(nested);
    });
    step(() -> {
      say("left the window and came back", early, twice, nested, late, gone);
      Say.line("its Surface | " + life + " | back " + state(surface) + ", the same " + (surface == holder.getSurface())
          + ", shows a drawing " + shows(surface, view, Color.BLUE) + " |");
      holder.removeCallback(early);
      view.setVisibility(View.INVISIBLE);
    });
    step(() -> {
      say("hidden", early);
      view.setVisibility(View.VISIBLE);
      holder.addCallback(early);
    });
    SurfaceView inDraw = new SurfaceView(this);
    Heard drawn = new Heard("callback", null);
    SurfaceView leaving = new SurfaceView(this);
    Heard leaves = new Heard("callback", () -> root.removeView(leaving));
    step(() -> {
      say("shown again", early);
      holder.removeCallback(early);
      getWindow().getDecorView().setVisibility(View.INVISIBLE);  // as a stopped activity's window is
    });
    step(() -> {
      say("window hidden", early);
      getWindow().getDecorView().setVisibility(View.VISIBLE);
      holder.addCallback(early);
    });
    step(() -> {
      say("window shown again", early);
      view.setVisibility(View.GONE);
      holder.removeCallback(early);
    });
    step(() -> {
      say("hidden, then removed", early, twice);
      holder.addCallback(early);
      view.setVisibility(View.VISIBLE);
    });
    step(() -> {
      say("added, then shown", early, twice);
      inDraw.getHolder().addCallback(drawn);
      LaidOutInDraw parent = new LaidOutInDraw(this);
      parent.addView(inDraw);
      root.addView(parent, new FrameLayout.LayoutParams(200, 100));
    });
    step(() -> {
      say("laid out in the draw", drawn);
      leaving.getHolder().addCallback(leaves);
      root.addView(leaving, new FrameLayout.LayoutParams(50, 50));
    });
    step(() -> {
      say("removed in surfaceCreated", leaves);
      Say.line("told inside a draw " + toldInDraw);
      finishAndRemoveTask();
    });
    next();
  }

  private void step(Runnable r) {
    steps.add(r);
  }

  private void next() {
    main.postDelayed(() -> {
      steps.remove().run();
      if (!steps.isEmpty()) next();
    }, 300);
  }

  private static void say(String step, Heard... callbacks) {
    StringBuilder s = new StringBuilder(step).append(" |");
    for (Heard c : callbacks) s.append(' ').append(c.take()).append(" |");
    Say.line(s.toString());
  }
}
