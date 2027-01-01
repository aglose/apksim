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

/** Give a single-stream Opus decoder one packet per Ogg page so each write produces exactly one PCM block. */
final class PipeOpus extends MacCodecs {
  private static final Semaphore SLOTS = new Semaphore(8);
  private static final class Support { static final boolean AVAILABLE = probe(); }
  static boolean available() { return Support.AVAILABLE; }
  private final Process process;
  private final CompletableFuture<Void> released;
  private final DataInputStream pcm;
  private final OutputStream ogg;
  private int skip, sequence;
  private long granule;

  private static boolean probe() {
    try { if (!FrameReader.available()) return false; }
    catch (IllegalArgumentException invalidPath) { return false; }
    try (var decoder = new PipeOpus(1, null, 0)) {
      // 20 ms of silent narrowband SILK. The default FFmpeg decoder can hold back 24
      // samples while resampling it to 48 kHz. libopus returns the whole packet at once.
      decoder.input(new byte[]{8, 11, (byte) 0xe4, (byte) 0xb9, (byte) 0xa0, (byte) 0xbc, (byte) 0x84}, 0, 0);
      return decoder.poll().bytes().length == 1920;
    } catch (IllegalArgumentException | IllegalStateException unsupported) { return false; }
  }

  PipeOpus(int channels, byte[] config, int skip) {
    byte[] head = {'O','p','u','s','H','e','a','d',1,(byte) channels,0,0,(byte) 128,(byte) 187,0,0,0,0,0};
    if (config != null) {
      int at = new String(config, java.nio.charset.StandardCharsets.ISO_8859_1).indexOf("OpusHead");
      if (at < 0 || config.length - at < 19 || config[at + 9] < 1 || config[at + 9] > 2)
        throw new IllegalArgumentException("Expected a mono or stereo Opus header");
      head = Arrays.copyOfRange(config, at, at + 19);
      head[18] = 0; // MacCodecs.open already rejected every mapping except one stream in channel order.
      head[10] = head[11] = 0; // Drop the codec delay or seek preroll here, only once.
    }
    rate = 48000;
    this.channels = head[9];
    this.skip = Math.max(0, skip);
    if (!SLOTS.tryAcquire()) throw new IllegalStateException("Too many Opus sessions");
    try {
      Process child;
      try {
        child = FrameReader.command(System.getenv("APKSIM_ART_FFMPEG"), "-nostdin", "-v", "error", "-xerror",
          "-protocol_whitelist", "pipe", "-max_alloc", "67108864", "-threads", "1", "-c:a", "libopus", "-f", "ogg", "-i", "pipe:0",
          "-vn", "-sn", "-dn", "-filter_threads", "1", "-flush_packets", "1", "-f", "s16le", "pipe:1").start();
      } catch (IOException | RuntimeException failed) {
        SLOTS.release();
        throw failed;
      }
      released = child.onExit().thenRun(SLOTS::release);
      process = child;
      own(1, ignored -> child.destroyForcibly());
      pcm = new DataInputStream(child.getInputStream());
      ogg = child.getOutputStream();
      page(head);
      page(new byte[]{'O','p','u','s','T','a','g','s',0,0,0,0,0,0,0,0});
    } catch (IOException ex) {
      close();
      throw new IllegalArgumentException("Cannot open Opus decoder", ex);
    }
  }

  @Override public synchronized void close() {
    super.close();
    // A flush can immediately reopen the eighth session. The child owns its slot until it exits.
    if (released != null) {
      try { released.get(1, TimeUnit.SECONDS); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      catch (ExecutionException | TimeoutException late) { /* Keep the limit even if the child is slow to exit. */ }
    }
  }

  private void page(byte[] data) throws IOException {
    int segments = data.length / 255 + 1;
    ByteBuffer page = ByteBuffer.allocate(27 + segments + data.length).order(ByteOrder.LITTLE_ENDIAN);
    page.putInt(0x5367674f).put((byte) 0).put((byte) (sequence == 0 ? 2 : 0)).putLong(granule);
    page.putInt(1).putInt(sequence++).putInt(0).put((byte) segments);
    for (int i = 1; i < segments; i++) page.put((byte) 255);
    page.put((byte) (data.length % 255)).put(data);
    int crc = 0;
    for (byte b : page.array()) {
      crc ^= b << 24;
      for (int n = 0; n < 8; n++) crc = (crc << 1) ^ (crc < 0 ? 0x04c11db7 : 0);
    }
    page.putInt(22, crc);
    ogg.write(page.array());
  }

  // FFmpeg can wait for more input after discarding a broken packet. Check the frame boundaries
  // before waiting for the exact PCM length (RFC 6716 section 3). One packet fits one Ogg page.
  private static boolean framed(byte[] data) {
    int end = data.length;
    if (end == 0 || end >= 255 * 255) return false;
    int code = data[0] & 3, at = 1, count = code == 0 ? 1 : 2;
    boolean variable = code == 2;
    if (code == 3) {
      if (end < 2) return false;
      int header = data[at++] & 255;
      count = header & 63;
      if (count == 0 || count * OggOpus.samples(new byte[]{(byte) (data[0] & ~3)}) > 5760) return false;
      variable = (header & 128) != 0;
      if ((header & 64) != 0) {
        int padding;
        do {
          if (at >= end) return false;
          padding = data[at++] & 255;
          end -= padding == 255 ? 254 : padding;
        } while (padding == 255);
      }
    }
    if (!variable) return end >= at && (end - at) % count == 0 && (end - at) / count <= 1275;
    // Every frame except the last has a length. Subtract each payload from the remaining space.
    for (int i = 1; i < count; i++) {
      if (at >= end) return false;
      int size = data[at++] & 255;
      if (size >= 252) {
        if (at >= end) return false;
        size += 4 * (data[at++] & 255);
      }
      end -= size;
    }
    return end >= at && end - at <= 1275;
  }

  @Override void input(byte[] data, long pts, int flags) {
    if ((flags & 2) != 0) return;
    if (!framed(data)) throw new IllegalArgumentException("Bad Opus packet");
    int n = OggOpus.samples(data);
    CompletableFuture<Void> timeout = new CompletableFuture<>();
    timeout.orTimeout(5, TimeUnit.SECONDS).exceptionally(e -> { process.destroyForcibly(); return null; });
    try {
      granule += n;
      page(data);
      ogg.flush();
      int drop = Math.min(skip, n);
      skip -= drop;
      pcm.skipNBytes(drop * channels * 2L);
      if (n > drop) {
        byte[] block = new byte[(n - drop) * channels * 2];
        pcm.readFully(block);
        ready.add(new Packet(pts, 0, block, null));
      }
    } catch (IOException e) {
      close();
      throw new IllegalStateException("Opus decode failed", e);
    } finally { timeout.complete(null); }
  }

  @Override void finish() { process.destroyForcibly(); }
}
