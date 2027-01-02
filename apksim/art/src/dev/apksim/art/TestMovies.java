package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;

/** One instrumentation method. Observe only the window contents already produced by a traversal. */
final class TestMovies {
  record Config(Path directory, boolean all, int width, int height, int fps) {}
  private final Config config;
  private final String cls, method;
  private ArtMovie movie;
  private Path file;
  private int width, height;
  private long start, epochMs, next;
  private boolean stopped, pending;

  TestMovies(Config config, String cls, String method) {
    this.config = config;
    this.cls = cls;
    this.method = method;
  }

  private void open(BufferedImage image) throws IOException {
    if (cls.isBlank() || cls.contains("/") || cls.contains("\\") || cls.indexOf(':') >= 0)
      throw new IOException("invalid recording class name");
    Path dir = TestFiles.directory(config.directory, Path.of(cls), true);
    file = dir.resolve(TestBundles.folder(cls, method) + ".avi");
    double scale = Math.min(1, Math.min((double) config.width / image.getWidth(), (double) config.height / image.getHeight()));
    width = Math.max(16, (int) (image.getWidth() * scale) & ~1);
    height = Math.max(16, (int) (image.getHeight() * scale) & ~1);
    movie = new ArtMovie(file, width, height, config.fps);
  }

  synchronized void capture(Windows windows) {
    if (stopped) return;
    pending = true;
    if (movie == null || System.nanoTime() - next >= 0) sample(windows, false);
  }

  // A screen change during backoff may be the last traversal before dismissal or teardown.
  synchronized void flush(Windows windows) {
    if (pending && !stopped) sample(windows, true);
  }

  private void sample(Windows windows, boolean last) {
    pending = false;
    long now = System.nanoTime();
    try {
      BufferedImage image = windows.movieFrame();
      if (image == null) return;
      try {
        if (movie == null) {
          start = now;
          epochMs = System.currentTimeMillis();
          open(image);
        }
        movie.frame(image, (now - start) / 1_000_000, last);
      } finally {
        Scratch.done(image);
      }
      long end = System.nanoTime();
      next = end + Math.max(1_000_000_000L / config.fps, 4 * (end - now));
    } catch (IOException | RuntimeException e) {
      stopped = true;
      warning(e);
    }
  }

  synchronized void finish(boolean failed) {
    stopped = true;
    if (movie == null) return;
    try {
      try (ArtMovie encoder = movie) {
        if (config.all || failed) encoder.hold((System.nanoTime() - start) / 1_000_000);
      }
      if (!config.all && !failed || movie.durationMillis() == 0) Files.deleteIfExists(file);
      else {
        String json = "{\"start_epoch_ms\": " + epochMs + ", \"duration_ms\": " + movie.durationMillis()
            + ", \"fps\": " + config.fps + ", \"width\": " + width + ", \"height\": " + height + ", \"format\": \"avi\"}\n";
        Files.writeString(file.resolveSibling(TestBundles.folder(cls, method) + ".json"), json, StandardOpenOption.CREATE_NEW);
      }
    } catch (IOException | RuntimeException e) {
      warning(e);
    } finally {
      movie = null;
    }
  }

  private void warning(Exception e) {
    System.err.println("[apksim] could not record " + cls + "#" + method + ": " + e);
  }
}
