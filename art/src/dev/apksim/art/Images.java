package dev.apksim.art;

import dev.apksim.art.Bitmaps.Pixels;
import java.awt.image.BufferedImage;
import java.awt.image.Raster;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.zip.CRC32;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.Inflater;
import javax.imageio.ImageIO;
import javax.imageio.ImageReader;
import javax.imageio.metadata.IIOMetadataNode;
import javax.imageio.stream.MemoryCacheImageInputStream;
import javax.imageio.stream.MemoryCacheImageOutputStream;

/** Image files: PNG and WebP here, JPEG, GIF and BMP through the JDK's readers. */
final class Images {
  /** A file that is not the image it claims to be. */
  static final class Bad extends RuntimeException {
    private static final long serialVersionUID = 1;
    Bad(String message) { super(message); }
  }

  record Info(String mime, int width, int height) {}
  record Decoded(Pixels pixels, String mime) {}
  /** A frame of an animation as shown, with the time until the next one in milliseconds. */
  record Shown(Pixels pixels, int duration) {}
  /** loops counts plays, 0 for endless. */
  record Movie(List<Shown> frames, int loops, String mime) {}

  private static final byte[] PNG = {(byte) 0x89, 'P', 'N', 'G', 13, 10, 26, 10};

  static String mime(byte[] b) {
    if (b.length > 8 && Arrays.equals(b, 0, 8, PNG, 0, 8)) return "image/png";
    if (b.length > 3 && (b[0] & 255) == 0xff && (b[1] & 255) == 0xd8) return "image/jpeg";
    if (b.length > 10 && b[0] == 'G' && b[1] == 'I' && b[2] == 'F') return "image/gif";
    if (WebP.matches(b)) return "image/webp";
    if (b.length > 26 && b[0] == 'B' && b[1] == 'M') return "image/bmp";
    if (b.length > 12 && new String(b, 4, 4, StandardCharsets.ISO_8859_1).equals("ftyp"))
      throw new UnsupportedOperationException("image format " + new String(b, 8, 4, StandardCharsets.ISO_8859_1).trim());
    return null;
  }

  private static int be(byte[] b, int at) { return (b[at] & 255) << 24 | (b[at + 1] & 255) << 16 | (b[at + 2] & 255) << 8 | b[at + 3] & 255; }
  private static int le(byte[] b, int at) { return b[at] & 255 | (b[at + 1] & 255) << 8; }

  /** The type and size, reading no further than the header. Null when nothing recognizes the data. */
  static Info info(InputStream in) throws IOException {
    byte[] b = in.readNBytes(32);
    String mime = mime(b);
    if (mime == null) return null;
    switch (mime) {
      case "image/png" -> { return new Info(mime, be(b, 16), be(b, 20)); }
      case "image/gif" -> { return new Info(mime, le(b, 6), le(b, 8)); }
      case "image/bmp" -> { return new Info(mime, le(b, 18) | le(b, 20) << 16, Math.abs(le(b, 22) | le(b, 24) << 16)); }
      case "image/webp" -> { int[] size = WebP.size(b); return new Info(mime, size[0], size[1]); }
      default -> {}
    }
    var all = new java.io.DataInputStream(new java.io.SequenceInputStream(new ByteArrayInputStream(b, 2, b.length - 2), in));
    try {
      while (true) {
        int marker = all.readUnsignedByte();
        if (marker != 0xff) continue;
        while (marker == 0xff) marker = all.readUnsignedByte();
        if (marker == 0 || marker == 1 || marker >= 0xd0 && marker <= 0xd8) continue;
        int length = all.readUnsignedShort();
        if (marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc) {
          all.readUnsignedByte();
          int h = all.readUnsignedShort();
          return new Info(mime, all.readUnsignedShort(), h);
        }
        if (marker == 0xd9 || marker == 0xda) return null;
        all.skipNBytes(length - 2);
      }
    } catch (java.io.EOFException e) {
      return null;
    }
  }

  static Decoded decode(byte[] b) throws IOException {
    String mime = mime(b);
    if (mime == null) return null;
    Pixels p;
    try {
      p = switch (mime) {
        case "image/png" -> png(b);
        case "image/webp" -> {
          WebP.File file = WebP.read(b);
          WebP.Frame f = file.frames().get(0);
          if (f.width() == file.width() && f.height() == file.height()) yield straight(f.argb(), f.width(), f.height(), f.alpha());
          yield movie(b).frames.get(0).pixels;
        }
        default -> host(b);
      };
    } catch (IndexOutOfBoundsException | NegativeArraySizeException | DataFormatException e) {
      throw new IOException("damaged " + mime, e);
    }
    return p == null ? null : new Decoded(p, mime);
  }

