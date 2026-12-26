package dev.apksim.video;

import android.graphics.Bitmap;
import android.media.MediaMetadataRetriever;
import java.io.Closeable;
import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.function.UnaryOperator;

/**
 * What a sound or video file says about itself, as MediaMetadataRetriever's keys: an MP4's from its boxes ({@link
 * Mp4}), the duration of the sound files {@link MediaProbe} knows. Behind the retriever, and what the MediaStore
 * provider's scan fills its columns from.
 */
public final class MediaFacts implements Closeable {
  private final MediaInput in;
  private final Mp4 mp4;
  private final Map<Integer, String> values = new HashMap<>();

  private MediaFacts(MediaInput in, Mp4 mp4) {
    this.in = in;
    this.mp4 = mp4;
  }

  public static MediaFacts file(String path) throws IOException {
    return read(MediaInput.path(path));
  }

  /** The facts of [in], which they close with them; empty for a file nothing here reads. */
  static MediaFacts read(MediaInput in) throws IOException {
    try {
      Mp4 mp4 = Mp4.looksLike(in) ? Mp4.read(in) : null;
      MediaFacts f = new MediaFacts(in, mp4);
      if (mp4 != null) f.movie();
      else f.sound();
      return f;
    } catch (IOException e) {
      in.close();
      throw e;
    }
  }

  private void put(int key, Object value) {
    if (value != null) values.put(key, String.valueOf(value));
  }

  private void movie() {
    Mp4.Track v = mp4.first(true), a = mp4.first(false);
    long us = mp4.durationUs();
    if (us >= 0) put(MediaMetadataRetriever.METADATA_KEY_DURATION, us / 1000);
    put(MediaMetadataRetriever.METADATA_KEY_MIMETYPE, v != null ? "video/mp4" : "audio/mp4");
    put(MediaMetadataRetriever.METADATA_KEY_NUM_TRACKS, mp4.tracks.size());
    if (a != null) {
      put(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO, "yes");
      put(MediaMetadataRetriever.METADATA_KEY_SAMPLERATE, a.rate);
    }
    if (v != null) {
      put(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO, "yes");
      put(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH, v.width);
      put(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT, v.height);
      put(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION, v.rotation);
      put(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT, v.count);
    }
    if (us > 0) put(MediaMetadataRetriever.METADATA_KEY_BITRATE, in.length() * 8_000_000L / us);
    long made = mp4.createdMs();
    SimpleDateFormat date = new SimpleDateFormat("yyyyMMdd'T'HHmmss.SSS'Z'", Locale.ROOT);
    date.setTimeZone(TimeZone.getTimeZone("UTC"));
    // The platform prints the container's own epoch for a file that gives no time.
    put(MediaMetadataRetriever.METADATA_KEY_DATE, date.format(new Date(made == 0 ? -2082844800000L : made)));
    put(MediaMetadataRetriever.METADATA_KEY_TITLE, mp4.title);
    put(MediaMetadataRetriever.METADATA_KEY_ARTIST, mp4.artist);
    put(MediaMetadataRetriever.METADATA_KEY_ALBUM, mp4.album);
    put(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST, mp4.albumArtist);
    put(MediaMetadataRetriever.METADATA_KEY_COMPOSER, mp4.composer);
    put(MediaMetadataRetriever.METADATA_KEY_GENRE, mp4.genre);
    put(MediaMetadataRetriever.METADATA_KEY_YEAR, mp4.year);
  }

  private void sound() throws IOException {
    byte[] h = new byte[12];
    if (!Mp4.fill(in, 0, h, h.length)) return;
    String four = new String(h, 0, 4, java.nio.charset.StandardCharsets.ISO_8859_1);
    String mime = four.equals("RIFF") && h[8] == 'W' && h[9] == 'A' ? "audio/x-wav" : four.equals("fLaC") ? "audio/flac"
        : four.equals("OggS") ? "audio/ogg" : four.startsWith("ID3") || (h[0] & 0xff) == 0xff && (h[1] & 0xe6) == 0xe2 ? "audio/mpeg"
        : (h[0] & 0xff) == 0xff && (h[1] & 0xf6) == 0xf0 ? "audio/aac-adts" : null;
    if (mime == null) return;
    put(MediaMetadataRetriever.METADATA_KEY_MIMETYPE, mime);
    put(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO, "yes");
    put(MediaMetadataRetriever.METADATA_KEY_NUM_TRACKS, 1);
    int ms = MediaProbe.readMs(in);
    if (ms > 0) put(MediaMetadataRetriever.METADATA_KEY_DURATION, ms);
  }

