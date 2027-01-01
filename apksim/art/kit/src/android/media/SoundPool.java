package android.media;

import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.os.Handler;
import android.os.Looper;
import java.io.FileDescriptor;

import java.io.IOException;
import java.util.HashMap;
import java.util.LinkedHashMap;

/** Decoded short samples shared by independently controlled playback streams. */
public class SoundPool {
  private static final int UNKNOWN_ERROR = Integer.MIN_VALUE;
  private final int streams;
  private int samples;
  private volatile OnLoadCompleteListener listener;
  private Handler handler;
  private volatile boolean released;

  public SoundPool(int maxStreams, int streamType, int srcQuality) { this(maxStreams); }
  private SoundPool(int streams) { if (streams <= 0) throw new IllegalArgumentException("Strictly positive value required for the maximum number of streams"); this.streams = streams; }

  private final HashMap<Integer, AudioOutput> sounds = new HashMap<>();
  private final LinkedHashMap<Integer, Stream> active = new LinkedHashMap<>();
  private int nextStream;

  private static final class Stream {
    final AudioOutput voice;
    int priority;
    boolean paused, auto;
    Stream(AudioOutput output, int priority) { voice = output; this.priority = priority; }
  }

  public int load(String path, int priority) {
    try (java.io.FileInputStream file = new java.io.FileInputStream(path)) {
      return load(file.getFD(), 0, Long.MAX_VALUE, priority);
    } catch (IOException error) { return 0; }
  }
  public int load(Context context, int resId, int priority) {
    try (AssetFileDescriptor afd = context.getResources().openRawResourceFd(resId)) {
      return load(afd, priority);
    } catch (IOException error) { return 0; }
  }
  public int load(AssetFileDescriptor afd, int priority) {
    if (afd == null) return 0;
    long length = afd.getDeclaredLength();
    return load(afd.getFileDescriptor(), afd.getStartOffset(), length < 0 ? Long.MAX_VALUE : length, priority);
  }
  public synchronized int load(FileDescriptor fd, long offset, long length, int priority) {
    if (released || fd == null || offset < 0 || length <= 0) return 0;
    int id = ++samples;
    MediaExtractor ex = new MediaExtractor();
    AudioOutput sample = new AudioOutput();
    try {
      ex.setDataSource(fd, offset, length);
      if (sample.load(ex)) sounds.put(id, sample);
    } catch (IOException ignored) {
      // Report an unsupported container through the same callback as a decoder failure.
    } finally { ex.release(); }
    int status = sounds.containsKey(id) ? 0 : UNKNOWN_ERROR;
    if (listener != null) handler.post(() -> {
      OnLoadCompleteListener current = listener;
      if (!released && current != null) current.onLoadComplete(this, id, status);
    });
    return id;
  }
  public final synchronized boolean unload(int id) { return sounds.remove(id) != null; }
  public final synchronized int play(int id, float left, float right, int priority, int loop, float rate) {
    AudioOutput sample = sounds.get(id);
    if (sample == null) return 0;
    int victim = 0;
    int lowest = priority;
    java.util.Iterator<java.util.Map.Entry<Integer, Stream>> it = active.entrySet().iterator();
    while (it.hasNext()) {
      java.util.Map.Entry<Integer, Stream> entry = it.next();
      Stream stream = entry.getValue();
      if (stream.voice.finished()) it.remove();
      else if (stream.priority < lowest || (stream.priority == lowest && victim == 0)) {
        victim = entry.getKey();
        lowest = stream.priority;
      }
    }
    if (active.size() >= streams) {
      if (victim == 0) return 0;
      stop(victim);
    }
    active.put(++nextStream, new Stream(sample.stream(loop, rate, left, right), priority));
    return nextStream;
  }
  public final synchronized void pause(int id) {
    Stream s = active.get(id);
    if (s != null) { s.voice.pause(); s.paused = true; s.auto = false; }
  }
  public final synchronized void resume(int id) {
    Stream s = active.get(id);
    if (s != null) { s.voice.resume(); s.paused = s.auto = false; }
  }
  public final synchronized void stop(int id) {
    Stream s = active.remove(id);
    if (s != null) s.voice.clear();
  }
  public final synchronized void autoPause() {
    for (Stream s : active.values()) if (!s.paused) { s.voice.pause(); s.paused = s.auto = true; }
  }
  public final synchronized void autoResume() {
    for (Stream s : active.values()) if (s.auto) { s.voice.resume(); s.paused = s.auto = false; }
  }
  public final synchronized void setVolume(int id, float left, float right) {
    Stream s = active.get(id);
    if (s != null) s.voice.volume(left, right);
  }
  public final synchronized void setPriority(int id, int priority) {
    Stream s = active.get(id);
    if (s != null) s.priority = priority;
  }
  public final synchronized void setLoop(int id, int loop) {
    Stream s = active.get(id);
    if (s != null) s.voice.loops(loop);
  }
  public final synchronized void setRate(int id, float rate) {
    Stream s = active.get(id);
    if (s != null) s.voice.speed(rate);
  }
  public synchronized void setOnLoadCompleteListener(OnLoadCompleteListener listener) {
    this.listener = listener;
    handler = listener == null ? null : new Handler(Looper.myLooper() != null ? Looper.myLooper() : Looper.getMainLooper());
  }
  public final synchronized void release() {
    released = true;
    for (Stream s : active.values()) s.voice.clear();
    active.clear();
    sounds.clear();
    listener = null;
  }

  public interface OnLoadCompleteListener { void onLoadComplete(SoundPool soundPool, int sampleId, int status); }

  public static class Builder {
    private int streams = 1;
    public Builder setMaxStreams(int maxStreams) throws IllegalArgumentException {
      if (maxStreams <= 0) throw new IllegalArgumentException("Strictly positive value required for the maximum number of streams");
      streams = maxStreams;
      return this;
    }
    public Builder setAudioAttributes(AudioAttributes attributes) throws IllegalArgumentException { if (attributes == null) throw new IllegalArgumentException("Invalid null AudioAttributes"); return this; }
    public Builder setAudioSessionId(int sessionId) { if (sessionId < 0) throw new IllegalArgumentException("Invalid session ID " + sessionId); return this; }
    public Builder setContext(Context context) { java.util.Objects.requireNonNull(context); return this; }
    public SoundPool build() { return new SoundPool(streams); }
  }
}
