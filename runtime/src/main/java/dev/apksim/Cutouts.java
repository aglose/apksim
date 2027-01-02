package dev.apksim;

import android.graphics.Insets;
import android.view.DisplayCutout;

/**
 * A display with a cutout, as Developer options' "Simulate a display with a cutout" makes one ({@code cutout NAME},
 * {@code --cutout NAME}): the emulator's overlays (com.android.internal.display.cutout.emulation.NAME), each with the
 * overlay's own path, status bar height and curved edges. {@link SkinShape} tells the app of it, in place of a skin's.
 */
enum Cutouts {
  NONE("", 0, 0, 0),
  /** The overlay's path is in pixels of a 420 dpi display; here the same shape in dp, the same size at any density. */
  HOLE("M 48.762,31.619 A 16.762,16.762 0 0 1 32,48.381 16.762,16.762 0 0 1 15.238,31.619 16.762,16.762 0 0 1 32,14.857"
      + " 16.762,16.762 0 0 1 48.762,31.619 Z @left @dp", 51.81f, 28, 0),
  TALL("M 0,0 L -48, 0 L -44.3940446283, 36.0595537175 C -43.5582133885, 44.4178661152 -39.6, 48.0 -31.2, 48.0 L 31.2, 48.0"
      + " C 39.6, 48.0 43.5582133885, 44.4178661152 44.3940446283, 36.0595537175 L 48, 0 Z @dp", 48, 28, 0),
  DOUBLE("M 0,0 L -72, 0 L -69.9940446283, 20.0595537175 C -69.1582133885, 28.4178661152 -65.2, 32.0 -56.8, 32.0 L 56.8, 32.0"
      + " C 65.2, 32.0 69.1582133885, 28.4178661152 69.9940446283, 20.0595537175 L 72, 0 Z @bottom"
      + " M 0,0 L -72, 0 L -69.9940446283, -20.0595537175 C -69.1582133885, -28.4178661152 -65.2, -32.0 -56.8, -32.0 L 56.8, -32.0"
      + " C 65.2, -32.0 69.1582133885, -28.4178661152 69.9940446283, -20.0595537175 L 72, 0 Z @dp", 48, 28, 0),
  CORNER("M 0,0 L -48, 0 C -48,48 -48,48 0,48 Z @dp @right", 48, 28, 0),
  /** No notch: the screen curves over its long edges, which are insets of their own. */
  WATERFALL("", 28, 48, 20);

  private final String path;
  private final float barPortraitDp, barLandscapeDp, edgeDp;

  Cutouts(String path, float barPortraitDp, float barLandscapeDp, float edgeDp) {
    this.path = path;
    this.barPortraitDp = barPortraitDp;
    this.barLandscapeDp = barLandscapeDp;
    this.edgeDp = edgeDp;
  }

  static final String NAMES = "none|hole|tall|double|corner|waterfall";

  private static volatile Cutouts current = NONE;

  static Cutouts current() {
    return current;
  }

  static boolean on() {
    return current != NONE;
  }

  /** Whether NAME is one; the caller has the windows laid out again. */
  static boolean set(String name) {
    if (!name.matches(NAMES)) return false;
    current = valueOf(name.toUpperCase(java.util.Locale.ROOT));
    return true;
  }

  /** The cutout, and where it is on the display as it is turned now. */
  static String describe() {
    DisplayCutout c = SkinShape.cutout();
    return current + (c == null || c.isEmpty() ? "" : " " + c.getBoundingRects() + " safe=" + c.getSafeInsets());
  }

  /** At each test's setup in a test run, before the display's rotation is set: {@code --cutout}, whatever the last test left. */
  static void testSetUp() {
    set(System.getProperty("apksim.cutout", "none"));
  }

  /** {@code cutout [NAME]} from a test's shell call, on the main thread or not: until the next test's setup. */
  static String testRunCommand(String[] a) {
    if (a.length > 2 || a.length == 2 && !set(a[1])) return Answers.failed("usage: cutout [" + NAMES + "]");
    if (a.length == 2) {
      SystemBars.applyBehavior(Device.current());
      SkinShape.changed();
    }
    return describe();
  }

  @Override
  public String toString() {
    return name().toLowerCase(java.util.Locale.ROOT);
  }

  /** On a display W x H as it is now, turned ROTATION quarter turns from its natural orientation. */
  DisplayCutout on(int w, int h, int rotation) {
    if (this == NONE) return DisplayCutout.NO_CUTOUT;
    boolean turned = rotation % 2 == 1;
    int nw = turned ? h : w, nh = turned ? w : h;
    float density = Device.current().density();
    int edge = Math.round(edgeDp * density);
    DisplayCutout c = DisplayCutout.fromSpec(path, nw, nh, density, Insets.of(edge, 0, edge, 0), null);
    return rotation == 0 ? c : c.getRotated(nw, nh, 0, rotation);
  }

  /** The overlay's status bar for the way the display is turned, which the cutout's top inset can still raise. */
  int barPx(int rotation) {
    return Math.round((rotation % 2 == 1 ? barLandscapeDp : barPortraitDp) * Device.current().density());
  }
}
