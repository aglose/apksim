package dev.apksim.gapsfixture;

/** Calls the superclass native close through super, and has its own private nativeInit. */
public final class PeerPlayer extends PeerBase {
  public PeerPlayer() {
    super(1);
  }

  private native void nativeInit();

  public native int ping();

  @Override
  public int hook() {
    return 5;
  }

  @Override
  public void close() {
    super.close();
  }

  public void startChild() {
    nativeInit();
  }
}
