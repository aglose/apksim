package android.media;

/** One voice in the host mixer. All PCM stays on the host after submission. */
final class AudioOutput {
  native void write(Object data, int offsetBytes, int length, int encoding, int channels, boolean replace);
  native void play(float framesPerSecond, float left, float right, int position);
  native void pause();
  native void clear();
  native boolean load(MediaExtractor source);
  native AudioOutput stream(int loops, float speed, float left, float right);
  native boolean finished();
  native boolean draining();
  native void volume(float left, float right);
  native void speed(float speed);
  native void loops(int loops);
  native void resume();
  native boolean pump(MediaExtractor source, int positionMs, float speed, float left, float right, boolean seek);
}
