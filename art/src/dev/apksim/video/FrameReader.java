package dev.apksim.video;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;

/** Optional single-purpose decoder. Only a raw elementary stream crosses the pipe, never a guest path or URL. */
public final class FrameReader {
  private static final int INPUT_LIMIT = 32 << 20, MAX_PIXELS = 4096 * 2160;
  private FrameReader() {}

  public static boolean available() {
    String exe = System.getenv("APKSIM_ART_FFMPEG");
    return exe != null && Path.of(exe).isAbsolute() && java.nio.file.Files.isExecutable(Path.of(exe));
  }

  public static boolean available(String mime) {
    return MacCodecs.supported(mime, false) || available();
  }

  /** Decode a complete group of Annex B access units to presentation-order Surface pixels. */
  public static int[][] group(boolean hevc, byte[] bytes, int w, int h, int start, int count) throws IOException {
    long pixels = (long) w * h;
    if (w < 1 || h < 1 || pixels > MAX_PIXELS || count < 1 || count > 512 || start < 0 || start > 512 - count ||
        pixels * count > (12 << 20) || bytes.length > INPUT_LIMIT || !available())
      throw new IOException("Unsupported decoder or group size");
    return decode(System.getenv("APKSIM_ART_FFMPEG"), hevc ? "hevc" : "h264",
        "trim=start_frame=" + start + ":end_frame=" + (start + count) + ",scale=" + w + ":" + h, out -> out.write(bytes), count, (int) pixels);
  }

  static int[][] read(Mp4 file, int index, int count, int[] size) throws IOException {
    Mp4.Track t = file.first(true);
    if (t == null) throw new IllegalStateException("No video track");
    if (size == null || size.length != 2 || size[0] < 0 || size[1] < 0 || (size[0] == 0) != (size[1] == 0))
      throw new IllegalArgumentException("Invalid frame dimensions");
    if (index < 0 || count <= 0 || index > t.count - count)
      throw new IllegalArgumentException("Frames outside the video track");
    String exe = System.getenv("APKSIM_ART_FFMPEG");
    if (!available(t.mime))
      throw new IllegalStateException("Set APKSIM_ART_FFMPEG to an absolute FFmpeg path for video frames");
    String format = switch (t.mime) {
      case "video/avc" -> "h264";
      case "video/hevc" -> "hevc";
      case "video/x-vnd.on2.vp8", "video/x-vnd.on2.vp9" -> "ivf";
      default -> throw new IllegalStateException("Unsupported video track " + t.mime);
    };
    if (t.width <= 0 || t.height <= 0 || (long) t.width * t.height > MAX_PIXELS)
      throw new IOException("Invalid video dimensions");
    int w = t.rotation % 180 == 0 ? t.width : t.height, h = t.rotation % 180 == 0 ? t.height : t.width;
    double scale = size[0] == 0 ? 1 : Math.min((double) size[0] / w, (double) size[1] / h);
    size[0] = Math.max(1, (int) Math.round(w * scale));
    size[1] = Math.max(1, (int) Math.round(h * scale));
    long pixels = (long) size[0] * size[1];
    if (pixels > MAX_PIXELS || count > 512 || pixels * count > (12 << 20))
      throw new IllegalArgumentException("Requested frames too large");

    // A closed group starts at a sync sample. Keep decode order and let the decoder reorder B frames.
    int start = index, end = index + count;
    while (start > 0 && !t.sync[start]) start--;
    while (end < t.count && !t.sync[end]) end++;
    if (end - start > 4096) throw new IOException("Too many samples between sync points");
    if (MacCodecs.supported(t.mime, false) && !available())
      return MacCodecs.read(file, t, start, end, index, count, size);
    ByteArrayOutputStream data = new ByteArrayOutputStream();
    if ("ivf".equals(format)) {
      byte[] header = new byte[32];
      ByteBuffer hb = ByteBuffer.wrap(header).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      hb.put((byte) 'D').put((byte) 'K').put((byte) 'I').put((byte) 'F');
      hb.putShort((short) 0).putShort((short) 32);
      String fourcc = "video/x-vnd.on2.vp8".equals(t.mime) ? "VP80" : "VP90";
      for (int c = 0; c < 4; c++) hb.put((byte) fourcc.charAt(c));
      hb.putShort((short) t.width).putShort((short) t.height);
      hb.putInt(1000).putInt(1).putInt(end - start).putInt(0);
      append(data, header);
      byte[] frameHeader = new byte[12];
      for (int i = start; i < end; i++) {
        if (t.size[i] > INPUT_LIMIT - data.size() - 12) throw new IOException("Encoded sample too large");
        byte[] sample = file.sample(t, i);
        ByteBuffer fb = ByteBuffer.wrap(frameHeader).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        fb.putInt(sample.length).putLong(i - start);
        append(data, frameHeader);
        append(data, sample);
      }
    } else {
      for (byte[] csd : t.csd) append(data, csd);
      for (int i = start; i < end; i++) {
        if (t.size[i] > INPUT_LIMIT - data.size()) throw new IOException("Encoded sample too large");
        append(data, file.sample(t, i));
      }
    }
    String rotate = switch (t.rotation) {
      case 90 -> "transpose=clock,";
      case 180 -> "hflip,vflip,";
      case 270 -> "transpose=cclock,";
      default -> "";
    };
    String filters = "trim=start_frame=" + (index - start) + ":end_frame=" + (index - start + count)
        + "," + rotate + "scale=" + size[0] + ":" + size[1];
    return decode(exe, format, filters, data::writeTo, count, (int) pixels);
  }

