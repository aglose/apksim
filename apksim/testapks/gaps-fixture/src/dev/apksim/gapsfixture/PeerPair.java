package dev.apksim.gapsfixture;

/** A constructor whose signature matches the peer wrapper's old (Object, int) form. */
public final class PeerPair {
  public final Object left;
  public final int right;

  public PeerPair(Object left, int right) {
    this.left = left;
    this.right = right;
  }
}
