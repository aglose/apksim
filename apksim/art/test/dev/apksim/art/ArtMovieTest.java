package dev.apksim.art;

import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Random;
import javax.imageio.ImageIO;
import javax.imageio.stream.MemoryCacheImageInputStream;

/** Read the index independently, then seek to and decode each frame, including repeats. */
public final class ArtMovieTest {
  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private interface Operation { void run() throws IOException; }

  private static void refused(Operation operation) {
    try { operation.run(); }
    catch (IOException expected) { return; }
    throw new AssertionError("expected an IOException");
  }

  private static BufferedImage solid(int w, int h, Color color) {
    var image = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
    var g = image.createGraphics();
    g.setColor(color);
    g.fillRect(0, 0, w, h);
    g.dispose();
    return image;
  }

  private static void pixel(BufferedImage frame, int x, int y, Color want) {
    Color got = new Color(frame.getRGB(x, y));
    check(Math.abs(want.getRed() - got.getRed()) < 10 && Math.abs(want.getGreen() - got.getGreen()) < 10
        && Math.abs(want.getBlue() - got.getBlue()) < 10, "at " + x + "," + y + " expected " + want + ", got " + got);
  }

  private static void tag(ByteBuffer data, int at, String want) {
    check(want.equals(new String(data.array(), at, 4, StandardCharsets.US_ASCII)), "expected " + want + " at " + at);
  }

  private static void recording(Path file) throws IOException {
    var red = solid(192, 96, Color.RED);
    var blue = solid(48, 96, Color.BLUE);
    ArtMovie movie = new ArtMovie(file, 96, 96, 10);
    try (movie) {
      movie.frame(red, 207);  // no blank lead-in
      movie.frame(blue, 248); // still frame zero
      movie.frame(blue, 506);
      movie.frame(red, 407);  // stale
      movie.frame(solid(32, 32, Color.GREEN), 607);
    }
    movie.close();
    check(movie.durationMillis() == 500, "five frames");
    refused(() -> movie.frame(red, 707));

    ByteBuffer data = ByteBuffer.wrap(Files.readAllBytes(file)).order(ByteOrder.LITTLE_ENDIAN);
    tag(data, 0, "RIFF");
    tag(data, 8, "AVI ");
    check(data.getInt(4) == data.limit() - 8, "RIFF length");
    tag(data, 24, "avih");
    check(data.getInt(32) == 100000 && data.getInt(48) == 5, "rate and count");
    check(data.getInt(64) == 96 && data.getInt(68) == 96, "size");
    tag(data, 112, "MJPG");
    check(data.getInt(128) == 1 && data.getInt(132) == 10 && data.getInt(140) == 5, "stream timing");
    tag(data, 220, "movi");
    int index = 220 + data.getInt(216);
    tag(data, index, "idx1");
    check(data.getInt(index + 4) == 80 && index + 88 == data.limit(), "index size");
    int next = 224;
    for (int i = 0; i < 5; i++) {
      int entry = index + 8 + 16 * i;
      tag(data, entry, "00dc");
      int chunk = 220 + data.getInt(entry + 8), n = data.getInt(entry + 12);
      check(data.getInt(entry + 4) == 16 && chunk == next, "keyframe offset " + i);
      tag(data, chunk, "00dc");
      check(n == data.getInt(chunk + 4), "chunk length " + i);
      next += 8 + n + (n & 1);
      if ((n & 1) != 0) check(data.get(next - 1) == 0, "pad byte");
      var bytes = new ByteArrayInputStream(data.array(), chunk + 8, n);
      BufferedImage frame = ImageIO.read(new MemoryCacheImageInputStream(bytes));
      check(frame != null && frame.getWidth() == 96 && frame.getHeight() == 96, "JPEG " + i);
      pixel(frame, 48, 48, i < 3 ? Color.RED : i == 3 ? Color.BLUE : Color.GREEN);
      pixel(frame, 8, 48, i < 3 ? Color.RED : Color.BLACK);
      pixel(frame, 48, 8, i == 3 ? Color.BLUE : Color.BLACK);
    }
    check(next == index, "movi length");
  }

  private static void limits(Path file) throws IOException {
    refused(() -> new ArtMovie(file, Integer.MAX_VALUE, 2, 15).close());
    refused(() -> new ArtMovie(file, 4096, 4096, 15).close());
    refused(() -> new ArtMovie(file, 16, 16, 0).close());
    refused(() -> new ArtMovie(file, 16, 16, 31).close());
    check(!Files.exists(file), "bad configuration left a file");
    var image = new BufferedImage(128, 128, BufferedImage.TYPE_INT_RGB);
    Random random = new Random(1);
    for (int y = 0; y < 128; y++) for (int x = 0; x < 128; x++) image.setRGB(x, y, random.nextInt());
    try (var movie = new ArtMovie(file, 128, 128, 30)) {
      refused(() -> movie.frame(image, -1));
      movie.frame(image, 0);
      long before = Files.size(file);
      refused(() -> movie.frame(image, Long.MAX_VALUE));
      refused(() -> movie.frame(image, 1_799_000)); // repeats of this noisy frame would exceed the byte budget
      check(movie.durationMillis() == 33 && Files.size(file) == before, "gap partly written");
    }
    check(ByteBuffer.wrap(Files.readAllBytes(file)).order(ByteOrder.LITTLE_ENDIAN).getInt(48) == 1, "one frame");
  }

  public static void main(String[] args) throws IOException {
    Path dir = Files.createTempDirectory("art-movie");
    Path file = dir.resolve("movie.avi"), link = dir.resolve("link.avi");
    try {
      recording(file);
      long size = Files.size(file);
      refused(() -> new ArtMovie(file, 16, 16, 15).close());
      if (!System.getProperty("os.name").startsWith("Windows")) {
        Files.createSymbolicLink(link, file);
        refused(() -> new ArtMovie(link, 16, 16, 15).close());
        check(Files.isSymbolicLink(link), "link replaced");
      }
      check(Files.size(file) == size, "existing file overwritten");
      Files.delete(file);
      try (ArtMovie fast = new ArtMovie(file, 64, 64, 1)) {
        fast.frame(solid(64, 64, Color.RED), 0);
        fast.frame(solid(64, 64, Color.BLUE), 1, true);
        check(fast.durationMillis() == 2000, "last frame during backoff lost");
      }
      Files.delete(file);
      limits(file);
    } finally {
      Files.deleteIfExists(link);
      Files.deleteIfExists(file);
      Files.delete(dir);
    }
    System.out.println("ART movie checks passed");
  }
}
