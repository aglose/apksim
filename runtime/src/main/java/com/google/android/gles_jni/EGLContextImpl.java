package com.google.android.gles_jni;

import javax.microedition.khronos.egl.EGLContext;
import javax.microedition.khronos.opengles.GL;

/**
 * apksim's copy of the framework's EGLContextImpl (ahead of it on the class path), over apksim's {@link GLImpl}: the
 * framework's own is a set of natives nothing here implements (issue 574). One is made when an app asks for it, not with
 * every context as on a device: EGL10's own constants are EGLContextImpls too.
 */
public class EGLContextImpl extends EGLContext {
  private GLImpl mGLContext;
  long mEGLContext;

  public EGLContextImpl(long ctx) {
    mEGLContext = ctx;
  }

  @Override
  public synchronized GL getGL() {
    if (mGLContext == null) mGLContext = new GLImpl();
    return mGLContext;
  }

  @Override
  public boolean equals(Object o) {
    if (this == o) return true;
    if (o == null || getClass() != o.getClass()) return false;
    return mEGLContext == ((EGLContextImpl) o).mEGLContext;
  }

  @Override
  public int hashCode() {
    return (int) ((mEGLContext ^ (mEGLContext >>> 32)) & 0xffffffffL);
  }
}
