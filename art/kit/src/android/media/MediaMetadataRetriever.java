package android.media;

import android.content.Context;
import android.graphics.Bitmap;
import android.net.Uri;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/** Local sources use the same guest-only inputs as MediaExtractor. */
public class MediaMetadataRetriever implements AutoCloseable {
  public static final int METADATA_KEY_ALBUM = 1, METADATA_KEY_ALBUMARTIST = 13, METADATA_KEY_ARTIST = 2,
      METADATA_KEY_AUTHOR = 3, METADATA_KEY_BITRATE = 20, METADATA_KEY_BITS_PER_SAMPLE = 39,
      METADATA_KEY_CAPTURE_FRAMERATE = 25, METADATA_KEY_CD_TRACK_NUMBER = 0, METADATA_KEY_COLOR_RANGE = 37,
      METADATA_KEY_COLOR_STANDARD = 35, METADATA_KEY_COLOR_TRANSFER = 36, METADATA_KEY_COMPILATION = 15,
      METADATA_KEY_COMPOSER = 4, METADATA_KEY_DATE = 5, METADATA_KEY_DISC_NUMBER = 14, METADATA_KEY_DURATION = 9,
      METADATA_KEY_EXIF_LENGTH = 34, METADATA_KEY_EXIF_OFFSET = 33, METADATA_KEY_GENRE = 6,
      METADATA_KEY_HAS_AUDIO = 16, METADATA_KEY_HAS_IMAGE = 26, METADATA_KEY_HAS_VIDEO = 17,
      METADATA_KEY_IMAGE_COUNT = 27, METADATA_KEY_IMAGE_HEIGHT = 30, METADATA_KEY_IMAGE_PRIMARY = 28,
      METADATA_KEY_IMAGE_ROTATION = 31, METADATA_KEY_IMAGE_WIDTH = 29, METADATA_KEY_LOCATION = 23,
      METADATA_KEY_MIMETYPE = 12, METADATA_KEY_NUM_TRACKS = 10, METADATA_KEY_SAMPLERATE = 38, METADATA_KEY_TITLE = 7,
      METADATA_KEY_VIDEO_FRAME_COUNT = 32, METADATA_KEY_VIDEO_HEIGHT = 19, METADATA_KEY_VIDEO_ROTATION = 24,
      METADATA_KEY_VIDEO_WIDTH = 18, METADATA_KEY_WRITER = 11, METADATA_KEY_XMP_LENGTH = 42,
      METADATA_KEY_XMP_OFFSET = 41, METADATA_KEY_YEAR = 8, OPTION_CLOSEST = 3, OPTION_CLOSEST_SYNC = 2,
      OPTION_NEXT_SYNC = 1, OPTION_PREVIOUS_SYNC = 0;
  public MediaMetadataRetriever() {}
  private MediaExtractor source;

  private interface Open { void read(MediaExtractor input) throws IOException; }

  private synchronized void replace(Open open) {
    MediaExtractor input = new MediaExtractor();
    try { open.read(input); }
    catch (java.io.FileNotFoundException e) { throw new IllegalArgumentException("Cannot access media", e); }
    catch (IOException e) { throw new RuntimeException("setDataSource failed", e); }
    MediaExtractor previous = source;
    source = input;
    if (previous != null) previous.release();
  }

  public void setDataSource(String path) {
    if (path == null) throw new IllegalArgumentException("null path");
    replace(input -> input.setDataSource(path));
  }
  public void setDataSource(String uri, Map<String, String> headers) {
    if (uri == null) throw new IllegalArgumentException("null uri");
    replace(input -> input.setDataSource(uri, headers));
  }
  public void setDataSource(FileDescriptor fd) { setDataSource(fd, 0, Long.MAX_VALUE); }
  public void setDataSource(FileDescriptor fd, long offset, long length) {
    if (fd == null || offset < 0 || length < 0) throw new IllegalArgumentException();
    replace(input -> input.setDataSource(fd, offset, length));
  }
  public void setDataSource(Context context, Uri uri) {
    if (uri == null) throw new IllegalArgumentException("null uri");
    replace(input -> input.setDataSource(context, uri, null));
  }
  public void setDataSource(MediaDataSource dataSource) {
    if (dataSource == null) throw new IllegalArgumentException();
    replace(input -> input.setDataSource(dataSource));
  }

