package android.media;

import android.content.Context;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.view.Surface;
import java.io.File;
import java.io.FileDescriptor;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Objects;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** MP4 and 3GP recording backed by MediaCodec and MediaMuxer. */
public class MediaRecorder {
  public static final int MEDIA_ERROR_SERVER_DIED = 100, MEDIA_RECORDER_ERROR_UNKNOWN = 1,
      MEDIA_RECORDER_INFO_MAX_DURATION_REACHED = 800, MEDIA_RECORDER_INFO_MAX_FILESIZE_APPROACHING = 802,
      MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED = 801, MEDIA_RECORDER_INFO_NEXT_OUTPUT_FILE_STARTED = 803,
      MEDIA_RECORDER_INFO_UNKNOWN = 1;

  public final class AudioSource {
    private AudioSource() {}
    public static final int DEFAULT = 0, MIC = 1, VOICE_UPLINK = 2, VOICE_DOWNLINK = 3, VOICE_CALL = 4,
        CAMCORDER = 5, VOICE_RECOGNITION = 6, VOICE_COMMUNICATION = 7, REMOTE_SUBMIX = 8,
        UNPROCESSED = 9, VOICE_PERFORMANCE = 10;
  }

  public final class VideoSource {
    private VideoSource() {}
    public static final int DEFAULT = 0, CAMERA = 1, SURFACE = 2;
  }

  public final class OutputFormat {
    private OutputFormat() {}
    public static final int DEFAULT = 0, THREE_GPP = 1, MPEG_4 = 2, RAW_AMR = 3, AMR_NB = 3,
        AMR_WB = 4, AAC_ADIF = 5, AAC_ADTS = 6, MPEG_2_TS = 8, WEBM = 9, OGG = 11;
  }

  public final class AudioEncoder {
    private AudioEncoder() {}
    public static final int DEFAULT = 0, AMR_NB = 1, AMR_WB = 2, AAC = 3, HE_AAC = 4,
        AAC_ELD = 5, VORBIS = 6, OPUS = 7;
  }

  public final class VideoEncoder {
    private VideoEncoder() {}
    public static final int DEFAULT = 0, H263 = 1, H264 = 2, MPEG_4_SP = 3, VP8 = 4,
        HEVC = 5, VP9 = 6, DOLBY_VISION = 7, AV1 = 8;
  }

