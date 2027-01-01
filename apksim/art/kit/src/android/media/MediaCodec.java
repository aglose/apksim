package android.media;

import android.graphics.ImageFormat;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.Objects;

/** Hardware-backed macOS codecs (VideoToolbox, AudioToolbox) with FFmpeg Surface-decoder fallback. */
public final class MediaCodec {
  public static final int BUFFER_FLAG_CODEC_CONFIG = 2, BUFFER_FLAG_DECODE_ONLY = 32, BUFFER_FLAG_END_OF_STREAM = 4,
      BUFFER_FLAG_KEY_FRAME = 1, BUFFER_FLAG_PARTIAL_FRAME = 8, BUFFER_FLAG_SYNC_FRAME = 1,
      CONFIGURE_FLAG_DETACHED_SURFACE = 8, CONFIGURE_FLAG_ENCODE = 1, CONFIGURE_FLAG_USE_BLOCK_MODEL = 2,
      CONFIGURE_FLAG_USE_CRYPTO_ASYNC = 4, CRYPTO_MODE_AES_CBC = 2, CRYPTO_MODE_AES_CTR = 1,
      CRYPTO_MODE_UNENCRYPTED = 0, INFO_OUTPUT_BUFFERS_CHANGED = -3, INFO_OUTPUT_FORMAT_CHANGED = -2,
      INFO_TRY_AGAIN_LATER = -1, VIDEO_SCALING_MODE_SCALE_TO_FIT = 1,
      VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING = 2;
  public static final String PARAMETER_KEY_HDR10_PLUS_INFO = "hdr10-plus-info",
      PARAMETER_KEY_LOW_LATENCY = "low-latency", PARAMETER_KEY_OFFSET_TIME = "time-offset-us",
      PARAMETER_KEY_QP_OFFSET_MAP = "qp-offset-map", PARAMETER_KEY_QP_OFFSET_RECTS = "qp-offset-rects",
      PARAMETER_KEY_REQUEST_SYNC_FRAME = "request-sync", PARAMETER_KEY_SUSPEND = "drop-input-frames",
      PARAMETER_KEY_SUSPEND_TIME = "drop-start-time-us", PARAMETER_KEY_TUNNEL_PEEK = "tunnel-peek",
      PARAMETER_KEY_VIDEO_BITRATE = "video-bitrate";

  private static final int UNINITIALIZED = 0, CONFIGURED = 1, EXECUTING = 2, RELEASED = 3, FLUSH_FAILED = 4, RESETTING = 5;
  private static final int INPUT_COUNT = 4, OUTPUT_COUNT = 8;

  static native int backend(String mime, boolean encoder);
  private static native Surface persistentInputSurface();
  private static native boolean isPersistentSurface(Surface surface);
  private static native int[][] decode(boolean hevc, byte[] bytes, int width, int height, int start, int count);
  private static native boolean renderFrame(Surface surface, int[] pixels, int width, int height, int rotation, long timestampNs);
  private native void open(MediaFormat format, String mime, boolean encoder, int color);
  private native boolean hasSession();
  private native void dispose();
  private native boolean room();
  private native void submit(byte[] data, long pts, int flags);
  private native void parameters(boolean requestSync, int bitrate);
  private native byte[] config(int index);
  private native int sampleRate();
  private native int channelCount();
  private native Object receive(long[] info, long timeoutUs);
  private native Surface inputSurface();
  private native void attachInputSurface(Surface surface);
  private native void inputFilter(boolean suspended, long startNano, long startElapsed, long elapsedHost, long elapsedGuest);
  private native void callbackTarget(Handler handler);

  private static final class OutputFrame {
    final long ptsUs;
    final int flags;
    final byte[] bytes;
    final int[] pixels;
    final ByteBuffer buffer;

    OutputFrame(long ptsUs, int flags, byte[] bytes, int[] pixels) {
      this.ptsUs = ptsUs;
      this.flags = flags;
      this.bytes = bytes;
      this.pixels = pixels;
      this.buffer = bytes == null ? null : ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    }
  }

  private final MediaCodecInfo info;
  private final String codecName, mimeType;
  private final boolean encoder, nativeCodec;
  private volatile int state;
  private int width, height, colorFormat, inputBufSize;
  private boolean usesInputSurface, detachedSurface;
  private volatile boolean asyncFlushed;
  private MediaFormat inputFormat, outputFormat;
  private Surface surface, inputSurf;
  private final ByteBuffer[] inputBuffers = new ByteBuffer[INPUT_COUNT];
  private final boolean[] owned = new boolean[INPUT_COUNT];
  private final OutputFrame[] leased = new OutputFrame[OUTPUT_COUNT];

  // Fallback FFmpeg Surface decoder groups (used when nativeCodec is false).
  private final class Group {
    final byte[] data;
    final long[] times;
    int next;
    Group(byte[] data, long[] times) {
      this.data = data;
      this.times = times;
    }
    void read() {
      int count = Math.min(times.length - next, (12 << 20) / (width * height));
      int[][] frames = decode("video/hevc".equalsIgnoreCase(mimeType), data, width, height, next, count);
      for (int[] pixels : frames) pending.add(new OutputFrame(times[next++], 0, null, pixels));
    }
  }
  private final ArrayDeque<Group> groups = new ArrayDeque<>();
  private final ArrayDeque<OutputFrame> pending = new ArrayDeque<>();
  private final java.util.ArrayList<byte[]> queuedConfigs = new java.util.ArrayList<>();
  private OutputFrame end;
  private volatile int generation;
  private final long[] timestamps = new long[512];
  private int samples;
  private ByteArrayOutputStream group;
  private boolean formatChanged, eos, pumpScheduled, pumpAgain;
  private final Object pumpLock = new Object(), teardownLock = new Object();
  private Callback callback;
  private Handler callbackHandler;
  private OnFrameRenderedListener renderedListener;
  private Handler renderedHandler;

