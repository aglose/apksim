package dev.apksim.art;

import java.awt.Color;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import static java.nio.file.StandardOpenOption.CREATE_NEW;
import static java.nio.file.StandardOpenOption.WRITE;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageWriteParam;
import javax.imageio.stream.MemoryCacheImageOutputStream;

/** Headless test movies in MjpegRecorder's AVI layout. The caller supplies captures and their real times. */
final class ArtMovie implements AutoCloseable {
  private static final int HEADER = 224;  // through the movi fourcc
  private static final int MAX_SECONDS = 30 * 60;
  private static final int MAX_BYTES = 256 << 20;

  private final FileChannel out;
  private final BufferedImage canvas;
  private final int width, height, fps;
  private final int[] sizes;  // one JPEG length per frame, enough to reconstruct idx1
  private int frames, chunks;
  private long start;
  private ByteBuffer previous;
  private boolean finished;

  ArtMovie(Path file, int width, int height, int fps) throws IOException {
    validate(width, height, fps);
    this.width = width;
    this.height = height;
    this.fps = fps;
    sizes = new int[MAX_SECONDS * fps];
    canvas = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
    this.out = FileChannel.open(file, CREATE_NEW, WRITE);
  }

  ArtMovie(FileChannel out, int width, int height, int fps) throws IOException {
    validate(width, height, fps);
    this.width = width;
    this.height = height;
    this.fps = fps;
    sizes = new int[MAX_SECONDS * fps];
    canvas = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
    this.out = out;
  }

  private static void validate(int width, int height, int fps) throws IOException {
    if (width < 1 || height < 1 || width > 4096 || height > 4096 || width * height > 8 * 1024 * 1024)
      throw new IOException("Invalid movie size " + width + "x" + height);
    if (fps < 1 || fps > 30) throw new IOException("Invalid movie frame rate " + fps);
  }

  long durationMillis() { return frames * 1000L / fps; }

  /** The first capture is frame zero. Repeat the last JPEG up to the nearest frame to this capture. */
  void frame(BufferedImage image, long elapsedMillis) throws IOException {
    frame(image, elapsedMillis, false);
  }

  void frame(BufferedImage image, long elapsedMillis, boolean last) throws IOException {
    if (!out.isOpen()) throw new IOException("Movie closed");
    if (elapsedMillis < 0) throw new IOException("Negative movie time");
    if (frames == 0) start = elapsedMillis;
    long elapsed = elapsedMillis - start;
    if (elapsed < 0) return;
    if (elapsed >= MAX_SECONDS * 1000L) throw new IOException("Movie duration limit exceeded");
    int slot = (int) ((elapsed * fps + 500) / 1000);
    if (last) slot = Math.max(slot, frames);
    if (slot < frames) return;
    if (slot >= sizes.length) throw new IOException("Movie duration limit exceeded");

    ByteBuffer next = encode(image);
    // Check the whole gap, including the final index, before writing any duplicates.
    long repeat = previous == null ? 0 : (long) (slot - frames) * previous.limit();
    if (HEADER + chunks + repeat + next.limit() + 8 + 16L * (slot + 1) > MAX_BYTES)
      throw new IOException("Movie size limit exceeded");
    if (frames == 0) write(header());
    while (frames < slot) append(previous);
    append(next);
    previous = next;
  }

  /** Extend a still picture using the last compressed frame, without keeping a full screen. */
  void hold(long elapsedMillis) throws IOException {
    if (previous == null || elapsedMillis <= start) return;
    long count = (elapsedMillis - start) * fps / 1000;
    while (frames < count && frames < sizes.length
        && HEADER + chunks + previous.limit() + 8 + 16L * (frames + 1) <= MAX_BYTES) append(previous);
  }