  private static final int[] AAC_RATES = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000};
  private static final int INITIAL = 0, PREPARED = 1, RECORDING = 2, RELEASED = 3;

  private int state = INITIAL;
  private boolean cut; // by processDied(), while RECORDING: the file is finished
  private boolean hasAudio, hasVideo, formatSet, paused;
  private int audioSource, videoSource, outputFormat, audioEncoder, videoEncoder;
  private int videoWidth, videoHeight, videoFrameRate, videoBitRate;
  private int audioSampleRate, audioChannels, audioBitRate;
  private int orientationHint;
  private boolean hasLocation;
  private float latitude, longitude;
  private Boolean privacySensitive;
  private FileDescriptor outputFd;
  private String outputPath;
  private Surface persistentSurface;

  private MediaMuxer muxer;
  private boolean muxerStarted;
  private int videoTrack = -1, audioTrack = -1;
  private MediaFormat audioFormat;
  private long audioPackets;
  /** With `--mic`, and the app may not record. */
  private native boolean microphoneRefused();
  private native boolean beginMic(int rate, int channels, int bitrate);
  private native void captureMic(long elapsedUs, boolean paused);
  private native byte[] nextAac(boolean end);
  private native void closeMic();
  private native int maxAmplitude();
  private MediaCodec videoCodec;
  private Surface surface;
  private HandlerThread drainThread;
  private CountDownLatch eosLatch;
  private volatile RuntimeException drainFailure;
  private volatile int videoFrames;
  private volatile long lastVideoPtsUs = -1;
  private long startElapsedNs, startNanoTime, elapsedGuestNs, elapsedHostNs;
  private int maxDurationMs;
  private long maxFileSizeBytes;
  private long writtenBytes;
  private boolean maxDurationReached, maxFileSizeReached;
  private volatile OnErrorListener errorListener;
  private volatile OnInfoListener infoListener;
  private Handler callbackHandler;

  public MediaRecorder() {}
  public MediaRecorder(Context context) { Objects.requireNonNull(context); }
  public static final int getAudioSourceMax() { return 10; }

  private void when(boolean right) { if (state == RELEASED || !right) throw new IllegalStateException(); }

  public synchronized void setAudioSource(int source) throws IllegalStateException {
    when(state == INITIAL && !formatSet);
    if (source < 0 || source > getAudioSourceMax() || microphoneRefused()) throw new RuntimeException("setAudioSource failed.");
    audioSource = source;
    hasAudio = true;
  }

  public synchronized void setVideoSource(int source) throws IllegalStateException {
    when(state == INITIAL && !formatSet);
    if (source < 0 || source > VideoSource.SURFACE) throw new RuntimeException("setVideoSource failed.");
    videoSource = source;
    hasVideo = true;
  }

  public synchronized void setOutputFormat(int format) throws IllegalStateException {
    when(state == INITIAL && (hasAudio || hasVideo) && !formatSet);
    outputFormat = format;
    formatSet = true;
  }

  public synchronized void setAudioEncoder(int encoder) throws IllegalStateException {
    when(state == INITIAL && hasAudio && formatSet);
    audioEncoder = encoder;
  }

  public synchronized void setVideoEncoder(int encoder) throws IllegalStateException {
    when(state == INITIAL && hasVideo && formatSet);
    videoEncoder = encoder;
  }

  public synchronized void setVideoSize(int width, int height) throws IllegalStateException {
    when(state == INITIAL && hasVideo && formatSet);
    videoWidth = width;
    videoHeight = height;
  }

  public synchronized void setVideoFrameRate(int rate) throws IllegalStateException {
    when(state == INITIAL && hasVideo && formatSet);
    videoFrameRate = rate;
  }

  public synchronized void setVideoEncodingBitRate(int bitRate) {
    if (bitRate <= 0) throw new IllegalArgumentException("Video encoding bit rate is not positive");
    when(state == INITIAL && formatSet);
    videoBitRate = bitRate;
  }

  public synchronized void setAudioEncodingBitRate(int bitRate) {
    if (bitRate <= 0) throw new IllegalArgumentException("Audio encoding bit rate is not positive");
    when(state == INITIAL && formatSet);
    audioBitRate = bitRate;
  }

  public synchronized void setAudioSamplingRate(int samplingRate) {
    if (samplingRate <= 0) throw new IllegalArgumentException("Audio sampling rate is not positive");
    when(state == INITIAL && formatSet);
    audioSampleRate = samplingRate;
  }

  public synchronized void setAudioChannels(int numChannels) {
    if (numChannels <= 0) throw new IllegalArgumentException("Number of channels is not positive");
    when(state == INITIAL && formatSet);
    audioChannels = numChannels;
  }

  public synchronized void setProfile(CamcorderProfile profile) {
    Objects.requireNonNull(profile);
    setOutputFormat(profile.fileFormat);
    if (hasVideo) {
      setVideoFrameRate(profile.videoFrameRate);
      setVideoSize(profile.videoFrameWidth, profile.videoFrameHeight);
      setVideoEncodingBitRate(profile.videoBitRate);
      setVideoEncoder(profile.videoCodec);
    }
    if (hasAudio) {
      setAudioEncodingBitRate(profile.audioBitRate);
      setAudioChannels(profile.audioChannels);
      setAudioSamplingRate(profile.audioSampleRate);
      setAudioEncoder(profile.audioCodec);
    }
  }

  public synchronized void setCaptureRate(double fps) { when(state == INITIAL && formatSet); }

  public synchronized void setOrientationHint(int degrees) {
    if (degrees != 0 && degrees != 90 && degrees != 180 && degrees != 270)
      throw new IllegalArgumentException("Unsupported angle: " + degrees);
    when(state == INITIAL);
    orientationHint = degrees;
  }

  public synchronized void setLocation(float latitude, float longitude) {
    if (latitude < -90f || latitude > 90f || longitude < -180f || longitude > 180f)
      throw new IllegalArgumentException("Invalid location");
    when(state == INITIAL);
    this.latitude = latitude;
    this.longitude = longitude;
    hasLocation = true;
  }

  public synchronized void setMaxDuration(int max_duration_ms) throws IllegalArgumentException {
    when(state == INITIAL && formatSet);
    maxDurationMs = max_duration_ms;
  }

  public synchronized void setMaxFileSize(long max_filesize_bytes) throws IllegalArgumentException {
    when(state == INITIAL && formatSet);
    maxFileSizeBytes = max_filesize_bytes;
  }

  public synchronized void setOutputFile(FileDescriptor fd) throws IllegalStateException {
    when(state == INITIAL);
    outputFd = fd;
    outputPath = null;
  }

  public synchronized void setOutputFile(String path) throws IllegalStateException {
    when(state == INITIAL);
    outputPath = path;
    outputFd = null;
  }

  public synchronized void setOutputFile(File file) {
    when(state == INITIAL);
    outputPath = file == null ? null : file.getPath();
    outputFd = null;
  }

  public synchronized void setInputSurface(Surface surface) {
    when(state == INITIAL);
    if (surface == null) throw new NullPointerException("surface is null");
    if (!surface.isValid()) throw new IllegalArgumentException("the Surface is released");
    persistentSurface = ImageWriter.producer(surface);
  }

  public synchronized Surface getSurface() {
    when((state == PREPARED || state == RECORDING) && surface != null);
    return surface;
  }

  public synchronized void setPrivacySensitive(boolean value) {
    when(state == INITIAL);
    privacySensitive = value;
  }

  public synchronized boolean isPrivacySensitive() {
    when(true);
    if (privacySensitive != null) return privacySensitive;
    return audioSource == AudioSource.CAMCORDER || audioSource == AudioSource.VOICE_COMMUNICATION;
  }

  public void setOnErrorListener(OnErrorListener l) { errorListener = l; }
  public void setOnInfoListener(OnInfoListener listener) { infoListener = listener; }

  private void notifyInfo(int what, int extra) {
    OnInfoListener l = infoListener;
    if (l == null) return;
    Handler h = callbackHandler;
    if (h != null) h.post(() -> l.onInfo(this, what, extra));
    else l.onInfo(this, what, extra);
  }

  private void notifyError(int what, int extra) {
    OnErrorListener l = errorListener;
    if (l == null) return;
    Handler h = callbackHandler;
    if (h != null) h.post(() -> l.onError(this, what, extra));
    else l.onError(this, what, extra);
  }

  private static int aacRateIndex(int rate) {
    for (int i = 0; i < AAC_RATES.length; i++) if (AAC_RATES[i] == rate) return i;
    return -1;
  }

  public synchronized void prepare() throws IllegalStateException, IOException {
    when(state == INITIAL && formatSet);
    if (!hasAudio && !hasVideo) throw new IllegalStateException("no source");
    if (outputFormat != OutputFormat.MPEG_4 && outputFormat != OutputFormat.THREE_GPP)
      throw new UnsupportedOperationException("MediaRecorder needs MP4 or 3GP");
    if (hasAudio && audioEncoder != AudioEncoder.DEFAULT && audioEncoder != AudioEncoder.AAC)
      throw new UnsupportedOperationException("MediaRecorder needs AAC");
    if (hasVideo && (videoSource != VideoSource.SURFACE ||
        (videoEncoder != VideoEncoder.DEFAULT && videoEncoder != VideoEncoder.H264)))
      throw new UnsupportedOperationException("MediaRecorder needs a Surface and H.264");
    if (outputFd == null && outputPath == null) throw new IOException("No valid output file");

    try {
      int muxFormat = outputFormat == OutputFormat.THREE_GPP
          ? MediaMuxer.OutputFormat.MUXER_OUTPUT_3GPP
          : MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4;
      muxer = outputFd != null ? new MediaMuxer(outputFd, muxFormat) : new MediaMuxer(outputPath, muxFormat);
      if (orientationHint != 0) muxer.setOrientationHint(orientationHint);
      if (hasLocation) muxer.setLocation(latitude, longitude);

      if (hasAudio) {
        int rate = audioSampleRate <= 0 ? 48000 : audioSampleRate;
        int channels = audioChannels <= 0 ? 1 : audioChannels;
        int idx = aacRateIndex(rate);
        if (idx < 0 || channels < 1 || channels > 2)
          throw new IllegalArgumentException("AAC sample rate or channel count");
        audioSampleRate = rate;
        audioChannels = channels;
        int asc = (2 << 11) | (idx << 7) | (channels << 3);
        audioFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels);
        audioFormat.setByteBuffer("csd-0", ByteBuffer.wrap(new byte[]{(byte) (asc >> 8), (byte) asc}));
      }

      if (hasVideo) {
        int w = videoWidth, h = videoHeight;
        if (w < 16 || h < 16 || w > 4096 || h > 4096 || ((w | h) & 1) != 0)
          throw new IllegalArgumentException("video size");
        int fps = videoFrameRate > 0 ? videoFrameRate : 30;
        int bps = videoBitRate > 0 ? videoBitRate : Math.max(128_000, w * h * 6);
        MediaFormat vf = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h);
        vf.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        vf.setInteger(MediaFormat.KEY_BIT_RATE, bps);
        vf.setInteger(MediaFormat.KEY_FRAME_RATE, fps);
        vf.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1);

        try {
          videoCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
        } catch (IllegalArgumentException e) {
          throw new IOException("no H.264 encoder", e);
        }
        drainThread = new HandlerThread("apksim-recorder");
        drainThread.start();
        eosLatch = new CountDownLatch(1);
        drainFailure = null;
        videoFrames = 0;
        lastVideoPtsUs = -1;
        videoCodec.setCallback(new MediaCodec.Callback() {
          @Override public void onInputBufferAvailable(MediaCodec codec, int index) {}

          @Override public void onOutputFormatChanged(MediaCodec codec, MediaFormat format) {
            try {
              synchronized (MediaRecorder.this) {
                if (muxer == null || muxerStarted) return;
                videoTrack = muxer.addTrack(format);
                if (hasAudio && audioFormat != null) audioTrack = muxer.addTrack(audioFormat);
                muxer.start();
                muxerStarted = true;
              }
            } catch (RuntimeException e) {
              drainFailure = e;
            }
          }

          @Override public void onOutputBufferAvailable(MediaCodec codec, int index, MediaCodec.BufferInfo info) {
            try {
              ByteBuffer buf = codec.getOutputBuffer(index);
              boolean isConfig = (info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0;
              boolean isEos = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
              int fireInfo = 0;
              if (!isConfig && info.size > 0 && buf != null) {
                synchronized (MediaRecorder.this) {
                  if (muxer != null && muxerStarted && videoTrack >= 0 && !maxDurationReached && !maxFileSizeReached) {
                    if (maxDurationMs > 0 && info.presentationTimeUs >= maxDurationMs * 1000L) {
                      maxDurationReached = true;
                      fireInfo = MEDIA_RECORDER_INFO_MAX_DURATION_REACHED;
                    } else if (maxFileSizeBytes > 0 && writtenBytes + info.size > maxFileSizeBytes) {
                      maxFileSizeReached = true;
                      fireInfo = MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED;
                    } else {
                      muxer.writeSampleData(videoTrack, buf, info);
                      writtenBytes += info.size;
                      videoFrames++;
                      lastVideoPtsUs = info.presentationTimeUs;
                    }
                  }
                }
              }
              codec.releaseOutputBuffer(index, false);
              if (fireInfo != 0) notifyInfo(fireInfo, 0);
              if (isEos) eosLatch.countDown();
            } catch (RuntimeException e) {
              drainFailure = e;
              notifyError(MEDIA_RECORDER_ERROR_UNKNOWN, 0);
              eosLatch.countDown();
            }
          }

          @Override public void onError(MediaCodec codec, MediaCodec.CodecException e) {
            drainFailure = e;
            notifyError(MEDIA_RECORDER_ERROR_UNKNOWN, 0);
            eosLatch.countDown();
          }
        }, new Handler(drainThread.getLooper()));
        videoCodec.configure(vf, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        if (persistentSurface != null) {
          videoCodec.setInputSurface(persistentSurface);
          surface = persistentSurface;
        } else {
          surface = videoCodec.createInputSurface();
        }
        videoCodec.setInputFilter(true, 0L, 0L, 0L, 0L);
        videoCodec.start();
      }
      android.os.Looper looper = android.os.Looper.myLooper();
      callbackHandler = looper != null ? new Handler(looper) : new Handler(android.os.Looper.getMainLooper());
      state = PREPARED;
    } catch (IOException | RuntimeException e) {
      cleanupResources();
      if (e instanceof IOException) throw (IOException) e;
      throw (RuntimeException) e;
    }
  }

  public synchronized void start() throws IllegalStateException {
    when(state == PREPARED);
    elapsedGuestNs = 0;
    elapsedHostNs = 0;
    writtenBytes = 0;
    maxDurationReached = false;
    maxFileSizeReached = false;
    paused = false;
    audioPackets = 0;
    // Opening the encoder takes time, which is not part of the recording.
    boolean mic = hasAudio && (audioSource < AudioSource.VOICE_UPLINK || audioSource > AudioSource.VOICE_CALL && audioSource != AudioSource.REMOTE_SUBMIX)
        && beginMic(audioSampleRate, audioChannels, audioBitRate);
    startElapsedNs = SystemClock.elapsedRealtimeNanos();
    startNanoTime = System.nanoTime();
    if (mic) callbackHandler.postDelayed(audioDrain, 100);
    if (videoCodec != null) videoCodec.setInputFilter(false, startNanoTime, startElapsedNs, 0L, 0L);
    state = RECORDING;
    STARTED.add(this);
  }

  public synchronized void pause() throws IllegalStateException {
    when(state == RECORDING);
    if (!paused) {
      elapsedGuestNs += Math.max(0L, SystemClock.elapsedRealtimeNanos() - startElapsedNs);
      elapsedHostNs += Math.max(0L, System.nanoTime() - startNanoTime);
      paused = true;
      captureMic(elapsedUs(), true);
      if (videoCodec != null) videoCodec.setInputFilter(true, startNanoTime, startElapsedNs, elapsedHostNs, elapsedGuestNs);
    }
  }

  public synchronized void resume() throws IllegalStateException {
    when(state == RECORDING);
    if (paused) {
      startElapsedNs = SystemClock.elapsedRealtimeNanos();
      startNanoTime = System.nanoTime();
      paused = false;
      captureMic(elapsedUs(), false);
      if (videoCodec != null && !cut) videoCodec.setInputFilter(false, startNanoTime, startElapsedNs, elapsedHostNs, elapsedGuestNs);
    }
  }

  private long elapsedUs() {
    long totalGuest = elapsedGuestNs + (paused ? 0 : Math.max(0L, SystemClock.elapsedRealtimeNanos() - startElapsedNs));
    long totalHost = elapsedHostNs + (paused ? 0 : Math.max(0L, System.nanoTime() - startNanoTime));
    long us = Math.max(totalGuest, totalHost) / 1000L;
    if (lastVideoPtsUs > 0) us = Math.max(us, lastVideoPtsUs + 1);
    return Math.max(1L, us);
  }

  private final Runnable audioDrain = new Runnable() {
    @Override public void run() {
      synchronized (MediaRecorder.this) {
        if (state != RECORDING || cut) return;
        try {
          if (!paused) drainAudio(elapsedUs(), false);
          callbackHandler.postDelayed(this, 100);
        } catch (RuntimeException e) {
          drainFailure = e;
          notifyError(MEDIA_RECORDER_ERROR_UNKNOWN, 0);
        }
      }
    }
  };

  private void drainAudio(long us, boolean end) {
    captureMic(us, end);
    if (!muxerStarted) {
      if (hasVideo) return; // Wait for the video format callback before starting both tracks.
      audioTrack = muxer.addTrack(audioFormat);
      muxer.start();
      muxerStarted = true;
    }
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    while (audioPackets * 1024_000_000L / audioSampleRate < us) {
      byte[] packet = nextAac(end);
      if (packet == null) {
        if (!end) return;
        packet = audioChannels == 1 ? new byte[]{1, 24, 32, 7} : new byte[]{33, 16, 4, 96, -116, 28};
      }
      info.set(0, packet.length, audioPackets * 1024_000_000L / audioSampleRate, MediaCodec.BUFFER_FLAG_KEY_FRAME);
      muxer.writeSampleData(audioTrack, ByteBuffer.wrap(packet), info);
      audioPackets++;
    }
    if (end) {
      info.set(0, 0, us, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
      muxer.writeSampleData(audioTrack, ByteBuffer.allocate(0), info);
    }
  }

  public void stop() throws IllegalStateException {
    MediaCodec codecToFinish;
    CountDownLatch latch;
    synchronized (this) {
      when(state == RECORDING);
      if (cut) {
        resetInternal();
        return;
      }
      codecToFinish = videoCodec;
      latch = eosLatch;
      if (codecToFinish != null) {
        codecToFinish.setInputFilter(true, startNanoTime, startElapsedNs, elapsedHostNs, elapsedGuestNs);
        codecToFinish.signalEndOfInputStream();
      }
    }
    if (codecToFinish != null && latch != null) {
      try {
        latch.await(15, TimeUnit.SECONDS);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
    synchronized (this) {
      try {
        if (!cut) finish();
      } finally {
        resetInternal();
      }
    }
  }

  private void finish() {
    if (drainFailure != null) throw new RuntimeException("MediaRecorder.stop failed", drainFailure);
    long us = elapsedUs();
    if (hasVideo) {
      if (videoFrames == 0 || !muxerStarted) throw new RuntimeException("MediaRecorder.stop failed: no video frames");
      MediaCodec.BufferInfo endInfo = new MediaCodec.BufferInfo();
      endInfo.set(0, 0, Math.max(us, lastVideoPtsUs + 1), MediaCodec.BUFFER_FLAG_END_OF_STREAM);
      muxer.writeSampleData(videoTrack, ByteBuffer.allocate(0), endInfo);
    }
    if (hasAudio) drainAudio(us, true);
    muxer.stop();
  }

  /** Those between start() and stop(), whatever they record. */
  private static final Set<MediaRecorder> STARTED = Collections.synchronizedSet(Collections.newSetFromMap(new WeakHashMap<>()));

  /** The host's `process-death`: finishes the files, which the app may open again, and records no more. */
  static void processDied() {
    List<MediaRecorder> left;
    synchronized (STARTED) { left = new ArrayList<>(STARTED); }
    for (MediaRecorder r : left) r.cut();
  }

  /**
   * For the app it goes on until its own stop(), which an old activity's onDestroy may still call, even one that is covered
   * until much later. Its Surface takes pictures until then, which go nowhere.
   */
  private synchronized void cut() {
    if (state != RECORDING || cut) return;
    cut = true;
    if (eosLatch != null) eosLatch.countDown(); // a stop() that waits on another thread
    if (videoCodec != null) videoCodec.setInputFilter(true, startNanoTime, startElapsedNs, elapsedHostNs, elapsedGuestNs);
    try { finish(); } catch (RuntimeException ignored) {} // nothing recorded yet
    closeFile();
  }

  public int getMaxAmplitude() throws IllegalStateException { when(true); return maxAmplitude(); }

  public synchronized void reset() {
    when(true);
    resetInternal();
  }

  public synchronized void release() {
    if (state == RELEASED) return;
    resetInternal();
    state = RELEASED;
  }

  private void closeFile() {
    if (callbackHandler != null) callbackHandler.removeCallbacks(audioDrain);
    closeMic();
    if (muxer != null) {
      try { muxer.release(); } catch (RuntimeException ignored) {}
      muxer = null;
    }
  }

  private void cleanupResources() {
    closeFile();
    if (videoCodec != null) {
      try { videoCodec.release(); } catch (RuntimeException ignored) {}
      videoCodec = null;
    }
    if (drainThread != null) {
      drainThread.quitSafely();
      drainThread = null;
    }
    if (surface != null && surface != persistentSurface) {
      try { surface.release(); } catch (RuntimeException ignored) {}
    }
    surface = null;
    muxerStarted = false;
    videoTrack = -1;
    audioTrack = -1;
    audioFormat = null;
    eosLatch = null;
    drainFailure = null;
    videoFrames = 0;
    lastVideoPtsUs = -1;
  }

  private void resetInternal() {
    STARTED.remove(this);
    cleanupResources();
    hasAudio = hasVideo = formatSet = paused = hasLocation = cut = false;
    audioSource = videoSource = outputFormat = audioEncoder = videoEncoder = 0;
    videoWidth = videoHeight = videoFrameRate = videoBitRate = 0;
    audioSampleRate = audioChannels = audioBitRate = 0;
    orientationHint = 0;
    privacySensitive = null;
    outputFd = null;
    outputPath = null;
    persistentSurface = null;
    elapsedGuestNs = elapsedHostNs = startElapsedNs = startNanoTime = 0;
    maxDurationMs = 0;
    maxFileSizeBytes = 0;
    writtenBytes = 0;
    maxDurationReached = maxFileSizeReached = false;
    callbackHandler = null;
    state = INITIAL;
  }

  public interface OnErrorListener { void onError(MediaRecorder mr, int what, int extra); }
  public interface OnInfoListener { void onInfo(MediaRecorder mr, int what, int extra); }
}
