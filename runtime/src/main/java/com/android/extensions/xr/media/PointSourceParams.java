package com.android.extensions.xr.media;

import com.android.extensions.xr.node.Node;

/** A sound that comes from a node. */
public final class PointSourceParams {
  private final Node node;

  private PointSourceParams(Node node) {
    this.node = node;
  }

  public Node getNode() {
    return node;
  }

  public static final class Builder {
    private Node node;

    public Builder setNode(Node node) {
      this.node = node;
      return this;
    }

    public PointSourceParams build() throws UnsupportedOperationException {
      return new PointSourceParams(node);
    }
  }
}
