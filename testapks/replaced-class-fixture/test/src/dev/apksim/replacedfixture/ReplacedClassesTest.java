package dev.apksim.replacedfixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.opengl.GLSurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TabHost;
import android.widget.VideoView;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;

/**
 * Each class made, used and finished in a test run, where a SurfaceView keeps Robolectric's holder: no surface comes up, so
 * the renderer is not called and the video is not prepared, and neither may throw or hold up the end of the activity.
 */
@SuppressWarnings("deprecation")
public class ReplacedClassesTest {
  private final Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();

  @Test
  public void aGlSurfaceViewPausesResumesAndGoes() {
    Activity activity = start(GlActivity.class);
    instrumentation.runOnMainSync(() -> {
      GLSurfaceView view = find(activity, GLSurfaceView.class);
      assertTrue(view.isAttachedToWindow());
      view.requestRender();
      view.onPause();  // waits for the GL thread
      view.onResume();
    });
    finish(activity);
  }

  @Test
  public void aVideoViewGoes() {
    Activity activity = start(VideoActivity.class);
    instrumentation.runOnMainSync(() -> {
      VideoView view = find(activity, VideoView.class);
      view.start();
      assertEquals(0, view.getCurrentPosition());
      view.stopPlayback();
    });
    finish(activity);
  }

  @Test
  public void aTabActivityShowsItsTabs() {
    TabsActivity activity = (TabsActivity) start(TabsActivity.class);
    instrumentation.runOnMainSync(() -> {
      TabHost host = activity.getTabHost();
      assertTrue(host.isAttachedToWindow());
      assertEquals(3, activity.getTabWidget().getTabCount());
      host.setCurrentTabByTag("two");
      assertTrue(host.getCurrentView() instanceof android.widget.TextView);
      host.setCurrentTabByTag("child");
      assertEquals(Child.class, activity.getCurrentActivity().getClass());
    });
    finish(activity);
  }

  private Activity start(Class<? extends Activity> type) {
    Intent intent = new Intent(instrumentation.getTargetContext(), type);
    return instrumentation.startActivitySync(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra("stay", true));
  }

  private void finish(Activity activity) {
    instrumentation.runOnMainSync(activity::finish);
    instrumentation.waitForIdleSync();
    assertTrue(activity.isFinishing());
    assertTrue(activity.isDestroyed());
  }

  private static <T extends View> T find(Activity activity, Class<T> type) {
    T found = find(activity.getWindow().getDecorView(), type);
    assertNotNull(found);
    return found;
  }

  private static <T extends View> T find(View view, Class<T> type) {
    if (type.isInstance(view)) return type.cast(view);
    if (!(view instanceof ViewGroup)) return null;
    ViewGroup group = (ViewGroup) view;
    for (int i = 0; i < group.getChildCount(); i++) {
      T found = find(group.getChildAt(i), type);
      if (found != null) return found;
    }
    return null;
  }
}
