package android.media;

import android.content.Context;
import android.media.metrics.LogSessionId;
import android.os.Handler;
import android.os.Looper;
import android.os.PersistableBundle;
import java.nio.ByteBuffer;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.Executor;

/** PCM output with a playback clock that also runs without a speaker. */
public class AudioTrack implements AudioRouting, VolumeAutomation {
  public static final int DUAL_MONO_MODE_LL = 2, DUAL_MONO_MODE_LR = 1, DUAL_MONO_MODE_OFF = 0, DUAL_MONO_MODE_RR = 3,
      ENCAPSULATION_METADATA_TYPE_DVB_AD_DESCRIPTOR = 2, ENCAPSULATION_METADATA_TYPE_FRAMEWORK_TUNER = 1,
      ENCAPSULATION_METADATA_TYPE_SUPPLEMENTARY_AUDIO_PLACEMENT = 3, ENCAPSULATION_MODE_ELEMENTARY_STREAM = 1,
      ENCAPSULATION_MODE_NONE = 0, ERROR = -1, ERROR_BAD_VALUE = -2, ERROR_DEAD_OBJECT = -6,
      ERROR_INVALID_OPERATION = -3, FLUSH_FROM_ACCURACY_BEST_EFFORT = 0, FLUSH_FROM_ACCURACY_EXACT = 1,
      FLUSH_WRITTEN_FRAMES_SUPPORTED = 1, MODE_STATIC = 0, MODE_STREAM = 1, PERFORMANCE_MODE_LOW_LATENCY = 1,
      PERFORMANCE_MODE_NONE = 0, PERFORMANCE_MODE_POWER_SAVING = 2, PLAYSTATE_PAUSED = 2, PLAYSTATE_PLAYING = 3,
      PLAYSTATE_STOPPED = 1, STATE_INITIALIZED = 1, STATE_NO_STATIC_DATA = 2, STATE_UNINITIALIZED = 0, SUCCESS = 0,
      SUPPLEMENTARY_AUDIO_PLACEMENT_LEFT = 1, SUPPLEMENTARY_AUDIO_PLACEMENT_NORMAL = 0,
      SUPPLEMENTARY_AUDIO_PLACEMENT_RIGHT = 2, WRITE_BLOCKING = 0, WRITE_NON_BLOCKING = 1;
  private final AudioOutput output = new AudioOutput();
  private static int sessions = 100001;

