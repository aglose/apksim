package dev.apksim.video;

import android.content.ContentResolver;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.media.MediaDataSource;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.media.SyncParams;
import android.net.Uri;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.net.HttpCookie;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowMediaPlayer;
import org.robolectric.shadows.util.DataSource;
import org.robolectric.util.ReflectionHelpers;

/**
 * MediaPlayer over files: a data source nobody registered with addMediaInfo() is a sound or movie of the length its
 * container says (see {@link MediaProbe}) that plays silently and unseen, so prepare, start, onPrepared, getDuration,
 * a movie's getVideoWidth/Height and onCompletion are as on a device, where Robolectric's ShadowMediaPlayer throws
 * "Don't know what to do with dataSource" and ended the app (issue 488). A source registered by someone else stays as
 * registered; one this class registered is probed again at every call (Robolectric's keys are coarse: every
 * MediaDataSource is one key, a path its string, so a file rewritten in place or another MediaDataSource would get the
 * first one's duration). A local file that cannot be opened throws FileNotFoundException, as a device does. A source
 * whose length nothing here can read (a file of another kind) gets a placeholder length in a running instance; in
 * a test run it stays Robolectric's error, since a test that forgot addMediaInfo() should hear of it.
 *
 * <p>setPlaybackParams' speed moves the position and the completion; which states and values it takes, and the
 * defaults, are AOSP's (libmedia's MediaPlayer, NuPlayer and its Renderer; issue 1633).
 */
@Implements(MediaPlayer.class)
public class ShadowSimMediaPlayer extends ShadowMediaPlayer {
  /** The MediaInfo this class put there, which it may therefore replace. */
  private static final Map<DataSource, MediaInfo> OURS = new ConcurrentHashMap<>();

  private static final boolean TEST_RUN = System.getProperty("apksim.instrument") != null;

  private int width, height;
  private volatile Input remote;
  private Thread download;
  private MediaInfo preparedInfo;

  /** A private snapshot. During a pause its speed is the one to resume at. */
  private PlaybackParams rate = defaultRate();
  /** NuPlayer's mPaused: getPlaybackParams' speed reads 0. */
  private boolean paused;
  private SyncParams sync = defaultSync();
  private float syncFrameRate = -1;
  /** Started since the source was set: a device's player has its Renderer, which supports no sync settings. */
  private boolean rendering;
  /** The playback event in the handler's queue. */
  private MediaEvent queued;

  /** A source's duration, -1 when it cannot be read. */
  private interface Probe {
    int durationMs() throws IOException;
  }

  private interface Input {
    MediaInput open() throws IOException;
  }

  private static void known(DataSource ds, Probe probe) throws IOException {
    MediaInfo there = getMediaInfo(ds);
    if (there != null && there != OURS.get(ds)) return;
    Map<DataSource, Exception> failing = ReflectionHelpers.getStaticField(ShadowMediaPlayer.class, "exceptions");
    if (failing.containsKey(ds)) return;  // addException(): the source's own failure, whatever is there
    int ms = probe.durationMs();
    if (TEST_RUN && ms < 0) return;
    MediaInfo info = new MediaInfo(ms < 0 ? MediaProbe.UNKNOWN_MS : ms, 0);
    OURS.put(ds, info);
    addMediaInfo(ds, info);
  }

  /** A movie's picture size, for getVideoWidth/Height once prepared; none for a sound or a source not read here. */
  private void size(Input input) {
    width = height = 0;
    try (MediaInput in = input.open()) {
      dimensions(in);
    } catch (IOException | RuntimeException e) {
      // it plays without one
    }
  }

  private record Size(int width, int height) {}
  private static Size sizeOf(MediaInput in) {
    try {
      if (in != null && Mp4.looksLike(in)) {
        Mp4.Track t = Mp4.read(in).first(true);
        if (t != null) return t.rotation == 90 || t.rotation == 270 ? new Size(t.height, t.width) : new Size(t.width, t.height);
      }
    } catch (IOException | RuntimeException e) {
      // it plays without one
    }
    return new Size(0, 0);
  }

