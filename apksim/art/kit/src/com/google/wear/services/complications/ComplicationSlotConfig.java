package com.google.wear.services.complications;

import android.content.ComponentName;

/** One slot of the watch face: its id, its data source and the number of its type. */
public final class ComplicationSlotConfig {
  private final int id;
  private final ComponentName providerComponent;
  private final int dataType;

  public ComplicationSlotConfig(int id, ComponentName providerComponent, int dataType) {
    this.id = id;
    this.providerComponent = providerComponent;
    this.dataType = dataType;
  }

  public int getId() { return id; }
  public ComponentName getProviderComponent() { return providerComponent; }
  public int getDataType() { return dataType; }
}