  private MediaCodec(MediaCodecInfo info) {
    this.info = info;
    this.codecName = info.getName();
    this.mimeType = info.mime;
    this.encoder = info.isEncoder();
    this.nativeCodec = info.nativeCodec;
  }

  private static IllegalArgumentException none(String name) {
    return new IllegalArgumentException("Failed to initialize " + name + ", error 0xfffffffe (NAME_NOT_FOUND)");
  }

  // An app can ask for a standard codec's name even on a host without its backend. Keep such handles
  // out of MediaCodecList and reject configuration before they can reach a different codec.
  private MediaCodec(String type, boolean encoder) {
    this.info = null;
    this.mimeType = type;
    this.encoder = encoder;
    this.nativeCodec = false;
    this.codecName = "apksim." + type.substring(type.indexOf('/') + 1) + (encoder ? ".encoder" : ".decoder");
  }

  private static MediaCodec byType(String type, boolean encoder) {
    if (type == null) throw new NullPointerException("type is null");
    MediaCodecInfo found = MediaCodecList.lookup(type, encoder, false);
    if (found != null) return new MediaCodec(found);
    if (MediaFormat.MIMETYPE_AUDIO_FLAC.equalsIgnoreCase(type)) return new MediaCodec(MediaFormat.MIMETYPE_AUDIO_FLAC, encoder);
    // A missing video decoder must still fail at creation so players can fall back.
    if (encoder && MediaFormat.MIMETYPE_VIDEO_VP8.equalsIgnoreCase(type)) return new MediaCodec(MediaFormat.MIMETYPE_VIDEO_VP8, true);
    throw none(type);
  }

  public static MediaCodec createDecoderByType(String type) throws IOException { return byType(type, false); }
  public static MediaCodec createEncoderByType(String type) throws IOException { return byType(type, true); }

  public static MediaCodec createByCodecName(String name) throws IOException {
    if (name == null) throw new NullPointerException("name is null");
    MediaCodecInfo found = MediaCodecList.lookup(name, false, true);
    if (found == null) throw none(name);
    return new MediaCodec(found);
  }

  public static Surface createPersistentInputSurface() {
    return persistentInputSurface();
  }

  private void requireState(int expected) {
    if (state != expected) throw new IllegalStateException("MediaCodec in wrong state " + state);
  }

  private static MediaFormat copyFormat(MediaFormat src) {
    MediaFormat copy = new MediaFormat(src);
    for (String key : src.getKeys()) {
      if (src.getValueTypeForKey(key) == MediaFormat.TYPE_BYTE_BUFFER) {
        ByteBuffer b = src.getByteBuffer(key);
        if (b != null) copy.setByteBuffer(key, b.duplicate());
      }
    }
    return copy;
  }

  public String getName() { return codecName; }
  public String getCanonicalName() { return codecName; }
  public MediaCodecInfo getCodecInfo() { return info; }

  public void setCallback(Callback cb) { setCallback(cb, null); }
  public void setCallback(Callback cb, Handler handler) {
    if (state == RELEASED || state == EXECUTING || state == FLUSH_FAILED) throw new IllegalStateException();
    callback = cb;
    callbackHandler = cb == null ? null : handler != null ? handler
        : Looper.myLooper() != null ? new Handler(Looper.myLooper())
        : Looper.getMainLooper() != null ? new Handler(Looper.getMainLooper()) : null;
  }

  public void setOnFrameRenderedListener(OnFrameRenderedListener listener, Handler handler) {
    if (state == RELEASED) throw new IllegalStateException();
    renderedListener = listener;
    renderedHandler = handler != null ? handler
        : Looper.myLooper() != null ? new Handler(Looper.myLooper())
        : Looper.getMainLooper() != null ? new Handler(Looper.getMainLooper()) : null;
  }

  public void setVideoScalingMode(int mode) {
    if (state == RELEASED) throw new IllegalStateException();
    if (mode != VIDEO_SCALING_MODE_SCALE_TO_FIT && mode != VIDEO_SCALING_MODE_SCALE_TO_FIT_WITH_CROPPING)
      throw new IllegalArgumentException("invalid scaling mode " + mode);
  }

  public void setOutputSurface(Surface surface) {
    if (state != EXECUTING || encoder || !mimeType.startsWith("video/") || (this.surface == null && !this.detachedSurface))
      throw new IllegalStateException();
    Surface next = Objects.requireNonNull(surface);
    if (!next.isValid()) throw new IllegalArgumentException("Invalid output surface");
    this.surface = ImageWriter.producer(next);
    this.detachedSurface = false;
  }

  public void detachOutputSurface() {
    if (state != EXECUTING || encoder || !mimeType.startsWith("video/") || (this.surface == null && !this.detachedSurface))
      throw new IllegalStateException();
    this.surface = null;
    this.detachedSurface = true;
  }

  public void setParameters(Bundle params) {
    if (state != EXECUTING) throw new IllegalStateException();
    if (params == null || !nativeCodec || !encoder || !mimeType.startsWith("video/")) return;
    boolean requestSync = params.containsKey(PARAMETER_KEY_REQUEST_SYNC_FRAME);
    int bitrate = params.getInt(PARAMETER_KEY_VIDEO_BITRATE, 0);
    if (requestSync || bitrate > 0) parameters(requestSync, bitrate);
  }

