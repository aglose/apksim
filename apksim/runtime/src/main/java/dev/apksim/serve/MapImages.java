package dev.apksim.serve;

import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.ImageOutputStream;

/**
 * {@code apksim map-images}: the small pictures of an app map (scripts/appmap.py, docs/app-map.md). A crawl's captures
 * are full-size PNGs, hundreds of megabytes for a large app; the map draws every screen at once, so it wants a few
 * kilobytes each. Reads lines {@code SOURCE<TAB>TARGET<TAB>MAX_WIDTH<TAB>QUALITY} on standard input and answers each
 * with one line: {@code ok<TAB>TARGET<TAB>WIDTH<TAB>HEIGHT} (the source's size) or {@code error<TAB>TARGET<TAB>why}.
 * A source named on several lines is decoded once. A picture is never made larger. Plain JVM, apksim.jar alone.
 */
public final class MapImages {
  private MapImages() {}

  private record Job(Path target, int width, float quality) {}

  public static void main(String[] args) throws Exception {
    System.setProperty("java.awt.headless", "true");
    ImageIO.setUseCache(false);
    Map<String, List<Job>> bySource = new LinkedHashMap<>();
    try (BufferedReader in = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8))) {
      for (String line; (line = in.readLine()) != null; ) {
        if (line.isEmpty()) continue;
        String[] f = line.split("\t", -1);
        if (f.length != 4) {
          System.err.println("apksim map-images: expected SOURCE<TAB>TARGET<TAB>MAX_WIDTH<TAB>QUALITY: " + line);
          System.exit(2);
        }
        bySource.computeIfAbsent(f[0], k -> new ArrayList<>())
            .add(new Job(Path.of(f[1]), Integer.parseInt(f[2]), Float.parseFloat(f[3])));
      }
    }
    // Others share this machine, and each decoded capture is 6 MB (24 MB for a tablet's).
    int threads = Math.max(1, Math.min(6, Runtime.getRuntime().availableProcessors() / 2));
    ExecutorService pool = Executors.newFixedThreadPool(threads, r -> {
      Thread t = new Thread(r, "apksim-map-images");
      t.setDaemon(true);
      return t;
    });
    bySource.forEach((source, jobs) -> pool.execute(() -> convert(source, jobs)));
    pool.shutdown();
    pool.awaitTermination(1, TimeUnit.HOURS);
    System.out.flush();
  }

  private static void convert(String source, List<Job> jobs) {
    BufferedImage image;
    try {
      BufferedImage read = ImageIO.read(new File(source));
      if (read == null) throw new IOException("not a picture this JVM reads");
      image = opaque(read);
    } catch (Exception | OutOfMemoryError e) {
      for (Job j : jobs) answer("error\t" + j.target + "\t" + reason(e));
      return;
    }
    for (Job j : jobs) {
      try {
        write(shrink(image, j.width), j.target, j.quality);
        answer("ok\t" + j.target + "\t" + image.getWidth() + "\t" + image.getHeight());
      } catch (Exception | OutOfMemoryError e) {
        answer("error\t" + j.target + "\t" + reason(e));
      }
    }
  }

  private static String reason(Throwable e) {
    return String.valueOf(e.getMessage()).replaceAll("\\s+", " ");
  }

  private static void answer(String line) {
    synchronized (System.out) {
      System.out.println(line);
    }
  }

  /** JPEG has no transparency: what is see-through (a floating window's corners) becomes black, as on the display. */
  private static BufferedImage opaque(BufferedImage in) {
    BufferedImage out = new BufferedImage(in.getWidth(), in.getHeight(), BufferedImage.TYPE_INT_RGB);
    Graphics2D g = out.createGraphics();
    g.drawImage(in, 0, 0, null);
    g.dispose();
    return out;
  }

  /**
   * Each target pixel is the average of the source pixels it covers, the ones on its edge by their share. (Java2D's
   * bilinear scaling reads four pixels whatever the ratio, which turns small text into specks at a sixth of its size.)
   */
  static BufferedImage shrink(BufferedImage in, int maxWidth) {
    int w = in.getWidth(), h = in.getHeight();
    if (maxWidth <= 0 || w <= maxWidth) return in;
    int tw = maxWidth, th = Math.max(1, Math.round((float) h * tw / w));
    int[] src = ((DataBufferInt) in.getRaster().getDataBuffer()).getData();
    // Across, then down: sums are kept as floats, so nothing is rounded twice.
    float[] mid = new float[tw * h * 3];
    double sx = (double) w / tw, sy = (double) h / th;
    for (int x = 0; x < tw; x++) {
      double from = x * sx, to = Math.min(w, from + sx);
      int first = (int) from, last = Math.min(w - 1, (int) Math.ceil(to) - 1);
      for (int i = first; i <= last; i++) {
        float share = (float) ((Math.min(to, i + 1) - Math.max(from, i)) / (to - from));
        for (int y = 0, s = i, d = x * 3; y < h; y++, s += w, d += tw * 3) {
          int p = src[s];
          mid[d] += share * (p >> 16 & 255);
          mid[d + 1] += share * (p >> 8 & 255);
          mid[d + 2] += share * (p & 255);
        }
      }
    }
    BufferedImage out = new BufferedImage(tw, th, BufferedImage.TYPE_INT_RGB);
    int[] dst = ((DataBufferInt) out.getRaster().getDataBuffer()).getData();
    float[] row = new float[tw * 3];
    for (int y = 0; y < th; y++) {
      java.util.Arrays.fill(row, 0.5f);  // rounds as it is cut to an int below
      double from = y * sy, to = Math.min(h, from + sy);
      int first = (int) from, last = Math.min(h - 1, (int) Math.ceil(to) - 1);
      for (int i = first; i <= last; i++) {
        float share = (float) ((Math.min(to, i + 1) - Math.max(from, i)) / (to - from));
        for (int k = 0, s = i * tw * 3; k < row.length; k++, s++) row[k] += share * mid[s];
      }
      for (int x = 0, k = 0, d = y * tw; x < tw; x++, d++) {
        int r = Math.min(255, (int) row[k++]), g = Math.min(255, (int) row[k++]), b = Math.min(255, (int) row[k++]);
        dst[d] = r << 16 | g << 8 | b;
      }
    }
    return out;
  }

  /** Written beside its place and renamed, so a page being read never sees half a picture. */
  private static void write(BufferedImage image, Path target, float quality) throws IOException {
    Files.createDirectories(target.toAbsolutePath().getParent());
    Path part = target.resolveSibling(target.getFileName() + ".part");
    ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
    try {
      ImageWriteParam p = writer.getDefaultWriteParam();
      p.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
      p.setCompressionQuality(quality);
      p.setProgressiveMode(ImageWriteParam.MODE_DISABLED);
      Files.deleteIfExists(part);
      try (ImageOutputStream out = ImageIO.createImageOutputStream(part.toFile())) {
        writer.setOutput(out);
        writer.write(null, new IIOImage(image, null, null), p);
      }
      Files.move(part, target, StandardCopyOption.REPLACE_EXISTING);
    } finally {
      writer.dispose();
      Files.deleteIfExists(part);
    }
  }
}
