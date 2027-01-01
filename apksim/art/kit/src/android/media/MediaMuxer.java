package android.media;

import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Locale;
import java.util.Objects;

/** MP4 and 3GP output into a seekable guest file. */
public final class MediaMuxer {
  public static final class OutputFormat {
    public static final int MUXER_OUTPUT_MPEG_4 = 0, MUXER_OUTPUT_WEBM = 1, MUXER_OUTPUT_3GPP = 2,
        MUXER_OUTPUT_HEIF = 3, MUXER_OUTPUT_OGG = 4;
    private OutputFormat() {}
  }

  private int tracks, rotation;
  private String location;
  private static final int CONFIG = 0, STARTED = 1, STOPPED = 2, RELEASED = 3;
  private int state;
  private native void open(FileDescriptor fd, int format) throws IOException;
  private native int track(String mime, int a, int b, byte[][] csd);
  private native void begin(int degrees, String location);
  private native void sample(int track, byte[] bytes, long time, int flags);
  private native void finish();
  private native void dispose();

  private static void check(int format) {
    if (format != OutputFormat.MUXER_OUTPUT_MPEG_4 && format != OutputFormat.MUXER_OUTPUT_3GPP)
      throw new IllegalArgumentException("Unsupported output format " + format);
  }
  public MediaMuxer(String path, int format) throws IOException {
    check(format);
    try (FileOutputStream file = new FileOutputStream(path)) { open(file.getFD(), format); }
  }
  public MediaMuxer(FileDescriptor fd, int format) throws IOException {
    check(format);
    open(Objects.requireNonNull(fd), format);
  }
  private void require(int wanted) {
    if (state != wanted) throw new IllegalStateException("Invalid muxer state " + state);
  }
  public synchronized void setOrientationHint(int degrees) {
    if (degrees != 0 && degrees != 90 && degrees != 180 && degrees != 270) throw new IllegalArgumentException();
    require(CONFIG);
    rotation = degrees;
  }
  public synchronized void setLocation(float latitude, float longitude) {
    if (!(Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180)) throw new IllegalArgumentException();
    require(CONFIG);
    location = String.format(Locale.US, "%+08.4f%+09.4f/", latitude, longitude);
  }
  public synchronized int addTrack(MediaFormat format) {
    require(CONFIG);
    String mime = format.getString(MediaFormat.KEY_MIME);
    if (mime == null) throw new IllegalArgumentException("Missing mime");
    boolean video = mime.startsWith("video/");
    int a = format.getInteger(video ? MediaFormat.KEY_WIDTH : MediaFormat.KEY_SAMPLE_RATE, 0);
    int b = format.getInteger(video ? MediaFormat.KEY_HEIGHT : MediaFormat.KEY_CHANNEL_COUNT, 0);
    ArrayList<byte[]> csd = new ArrayList<>();
    for (int i = 0; format.containsKey("csd-" + i); i++) {
      ByteBuffer buf = format.getByteBuffer("csd-" + i).duplicate();
      buf.position(0);
      byte[] data = new byte[buf.remaining()];
      buf.get(data);
      csd.add(data);
    }
    int index = track(mime, a, b, csd.toArray(new byte[0][]));
    tracks++;
    return index;
  }
  public synchronized void start() {
    require(CONFIG);
    if (tracks == 0) throw new IllegalStateException("No tracks");
    begin(rotation, location);
    state = STARTED;
  }
  public synchronized void writeSampleData(int index, ByteBuffer data, MediaCodec.BufferInfo info) {
    require(STARTED);
    if (index < 0 || index >= tracks || data == null || info == null || info.offset < 0 || info.size < 0 ||
        info.size > data.capacity() - info.offset) throw new IllegalArgumentException();
    ByteBuffer view = data.duplicate();
    view.clear();
    view.position(info.offset);
    byte[] bytes = new byte[info.size];
    view.get(bytes);
    sample(index, bytes, info.presentationTimeUs, info.flags);
  }
  public synchronized void stop() {
    require(STARTED);
    try { finish(); } finally { state = STOPPED; }
  }
  public synchronized void release() {
    if (state == RELEASED) return;
    try { if (state == STARTED) stop(); }
    finally { state = RELEASED; dispose(); }
  }
}
