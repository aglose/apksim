package android.media;

import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;
import java.util.Objects;

/** Synchronous Surface decoder for bounded, closed groups of H.264 and HEVC samples. */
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

  private static final int UNINITIALIZED = 0, CONFIGURED = 1, EXECUTING = 2, RELEASED = 3;
  private static final int BUFFER_COUNT = 4;

  static native boolean available();
  private static native int[][] decode(boolean hevc, byte[] bytes, int width, int height, int start, int count);
  private static final class OutputFrame {
    final long ptsUs;
    final int[] pixels;
    OutputFrame(long ptsUs, int[] pixels) { this.ptsUs = ptsUs; this.pixels = pixels; }
  }

  private final String codecName, mimeType;
  private int state, width, height, inputBufSize;
  private MediaFormat inputFormat, outputFormat;
  private Surface surface;
  private final ByteBuffer[] inputBuffers = new ByteBuffer[BUFFER_COUNT];
  private final boolean[] owned = new boolean[BUFFER_COUNT];
  private final OutputFrame[] leased = new OutputFrame[BUFFER_COUNT];
  // Keep completed groups compressed until the consumer asks for a picture. A 1080p
  // stream can easily have hundreds of MiB of pixels between two key frames.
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
      for (int[] pixels : frames) pending.add(new OutputFrame(times[next++], pixels));
    }
  }
  private final ArrayDeque<Group> groups = new ArrayDeque<>();
  private final ArrayDeque<OutputFrame> pending = new ArrayDeque<>();
  private OutputFrame end;
  private int generation;
  private final long[] timestamps = new long[512];
  private int samples;
  private ByteArrayOutputStream group;
  private boolean formatChanged, eos;
  private OnFrameRenderedListener renderedListener;
  private Handler renderedHandler;

  private MediaCodec(String codecName, String mimeType) {
    this.codecName = codecName;
    this.mimeType = mimeType;
  }

  static String defaultName(String mime) {
    if ("video/avc".equalsIgnoreCase(mime)) return "c2.apksim.avc.decoder";
    if ("video/hevc".equalsIgnoreCase(mime)) return "c2.apksim.hevc.decoder";
    return null;
  }

  private static IllegalArgumentException none(String name) {
    return new IllegalArgumentException("Failed to initialize " + name + ", error 0xfffffffe (NAME_NOT_FOUND)");
  }

  public static MediaCodec createDecoderByType(String type) throws IOException {
    String name = defaultName(type);
    if (name == null || !available()) throw none(type);
    return new MediaCodec(name, type.toLowerCase(java.util.Locale.ROOT));
  }
  public static MediaCodec createEncoderByType(String type) throws IOException { throw none(type); }
  public static MediaCodec createByCodecName(String name) throws IOException {
    for (String mime : new String[]{"video/avc", "video/hevc"})
      if (defaultName(mime).equals(name)) return createDecoderByType(mime);
    throw none(name);
  }
  public static Surface createPersistentInputSurface() { throw new IllegalStateException("this device has no encoder for a surface"); }

  private void requireState(int expected) {
    if (state != expected) throw new IllegalStateException("MediaCodec in wrong state " + state);
  }

  public String getName() { return codecName; }
  public String getCanonicalName() { return codecName; }
  public MediaCodecInfo getCodecInfo() { return new MediaCodecInfo(mimeType); }

  public void setCallback(Callback cb) { setCallback(cb, null); }
  public void setCallback(Callback cb, Handler handler) {
    if (state == RELEASED || state == EXECUTING) throw new IllegalStateException();
    if (cb != null) throw new UnsupportedOperationException("asynchronous decoding");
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
    if (state != EXECUTING) throw new IllegalStateException();
    this.surface = Objects.requireNonNull(surface);
  }

  public void configure(MediaFormat format, Surface surface, MediaCrypto crypto, int flags) {
    requireState(UNINITIALIZED);
    if (flags != 0 || crypto != null || surface == null || !surface.isValid()
        || !getCodecInfo().getCapabilitiesForType(mimeType).isFormatSupported(format))
      throw new IllegalArgumentException("Expected clear video and a valid output surface");
    width = format.getInteger(MediaFormat.KEY_WIDTH);
    height = format.getInteger(MediaFormat.KEY_HEIGHT);
    if (width <= 0 || height <= 0 || (long) width * height > 4096 * 2160) throw new IllegalArgumentException("Video size");
    inputFormat = new MediaFormat(format);
    inputBufSize = Math.max(65536, Math.min(2 << 20, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 262144)));
    outputFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_RAW, width, height);
    this.surface = surface;
    state = CONFIGURED;
  }

  public void start() {
    requireState(CONFIGURED);
    state = EXECUTING;
    formatChanged = true;
    flush();
  }

  public void flush() {
    requireState(EXECUTING);
    generation++;
    end = null;
    groups.clear();
    pending.clear();
    for (int i = 0; i < BUFFER_COUNT; i++) {
      owned[i] = false;
      leased[i] = null;
    }
    group = null;
    samples = 0;
    eos = false;
  }

  public void stop() { requireState(EXECUTING); reset(); }

  public void reset() {
    if (state == RELEASED) throw new IllegalStateException();
    if (state == EXECUTING) flush();
    for (int i = 0; i < BUFFER_COUNT; i++) inputBuffers[i] = null;
    inputFormat = outputFormat = null;
    surface = null;
    state = UNINITIALIZED;
  }

  public void release() {
    if (state == RELEASED) return;
    reset();
    renderedListener = null;
    renderedHandler = null;
    state = RELEASED;
  }

  public MediaFormat getInputFormat() {
    if (inputFormat == null) throw new IllegalStateException();
    return new MediaFormat(inputFormat);
  }

  public MediaFormat getOutputFormat() {
    if (outputFormat == null) throw new IllegalStateException();
    return new MediaFormat(outputFormat);
  }

  public MediaFormat getOutputFormat(int index) { output(index); return getOutputFormat(); }

  public int dequeueInputBuffer(long timeoutUs) {
    requireState(EXECUTING);
    if (!eos && groups.isEmpty() && pending.isEmpty()) for (int i = 0; i < BUFFER_COUNT; i++) if (!owned[i]) {
      owned[i] = true;
      if (inputBuffers[i] != null) inputBuffers[i].clear();
      return i;
    }
    return INFO_TRY_AGAIN_LATER;
  }

  private ByteBuffer input(int index) {
    if (inputBuffers[index] == null) inputBuffers[index] = ByteBuffer.allocate(inputBufSize);
    return inputBuffers[index];
  }

  public ByteBuffer getInputBuffer(int index) {
    requireState(EXECUTING);
    if (index < 0 || index >= BUFFER_COUNT || !owned[index]) throw new IllegalStateException("Input not dequeued");
    return input(index);
  }

  @Deprecated public ByteBuffer[] getInputBuffers() {
    requireState(EXECUTING);
    for (int i = 0; i < BUFFER_COUNT; i++) input(i);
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
    // Access units arrive in decode order. FFmpeg emits pictures in presentation order.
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
      end = new OutputFrame(presentationTimeUs, null);
      eos = true;
    }
    owned[index] = false;
  }

  public int dequeueOutputBuffer(BufferInfo info, long timeoutUs) {
    requireState(EXECUTING);
    if (formatChanged) { formatChanged = false; return INFO_OUTPUT_FORMAT_CHANGED; }
    for (int i = 0; i < BUFFER_COUNT; i++) if (leased[i] == null) {
      if (pending.isEmpty() && !groups.isEmpty()) {
        Group first = groups.element();
        first.read();
        if (first.next == first.times.length) groups.remove();
      }
      if (pending.isEmpty() && end != null) { pending.add(end); end = null; }
      if (pending.isEmpty()) break;
      OutputFrame frame = leased[i] = pending.remove();
      info.set(0, frame.pixels == null ? 0 : 1, frame.ptsUs, frame.pixels == null ? BUFFER_FLAG_END_OF_STREAM : 0);
      return i;
    }
    return INFO_TRY_AGAIN_LATER;
  }

  private OutputFrame output(int index) {
    requireState(EXECUTING);
    if (index < 0 || index >= BUFFER_COUNT || leased[index] == null) throw new IllegalStateException("Output not dequeued");
    return leased[index];
  }

  public ByteBuffer getOutputBuffer(int index) { output(index); return null; }
  @Deprecated public ByteBuffer[] getOutputBuffers() { requireState(EXECUTING); return new ByteBuffer[BUFFER_COUNT]; }

  public void releaseOutputBuffer(int index, boolean render) {
    releaseOutputBuffer(index, render, null);
  }

  public void releaseOutputBuffer(int index, long renderTimestampNs) {
    releaseOutputBuffer(index, true, renderTimestampNs);
  }

  private void releaseOutputBuffer(int index, boolean render, Long timestampNs) {
    OutputFrame frame = output(index);
    leased[index] = null;
    if (!render || frame.pixels == null || !surface.isValid()) return;
    // The boolean overload queues the sample's presentation time, even when rendering immediately.
    long surfaceTime = timestampNs == null ? frame.ptsUs * 1000L : timestampNs;
    if (!MediaPlayer.postFrame(surface, frame.pixels, width, height, surfaceTime)) return;
    OnFrameRenderedListener listener = renderedListener;
    if (listener == null) return;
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