  private void dimensions(MediaInput in) {
    Size size = sizeOf(in);
    width = size.width;
    height = size.height;
  }

  @Implementation
  @Override
  protected int getVideoWidth() {
    int set = super.getVideoWidth();
    return set != 0 || !ready() ? set : width;
  }

  @Implementation
  @Override
  protected int getVideoHeight() {
    int set = super.getVideoHeight();
    return set != 0 || !ready() ? set : height;
  }

  private boolean ready() {
    return switch (getState()) {
      case PREPARED, STARTED, PAUSED, STOPPED, PLAYBACK_COMPLETED -> true;
      default -> false;
    };
  }

  /**
   * The duration of the app's descriptor, read in place. Positional reads leave its offset alone, and nothing here
   * closes it: a channel read on an interrupted thread would close the stream and with it the app's descriptor
   * (ClosedByInterruptException), so the flag is cleared for the read and put back after.
   */
  private static int fdDuration(FileDescriptor fd, long offset, long length) {
    boolean interrupted = Thread.interrupted();
    try {
      FileChannel ch = new FileInputStream(fd).getChannel();
      long size = Math.max(0, Math.min(ch.size() - offset, length < 0 ? Long.MAX_VALUE : length));
      return MediaProbe.readMs(new MediaProbe.Source() {
        @Override public long length() { return size; }
        @Override public int read(long pos, byte[] b, int off, int len) throws IOException {
          if (pos >= size) return -1;
          return ch.read(ByteBuffer.wrap(b, off, (int) Math.min(len, size - pos)), offset + pos);
        }
      });
    } catch (Exception e) {
      return -1;
    } finally {
      if (interrupted) Thread.currentThread().interrupt();
    }
  }

  /** A local file's duration; FileNotFoundException when it cannot be read, as a device's setDataSource throws. */
  private static int pathDuration(String path) throws IOException {
    try (RandomAccessFile f = new RandomAccessFile(path, "r")) {
      return MediaProbe.readMs(new MediaProbe.Source() {
        @Override public long length() throws IOException { return f.length(); }
        @Override public int read(long pos, byte[] b, int off, int len) throws IOException {
          f.seek(pos);
          return f.read(b, off, len);
        }
      });
    }
  }

  private static boolean local(String path) {
    return path.startsWith("/") || path.startsWith("file:");
  }

  private static String filePath(String path) {
    return path.startsWith("file:") ? Uri.parse(path).getPath() : path;
  }

  private static int uriDuration(Context context, Uri uri) throws IOException {
    String scheme = uri.getScheme();
    if (scheme == null || ContentResolver.SCHEME_FILE.equals(scheme)) return pathDuration(uri.getPath());
    if (!ContentResolver.SCHEME_CONTENT.equals(scheme) && !ContentResolver.SCHEME_ANDROID_RESOURCE.equals(scheme)) {
      return -1;  // http(s), rtsp...: nothing to read here
    }
    try (AssetFileDescriptor afd = context.getContentResolver().openAssetFileDescriptor(uri, "r")) {
      if (afd == null) return -1;
      return fdDuration(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength());
    } catch (FileNotFoundException | SecurityException e) {
      // A device's MediaPlayer falls back to the Uri as a string here and fails at prepare; a placeholder length
      // keeps the app going.
      return -1;
    }
  }

  /** Registration only. In particular a UI thread calling prepareAsync must never wait for the server. */
  private void remote(DataSource ds, String path, Map<String, String> headers, List<HttpCookie> cookies) throws IOException {
    width = height = 0;
    known(ds, () -> {
      Map<String, String> copy = headers == null ? null : Map.copyOf(headers);
      List<HttpCookie> jar = cookies == null ? null : List.copyOf(cookies);
      remote = () -> MediaHttp.open(path, copy, jar);
      return MediaProbe.UNKNOWN_MS;
    });
  }

