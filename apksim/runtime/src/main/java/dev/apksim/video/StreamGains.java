package dev.apksim.video;

import java.util.concurrent.ConcurrentHashMap;

/**
 * What each audio stream's volume does to the sound (issue 755): index / max, 0 while muted, set by apksim's
 * AudioManager at each change and multiplied into every AudioTrack of that stream, on the Mac's output and in the copy a
 * tab hears. A stream nobody has changed plays at 1. JDK types only: AudioManager runs in every app.
 */
public final class StreamGains {
  private StreamGains() {}

  private static final ConcurrentHashMap<Integer, Float> GAINS = new ConcurrentHashMap<>();

  public static void set(int stream, float gain) {
    Float before = GAINS.put(stream, gain);
    if ((before == null ? 1f : before) != gain) SimAudio.remuteAll();
  }

  static float get(int stream) {
    return GAINS.getOrDefault(stream, 1f);
  }
}
