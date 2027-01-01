package android.media;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.Surface;
import android.view.SurfaceHolder;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Local playback. The guest looper presents decoded frames on the media timeline. */
public class MediaPlayer implements AudioRouting, VolumeAutomation {
  public static final int MEDIA_ERROR_IO = -1004, MEDIA_ERROR_MALFORMED = -1007,
      MEDIA_ERROR_NOT_VALID_FOR_PROGRESSIVE_PLAYBACK = 200, MEDIA_ERROR_SERVER_DIED = 100,
      MEDIA_ERROR_TIMED_OUT = -110, MEDIA_ERROR_UNKNOWN = 1, MEDIA_ERROR_UNSUPPORTED = -1010,
      MEDIA_INFO_AUDIO_NOT_PLAYING = 804, MEDIA_INFO_BAD_INTERLEAVING = 800, MEDIA_INFO_BUFFERING_END = 702,
      MEDIA_INFO_BUFFERING_START = 701, MEDIA_INFO_METADATA_UPDATE = 802, MEDIA_INFO_NOT_SEEKABLE = 801,
      MEDIA_INFO_STARTED_AS_NEXT = 2, MEDIA_INFO_SUBTITLE_TIMED_OUT = 902, MEDIA_INFO_UNKNOWN = 1,
      MEDIA_INFO_UNSUPPORTED_SUBTITLE = 901, MEDIA_INFO_VIDEO_NOT_PLAYING = 805, MEDIA_INFO_VIDEO_RENDERING_START = 3,
      MEDIA_INFO_VIDEO_TRACK_LAGGING = 700, PREPARE_DRM_STATUS_PREPARATION_ERROR = 3,
      PREPARE_DRM_STATUS_PROVISIONING_NETWORK_ERROR = 1, PREPARE_DRM_STATUS_PROVISIONING_SERVER_ERROR = 2,
      PREPARE_DRM_STATUS_SUCCESS = 0, SEEK_CLOSEST = 3, SEEK_CLOSEST_SYNC = 2, SEEK_NEXT_SYNC = 1,
      SEEK_PREVIOUS_SYNC = 0, VIDEO_SCALING_MODE_SCALE_TO_FIT = 1, VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING = 2;
  public static final String MEDIA_MIMETYPE_TEXT_SUBRIP = "application/x-subrip";
  private static final int WRONG_STATE = -38, UNKNOWN = Integer.MIN_VALUE;
  private static final int IDLE = 0, INITIALIZED = 1, PREPARING = 2, PREPARED = 3,
      STARTED = 4, PAUSED = 5, STOPPED = 6, COMPLETED = 7, FAILED = 8, END = 9;
  private static int sessions = 200001;

  private interface SourceOpener {
    void open(MediaExtractor extractor) throws IOException;
  }

  private final Handler handler;
  private final AudioOutput audio = new AudioOutput();
  private float left = 1, right = 1;
  private boolean pumping;

  private void startAudio() {
    pumping = audio.pump(extractor, positionMs, rate.getSpeed(), left, right, true);
  }

  private int state, session, generation;
  private boolean looping, paused, rendering, remoteSource;
  private PlaybackParams rate = defaultParams();
  private SyncParams sync = defaultSync();
  private float syncFrameRate = -1f;
  private Thread downloadThread;
  private SourceOpener opener;
  private MediaExtractor extractor;
  private int durationMs, videoWidth, videoHeight, videoFrames, videoTrack = -1, frameIntervalMs = 33;
  private TrackInfo[] tracks = new TrackInfo[0];
  private SurfaceHolder holder;
  private Surface surface;
  private MediaPlayer nextPlayer;
  private long startClockNs;
  private int positionMs;
  private int lastRenderedFrame = -1;
  private boolean firstFrameReported;
  private int cachedBatchStart = -1;
  private int[][] cachedBatch;
  private int cachedW, cachedH;

  private OnPreparedListener onPrepared;
  private OnCompletionListener onCompletion;
  private OnBufferingUpdateListener onBufferingUpdate;
  private OnSeekCompleteListener onSeekComplete;
  private OnVideoSizeChangedListener onVideoSizeChanged;
  private OnErrorListener onError;
  private OnInfoListener onInfo;
  private AudioDeviceInfo preferred;

  private final Runnable tick = new Runnable() {
    @Override public void run() { onTick(); }
  };