  /** Premultiplies in place. */
  static Pixels straight(int[] argb, int w, int h, boolean alpha) {
    Pixels p = new Pixels(w, h);
    p.alpha = alpha;
    int[] out = Bitmaps.pixels(p);
    for (int i = 0; i < out.length; i++) out[i] = alpha ? Blend.premultiply(argb[i]) : argb[i] | 0xff000000;
    return p;
  }

  private static Pixels host(byte[] b) throws IOException {
    try (var in = new MemoryCacheImageInputStream(new ByteArrayInputStream(b))) {
      var readers = ImageIO.getImageReaders(in);
      if (!readers.hasNext()) return null;
      ImageReader reader = readers.next();
      try {
        reader.setInput(in, true, true);
        BufferedImage image;
        try { image = reader.read(0); }
        catch (javax.imageio.IIOException e) {
          if (!reader.canReadRaster()) throw e;
          image = cmyk(reader.readRaster(0, null), adobe(b));
        }
        return copy(image);
      } finally { reader.dispose(); }
    } catch (RuntimeException e) {
      throw new IOException("damaged image", e); // the JDK's readers fail in many ways on malformed files
    }
  }

  private static Pixels copy(BufferedImage image) {
    int w = image.getWidth(), h = image.getHeight();
    return straight(image.getRGB(0, 0, w, h, null, 0, w), w, h, image.getColorModel().hasAlpha());
  }

  /** The color transform of the Adobe marker: 0 none, 2 YCCK, -1 without a marker. */
  private static int adobe(byte[] b) {
    for (int at = 2; at + 16 < b.length && (b[at] & 255) == 0xff; at += 2 + ((b[at + 2] & 255) << 8 | b[at + 3] & 255)) {
      if ((b[at + 1] & 255) == 0xee && b[at + 4] == 'A' && b[at + 5] == 'd') return b[at + 15];
      if ((b[at + 1] & 255) == 0xda) break;
    }
    return -1;
  }

  private static BufferedImage cmyk(Raster raster, int transform) throws IOException {
    if (raster.getNumBands() != 4) throw new IOException("JPEG with " + raster.getNumBands() + " components");
    int w = raster.getWidth(), h = raster.getHeight();
    BufferedImage out = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
    int[] row = new int[4 * w];
    for (int y = 0; y < h; y++) {
      raster.getPixels(0, y, w, 1, row);
      for (int x = 0; x < w; x++) {
        double c = row[4 * x], m = row[4 * x + 1], ye = row[4 * x + 2];
        int k = row[4 * x + 3];
        if (transform == 2) {
          double cb = m - 128, cr = ye - 128, l = c;
          c = l + 1.402 * cr;
          m = l - .34414 * cb - .71414 * cr;
          ye = l + 1.772 * cb;
        }
        // Adobe stores inverted ink.
        if (transform < 0) { c = 255 - c; m = 255 - m; ye = 255 - ye; k = 255 - k; }
        out.setRGB(x, y, channel(c * k / 255) << 16 | channel(m * k / 255) << 8 | channel(ye * k / 255));
      }
    }
    return out;
  }

  private static int channel(double v) { return (int) Math.min(255, Math.max(0, v + .5)); }

  // ---- PNG ----