  public Surface createInputSurface() {
    requireState(CONFIGURED);
    if (!encoder || !usesInputSurface || inputSurf != null)
      throw new IllegalStateException("Input surface requires a configured surface encoder");
    inputSurf = inputSurface();
    return inputSurf;
  }

  public void setInputSurface(Surface surface) {
    if (surface == null) throw new NullPointerException("surface is null");
    if (!isPersistentSurface(surface)) throw new IllegalArgumentException("not a persistent input surface");
    requireState(CONFIGURED);
    if (!encoder || !usesInputSurface || inputSurf != null)
      throw new IllegalStateException("Input surface requires a configured surface encoder");
    attachInputSurface(surface);
    inputSurf = surface;
  }

  void setInputFilter(boolean suspended, long startNano, long startElapsed, long elapsedHost, long elapsedGuest) {
    if (nativeCodec) inputFilter(suspended, startNano, startElapsed, elapsedHost, elapsedGuest);
  }

  public void signalEndOfInputStream() {
    requireState(EXECUTING);
    if (!encoder || !usesInputSurface || eos) throw new IllegalStateException("No active input surface");
    submit(new byte[0], 0L, BUFFER_FLAG_END_OF_STREAM);
    eos = true;
    schedulePump();
  }

  private static int requireInt(MediaFormat format, String key) {
    if (!format.containsKey(key) || format.getValueTypeForKey(key) != MediaFormat.TYPE_INTEGER)
      throw new IllegalArgumentException("Missing integer key " + key);
    return format.getInteger(key);
  }

