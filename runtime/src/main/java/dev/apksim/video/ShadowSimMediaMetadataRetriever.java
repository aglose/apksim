package dev.apksim.video;

import android.content.Context;
import android.graphics.Bitmap;
import android.media.MediaDataSource;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowMediaMetadataRetriever;
import org.robolectric.shadows.util.DataSource;
import org.robolectric.util.ReflectionHelpers;

/**
 * MediaMetadataRetriever on real files ({@link MediaFacts}): an MP4's duration, size, rotation, tags and pictures
 * (H.264, HEVC and VP9, with the decoders MediaCodec has), and a sound file's type and duration. A value somebody gave
 * Robolectric with addMetadata(), addFrame() or addException() still wins. A source nothing here reads answers null,
 * as before; a local file that is not there throws IllegalArgumentException, as on a device.
 */
@Implements(MediaMetadataRetriever.class)
public class ShadowSimMediaMetadataRetriever extends ShadowMediaMetadataRetriever {
  private MediaFacts facts;

  private interface Open {
    MediaInput open() throws IOException;
  }

  private void open(DataSource ds, Open open) {
    close();
    for (String table : new String[] {"metadata", "frames", "scaledFrames"}) {
      if (((Map<?, ?>) ReflectionHelpers.getStaticField(ShadowMediaMetadataRetriever.class, table)).containsKey(ds)) return;
    }
    try {
      MediaInput in = open.open();
      if (in != null) facts = MediaFacts.read(in);
    } catch (java.io.FileNotFoundException | SecurityException e) {
      throw new IllegalArgumentException(String.valueOf(e.getMessage()), e);
    } catch (IOException e) {
      throw new RuntimeException("setDataSource failed: status = 0x80000000", e);
    }
  }

  private void close() {
    if (facts != null) facts.close();
    facts = null;
  }

  @Implementation
  @Override
  protected void setDataSource(String path) {
    super.setDataSource(path);
    if (path == null) throw new IllegalArgumentException("null path");
    open(DataSource.toDataSource(path), () -> MediaInput.open(path, null));
  }

  @Implementation
  @Override
  protected void setDataSource(Context context, Uri uri) {
    super.setDataSource(context, uri);
    open(DataSource.toDataSource(context, uri), () -> MediaHttp.accepts(uri.toString()) ? MediaHttp.open(uri.toString(), null, null) : MediaInput.uri(context, uri));
  }

  @Implementation
  @Override
  @SuppressWarnings("rawtypes")
  protected void setDataSource(String uri, Map headers) {
    close();
    super.setDataSource(uri, headers);
    open(DataSource.toDataSource(uri, headers), () -> MediaInput.open(uri, headers));
  }

  @Implementation
  @Override
  protected void setDataSource(FileDescriptor fd, long offset, long length) {
    super.setDataSource(fd, offset, length);
    open(DataSource.toDataSource(fd, offset, length), () -> MediaInput.descriptor(fd, offset, length));
  }

  @Implementation
  @Override
  protected void setDataSource(MediaDataSource source) {
    super.setDataSource(source);
    open(DataSource.toDataSource(source), () -> MediaInput.source(source));
  }

  @Implementation
  @Override
  protected String extractMetadata(int key) {
    return facts != null ? facts.get(key) : super.extractMetadata(key);
  }

  @Implementation
  @Override
  protected Bitmap getFrameAtTime() {
    return facts != null ? facts.frame(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 0, 0, false) : super.getFrameAtTime();
  }

  @Implementation
  @Override
  protected Bitmap getFrameAtTime(long timeUs, int option) {
    return facts != null ? facts.frame(timeUs, option, 0, 0, false) : super.getFrameAtTime(timeUs, option);
  }

  @Implementation
  @Override
  protected Bitmap getFrameAtTime(long timeUs, int option, MediaMetadataRetriever.BitmapParams params) {
    return facts != null ? as(facts.frame(timeUs, option, 0, 0, false), params) : super.getFrameAtTime(timeUs, option, params);
  }

  @Implementation
  @Override
  protected Bitmap getScaledFrameAtTime(long timeUs, int option, int w, int h) {
    return facts != null ? facts.frame(timeUs, option, w, h, false) : super.getScaledFrameAtTime(timeUs, option, w, h);
  }

  @Implementation
  protected Bitmap getScaledFrameAtTime(long timeUs, int option, int w, int h, MediaMetadataRetriever.BitmapParams params) {
    return facts != null ? as(facts.frame(timeUs, option, w, h, false), params) : super.getScaledFrameAtTime(timeUs, option, w, h);
  }

  @Implementation
  protected List<Bitmap> _getFrameAtIndex(int index, int count, MediaMetadataRetriever.BitmapParams params) {
    List<Bitmap> out = new ArrayList<>();
    for (int i = 0; i < count; i++) {
      Bitmap b = facts == null ? null : as(facts.frameAt(index + i), params);
      if (b == null) throw new IllegalStateException("No frame at index " + (index + i));
      out.add(b);
    }
    return out;
  }

  private static Bitmap as(Bitmap b, MediaMetadataRetriever.BitmapParams params) {
    if (b == null || params == null) return b;
    Bitmap.Config c = params.getPreferredConfig();
    return c == null || c == b.getConfig() ? b : b.copy(c, true);
  }

  @Implementation
  protected void release() {
    close();
  }
}
