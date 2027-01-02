package dev.apksim.gapsfixture;

/** A superclass with no no-arg constructor. The subclass peer must not call Base.<init>()V. */
public abstract class PeerBase {
  protected PeerBase(int n) {}

  private native void nativeInit();

  public native void close();

  public abstract int hook();

  public native int callHook();

  public void start() {
    nativeInit();
  }
}