  public MediaPlayer() {
    handler = Looper.myLooper() != null ? new Handler(Looper.myLooper()) : Looper.getMainLooper() != null ? new Handler(Looper.getMainLooper()) : null;
    synchronized (MediaPlayer.class) { session = sessions += 8; }
  }
  public MediaPlayer(Context context) { this(); Objects.requireNonNull(context); }

  public static MediaPlayer create(Context context, Uri uri) { return create(context, uri, null); }
  public static MediaPlayer create(Context context, Uri uri, SurfaceHolder holder) { return create(context, uri, holder, null, 0); }
  public static MediaPlayer create(Context context, Uri uri, SurfaceHolder holder, AudioAttributes audioAttributes, int audioSessionId) {
    try {
      MediaPlayer mp = new MediaPlayer(context);
      if (audioSessionId > 0) mp.setAudioSessionId(audioSessionId);
      if (audioAttributes != null) mp.setAudioAttributes(audioAttributes);
      mp.setDataSource(context, uri);
      if (holder != null) mp.setDisplay(holder);
      mp.prepare();
      return mp;
    } catch (IOException | IllegalArgumentException | SecurityException e) {
      Log.d("MediaPlayer", "create failed:", e);
      return null;
    }
  }
  public static MediaPlayer create(Context context, int resid) { return create(context, resid, null, 0); }
  public static MediaPlayer create(Context context, int resid, AudioAttributes audioAttributes, int audioSessionId) {
    try (AssetFileDescriptor afd = context.getResources().openRawResourceFd(resid)) {
      if (afd == null) return null;
      MediaPlayer mp = new MediaPlayer(context);
      if (audioSessionId > 0) mp.setAudioSessionId(audioSessionId);
      if (audioAttributes != null) mp.setAudioAttributes(audioAttributes);
      mp.setDataSource(afd.getFileDescriptor(), afd.getStartOffset(), afd.getLength());
      mp.prepare();
      return mp;
    } catch (IOException | IllegalArgumentException | SecurityException e) {
      Log.d("MediaPlayer", "create failed:", e);
      return null;
    }
  }

