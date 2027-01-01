package dev.apksim.video;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/**
 * H.264 encoding with the libx264 of the configured FFmpeg, one process for a whole stream. Pictures go in as I420 in
 * IVF, whose timestamps also say which are to be key frames. Packets come out as FLV tags, which carry their lengths:
 * each picture's packet is read before the next picture is written, so nothing is left to drain at the end.
 */
final class PipeAvc extends MacCodecs.Avc {
  private static final int SESSIONS = 8;
  private static final Semaphore SLOTS = new Semaphore(SESSIONS);
  private static final class Support { static final boolean AVAILABLE = probe(); }
  static boolean available() { return Support.AVAILABLE; }

  /** What outlives the codec object until the cleaner has run. It must not refer to the codec. */
  private static final class Child {
    private Process process;
    private boolean closed;
    private CompletableFuture<Void> released;

    synchronized Process start(ProcessBuilder builder) throws IOException {
      if (closed) throw new IOException("Encoder closed");
      return process = builder.start();
    }

    /** Ends the process. The session keeps its slot until the process is really gone. */
    synchronized void close() {
      if (closed) return;
      closed = true;
      if (process == null) SLOTS.release();
      else {
        process.destroyForcibly();
        released = process.onExit().thenRun(SLOTS::release);
      }
    }
  }

  private final Child child;
  private final int fps, profile;
  private final boolean constant;
  private int bitrate, wanted, frame;
  private Process process;
  private OutputStream in;
  private DataInputStream out;
  private byte[] sets, packed;

  /** Three pictures, the last one a key frame on request: that needs libx264, the expression and prompt output. */
  private static boolean probe() {
    try { if (!FrameReader.available()) return false; }
    catch (IllegalArgumentException invalidPath) { return false; }
    try (var encoder = new PipeAvc(64, 64, 500_000, 30, -1, 1, 19, false)) {
      byte[] picture = new byte[64 * 64 * 3 / 2];
      for (int i = 0; i < 3; i++) {
        if (i == 2) encoder.parameters(true, 0);
        encoder.input(picture, i * 33_333L, 0);
      }
      int[] flags = encoder.ready.stream().mapToInt(Packet::flags).toArray();
      return Arrays.equals(flags, new int[]{2, 1, 0, 1});
    } catch (IllegalArgumentException | IllegalStateException unsupported) { return false; }
  }

  PipeAvc(int w, int h, int bitrate, int fps, int interval, int profile, int color, boolean constant) {
    super(w, h, interval, color);
    this.fps = Math.max(1, Math.min(240, fps));
    this.profile = profile;
    this.constant = constant;
    this.bitrate = wanted = limit(bitrate);
    if (!SLOTS.tryAcquire()) throw new IllegalStateException("Too many H.264 encoders");
    Child c = child = new Child();
    own(1, ignored -> c.close());
  }

  private static int limit(int bitrate) { return Math.max(1000, Math.min(100_000_000, bitrate)); }

  @Override public boolean helper() { return true; }

