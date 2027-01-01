package dev.apksim.video;

import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.LineUnavailableException;
import javax.sound.sampled.SourceDataLine;
import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.IOException;
import java.lang.ref.Cleaner;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.Comparator;
import java.util.PriorityQueue;

/** Host-only sessions. A guest can supply samples, never a native address, library name or path. */
public abstract class MacCodecs implements AutoCloseable {
  private static final boolean VIDEO = MacLibrary.load("libvtdecoder.dylib"), AUDIO = MacLibrary.load("libsimaudio.dylib"),
      AVC = MacLibrary.load("libh264enc.dylib");
  private static final Cleaner CLEANER = Cleaner.create(r -> {
    Thread t = new Thread(r, "apksim-codec-cleaner");
    t.setDaemon(true);
    return t;
  });

  static boolean h264Library() { return AVC; }

  static int videoType(String mime) {
    return switch (mime) {
      case "video/avc" -> 0;
      case "video/hevc" -> 1;
      case "video/x-vnd.on2.vp9" -> 2;
      default -> -1;
    };
  }

  private static final class Support {
    static final boolean[] VIDEO_TYPES = {probeVideo(0), probeVideo(1), probeVideo(2)};
    static final boolean ENCODE = probeEncoder();
    static final boolean MP3 = probeAudio(1, false), AAC = probeAudio(0, false), OPUS = probeAudio(2, false), AAC_ENCODE = probeAudio(0, true);
    static boolean probeVideo(int type) {
      if (!VIDEO) return false;
      try {
        long h = VideoToolbox.nativeCreate(type);
        if (h != 0) VideoToolbox.nativeRelease(h);
        return h != 0;
      } catch (LinkageError missing) { return false; }
    }
    static boolean probeEncoder() {
      if (!AVC) return false;
      try (Avc encoder = new Avc(64, 64, 500000, 30, 1, 1, 19, false)) {
        encoder.input(new byte[64 * 64 * 3 / 2], 0, 0);
        return encoder.csd[0] != null && encoder.csd[1] != null;
      } catch (LinkageError | IllegalArgumentException | IllegalStateException missing) { return false; }
    }
    static boolean probeAudio(int codec, boolean encoder) {
      if (!AUDIO) return false;
      try (Audio audio = new Audio(codec, encoder, 48000, 1, 64000, false, null, 0)) {
        return audio.handle != 0;
      } catch (LinkageError | IllegalArgumentException missing) { return false; }
    }
  }

  public static boolean nativeAvcEncoder() { return Support.ENCODE; }

  public static boolean supported(String mime, boolean encoder) {
    if (mime.equals("audio/mp4a-latm")) return (encoder ? Support.AAC_ENCODE : Support.AAC) || PipeAac.available(encoder);
    if (mime.equals("audio/mpeg")) return !encoder && Support.MP3;
    if (mime.equals("audio/flac") || mime.equals("audio/raw")) return !encoder;
    if (mime.equals("audio/opus")) return !encoder && (Support.OPUS || PipeOpus.available());
    if (encoder) return mime.equals("video/avc") && (Support.ENCODE || PipeAvc.available());
    int type = videoType(mime);
    return type >= 0 && Support.VIDEO_TYPES[type];
  }

  /** Only the mixer thread touches this output, including disposal after the last write. */
  public static final class Speaker implements AutoCloseable {
    private long handle;
    private SourceDataLine line;
    private byte[] block;
    public Speaker(boolean audible) {
      if (!audible) return;
      if (AUDIO) {
        handle = SimAudio.nativeOutCreate(48000, 2, 2, 0);
        if (handle != 0) SimAudio.nativeOutPlay(handle, true);
      } else if (System.getProperty("os.name", "").startsWith("Windows")) {
        try {
          open(AudioSystem.getSourceDataLine(FORMAT));
        } catch (LineUnavailableException | RuntimeException | LinkageError unavailable) {
          close(); // No output device. Keep mixing for the app and the audio tap.
        }
      }
    }