  public synchronized String extractMetadata(int keyCode) { return source == null ? null : source.metadata(keyCode); }
  public byte[] getEmbeddedPicture() { return null; }
  public Bitmap getFrameAtTime() { return getFrameAtTime(-1); }
  public Bitmap getFrameAtTime(long timeUs) { return getFrameAtTime(timeUs, OPTION_CLOSEST_SYNC); }
  public Bitmap getFrameAtTime(long timeUs, int option) { return getFrameAtTime(timeUs, option, null); }
  public Bitmap getFrameAtTime(long timeUs, int option, BitmapParams params) {
    return atTime(timeUs, option, 0, 0, params);
  }
  public Bitmap getScaledFrameAtTime(long timeUs, int option, int w, int h) {
    return getScaledFrameAtTime(timeUs, option, w, h, null);
  }
  public Bitmap getScaledFrameAtTime(long timeUs, int option, int w, int h, BitmapParams params) {
    if (w <= 0 || h <= 0) throw new IllegalArgumentException("Invalid frame dimensions");
    return atTime(timeUs, option, w, h, params);
  }
  private synchronized Bitmap atTime(long timeUs, int option, int w, int h, BitmapParams params) {
    if (option < 0 || option > OPTION_CLOSEST) throw new IllegalArgumentException("Invalid option");
    if (source == null) return null;
    int index = source.frameIndex(timeUs, option);
    if (index < 0) return null;
    try { return frames(index, 1, w, h, params).get(0); }
    catch (IllegalStateException unavailable) { return null; }
  }
  private static IllegalStateException empty() { return new IllegalStateException("No retriever available"); }
  public Bitmap getFrameAtIndex(int index) { return getFrameAtIndex(index, null); }
  public Bitmap getFrameAtIndex(int index, BitmapParams params) { return getFramesAtIndex(index, 1, params).get(0); }
  public List<Bitmap> getFramesAtIndex(int index, int count) { return getFramesAtIndex(index, count, null); }
  public synchronized List<Bitmap> getFramesAtIndex(int index, int count, BitmapParams params) {
    if (source == null) throw empty();
    return frames(index, count, 0, 0, params);
  }
  private List<Bitmap> frames(int index, int count, int w, int h, BitmapParams params) {
    int[] size = {w, h};
    int[][] pixels = source.frames(index, count, size);
    Bitmap.Config config = params != null && params.wanted == Bitmap.Config.RGB_565
        ? Bitmap.Config.RGB_565 : Bitmap.Config.ARGB_8888;
    ArrayList<Bitmap> result = new ArrayList<>();
    for (int[] frame : pixels) result.add(Bitmap.createBitmap(frame, size[0], size[1], config));
    if (params != null) params.actual = config;
    return result;
  }
  public Bitmap getImageAtIndex(int imageIndex) { throw empty(); }
  public Bitmap getImageAtIndex(int imageIndex, BitmapParams params) { throw empty(); }
  public Bitmap getPrimaryImage() { throw empty(); }
  public Bitmap getPrimaryImage(BitmapParams params) { throw empty(); }
  @Override public void close() throws IOException { release(); }
  public synchronized void release() throws IOException {
    MediaExtractor previous = source;
    source = null;
    if (previous != null) previous.release();
  }

  public static final class BitmapParams {
    private Bitmap.Config wanted = Bitmap.Config.ARGB_8888, actual = wanted;
    public void setPreferredConfig(Bitmap.Config config) { if (config == null) throw new IllegalArgumentException("preferred config can't be null"); wanted = config; }
    public Bitmap.Config getPreferredConfig() { return wanted; }
    public Bitmap.Config getActualConfig() { return actual; }
  }
}