  @Override public synchronized void close() {
    super.close();
    // A flush can reopen the last session at once. Give the process a moment to go.
    if (child.released != null) {
      try { child.released.get(1, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      catch (java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException late) {
        // Keep the slot occupied until the child exits.
      }
    }
  }

  private static boolean gone(Process p) {
    long until = System.nanoTime() + 1_000_000_000L;
    boolean interrupted = false;
    try {
      for (;;) {
        // An app may have interrupted this thread for a reason of its own.
        try { return p.waitFor(until - System.nanoTime(), TimeUnit.NANOSECONDS); }
        catch (InterruptedException e) { interrupted = true; }
      }
    } finally { if (interrupted) Thread.currentThread().interrupt(); }
  }

  @Override public synchronized void parameters(boolean request, int bitrate) {
    if (handle == 0) throw new IllegalStateException();
    sync |= request;
    if (bitrate > 0) wanted = limit(bitrate);
  }

  private void start() throws IOException {
    // Its rate is fixed when it opens. The pictures have a steady rate here, whatever their times are, so the same
    // pictures give the same packets.
    String x264 = "keyint=infinite:scenecut=0:force-cfr=1:fps=" + fps + (constant ? ":ratetol=0.1" : "")
        + level() + (color == 0x7f000789 ? ":colorprim=bt709:transfer=bt709:colormatrix=bt709" : "");
    String name = switch (profile) { case 2 -> "main"; case 8 -> "high"; default -> "baseline"; };
    String exe = System.getenv("APKSIM_ART_FFMPEG");
    process = child.start(FrameReader.command(exe, "-nostdin", "-v", "error", "-xerror",
        "-protocol_whitelist", "pipe", "-max_alloc", "67108864", "-threads", "1",
        // Without these it reads ahead to guess at the stream before the first picture is encoded.
        "-probesize", "32", "-analyzeduration", "0", "-fpsprobesize", "0", "-f", "ivf", "-i", "pipe:0",
        "-an", "-sn", "-dn", "-filter_threads", "1", "-c:v", "libx264", "-threads", "1",
        "-preset", "superfast", "-tune", "zerolatency", "-profile:v", name, "-b:v", Integer.toString(bitrate),
        "-forced-idr", "1", "-x264-params", x264, "-enc_time_base", "1/1000", FrameReader.syncOption(exe), "passthrough",
        "-force_key_frames", "expr:mod(round(t*1000),2)", "-pix_fmt", "yuv420p",
        "-flush_packets", "1", "-flvflags", "no_duration_filesize", "-f", "flv", "pipe:1"));
    in = process.getOutputStream();
    out = new DataInputStream(new BufferedInputStream(process.getInputStream()));
    frame = 0;
    ByteBuffer header = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN);
    header.put(new byte[]{'D', 'K', 'I', 'F'}).putShort((short) 0).putShort((short) 32).put(new byte[]{'I', '4', '2', '0'});
    header.putShort((short) w).putShort((short) h).putInt(1000).putInt(1);
    in.write(header.array());
  }

  /** x264 chooses the level by the bit rate too. After a new rate it has to stay the one in csd-0. */
  private String level() {
    if (sets == null) return "";
    int constraints = sets[6], level = sets[7];
    return ":level=" + (level == 11 && (constraints & 16) != 0 ? "1b" : level);
  }

  private byte[] encode(byte[] i420, boolean key) {
    CompletableFuture<Void> timeout = new CompletableFuture<>();
    try {
      // A new bit rate needs a new process, which begins with a key frame: the last one set, at most twice in a second
      // of video, however often an app sets it.
      if (process != null && wanted != bitrate && frame >= Math.max(2, fps / 2)) {
        process.destroyForcibly();
        if (!gone(process)) throw new IOException("Encoder did not stop");
        process = null;
      }
      boolean first = process == null;
      if (first) {
        bitrate = wanted;
        start();
        key = true;
      }
      Process p = process;
      timeout.orTimeout(first ? 15 : 5, TimeUnit.SECONDS).exceptionally(e -> { p.destroyForcibly(); return null; });
      // Even times in ms, plus one for a key frame. FFmpeg counts from the first, which is a key frame by itself.
      ByteBuffer header = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN);
      header.putInt(i420.length).putLong(first ? 0 : 2L * frame + (key ? 1 : 0));
      in.write(header.array());
      in.write(i420);
      in.flush();
      if (first) {
        byte[] flv = new byte[13];
        out.readFully(flv);
        if (flv[0] != 'F' || flv[1] != 'L' || flv[2] != 'V' || flv[8] != 9) throw new IOException("Expected FLV");
      }
      byte[] unit = packet();
      if (key && unit[0] != 1) throw new IOException("No key frame");
      frame++;
      return unit;
    } catch (IOException e) {
      close();
      throw new IllegalStateException("H.264 encoding failed", e);
    } finally { timeout.complete(null); }
  }

  /** The next picture's packet as {@link H264Encoder} gives it: a key frame flag and Annex B, a key frame's sets first. */
  private byte[] packet() throws IOException {
    for (;;) {
      int type = out.readUnsignedByte(), size = out.readUnsignedShort() << 8 | out.readUnsignedByte();
      out.skipNBytes(7);
      byte[] data = out.readNBytes(size);
      if (data.length != size || out.readInt() != size + 11) throw new IOException("Truncated FLV tag");
      if (type == 18) continue; // onMetaData
      if (type != 9 || size < 5 || (data[0] & 15) != 7) throw new IOException("Unexpected FLV tag");
      if (data[1] == 0) sets(data);
      else if (data[1] == 1) return annexB(data);
      else throw new IOException("The encoder ended");
    }
  }

