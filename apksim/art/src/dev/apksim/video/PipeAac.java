package dev.apksim.video;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/** One FLV audio tag per access unit. Plain PCM demuxers can wait for several writes,
 * and ADTS cannot carry the stream's AudioSpecificConfig. No file or URL crosses the pipe. */
final class PipeAac extends MacCodecs {
  private static final Semaphore SLOTS = new Semaphore(8);
  @Override public boolean helper() { return true; }

  // Finish both probes before any client can take a slot. A full decoder pool
  // must not permanently disable the encoder (or vice versa).
  private static final class Support {
    static final boolean DECODE = probe(false), ENCODE = probe(true);
  }
  static boolean available(boolean encoder) { return encoder ? Support.ENCODE : Support.DECODE; }

  private static boolean probe(boolean encoder) {
    try {
      if (!FrameReader.available()) return false;
      try (var codec = new PipeAac(encoder, 48000, 1, 64000, false, null, 0)) {
        if (!encoder) {
          codec.queue(new byte[]{1, 24, 32, 7}, 0, 0); // silent mono LC
          Packet decoded = codec.poll();
          return decoded != null && decoded.bytes().length == 2048;
        }
        codec.poll();
        codec.queue(new byte[4096], 0, 0);
        if (codec.poll() == null) return false; // require output before EOF
        codec.queue(new byte[0], 0, 4);
        Packet encoded = codec.poll();
        return encoded != null && encoded.bytes().length > 0;
      }
    } catch (IllegalArgumentException | IllegalStateException unavailable) { return false; }
  }

  private final boolean encoder, floats;
  private final int bitrate;
  private final ByteBuffer pcm;
  private int core, skip, backlog;
  private byte[] asc;
  private long first, submitted, emitted;
  private boolean started;
  private Process child;
  private CompletableFuture<Void> released;
  private DataInputStream from;
  private DataOutputStream to;

  PipeAac(boolean encoder, int rate, int channels, int bitrate, boolean floats, byte[] config, int skip) {
    this.encoder = encoder;
    this.bitrate = bitrate;
    this.floats = floats;
    this.skip = Math.max(0, skip);
    if (encoder || config == null || config.length == 0) {
      int index = 0;
      while (index < 12 && MediaProbe.ADTS_RATES[index] != rate) index++;
      if (index == 12 || encoder && (rate > 48000 || bitrate <= 0)) throw new IllegalArgumentException("AAC format");
      int bits = 2 << 11 | index << 7 | channels << 3;
      config = new byte[]{(byte) (bits >> 8), (byte) bits};
    }
    configure(config);
    pcm = encoder ? ByteBuffer.allocate(2048 * channels).order(ByteOrder.LITTLE_ENDIAN) : null;
    if (encoder) {
      csd[0] = asc;
      ready.add(new Packet(0, 2, asc.clone(), null));
    }
    handle = 1; // No child until the first sample. Flush can replay several configuration buffers.
  }

  private static int hz(int index) {
    if (index >= 12) throw new IllegalArgumentException("Unsupported AAC frequency");
    return MediaProbe.ADTS_RATES[index];
  }

  private static final class Bits {
    private final byte[] data;
    private int pos;
    Bits(byte[] data) { this.data = data; }
    int remaining() { return data.length * 8 - pos; }
    int read(int count) {
      if (remaining() < count) throw new IllegalArgumentException("Short AAC configuration");
      int value = 0;
      for (int i = 0; i < count; i++, pos++)
        value = value << 1 | (data[pos / 8] >> (7 - pos % 8) & 1);
      return value;
    }
  }

  private void configure(byte[] config) {
    if (config.length < 2 || config.length > 64) throw new IllegalArgumentException("AAC configuration size");
    Bits bits = new Bits(config);
    int type = bits.read(5), base = hz(bits.read(4)), count = bits.read(4), output = base;
    if (count < 1 || count > 2) throw new IllegalArgumentException("AAC channels");
    if (type == 5 || type == 29) { // Explicit SBR or parametric stereo wrapping LC.
      output = hz(bits.read(4));
      if (type == 29) count = 2;
      type = bits.read(5);
    }
    if (type != 2 || bits.read(3) != 0) throw new IllegalArgumentException("Expected AAC-LC or HE-AAC");
    // The backwards-compatible variant signals SBR and PS after GASpecificConfig.
    if (bits.remaining() >= 17 && bits.read(11) == 0x2b7 && bits.read(5) == 5 && bits.read(1) == 1) {
      output = hz(bits.read(4));
      if (bits.remaining() >= 12 && bits.read(11) == 0x548 && bits.read(1) == 1) count = 2;
    }
    if (output != base && output != base * 2) throw new IllegalArgumentException("Unsupported AAC extension rate");
    if (child != null) {
      close();
      handle = 1;
    }
    core = base;
    rate = output;
    channels = count;
    asc = config.clone();
    submitted = 0;
  }