  private record Movie(int duration, Size size) {}
  private static Movie fetch(Input source) throws IOException {
    try (MediaInput in = source.open()) {
      return new Movie(MediaProbe.durationMs(in), sizeOf(in));
    }
  }

  private void loaded(Movie movie) {
    width = movie.size.width;
    height = movie.size.height;
    preparedInfo = new MediaInfo(movie.duration, 0);
    remote = null;
    download = null;
  }

  @Override
  public MediaInfo getMediaInfo() {
    return preparedInfo == null ? super.getMediaInfo() : preparedInfo;
  }

  @Implementation
  @Override
  protected void prepare() {
    if (remote != null) {
      try {
        loaded(fetch(remote));
      } catch (IOException e) {
        setState(State.ERROR);
        ShadowSimMediaPlayer.<RuntimeException>raise(e);
      }
    }
    super.prepare();
  }

  // ShadowMediaPlayer omits the checked exception from MediaPlayer.prepare().
  @SuppressWarnings("unchecked")
  private static <T extends Throwable> void raise(Throwable e) throws T { throw (T) e; }

  @Implementation
  @Override
  protected void prepareAsync() {
    Input source = remote;
    if (source == null) {
      super.prepareAsync();
      return;
    }
    // A negative delay asks Robolectric to enter PREPARING without scheduling its own callback.
    preparedInfo = new MediaInfo(MediaProbe.UNKNOWN_MS, -1);
    super.prepareAsync();
    android.os.Handler handler = getHandler();
    download = Thread.ofPlatform().daemon().name("apksim-media-download").unstarted(() -> {
      Movie movie;
      try {
        movie = fetch(source);
      } catch (IOException | RuntimeException error) {
        handler.post(() -> {
          if (source != remote || getState() != State.PREPARING) return;
          cancelDownload();
          invokeErrorListener(MediaPlayer.MEDIA_ERROR_UNKNOWN, MediaPlayer.MEDIA_ERROR_IO);
        });
        return;
      }
      handler.post(() -> {
        if (source != remote || getState() != State.PREPARING) return;
        loaded(movie);
        invokePreparedListener();
      });
    });
    download.start();
  }

  private void cancelDownload() {
    remote = null;
    preparedInfo = null;
    if (download != null) download.interrupt();
    download = null;
  }

  @Implementation @Override protected void _reset() { cancelDownload(); forgetParams(); super._reset(); }
  @Implementation @Override protected void _release() { cancelDownload(); forgetParams(); super._release(); }

