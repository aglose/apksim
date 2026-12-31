package dev.apksim.video;

import android.media.AudioFormat;
import dev.apksim.DirectBuffers;
import dev.apksim.Microphone;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;

/**
 * What a MediaRecorder hears of the simulated microphone (`--mic`), as AAC-LC in its movie's sound track: a thread reads it
 * as it is heard and encodes it. What is heard while the recorder is paused is left out, so the input goes on as sound in a
 * room does.
 */
final class MicTrack {
  private static final int FRAME = 1024, MAX_PACKET = 8192;

  private final Mp4Writer writer;
  private final Mp4Writer.Track track;
  private final Microphone.Capture capture;
  private final ByteBuffer piece, pcm, packet;  // 10 ms as heard, a frame of what is kept, and what the encoder made of it
  private long encoder;
  private final Thread thread = new Thread(this::run, "apksim-mic-recorder");
  private boolean pausing;  // the thread's: between two turns
  private final ArrayDeque<Long> turns = new ArrayDeque<>();  // the frames at which a pause began or ended; guarded by this
  private volatile IOException failure;
  private boolean measured;  // guarded by this, as [peak] is
  private int peak;

  /** Null where nothing can encode what the microphone hears: no encoder in this image, or a rate it does not take. */
  static MicTrack open(Mp4Writer writer, Mp4Writer.Track track, int bitrate) {
    if (!Microphone.present()) return null;
    if (!SimAudio.encoderAvailable() || !SimEncoder.Aac.RATES.contains(track.rate)) {
      System.err.println("[apksim] MediaRecorder records silence, not the microphone: no AAC encoder "
          + (SimAudio.encoderAvailable() ? "for " + track.rate + " Hz" : "(--audio off, or an image without one)"));
      return null;
    }
    long encoder = SimAudio.nativeEncoderCreate(track.rate, track.channels, bitrate > 0 ? bitrate : 64_000 * track.channels);
    return encoder == 0 ? null : new MicTrack(writer, track, encoder);
  }

  private MicTrack(Mp4Writer writer, Mp4Writer.Track track, long encoder) {
    this.writer = writer;
    this.track = track;
    this.encoder = encoder;
    capture = new Microphone.Capture(track.rate, track.channels, AudioFormat.ENCODING_PCM_16BIT);
    piece = ByteBuffer.allocate(track.rate / 100 * 2 * track.channels).order(ByteOrder.LITTLE_ENDIAN);
    pcm = ByteBuffer.allocateDirect(FRAME * 2 * track.channels).order(ByteOrder.LITTLE_ENDIAN);
    packet = ByteBuffer.allocateDirect(MAX_PACKET);
    thread.setDaemon(true);
  }

  void start() {
    capture.start();
    thread.start();
  }

  /** A pause begins now, or ends. By the sound's own place, as the thread hears it later. */
  synchronized void turn() {
    turns.add(capture.now());
  }

  /** The loudest sample since the last call; the first call only begins to measure, as Android's does. */
  synchronized int maxAmplitude() {
    int loudest = measured ? peak : 0;
    measured = true;
    peak = 0;
    return loudest;
  }

  /** Ends it: what was heard until now is in the track, unless it was never started. Throws what went wrong meanwhile. */
  void stop() throws IOException {
    capture.stop();
    boolean interrupted = false;
    while (thread.isAlive()) {
      try {
        thread.join();
      } catch (InterruptedException e) {
        interrupted = true;
      }
    }
    if (interrupted) Thread.currentThread().interrupt();
    release();
    if (failure != null) throw failure;
  }

  private void run() {
    int frameBytes = 2 * track.channels, filled = 0;
    long heard = 0, encoded = 0;
    try {
      for (int n; (n = capture.read(piece, piece.capacity(), true)) > 0; ) {  // 0: stopped, and all of it read
        for (int from = 0, to; from < n; from = to) {
          to = Math.min(n, (int) Math.min(n, (untilTurn(heard + from / frameBytes) - heard) * frameBytes));
          if (pausing) continue;
          to = Math.min(to, from + pcm.capacity() - filled);
          measure(from, to);
          pcm.put(filled, piece, from, to - from);
          filled += to - from;
          if (filled == pcm.capacity()) {
            encode(FRAME, false);
            encoded++;
            filled = 0;
          }
        }
        heard += n / frameBytes;
      }
      if (filled + encoded == 0) return;  // paused all through: the encoder has nothing to end
      encode(filled / frameBytes, true);
      while (encode(0, true)) { }
    } catch (IOException e) {
      failure = e;
    } finally {
      release();
    }
  }

  /** Takes the turns up to [frame], and gives the frame of the next one. */
  private synchronized long untilTurn(long frame) {
    while (!turns.isEmpty() && turns.peek() <= frame) {
      turns.remove();
      pausing = !pausing;
    }
    return turns.isEmpty() ? Integer.MAX_VALUE * 1L * FRAME : turns.peek();
  }

  /** By the thread, or without one by {@link #stop}: a recorder that nobody stops still ends with its test. */
  private synchronized void release() {
    if (encoder == 0) return;
    SimAudio.nativeEncoderRelease(encoder);
    encoder = 0;
    DirectBuffers.free(pcm);
    DirectBuffers.free(packet);
  }

  private void measure(int from, int to) {
    int loudest = 0;
    for (int i = from; i < to; i += 2) loudest = Math.max(loudest, Math.abs(piece.getShort(i)));
    synchronized (this) {
      if (measured) peak = Math.max(peak, Math.min(loudest, Short.MAX_VALUE));
    }
  }

  /** Whether a packet came out. The writer is the video's too, so each holds it to write. */
  private boolean encode(int frames, boolean end) throws IOException {
    int n = SimAudio.nativeEncode(encoder, pcm, 0, frames, end, packet, MAX_PACKET);
    if (n < 0) throw new IOException("AAC encode failed");
    if (n == 0) return false;
    byte[] data = new byte[n];
    packet.get(0, data);
    synchronized (writer) {
      writer.write(track, data, track.count * (long) FRAME * 1_000_000 / track.rate, true);
    }
    return true;
  }
}
