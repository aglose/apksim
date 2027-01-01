package dev.apksim;

import android.graphics.Rect;

/**
 * Checks {@link Nodes#normalizeBounds} and {@link Nodes#isBoundsOnScreen} on a plain JVM
 * (scripts/check-clipped-bounds.sh): inverted rectangles produced when {@code View.mapRectFromViewToWindowCoords}
 * clamps a view scrolled completely past an ancestor's edge ({@code left > right} or {@code top > bottom}) collapse to
 * {@code [0,0,0,0]} and count as offscreen, non-inverted empty rectangles keep their position while counting as
 * offscreen, and virtual nodes outside the display or their clipped host count as offscreen.
 */
public final class ClippedBoundsCheck {
  private ClippedBoundsCheck() {}

  public static void main(String[] args) {
    int failed = 0;

    // Inverted bounds from parent clipping (top, bottom, left, right, and both axes) collapse to [0,0,0,0].
    int[][] inverted = {
      {35, 176, 787, 62},    // top-clipped with positive bottom (inside display vertically)
      {35, 176, 787, -301},  // top-clipped with negative bottom
      {43, 995, 779, 969},   // bottom-clipped inside a nested mid-screen scroller
      {112, 1800, 773, 1782}, // bottom-clipped at display edge
      {200, 50, 80, 120},    // left-clipped in a horizontal scroller
      {900, 50, 822, 120},   // right-clipped in a horizontal scroller
      {200, 176, 80, 62},    // inverted on both axes
    };
    for (int[] c : inverted) {
      Rect r = Nodes.normalizeBounds(new Rect(c[0], c[1], c[2], c[3]));
      failed += expectRect("normalize(" + fmt(c) + ")", r, 0, 0, 0, 0);
      failed += expect("isBoundsOnScreen(normalized " + fmt(c) + ")", Nodes.isBoundsOnScreen(r, 822, 1782, null), false);
    }

    // Valid non-empty rects (including partially offscreen floating popups) are unchanged and on screen.
    int[][] visible = {
      {35, 421, 787, 565},
      {35, 176, 787, 210},
      {-9, 833, 408, 919},
    };
    for (int[] c : visible) {
      Rect r = Nodes.normalizeBounds(new Rect(c[0], c[1], c[2], c[3]));
      failed += expectRect("normalize(" + fmt(c) + ")", r, c[0], c[1], c[2], c[3]);
      failed += expect("isBoundsOnScreen(" + fmt(c) + ")", Nodes.isBoundsOnScreen(r, 822, 1782, null), true);
    }

    // Non-inverted empty rects (0x0 view or collapsed WebView edge) keep their position and count as offscreen.
    int[][] empty = {
      {100, 200, 100, 200},
      {35, 176, 787, 176},
      {200, 50, 200, 120},
    };
    for (int[] c : empty) {
      Rect r = Nodes.normalizeBounds(new Rect(c[0], c[1], c[2], c[3]));
      failed += expectRect("normalize(empty " + fmt(c) + ")", r, c[0], c[1], c[2], c[3]);
      failed += expect("isBoundsOnScreen(empty " + fmt(c) + ")", Nodes.isBoundsOnScreen(r, 822, 1782, null), false);
    }

    // Non-inverted rects wholly outside the display count as offscreen.
    int[][] outsideDisplay = {
      {35, 2362, 787, 2458},
      {35, -100, 787, 0},
      {-50, 100, 0, 200},
      {822, 100, 900, 200},
    };
    for (int[] c : outsideDisplay) {
      Rect r = Nodes.normalizeBounds(new Rect(c[0], c[1], c[2], c[3]));
      failed += expectRect("normalize(outside " + fmt(c) + ")", r, c[0], c[1], c[2], c[3]);
      failed += expect("isBoundsOnScreen(outside " + fmt(c) + ")", Nodes.isBoundsOnScreen(r, 822, 1782, null), false);
    }

    // Virtual nodes against their clipping-ancestor host rect: null hostClip (e.g. clipChildren=false wrapper) stays on screen.
    failed += expect("virtual with no clipping ancestor (null hostClip)",
        Nodes.isBoundsOnScreen(new Rect(35, 200, 787, 260), 822, 1782, null), true);
    failed += expect("virtual inside visible host",
        Nodes.isBoundsOnScreen(new Rect(35, 200, 787, 260), 822, 1782, new Rect(0, 176, 822, 1782)), true);
    failed += expect("virtual straddling partially clipped host",
        Nodes.isBoundsOnScreen(new Rect(35, 140, 787, 200), 822, 1782, new Rect(35, 176, 787, 250)), true);
    failed += expect("virtual inside display but above partially clipped host",
        Nodes.isBoundsOnScreen(new Rect(35, 100, 787, 150), 822, 1782, new Rect(35, 176, 787, 250)), false);
    failed += expect("virtual inside display with inverted (clipped-away) host",
        Nodes.isBoundsOnScreen(new Rect(35, 50, 787, 146), 822, 1782, new Rect(35, 176, 787, 62)), false);
    failed += expect("virtual with empty host",
        Nodes.isBoundsOnScreen(new Rect(35, 200, 787, 260), 822, 1782, new Rect(35, 176, 787, 176)), false);

    if (failed > 0) {
      System.err.println("clipped bounds: " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("clipped bounds: passed");
  }

  private static String fmt(int[] c) {
    return "[" + c[0] + "," + c[1] + "," + c[2] + "," + c[3] + "]";
  }

  private static int expectRect(String name, Rect r, int l, int t, int ri, int b) {
    if (r.left == l && r.top == t && r.right == ri && r.bottom == b) return 0;
    System.err.println("FAIL " + name + ": want [" + l + "," + t + "," + ri + "," + b + "], got ["
        + r.left + "," + r.top + "," + r.right + "," + r.bottom + "]");
    return 1;
  }

  private static int expect(String name, boolean got, boolean want) {
    if (got == want) return 0;
    System.err.println("FAIL " + name + ": want " + want + ", got " + got);
    return 1;
  }
}
