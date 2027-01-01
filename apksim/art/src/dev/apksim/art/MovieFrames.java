package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * The last commands of each view. A parent records a reference at each drawChild, even when the
 * child was clean. A later invalidate can replace just that child's commands. No per-view pixels.
 */
final class MovieFrames {
  private static final int COMMANDS = 65_536, PIXELS = 16 * 1024 * 1024;
  TestMovies owner;
  List<Win> windows = List.of();
  private final Map<Widget, Picture> views = new IdentityHashMap<>();
  private volatile int commands;
  private volatile long pixels;

  MovieFrames(TestMovies owner) { this.owner = owner; }

  // Bound both the number of commands and the source bitmaps they keep alive across all windows.
  // Drop an oversized list as a unit, never halfway through a layer.
  final class Picture extends ArrayList<Consumer<GuestCanvas>> {
    final Animations.Transform moving;
    private long images;
    private boolean full, playing;
    boolean live;

    Picture(Animations.Transform moving) { this.moving = moving; }

    void play(GuestCanvas c) {
      if (playing) return; // a custom group can reference an ancestor that was clean when it drew
      playing = true;
      try { c.play(this); } finally { playing = false; }
    }

    void append(Picture part) {
      images += part.images;
      if (!full && !part.full && fits(part.size())) addAll(part);
      else { clear(); full = true; }
    }

    void image(BufferedImage source) { images += (long) source.getWidth() * source.getHeight(); }
    boolean fits(int extra) { return commands + size() + extra <= COMMANDS && pixels + images <= PIXELS; }

    @Override public boolean add(Consumer<GuestCanvas> op) {
      if (full) return false;
      if (fits(1)) return super.add(op);
      clear();
      full = true;
      return false;
    }
  }

  // A secondary window can detach on its own looper.
  synchronized void forget(Widget w) {
    Picture previous = views.remove(w);
    if (previous != null) {
      commands -= previous.size();
      pixels -= previous.images;
    }
  }

  synchronized void keep(Widget w, Picture picture) {
    forget(w);
    // A nested child may have filled the budget since the parent's last command.
    if (picture.full || !picture.fits(0) || !w.attached) return;
    views.put(w, picture);
    commands += picture.size();
    pixels += picture.images;
  }

  synchronized Picture get(Widget w) { return views.get(w); }

  /** Dry traversals skip platform drawables. Only record host primitives that cannot
   * call the guest, schedule work or advance an animation. Containers can do all three. */
  static void drawable(Obj peer, GuestCanvas c) {
    if (!(peer.data instanceof Drawables d) || d.tint != null) return;
    if (!(d instanceof ImageDrawables.Plain || d instanceof ImageDrawables.Bitmap || d instanceof ImageDrawables.Nine
        || d instanceof GradientDrawables || d instanceof VectorDrawables)) return;
    int count = c.saveCount();
    try {
      if (d instanceof ImageDrawables.Bitmap) {
        // Tile shaders are mutable and belong to the drawable.
        Drawables copy = d.copy();
        copy.left = d.left;
        copy.top = d.top;
        copy.right = d.right;
        copy.bottom = d.bottom;
        copy.direction = d.direction;
        d = copy;
      }
      d.draw(c);
    } catch (RuntimeException ignored) {
      // A stale bitmap or unsupported paint can cost the movie pixels, never the test.
    } finally { while (c.saveCount() > count) c.restore(); }
  }
}