  private static void append(ByteArrayOutputStream data, byte[] bytes) throws IOException {
    if (bytes.length > INPUT_LIMIT - data.size()) throw new IOException("Encoded video range too large");
    data.write(bytes);
  }

  private static ProcessBuilder command(String exe, String... args) {
    ProcessBuilder builder = new ProcessBuilder(exe);
    java.util.Collections.addAll(builder.command(), args);
    builder.directory(Path.of(exe).getParent().toFile());
    builder.redirectError(ProcessBuilder.Redirect.DISCARD);
    builder.environment().keySet().removeIf(k -> !k.equalsIgnoreCase("SystemRoot"));
    return builder;
  }

  // Older FFmpeg uses -vsync. Newer versions removed it. Probe the host executable once,
  // without media, so a bad stream can never trigger another decode or change the option.
  private static String syncOption;
  private static synchronized String syncOption(String exe) throws IOException {
    if (syncOption != null) return syncOption;
    for (String option : new String[]{"-fps_mode", "-vsync"}) {
      Process probe = command(exe, "-nostdin", "-v", "error", option, "passthrough", "-version")
          .redirectOutput(ProcessBuilder.Redirect.DISCARD).start();
      try {
        probe.getOutputStream().close();
        if (!probe.waitFor(5, TimeUnit.SECONDS)) throw new IOException("FFmpeg option check timed out");
        if (probe.exitValue() == 0) return syncOption = option;
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new IOException("Interrupted while checking FFmpeg options", e);
      } finally {
        if (probe.isAlive()) probe.destroyForcibly();
      }
    }
    throw new IOException("FFmpeg requires -fps_mode or -vsync passthrough");
  }

  private interface Feed { void writeTo(OutputStream out) throws IOException; }

  private static int[][] decode(String exe, String format, String filters, Feed data,
                                int count, int pixels) throws IOException {
    ProcessBuilder builder = command(exe, "-nostdin", "-v", "error", "-xerror",
        "-protocol_whitelist", "pipe", "-max_alloc", "67108864", "-threads", "1", "-max_pixels", Integer.toString(MAX_PIXELS),
        "-f", format, "-i", "pipe:0", "-an", "-sn", "-dn", "-filter_threads", "1", "-vf", filters,
        "-threads", "1", syncOption(exe), "passthrough", "-pix_fmt", "argb", "-f", "rawvideo", "pipe:1");
    Process p = builder.start();
    p.onExit().orTimeout(15, TimeUnit.SECONDS).exceptionally(e -> p.destroyForcibly());
    // Drain concurrently with feeding the decoder so neither pipe can fill up and block the other.
    Thread writer = new Thread(() -> {
      try (OutputStream out = p.getOutputStream()) { data.writeTo(out); }
      catch (IOException failed) { p.destroyForcibly(); }
    }, "apksim-video-feed");
    writer.setDaemon(true);
    try (DataInputStream in = new DataInputStream(p.getInputStream())) {
      writer.start();
      int[][] frames = new int[count][pixels];
      byte[] row = new byte[4 * Math.min(16384, pixels)];
      for (int[] frame : frames) {
        for (int i = 0; i < pixels; i += row.length / 4) {
          int length = Math.min(pixels - i, row.length / 4);
          in.readFully(row, 0, length * 4);
          ByteBuffer.wrap(row).asIntBuffer().get(frame, i, length);
        }
      }
      if (in.read() != -1 || p.waitFor() != 0) throw new IOException("Unexpected decoder output");
      return frames;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("Interrupted while decoding video", e);
    } finally {
      if (p.isAlive()) p.destroyForcibly();
    }
  }
}