    static final AudioFormat FORMAT = new AudioFormat(48000, 16, 2, true, false);

    void open(SourceDataLine output) throws LineUnavailableException {
      line = output;
      line.open(FORMAT, 4800 * 4); // room for the mixer's ten catch-up blocks
      line.start();
      block = new byte[480 * 4];
    }

    public void write(ByteBuffer pcm) {
      if (handle != 0 && pcm.isDirect()) SimAudio.nativeOutWrite(handle, pcm, 0, pcm.position(), false);
      if (line != null) try {
        // The guest clock must keep going even if the host falls behind or loses its device.
        int bytes = Math.min(Math.min(pcm.position(), block.length), line.available()) & ~3;
        if (bytes > 0) {
          pcm.get(0, block, 0, bytes);
          line.write(block, 0, bytes);
        }
      } catch (RuntimeException | LinkageError unavailable) { close(); }
    }
    @Override public void close() {
      if (handle != 0) SimAudio.nativeOutRelease(handle);
      handle = 0;
      if (line != null) {
        try { line.close(); } catch (RuntimeException | LinkageError ignored) {}
        line = null;
      }
    }
  }

  public record Packet(long time, int flags, byte[] bytes, int[] pixels) {}
  final ArrayDeque<Packet> ready = new ArrayDeque<>();
  final byte[][] csd = new byte[2][];
  long handle;
  private Cleaner.Cleanable cleanup;
  private boolean ended;
  public int rate, channels;

  void own(long h, java.util.function.LongConsumer dispose) {
    if (h == 0) throw new IllegalArgumentException("Codec could not open");
    handle = h;
    cleanup = CLEANER.register(this, () -> dispose.accept(h));
  }

  @Override public synchronized void close() {
    if (cleanup != null) cleanup.clean();
    handle = 0;
    ready.clear();
    notifyAll();
  }

  public synchronized byte[] config(int index) { return csd[index] == null ? null : csd[index].clone(); }
  public synchronized boolean room() { return !ended && ready.size() < 16; }
  public synchronized Packet poll() { return poll(0); }
  public synchronized Packet poll(long timeoutUs) {
    if (timeoutUs < 0) {
      while (ready.isEmpty() && handle != 0 && !ended) {
        try { wait(50); } catch (InterruptedException ex) { Thread.currentThread().interrupt(); break; }
      }
    } else if (ready.isEmpty() && timeoutUs > 0 && handle != 0 && !ended) {
      long ms = Math.min(timeoutUs / 1000, 50);
      int ns = timeoutUs < 1000 ? (int) (timeoutUs * 1000) : 0;
      try { wait(ms, ns); } catch (InterruptedException ex) { Thread.currentThread().interrupt(); }
    }
    Packet packet = ready.poll();
    notifyAll();
    return packet;
  }
  public synchronized void queue(byte[] data, long pts, int flags) {
    if (handle == 0 || ended) throw new IllegalStateException("Codec closed or drained");
    if (data.length > 0) input(data, pts, flags);
    if ((flags & 4) != 0) {
      finish();
      ready.add(new Packet(pts, 4, new byte[0], null));
      ended = true;
      notifyAll();
    }
  }
  abstract void input(byte[] data, long pts, int flags);
  void finish() {}
  /** Whether a process of its own does the work. There is a limit on those: close one before opening its replacement. */
  public boolean helper() { return false; }
  public void parameters(boolean sync, int bitrate) { throw new IllegalStateException(); }
  public void surface(BufferedImage image, long nanos) { throw new IllegalStateException(); }