  private void alive() { if (state == END) throw new IllegalStateException(); }
  private void error(int what, int extra) {
    stopLoop();
    state = FAILED;
    if (handler == null) return;
    handler.postAtTime(() -> {
      if (state == END) return;
      Log.e("MediaPlayer", "Error (" + what + "," + extra + ")");
      boolean handled = onError != null && onError.onError(this, what, extra);
      if (onCompletion != null && !handled) onCompletion.onCompletion(this);
    }, this, SystemClock.uptimeMillis());
  }
  private void wrong() { alive(); Log.e("MediaPlayer", "called in a wrong state"); error(WRONG_STATE, 0); }
  private static PlaybackParams defaultParams() {
    return new PlaybackParams().setSpeed(1f).setPitch(1f)
        .setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL);
  }

  private static SyncParams defaultSync() {
    return new SyncParams().setSyncSource(SyncParams.SYNC_SOURCE_DEFAULT)
        .setAudioAdjustMode(SyncParams.AUDIO_ADJUST_MODE_DEFAULT).setTolerance(0.044f);
  }

  private void source(SourceOpener src, boolean remote) {
    alive();
    if (state != IDLE) throw new IllegalStateException();
    opener = src;
    remoteSource = remote;
    state = INITIALIZED;
  }

  public void setDataSource(Context context, Uri uri) throws IOException, IllegalArgumentException, SecurityException, IllegalStateException { setDataSource(context, uri, null, null); }
  public void setDataSource(Context context, Uri uri, Map<String, String> headers) throws IOException, IllegalArgumentException, SecurityException, IllegalStateException { setDataSource(context, uri, headers, null); }
  public void setDataSource(Context context, Uri uri, Map<String, String> headers, List<java.net.HttpCookie> cookies) throws IOException {
    if (context == null) throw new NullPointerException("context param can not be null.");
    if (uri == null) throw new NullPointerException("uri param can not be null.");
    if (state == IDLE) DataSources.open(context, uri);
    final Context appContext = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    String scheme = DataSources.scheme(uri);
    boolean remote = "http".equals(scheme) || "https".equals(scheme);
    source(ex -> ex.setDataSource(appContext, uri, headers), remote);
  }
  public void setDataSource(String path) throws IOException, IllegalArgumentException, SecurityException, IllegalStateException {
    if (path == null) throw new IllegalArgumentException();
    if (state == IDLE) DataSources.path(path);
    source(ex -> ex.setDataSource(path), DataSources.isHttp(path));
  }
  public void setDataSource(AssetFileDescriptor afd) throws IOException, IllegalArgumentException, IllegalStateException {
    Objects.requireNonNull(afd);
    final FileDescriptor fd = afd.getFileDescriptor();
    final long offset = afd.getStartOffset();
    final long length = afd.getDeclaredLength() < 0 ? Long.MAX_VALUE : afd.getDeclaredLength();
    setDataSource(fd, offset, length);
  }
  public void setDataSource(FileDescriptor fd) throws IOException, IllegalArgumentException, IllegalStateException { setDataSource(fd, 0, 0x7ffffffffffffffL); }
  public void setDataSource(FileDescriptor fd, long offset, long length) throws IOException, IllegalArgumentException, IllegalStateException {
    if (fd == null) throw new IllegalArgumentException();
    // The app may close the descriptor as soon as setDataSource returns. MediaExtractor
    // holds its own guest cursor, including across stop followed by prepare.
    alive();
    if (state != IDLE) throw new IllegalStateException();
    MediaExtractor ex = new MediaExtractor();
    try {
      ex.setDataSource(fd, offset, length);
      extractor = ex;
      state = INITIALIZED;
    } finally {
      if (extractor != ex) ex.release();
    }
  }
  public void setDataSource(MediaDataSource dataSource) throws IllegalArgumentException, IllegalStateException {
    if (dataSource == null) throw new IllegalArgumentException();
    source(ex -> ex.setDataSource(dataSource), false);
  }

  private void openSource() throws IOException {
    if (extractor == null) {
      extractor = new MediaExtractor();
      try {
        opener.open(extractor);
      } catch (IOException | RuntimeException e) {
        closeExtractor();
        throw new IOException("Cannot open media", e);
      }
    }
    MediaExtractor ex = extractor;
    int count = ex.getTrackCount();
    tracks = new TrackInfo[count];
    videoTrack = -1;
    videoWidth = 0;
    videoHeight = 0;
    videoFrames = 0;
    long maxDurationUs = 0;
    durationMs = 0;
    for (int i = 0; i < count; i++) {
      MediaFormat f = ex.getTrackFormat(i);
      String mime = f.getString(MediaFormat.KEY_MIME, "");
      int type = mime.startsWith("video/") ? TrackInfo.MEDIA_TRACK_TYPE_VIDEO
          : mime.startsWith("audio/") ? TrackInfo.MEDIA_TRACK_TYPE_AUDIO
          : TrackInfo.MEDIA_TRACK_TYPE_UNKNOWN;
      tracks[i] = new TrackInfo(type, f);
      if (f.containsKey(MediaFormat.KEY_DURATION)) {
        long d = f.getLong(MediaFormat.KEY_DURATION);
        if (d > maxDurationUs) maxDurationUs = d;
      }
      if (type == TrackInfo.MEDIA_TRACK_TYPE_VIDEO && videoTrack < 0) {
        videoTrack = i;
        videoWidth = f.getInteger(MediaFormat.KEY_WIDTH, 0);
        videoHeight = f.getInteger(MediaFormat.KEY_HEIGHT, 0);
        if (f.getInteger(MediaFormat.KEY_ROTATION, 0) % 180 != 0) {
          int tmp = videoWidth;
          videoWidth = videoHeight;
          videoHeight = tmp;
        }
        int fps = f.getInteger(MediaFormat.KEY_FRAME_RATE, 30);
        frameIntervalMs = Math.max(8, Math.min(50, Math.round(1000f / Math.max(1, fps))));
      }
    }
    String durMeta = ex.metadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
    if (durMeta != null) {
      try { durationMs = Math.max(0, Integer.parseInt(durMeta)); } catch (NumberFormatException ignored) {}
    } else {
      durationMs = (int) Math.max(0, maxDurationUs / 1000L);
    }
    if (videoTrack >= 0) {
      String fc = ex.metadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT);
      if (fc != null) {
        try { videoFrames = Math.max(0, Integer.parseInt(fc)); } catch (NumberFormatException ignored) {}
      }
    }
    if (durationMs <= 0 || count == 0 || (videoTrack >= 0 && decodeFrame(0) == null)) {
      closeExtractor();
      throw new IOException("Unsupported or undecodable media");
    }
    positionMs = 0;
    paused = false;
    lastRenderedFrame = -1;
    firstFrameReported = false;
  }

  public void prepare() throws IOException, IllegalStateException {
    alive();
    if (state != INITIALIZED && state != STOPPED) throw new IllegalStateException();
    try {
      openSource();
    } catch (IOException e) {
      state = FAILED;
      throw e;
    }
    state = PREPARED;
    if (videoWidth > 0 && videoHeight > 0 && onVideoSizeChanged != null) {
      onVideoSizeChanged.onVideoSizeChanged(this, videoWidth, videoHeight);
    }
  }

  public void prepareAsync() throws IllegalStateException {
    alive();
    if (state != INITIALIZED && state != STOPPED) throw new IllegalStateException();
    state = PREPARING;
    final int gen = ++generation;
    Runnable finishPrepared = () -> {
      if (gen != generation || state != PREPARING) return;
      state = PREPARED;
      if (onBufferingUpdate != null) onBufferingUpdate.onBufferingUpdate(this, 100);
      if (videoWidth > 0 && videoHeight > 0 && onVideoSizeChanged != null) {
        onVideoSizeChanged.onVideoSizeChanged(this, videoWidth, videoHeight);
      }
      if (gen == generation && state == PREPARED && onPrepared != null) onPrepared.onPrepared(this);
    };
    if (remoteSource) {
      Thread t = new Thread(() -> {
        try {
          openSource();
        } catch (IOException e) {
          Runnable fail = () -> {
            if (gen != generation || state != PREPARING) return;
            error(MEDIA_ERROR_UNKNOWN, MEDIA_ERROR_IO);
          };
          if (handler != null) handler.postAtTime(fail, this, SystemClock.uptimeMillis());
          else fail.run();
          return;
        }
        if (handler != null) handler.postAtTime(finishPrepared, this, SystemClock.uptimeMillis());
        else finishPrepared.run();
      }, "apksim-media-download");
      t.setDaemon(true);
      downloadThread = t;
      t.start();
      return;
    }
    Runnable job = () -> {
      if (gen != generation || state != PREPARING) return;
      try {
        openSource();
      } catch (IOException e) {
        error(MEDIA_ERROR_UNKNOWN, MEDIA_ERROR_UNSUPPORTED);
        return;
      }
      finishPrepared.run();
    };
    if (handler != null) handler.postAtTime(job, this, SystemClock.uptimeMillis());
    else job.run();
  }

  public void start() throws IllegalStateException {
    alive();
    if (state == STARTED) return;
    if (state != PREPARED && state != PAUSED && state != COMPLETED) { wrong(); return; }
    if (state == COMPLETED) {
      positionMs = 0;
      lastRenderedFrame = -1;
    }
    paused = false;
    if (!rendering) {
      rendering = true;
      sync = defaultSync();
      syncFrameRate = -1f;
    }
    state = STARTED;
    startAudio();
    renderCurrentFrame();
    startClockNs = SystemClock.elapsedRealtimeNanos();
    scheduleTick();
  }

  public void pause() throws IllegalStateException {
    alive();
    if (state == PAUSED) return;
    if (state != STARTED && state != COMPLETED) { wrong(); return; }
    positionMs = currentPositionLocked();
    paused = true;
    state = PAUSED;
    stopLoop();
  }

  public void stop() throws IllegalStateException {
    alive();
    if (state == STOPPED) return;
    if (state != PREPARED && state != STARTED && state != PAUSED && state != COMPLETED) { wrong(); return; }
    positionMs = currentPositionLocked();
    paused = true;
    stopLoop();
    lastRenderedFrame = -1;
    cachedBatch = null;
    cachedBatchStart = -1;
    state = STOPPED;
  }

  public void seekTo(int msec) throws IllegalStateException { seekTo((long) msec, SEEK_PREVIOUS_SYNC); }
  public void seekTo(long msec, int mode) {
    if (mode < SEEK_PREVIOUS_SYNC || mode > SEEK_CLOSEST) throw new IllegalArgumentException("Illegal seek mode: " + mode);
    alive();
    if (state != PREPARED && state != STARTED && state != PAUSED && state != COMPLETED) { wrong(); return; }
    if (state == COMPLETED) state = PAUSED;
    positionMs = (int) Math.max(0, Math.min(durationMs, msec));
    startClockNs = SystemClock.elapsedRealtimeNanos();
    lastRenderedFrame = -1;
    renderCurrentFrame();
    if (state == STARTED) { startAudio(); scheduleTick(); }
    if (state != FAILED && onSeekComplete != null) {
      Runnable notify = () -> { if (state != END && onSeekComplete != null) onSeekComplete.onSeekComplete(this); };
      if (handler != null) handler.postAtTime(notify, this, SystemClock.uptimeMillis());
      else notify.run();
    }
  }

  private int currentPositionLocked() {
    if (state == STARTED) {
      long elapsedNs = Math.max(0, SystemClock.elapsedRealtimeNanos() - startClockNs);
      long pos = positionMs + (long) Math.floor((elapsedNs / 1_000_000.0) * (double) rate.getSpeed());
      return durationMs > 0 ? (int) Math.min(durationMs, pos) : (int) pos;
    }
    return positionMs;
  }

  public int getDuration() {
    alive();
    if (state != PREPARED && state != STARTED && state != PAUSED && state != STOPPED && state != COMPLETED) { wrong(); return -1; }
    return durationMs;
  }

  public int getCurrentPosition() {
    alive();
    if (state == IDLE || state == INITIALIZED || state == FAILED) return 0;
    return currentPositionLocked();
  }

  public boolean isPlaying() { alive(); return state == STARTED; }
  public int getVideoWidth() { alive(); return videoWidth; }
  public int getVideoHeight() { alive(); return videoHeight; }

  private Surface activeSurface() {
    if (surface != null && surface.isValid()) return surface;
    if (holder != null) {
      Surface s = holder.getSurface();
      if (s != null && s.isValid()) return s;
    }
    return null;
  }

  private void renderCurrentFrame() {
    if (videoTrack < 0 || extractor == null) return;
    Surface target = activeSurface();
    if (target == null) return;
    int pos = currentPositionLocked();
    int frameIdx = extractor.frameIndex(pos * 1000L, MediaMetadataRetriever.OPTION_CLOSEST);
    if (frameIdx < 0) frameIdx = 0;
    if (frameIdx == lastRenderedFrame) return;
    int[] decoded = decodeFrame(frameIdx);
    if (decoded == null) {
      error(MEDIA_ERROR_UNKNOWN, MEDIA_ERROR_MALFORMED);
      return;
    }
    if (!postFrame(target, decoded, cachedW, cachedH)) return;
    lastRenderedFrame = frameIdx;
    if (!firstFrameReported) {
      firstFrameReported = true;
      if (onInfo != null) onInfo.onInfo(this, MEDIA_INFO_VIDEO_RENDERING_START, 0);
    }
  }

  private static boolean postFrame(Surface target, int[] pixels, int width, int height) {
    Canvas canvas = target.lockCanvas(null);
    if (canvas == null) return false;
    try {
      Bitmap bmp = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888);
      try {
        canvas.drawBitmap(bmp, null, new Rect(0, 0, canvas.getWidth(), canvas.getHeight()), null);
      } finally {
        bmp.recycle();
      }
    } finally {
      target.unlockCanvasAndPost(canvas);
    }
    return true;
  }

  private int[] decodeFrame(int index) {
    if (extractor == null || videoFrames <= 0) return null;
    if (cachedBatch != null && index >= cachedBatchStart && index < cachedBatchStart + cachedBatch.length) {
      return cachedBatch[index - cachedBatchStart];
    }
    int count = Math.min(8, videoFrames - index);
    if (count <= 0) return null;
    int[] size = new int[]{Math.min(videoWidth, 640), Math.min(videoHeight, 640)};
    try {
      cachedBatch = extractor.frames(index, count, size);
      cachedBatchStart = index;
      cachedW = size[0];
      cachedH = size[1];
      return cachedBatch[0];
    } catch (IllegalStateException | IllegalArgumentException unavailable) {
      cachedBatch = null;
      return null;
    }
  }

  private void onTick() {
    if (state != STARTED) return;
    int pos = currentPositionLocked();
    if (pumping) pumping = audio.pump(extractor, pos, rate.getSpeed(), left, right, false);
    renderCurrentFrame();
    if (state != STARTED) return;
    if (pos >= durationMs) {
      // A late tick can refill audio even at the nominal end. Let the mixer finish it
      // before completion or a loop boundary clears the voice.
      if (audio.draining()) {
        handler.postAtTime(tick, this, SystemClock.uptimeMillis() + 10);
        return;
      }
      if (looping) {
        positionMs = 0;
        startAudio();
        startClockNs = SystemClock.elapsedRealtimeNanos();
        lastRenderedFrame = -1;
        renderCurrentFrame();
        scheduleTick();
        return;
      }
      positionMs = durationMs;
      paused = true;
      state = COMPLETED;
      stopLoop();
      if (nextPlayer != null) {
        try { nextPlayer.start(); } catch (RuntimeException ignored) {}
      }
      if (onCompletion != null) onCompletion.onCompletion(this);
      return;
    }
    scheduleTick();
  }

  private void scheduleTick() {
    if (handler == null || state != STARTED) return;
    handler.removeCallbacks(tick);
    int remaining = Math.max(1, durationMs - currentPositionLocked());
    int mediaDelay = videoTrack < 0 ? remaining : Math.min(frameIntervalMs, remaining);
    long delay = Math.max(1, Math.round(mediaDelay / rate.getSpeed()));
    if (pumping) delay = Math.min(delay, 30);
    handler.postAtTime(tick, this, SystemClock.uptimeMillis() + delay);
  }

  private void stopLoop() {
    audio.clear();
    pumping = false;
    if (handler != null) handler.removeCallbacksAndMessages(this);
  }

  private void closeExtractor() {
    generation++;
    Thread t = downloadThread;
    downloadThread = null;
    if (t != null) t.interrupt();
    if (extractor != null) {
      extractor.release();
      extractor = null;
    }
    cachedBatch = null;
    cachedBatchStart = -1;
  }

  public void reset() {
    alive();
    stopLoop();
    closeExtractor();
    opener = null;
    remoteSource = false;
    rate = defaultParams();
    sync = defaultSync();
    syncFrameRate = -1f;
    paused = false;
    rendering = false;
    looping = false;
    nextPlayer = null;
    durationMs = videoWidth = videoHeight = videoFrames = 0;
    videoTrack = -1;
    tracks = new TrackInfo[0];
    positionMs = 0;
    lastRenderedFrame = -1;
    firstFrameReported = false;
    state = IDLE;
  }

  public void release() {
    stopLoop();
    closeExtractor();
    opener = null;
    remoteSource = false;
    holder = null;
    surface = null;
    nextPlayer = null;
    state = END;
    onPrepared = null;
    onError = null;
    onCompletion = null;
    onBufferingUpdate = null;
    onSeekComplete = null;
    onVideoSizeChanged = null;
    onInfo = null;
  }

  public TrackInfo[] getTrackInfo() throws IllegalStateException {
    alive();
    if (state == IDLE || state == INITIALIZED || state == FAILED) throw new IllegalStateException();
    return tracks.clone();
  }

  public MediaTimestamp getTimestamp() {
    alive();
    if (state == STARTED || state == PAUSED || state == PREPARED || state == COMPLETED) {
      float clockRate = state == STARTED ? rate.getSpeed() : 0f;
      return new MediaTimestamp(currentPositionLocked() * 1000L, System.nanoTime(), clockRate);
    }
    return null;
  }

  public PlaybackParams getPlaybackParams() {
    alive();
    if (state == IDLE) throw new IllegalStateException();
    float s = (paused || state == COMPLETED || state == STOPPED) ? 0f : rate.getSpeed();
    return new PlaybackParams().setSpeed(s).setPitch(rate.getPitch())
        .setAudioFallbackMode(rate.getAudioFallbackMode());
  }

  public void setPlaybackParams(PlaybackParams params) {
    Objects.requireNonNull(params);
    alive();
    if (state == IDLE) throw new IllegalStateException();
    int set = params.fields();
    if (set == 0) return;
    if (state == STOPPED) throw new IllegalStateException();
    PlaybackParams current = getPlaybackParams();
    float nextSpeed = (set & PlaybackParams.SPEED) != 0 ? params.getSpeed() : current.getSpeed();
    float nextPitch = (set & PlaybackParams.PITCH) != 0 ? params.getPitch() : current.getPitch();
    int nextFallback = (set & PlaybackParams.FALLBACK) != 0 ? params.getAudioFallbackMode() : current.getAudioFallbackMode();
    if (!Float.isFinite(nextSpeed) || !Float.isFinite(nextPitch)
        || nextSpeed < 0f || (nextSpeed != 0f && nextSpeed < 0.01f) || nextSpeed > 20f
        || nextPitch < 0.01f || nextPitch > 20f) {
      throw new IllegalArgumentException("speed " + nextSpeed + ", pitch " + nextPitch);
    }
    if (nextSpeed == 0f) {
      rate = new PlaybackParams().setSpeed(rate.getSpeed()).setPitch(nextPitch).setAudioFallbackMode(nextFallback);
      if (state == STARTED) pause();
      paused = true;
      return;
    }
    float oldSpeed = rate.getSpeed();
    if (state == STARTED && nextSpeed != oldSpeed) {
      positionMs = currentPositionLocked();
      startClockNs = SystemClock.elapsedRealtimeNanos();
    }
    rate = new PlaybackParams().setSpeed(nextSpeed).setPitch(nextPitch).setAudioFallbackMode(nextFallback);
    if (state == PREPARED || state == PAUSED || state == COMPLETED) {
      start();
    } else if (state == STARTED) {
      audio.speed(nextSpeed);
      scheduleTick();
    }
  }

  public SyncParams getSyncParams() {
    alive();
    if (state == IDLE) throw new IllegalStateException();
    int src = sync.getSyncSource(), adj = sync.getAudioAdjustMode();
    float tol = sync.getTolerance();
    if (src < 0 || src > SyncParams.SYNC_SOURCE_VSYNC || adj < 0
        || adj > SyncParams.AUDIO_ADJUST_MODE_RESAMPLE || tol < 0f || tol >= 1f) {
      throw new IllegalStateException();
    }
    SyncParams copy = new SyncParams().setSyncSource(src).setAudioAdjustMode(adj).setTolerance(tol);
    if (syncFrameRate >= 0f) copy.setFrameRate(syncFrameRate);
    return copy;
  }

  public void setSyncParams(SyncParams params) {
    Objects.requireNonNull(params);
    alive();
    if (state == IDLE) throw new IllegalStateException();
    int set = params.fields();
    if (set == 0) return;
    int src = (set & SyncParams.SET_SYNC_SOURCE) != 0 ? params.getSyncSource() : sync.getSyncSource();
    if (rendering) {
      if (src != SyncParams.SYNC_SOURCE_DEFAULT) throw new IllegalArgumentException();
      throw new IllegalStateException();
    }
    int adj = (set & SyncParams.SET_AUDIO_ADJUST_MODE) != 0 ? params.getAudioAdjustMode() : sync.getAudioAdjustMode();
    float tol = (set & SyncParams.SET_TOLERANCE) != 0 ? params.getTolerance() : sync.getTolerance();
    sync = new SyncParams().setSyncSource(src).setAudioAdjustMode(adj).setTolerance(tol);
    syncFrameRate = (set & SyncParams.SET_FRAME_RATE) != 0 ? params.getFrameRate() : -1f;
  }

  public void setLooping(boolean looping) { alive(); this.looping = looping; }
  public boolean isLooping() { alive(); return looping; }
  public void setVolume(float leftVolume, float rightVolume) { alive(); left = leftVolume; right = rightVolume; audio.volume(left, right); }
  public void setAudioStreamType(int streamtype) { alive(); }
  public void setAudioAttributes(AudioAttributes attributes) throws IllegalArgumentException { alive(); if (attributes == null) throw new IllegalArgumentException("Cannot set AudioAttributes to null"); }
  public int getAudioSessionId() { alive(); return session; }
  public void setAudioSessionId(int sessionId) throws IllegalArgumentException, IllegalStateException {
    alive();
    if (sessionId < 0) throw new IllegalArgumentException();
    if (state != IDLE) throw new IllegalStateException();
    if (sessionId > 0) session = sessionId;
  }
  public void setNextMediaPlayer(MediaPlayer next) {
    alive();
    if (next == this) throw new IllegalArgumentException();
    if (next != null && next.state != PREPARED) throw new IllegalStateException();
    nextPlayer = next;
  }
  public void setDisplay(SurfaceHolder sh) { alive(); holder = sh; surface = sh == null ? null : ImageWriter.producer(sh.getSurface()); lastRenderedFrame = -1; }
  public void setSurface(Surface surface) { alive(); this.surface = ImageWriter.producer(surface); holder = null; lastRenderedFrame = -1; }
  public void setScreenOnWhilePlaying(boolean screenOn) {}
  public void setWakeMode(Context context, int mode) {}
  public void setVideoScalingMode(int mode) { alive(); if (mode != VIDEO_SCALING_MODE_SCALE_TO_FIT && mode != VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING) throw new IllegalArgumentException("Scaling mode " + mode + " is not supported"); }
  public void attachAuxEffect(int effectId) { alive(); }
  public void setAuxEffectSendLevel(float level) { alive(); }

  public void setOnErrorListener(OnErrorListener listener) { onError = listener; }
  public void setOnCompletionListener(OnCompletionListener listener) { onCompletion = listener; }
  public void setOnPreparedListener(OnPreparedListener listener) { onPrepared = listener; }
  public void setOnBufferingUpdateListener(OnBufferingUpdateListener listener) { onBufferingUpdate = listener; }
  public void setOnSeekCompleteListener(OnSeekCompleteListener listener) { onSeekComplete = listener; }
  public void setOnVideoSizeChangedListener(OnVideoSizeChangedListener listener) { onVideoSizeChanged = listener; }
  public void setOnInfoListener(OnInfoListener listener) { onInfo = listener; }
  public void setOnTimedTextListener(OnTimedTextListener listener) {}
  public void setOnTimedMetaDataAvailableListener(OnTimedMetaDataAvailableListener listener) {}
  public void setOnSubtitleDataListener(OnSubtitleDataListener listener) {}
  public void setOnSubtitleDataListener(OnSubtitleDataListener listener, Handler handler) {}
  public void clearOnSubtitleDataListener() {}

  @Override public boolean setPreferredDevice(AudioDeviceInfo deviceInfo) { if (deviceInfo != null && !deviceInfo.isSink()) return false; preferred = deviceInfo; return true; }
  @Override public AudioDeviceInfo getPreferredDevice() { return preferred; }
  @Override public AudioDeviceInfo getRoutedDevice() { return null; }
  @Override public List<AudioDeviceInfo> getRoutedDevices() { return List.of(); }
  @Override public void addOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener, Handler handler) {}
  @Override public void removeOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener) {}
  @Override public VolumeShaper createVolumeShaper(VolumeShaper.Configuration configuration) { throw new IllegalStateException("no player to shape"); }

  public interface OnPreparedListener { void onPrepared(MediaPlayer mp); }
  public interface OnCompletionListener { void onCompletion(MediaPlayer mp); }
  public interface OnBufferingUpdateListener { void onBufferingUpdate(MediaPlayer mp, int percent); }
  public interface OnSeekCompleteListener { void onSeekComplete(MediaPlayer mp); }
  public interface OnVideoSizeChangedListener { void onVideoSizeChanged(MediaPlayer mp, int width, int height); }
  public interface OnTimedTextListener { void onTimedText(MediaPlayer mp, TimedText text); }
  public interface OnTimedMetaDataAvailableListener { void onTimedMetaDataAvailable(MediaPlayer mp, TimedMetaData data); }
  public interface OnSubtitleDataListener { void onSubtitleData(MediaPlayer mp, SubtitleData data); }
  public interface OnErrorListener { boolean onError(MediaPlayer mp, int what, int extra); }
  public interface OnInfoListener { boolean onInfo(MediaPlayer mp, int what, int extra); }

  public static class TrackInfo {
    public static final int MEDIA_TRACK_TYPE_UNKNOWN = 0, MEDIA_TRACK_TYPE_VIDEO = 1, MEDIA_TRACK_TYPE_AUDIO = 2, MEDIA_TRACK_TYPE_TIMEDTEXT = 3, MEDIA_TRACK_TYPE_SUBTITLE = 4, MEDIA_TRACK_TYPE_METADATA = 5;
    private final int trackType;
    private final MediaFormat format;
    TrackInfo(int trackType, MediaFormat format) { this.trackType = trackType; this.format = format; }
    public int getTrackType() { return trackType; }
    public MediaFormat getFormat() { return format; }
    public String getLanguage() { return format != null ? format.getString(MediaFormat.KEY_LANGUAGE, "und") : "und"; }
  }
}