  private void start() throws IOException {
    ProcessBuilder command = FrameReader.command(System.getenv("APKSIM_ART_FFMPEG"), "-nostdin", "-v", "error", "-xerror",
        "-protocol_whitelist", "pipe", "-max_alloc", "67108864", "-threads", "1", "-probesize", "32", "-analyzeduration", "1",
        "-f", "flv", "-i", "pipe:0", "-vn", "-sn", "-dn", "-filter_threads", "1", "-threads", "1", "-flush_packets", "1");
    // FLV PCM declares 44.1 kHz. Relabel the samples without resampling them.
    if (encoder) java.util.Collections.addAll(command.command(), "-af", "asetrate=" + rate, "-c:a", "aac",
        "-b:a", Integer.toString(bitrate), "-f", "adts", "pipe:1");
    else java.util.Collections.addAll(command.command(), "-bitexact", "-c:a", "pcm_s16le", "-f", "wav", "pipe:1");
    if (!SLOTS.tryAcquire()) throw new IllegalStateException("Too many AAC sessions");
    Process p;
    try { p = command.start(); }
    catch (IOException | RuntimeException failed) { SLOTS.release(); throw failed; }
    child = p;
    released = p.onExit().thenRun(SLOTS::release);
    own(1, ignored -> p.destroyForcibly());
    from = new DataInputStream(p.getInputStream());
    to = new DataOutputStream(p.getOutputStream());
  }