  public static MacCodecs open(String mime, boolean encoder, int width, int height, int bitrate, int fps, int interval,
                               int profile, int color, int rate, int channels, boolean floats, byte[] config,
                               byte[] second, int skip, boolean constant) {
    if (!supported(mime, encoder)) throw new IllegalArgumentException("Codec unavailable");
    if (videoType(mime) < 0) {
      if (mime.equals("audio/flac")) return new Lossless(rate, channels, config);
      if (mime.equals("audio/raw")) return new Raw(rate, channels);
      if (rate < 8000 || rate > 96000 || channels < 1 || channels > 2) throw new IllegalArgumentException("Audio format");
      if (!encoder && mime.equals("audio/opus") && severalStreams(config)) throw new IllegalArgumentException("Opus of several streams");
      if (mime.equals("audio/opus") && !Support.OPUS) return new PipeOpus(channels, config, skip);
      if (mime.equals("audio/mp4a-latm") && !(encoder ? Support.AAC_ENCODE : Support.AAC))
        return new PipeAac(encoder, rate, channels, bitrate, floats, config, skip);
      return new Audio(mime.equals("audio/opus") ? 2 : mime.equals("audio/mpeg") ? 1 : 0, encoder, rate, channels, bitrate, floats, config, skip);
    }
    if (width < 1 || height < 1 || width > 4096 || height > 4096 || (long) width * height > 4096 * 2160)
      throw new IllegalArgumentException("Video size");
    if (encoder) {
      if (width < 16 || height < 16 || ((width | height) & 1) != 0) throw new IllegalArgumentException("4:2:0 size");
      return Support.ENCODE ? new Avc(width, height, bitrate, fps, interval, profile, color, constant)
          : new PipeAvc(width, height, bitrate, fps, interval, profile, color, constant);
    }
    return new Decoder(videoType(mime), width, height, color != 0x7f000789, config, second);
  }

  /** Whether an Opus header, after the marker Android may put before it, is of more than one stream or pair (Mp4.Track). */
  private static boolean severalStreams(byte[] config) {
    int at = config == null ? -1 : new String(config, java.nio.charset.StandardCharsets.ISO_8859_1).indexOf("OpusHead");
    return at >= 0 && config.length >= at + 19 && Mp4.Track.mapped(config, at + 18, config.length, config[at + 9] & 0xff);
  }

  /** PCM out as it came in, for an app that decodes whatever MediaExtractor gives. */
  private static final class Raw extends MacCodecs {
    Raw(int rate, int channels) {
      if (rate < 1 || rate > 655350 || channels < 1 || channels > 2) throw new IllegalArgumentException("Audio format");
      this.rate = rate;
      this.channels = channels;
      own(1, ignored -> {});
    }

    @Override void input(byte[] data, long pts, int flags) {
      if ((flags & 2) == 0) ready.add(new Packet(pts, 0, data, null));
    }
  }

  /** FLAC, in Java ({@link Flac}): a frame in, its samples out. */
  private static final class Lossless extends MacCodecs {
    private Flac flac;

    Lossless(int rate, int channels, byte[] config) {
      if (rate < 1 || rate > 655350 || channels < 1 || channels > 2) throw new IllegalArgumentException("Audio format");
      this.rate = rate;
      this.channels = channels;
      if (config != null) config(config);
      own(1, ignored -> {});
    }

    private void config(byte[] header) {
      Flac next = Flac.codec(header);
      if (next == null || next.channels > 2) throw new IllegalArgumentException("Unsupported FLAC configuration");
      flac = next;
      rate = next.rate;
      channels = next.channels;
    }

    @Override void input(byte[] data, long pts, int flags) {
      if ((flags & 2) != 0) {
        config(data);
        return;
      }
      short[] pcm;
      try { pcm = flac == null ? null : flac.frame(data); }
      catch (IOException e) { throw new IllegalStateException(e); }
      if (pcm == null) throw new IllegalStateException("Invalid audio packet");
      ByteBuffer out = ByteBuffer.allocate(pcm.length * 2).order(ByteOrder.LITTLE_ENDIAN);
      out.asShortBuffer().put(pcm);
      ready.add(new Packet(pts, 0, out.array(), null));
    }
  }

  private static final class Audio extends MacCodecs {
    final boolean encode, floats;
    final int type;
    final ByteBuffer pcm, packet = ByteBuffer.allocateDirect(65536);
    int skip;
    long first, frames;
    boolean started;