  public void configure(MediaFormat format, Surface surface, MediaCrypto crypto, int flags) {
    requireState(UNINITIALIZED);
    if (info == null) throw none(mimeType);
    boolean detached = (flags & CONFIGURE_FLAG_DETACHED_SURFACE) != 0;
    if (format == null || crypto != null || (flags & ~(CONFIGURE_FLAG_ENCODE | CONFIGURE_FLAG_DETACHED_SURFACE | CONFIGURE_FLAG_USE_CRYPTO_ASYNC)) != 0)
      throw new IllegalArgumentException("Expected clear format and supported flags");
    boolean wantEncode = (flags & CONFIGURE_FLAG_ENCODE) != 0;
    if (wantEncode != encoder)
      throw new IllegalArgumentException(encoder ? "Encoder requires CONFIGURE_FLAG_ENCODE" : "Decoder does not take CONFIGURE_FLAG_ENCODE");
    if (detached && (encoder || !mimeType.startsWith("video/") || surface != null))
      throw new IllegalArgumentException("CONFIGURE_FLAG_DETACHED_SURFACE requires a video decoder with null surface");
    MediaCodecInfo.CodecCapabilities caps = info.getCapabilitiesForType(mimeType);
    if (mimeType.startsWith("audio/")) {
      if (surface != null || !caps.isFormatSupported(format))
        throw new IllegalArgumentException("Unsupported audio format: " + format);
      int rate = requireInt(format, MediaFormat.KEY_SAMPLE_RATE);
      int ch = requireInt(format, MediaFormat.KEY_CHANNEL_COUNT);
      if (encoder && requireInt(format, MediaFormat.KEY_BIT_RATE) <= 0)
        throw new IllegalArgumentException("Invalid audio bitrate");
      MediaFormat inFmt = copyFormat(format);
      open(inFmt, mimeType, encoder, 0);
      inputFormat = inFmt;
      inputBufSize = Math.max(65536, Math.min(2 << 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)));
      width = height = colorFormat = 0;
      usesInputSurface = false;
      this.surface = null;
      if (encoder) {
        outputFormat = MediaFormat.createAudioFormat(mimeType, rate, ch);
        outputFormat.setInteger(MediaFormat.KEY_BIT_RATE, format.getInteger(MediaFormat.KEY_BIT_RATE, 128000));
        outputFormat.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
        outputFormat.setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC);
      } else {
        outputFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_RAW, sampleRate(), channelCount());
        outputFormat.setInteger(MediaFormat.KEY_PCM_ENCODING, mimeType.equals(MediaFormat.MIMETYPE_AUDIO_RAW)
            ? format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT) : AudioFormat.ENCODING_PCM_16BIT);
      }
      state = CONFIGURED;
      return;
    }
    // Video codec
    if (encoder) {
      if (surface != null) throw new IllegalArgumentException("Encoder takes no output surface");
      // Android's H.264 encoder falls back to Constrained Baseline for an unlisted KEY_PROFILE.
      MediaFormat check = copyFormat(format);
      if (MediaFormat.MIMETYPE_VIDEO_AVC.equals(mimeType)) {
        check.removeKey(MediaFormat.KEY_PROFILE);
        check.removeKey(MediaFormat.KEY_LEVEL);
      }
      if (!caps.isFormatSupported(check)) throw new IllegalArgumentException("Unsupported video encoder format: " + format);
      int w = requireInt(format, MediaFormat.KEY_WIDTH);
      int h = requireInt(format, MediaFormat.KEY_HEIGHT);
      if (requireInt(format, MediaFormat.KEY_BIT_RATE) <= 0)
        throw new IllegalArgumentException("Invalid video bitrate");
      int color = format.getInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible);
      boolean fromSurface = color == MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface;
      MediaFormat inFmt = copyFormat(format);
      if (!fromSurface) {
        inFmt.setInteger(MediaFormat.KEY_STRIDE, w);
        inFmt.setInteger(MediaFormat.KEY_SLICE_HEIGHT, h);
      }
      open(inFmt, mimeType, true, color);
      width = w;
      height = h;
      colorFormat = color;
      usesInputSurface = fromSurface;
      this.surface = null;
      inputFormat = inFmt;
      inputBufSize = Math.max(w * h * 3 / 2, Math.min(4 << 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, w * h * 3 / 2)));
      int reqProfile = format.getInteger(MediaFormat.KEY_PROFILE, 0);
      int actualProfile = reqProfile == MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline
          || reqProfile == MediaCodecInfo.CodecProfileLevel.AVCProfileMain
          || reqProfile == MediaCodecInfo.CodecProfileLevel.AVCProfileHigh
          ? reqProfile : MediaCodecInfo.CodecProfileLevel.AVCProfileConstrainedBaseline;
      outputFormat = MediaFormat.createVideoFormat(mimeType, w, h);
      outputFormat.setInteger(MediaFormat.KEY_PROFILE, actualProfile);
      state = CONFIGURED;
      return;
    }
    // Video decoder
    boolean surfaceMode = surface != null || detached;
    if (!nativeCodec) {
      if ((!detached && (surface == null || !surface.isValid())) || !caps.isFormatSupported(format))
        throw new IllegalArgumentException("Expected clear video and a valid output surface");
      width = requireInt(format, MediaFormat.KEY_WIDTH);
      height = requireInt(format, MediaFormat.KEY_HEIGHT);
      if (width <= 0 || height <= 0 || (long) width * height > 4096 * 2160)
        throw new IllegalArgumentException("Video size");
      colorFormat = MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface;
      usesInputSurface = false;
      detachedSurface = detached;
      inputFormat = copyFormat(format);
      inputBufSize = Math.max(65536, Math.min(2 << 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 262144)));
      outputFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_RAW, width, height);
      this.surface = ImageWriter.producer(surface);
      state = CONFIGURED;
      return;
    }
    if ((surface != null && !surface.isValid()) || !caps.isFormatSupported(format))
      throw new IllegalArgumentException("Unsupported video decoder format or invalid surface");
    int w = requireInt(format, MediaFormat.KEY_WIDTH);
    int h = requireInt(format, MediaFormat.KEY_HEIGHT);
    int color = surfaceMode
        ? MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
        : MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Planar;
    MediaFormat inFmt = copyFormat(format);
    open(inFmt, mimeType, false, color);
    width = w;
    height = h;
    colorFormat = color;
    usesInputSurface = false;
    detachedSurface = detached;
    inputFormat = inFmt;
    inputBufSize = Math.max(65536, Math.min(2 << 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 262144)));
    outputFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_RAW, w, h);
    outputFormat.setInteger(MediaFormat.KEY_COLOR_FORMAT, color);
    if (!surfaceMode) {
      outputFormat.setInteger(MediaFormat.KEY_STRIDE, w);
      outputFormat.setInteger(MediaFormat.KEY_SLICE_HEIGHT, h);
    }
    this.surface = ImageWriter.producer(surface);
    state = CONFIGURED;
  }

  public void start() {
    boolean restart;
    synchronized (pumpLock) {
      restart = state == EXECUTING && asyncFlushed;
      if (restart) asyncFlushed = false;
      else requireState(CONFIGURED);
    }
    if (restart) {
      schedulePump();
      return;
    }
    state = EXECUTING;
    asyncFlushed = false;
    formatChanged = true;
    clearBuffers();
    if (nativeCodec) callbackTarget(callbackHandler);
    if (!nativeCodec) {
      groups.clear();
      group = null;
      samples = 0;
      end = null;
    }
    schedulePump();
  }

  private void clearBuffers() {
    synchronized (pumpLock) {
      generation++;
      pending.clear();
      for (int i = 0; i < INPUT_COUNT; i++) owned[i] = false;
      for (int i = 0; i < OUTPUT_COUNT; i++) leased[i] = null;
      eos = false;
      pumpScheduled = false;
      pumpAgain = false;
    }
  }

  public void flush() {
    boolean resume = false;
    try {
      // Serialize replacement with the pump's nonblocking reads and buffer reservations.
      // The pump releases this lock before calling the app, which can itself flush or restart.
      synchronized (pumpLock) {
        if (state != FLUSH_FAILED) requireState(EXECUTING);
        boolean paused = asyncFlushed;
        asyncFlushed = callback != null;
        if (nativeCodec) {
          try {
            open(inputFormat, mimeType, encoder, colorFormat);
          } catch (RuntimeException failed) {
            if (hasSession()) {
              // Validation failed before the old session closed. Keep its leases and callbacks.
              asyncFlushed = paused;
              resume = !paused;
            } else {
              // Keep the configuration for a retry, but never lend buffers to a dead session.
              state = FLUSH_FAILED;
              clearBuffers();
            }
            throw failed;
          }
        }
        state = EXECUTING;
        clearBuffers();
        if (nativeCodec) {
          for (int i = 0; i < queuedConfigs.size(); i++) submit(queuedConfigs.get(i), 0L, BUFFER_FLAG_CODEC_CONFIG);
        } else {
          end = null;
          groups.clear();
          group = null;
          samples = 0;
        }
      }
    } finally {
      if (resume) schedulePump();
    }
  }

  public void stop() { if (state != FLUSH_FAILED) requireState(EXECUTING); reset(); }

  public void reset() { teardown(false); }
  public void release() { teardown(true); }

  private void teardown(boolean releasing) {
    // A release racing a reset waits for it. Keep pumpLock free while detaching the surface.
    synchronized (teardownLock) {
      synchronized (pumpLock) {
        if (state == RELEASED && releasing) return;
        if (state == RELEASED || state == RESETTING) throw new IllegalStateException();
        state = RESETTING;
        clearBuffers();
      }
      try {
        if (nativeCodec) dispose();
        else {
          end = null;
          groups.clear();
          group = null;
          samples = 0;
        }
      } finally {
        for (int i = 0; i < INPUT_COUNT; i++) inputBuffers[i] = null;
        queuedConfigs.clear();
        inputFormat = outputFormat = null;
        surface = inputSurf = null;
        usesInputSurface = false;
        detachedSurface = false;
        asyncFlushed = false;
        formatChanged = false;
        if (releasing) {
          callback = null;
          callbackHandler = null;
          renderedListener = null;
          renderedHandler = null;
        }
        state = releasing ? RELEASED : UNINITIALIZED;
      }
    }
  }

  public MediaFormat getInputFormat() {
    if (inputFormat == null) throw new IllegalStateException();
    return copyFormat(inputFormat);
  }

  public MediaFormat getOutputFormat() {
    if (outputFormat == null) throw new IllegalStateException();
    return copyFormat(outputFormat);
  }

  public MediaFormat getOutputFormat(int index) { output(index); return getOutputFormat(); }

  private boolean hasInputRoom() {
    if (eos || usesInputSurface) return false;
    if (nativeCodec) return room();
    return groups.isEmpty() && pending.isEmpty();
  }

  public int dequeueInputBuffer(long timeoutUs) {
    requireState(EXECUTING);
    if (callback != null || usesInputSurface) throw new IllegalStateException("Input buffers unavailable");
    if (hasInputRoom()) {
      for (int i = 0; i < INPUT_COUNT; i++) {
        if (!owned[i]) {
          owned[i] = true;
          if (inputBuffers[i] != null) inputBuffers[i].clear();
          return i;
        }
      }
    }
    return INFO_TRY_AGAIN_LATER;
  }

  private ByteBuffer input(int index) {
    if (inputBuffers[index] == null) inputBuffers[index] = ByteBuffer.allocate(inputBufSize).order(ByteOrder.LITTLE_ENDIAN);
    return inputBuffers[index];
  }

  public ByteBuffer getInputBuffer(int index) {
    requireState(EXECUTING);
    if (usesInputSurface || index < 0 || index >= INPUT_COUNT || !owned[index])
      throw new IllegalStateException("Input not dequeued");
    return input(index);
  }

  public Image getInputImage(int index) {
    ByteBuffer buf = getInputBuffer(index);
    if (!encoder || !mimeType.startsWith("video/") || usesInputSurface) return null;
    return new YuvImage(buf, width, height, colorFormat == MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Planar, 0L);
  }

  @Deprecated public ByteBuffer[] getInputBuffers() {
    requireState(EXECUTING);
    if (usesInputSurface) throw new IllegalStateException("Input buffers unavailable");
    for (int i = 0; i < INPUT_COUNT; i++) input(i);
    return inputBuffers.clone();
  }

  private void append(ByteBuffer source) {
    if (source == null) return;
    int size = source.remaining();
    if (size > (32 << 20) - group.size()) throw new IllegalStateException("Video input too large");
    byte[] bytes = new byte[size];
    source.duplicate().get(bytes);
    group.write(bytes, 0, size);
  }

  private void drain() {
    if (samples == 0) return;
    java.util.Arrays.sort(timestamps, 0, samples);
    groups.add(new Group(group.toByteArray(), java.util.Arrays.copyOf(timestamps, samples)));
    samples = 0;
    group = null;
  }

  public void queueInputBuffer(int index, int offset, int size, long presentationTimeUs, int flags) {
    ByteBuffer in = getInputBuffer(index).duplicate();
    if (eos) throw new IllegalStateException("End of stream");
    if (offset < 0 || size < 0 || offset > in.capacity() - size ||
        (flags & ~(BUFFER_FLAG_KEY_FRAME | BUFFER_FLAG_CODEC_CONFIG | BUFFER_FLAG_END_OF_STREAM)) != 0)
      throw new IllegalArgumentException("Invalid sample range or flags");
    if (nativeCodec) {
      byte[] data = new byte[size];
      if (size > 0) {
        in.clear();
        in.position(offset);
        in.limit(offset + size);
        in.get(data);
      }
      boolean audioDecoder = !encoder && mimeType.startsWith("audio/");
      int prevRate = audioDecoder ? sampleRate() : 0;
      int prevChannels = audioDecoder ? channelCount() : 0;
      submit(data, presentationTimeUs, flags);
      if ((flags & BUFFER_FLAG_CODEC_CONFIG) != 0 && size > 0) {
        // Each AAC AudioSpecificConfig replaces the previous one, including on flush.
        if (audioDecoder && MediaFormat.MIMETYPE_AUDIO_AAC.equals(mimeType)) queuedConfigs.clear();
        queuedConfigs.add(data.clone());
      }
      // HE-AAC can first signal SBR or parametric stereo in a media packet.
      if (audioDecoder) {
        int nextRate = sampleRate(), nextChannels = channelCount();
        if (nextRate != prevRate || nextChannels != prevChannels) {
          outputFormat.setInteger(MediaFormat.KEY_SAMPLE_RATE, nextRate);
          outputFormat.setInteger(MediaFormat.KEY_CHANNEL_COUNT, nextChannels);
          formatChanged = true;
        }
      }
      if ((flags & BUFFER_FLAG_END_OF_STREAM) != 0) eos = true;
      owned[index] = false;
      schedulePump();
      return;
    }
    if ((flags & BUFFER_FLAG_KEY_FRAME) != 0) drain();
    if (size > 0) {
      if (group == null) {
        group = new ByteArrayOutputStream();
        append(inputFormat.getByteBuffer("csd-0"));
        append(inputFormat.getByteBuffer("csd-1"));
      }
      if ((flags & BUFFER_FLAG_CODEC_CONFIG) == 0) {
        if (samples >= timestamps.length)
          throw new IllegalStateException("Too many pictures in a group");
        timestamps[samples++] = presentationTimeUs;
      }
      in.clear();
      in.position(offset);
      in.limit(offset + size);
      append(in);
    }
    if ((flags & BUFFER_FLAG_END_OF_STREAM) != 0) {
      drain();
      end = new OutputFrame(presentationTimeUs, BUFFER_FLAG_END_OF_STREAM, null, null);
      eos = true;
    }
    owned[index] = false;
    schedulePump();
  }

  private void pullNative(long timeoutUs) {
    long[] meta = new long[2];
    Object payload = receive(meta, usesInputSurface ? timeoutUs : 0L);
    if (payload == null) return;
    if (payload instanceof byte[]) pending.add(new OutputFrame(meta[0], (int) meta[1], (byte[]) payload, null));
    else pending.add(new OutputFrame(meta[0], (int) meta[1], null, (int[]) payload));
  }

  private boolean formatReady() {
    if (!nativeCodec || !encoder) return true;
    return config(0) != null || !pending.isEmpty();
  }

  private void syncOutputFormat() {
    if (!nativeCodec) return;
    if (encoder) {
      for (int i = 0; i < 2; i++) {
        byte[] csd = config(i);
        if (csd != null) outputFormat.setByteBuffer("csd-" + i, ByteBuffer.wrap(csd));
      }
    } else if (mimeType.startsWith("audio/")) {
      outputFormat.setInteger(MediaFormat.KEY_SAMPLE_RATE, sampleRate());
      outputFormat.setInteger(MediaFormat.KEY_CHANNEL_COUNT, channelCount());
    }
  }

  public int dequeueOutputBuffer(BufferInfo info, long timeoutUs) {
    requireState(EXECUTING);
    if (callback != null) throw new IllegalStateException("Asynchronous mode");
    if (nativeCodec && pending.isEmpty()) pullNative(timeoutUs);
    if (formatChanged && formatReady()) {
      syncOutputFormat();
      formatChanged = false;
      return INFO_OUTPUT_FORMAT_CHANGED;
    }
    for (int i = 0; i < OUTPUT_COUNT; i++) {
      if (leased[i] == null) {
        if (pending.isEmpty()) {
          if (nativeCodec) {
            pullNative(timeoutUs);
          } else {
            if (!groups.isEmpty()) {
              Group first = groups.element();
              first.read();
              if (first.next == first.times.length) groups.remove();
            }
            if (pending.isEmpty() && end != null) { pending.add(end); end = null; }
          }
        }
        if (pending.isEmpty()) break;
        if (formatChanged && formatReady()) {
          syncOutputFormat();
          formatChanged = false;
          return INFO_OUTPUT_FORMAT_CHANGED;
        }
        OutputFrame frame = leased[i] = pending.remove();
        int outSize = frame.bytes != null ? frame.bytes.length : (frame.pixels != null ? 1 : 0);
        info.set(0, outSize, frame.ptsUs, frame.flags);
        return i;
      }
    }
    return INFO_TRY_AGAIN_LATER;
  }

  private OutputFrame output(int index) {
    requireState(EXECUTING);
    if (index < 0 || index >= OUTPUT_COUNT || leased[index] == null)
      throw new IllegalStateException("Output not dequeued");
    return leased[index];
  }

  public ByteBuffer getOutputBuffer(int index) { return output(index).buffer; }

  public Image getOutputImage(int index) {
    OutputFrame frame = output(index);
    if (encoder || !mimeType.startsWith("video/") || surface != null || frame.buffer == null || frame.bytes.length == 0)
      return null;
    return new YuvImage(frame.buffer, width, height, true, frame.ptsUs * 1000L);
  }

  @Deprecated public ByteBuffer[] getOutputBuffers() {
    requireState(EXECUTING);
    ByteBuffer[] out = new ByteBuffer[OUTPUT_COUNT];
    for (int i = 0; i < OUTPUT_COUNT; i++) if (leased[i] != null) out[i] = leased[i].buffer;
    return out;
  }

  public void releaseOutputBuffer(int index, boolean render) {
    releaseOutputBuffer(index, render, null);
  }

  public void releaseOutputBuffer(int index, long renderTimestampNs) {
    releaseOutputBuffer(index, true, renderTimestampNs);
  }

  private void releaseOutputBuffer(int index, boolean render, Long timestampNs) {
    OutputFrame frame = output(index);
    leased[index] = null;
    if (render && frame.pixels != null && surface != null && surface.isValid()) {
      long surfaceTime = timestampNs == null ? frame.ptsUs * 1000L : timestampNs;
      if (renderFrame(surface, frame.pixels, width, height, inputFormat.getInteger(MediaFormat.KEY_ROTATION, 0), surfaceTime)) {
        OnFrameRenderedListener listener = renderedListener;
        if (listener != null) {
          long pts = frame.ptsUs;
          long renderTimestampNs = timestampNs == null ? System.nanoTime() : timestampNs;
          int turn = generation;
          Runnable notify = () -> {
            if (turn == generation && state == EXECUTING && listener == renderedListener)
              listener.onFrameRendered(this, pts, renderTimestampNs);
          };
          if (renderedHandler != null) renderedHandler.post(notify);
          else notify.run();
        }
      }
    }
    schedulePump();
  }

  void onNativeOutput() {
    schedulePump();
  }

  private void schedulePump() {
    int turn;
    Callback cb;
    Handler h;
    synchronized (pumpLock) {
      if (callback == null || state != EXECUTING || asyncFlushed) return;
      if (pumpScheduled) {
        pumpAgain = true;
        return;
      }
      pumpScheduled = true;
      turn = generation;
      cb = callback;
      h = callbackHandler;
    }
    postPump(turn, cb, h);
  }

  private void postPump(int turn, Callback cb, Handler h) {
    Runnable task = () -> pump(turn, cb);
    if (h != null) h.post(task);
    else task.run();
  }

  private boolean pumping(int turn, Callback cb) {
    // A reservation made just before a failed flush still belongs to this callback.
    synchronized (pumpLock) {
      return turn == generation && state == EXECUTING && !asyncFlushed && callback == cb;
    }
  }

  private void pump(int turn, Callback cb) {
    try {
      MediaFormat changed = null;
      synchronized (pumpLock) {
        if (!pumping(turn, cb)) return;
        while (nativeCodec && pending.size() < OUTPUT_COUNT) {
          int before = pending.size();
          pullNative(0L);
          if (pending.size() == before) break;
        }
        if (!nativeCodec && pending.isEmpty()) {
          if (!groups.isEmpty()) {
            Group first = groups.element();
            first.read();
            if (first.next == first.times.length) groups.remove();
          }
          if (pending.isEmpty() && end != null) { pending.add(end); end = null; }
        }
        if (formatChanged && formatReady()) {
          syncOutputFormat();
          changed = getOutputFormat();
        }
      }
      if (changed != null) {
        synchronized (pumpLock) {
          // A flush may have superseded this pump. Leave the event for the restarted decoder.
          if (!pumping(turn, cb)) return;
          formatChanged = false;
        }
        cb.onOutputFormatChanged(this, changed);
      }
      for (int i = 0; i < OUTPUT_COUNT; i++) {
        BufferInfo outInfo;
        synchronized (pumpLock) {
          if (!pumping(turn, cb)) return;
          if (pending.isEmpty()) break;
          if (leased[i] != null) continue;
          OutputFrame frame = leased[i] = pending.remove();
          outInfo = new BufferInfo();
          int outSize = frame.bytes != null ? frame.bytes.length : (frame.pixels != null ? 1 : 0);
          outInfo.set(0, outSize, frame.ptsUs, frame.flags);
        }
        if (!pumping(turn, cb)) return;
        cb.onOutputBufferAvailable(this, i, outInfo);
      }
      for (int i = 0; i < INPUT_COUNT; i++) {
        synchronized (pumpLock) {
          if (!pumping(turn, cb) || !hasInputRoom()) return;
          if (owned[i]) continue;
          owned[i] = true;
          if (inputBuffers[i] != null) inputBuffers[i].clear();
        }
        if (!pumping(turn, cb)) return;
        cb.onInputBufferAvailable(this, i);
      }
    } catch (RuntimeException e) {
      if (pumping(turn, cb)) {
        cb.onError(this, e instanceof CodecException ? (CodecException) e : new CodecException(-1, 0, e.getMessage()));
      }
    } finally {
      boolean again = false;
      Handler h = null;
      synchronized (pumpLock) {
        // An old callback may return after a new start has already posted its own pump.
        if (turn == generation) {
          again = pumpAgain && pumping(turn, cb);
          pumpAgain = false;
          pumpScheduled = again;
          h = callbackHandler;
        }
      }
      if (again) postPump(turn, cb, h);
    }
  }

  private static final class YuvImage extends Image {
    private final int width, height;
    private final Plane[] planes;
    private long timestamp;
    private int dataSpace;
    private Rect crop;
    private boolean open = true;

    YuvImage(ByteBuffer backing, int width, int height, boolean planar, long timestamp) {
      this.width = width;
      this.height = height;
      this.timestamp = timestamp;
      int ySize = width * height;
      int cw = (width + 1) / 2, ch = (height + 1) / 2;
      if (planar) {
        int cSize = cw * ch;
        planes = new Plane[]{
            plane(slice(backing, 0, ySize), width, 1),
            plane(slice(backing, ySize, cSize), cw, 1),
            plane(slice(backing, ySize + cSize, cSize), cw, 1)
        };
      } else {
        int uvSize = width * ch;
        planes = new Plane[]{
            plane(slice(backing, 0, ySize), width, 1),
            plane(slice(backing, ySize, Math.max(0, uvSize - 1)), width, 2),
            plane(slice(backing, ySize + 1, Math.max(0, uvSize - 1)), width, 2)
        };
      }
    }

    private static ByteBuffer slice(ByteBuffer backing, int offset, int length) {
      ByteBuffer dup = backing.duplicate();
      dup.clear();
      dup.position(offset);
      dup.limit(offset + length);
      return dup.slice();
    }

    private Plane plane(ByteBuffer buf, int rowStride, int pixelStride) {
      return new Plane() {
        @Override public int getRowStride() { live(); return rowStride; }
        @Override public int getPixelStride() { live(); return pixelStride; }
        @Override public ByteBuffer getBuffer() { live(); return buf; }
      };
    }

    private void live() { if (!open) throw new IllegalStateException("Image is already closed"); }
    @Override public int getFormat() { live(); return ImageFormat.YUV_420_888; }
    @Override public int getWidth() { live(); return width; }
    @Override public int getHeight() { live(); return height; }
    @Override public long getTimestamp() { live(); return timestamp; }
    @Override public void setTimestamp(long ts) { live(); timestamp = ts; }
    @Override public int getDataSpace() { live(); return dataSpace; }
    @Override public void setDataSpace(int ds) { live(); dataSpace = ds; }
    @Override public Rect getCropRect() { live(); return crop == null ? new Rect(0, 0, width, height) : new Rect(crop); }
    @Override public void setCropRect(Rect r) {
      live();
      if (r != null) {
        r = new Rect(r);
        if (!r.intersect(0, 0, width, height)) r.setEmpty();
      }
      crop = r;
    }
    @Override public Plane[] getPlanes() { live(); return planes; }
    @Override public void close() { open = false; }
  }

  public static final class BufferInfo {
    public int offset, size, flags;
    public long presentationTimeUs;
    public void set(int newOffset, int newSize, long newTimeUs, int newFlags) { offset = newOffset; size = newSize; presentationTimeUs = newTimeUs; flags = newFlags; }
  }

  public static final class CryptoInfo {
    private static final Pattern NONE = new Pattern(0, 0);
    public int numSubSamples, mode;
    public int[] numBytesOfClearData, numBytesOfEncryptedData;
    public byte[] key, iv;
    private Pattern pattern = NONE;
    public void set(int newNumSubSamples, int[] newNumBytesOfClearData, int[] newNumBytesOfEncryptedData, byte[] newKey, byte[] newIV, int newMode) {
      numSubSamples = newNumSubSamples;
      numBytesOfClearData = newNumBytesOfClearData;
      numBytesOfEncryptedData = newNumBytesOfEncryptedData;
      key = newKey;
      iv = newIV;
      mode = newMode;
      pattern = NONE;
    }
    public Pattern getPattern() { return new Pattern(pattern.getEncryptBlocks(), pattern.getSkipBlocks()); }
    public void setPattern(Pattern newPattern) { pattern = newPattern == null ? NONE : newPattern; }
    @Override public String toString() { return numSubSamples + " subsamples, key " + java.util.Arrays.toString(key) + ", iv " + java.util.Arrays.toString(iv); }

    public static final class Pattern {
      private int encrypt, skip;
      public Pattern(int blocksToEncrypt, int blocksToSkip) { set(blocksToEncrypt, blocksToSkip); }
      public void set(int blocksToEncrypt, int blocksToSkip) { encrypt = blocksToEncrypt; skip = blocksToSkip; }
      public int getEncryptBlocks() { return encrypt; }
      public int getSkipBlocks() { return skip; }
    }
  }

  public static final class CodecException extends IllegalStateException {
    public static final int ERROR_INSUFFICIENT_RESOURCE = 1100, ERROR_RECLAIMED = 1101;
    private final int error, action;
    CodecException(int errorCode, int actionCode, String detail) { super(detail); error = errorCode; action = actionCode; }
    public boolean isTransient() { return action == 1; }
    public boolean isRecoverable() { return action == 2; }
    public int getErrorCode() { return error; }
    public String getDiagnosticInfo() { return "android.media.MediaCodec.error_" + (error < 0 ? "neg_" : "") + Math.abs(error); }
  }

  public static final class CryptoException extends RuntimeException {
    public static final int ERROR_FRAME_TOO_LARGE = 8, ERROR_INSUFFICIENT_OUTPUT_PROTECTION = 4, ERROR_INSUFFICIENT_SECURITY = 7, ERROR_KEY_EXPIRED = 2,
        ERROR_LOST_STATE = 9, ERROR_NO_KEY = 1, ERROR_RESOURCE_BUSY = 3, ERROR_SESSION_NOT_OPENED = 5, ERROR_UNSUPPORTED_OPERATION = 6;
    private final int error;
    public CryptoException(int errorCode, String detailMessage) { super(detailMessage); error = errorCode; }
    public int getErrorCode() { return error; }
  }

  public static final class IncompatibleWithBlockModelException extends RuntimeException { IncompatibleWithBlockModelException() {} }
  public static final class InvalidBufferFlagsException extends RuntimeException { InvalidBufferFlagsException(String message) { super(message); } }

  public abstract static class Callback {
    public abstract void onInputBufferAvailable(MediaCodec codec, int index);
    public abstract void onOutputBufferAvailable(MediaCodec codec, int index, BufferInfo info);
    public abstract void onError(MediaCodec codec, CodecException e);
    public abstract void onOutputFormatChanged(MediaCodec codec, MediaFormat format);
    public void onCryptoError(MediaCodec codec, CryptoException e) { throw new IllegalStateException("Client must override onCryptoError when the codec is configured with CONFIGURE_FLAG_USE_CRYPTO_ASYNC.", e); }
    public void onMetricsFlushed(MediaCodec codec, android.os.PersistableBundle metrics) {}
    public void onLargeFrameOutputBufferAvailable(MediaCodec codec, int index, java.util.ArrayDeque<BufferInfo> infos) { throw new IllegalStateException("Client must override onLargeFrameOutputBufferAvailable when the codec is configured to operate with large audio frames"); }
  }

  public interface OnFrameRenderedListener { void onFrameRendered(MediaCodec codec, long presentationTimeUs, long nanoTime); }
  public interface OnFirstTunnelFrameReadyListener { void onFirstTunnelFrameReady(MediaCodec codec); }

  /** Memory that codecs share with the app. */
  public static final class LinearBlock {
    private ByteBuffer buffer;
    private LinearBlock(int capacity) { buffer = ByteBuffer.allocateDirect(capacity); }
    public static LinearBlock obtain(int capacity, String[] codecNames) { return new LinearBlock(capacity); }
    public static boolean isCodecCopyFreeCompatible(String[] codecNames) { if (codecNames.length > 0) throw new IllegalArgumentException("unrecognized codec name: " + codecNames[0]); return true; }
    public ByteBuffer map() { if (buffer == null) throw new IllegalStateException(); return buffer; }
    public boolean isMappable() { if (buffer == null) throw new IllegalStateException(); return true; }
    public void recycle() { if (buffer == null) throw new IllegalStateException(); buffer = null; }
  }
}
