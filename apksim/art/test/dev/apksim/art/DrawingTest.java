package dev.apksim.art;

import java.awt.Rectangle;
import java.awt.geom.AffineTransform;
import java.awt.image.BufferedImage;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Every cell of testapks/graphics-fixture against what Android's own renderer drew (expected.txt beside the APK). */
public final class DrawingTest {
  private static final int COLUMNS = 6, PITCH = 134, BLOCKS = 6, BLOCK = 20;
  private static long millis;

  public static void main(String[] args) throws Exception {
    nestedPictures();
    transformedShadows();
    perspectiveShadows();
    Path folder = Path.of("testapks/graphics-fixture");
    Path file = folder.resolve("graphics-fixture.apk");
    var apk = Apk.read(file);
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    vm.resources.configure(file, "en-US");
    Framework app = vm.framework;
    app.manifest = manifest;
    app.clock = () -> millis;
    app.application(manifest.application());
    app.launch(manifest.activity(null));
    List<String> failed = new ArrayList<>();
    BufferedImage image = null;
    int cell = 0, all = 0;
    String page = "";
    for (String line : Files.readAllLines(folder.resolve("expected.txt"))) {
      if (line.startsWith("#")) continue;
      if (line.startsWith("page ")) {
        page = line.substring(5);
        String opened = app.command("open graphicsfixture://page?n=" + page);
        if (!opened.equals("ok")) throw new AssertionError(opened);
        app.tick();
        app.render();
        // Let the animations finish.
        for (int i = 0; i < 40; i++) { millis += 16; app.tick(); }
        image = app.render();
        cell = 0;
        continue;
      }
      int bar = line.indexOf('|');
      double off = distance(image, cell++, line.substring(bar + 1));
      all++;
      if (line.charAt(bar - 1) == '~') {
        double ink = distance(image, cell - 1, "f2f2f2".repeat(BLOCKS * BLOCKS));
        if (ink < 5) failed.add(page + "/" + line.substring(0, bar) + " is empty");
      } else if (off > 4) failed.add(page + "/" + line.substring(0, bar) + String.format(" is off by %.1f", off));
    }
    if (!failed.isEmpty()) throw new AssertionError(failed.size() + " of " + all + " cells differ:\n" + String.join("\n", failed));
    System.out.println(all + " drawing cells match");
  }

  private static void nestedPictures() {
    var image = GuestCanvas.buffer(64, 32);
    try (var inner = new GuestCanvas(GuestCanvas.TYPE, 10, 10, new ArrayList<>());
         var outer = new GuestCanvas(GuestCanvas.TYPE, 32, 16, new ArrayList<>());
         var target = new GuestCanvas(GuestCanvas.graphics(image), 64, 32, null)) {
      inner.concat(AffineTransform.getTranslateInstance(7, 0));
      inner.setMatrix(new Mat(AffineTransform.getTranslateInstance(1, 2)));
      inner.concat(AffineTransform.getTranslateInstance(2, 0));
      inner.draw(new Rectangle(0, 0, 2, 2), new GuestCanvas.Ink(0xffff0000));
      inner.setMatrix(null);
      inner.draw(new Rectangle(0, 0, 2, 2), new GuestCanvas.Ink(0xff00ff00));
      outer.concat(AffineTransform.getTranslateInstance(8, 4));
      outer.play(inner.recorded());
      outer.setMatrix(null);
      outer.draw(new Rectangle(0, 0, 2, 2), new GuestCanvas.Ink(0xff0000ff));
      target.concat(AffineTransform.getScaleInstance(2, 2));
      target.play(outer.recorded());
      if (image.getRGB(22, 12) != 0xffff0000 || image.getRGB(16, 8) != 0xff00ff00 || image.getRGB(0, 0) != 0xff0000ff)
        throw new AssertionError("setMatrix lost the nested picture's origin");
    }
  }

  private static void transformedShadows() {
    // Rotate a scaled rectangle by a quarter turn. Its shadow should match drawing in device coordinates.
    var actual = GuestCanvas.buffer(96, 96);
    var expected = GuestCanvas.buffer(96, 96);
    try (var scaled = new GuestCanvas(GuestCanvas.graphics(actual), 96, 96, null);
         var direct = new GuestCanvas(GuestCanvas.graphics(expected), 96, 96, null)) {
      var ink = new GuestCanvas.Ink(0xffff0000);
      ink.shadowColor = 0xff000000;
      ink.shadowRadius = 4;
      ink.shadowX = 14;
      ink.shadowY = 3;
      scaled.concat(new AffineTransform(0, 2, -2, 0, 72, 8));
      scaled.draw(new Rectangle(4, 8, 10, 12), ink);
      ink.shadowRadius = 8;
      ink.shadowX = -6;
      ink.shadowY = 28;
      direct.draw(new Rectangle(32, 16, 24, 20), ink);
      for (int y = 0; y < 96; y++) for (int x = 0; x < 96; x++)
        if (actual.getRGB(x, y) != expected.getRGB(x, y)) throw new AssertionError("shadow differs at " + x + "," + y);
    }
  }

  private static void perspectiveShadows() {
    // Moving a tilted card down the screen cannot reverse its shadow or change the blur.
    var image = GuestCanvas.buffer(96, 1296);
    try (var canvas = new GuestCanvas(GuestCanvas.graphics(image), 96, 1296, null)) {
      var ink = new GuestCanvas.Ink(0xffff0000);
      ink.shadowColor = 0xff000000;
      ink.shadowRadius = 4;
      ink.shadowX = ink.shadowY = 16;
      for (int y : new int[]{48, 1248}) {
        var card = new Mat(AffineTransform.getTranslateInstance(48, y));
        card.pre(RenderNodes.tilt(0, 45, 0, 8));
        card.translate(-400, -200);
        canvas.setMatrix(card);
        canvas.draw(new Rectangle(394, 194, 12, 12), ink);
      }
      if (image.getRGB(60, 64) >>> 24 < 128) throw new AssertionError("missing projected shadow");
      for (int y = 0; y < 96; y++) for (int x = 0; x < 96; x++)
        if (image.getRGB(x, y) != image.getRGB(x, y + 1200))
          throw new AssertionError("screen position changed the tilted shadow at " + x + "," + y);
    }
  }

  /** The root mean square difference of the block colors, 0..255. */
  private static double distance(BufferedImage image, int cell, String blocks) {
    int left = 9 + cell % COLUMNS * PITCH, top = 20 + cell / COLUMNS * PITCH;
    double sum = 0;
    for (int b = 0; b < BLOCKS * BLOCKS; b++) {
      int expected = Integer.parseInt(blocks.substring(b * 6, b * 6 + 6), 16);
      int[] mean = new int[3];
      for (int y = 0; y < BLOCK; y++) for (int x = 0; x < BLOCK; x++) {
        int argb = image.getRGB(left + b % BLOCKS * BLOCK + x, top + b / BLOCKS * BLOCK + y);
        for (int k = 0; k < 3; k++) mean[k] += argb >> 16 - 8 * k & 255;
      }
      for (int k = 0; k < 3; k++) {
        double d = mean[k] / (double) (BLOCK * BLOCK) - (expected >> 16 - 8 * k & 255);
        sum += d * d;
      }
    }
    return Math.sqrt(sum / (3 * BLOCKS * BLOCKS));
  }
}