  @Override public synchronized void close() {
    super.close();
    child = null;
    if (released != null) {
      try { released.get(1, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      catch (ExecutionException | TimeoutException late) { /* The slot remains occupied until exit. */ }
      released = null;
    }
  }

  private void ensureStarted() {
    if (child != null) return;
    try { start(); }
    catch (IOException failure) { throw new IllegalStateException("AAC pipe failed to start", failure); }
  }

  private interface Operation { void run() throws IOException; }
  private void transfer(Operation op) {
    CompletableFuture<Void> done = new CompletableFuture<>();
    try {
      ensureStarted();
      ProcessHandle target = child.toHandle();
      done.orTimeout(5, TimeUnit.SECONDS).exceptionally(e -> { target.destroyForcibly(); return null; });
      op.run();
      notifyAll();
    } catch (IOException failure) {
      close();
      throw new IllegalStateException("AAC pipe failed", failure);
    } finally { done.complete(null); }
  }

  private void tag(byte[] data, boolean configuration) throws IOException {
    if (submitted == 0 && (configuration || encoder))
      to.write(new byte[]{'F','L','V',1,4,0,0,0,9,0,0,0,0});
    // FFmpeg's smallest probe is 32 bytes. Prefix a short first AAC packet (e.g. silence)
    // with an ignorable byte-aligned data_stream_element so the probe needs no next packet.
    boolean pad = !encoder && !configuration && submitted == 0 && data.length < 32;
    int length = data.length + (encoder ? 1 : 2) + (pad ? 34 : 0);
    int ms = (int) (submitted * 1024000L / (encoder ? 44100 : core));
    to.writeInt(8 << 24 | length);
    to.writeInt(ms << 8 | ms >>> 24);
    to.writeShort(0);
    to.writeByte(0);
    if (encoder) to.writeByte(0x3d + channels);
    else {
      to.writeShort(configuration ? 0xaf00 : 0xaf01);
      if (pad) { to.writeShort(0x8120); to.write(new byte[32]); }
    }
    to.write(data);
    to.writeInt(11 + length);
    to.flush();
  }

  @Override void input(byte[] data, long pts, int flags) {
    if ((flags & 2) != 0) {
      if (!encoder) configure(data);
      return;
    }
    if (data.length > 2 << 20) throw new IllegalArgumentException("AAC input too large");
    if (!encoder) {
      if (ready.size() >= 2048) throw new IllegalStateException("AAC output not drained");
      if (data.length > 8184) throw new IllegalArgumentException("AAC packet too large");
      transfer(() -> decode(data, pts));
      return;
    }
    if (data.length % (channels * (floats ? 4 : 2)) != 0) throw new IllegalArgumentException("Partial PCM sample");
    // Reserve the slot before accepting any part of a buffer that completes a frame.
    // A failed queue can then be retried with the same data and timestamp.
    if (data.length >= pcm.remaining() * (floats ? 2 : 1)) ensureStarted();
    if (!started) { started = true; first = pts; }
    ByteBuffer src = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);
    while (src.hasRemaining()) {
      if (floats) pcm.putShort((short) Math.round(Math.max(-1f, Math.min(1f, src.getFloat())) * 32767));
      else {
        int n = Math.min(pcm.remaining(), src.remaining());
        pcm.put(src.slice(src.position(), n));
        src.position(src.position() + n);
      }
      if (!pcm.hasRemaining()) transfer(this::encode);
    }
  }

  private void decode(byte[] data, long pts) throws IOException {
    if (submitted == 0) tag(asc, true);
    tag(data, false);
    if (submitted++ == 0) {
      // FFmpeg writes a PCM WAV header once. Above 48 kHz it uses WAVEFORMATEXTENSIBLE.
      // In-band SBR and PS can change the rate and channels even after a seek.
      byte[] h = new byte[68];
      from.readFully(h, 0, 44);
      ByteBuffer b = ByteBuffer.wrap(h).order(ByteOrder.LITTLE_ENDIAN);
      int actual = b.getInt(24), count = b.getShort(22), fmt = b.getInt(16);
      if (fmt == 40) from.readFully(h, 44, 24);
      if (b.getInt(0) != 0x46464952 || b.getShort(34) != 16
          || !(fmt == 16 && b.getShort(20) == 1 || fmt == 40 && b.getShort(20) == -2 && b.getInt(44) == 1)
          || b.getInt(20 + fmt) != 0x61746164 || count < 1 || count > 2 || actual != core && actual != core * 2)
        throw new IOException("Unsupported AAC output");
      rate = actual;
      channels = count;
    }
    int samples = 1024 * rate / core, drop = Math.min(skip, samples);
    skip -= drop;
    from.skipNBytes(drop * channels * 2L);
    if (samples > drop) {
      byte[] block = new byte[(samples - drop) * channels * 2];
      from.readFully(block);
      ready.add(new Packet(pts, 0, block, null));
    }
  }

  private void encode() throws IOException {
    tag(pcm.array(), false);
    pcm.clear();
    if (++submitted > 1) receive(); // FFmpeg's AAC encoder has one frame of lookahead.
  }

  private void receive() throws IOException {
    byte[] h = new byte[7];
    from.readFully(h);
    int length = ((h[3] & 3) << 11 | (h[4] & 255) << 3 | (h[5] & 255) >> 5) - 7;
    int index = (h[2] >> 2) & 15;
    if (h[0] != -1 || (h[1] & 247) != 241 || (h[2] & 0xc0) != 64 || index >= 12 || MediaProbe.ADTS_RATES[index] != rate
        || ((h[2] & 1) << 2 | (h[3] & 255) >> 6) != channels || (h[6] & 3) != 0 || length <= 0)
      throw new IOException("Unexpected ADTS packet");
    // The recorder can catch up a long interval before the first video frame.
    // Bound encoded bytes plus packet overhead, not seconds of recorded sound.
    if (backlog + length + 64 > 16 << 20) throw new IOException("AAC output not drained");
    byte[] packet = new byte[length];
    from.readFully(packet);
    backlog += length + 64;
    ready.add(new Packet(first + emitted++ * 1024000000L / rate, 1, packet, null));
  }

  @Override public synchronized Packet poll(long timeoutUs) {
    Packet p = super.poll(timeoutUs);
    if (encoder && p != null && p.flags() == 1) backlog -= p.bytes().length + 64;
    return p;
  }

  @Override void finish() {
    if (encoder && started) {
      transfer(() -> {
        if (pcm.position() > 0) {
          Arrays.fill(pcm.array(), pcm.position(), pcm.capacity(), (byte) 0);
          encode();
        }
        to.close();
        while (emitted < submitted + 1) receive(); // Include the encoder delay.
        if (from.read() != -1) throw new IOException("Unexpected AAC tail");
        try {
          if (!child.waitFor(5, TimeUnit.SECONDS) || child.exitValue() != 0) throw new IOException("AAC encoder failed");
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new IOException("Interrupted draining AAC", e);
        }
      });
    }
    if (child != null) child.destroyForcibly();
  }
}
