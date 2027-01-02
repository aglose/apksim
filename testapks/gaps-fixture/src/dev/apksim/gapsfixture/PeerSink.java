package dev.apksim.gapsfixture;

/** Records the last callback a native library delivered. */
public final class PeerSink implements PeerCallback {
  public static String last;

  @Override
  public void report(String text) {
    last = text;
  }
}