  /** The value of a MediaMetadataRetriever.METADATA_KEY_*, or null. */
  public String get(int key) {
    return values.get(key);
  }

  public long number(int key) {
    String v = values.get(key);
    return v == null ? -1 : Long.parseLong(v);
  }

  /** When the file says it was made, in milliseconds since 1970, or 0. */
  public long createdMs() {
    return mp4 == null ? 0 : mp4.createdMs();
  }

  public boolean video() {
    return mp4 != null && mp4.first(true) != null;
  }

  /** The picture at [timeUs] (below 0: a representative one), by the retriever's OPTION_*, or null. */
  Bitmap frame(long timeUs, int option, int w, int h, boolean fit) {
    Mp4.Track t = mp4 == null ? null : mp4.first(true);
    if (t == null || t.count == 0) return null;
    long at = Math.max(0, timeUs);
    int before = t.syncBefore(at), after = t.syncAfter(at);
    int index = switch (option) {
      case 1 /* OPTION_NEXT_SYNC */ -> after < 0 ? -1 : after;
      case 2 /* OPTION_CLOSEST_SYNC */ -> after < 0 || at - t.pts[before] <= t.pts[after] - at ? before : after;
      case 3 /* OPTION_CLOSEST */ -> closest(t, at);
      default -> before;
    };
    return sample(t, index, w, h, fit);
  }

  private static int closest(Mp4.Track t, long at) {
    int best = 0;
    for (int i = 1; i < t.count; i++) if (Math.abs(t.pts[i] - at) < Math.abs(t.pts[best] - at)) best = i;
    return best;
  }

  /** The framework has already checked the range against the video frame count. Equal times keep decode order. */
  List<Bitmap> framesAt(int index, int count, UnaryOperator<Bitmap> convert) {
    Mp4.Track t = mp4 == null ? null : mp4.first(true);
    if (t == null || index < 0 || index >= t.count || count > t.count - index) {
      throw new IllegalStateException("No frame at index " + index);
    }
    Integer[] order = new Integer[t.count];
    for (int i = 0; i < order.length; i++) order[i] = i;
    java.util.Arrays.sort(order, java.util.Comparator.comparingLong(i -> t.pts[i]));
    List<Bitmap> out = new ArrayList<>();
    // A MediaDataSource can throw or change its answer on a repeated read. Preserve its calls too.
    boolean reuse = count > 1 && !VideoToolbox.REORDERS && !in.callsApp();
    try (Frames.Batch batch = reuse ? new Frames.Batch(mp4, t, order, index, count) : null) {
      for (int i = index; i < index + count; i++) {
        Bitmap b = batch == null ? sample(t, order[i], 0, 0, false) : batch.get(order[i]);
        if (b == null) break;
        Bitmap result = null;
        try {
          result = convert.apply(b);
        } finally {
          if (result != b) b.recycle();
        }
        if (result == null) break;
        out.add(result);
      }
      if (out.size() == count) return out;
    } catch (IOException ignored) {
      // A short read, like a missing picture, fails at the first index we could not return.
    } finally {
      if (out.size() != count) for (Bitmap b : out) b.recycle();
    }
    throw new IllegalStateException("No frame at index " + (index + out.size()));
  }

  private Bitmap sample(Mp4.Track t, int index, int w, int h, boolean fit) {
    try {
      return Frames.at(mp4, t, index, w, h, fit);
    } catch (IOException e) {
      return null;
    }
  }

  /** A video's thumbnail, no larger than [w]x[h], or null. */
  public Bitmap thumbnail(int w, int h) {
    return frame(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, w, h, true);
  }

  @Override
  public void close() {
    try {
      in.close();
    } catch (IOException ignored) {
      // a file only read
    }
  }
}