    Audio(int type, boolean encode, int rate, int channels, int bitrate, boolean floats, byte[] config, int skip) {
      this.encode = encode;
      this.floats = floats;
      this.type = type;
      this.rate = rate;
      this.channels = channels;
      this.skip = Math.max(0, skip);
      pcm = ByteBuffer.allocateDirect(2048 * channels).order(ByteOrder.LITTLE_ENDIAN);
      if (encode) {
        int index = Arrays.binarySearch(new int[]{8000,11025,12000,16000,22050,24000,32000,44100,48000}, rate);
        if (index < 0) throw new IllegalArgumentException("AAC rate");
        int asc = 2 << 11 | (11 - index) << 7 | channels << 3;
        csd[0] = new byte[]{(byte) (asc >> 8), (byte) asc};
        own(SimAudio.nativeEncoderCreate(rate, channels, bitrate), SimAudio::nativeEncoderRelease);
        ready.add(new Packet(0, 2, csd[0].clone(), null));
      } else decoder(config);
    }

    void decoder(byte[] config) {
      long next = SimAudio.nativeDecoderCreate(type, rate, channels, config);
      if (next == 0) throw new IllegalArgumentException("Unsupported audio configuration");
      close();
      own(next, SimAudio::nativeDecoderRelease);
      rate = SimAudio.nativeDecoderRate(handle);
      channels = SimAudio.nativeDecoderChannels(handle);
    }

    @Override void input(byte[] data, long pts, int flags) {
      if ((flags & 2) != 0) {
        if (!encode && type == 0) decoder(data);
        return;
      }
      if (!encode) {
        ByteBuffer src = ByteBuffer.allocateDirect(data.length).put(data);
        int n = SimAudio.nativeDecode(handle, src, 0, data.length, packet, packet.capacity());
        if (n < 0) throw new IllegalStateException("Invalid audio packet");
        int drop = Math.min(skip, n / (channels * 2));
        skip -= drop;
        int start = drop * channels * 2;
        if (n > start) {
          byte[] bytes = new byte[n - start];
          packet.get(start, bytes);
          ready.add(new Packet(pts, 0, bytes, null));
        }
        return;
      }
      if (data.length % (channels * (floats ? 4 : 2)) != 0) throw new IllegalArgumentException("Partial PCM sample");
      if (!started) { started = true; first = pts; }
      ByteBuffer src = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
      while (src.hasRemaining()) {
        if (floats) pcm.putShort((short) Math.round(Math.max(-1f, Math.min(1f, src.getFloat())) * 32767));
        else {
          int n = Math.min(src.remaining(), pcm.remaining());
          pcm.put(src.slice(src.position(), n));
          src.position(src.position() + n);
        }
        if (!pcm.hasRemaining()) frame(false);
      }
    }

    private boolean frame(boolean end) {
      int n = SimAudio.nativeEncode(handle, pcm, 0, pcm.position() / (channels * 2), end, packet, packet.capacity());
      pcm.clear();
      if (n < 0) throw new IllegalStateException("AAC encoding failed");
      if (n == 0) return false;
      byte[] data = new byte[n];
      packet.get(0, data);
      ready.add(new Packet(first + frames++ * 1024_000_000L / rate, 1, data, null));
      return true;
    }
    @Override void finish() {
      if (!encode || !started) return;
      if (pcm.position() > 0) frame(true);
      while (frame(true)) {}
    }
  }

