package dev.apksim.video;

import android.media.MediaCodec;
import android.media.MediaFormat;
import android.media.MediaMuxer;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.Resetter;
import org.robolectric.shadows.ShadowMediaMuxer;
import org.robolectric.util.ReflectionHelpers;

/**
 * MediaMuxer writing real MP4 and 3GP files ({@link Mp4Writer}): H.264, HEVC, MPEG-4 video and AAC, with rotation,
 * location and B-frames. Robolectric's writes the samples one after the other with no container around them, which
 * nothing can open again. WebM, HEIF and Ogg output, and a descriptor with no file behind it, keep Robolectric's, with
 * a line on stderr. The framework's own code checks the state (start before write, stop once) as on a device.
 */
@Implements(MediaMuxer.class)
public class ShadowSimMediaMuxer extends ShadowMediaMuxer {
  private static final Map<Long, Mp4Writer> WRITERS = new ConcurrentHashMap<>();
  /** The stream Robolectric's path constructor opened, closed with the muxer. */
  private static final Map<Long, FileOutputStream> STREAMS = new ConcurrentHashMap<>();
  private static final AtomicLong IDS = new AtomicLong(1);

  @Implementation
  protected static long nativeSetup(FileDescriptor fd, int format) throws IOException {
    boolean threeGp = format == MediaMuxer.OutputFormat.MUXER_OUTPUT_3GPP;
    if (format == MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4 || threeGp) {
      String path = null;
      try {
        path = dev.apksim.Descriptors.path(fd);
      } catch (IOException e) {
        System.err.println("[apksim] MediaMuxer: " + e.getMessage() + ": writes bare samples there, not an MP4");
      }
      if (path != null) {
        Mp4Writer w = new Mp4Writer(path, threeGp);
        long id = IDS.getAndIncrement();
        WRITERS.put(id, w);
        Map<FileDescriptor, FileOutputStream> opened = ReflectionHelpers.getStaticField(ShadowMediaMuxer.class, "fdToStream");
        FileOutputStream own = opened.remove(fd);
        if (own != null) STREAMS.put(id, own);
        return id;
      }
    } else {
      System.err.println("[apksim] MediaMuxer: output format " + format + " is not written here, only MP4 and 3GP: bare samples instead");
    }
    return ShadowMediaMuxer.nativeSetup(fd, format);
  }

  private static int integer(Map<String, Object> f, String key) {
    return f.get(key) instanceof Number n ? n.intValue() : 0;
  }

  @Implementation
  protected static int nativeAddTrack(long id, String[] keys, Object[] values) {
    Mp4Writer w = WRITERS.get(id);
    if (w == null) return ShadowMediaMuxer.nativeAddTrack(id, keys, values);
    Map<String, Object> f = new HashMap<>();
    for (int i = 0; i < keys.length; i++) f.put(keys[i], values[i]);
    String mime = String.valueOf(f.get(MediaFormat.KEY_MIME));
    boolean video = mime.startsWith("video/");
    int a = integer(f, video ? MediaFormat.KEY_WIDTH : MediaFormat.KEY_SAMPLE_RATE);
    int b = integer(f, video ? MediaFormat.KEY_HEIGHT : MediaFormat.KEY_CHANNEL_COUNT);
    if (!Mp4Writer.takes(mime) || a <= 0 || b <= 0) {
      System.err.println("[apksim] MediaMuxer: cannot add a " + mime + " track (H.264, HEVC, MPEG-4 and AAC, with their size or rate)");
      throw new IllegalStateException("Failed to add the track to the muxer");
    }
    java.util.List<byte[]> csd = new java.util.ArrayList<>();
    for (int i = 0; f.get("csd-" + i) instanceof ByteBuffer c; i++) csd.add(copy(c, 0, c.limit()));
    synchronized (w) {
      w.tracks.add(new Mp4Writer.Track(mime, video ? a : 0, video ? b : 0, video ? 0 : a, video ? 0 : b, csd.toArray(new byte[0][])));
      return w.tracks.size() - 1;
    }
  }

  private static byte[] copy(ByteBuffer buffer, int offset, int size) {
    byte[] b = new byte[size];
    ByteBuffer d = buffer.duplicate();
    d.limit(offset + size).position(offset);
    d.get(b);
    return b;
  }

  @Implementation
  protected static void nativeSetOrientationHint(long id, int degrees) {
    Mp4Writer w = WRITERS.get(id);
    if (w != null) w.rotation = degrees;
  }

  @Implementation
  protected static void nativeSetLocation(long id, int latitude, int longitude) {
    Mp4Writer w = WRITERS.get(id);
    if (w != null) w.location = String.format(java.util.Locale.ROOT, "%+08.4f%+09.4f/", latitude / 1e4, longitude / 1e4);
  }

  @Implementation
  protected static void nativeStart(long id) {
    Mp4Writer w = WRITERS.get(id);
    if (w == null) return;
    try {
      synchronized (w) {
        w.start();
      }
    } catch (IOException e) {
      throw new IllegalStateException("Failed to start the muxer", e);
    }
  }

  @Implementation
  protected static void nativeWriteSampleData(long id, int track, ByteBuffer buffer, int offset, int size, long ptsUs, int flags) {
    Mp4Writer w = WRITERS.get(id);
    if (w == null) {
      ShadowMediaMuxer.nativeWriteSampleData(id, track, buffer, offset, size, ptsUs, flags);
      return;
    }
    synchronized (w) {
      Mp4Writer.Track t = w.tracks.get(track);
      if ((flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
        // Parameter sets an encoder gave as a buffer, for a track added without them.
        if (t.csd.length == 0) t.csd = new byte[][] {copy(buffer, offset, size)};
        return;
      }
      if (size == 0) {
        if ((flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) t.endUs = ptsUs;
        return;
      }
      try {
        w.write(t, copy(buffer, offset, size), ptsUs, (flags & MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0);
      } catch (IOException e) {
        throw new IllegalStateException("writeSampleData returned an error", e);
      }
    }
  }

  @Implementation
  protected static void nativeStop(long id) {
    Mp4Writer w = WRITERS.get(id);
    if (w == null) {
      ShadowMediaMuxer.nativeStop(id);
      return;
    }
    try {
      synchronized (w) {
        if (w.tracks.stream().allMatch(t -> t.count == 0)) throw new IOException("no samples were written");
        w.stop();
      }
    } catch (IOException e) {
      throw new IllegalStateException("Failed to stop the muxer", e);
    }
  }

  @Implementation
  protected static void nativeRelease(long id) {
    close(WRITERS.remove(id));
    close(STREAMS.remove(id));
  }

  private static void close(java.io.Closeable c) {
    if (c == null) return;
    try {
      c.close();
    } catch (IOException ignored) {
      // written already, or the app gave up on it
    }
  }

  @Resetter
  public static void reset() {
    for (Long id : WRITERS.keySet()) nativeRelease(id);
  }
}
