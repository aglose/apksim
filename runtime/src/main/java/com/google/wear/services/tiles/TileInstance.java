package com.google.wear.services.tiles;

/** One tile or widget the user has. */
public final class TileInstance {
  private final int id;
  private final TileProvider provider;

  public TileInstance(int id, TileProvider provider) {
    this.id = id;
    this.provider = provider;
  }

  public int getId() { return id; }
  public TileProvider getTileProvider() { return provider; }
}