  private final AudioAttributes attributes;
  private final AudioFormat format;
  private final int mode, session, frame, performance;
  private int capacity, limit, state, playing = PLAYSTATE_STOPPED, rate, underruns, threshold;
  private long written, base, start; // frames written, frames played before the current start, when that was
  private float speed = 1, left = 1, right = 1;
  private PlaybackParams params = new PlaybackParams().setSpeed(1f).setPitch(1f).setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL);
  private AudioDeviceInfo preferred;
  private LogSessionId logSession = LogSessionId.LOG_SESSION_ID_NONE;
  private OnPlaybackPositionUpdateListener listener;
  private Handler handler;
  private int marker, period;
  private long nextPeriod;

  public AudioTrack(int streamType, int sampleRateInHz, int channelConfig, int audioFormat, int bufferSizeInBytes, int mode) throws IllegalArgumentException {
    this(streamType, sampleRateInHz, channelConfig, audioFormat, bufferSizeInBytes, mode, 0);
  }
  public AudioTrack(int streamType, int sampleRateInHz, int channelConfig, int audioFormat, int bufferSizeInBytes, int mode, int sessionId) throws IllegalArgumentException {
    this(new AudioAttributes.Builder().setLegacyStreamType(streamType).build(), new AudioFormat.Builder().setChannelMask(out(channelConfig)).setEncoding(audioFormat).setSampleRate(sampleRateInHz).build(), bufferSizeInBytes, mode, sessionId);
  }
  public AudioTrack(AudioAttributes attributes, AudioFormat format, int bufferSizeInBytes, int mode, int sessionId) throws IllegalArgumentException {
    this(attributes, format, bufferSizeInBytes, mode, sessionId, PERFORMANCE_MODE_NONE);
  }
  private AudioTrack(AudioAttributes attributes, AudioFormat format, int bytes, int mode, int sessionId, int performance) {
    if (attributes == null) throw new IllegalArgumentException("Illegal null AudioAttributes");
    if (format == null) throw new IllegalArgumentException("Illegal null AudioFormat");
    if (sessionId < 0) throw new IllegalArgumentException("Invalid audio session ID: " + sessionId);
    if (mode != MODE_STREAM && mode != MODE_STATIC) throw new IllegalArgumentException("Invalid mode.");
    int size = AudioFormat.bytes(format.getEncoding()), channels = Math.max(1, format.getChannelCount());
    if (size == 0) throw new IllegalArgumentException("Unsupported audio encoding.");
    this.attributes = attributes;
    rate = format.getSampleRate() == 0 ? 48000 : format.getSampleRate();
    this.format = format.getSampleRate() == 0 ? new AudioFormat.Builder(format).setSampleRate(rate).build() : format;
    frame = size * channels;
    if (bytes < 1 || bytes % frame != 0) throw new IllegalArgumentException("Invalid audio buffer size " + bytes + " (frame size " + frame + ")");
    this.mode = mode;
    this.performance = performance;
    synchronized (AudioTrack.class) { session = sessionId == 0 ? sessions += 8 : sessionId; }
    limit = capacity = mode == MODE_STATIC ? bytes / frame : Math.max(bytes / frame, least(rate));
    threshold = capacity;
    state = mode == MODE_STATIC ? STATE_NO_STATIC_DATA : STATE_INITIALIZED;
  }

  private static int out(int config) { return config == AudioFormat.CHANNEL_CONFIGURATION_MONO || config == AudioFormat.CHANNEL_OUT_DEFAULT ? AudioFormat.CHANNEL_OUT_MONO : config == AudioFormat.CHANNEL_CONFIGURATION_STEREO ? AudioFormat.CHANNEL_OUT_STEREO : config; }
  private static int least(int rate) { return (rate * 40 + 999) / 1000; } // 40 ms

  public static int getMinBufferSize(int sampleRateInHz, int channelConfig, int audioFormat) {
    int bytes = AudioFormat.bytes(audioFormat), channels = Integer.bitCount(out(channelConfig));
    if (bytes == 0 || channels == 0 || channelConfig == AudioFormat.CHANNEL_INVALID || sampleRateInHz < 4000 || sampleRateInHz > 768000) return ERROR_BAD_VALUE;
    return least(sampleRateInHz) * bytes * channels;
  }
  public static int getNativeOutputSampleRate(int streamType) { return 48000; }
  public static float getMinVolume() { return 0; }
  public static float getMaxVolume() { return 1; }
  public static boolean isDirectPlaybackSupported(AudioFormat format, AudioAttributes attributes) { Objects.requireNonNull(format); Objects.requireNonNull(attributes); return false; }

  // The clock

  /** Frames played since the last flush or stop. */
  private long head() {
    if (playing != PLAYSTATE_PLAYING) return base;
    long at = base + (long) ((System.nanoTime() - start) / 1e9 * rate * speed);
    if (at < written) return at;
    if (at > written && mode == MODE_STREAM) { // an underrun: the clock waits for more
      base = written;
      start = System.nanoTime();
    }
    return written;
  }
  private void hold() { base = head(); start = System.nanoTime(); }

  public synchronized void play() throws IllegalStateException {
    if (state != STATE_INITIALIZED) throw new IllegalStateException("play() called on uninitialized AudioTrack.");
    if (playing == PLAYSTATE_PLAYING) return;
    output.play(rate * speed, left, right, mode == MODE_STATIC ? (int) base : -1);
    start = System.nanoTime();
    playing = PLAYSTATE_PLAYING;
    notifyAll();
    schedule();
  }
  public synchronized void pause() throws IllegalStateException {
    if (state != STATE_INITIALIZED) throw new IllegalStateException("pause() called on uninitialized AudioTrack.");
    output.pause();
    hold();
    if (playing == PLAYSTATE_PLAYING) playing = PLAYSTATE_PAUSED;
    notifyAll();
  }
  public synchronized void stop() throws IllegalStateException {
    if (state != STATE_INITIALIZED) throw new IllegalStateException("stop() called on uninitialized AudioTrack.");
    if (mode == MODE_STATIC) output.pause(); else output.clear();
    playing = PLAYSTATE_STOPPED;
    base = 0;
    if (mode == MODE_STREAM) written = 0;
    notifyAll();
  }
  public synchronized void flush() {
    if (state != STATE_INITIALIZED || mode != MODE_STREAM || playing == PLAYSTATE_PLAYING) return;
    output.clear();
    written = base = 0;
    notifyAll();
  }
  public synchronized void release() {
    if (state == STATE_INITIALIZED && playing != PLAYSTATE_STOPPED) stop();
    output.clear();
    state = STATE_UNINITIALIZED;
    playing = PLAYSTATE_STOPPED;
    if (handler != null) handler.removeCallbacksAndMessages(this);
    notifyAll();
  }

  // Samples

  private synchronized int put(Object data, int offset, int frames, boolean block) {
    if (state == STATE_UNINITIALIZED) return ERROR_INVALID_OPERATION;
    if (mode == MODE_STATIC) {
      int n = Math.min(frames, capacity);
      output.write(data, offset, n * frame, format.getEncoding(), format.getChannelCount(), true);
      written = n;
      state = STATE_INITIALIZED;
      return n;
    }
    int done = 0;
    while (done < frames) {
      if (playing == PLAYSTATE_PLAYING && head() == written && written > 0 && done == 0) underruns++;
      int free = (int) Math.min(frames - done, limit - (written - head()));
      if (state == STATE_UNINITIALIZED) break;
      if (free > 0) {
        output.write(data, offset + done * frame, free * frame, format.getEncoding(), format.getChannelCount(), false);
        written += free;
        done += free;
        continue;
      }
      if (!block || playing != PLAYSTATE_PLAYING || state == STATE_UNINITIALIZED) break;
      try { wait(Math.max(1, Math.min(20, (long) (Math.min(frames - done, limit / 4 + 1) * 1000L / (rate * speed))))); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
    }
    return done;
  }
  private int bytes(Object data, int offset, int count, int size, int writeMode) {
    int n = put(data, offset * size, count * size / frame, writeMode == WRITE_BLOCKING);
    return n < 0 ? n : n * frame / size;
  }
  private boolean encoding(int e) { return format.getEncoding() == e; }
  public int write(byte[] audioData, int offsetInBytes, int sizeInBytes) { return write(audioData, offsetInBytes, sizeInBytes, WRITE_BLOCKING); }
  public int write(byte[] audioData, int offsetInBytes, int sizeInBytes, int writeMode) {
    if (writeMode != WRITE_BLOCKING && writeMode != WRITE_NON_BLOCKING || audioData == null || offsetInBytes < 0 || sizeInBytes < 0 || offsetInBytes + sizeInBytes < 0 || offsetInBytes + sizeInBytes > audioData.length) return ERROR_BAD_VALUE;
    return bytes(audioData, offsetInBytes, sizeInBytes, 1, writeMode);
  }
  public int write(short[] audioData, int offsetInShorts, int sizeInShorts) { return write(audioData, offsetInShorts, sizeInShorts, WRITE_BLOCKING); }
  public int write(short[] audioData, int offsetInShorts, int sizeInShorts, int writeMode) {
    if (encoding(AudioFormat.ENCODING_PCM_FLOAT)) return ERROR_INVALID_OPERATION;
    if (writeMode != WRITE_BLOCKING && writeMode != WRITE_NON_BLOCKING || audioData == null || offsetInShorts < 0 || sizeInShorts < 0 || offsetInShorts + sizeInShorts < 0 || offsetInShorts + sizeInShorts > audioData.length) return ERROR_BAD_VALUE;
    return bytes(audioData, offsetInShorts, sizeInShorts, 2, writeMode);
  }
  public int write(float[] audioData, int offsetInFloats, int sizeInFloats, int writeMode) {
    if (!encoding(AudioFormat.ENCODING_PCM_FLOAT)) return ERROR_INVALID_OPERATION;
    if (writeMode != WRITE_BLOCKING && writeMode != WRITE_NON_BLOCKING || audioData == null || offsetInFloats < 0 || sizeInFloats < 0 || offsetInFloats + sizeInFloats < 0 || offsetInFloats + sizeInFloats > audioData.length) return ERROR_BAD_VALUE;
    return bytes(audioData, offsetInFloats, sizeInFloats, 4, writeMode);
  }
  public int write(ByteBuffer audioData, int sizeInBytes, int writeMode) {
    if (writeMode != WRITE_BLOCKING && writeMode != WRITE_NON_BLOCKING || audioData == null || sizeInBytes < 0 || sizeInBytes > audioData.remaining()) return ERROR_BAD_VALUE;
    int n = bytes(audioData, audioData.position(), sizeInBytes, 1, writeMode);
    if (n > 0) audioData.position(audioData.position() + n);
    return n;
  }
  public int write(ByteBuffer audioData, int sizeInBytes, int writeMode, long timestamp) {
    if ((attributes.getFlags() & AudioAttributes.FLAG_HW_AV_SYNC) == 0) return write(audioData, sizeInBytes, writeMode);
    if (mode != MODE_STREAM || playing == PLAYSTATE_STOPPED) return ERROR_INVALID_OPERATION;
    return write(audioData, sizeInBytes, writeMode);
  }

  // Position

  public synchronized int getPlaybackHeadPosition() { return state == STATE_UNINITIALIZED ? 0 : (int) head(); }
  public synchronized int setPlaybackHeadPosition(int positionInFrames) {
    if (mode == MODE_STREAM || state != STATE_INITIALIZED || playing == PLAYSTATE_PLAYING) return ERROR_INVALID_OPERATION;
    if (positionInFrames < 0 || positionInFrames > capacity) return ERROR_BAD_VALUE;
    base = positionInFrames;
    return SUCCESS;
  }
  public synchronized int reloadStaticData() {
    if (mode == MODE_STREAM || state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    base = 0;
    return SUCCESS;
  }
  public int setLoopPoints(int startInFrames, int endInFrames, int loopCount) {
    if (mode == MODE_STREAM || state == STATE_UNINITIALIZED || playing == PLAYSTATE_PLAYING) return ERROR_INVALID_OPERATION;
    if (loopCount == 0) return SUCCESS;
    throw new UnsupportedOperationException("android.media.AudioTrack.setLoopPoints");
  }
  public synchronized boolean getTimestamp(AudioTimestamp timestamp) {
    if (timestamp == null) throw new IllegalArgumentException();
    if (playing != PLAYSTATE_PLAYING || head() == 0) return false;
    timestamp.framePosition = head();
    timestamp.nanoTime = System.nanoTime();
    return true;
  }
  public int getUnderrunCount() { return underruns; }
  public long getWrittenFramesCount() { return written; }

  public void setPlaybackPositionUpdateListener(OnPlaybackPositionUpdateListener listener) { setPlaybackPositionUpdateListener(listener, null); }
  public synchronized void setPlaybackPositionUpdateListener(OnPlaybackPositionUpdateListener listener, Handler handler) {
    this.listener = listener;
    if (this.handler != null) this.handler.removeCallbacksAndMessages(this);
    this.handler = listener == null ? null : handler != null ? handler : new Handler(Looper.myLooper() != null ? Looper.myLooper() : Looper.getMainLooper());
    schedule();
  }
  public synchronized int setNotificationMarkerPosition(int markerInFrames) { if (state == STATE_UNINITIALIZED) return ERROR_INVALID_OPERATION; marker = markerInFrames; schedule(); return SUCCESS; }
  public synchronized int setPositionNotificationPeriod(int periodInFrames) {
    if (state == STATE_UNINITIALIZED) return ERROR_INVALID_OPERATION;
    period = periodInFrames;
    nextPeriod = head() + period;
    schedule();
    return SUCCESS;
  }
  public int getNotificationMarkerPosition() { return marker; }
  public int getPositionNotificationPeriod() { return period; }
  private void schedule() {
    if (handler == null || playing != PLAYSTATE_PLAYING || marker <= 0 && period <= 0) return;
    handler.removeCallbacksAndMessages(this);
    long next = Math.min(marker > 0 ? marker : Long.MAX_VALUE, period > 0 ? nextPeriod : Long.MAX_VALUE) - head();
    handler.postAtTime(this::positions, this, android.os.SystemClock.uptimeMillis() + Math.max(1, (long) (next * 1000 / (rate * speed))));
  }
  private void positions() {
    boolean reached, passed;
    OnPlaybackPositionUpdateListener l;
    synchronized (this) {
      l = listener;
      if (l == null || playing != PLAYSTATE_PLAYING) return;
      long at = head();
      reached = marker > 0 && at >= marker;
      if (reached) marker = 0;
      passed = period > 0 && at >= nextPeriod;
      if (passed) nextPeriod += period;
    }
    if (reached) l.onMarkerReached(this);
    if (passed) l.onPeriodicNotification(this);
    synchronized (this) { schedule(); }
  }

  // Settings

  public int getState() { return state; }
  public int getPlayState() { return playing; }
  public int getSampleRate() { return rate; }
  public int getPlaybackRate() { return rate; }
  public synchronized int setPlaybackRate(int sampleRateInHz) {
    if (state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    if (sampleRateInHz <= 0) return ERROR_BAD_VALUE;
    hold();
    rate = sampleRateInHz;
    output.speed(rate * speed);
    return SUCCESS;
  }
  public synchronized PlaybackParams getPlaybackParams() {
    return new PlaybackParams().setSpeed(params.getSpeed()).setPitch(params.getPitch())
        .setAudioFallbackMode(params.getAudioFallbackMode());
  }
  public synchronized void setPlaybackParams(PlaybackParams params) {
    if (params == null) throw new IllegalArgumentException("params is null");
    int set = params.fields();
    float nextSpeed = (set & PlaybackParams.SPEED) != 0 ? params.getSpeed() : speed;
    float nextPitch = (set & PlaybackParams.PITCH) != 0 ? params.getPitch() : this.params.getPitch();
    int nextFallback = (set & PlaybackParams.FALLBACK) != 0 ? params.getAudioFallbackMode() : this.params.getAudioFallbackMode();
    if (!Float.isFinite(nextSpeed) || nextSpeed <= 0 || nextSpeed > 20 || !Float.isFinite(nextPitch) || nextPitch <= 0 || nextPitch > 20)
      throw new IllegalArgumentException("unsupported playback params: speed=" + nextSpeed + ", pitch=" + nextPitch);
    hold();
    speed = nextSpeed;
    output.speed(rate * speed);
    this.params = new PlaybackParams().setSpeed(nextSpeed).setPitch(nextPitch).setAudioFallbackMode(nextFallback);
  }
  public int setVolume(float gain) { return setStereoVolume(gain, gain); }
  public synchronized int setStereoVolume(float leftGain, float rightGain) {
    if (state == STATE_UNINITIALIZED) return ERROR_INVALID_OPERATION;
    left = Math.max(0, Math.min(1, leftGain));
    right = Math.max(0, Math.min(1, rightGain));
    output.volume(left, right);
    return SUCCESS;
  }
  public int setAuxEffectSendLevel(float level) { return state == STATE_UNINITIALIZED ? ERROR_INVALID_OPERATION : SUCCESS; } // no effect is attached
  public int attachAuxEffect(int effectId) { return state == STATE_UNINITIALIZED ? ERROR_INVALID_OPERATION : effectId == 0 ? SUCCESS : ERROR_BAD_VALUE; }
  public AudioAttributes getAudioAttributes() { return attributes; }
  public AudioFormat getFormat() { return format; }
  public int getAudioFormat() { return format.getEncoding(); }
  public int getChannelCount() { return format.getChannelCount(); }
  public int getChannelConfiguration() { return format.getChannelMask(); }
  public int getStreamType() { return attributes.getVolumeControlStream(); }
  public int getAudioSessionId() { return session; }
  public int getPerformanceMode() { return performance; }
  public int getBufferCapacityInFrames() { return capacity; }
  public int getBufferSizeInFrames() { if (state == STATE_UNINITIALIZED) throw new IllegalStateException(); return limit; }
  public synchronized int setBufferSizeInFrames(int bufferSizeInFrames) {
    if (mode == MODE_STATIC || state == STATE_UNINITIALIZED) return ERROR_INVALID_OPERATION;
    if (bufferSizeInFrames < 0) return ERROR_BAD_VALUE;
    return limit = Math.min(capacity, Math.max(least(rate) / 2, bufferSizeInFrames));
  }
  public int getStartThresholdInFrames() { return threshold; }
  public int setStartThresholdInFrames(int startThresholdInFrames) { if (startThresholdInFrames < 1) throw new IllegalArgumentException("startThresholdInFrames cannot be less than 1"); return threshold = Math.min(capacity, startThresholdInFrames); }
  public LogSessionId getLogSessionId() { return logSession; }
  public void setLogSessionId(LogSessionId logSessionId) { logSession = Objects.requireNonNull(logSessionId); }
  public PersistableBundle getMetrics() { return new PersistableBundle(); }

  // Offloaded playback needs a decoder in the audio hardware, which no format has here (isDirectPlaybackSupported).
  public boolean isOffloadedPlayback() { return false; }
  public void setOffloadEndOfStream() { throw new IllegalStateException("EOS not supported on non-offloaded track"); }
  public void setOffloadDelayPadding(int delayInFrames, int paddingInFrames) { throw new IllegalStateException("Illegal use of delay/padding on non-offloaded track"); }
  public int getOffloadDelay() { throw new IllegalStateException("Illegal query of delay on non-offloaded track"); }
  public int getOffloadPadding() { throw new IllegalStateException("Illegal query of padding on non-offloaded track"); }
  public void registerStreamEventCallback(Executor executor, StreamEventCallback eventCallback) { throw new IllegalStateException("Cannot register StreamEventCallback on non-offloaded AudioTrack"); }
  public void unregisterStreamEventCallback(StreamEventCallback eventCallback) { throw new IllegalStateException("No StreamEventCallback on non-offloaded AudioTrack"); }

  // No route: there is no output device behind a track.
  @Override public boolean setPreferredDevice(AudioDeviceInfo deviceInfo) { if (deviceInfo != null && !deviceInfo.isSink()) return false; preferred = deviceInfo; return true; }
  @Override public AudioDeviceInfo getPreferredDevice() { return preferred; }
  @Override public AudioDeviceInfo getRoutedDevice() { return null; }
  @Override public List<AudioDeviceInfo> getRoutedDevices() { return List.of(); }
  @Override public void addOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener, Handler handler) {}
  @Override public void removeOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener) {}
  public void addOnRoutingChangedListener(OnRoutingChangedListener listener, Handler handler) {}
  public void removeOnRoutingChangedListener(OnRoutingChangedListener listener) {}

  @Override public VolumeShaper createVolumeShaper(VolumeShaper.Configuration configuration) { throw new UnsupportedOperationException("android.media.AudioTrack.createVolumeShaper"); }

  public interface OnRoutingChangedListener extends AudioRouting.OnRoutingChangedListener { void onRoutingChanged(AudioTrack audioTrack); @Override default void onRoutingChanged(AudioRouting router) { if (router instanceof AudioTrack t) onRoutingChanged(t); } }
  public interface OnPlaybackPositionUpdateListener { void onMarkerReached(AudioTrack track); void onPeriodicNotification(AudioTrack track); }
  public abstract static class StreamEventCallback {
    public void onTearDown(AudioTrack track) {}
    public void onPresentationEnded(AudioTrack track) {}
    public void onDataRequest(AudioTrack track, int sizeInFrames) {}
  }

  public static class Builder {
    private AudioAttributes attributes;
    private AudioFormat format;
    private int bytes, mode = MODE_STREAM, session, performance;
    private boolean offload;
    public Builder setAudioAttributes(AudioAttributes attributes) throws IllegalArgumentException { if (attributes == null) throw new IllegalArgumentException("Illegal null AudioAttributes argument"); this.attributes = attributes; return this; }
    public Builder setAudioFormat(AudioFormat format) throws IllegalArgumentException { if (format == null) throw new IllegalArgumentException("Illegal null AudioFormat argument"); this.format = format; return this; }
    public Builder setBufferSizeInBytes(int bufferSizeInBytes) throws IllegalArgumentException { if (bufferSizeInBytes <= 0) throw new IllegalArgumentException("Invalid buffer size " + bufferSizeInBytes); bytes = bufferSizeInBytes; return this; }
    public Builder setTransferMode(int mode) throws IllegalArgumentException { if (mode != MODE_STREAM && mode != MODE_STATIC) throw new IllegalArgumentException("Invalid transfer mode " + mode); this.mode = mode; return this; }
    public Builder setSessionId(int sessionId) throws IllegalArgumentException { if (sessionId < 0) throw new IllegalArgumentException("Invalid audio session ID " + sessionId); session = sessionId; return this; }
    public Builder setPerformanceMode(int performanceMode) { if (performanceMode < 0 || performanceMode > 2) throw new IllegalArgumentException("Invalid performance mode " + performanceMode); performance = performanceMode; return this; }
    public Builder setOffloadedPlayback(boolean offload) { this.offload = offload; return this; }
    public Builder setContext(Context context) { Objects.requireNonNull(context); return this; }
    public AudioTrack build() throws UnsupportedOperationException {
      if (attributes == null) attributes = new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build();
      if (format == null) format = new AudioFormat.Builder().setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).setEncoding(AudioFormat.ENCODING_DEFAULT).build();
      if (offload) throw new UnsupportedOperationException("Offload playback unsupported for this format or configuration");
      if (mode == MODE_STATIC && bytes == 0) bytes = format.getChannelCount() * AudioFormat.bytes(format.getEncoding());
      int size = Math.max(1, format.getChannelCount()) * AudioFormat.bytes(format.getEncoding());
      if (bytes == 0 && size > 0) bytes = least(format.getSampleRate() == 0 ? 48000 : format.getSampleRate()) * size;
      try { return new AudioTrack(attributes, format, bytes, mode, session, performance); }
      catch (IllegalArgumentException e) { throw new UnsupportedOperationException(e.getMessage()); }
    }
  }
}