  /** AUDIO_PLAYBACK_RATE_DEFAULT: its fallback mode is FAIL, not the Java constant named DEFAULT. */
  private static PlaybackParams defaultRate() {
    return new PlaybackParams().setSpeed(1).setPitch(1)
        .setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL)
        .setAudioStretchMode(PlaybackParams.AUDIO_STRETCH_MODE_DEFAULT);
  }

  /** AVSyncSettings' defaults. */
  private static SyncParams defaultSync() {
    return new SyncParams().setSyncSource(SyncParams.SYNC_SOURCE_DEFAULT)
        .setAudioAdjustMode(SyncParams.AUDIO_ADJUST_MODE_DEFAULT).setTolerance(0.044f);
  }

  private static PlaybackParams withSpeed(PlaybackParams p, float speed) {
    return new PlaybackParams().setSpeed(speed).setPitch(p.getPitch())
        .setAudioFallbackMode(p.getAudioFallbackMode()).setAudioStretchMode(p.getAudioStretchMode());
  }

  private void forgetParams() {
    rate = defaultRate();
    sync = defaultSync();
    syncFrameRate = -1;
    paused = rendering = false;
    queued = null;
  }

  /** The native player exists from setDataSource to reset or release, in the error state too. */
  private void requireSource() {
    if (getState() == State.IDLE || getState() == State.END) throw new IllegalStateException();
  }

  @Implementation
  protected PlaybackParams getPlaybackParams() {
    requireSource();
    return withSpeed(rate, paused ? 0 : rate.getSpeed());
  }

  /** Both params classes use mSet to mark the fields supplied by the caller. Unset getters throw. */
  @Implementation
  protected void setPlaybackParams(PlaybackParams params) {
    PlaybackParams next = getPlaybackParams();
    int set = ReflectionHelpers.getField(params, "mSet");
    if (set == 0) return;
    if ((set & 1) != 0) next.setSpeed(params.getSpeed());
    if ((set & 2) != 0) next.setPitch(params.getPitch());
    if ((set & 4) != 0) next.setAudioFallbackMode(params.getAudioFallbackMode());
    if ((set & 8) != 0) next.setAudioStretchMode(params.getAudioStretchMode());
    float speed = next.getSpeed(), pitch = next.getPitch();
    if (getState() == State.STOPPED) throw new IllegalStateException();
    if ((speed != 0 && speed < 0.01f) || speed > 20 || pitch < 0.01f || pitch > 20) {
      // NuPlayer's limits. A device's audio track has narrower ones while sound plays (media.md); nothing opens one here.
      throw new IllegalArgumentException("speed " + speed + ", pitch " + pitch);
    }
    if (speed == 0) {
      rate = withSpeed(next, rate.getSpeed());
      if (getState() == State.STARTED) _pause();
      paused = true;
      return;
    }
    if (isReallyPlaying() && speed != rate.getSpeed()) {
      // Anchor at the position reached at the old speed before scheduling the rest at the new one.
      setCurrentPosition(getCurrentPositionRaw());
      rate = next;
      doStart();
    } else {
      rate = next;
    }
    switch (getState()) {
      case PREPARED, PAUSED, PLAYBACK_COMPLETED -> start();
      default -> {}
    }
  }

  @Implementation
  protected SyncParams getSyncParams() {
    requireSource();
    int source = sync.getSyncSource(), adjust = sync.getAudioAdjustMode();
    float tolerance = sync.getTolerance();
    if (source < 0 || source > SyncParams.SYNC_SOURCE_VSYNC || adjust < 0
        || adjust > SyncParams.AUDIO_ADJUST_MODE_RESAMPLE || tolerance < 0 || tolerance >= 1) {
      throw new IllegalStateException();  // checked here on a device, not when they are set
    }
    SyncParams p = new SyncParams().setSyncSource(source).setAudioAdjustMode(adjust).setTolerance(tolerance);
    return syncFrameRate >= 0 ? p.setFrameRate(syncFrameRate) : p;
  }

  /** Kept until playback starts; from then on a device supports no change, and reads the defaults. */
  @Implementation
  protected void setSyncParams(SyncParams params) {
    requireSource();
    int set = ReflectionHelpers.getField(params, "mSet");
    if (set == 0) return;
    int source = (set & 1) != 0 ? params.getSyncSource() : sync.getSyncSource();
    if (rendering) {
      if (source != SyncParams.SYNC_SOURCE_DEFAULT) throw new IllegalArgumentException();
      throw new IllegalStateException();
    }
    sync = new SyncParams().setSyncSource(source)
        .setAudioAdjustMode((set & 2) != 0 ? params.getAudioAdjustMode() : sync.getAudioAdjustMode())
        .setTolerance((set & 4) != 0 ? params.getTolerance() : sync.getTolerance());
    syncFrameRate = (set & 8) != 0 ? params.getFrameRate() : -1;
  }

  /** Nothing when started already, as on a device: Robolectric's would play again from where it last started. */
  @Implementation
  @Override
  protected void start() {
    if (getState() == State.STARTED) return;
    super.start();
    if (getState() != State.STARTED) return;
    paused = false;
    if (!rendering) {
      rendering = true;
      sync = defaultSync();
      syncFrameRate = -1;
    }
  }

  @Implementation
  @Override
  protected void _pause() {
    super._pause();
    if (getState() == State.PAUSED) paused = true;
  }

  @Implementation
  @Override
  protected void _stop() {
    if (getState() == State.STARTED) paused = true;
    super._stop();
    if (getState() == State.STOPPED) setCurrentPosition(0);  // re-preparing seeks to the start
  }

  @Override
  public void invokeCompletionListener() {
    paused = true;
    super.invokeCompletionListener();
  }

  /** Use the same start time and offset as Robolectric so a seek, pause or loop moves both clocks together. */
  @Override
  public int getCurrentPositionRaw() {
    double speed = rate.getSpeed();
    if (speed == 1 || !isReallyPlaying()) return super.getCurrentPositionRaw();
    int from = ReflectionHelpers.getField(this, "startOffset");
    long started = ReflectionHelpers.getField(this, "startTime");
    // The fraction keeps an event's own position from rounding to the millisecond before it, where it would run again.
    double played = (android.os.SystemClock.uptimeMillis() - started) * speed + 1e-6;
    return (int) Math.max(from, Math.min(getMediaInfo().duration, from + played));
  }

  /**
   * Robolectric's playback events (its RunList, a List) are due by the position: the wait is that much shorter or
   * longer at another speed. One at a time is queued: Robolectric's handler queues the next one again after doStart()
   * did, so a looping sound's completions doubled at every turn.
   */
  @Override
  public void postEventDelayed(MediaEvent e, long delay) {
    if (e instanceof List<?>) {
      if (queued != null) getHandler().removeMessages(MEDIA_EVENT, queued);
      queued = e;
      delay = (long) Math.ceil(delay / (double) rate.getSpeed());
    }
    super.postEventDelayed(e, delay);
  }

  @Implementation
  @Override
  protected void setDataSource(String path) throws IOException {
    if (MediaHttp.accepts(path)) {
      remote(DataSource.toDataSource(path), path, null, null);
      super.setDataSource(path);
      return;
    }
    known(DataSource.toDataSource(path), () -> local(path) ? pathDuration(filePath(path)) : -1);
    super.setDataSource(path);
    size(() -> MediaInput.local(path) ? MediaInput.path(path) : null);
  }

  @Implementation
  @Override
  protected void setDataSource(String path, Map<String, String> headers) throws IOException {
    if (MediaHttp.accepts(path)) {
      remote(DataSource.toDataSource(path, headers), path, headers, null);
      super.setDataSource(path, headers);
      return;
    }
    known(DataSource.toDataSource(path, headers), () -> local(path) ? pathDuration(filePath(path)) : -1);
    super.setDataSource(path, headers);
    size(() -> MediaInput.local(path) ? MediaInput.path(path) : null);
  }

  // Robolectric's (Context, Uri) and (Context, Uri, Map) overloads call this one.
  @Implementation
  @Override
  protected void setDataSource(Context context, Uri uri, Map<String, String> headers, List<HttpCookie> cookies) throws IOException {
    if (MediaHttp.accepts(uri.toString())) {
      remote(DataSource.toDataSource(context, uri, headers, cookies), uri.toString(), headers, cookies);
      super.setDataSource(context, uri, headers, cookies);
      return;
    }
    known(DataSource.toDataSource(context, uri, headers, cookies), () -> uriDuration(context, uri));
    super.setDataSource(context, uri, headers, cookies);
    size(() -> MediaInput.uri(context, uri));
  }

  @Implementation
  @Override
  protected void setDataSource(FileDescriptor fd, long offset, long length) throws IOException {
    known(DataSource.toDataSource(fd, offset, length), () -> fdDuration(fd, offset, length));
    super.setDataSource(fd, offset, length);
    size(() -> MediaInput.descriptor(fd, offset, length));
  }

  @Implementation
  @Override
  protected void setDataSource(AssetFileDescriptor afd) throws IOException {
    known(DataSource.toDataSource(afd), () -> fdDuration(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength()));
    super.setDataSource(afd);
    size(() -> MediaInput.descriptor(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength()));
  }

  // The app's own reader is not called: it may block on a network or decrypt as it goes. A placeholder length.
  @Implementation
  @Override
  protected void setDataSource(MediaDataSource source) throws IOException {
    known(DataSource.toDataSource(source), () -> -1);
    super.setDataSource(source);
  }
}