  static class Avc extends MacCodecs {
    final int w, h, interval, color;
    int sinceKey;
    boolean sync = true;
    long last = Long.MIN_VALUE;
    Avc(int w, int h, int bitrate, int fps, int interval, int profile, int color, boolean constant) {
      this(w, h, interval, color);
      int nativeProfile = switch (profile) { case 1 -> 2; case 2 -> 4; case 8 -> 8; default -> 1; };
      int standard = color == 0x7f000789 ? 1 : 0;
      own(H264Encoder.nativeOpenYuv(w, h, bitrate, fps, nativeProfile, constant, false, standard, standard, standard),
          H264Encoder::nativeClose);
    }
    Avc(int w, int h, int interval, int color) {
      this.w = w;
      this.h = h;
      this.interval = interval;
      this.color = color;
    }
    @Override public synchronized void parameters(boolean request, int bitrate) {
      if (handle == 0) throw new IllegalStateException();
      sync |= request;
      if (bitrate > 0 && !H264Encoder.nativeSetBitrate(handle, Math.max(100, Math.min(100000, bitrate / 1000))))
        throw new IllegalArgumentException("Cannot set bitrate");
    }
    private boolean key() { return sync || interval > 0 && sinceKey >= interval; }
    @Override void input(byte[] data, long pts, int flags) {
      if (data.length != w * h * 3 / 2) throw new IllegalArgumentException("Expected a complete YUV420 frame");
      long vtPts = last == Long.MIN_VALUE ? pts : Math.max(last + 1, pts);
      emit(yuv(data, vtPts, key()), pts, vtPts);
    }
    /** One picture's packet: a key frame flag, then Annex B with the parameter sets in front of a key frame. */
    byte[] yuv(byte[] data, long time, boolean key) {
      int y = w * h;
      boolean planar = color == 19;
      ByteBuffer src = ByteBuffer.allocateDirect(data.length).put(data);
      return H264Encoder.nativeEncodeYuv(handle, src, 0, w, y, y + (planar ? y / 4 : 1),
          planar ? w / 2 : w, planar ? 1 : 2, time, key);
    }
    byte[] argb(int[] pixels, long time, boolean key) {
      byte[] bytes = new byte[w * h * 4];
      ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().put(pixels, 0, w * h);
      return H264Encoder.nativeEncode(handle, bytes, w * 4, true, time, key);
    }
    @Override public synchronized void surface(BufferedImage image, long nanos) {
      if (image.getWidth() != w || image.getHeight() != h) throw new IllegalArgumentException("Input surface size");
      while (handle != 0 && !room()) {
        if (super.ended) return;
        try { wait(); } catch (InterruptedException ex) { Thread.currentThread().interrupt(); return; }
      }
      if (handle == 0) return;
      long pts = nanos / 1000;
      if (last != Long.MIN_VALUE && pts <= last) return;
      emit(argb(((DataBufferInt) image.getRaster().getDataBuffer()).getData(), pts, key()), pts, pts);
    }
    private static int next(byte[] unit, int from) {
      for (int i = from; i + 4 < unit.length; i++)
        if (unit[i] == 0 && unit[i+1] == 0 && unit[i+2] == 0 && unit[i+3] == 1) return i;
      return unit.length;
    }
    synchronized void emit(byte[] unit, long pts, long vtPts) {
      if (unit == null || unit.length <= 5) throw new IllegalStateException("H.264 encoding failed");
      last = vtPts;
      sync = false;
      int offset = 1;
      if (unit[0] == 1) {
        sinceKey = 0;
        int pps = next(unit, 6), slices = next(unit, pps + 5);
        if (slices == unit.length || (unit[5] & 31) != 7 || (unit[pps + 4] & 31) != 8)
          throw new IllegalStateException("No AVC parameter sets");
        if (csd[0] == null) {
          csd[0] = Arrays.copyOfRange(unit, 1, pps);
          csd[1] = Arrays.copyOfRange(unit, pps, slices);
          ready.add(new Packet(pts, 2, Arrays.copyOfRange(unit, 1, slices), null));
        }
        offset = slices;
      }
      sinceKey++;
      ready.add(new Packet(pts, unit[0], Arrays.copyOfRange(unit, offset, unit.length), null));
      notifyAll();
    }
  }

