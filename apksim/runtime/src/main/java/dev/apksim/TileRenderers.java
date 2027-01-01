package dev.apksim;

import android.content.ComponentName;
import android.content.Context;
import dev.apksim.plugin.TileRenderer;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.CopyOnWriteArrayList;

/** The renderers for tiles and Wear widgets that plugins brought ({@link TileRenderer}), in the order they came. */
final class TileRenderers {
  private static final List<TileRenderer> ALL = new CopyOnWriteArrayList<>();

  private TileRenderers() {}

  static void add(TileRenderer renderer) {
    ALL.add(Objects.requireNonNull(renderer));
  }

  static void clear() {
    ALL.clear();
  }

  static boolean none() {
    return ALL.isEmpty();
  }

  private record Asked(Context context, ComponentName service, int id, boolean widget, int container) implements TileRenderer.Request {}

  /** What the first renderer that takes it made, or null. */
  static TileRenderer.Tile open(Context context, ComponentName service, int id, boolean widget, int container) throws Exception {
    for (TileRenderer renderer : ALL) {
      TileRenderer.Tile tile = renderer.open(new Asked(context, service, id, widget, container));
      if (tile != null) return tile;
    }
    return null;
  }
}