  /** The parameter sets, from an AVCDecoderConfigurationRecord. Every process of this session has to give the same. */
  private void sets(byte[] data) throws IOException {
    try {
      ByteBuffer b = ByteBuffer.wrap(data).position(5 + 4);
      if ((b.get() & 3) != 3 || (b.get() & 31) != 1) throw new IOException("Unexpected AVC configuration");
      ByteArrayOutputStream both = new ByteArrayOutputStream();
      for (int i = 0; i < 2; i++) {
        if (i == 1 && b.get() != 1) throw new IOException("Expected one PPS");
        byte[] set = new byte[b.getShort() & 0xffff];
        if (set.length < (i == 0 ? 4 : 1)) throw new IOException("Short AVC parameter set");
        b.get(set);
        both.write(START);
        both.write(set);
      }
      if (sets != null && !Arrays.equals(sets, both.toByteArray())) throw new IOException("The parameter sets changed");
      sets = both.toByteArray();
    } catch (java.nio.BufferUnderflowException e) { throw new IOException("Truncated AVC configuration", e); }
  }

  private static final byte[] START = {0, 0, 0, 1};

  private byte[] annexB(byte[] data) throws IOException {
    boolean key = (data[0] >> 4 & 15) == 1;
    if (key && sets == null) throw new IOException("No parameter sets");
    ByteArrayOutputStream unit = new ByteArrayOutputStream(data.length + 64);
    unit.write(key ? 1 : 0);
    if (key) unit.write(sets);
    int slices = 0;
    for (int at = 5; at < data.length; ) {
      int n = data.length - at < 4 ? -1 : ByteBuffer.wrap(data).getInt(at);
      at += 4;
      if (n < 1 || n > data.length - at) throw new IOException("Bad NAL unit length");
      int type = data[at] & 31;
      // Only the picture. Not the encoder's settings, which it puts before the first one.
      if (type == 1 || type == 5) {
        if ((type == 5) != key) throw new IOException("The key frame flag is wrong");
        unit.write(START);
        unit.write(data, at, n);
        slices++;
      }
      at += n;
    }
    if (slices == 0) throw new IOException("No picture");
    return unit.toByteArray();
  }

  @Override byte[] yuv(byte[] data, long time, boolean key) {
    if (color == 19) return encode(data, key);
    int y = w * h, c = y / 4;
    byte[] planes = packed == null ? packed = new byte[data.length] : packed;
    System.arraycopy(data, 0, planes, 0, y);
    for (int i = 0; i < c; i++) {
      planes[y + i] = data[y + 2 * i];
      planes[y + c + i] = data[y + 2 * i + 1];
    }
    return encode(planes, key);
  }

  /** BT.709 in limited range, as the SPS says. A chroma sample is the mean of four pixels. */
  @Override byte[] argb(int[] pixels, long time, boolean key) {
    int size = w * h;
    byte[] planes = packed == null ? packed = new byte[size * 3 / 2] : packed;
    for (int row = 0, u = size, v = size + size / 4; row < h; row += 2) {
      for (int x = 0, at = row * w; x < w; x += 2, at += 2) {
        int r = 0, g = 0, b = 0;
        for (int i = 0; i < 4; i++) {
          int p = at + (i & 1) + (i >> 1) * w, c = pixels[p], cr = c >> 16 & 255, cg = c >> 8 & 255, cb = c & 255;
          planes[p] = (byte) (16 + (11966 * cr + 40254 * cg + 4064 * cb + 32768 >> 16));
          r += cr;
          g += cg;
          b += cb;
        }
        planes[u++] = (byte) (128 + (-6596 * r - 22189 * g + 28784 * b + 131072 >> 18));
        planes[v++] = (byte) (128 + (28784 * r - 26145 * g - 2639 * b + 131072 >> 18));
      }
    }
    return encode(planes, key);
  }
}
