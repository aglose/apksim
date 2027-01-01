package com.google.wear.services.tiles;

import android.os.OutcomeReceiver;
import java.util.List;
import java.util.concurrent.Executor;
import java.util.function.Supplier;

/** The tiles and widgets the user has: what `tile show` has added (dev.apksim.WearTiles). None before its first use. */
public final class TilesManager {
  public static final int WIDGET_CONTAINER_TYPE_FULLSCREEN = 0;
  public static final int WIDGET_CONTAINER_TYPE_LARGE = 1;
  public static final int WIDGET_CONTAINER_TYPE_SMALL = 2;

  public static final TilesManager INSTANCE = new TilesManager();
  private static volatile Supplier<List<TileInstance>> added = List::of;

  private TilesManager() {}

  public static void added(Supplier<List<TileInstance>> tiles) {
    added = tiles;
  }

  public static void setActive(List<TileInstance> tiles) {
    final List<TileInstance> copy = tiles == null ? List.<TileInstance>of() : List.copyOf(tiles);
    added = new Supplier<List<TileInstance>>() {
      @Override
      public List<TileInstance> get() { return copy; }
    };
  }

  public void getActiveTiles(Executor executor, OutcomeReceiver<List<TileInstance>, Exception> receiver) {
    List<TileInstance> tiles = added.get();
    executor.execute(() -> receiver.onResult(tiles));
  }
}
