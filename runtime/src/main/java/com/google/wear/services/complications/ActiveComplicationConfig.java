package com.google.wear.services.complications;

/** A slot that one of the app's data sources fills. */
public final class ActiveComplicationConfig {
  private final ComplicationSlotConfig config;

  public ActiveComplicationConfig(ComplicationSlotConfig config) {
    this.config = config;
  }

  public ComplicationSlotConfig getConfig() { return config; }

  /** 0: nothing is known of the watch face, and so not that the source calls it safe. */
  public int getTargetWatchFaceSafety() { return 0; }
}
