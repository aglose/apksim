package android.media;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.net.Uri;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.Map;
import java.util.Objects;

/** Local guest media. The engine keeps its own descriptor and reads samples without moving the caller’s cursor. */
public final class MediaExtractor {
  public static final int SAMPLE_FLAG_ENCRYPTED = 2, SAMPLE_FLAG_PARTIAL_FRAME = 4, SAMPLE_FLAG_SYNC = 1,
      SEEK_TO_CLOSEST_SYNC = 2, SEEK_TO_NEXT_SYNC = 1, SEEK_TO_PREVIOUS_SYNC = 0;
  public MediaExtractor() {}
  private native void open(FileDescriptor fd, long offset, long length, MediaDataSource data) throws IOException;

  public void setDataSource(Context context, Uri uri, Map<String, String> headers) throws IOException {
    String scheme = DataSources.scheme(uri);
    if ("file".equals(scheme)) { setDataSource(uri.getPath()); return; }
    if ("http".equals(scheme) || "https".equals(scheme)) { setDataSource(DataSources.download(uri.toString(), headers)); return; }
    try (AssetFileDescriptor fd = context.getContentResolver().openAssetFileDescriptor(uri, "r")) {
      if (fd == null) throw new IOException("Cannot open media source");
      setDataSource(fd);
    }
  }
  public void setDataSource(String path) throws IOException {
    setDataSource(path, null);
  }
  public void setDataSource(String path, Map<String, String> headers) throws IOException {
    if (DataSources.isHttp(path)) { setDataSource(DataSources.download(path, headers)); return; }
    if (path.startsWith("file://")) path = Uri.parse(path).getPath();
    try (FileInputStream file = new FileInputStream(path)) { setDataSource(file.getFD()); }
  }
  public void setDataSource(AssetFileDescriptor afd) throws IOException {
    long length = afd.getDeclaredLength();
    setDataSource(afd.getFileDescriptor(), afd.getStartOffset(), length < 0 ? Long.MAX_VALUE : length);
  }
  public void setDataSource(FileDescriptor fd) throws IOException { setDataSource(fd, 0, Long.MAX_VALUE); }
  public void setDataSource(FileDescriptor fd, long offset, long length) throws IOException {
    open(Objects.requireNonNull(fd), offset, length, null);
  }
  public void setDataSource(MediaDataSource dataSource) throws IOException {
    open(null, 0, 0, Objects.requireNonNull(dataSource));
  }
  native String metadata(int key);
  native int frameIndex(long timeUs, int option);
  native int[][] frames(int index, int count, int[] size);
  public native int getTrackCount();
  public native MediaFormat getTrackFormat(int index);
  public native void selectTrack(int index);
  public native void unselectTrack(int index);
  public native boolean advance();
  public native void seekTo(long timeUs, int mode);
  public native int readSampleData(ByteBuffer byteBuf, int offset);
  public native int getSampleTrackIndex();
  public native long getSampleTime();
  public native long getSampleSize();
  public native int getSampleFlags();
  public long getCachedDuration() { return -1; }
  public boolean hasCacheReachedEndOfStream() { return true; }
  public native void release();
}
