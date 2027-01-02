package dev.apksim.gapsfixture;

/** An app exception a library constructs with NewObject and can throw. */
public final class PeerError extends IllegalArgumentException {
  public PeerError(String message) {
    super(message);
  }
}