  private static Pixels png(byte[] b) throws IOException, DataFormatException {
    int w = be(b, 16), h = be(b, 20), depth = b[24], type = b[25];
    boolean interlaced = b[28] != 0;
    if (w <= 0 || h <= 0 || (long) w * h > 100_000_000) throw new IOException("PNG size");
    byte[] palette = null, clear = null;
    Bitmaps.Patch patch = null;
    ByteArrayOutputStream data = new ByteArrayOutputStream(b.length);
    for (int at = 8; at + 12 <= b.length; ) {
      int length = be(b, at), body = at + 8;
      if (length < 0 || (long) body + length > b.length) length = b.length - body;
      String kind = new String(b, at + 4, 4, StandardCharsets.ISO_8859_1);
      switch (kind) {
        case "PLTE" -> palette = Arrays.copyOfRange(b, body, body + length);
        case "tRNS" -> clear = Arrays.copyOfRange(b, body, body + length);
        case "IDAT" -> data.write(b, body, length);
        case "npTc" -> patch = Bitmaps.Patch.of(Arrays.copyOfRange(b, body, body + length));
        default -> {}
      }
      if (kind.equals("IEND")) break;
      at = body + length + 4;
    }
    int channels = switch (type) { case 0, 3 -> 1; case 2 -> 3; case 4 -> 2; case 6 -> 4; default -> throw new IOException("PNG color type"); };
    int bits = channels * depth, step = Math.max(1, bits / 8);
    int[] argb = new int[w * h];
    int[][] passes = interlaced ? new int[][]{{0, 0, 8, 8}, {4, 0, 8, 8}, {0, 4, 4, 8}, {2, 0, 4, 4}, {0, 2, 2, 4}, {1, 0, 2, 2}, {0, 1, 1, 2}}
        : new int[][]{{0, 0, 1, 1}};
    Inflater inflater = new Inflater();
    inflater.setInput(data.toByteArray());
    try {
      for (int[] pass : passes) {
        int pw = (w - pass[0] + pass[2] - 1) / pass[2], ph = (h - pass[1] + pass[3] - 1) / pass[3];
        if (pw <= 0 || ph <= 0) continue;
        int size = (pw * bits + 7) / 8;
        byte[] row = new byte[size + 1], above = new byte[size + 1];
        for (int y = 0; y < ph; y++) {
          for (int got = 0; got < row.length; ) {
            int n = inflater.inflate(row, got, row.length - got);
            if (n == 0 && (inflater.finished() || inflater.needsInput() || inflater.needsDictionary())) throw new IOException("truncated PNG");
            got += n;
          }
          unfilter(row, above, step);
          for (int x = 0; x < pw; x++)
            argb[(pass[1] + y * pass[3]) * w + pass[0] + x * pass[2]] = pixel(row, x, type, depth, palette, clear);
          byte[] swap = above;
          above = row;
          row = swap;
        }
      }
    } finally { inflater.end(); }
    Pixels p = straight(argb, w, h, type >= 4 || clear != null);
    p.patch = patch;
    return p;
  }

  private static void unfilter(byte[] row, byte[] above, int step) throws IOException {
    int n = row.length;
    switch (row[0]) {
      case 0 -> {}
      case 1 -> { for (int i = 1 + step; i < n; i++) row[i] += row[i - step]; }
      case 2 -> { for (int i = 1; i < n; i++) row[i] += above[i]; }
      case 3 -> { for (int i = 1; i < n; i++) row[i] += (byte) ((i > step ? row[i - step] & 255 : 0) + (above[i] & 255) >> 1); }
      case 4 -> {
        for (int i = 1; i < n; i++) {
          int a = i > step ? row[i - step] & 255 : 0, b = above[i] & 255, c = i > step ? above[i - step] & 255 : 0;
          int pa = Math.abs(b - c), pb = Math.abs(a - c), pc = Math.abs(a + b - 2 * c);
          row[i] += (byte) (pa <= pb && pa <= pc ? a : pb <= pc ? b : c);
        }
      }
      default -> throw new IOException("PNG filter");
    }
  }

  private static int sample(byte[] row, int i, int depth) {
    return switch (depth) {
      case 8 -> row[1 + i] & 255;
      case 16 -> (row[1 + 2 * i] & 255) << 8 | row[2 + 2 * i] & 255;
      default -> { int bit = i * depth; yield (row[1 + (bit >> 3)] & 255) >> 8 - depth - (bit & 7) & (1 << depth) - 1; }
    };
  }

  private static int pixel(byte[] row, int x, int type, int depth, byte[] palette, byte[] clear) {
    int top = depth - 8;
    switch (type) {
      case 3 -> {
        int i = sample(row, x, depth);
        if (palette == null || 3 * i + 2 >= palette.length) return 0xff000000;
        int a = clear != null && i < clear.length ? clear[i] & 255 : 255;
        return a << 24 | (palette[3 * i] & 255) << 16 | (palette[3 * i + 1] & 255) << 8 | palette[3 * i + 2] & 255;
      }
      case 0 -> {
        int v = sample(row, x, depth), a = clear != null && clear.length >= 2 && v == ((clear[0] & 255) << 8 | clear[1] & 255) ? 0 : 255;
        v = depth < 8 ? v * 255 / ((1 << depth) - 1) : v >> top;
        return a << 24 | v * 0x10101;
      }
      case 4 -> { return sample(row, 2 * x + 1, depth) >> top << 24 | (sample(row, 2 * x, depth) >> top) * 0x10101; }
      default -> {
        int n = type == 2 ? 3 : 4, r = sample(row, n * x, depth), g = sample(row, n * x + 1, depth), b = sample(row, n * x + 2, depth), a = 255;
        if (type == 6) a = sample(row, 4 * x + 3, depth) >> top;
        else if (clear != null && clear.length >= 6 && r == ((clear[0] & 255) << 8 | clear[1] & 255)
            && g == ((clear[2] & 255) << 8 | clear[3] & 255) && b == ((clear[4] & 255) << 8 | clear[5] & 255)) a = 0;
        return a << 24 | r >> top << 16 | g >> top << 8 | b >> top;
      }
    }
  }

