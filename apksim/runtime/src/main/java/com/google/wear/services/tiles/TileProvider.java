package com.google.wear.services.tiles;

import android.content.ComponentName;

/** The service of a {@link TileInstance}. */
public final class TileProvider {
  private final ComponentName name;
  private final int containerType;

  public TileProvider(ComponentName name, int containerType) {
    this.name = name;
    this.containerType = containerType;
  }

  public ComponentName getComponentName() { return name; }
  /** One of TilesManager's WIDGET_CONTAINER_TYPE_*. */
  public int getContainerType() { return containerType; }
}
