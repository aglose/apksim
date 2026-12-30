package dev.apksim.composeapp

import android.graphics.SurfaceTexture
import android.hardware.HardwareBuffer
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
   * Multisampled framebuffers resolved, drawn on and resolved again (with a depth test and without), invalidated ones and
   * an invalidated texture that is then sampled, with the context's bindings and errors as they were after each.
   */
  external fun multisampled(): String

  /**
   * Two frames into a window surface on [surface] (ANativeWindow_fromSurface, eglCreateWindowSurface, eglSwapBuffers):
   * blue with the top left quarter red. "ok WIDTHxHEIGHT" with the window's size, or [width] x [height] when given
   * (ANativeWindow_setBuffersGeometry). [alpha] is what its pixels have in the alpha channel. [samples] are asked for,
   * and one where no config has them.
   */
  external fun window(surface: Surface, width: Int = 0, height: Int = 0, alpha: Float = 1f, samples: Int = 1): String

  /** One 32x24 frame drawn in software (ANativeWindow_lock, unlockAndPost): green with the top left quarter red. [rgbx]: into RGBX_8888. */
  external fun software(surface: Surface, rgbx: Boolean = false): String

  /** One Surface asked for twice is one window, until its last reference; its size and format are its own again after its EGL surface. */
  external fun sameWindow(surface: Surface): String

  /** Two EGL surfaces on one window: it keeps the size and format it was given until both are gone. */
  external fun twoSurfaces(surface: Surface): String

  /** Four threads ask for [surface]'s window, draw into it in software and release it, many times. */
  external fun shared(surface: Surface): String

  /**
   * [rounds] surfaces, each destroyed by another thread during its eglSwapBuffers, just after the window changed size, and
   * more, for half a minute at most, until [wanted] of them met the swap under way: "ok N of M", N of M did.
   */
  external fun destroyedWhileSwapping(surface: Surface, rounds: Int, wanted: Int): String

  /**
   * [rounds] times the display's last user ends it on another thread during an eglSwapBuffers, and more until [wanted]
   * met the swap under way, as [destroyedWhileSwapping]. Only where nobody else in the process has the display, as [users].
   */
  external fun endedWhileSwapping(surface: Surface, rounds: Int, wanted: Int): String

  /**
   * Two users of the EGL display: one's eglTerminate leaves the other's context and window surface working, "ok". With
   * [last] the other then leaves them behind, and they must be gone: only where nobody else in the process has the
   * display (on a device the app's own renderer may).
   */
  external fun users(surface: Surface, last: Boolean): String

  /**
   * The WINDOW_FORMAT_* that [surface] has by itself, with no EGL surface on it, after [change] when given (asked through a
   * window opened before it). -1 when setBuffersGeometry does not set another format, or 0 does not take that back.
   */
  external fun ownFormat(surface: Surface, change: Runnable? = null): Int

  /** Throws IllegalStateException("the app's own"), pending while the native code asks for a window's size and releases it. */
  external fun throwAndRelease(surface: Surface)

  /**
   * Starts a render thread drawing [window]'s picture, with a white bar that moves, into [surface]; 0 when it could not.
   * [alpha] is what the picture has in the alpha channel.
   */
  external fun start(surface: Surface, alpha: Float = 1f): Long

  /** The WINDOW_FORMAT_* (ANativeWindow_getFormat) of the renderer's window: its EGL config's, RGBA_8888 (1). */
  external fun format(renderer: Long): Int

  /** Frames the thread has shown so far, -1 once it has failed. */
  external fun frames(renderer: Long): Int

  /** Stops and frees the renderer: "ok", or what its thread failed with. */
  external fun stop(renderer: Long): String

  /**
   * [buffer] (blue with the top left quarter red) as an AHardwareBuffer, an EGLImage and a GL_TEXTURE_EXTERNAL_OES
   * texture sampled with samplerExternalOES, on a unit that has a 2D texture too; and a buffer written by the CPU.
   */
  external fun external(buffer: HardwareBuffer): String

  /**
   * Programs whose sampler is external or not by a macro, an array, a comment or a branch of the preprocessor; draws and
   * queries by an extension's names; a program from a binary: "ok", or every one that sampled the wrong texture.
   */
  external fun externalPrograms(): String

  /** The frame in [texture]'s queue (the same picture) in a texture it is attached to, sampled through its matrix. */
  external fun surfaceTexture(texture: SurfaceTexture): String
}