  private static void chunk(ByteArrayOutputStream out, String kind, byte[] body) {
    byte[] name = kind.getBytes(StandardCharsets.ISO_8859_1);
    CRC32 crc = new CRC32();
    crc.update(name);
    crc.update(body);
    out.writeBytes(word(body.length));
    out.writeBytes(name);
    out.writeBytes(body);
    out.writeBytes(word((int) crc.getValue()));
  }
  private static byte[] word(int v) { return new byte[]{(byte) (v >> 24), (byte) (v >> 16), (byte) (v >> 8), (byte) v}; }

  static byte[] encode(Pixels p, String format, int quality) {
    int w = p.getWidth(), h = p.getHeight();
    int[] argb = Bitmaps.pixels(p).clone();
    // Our encoders emit untagged eight-bit images. Write their sRGB appearance.
    if (p.spaceId() != 0) for (int i = 0; i < argb.length; i++) argb[i] = p.pixel(i);
    else for (int i = 0; i < argb.length; i++) argb[i] = p.alpha ? Blend.straight(argb[i]) : argb[i] | 0xff000000;
    // Nothing here writes lossy WebP. A lossless file holds the same picture for any quality.
    if (format.startsWith("WEBP")) return WebPLossless.encode(argb, w, h, p.alpha);
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    if (format.equals("PNG")) {
      out.writeBytes(PNG);
      byte[] head = Arrays.copyOf(word(w), 13);
      System.arraycopy(word(h), 0, head, 4, 4);
      head[8] = 8;
      head[9] = (byte) (p.alpha ? 6 : 2);
      chunk(out, "IHDR", head);
      int n = p.alpha ? 4 : 3;
      byte[] raw = new byte[h * (1 + n * w)];
      for (int y = 0, at = 0, i = 0; y < h; y++) {
        raw[at++] = (byte) (y == 0 ? 1 : 2);
        for (int x = 0; x < w; x++, i++) {
          int c = argb[i], from = y > 0 ? argb[i - w] : x > 0 ? argb[i - 1] : 0;
          for (int k = 0; k < n; k++) { int s = k == 3 ? 24 : 16 - 8 * k; raw[at++] = (byte) ((c >>> s) - (from >>> s)); }
        }
      }
      Deflater deflater = new Deflater();
      deflater.setInput(raw);
      deflater.finish();
      ByteArrayOutputStream packed = new ByteArrayOutputStream();
      byte[] part = new byte[65536];
      while (!deflater.finished()) packed.write(part, 0, deflater.deflate(part));
      deflater.end();
      chunk(out, "IDAT", packed.toByteArray());
      chunk(out, "IEND", new byte[0]);
      return out.toByteArray();
    }
    if (!format.equals("JPEG")) throw new UnsupportedOperationException("Bitmap.compress " + format);
    BufferedImage image = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
    // JPEG has no alpha. Android leaves transparent parts black, which premultiplied colors already are.
    System.arraycopy(Bitmaps.pixels(p), 0, Bitmaps.pixels(image), 0, argb.length);
    var writer = ImageIO.getImageWritersByFormatName("jpeg").next();
    try (var stream = new MemoryCacheImageOutputStream(out)) {
      var param = writer.getDefaultWriteParam();
      param.setCompressionMode(javax.imageio.ImageWriteParam.MODE_EXPLICIT);
      param.setCompressionQuality(quality / 100f);
      writer.setOutput(stream);
      writer.write(null, new javax.imageio.IIOImage(image, null, null), param);
    } catch (IOException e) {
      throw new java.io.UncheckedIOException(e);
    } finally { writer.dispose(); }
    return out.toByteArray();
  }

  // ---- animations ----

