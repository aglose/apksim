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
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowMediaPlayer;
import org.robolectric.shadows.util.DataSource;
import org.robolectric.util.ReflectionHelpers;

/**
 * MediaPlayer over files: a data source nobody registered with addMediaInfo() is a sound or movie of the length its
 * container says (see {@link MediaProbe}) that is heard ({@link MediaSound}) but not seen, so prepare, start, onPrepared,
 * getDuration, a movie's getVideoWidth/Height and onCompletion are as on a device, where Robolectric's ShadowMediaPlayer throws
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

  @RealObject private MediaPlayer real;
  private int width, height;
  private volatile Input remote;
  private Thread download;
  private boolean appReads;  // [remote] is the app's MediaDataSource
  private MediaInfo preparedInfo;
  private MediaSound sound;
  private MediaPlayer following;

  /** A private snapshot. During a pause its speed is the one to resume at. */
  private volatile PlaybackParams rate = PlaybackRates.defaults();
  /** NuPlayer's mPaused: getPlaybackParams' speed reads 0. */
  private boolean paused;
  private SyncParams sync = defaultSync();
  private float syncFrameRate = -1;
  /** Started since the source was set: a device's player has its Renderer, which supports no sync settings. */
  private boolean rendering;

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
  private void opened(Input input) {
    width = height = 0;
    silence();
    MediaInput in = null;
    try {
      in = input.open();
      dimensions(in);
    } catch (IOException | RuntimeException e) {
      // it plays without one
    }
    if (getMediaInfo() == OURS.get(getDataSource())) sound(in);
    else if (in != null) close(in);  // somebody else said what it is: their own test's, and silent
  }

  /** The sound of an open source, which is closed with it, or at once where there is none to make. */
  private void sound(MediaInput in) {
    silence();
    if (in == null) return;
    if (SoundOut.possible()) {
      sound = new MediaSound(in, heard);
      return;
    }
    close(in);
  }

  private static void close(MediaInput in) {
    try {
      in.close();
    } catch (IOException e) {
      // nothing is lost
    }
  }

  private void silence() {
    if (sound != null && sound.close()) tail = new java.lang.ref.WeakReference<>(sound);
    sound = null;
  }

  /** A sound that was let go of at its end, and may still be heard for a moment. Its own thread holds it until then: a player that is kept does not. */
  private java.lang.ref.WeakReference<MediaSound> tail;

  private final MediaSound.Player heard = new MediaSound.Player() {
    @Override public long positionMs() { return getCurrentPositionRaw(); }
    @Override public long durationMs() { return getDurationRaw(); }
    @Override public boolean looping() { return isLoopingRaw(); }
    @Override public float left() { return left; }
    @Override public float right() { return right; }
    @Override public float speed() { return rate.getSpeed(); }
    @Override public int stream() {
      int type = streamType;
      return type >= 0 ? type : SoundOut.streamOf(getAudioAttributes());
    }
  };

  /** setAudioStreamType()'s, until setAudioAttributes() replaces it; -1 for none, as 0 is the voice call's. */
  private volatile int streamType = -1;

  @Implementation
  @Override
  protected void setAudioStreamType(int type) {
    super.setAudioStreamType(type);
    streamType = type;
  }

  @Implementation
  @Override
  protected void setAudioAttributes(android.media.AudioAttributes attributes) {
    super.setAudioAttributes(attributes);
    streamType = -1;
  }

  private volatile boolean loops;
  private volatile float left = 1, right = 1;  // Robolectric's own begin at 0

  private boolean isLoopingRaw() {
    return loops;
  }

  @Implementation
  @Override
  protected void setLooping(boolean looping) {
    super.setLooping(looping);
    loops = looping;
  }

  @Implementation
  @Override
  protected void setVolume(float leftVolume, float rightVolume) {
    super.setVolume(leftVolume, rightVolume);
    left = leftVolume;
    right = rightVolume;
  }

  @Override
  public void doStart() {
    super.doStart();
    MediaSound old = tail == null ? null : tail.get();
    if (old != null) old.pause();  // reset at its end, and already playing something else
    tail = null;
    if (sound != null) sound.play(getCurrentPositionRaw());
  }

  @Override
  public void doStop() {
    if (sound != null && isReallyPlaying()) {
      if (getCurrentPositionRaw() >= getDurationRaw()) sound.finish();
      else sound.pause();
    }
    super.doStop();
  }

  @Implementation
  protected void setNextMediaPlayer(MediaPlayer next) {
    if (next != null) {
      if (next == real) throw new IllegalArgumentException("a player cannot follow itself");
      ShadowSimMediaPlayer s = Shadow.extract(next);
      if (!s.isPrepared()) throw new IllegalStateException("the next player is not prepared");
    }
    following = next;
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

  /** MediaPlayer.create(Context, int) comes as such a path, which only the app's resolver can open. */
  private static boolean resource(String path) {
    return path.startsWith(ContentResolver.SCHEME_ANDROID_RESOURCE + "://");
  }

  private static int duration(String path) throws IOException {
    if (resource(path)) return uriDuration(RuntimeEnvironment.getApplication(), Uri.parse(path));
    return local(path) ? pathDuration(filePath(path)) : -1;
  }

  private static MediaInput input(String path) throws IOException {
    if (resource(path)) return MediaInput.uri(RuntimeEnvironment.getApplication(), Uri.parse(path));
    return MediaInput.local(path) ? MediaInput.path(path) : null;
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
    silence();
    known(ds, () -> {
      Map<String, String> copy = headers == null ? null : Map.copyOf(headers);
      List<HttpCookie> jar = cookies == null ? null : List.copyOf(cookies);
      remote = () -> MediaHttp.open(path, copy, jar);
      return MediaProbe.UNKNOWN_MS;
    });
  }

  private record Movie(int duration, Size size, MediaInput in) {}
  private static Movie fetch(Input source) throws IOException {
    MediaInput in = source.open();
    if (in == null) return new Movie(MediaProbe.UNKNOWN_MS, new Size(0, 0), null);
    try {
      return new Movie(MediaProbe.durationMs(in), sizeOf(in), in);
    } catch (RuntimeException e) {
      close(in);
      throw e;
    }
  }

  private void loaded(Movie movie) {
    width = movie.size.width;
    height = movie.size.height;
    preparedInfo = new MediaInfo(movie.duration, 0);
    sound(movie.in);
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
    rewindStopped();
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
    rewindStopped();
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
        if (source != remote || getState() != State.PREPARING) {
          if (movie.in != null) close(movie.in);
          return;
        }
        loaded(movie);
        invokePreparedListener();
      });
    });
    download.start();
  }

  private void cancelDownload() {
    remote = null;
    preparedInfo = null;
    // Not in the app's own reader: the interrupt would close a channel it reads from.
    if (download != null && !appReads) download.interrupt();
    appReads = false;
    download = null;
  }

  @Implementation
  @Override
  protected void _reset() {
    silence();  // before the position and length it would compare are forgotten
    cancelDownload();
    forgetParams();
    super._reset();
    following = null;
    loops = false;  // the volume stays, as in AOSP's player
    super.setLooping(false);
  }

  @Implementation
  @Override
  protected void _release() {
    silence();
    cancelDownload();
    forgetParams();
    super._release();
    following = null;
  }

  /** AVSyncSettings' defaults. */
  private static SyncParams defaultSync() {
    return new SyncParams().setSyncSource(SyncParams.SYNC_SOURCE_DEFAULT)
        .setAudioAdjustMode(SyncParams.AUDIO_ADJUST_MODE_DEFAULT).setTolerance(0.044f);
  }

  private static PlaybackParams withSpeed(PlaybackParams p, float speed) {
    return PlaybackRates.merge(p, new PlaybackParams().setSpeed(speed));
  }

  private void forgetParams() {
    rate = PlaybackRates.defaults();
    sync = defaultSync();
    syncFrameRate = -1;
    paused = rendering = false;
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

  @Implementation
  protected void setPlaybackParams(PlaybackParams params) {
    PlaybackParams next = PlaybackRates.merge(getPlaybackParams(), params);
    if (PlaybackRates.fields(params) == 0) return;
    float speed = next.getSpeed(), pitch = next.getPitch();
    if (getState() == State.STOPPED) throw new IllegalStateException();
    if ((speed != 0 && speed < 0.01f) || speed > 20 || pitch < 0.01f || pitch > 20) {
      // NuPlayer's limits. A device's audio track has narrower ones while sound plays (media.md); here any value plays.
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
    int set = ReflectionHelpers.getField(params, "mSet");  // the fields the caller set: the others' getters throw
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
  }

  /** A stopped player keeps its position until it is prepared again, which seeks to the start. */
  private void rewindStopped() {
    if (getState() == State.STOPPED) setCurrentPosition(0);
  }

  @Override
  public void invokeCompletionListener() {
    paused = true;
    MediaPlayer next = following;
    following = null;
    if (next != null && getState() != State.ERROR) {
      ShadowSimMediaPlayer s = Shadow.extract(next);
      if (s.isPrepared()) {
        next.start();
        s.getHandler().post(() -> {
          if (s.getState() != State.END) s.invokeInfoListener(MediaPlayer.MEDIA_INFO_STARTED_AS_NEXT, 0);
        });
      }
    }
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
   * longer at another speed. An event is queued once: Robolectric's handler queues the next one again after doStart()
   * did, so a looping sound's completions doubled at every turn. Another event still in the queue is due and stays.
   */
  @Override
  public void postEventDelayed(MediaEvent e, long delay) {
    if (e instanceof List<?>) {
      getHandler().removeMessages(MEDIA_EVENT, e);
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
    known(DataSource.toDataSource(path), () -> duration(path));
    super.setDataSource(path);
    opened(() -> input(path));
  }

  @Implementation
  @Override
  protected void setDataSource(String path, Map<String, String> headers) throws IOException {
    if (MediaHttp.accepts(path)) {
      remote(DataSource.toDataSource(path, headers), path, headers, null);
      super.setDataSource(path, headers);
      return;
    }
    known(DataSource.toDataSource(path, headers), () -> duration(path));
    super.setDataSource(path, headers);
    opened(() -> input(path));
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
    opened(() -> MediaInput.uri(context, uri));
  }

  @Implementation
  @Override
  protected void setDataSource(FileDescriptor fd, long offset, long length) throws IOException {
    known(DataSource.toDataSource(fd, offset, length), () -> fdDuration(fd, offset, length));
    super.setDataSource(fd, offset, length);
    opened(() -> MediaInput.descriptor(fd, offset, length));
  }

  @Implementation
  @Override
  protected void setDataSource(AssetFileDescriptor afd) throws IOException {
    known(DataSource.toDataSource(afd), () -> fdDuration(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength()));
    super.setDataSource(afd);
    opened(() -> MediaInput.descriptor(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength()));
  }

  // The app's own reader may block on a network or decrypt as it goes, so it is first called while preparing, as a
  // device's player does. One that does not know its size may have no end: it keeps a placeholder length, and is silent.
  // A test run does not call it, and keeps Robolectric's error unless the test registered the source.
  @Implementation
  @Override
  protected void setDataSource(MediaDataSource source) throws IOException {
    silence();
    known(DataSource.toDataSource(source), () -> {
      if (!TEST_RUN) {
        remote = () -> source.getSize() < 0 ? null : MediaInput.source(source);
        appReads = true;
      }
      return -1;
    });
    super.setDataSource(source);
  }
}
