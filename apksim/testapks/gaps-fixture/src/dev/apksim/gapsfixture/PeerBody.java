package dev.apksim.gapsfixture;

/** An interface with a body. The JNI peer keeps only the abstract method. */
public interface PeerBody {
  void ping();

  default void ready() {}

  static int answer() {
    return 7;
  }
}