  /** VideoToolbox returns one picture per access unit in decode order. Keep a bounded
   * presentation queue, flushing it at a sync point or end of stream. */
  static final class Decoder extends MacCodecs {
    final int w, h, type;
    final boolean raw;
    final PriorityQueue<Packet> pictures = new PriorityQueue<>(Comparator.comparingLong(Packet::time));
    ByteBuffer input, output;
    final int[] size = new int[2];
    Decoder(int type, int w, int h, boolean raw, byte[] first, byte[] second) {
      this.type = type;
      this.w = w;
      this.h = h;
      this.raw = raw;
      own(VideoToolbox.nativeCreate(type), VideoToolbox::nativeRelease);
      try {
        if (type != 2) {
          if (first != null) submit(first);
          if (second != null) submit(second);
        }
      } catch (RuntimeException failed) { close(); throw failed; }
    }
    boolean submit(byte[] data) {
      if (data.length == 0 || data.length > 32 << 20) throw new IllegalArgumentException("Video sample size");
      // The shared decoder replaces Annex B start codes with four-byte lengths.
      // Normalize short start codes so the converted unit never outgrows the input.
      if (type != 2) data = annexB(data);
      if (input == null || input.capacity() < data.length) input = ByteBuffer.allocateDirect(data.length);
      input.clear().put(data);
      int result = VideoToolbox.nativeDecode(handle, input, 0, data.length, size);
      if (result < 0) throw new IllegalStateException("Video decode failed");
      return result == 1;
    }
    private static byte[] annexB(byte[] bytes) {
      java.io.ByteArrayOutputStream out = null;
      int start = 0;
      for (int i = 2; i < bytes.length; i++) {
        if (bytes[i] != 1 || bytes[i-1] != 0 || bytes[i-2] != 0 || i >= 3 && bytes[i-3] == 0) continue;
        if (out == null) out = new java.io.ByteArrayOutputStream(bytes.length);
        out.write(bytes, start, i - start);
        out.write(0);
        start = i;
      }
      if (out == null) return bytes;
      out.write(bytes, start, bytes.length - start);
      return out.toByteArray();
    }
    int[] pixels() {
      if (output == null) output = ByteBuffer.allocateDirect(w*h*4).order(ByteOrder.LITTLE_ENDIAN);
      long picture = VideoToolbox.nativeTakePicture(handle);
      try {
        if (!VideoToolbox.nativePictureToRgba(picture, w, h, output, true))
          throw new IllegalStateException("Pixel conversion failed");
        int[] argb = new int[w*h];
        output.asIntBuffer().get(argb);
        return argb;
      } finally { VideoToolbox.nativeReleasePicture(picture); }
    }
    byte[] planar() {
      if (size[0] != w || size[1] != h) throw new IllegalStateException("Unexpected raw video dimensions");
      int y = w*h, stride = (w+1)/2, c = stride*((h+1)/2);
      if (output == null) output = ByteBuffer.allocateDirect(y+2*c);
      VideoToolbox.nativeCopyI420(handle, output, w, output.slice(y, c), stride, output.slice(y+c, c), stride);
      byte[] data = new byte[output.capacity()];
      output.get(0, data);
      return data;
    }
    @Override void input(byte[] data, long pts, int flags) {
      if ((flags & 1) != 0) finish();
      if (!submit(data)) {
        if ((flags & 2) == 0) throw new IllegalStateException("No decoded picture");
        return;
      }
      pictures.add(new Packet(pts, flags & 1, raw ? planar() : null, raw ? null : pixels()));
      if (type == 2 || pictures.size() > 4) ready.add(pictures.remove());
    }
    @Override public synchronized boolean room() { return !super.ended && ready.size() < 4; }
    @Override void finish() { while (!pictures.isEmpty()) ready.add(pictures.remove()); }
  }

