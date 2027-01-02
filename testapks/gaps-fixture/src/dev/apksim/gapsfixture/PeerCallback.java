package dev.apksim.gapsfixture;

/** An interface a host JNI library looks up and calls, as a Kotlin callback type does. */
public interface PeerCallback {
  void report(String text);
}
