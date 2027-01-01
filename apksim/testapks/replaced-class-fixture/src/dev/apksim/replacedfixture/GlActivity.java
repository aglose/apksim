package dev.apksim.replacedfixture;

import android.app.Activity;
import android.opengl.GLES20;
import android.opengl.GLSurfaceView;
import android.os.Bundle;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

/**
 * A GLSurfaceView that draws all the time, is paused and resumed as an activity does, and then removed. It draws through
 * the GL10 its renderer is handed, as libGDX reads its version (`EGLContext.getGL()`).
 */
public class GlActivity extends Activity implements GLSurfaceView.Renderer {
  private GLSurfaceView view;
  private boolean resumedOnce;
  private int frames;
  private long first;
  private String version;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    view = new GLSurfaceView(this);
    view.setEGLContextClientVersion(2);
    view.setRenderer(this);
    setContentView(view);
    Say.line("GLSurfaceView made");
  }

  @Override
  public void onSurfaceCreated(GL10 gl, EGLConfig config) {
    Say.line("onSurfaceCreated on " + (Thread.currentThread() == getMainLooper().getThread() ? "the main thread" : "a GL thread"));
    version = String.valueOf(GLES20.glGetString(GLES20.GL_VERSION));
    android.util.Log.i("replacedversion", version);
    Say.line("its GL10 has GLES20's version " + version.equals(String.valueOf(gl.glGetString(GL10.GL_VERSION))));
    gl.glMatrixMode(GL10.GL_MODELVIEW);  // OpenGL ES 1's own: nothing happens in an OpenGL ES 2 context
  }

  @Override
  public void onSurfaceChanged(GL10 gl, int width, int height) {
    Say.line("onSurfaceChanged to the view's size " + (width == view.getWidth() && height == view.getHeight() && width > 0));
    frames = 0;
  }

  @Override
  public void onDrawFrame(GL10 gl) {
    gl.glClearColor(0f, 1f, 0f, 1f);
    gl.glClear(GL10.GL_COLOR_BUFFER_BIT);
    frames++;
    if (frames == 1) first = System.nanoTime();  // real time: an instance's SystemClock moves with its main loop
    if (frames != 61) return;
    long ms = (System.nanoTime() - first) / 1_000_000;
    // eglSwapBuffers waits for the display: 60 frames are 500 ms at 120 Hz and 1000 at 60, never a spinning thread's 1 ms.
    Say.line("60 frames paced by the display " + (ms >= 400 && ms < 20000) + (ms >= 400 && ms < 20000 ? "" : ": " + ms + " ms"));
    runOnUiThread(this::next);
  }

  private void next() {
    // The stand-in (without --gles on) draws nothing to show.
    android.graphics.Bitmap b = android.graphics.Bitmap.createBitmap(view.getWidth(), view.getHeight(), android.graphics.Bitmap.Config.ARGB_8888);
    view.draw(new android.graphics.Canvas(b));
    int expected = version.startsWith("OpenGL ES") ? android.graphics.Color.GREEN : 0;
    Say.line("shows what a real GL drew " + (b.getPixel(b.getWidth() / 2, b.getHeight() / 2) == expected));
    if (!resumedOnce) {
      resumedOnce = true;
      view.onPause();  // returns once the GL thread has stopped
      Say.line("paused");  // before onResume, which lets the GL thread speak at once
      view.onResume();
      return;
    }
    setContentView(new android.view.View(this));
    Say.line("removed");
    finishAndRemoveTask();
  }
}
