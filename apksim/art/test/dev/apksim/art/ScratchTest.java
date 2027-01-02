package dev.apksim.art;

/** Buffers that drawing borrows come back clean, and a screen that is drawn again does not grow the heap. */
public final class ScratchTest {
  public static void main(String[] args) {
    int[] a = Scratch.take(20_000);
    java.util.Arrays.fill(a, 7);
    Scratch.give(a);
    int[] b = Scratch.take(17_000);
    if (a != b) throw new AssertionError("not reused");
    for (int i = 0; i < 17_000; i++) if (b[i] != 0) throw new AssertionError("dirty at " + i);
    if (Scratch.take(17_000) == b) throw new AssertionError("lent twice");
    var image = Scratch.image(200, 100);
    image.setRGB(3, 4, -1);
    Scratch.done(image);
    if (Scratch.image(100, 200) == image) throw new AssertionError("wrong shape");
    if (Scratch.image(200, 100) != image || image.getRGB(3, 4) != 0) throw new AssertionError("image not reused, or not clean");
    Scratch.done(image);
    Scratch.clear(); // an idle app keeps none
    if (Scratch.image(200, 100) == image) throw new AssertionError("kept after a trim");
    // Masks and layers inside one another, against the same drawing with nothing to reuse.
    int[] first = Bitmaps.pixels(scene()).clone(), again = Bitmaps.pixels(scene());
    if (!java.util.Arrays.equals(first, again)) throw new AssertionError("a reused buffer changed the drawing");
    System.out.println("scratch checks passed");
  }

  private static java.awt.image.BufferedImage scene() {
    var image = Scratch.image(400, 400);
    try (GuestCanvas c = new GuestCanvas(GuestCanvas.graphics(image), 400, 400, null)) {
      GuestCanvas.Ink ink = new GuestCanvas.Ink(0x804080c0);
      c.save();
      c.clip(new java.awt.geom.Ellipse2D.Double(10, 10, 380, 380), "INTERSECT");
      c.saveLayer(null, ink, null);
      c.draw(new java.awt.geom.Ellipse2D.Double(50, 20, 300, 340), new GuestCanvas.Ink(0xffc02040));
      c.draw(new java.awt.Rectangle(100, 100, 250, 250), ink);
      c.restore();
      c.restore();
    }
    return image;
  }
}
