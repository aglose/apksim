package dev.apksim.video;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * An output for sound that no AudioTrack of the app's carries, MediaPlayer's ({@link MediaSound}) and SoundPool's
 * ({@link ShadowSimSoundPool}): 16-bit stereo to the Mac's default output, or to a clock where there is no sound device
 * ({@link VirtualOut}), and to whoever listens ({@link AudioTap}), as {@link ShadowSimAudioTrack} does. It keeps little
 * ahead, so a pause is heard at once. One thread writes.
 *
 * <p>Nothing need be decoded while nobody could hear it ({@link #heard}). Test runs have no such sound at all.
 */
final class SoundOut {
  /** How much is written ahead of what plays. */
  private static final int AHEAD_MS = 60;
  private static final int BLOCK_MS = 10;

  private final int rate, stream, track;
  private final VirtualOut virtual;
  private final long out;
  private final ByteBuffer block;
  private Boolean muted;
  private boolean closed;

  /** Whether this process may play such sound at all. */
  static boolean possible() {
    return System.getProperty("apksim.instrument") == null && (SimAudio.available() || ShadowSimAudioTrack.virtualOutput());
  }

  /** Whether anybody would hear it now: the Mac's speakers, or a listener. */
  static boolean heard() {
    return AudioTap.wanted() || !ShadowSimAudioTrack.virtualOutput() && SimAudio.available() && !SimAudio.muted();
  }

  /** A track number for {@link AudioTap}: a listener takes a track's later sound for a place as what replaces the earlier. */
  static int track() {
    return ShadowSimAudioTrack.NEXT_ID.incrementAndGet();
  }

  /** @param stream the volume stream it is on ({@link StreamGains}) */
  SoundOut(int rate, int stream, int track) {
    this.track = track;
    this.rate = rate;
    this.stream = stream;
    block = ByteBuffer.allocateDirect(Math.max(1, rate * BLOCK_MS / 1000) * 4).order(ByteOrder.nativeOrder());
    int buffer = rate / 5 * 4;
    if (ShadowSimAudioTrack.virtualOutput()) {
      virtual = new VirtualOut(rate, 4, buffer);
      virtual.play(true);
      out = 0;
    } else {
      virtual = null;
      out = SimAudio.nativeOutCreate(rate, 2, android.media.AudioFormat.ENCODING_PCM_16BIT, buffer);
      if (out != 0) SimAudio.nativeOutPlay(out, true);
    }
    ShadowSimAudioTrack.STATS.incrementAndGet(0);
  }

  static int streamOf(android.media.AudioAttributes attributes) {
    int s = attributes == null ? android.media.AudioManager.STREAM_MUSIC : attributes.getVolumeControlStream();
    return s < 0 ? android.media.AudioManager.STREAM_MUSIC : s;
  }

  /** Asked from other threads too, so not while {@link #close} frees the output. */
  synchronized long pendingMs() {
    if (closed) return 0;
    long frames = virtual != null ? virtual.pending() : out != 0 ? SimAudio.nativeOutPending(out) : 0;
    return frames * 1000 / rate;
  }

  /** A volume at each block of a write, and whether to go on. */
  interface Control {
    boolean on();
    float left();
    float right();
  }

  /** Plays interleaved samples of one or two channels; false when [control] ended it, or there is no output. */
  boolean write(short[] pcm, int channels, Control control) throws InterruptedException {
    return write(i -> pcm[i], pcm.length / channels, channels, control);
  }

  /** As above for a mix, which may be louder than 16 bits hold until the stream's volume is applied. */
  boolean write(float[] mix, int channels, Control control) throws InterruptedException {
    return write(i -> mix[i], mix.length / channels, channels, control);
  }

  private interface Samples {
    float at(int i);
  }

  private boolean write(Samples pcm, int frames, int channels, Control control) throws InterruptedException {
    int room = block.capacity() / 4;
    for (int from = 0; from < frames; ) {
      long wait;
      while (control.on() && (wait = pendingMs() - AHEAD_MS) > 0) Thread.sleep(Math.min(wait, 10));
      if (!control.on() || virtual == null && out == 0) return false;
      int n = Math.min(room, frames - from);
      float gain = StreamGains.get(stream);
      float left = Math.max(0, Math.min(1, control.left())) * gain, right = Math.max(0, Math.min(1, control.right())) * gain;
      block.clear();
      for (int i = from; i < from + n; i++) {
        block.putShort(SoundReader.clip(pcm.at(i * channels) * left));
        block.putShort(SoundReader.clip(pcm.at(i * channels + channels - 1) * right));
      }
      block.flip();
      play(n);
      from += n;
    }
    return true;
  }

  private void play(int frames) {
    long queued = virtual != null ? virtual.pending() : SimAudio.nativeOutPending(out);
    long at = System.currentTimeMillis() * 1000L;
    if (virtual != null) {
      virtual.write(frames, true);
    } else {
      boolean mute = SimAudio.muted();
      if (muted == null || muted != mute) SimAudio.nativeOutVolume(out, 1, mute);
      muted = mute;
      SimAudio.nativeOutWrite(out, block, 0, frames * 4, true);
    }
    ShadowSimAudioTrack.STATS.addAndGet(1, frames);
    if (AudioTap.wanted()) AudioTap.offer(track, rate, 2, block, frames * 4, queued, at);
  }

  /** Waits until what was written has played. */
  void drain(Control control) throws InterruptedException {
    AudioTap.ended(track);
    for (long ms; control.on() && (ms = pendingMs()) > 0; ) Thread.sleep(Math.min(ms, 20));
  }

  /** Ends it, and what has not played yet. Its track goes on with the next output of the same number, or is released by its owner. */
  synchronized void close() {
    if (closed) return;
    closed = true;
    AudioTap.ended(track);
    if (virtual != null) {
      virtual.close();
    } else if (out != 0) {
      SimAudio.nativeOutPlay(out, false);
      SimAudio.nativeOutRelease(out);
    }
  }
}
