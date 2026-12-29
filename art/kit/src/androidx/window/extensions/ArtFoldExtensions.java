package androidx.window.extensions;

import android.app.Activity;
import android.content.Context;
import android.graphics.Rect;
import android.os.Handler;
import android.os.Looper;
import android.view.WindowManager;
import androidx.window.extensions.layout.DisplayFeature;
import androidx.window.extensions.layout.FoldingFeature;
import androidx.window.extensions.layout.WindowLayoutComponent;
import androidx.window.extensions.layout.WindowLayoutInfo;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;

/** Guest-side Jetpack WindowManager extensions backed by ART's ArtFold state. */
final class ArtFoldExtensions implements WindowExtensions, WindowLayoutComponent {
  static final ArtFoldExtensions INSTANCE = new ArtFoldExtensions();

  private static final class Listener {
    final Context context;
    final java.util.function.Consumer<WindowLayoutInfo> consumer;
    WindowLayoutInfo last;

    Listener(Context context, java.util.function.Consumer<WindowLayoutInfo> consumer) {
      this.context = context;
      this.consumer = consumer;
    }
  }

  private final Map<Object, Listener> listeners = new IdentityHashMap<>();

  private ArtFoldExtensions() {}

  private static native int vendorApiLevel();
  private static native int[] bounds(int w, int h);
  private static native boolean halfOpened();

  @Override
  public int getVendorApiLevel() {
    return vendorApiLevel();
  }

  @Override
  public WindowLayoutComponent getWindowLayoutComponent() {
    return this;
  }

  @Override
  public void addWindowLayoutInfoListener(Activity activity, java.util.function.Consumer<WindowLayoutInfo> consumer) {
    add(activity, consumer, consumer);
  }

  @Override
  public void removeWindowLayoutInfoListener(java.util.function.Consumer<WindowLayoutInfo> consumer) {
    remove(consumer);
  }

  @Override
  public void addWindowLayoutInfoListener(Context context,
      androidx.window.extensions.core.util.function.Consumer<WindowLayoutInfo> consumer) {
    add(context, consumer, consumer::accept);
  }

  @Override
  public void removeWindowLayoutInfoListener(androidx.window.extensions.core.util.function.Consumer<WindowLayoutInfo> consumer) {
    remove(consumer);
  }

  private void add(Context context, Object key, java.util.function.Consumer<WindowLayoutInfo> consumer) {
    final Listener l = new Listener(context, consumer);
    synchronized (listeners) {
      if (listeners.containsKey(key)) return;
      listeners.put(key, l);
    }
    onMain(() -> tell(l));
  }

  private void remove(Object key) {
    synchronized (listeners) {
      listeners.remove(key);
    }
  }

  static void notifyChanged() {
    INSTANCE.changed();
  }

  private void changed() {
    final List<Listener> all;
    synchronized (listeners) {
      listeners.values().removeIf(l -> l.context instanceof Activity && ((Activity) l.context).isDestroyed());
      all = new ArrayList<>(listeners.values());
    }
    onMain(() -> {
      for (Listener l : all) tell(l);
    });
  }

  private void tell(Listener l) {
    synchronized (listeners) {
      if (!listeners.containsValue(l)) return;
    }
    WindowLayoutInfo now = layout(l.context);
    if (now.equals(l.last)) return;
    l.last = now;
    try {
      l.consumer.accept(now);
    } catch (RuntimeException ignored) {
    }
  }

  private static WindowLayoutInfo layout(Context context) {
    List<DisplayFeature> features = new ArrayList<>();
    try {
      WindowManager wm = context.getSystemService(WindowManager.class);
      Rect window = wm.getCurrentWindowMetrics().getBounds();
      int[] flat = bounds(window.width(), window.height());
      if (flat != null && flat.length >= 4) {
        int state = halfOpened() ? FoldingFeature.STATE_HALF_OPENED : FoldingFeature.STATE_FLAT;
        for (int i = 0; i + 3 < flat.length; i += 4) {
          features.add(new FoldingFeature(new Rect(flat[i], flat[i + 1], flat[i + 2], flat[i + 3]),
              FoldingFeature.TYPE_FOLD, state));
        }
      }
    } catch (RuntimeException ignored) {
    }
    return new WindowLayoutInfo(features);
  }

  private static void onMain(Runnable r) {
    if (Looper.getMainLooper().isCurrentThread()) r.run();
    else new Handler(Looper.getMainLooper()).post(r);
  }
}