  /** Select by presentation index while submitting complete access units in decode order. */
  static int[][] read(Mp4 file, Mp4.Track t, int start, int end, int index, int count, int[] size) throws IOException {
    Integer[] order = new Integer[end - start];
    for (int i = 0; i < order.length; i++) order[i] = i;
    Arrays.sort(order, Comparator.comparingLong(i -> t.pts[start + i]));
    int[] wanted = new int[order.length];
    int last = 0;
    for (int i = 0; i < count; i++) {
      int sample = order[index - start + i];
      wanted[sample] = i + 1;
      last = Math.max(last, sample);
    }
    boolean swap = t.rotation == 90 || t.rotation == 270;
    int w = size[swap ? 1 : 0], h = size[swap ? 0 : 1];
    int[][] result = new int[count][];
    int budget = 32 << 20;
    try (Decoder decoder = new Decoder(videoType(t.mime), w, h, false, null, null)) {
      if (decoder.type != 2) for (byte[] csd : t.csd) {
        if ((budget -= csd.length) < 0) throw new IOException("Video configuration too large");
        decoder.submit(csd);
      }
      for (int i = 0; i <= last; i++) {
        if (t.size[start+i] > budget) throw new IOException("Encoded sample too large");
        byte[] sample = file.sample(t, start+i);
        if ((budget -= sample.length) < 0 || !decoder.submit(sample)) throw new IOException("Invalid video sample");
        if (wanted[i] == 0) continue;
        int[] pixels = decoder.pixels();
        if (t.rotation != 0) {
          int[] rotated = new int[pixels.length];
          for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            int at = switch (t.rotation) {
              case 90 -> x*h + h-1-y;
              case 270 -> (w-1-x)*h + y;
              default -> pixels.length-1-(y*w+x);
            };
            rotated[at] = pixels[y*w+x];
          }
          pixels = rotated;
        }
        result[wanted[i]-1] = pixels;
      }
    } catch (IllegalArgumentException | IllegalStateException e) { throw new IOException("Video decode failed", e); }
    return result;
  }
}

// The existing libraries export these JNI names. The default engine's Java wrappers
// also reference Android and Robolectric, which cannot be on this engine's class path.
final class VideoToolbox {
  static native long nativeCreate(int codec);
  static native void nativeRelease(long handle);
  static native int nativeDecode(long handle, ByteBuffer data, int offset, int length, int[] size);
  static native void nativeCopyI420(long handle, ByteBuffer y, int sy, ByteBuffer u, int su, ByteBuffer v, int sv);
  static native long nativeTakePicture(long handle);
  static native void nativeReleasePicture(long picture);
  static native boolean nativePictureToRgba(long picture, int width, int height, ByteBuffer rgba, boolean bgra);
}

final class H264Encoder {
  static native long nativeOpen(int w, int h, int kbps);
  static native long nativeOpenYuv(int w, int h, int bps, int fps, int profile, boolean constant, boolean fullRange,
      int primaries, int transfer, int matrix);
  static native byte[] nativeEncodeYuv(long handle, ByteBuffer frame, int y, int stride, int u, int v,
      int chromaStride, int step, long micros, boolean key);
  static native byte[] nativeEncode(long handle, byte[] pixels, int stride, boolean bgra, long micros, boolean key);
  static native boolean nativeSetBitrate(long handle, int kbps);
  static native void nativeClose(long handle);
}

final class SimAudio {
  static native long nativeOutCreate(int rate, int channels, int encoding, int bytes);
  static native void nativeOutPlay(long handle, boolean play);
  static native int nativeOutWrite(long handle, ByteBuffer pcm, int offset, int length, boolean blocking);
  static native void nativeOutRelease(long handle);
  static native long nativeEncoderCreate(int rate, int channels, int bitrate);
  static native int nativeEncode(long handle, ByteBuffer pcm, int offset, int frames, boolean end, ByteBuffer out, int capacity);
  static native void nativeEncoderRelease(long handle);
  static native long nativeDecoderCreate(int codec, int rate, int channels, byte[] config);
  static native int nativeDecode(long handle, ByteBuffer in, int offset, int length, ByteBuffer out, int capacity);
  static native int nativeDecoderRate(long handle);
  static native int nativeDecoderChannels(long handle);
  static native void nativeDecoderRelease(long handle);
}