  /** Null for a still image. */
  static Movie movie(byte[] b) throws IOException {
    String mime = mime(b);
    if ("image/webp".equals(mime)) {
      WebP.File file = WebP.read(b);
      if (file.frames().size() == 1 && file.frames().get(0).duration() == 0) {
        WebP.Frame only = file.frames().get(0);
        if (only.width() == file.width() && only.height() == file.height()) return null;
      }
      int[] canvas = new int[file.width() * file.height()];
      List<Shown> shown = new ArrayList<>();
      for (WebP.Frame f : file.frames()) {
        for (int y = 0; y < f.height(); y++) for (int x = 0; x < f.width(); x++) {
          int at = (f.y() + y) * file.width() + f.x() + x, c = Blend.premultiply(f.argb()[y * f.width() + x]);
          canvas[at] = f.blend() ? Blend.SRC_OVER.mix(c, canvas[at]) : c;
        }
        shown.add(shown(canvas, file.width(), file.height(), f.duration()));
        if (f.clear()) for (int y = 0; y < f.height(); y++)
          Arrays.fill(canvas, (f.y() + y) * file.width() + f.x(), (f.y() + y) * file.width() + f.x() + f.width(), 0);
      }
      return new Movie(shown, file.loops(), mime);
    }
    if (!"image/gif".equals(mime)) return null;
    try (var in = new MemoryCacheImageInputStream(new ByteArrayInputStream(b))) {
      ImageReader reader = ImageIO.getImageReadersByFormatName("gif").next();
      try {
        reader.setInput(in, false);
        int count = reader.getNumImages(true), w = le(b, 6), h = le(b, 8), loops = 1;
        if (count < 2) return null;
        int[] canvas = new int[w * h];
        List<Shown> shown = new ArrayList<>();
        for (int i = 0; i < count; i++) {
          BufferedImage image = reader.read(i);
          var root = (IIOMetadataNode) reader.getImageMetadata(i).getAsTree("javax_imageio_gif_image_1.0");
          var place = (IIOMetadataNode) root.getElementsByTagName("ImageDescriptor").item(0);
          var control = (IIOMetadataNode) root.getElementsByTagName("GraphicControlExtension").item(0);
          int left = Integer.parseInt(place.getAttribute("imageLeftPosition")), top = Integer.parseInt(place.getAttribute("imageTopPosition"));
          var extensions = root.getElementsByTagName("ApplicationExtension");
          for (int k = 0; k < extensions.getLength(); k++) {
            Object block = ((IIOMetadataNode) extensions.item(k)).getUserObject();
            if (block instanceof byte[] d && d.length >= 3 && d[0] == 1) loops = le(d, 1) == 0 ? 0 : le(d, 1) + 1;
          }
          String disposal = control == null ? "none" : control.getAttribute("disposalMethod");
          int delay = control == null ? 0 : 10 * Integer.parseInt(control.getAttribute("delayTime"));
          int[] before = disposal.equals("restoreToPrevious") ? canvas.clone() : null;
          Pixels frame = copy(image);
          int[] part = Bitmaps.pixels(frame);
          for (int y = 0; y < frame.getHeight() && top + y < h; y++) for (int x = 0; x < frame.getWidth() && left + x < w; x++) {
            int c = part[y * frame.getWidth() + x];
            if (c >>> 24 != 0) canvas[(top + y) * w + left + x] = c;
          }
          shown.add(shown(canvas, w, h, delay <= 10 ? 100 : delay)); // as browsers and Android do for "no delay"
          if (before != null) canvas = before;
          else if (disposal.equals("restoreToBackgroundColor"))
            for (int y = top; y < Math.min(h, top + frame.getHeight()); y++) Arrays.fill(canvas, y * w + left, y * w + Math.min(w, left + frame.getWidth()), 0);
        }
        return new Movie(shown, loops, mime);
      } finally { reader.dispose(); }
    }
  }

  private static Shown shown(int[] canvas, int w, int h, int duration) {
    Pixels p = new Pixels(w, h);
    p.mutable = false;
    System.arraycopy(canvas, 0, Bitmaps.pixels(p), 0, canvas.length);
    return new Shown(p, duration);
  }

  /** EXIF orientation of a JPEG, 1 when upright or unknown. */
  static int orientation(byte[] b) {
    for (int at = 2; at + 10 < b.length && (b[at] & 255) == 0xff && (b[at + 1] & 255) != 0xda; at += 2 + ((b[at + 2] & 255) << 8 | b[at + 3] & 255)) {
      if ((b[at + 1] & 255) != 0xe1 || b[at + 4] != 'E' || b[at + 5] != 'x') continue;
      int tiff = at + 10;
      if (tiff + 8 > b.length) return 1;
      var data = java.nio.ByteBuffer.wrap(b, tiff, b.length - tiff).slice()
          .order(b[tiff] == 'I' ? java.nio.ByteOrder.LITTLE_ENDIAN : java.nio.ByteOrder.BIG_ENDIAN);
      int ifd = data.getInt(4);
      if (ifd < 0 || ifd + 2 > data.limit()) return 1;
      for (int i = 0, n = data.getShort(ifd); i < n && ifd + 14 + 12 * i <= data.limit(); i++)
        if (data.getShort(ifd + 2 + 12 * i) == 0x112) return data.getShort(ifd + 10 + 12 * i);
      return 1;
    }
    return 1;
  }
}