  private ByteBuffer encode(BufferedImage image) throws IOException {
    var g = canvas.createGraphics();
    try {
      g.setColor(Color.BLACK);
      g.fillRect(0, 0, width, height);
      double scale = Math.min(1, Math.min((double) width / image.getWidth(), (double) height / image.getHeight()));
      int w = Math.max(1, (int) Math.round(scale * image.getWidth()));
      int h = Math.max(1, (int) Math.round(scale * image.getHeight()));
      g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.drawImage(image, (width - w) / 2, (height - h) / 2, w, h, null);
    } finally {
      g.dispose();
    }

    var bytes = new ByteArrayOutputStream();
    var writers = ImageIO.getImageWritersByFormatName("jpeg");
    if (!writers.hasNext()) throw new IOException("No JPEG writer");
    var writer = writers.next();
    try (var stream = new MemoryCacheImageOutputStream(bytes)) {
      var param = writer.getDefaultWriteParam();
      param.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
      param.setCompressionQuality(0.8f);
      writer.setOutput(stream);
      writer.write(null, new IIOImage(canvas, null, null), param);
    } finally {
      writer.dispose();
    }
    int n = bytes.size();
    // RIFF chunks are word aligned. The length in the chunk and index excludes the pad byte.
    return le(8 + n + (n & 1)).put(tag("00dc")).putInt(n).put(bytes.toByteArray()).rewind();
  }

  private void append(ByteBuffer chunk) throws IOException {
    write(chunk.rewind());
    sizes[frames++] = chunk.getInt(4);
    chunks += chunk.limit();
  }

  private void write(ByteBuffer data) throws IOException {
    while (data.hasRemaining()) out.write(data);
  }

  void finish() throws IOException {
    if (finished || !out.isOpen()) return;
    finished = true;
    ByteBuffer index = le(8 + 16 * frames);
    index.put(tag("idx1")).putInt(16 * frames);
    int offset = 4;  // relative to the movi fourcc
    for (int i = 0; i < frames; i++) {
      int n = sizes[i];
      index.put(tag("00dc")).putInt(0x10).putInt(offset).putInt(n);
      offset += 8 + n + (n & 1);
    }
    out.position(HEADER + chunks);
    write(index.flip());
    out.truncate(out.position());
    out.position(0);
    write(header());
  }

  @Override public void close() throws IOException {
    if (!out.isOpen()) return;
    try (out) { finish(); }
  }

  private ByteBuffer header() {
    ByteBuffer b = le(HEADER);
    b.put(tag("RIFF")).putInt(HEADER + chunks + 16 * frames).put(tag("AVI ")); // idx1 header cancels RIFF header
    b.put(tag("LIST")).putInt(4 + 64 + 8 + 116).put(tag("hdrl"));
    b.put(tag("avih")).putInt(56);
    b.putInt(1_000_000 / fps).putInt(0).putInt(0).putInt(0x10);  // AVIF_HASINDEX
    b.putInt(frames).putInt(0).putInt(1).putInt(0).putInt(width).putInt(height);
    b.putInt(0).putInt(0).putInt(0).putInt(0);
    b.put(tag("LIST")).putInt(4 + 64 + 48).put(tag("strl"));
    b.put(tag("strh")).putInt(56).put(tag("vids")).put(tag("MJPG"));
    b.putInt(0).putInt(0).putInt(0);
    b.putInt(1).putInt(fps).putInt(0).putInt(frames);  // scale, rate, start, length
    b.putInt(0).putInt(-1).putInt(0);
    b.putInt(0).putShort((short) width).putShort((short) height);
    b.put(tag("strf")).putInt(40);
    b.putInt(40).putInt(width).putInt(height).putShort((short) 1).putShort((short) 24).put(tag("MJPG"));
    b.putInt(width * height * 3).putInt(0).putInt(0).putInt(0).putInt(0);
    b.put(tag("LIST")).putInt(4 + chunks).put(tag("movi"));
    return b.flip();
  }

  private static ByteBuffer le(int size) { return ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN); }
  private static byte[] tag(String text) { return text.getBytes(StandardCharsets.US_ASCII); }
}
