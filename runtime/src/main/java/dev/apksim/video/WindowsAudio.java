package dev.apksim.video;

import java.nio.ByteBuffer;
import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.LineUnavailableException;
import javax.sound.sampled.SourceDataLine;

/** Local PCM mirror of a VirtualOut track. A missing or stalled mixer must not stop a session. */
final class WindowsAudio {
  private final SourceDataLine line;
  private final byte[] buffer;

  private WindowsAudio(SourceDataLine line) {
    this.line = line;
    buffer = new byte[line.getBufferSize()];
  }

  static WindowsAudio open(int rate, int channels, int frames) {
    AudioFormat format = new AudioFormat(rate, 16, channels, true, false);
    try {
      SourceDataLine line = AudioSystem.getSourceDataLine(format);
      line.open(format, Math.max(frames, rate / 10) * channels * 2);
      return new WindowsAudio(line);
    } catch (LineUnavailableException | IllegalArgumentException | SecurityException e) {
      System.err.println("[apksim] No PCM output for " + format + ", using audio clock only: " + e);
      return null;
    }
  }

  void play(boolean on) {
    if (on) line.start(); else line.stop();
  }

  void flush() { line.flush(); }
  void close() { line.close(); }

  synchronized void write(ByteBuffer pcm, int bytes) {
    int n = Math.min(bytes, Math.min(buffer.length, line.available()));
    n -= n % line.getFormat().getFrameSize();
    if (n == 0) return;
    if (SimAudio.muted()) java.util.Arrays.fill(buffer, 0, n, (byte) 0);
    else pcm.duplicate().get(buffer, 0, n);
    line.write(buffer, 0, n);
  }
}
