package dev.apksim.replacedfixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.opengl.GLSurfaceView;
import android.view.Surface;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TabHost;
import android.widget.VideoView;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;

/**
 * Each class made, used and finished in a test run, where a SurfaceView keeps Robolectric's holder: no surface comes up, so
 * the renderer is not called and the video is not prepared, and neither may throw or hold up the end of the activity. The
 * holder's Surface is an invalid one there, never null. And a TextureView, which does get one there.
 */
@SuppressWarnings("deprecation")
public class ReplacedClassesTest {
  /** Frames drawn while the main thread is busy, and as many as an idle wait that does not end would see: seconds of them. */
  private static final int BUSY = 30;
  private static final int ENDLESS = 600;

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

  /** What a player that asks while its view is being attached needs (Flutter's video_player in a platform view). */
  @Test
  public void aHolderAlwaysHasItsSurface() {
    Activity activity = start(Child.class);
    SurfaceView[] view = new SurfaceView[1];
    Surface[] surface = new Surface[1];
    instrumentation.runOnMainSync(() -> {
      view[0] = new SurfaceView(activity);
      surface[0] = view[0].getHolder().getSurface();
      assertNotNull(surface[0]);
      assertFalse(surface[0].isValid());
      activity.setContentView(view[0], new ViewGroup.LayoutParams(200, 200));
    });
    instrumentation.waitForIdleSync();
    instrumentation.runOnMainSync(() -> {
      assertTrue(view[0].isAttachedToWindow());
      assertSame(surface[0], view[0].getHolder().getSurface());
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

  /**
   * A thread that draws into a TextureView all the time (issue 900): an idle wait ends meanwhile, the view hears once of the
   * frames that came while the main thread was busy, and the last one is the one it shows.
   */
  @Test(timeout = 60_000)
  public void anIdleWaitEndsWhileAViewIsDrawnAllTheTime() {
    Activity activity = start(Child.class);
    RenderLoop loop = new RenderLoop(activity);
    instrumentation.runOnMainSync(() -> activity.setContentView(loop.view, new ViewGroup.LayoutParams(200, 200)));
    instrumentation.waitForIdleSync();
    loop.await(1);
    assertTrue(loop.drawing());
    assumeTrue("a real GLES", loop.version.startsWith("OpenGL ES"));
    for (int i = 0; i < 3; i++) {
      int heard = loop.heard;
      loop.endAfter(BUSY + ENDLESS);
      loop.await(BUSY);
      instrumentation.waitForIdleSync();
      assertTrue("the idle wait ended before the frames did", loop.drawing());
      assertTrue("heard " + (loop.heard - heard) + " times of " + BUSY + " frames and those since", loop.heard - heard < BUSY);
    }
    loop.stop();
    instrumentation.waitForIdleSync();
    assertEquals("the frame shown when the view last heard", loop.drawn, loop.shown);
    assertEquals("the frame shown", loop.drawn, loop.frame());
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
