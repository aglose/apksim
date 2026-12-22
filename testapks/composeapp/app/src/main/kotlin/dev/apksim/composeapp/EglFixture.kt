package dev.apksim.composeapp

import android.view.Surface

/**
 * testapks/loader-fixture/eglfixture.c (libeglfixture.so): native EGL, GLES and ANativeWindow, as a Flutter engine, a
 * game or a video player uses them. Each check returns "ok" or what went wrong. NativeEglTest and NativeSurfaceActivity
 * (apksim://nativegl) call them.
 */
object EglFixture {
  init {
    System.loadLibrary("eglfixture")
  }

  /** Whether native code has an EGL display here (a device always has; apksim where it found a GLES library). */
  external fun available(): Boolean

  /**
   * A context on a pbuffer: a clear, a shader program and a triangle read back with glReadPixels, glBlitFramebuffer
   * (ten arguments) by its imported name and through eglGetProcAddress, glTexSubImage3D (eleven).
   */
  external fun offscreen(): String

  /**
   * Two frames into a window surface on [surface] (ANativeWindow_fromSurface, eglCreateWindowSurface, eglSwapBuffers):
   * blue with the top left quarter red. "ok WIDTHxHEIGHT" with the window's size, or [width] x [height] when given
   * (ANativeWindow_setBuffersGeometry). [alpha] is what its pixels have in the alpha channel.
   */
  external fun window(surface: Surface, width: Int = 0, height: Int = 0, alpha: Float = 1f): String

  /** One 32x24 frame drawn in software (ANativeWindow_lock, unlockAndPost): green with the top left quarter red. [rgbx]: into RGBX_8888. */
  external fun software(surface: Surface, rgbx: Boolean = false): String

  /** Starts a render thread drawing [window]'s picture, with a white bar that moves, into [surface]; 0 when it could not. */
  external fun start(surface: Surface): Long

  /** Frames the thread has shown so far, -1 once it has failed. */
  external fun frames(renderer: Long): Int

  /** Stops and frees the renderer: "ok", or what its thread failed with. */
  external fun stop(renderer: Long): String
}
