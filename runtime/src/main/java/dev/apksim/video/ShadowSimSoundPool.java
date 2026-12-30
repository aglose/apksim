package dev.apksim.video;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowSoundPool;
import org.robolectric.util.ReflectionHelpers;

/**
 * SoundPool that loads and plays: Robolectric's only notes what was played, and never says that a sound has loaded, which
 * a game waits for. A sound is decoded once ({@link SoundReader}), on one thread for all, and OnLoadCompleteListener is
 * then called on the pool's looper; the streams are mixed at their own rates and volumes into one output ({@link SoundOut})
 * while any plays. As on a device: at most maxStreams at once, a new one taking the place of the oldest of the lowest
 * priority that is not above its own; the first megabyte of a sound is kept; play answers 0 for a sound not loaded yet.
 *
 * <p>In a test run Robolectric's record of what was played is kept and nothing is mixed: a stream is then only a number.
 */
@Implements(SoundPool.class)
public class ShadowSimSoundPool extends ShadowSoundPool {
  private static final int RATE = 48000, BLOCK = RATE / 100;
  private static final int SOUND_MAX = 1 << 20;  // bytes of PCM, as a device's

  private record Sound(short[] pcm, int channels, int rate) {}

  private static final class Stream {
    int id, priority, loop;
    Sound sound;
    double at;
    float left, right, rate;
    boolean paused, autoPaused;
    long when;  // the time at which [at] is where it is, while nobody listens
    long until;  // when what the output still holds of it has played, once it has ended
  }

  /** Decodes for every pool, one sound after another, as a device's does for each; it ends when there is nothing to do. */
  private static final java.util.concurrent.ThreadPoolExecutor DECODER = new java.util.concurrent.ThreadPoolExecutor(1, 1, 5,
      java.util.concurrent.TimeUnit.SECONDS, new java.util.concurrent.LinkedBlockingQueue<>(), r -> {
        Thread t = new Thread(r, "apksim-soundpool-load");
        t.setDaemon(true);
        return t;
      });

  static {
    DECODER.allowCoreThreadTimeOut(true);
  }

  private static final Sound SILENT = new Sound(new short[0], 1, RATE);  // of a kind not decoded here

  @RealObject private SoundPool real;
  private final Map<Integer, Sound> sounds = new ConcurrentHashMap<>();
  private final java.util.Set<Integer> loading = ConcurrentHashMap.newKeySet();
  private volatile SoundPool.OnLoadCompleteListener loaded;
  private volatile boolean muted;
  private volatile Handler handler;  // where the listener is called

  private final Object lock = new Object();
  // The rest is guarded by [lock].
  private final List<Stream> streams = new ArrayList<>();  // the oldest first
  private final List<Stream> ending = new ArrayList<>();  // mixed to their end, but still heard: each keeps its place
  private boolean clock;  // nobody listens: the streams go on by the clock
  private int max = 1;
  private int lastStream;
  private Thread mixer;
  private int track;  // one for the pool's life, 0 until it is heard
  private boolean released;

  @Implementation
  protected int native_setup(int maxStreams, Object weak, String opPackageName) {
    max = Math.max(1, maxStreams);
    return 0;
  }

  @Implementation
  @Override
  protected void setOnLoadCompleteListener(SoundPool.OnLoadCompleteListener listener) {
    super.setOnLoadCompleteListener(listener);
    Looper looper = Looper.myLooper();
    handler = new Handler(looper != null ? looper : Looper.getMainLooper());
    loaded = listener;
  }

  @Implementation
  @Override
  protected int load(String path, int priority) {
    try {
      MediaInput in = MediaInput.path(path);
      return load(id(() -> super.load(path, priority)), in);
    } catch (IOException e) {
      System.err.println("[apksim] SoundPool: error loading " + path + ": " + e.getMessage());
      return 0;
    }
  }

  @Implementation
  @Override
  protected int load(Context context, int resId, int priority) {
    MediaInput in = null;
    try {
      in = MediaInput.uri(context, new Uri.Builder().scheme("android.resource").authority(context.getPackageName())
          .appendPath(Integer.toString(resId)).build());
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] SoundPool: error loading resource " + resId + ": " + e);
      context.getResources().getValue(resId, new android.util.TypedValue(), true);  // throws for no such resource, as a device does
    }
    MediaInput found = in;
    return load(id(() -> super.load(context, resId, priority)), found);
  }

  /** Robolectric's own number for a sound; its lists are not for several threads. */
  private int id(java.util.function.IntSupplier load) {
    synchronized (lock) {
      return load.getAsInt();
    }
  }

  /** load(AssetFileDescriptor) and load(FileDescriptor, long, long). */
  @Implementation
  protected int _load(FileDescriptor fd, long offset, long length, int priority) {
    try {
      MediaInput in = MediaInput.descriptor(fd, offset, length);
      return load(id(() -> super.load("fd:" + offset, priority)), in);
    } catch (IOException e) {
      System.err.println("[apksim] SoundPool: error loading a descriptor: " + e.getMessage());
      return 0;
    }
  }

  private int load(int id, MediaInput in) {
    loading.add(id);
    DECODER.execute(() -> {
      Sound sound = null;
      try (in) {
        // One unloaded or released before its turn is not decoded: all pools wait for this one thread.
        sound = in == null || !loading.contains(id) ? null : decode(in);
      } catch (IOException | RuntimeException e) {
        System.err.println("[apksim] SoundPool: sound " + id + " could not be read: " + e);
      }
      if (sound != null) sounds.put(id, sound);
      boolean wanted = loading.remove(id);
      if (!wanted) sounds.remove(id);  // unloaded meanwhile
      int status = sound != null ? 0 : -1;
      Handler h = handler;
      if (h != null && wanted) {
        h.post(() -> {
          SoundPool.OnLoadCompleteListener listener = loaded;
          if (listener != null) listener.onLoadComplete(real, id, status);
        });
      }
    });
    return id;
  }

  private static Sound decode(MediaInput in) throws IOException {
    if (in.length() == 0) return null;
    try (SoundReader reader = SoundReader.open(in)) {
      if (reader == null) {
        System.err.println("[apksim] SoundPool: a sound that is not decoded here plays silently (docs/internals/media.md)");
        return SILENT;
      }
      reader.packed = true;
      short[] all = new short[1 << 14];
      int n = 0, channels = 0, rate = 0;
      for (short[] pcm; n < SOUND_MAX / 2 && (pcm = reader.next()) != null; ) {
        if (n > 0 && Math.min(2, reader.channels) != channels) break;
        channels = Math.min(2, reader.channels);
        rate = reader.rate;
        pcm = SoundReader.stereo(pcm, reader.channels);
        if (n + pcm.length > all.length) all = java.util.Arrays.copyOf(all, Math.max(all.length * 2, n + pcm.length));
        System.arraycopy(pcm, 0, all, n, pcm.length);
        n += pcm.length;
      }
      return n == 0 ? null : new Sound(java.util.Arrays.copyOf(all, Math.min(n, SOUND_MAX / 2)), channels, rate);
    }
  }

  @Implementation
  protected boolean unload(int soundID) {
    boolean was = loading.remove(soundID);
    return sounds.remove(soundID) != null || was;  // a stream of it plays on, as on a device
  }

  // The seven-argument _play (since Android 14) calls this one.
  @Implementation
  @Override
  protected int _play(int soundID, float leftVolume, float rightVolume, int priority, int loop, float rate) {
    if (System.getProperty("apksim.instrument") != null) {
      synchronized (lock) {
        super._play(soundID, leftVolume, rightVolume, priority, loop, rate);
      }
    }
    Sound sound = sounds.get(soundID);
    if (sound == null) return 0;
    synchronized (lock) {
      if (released) return 0;
      if (sound.pcm.length == 0 || !SoundOut.possible()) return ++lastStream;  // takes nobody's place
      long now = System.nanoTime();
      settle(now);
      ended(now);
      if (streams.size() + ending.size() >= max) {
        Stream least = java.util.stream.Stream.concat(streams.stream(), ending.stream())
            .min(java.util.Comparator.<Stream>comparingInt(s -> s.priority).thenComparingInt(s -> s.id)).get();  // the oldest of the lowest
        if (least.priority > priority) return 0;
        if (!ending.remove(least)) streams.remove(least);
      }
      Stream s = new Stream();
      s.id = ++lastStream;
      s.when = now;
      s.sound = sound;
      s.priority = priority;
      s.loop = loop;
      s.left = leftVolume;
      s.right = rightVolume;
      s.rate = speed(rate);
      streams.add(s);
      mix();
      return s.id;
    }
  }

  private static float speed(float rate) {
    return Math.max(0.5f, Math.min(2, rate));
  }

  private interface Change {
    void to(Stream s);
  }

  private void change(int id, Change c) {
    synchronized (lock) {
      settle(System.nanoTime());
      for (Stream s : streams) if (s.id == id) c.to(s);
      for (Stream s : ending) if (s.id == id) c.to(s);  // its priority; the rest is too late
      mix();
    }
  }

  @Implementation
  protected void stop(int streamID) {
    synchronized (lock) {
      streams.removeIf(s -> s.id == streamID);
      ending.removeIf(s -> s.id == streamID);
    }
  }

  @Implementation protected void pause(int streamID) { change(streamID, s -> s.paused = true); }
  @Implementation protected void resume(int streamID) { change(streamID, s -> s.paused = s.autoPaused = false); }
  @Implementation protected void setPriority(int streamID, int priority) { change(streamID, s -> s.priority = priority); }
  @Implementation protected void setLoop(int streamID, int loop) {
    synchronized (lock) {
      change(streamID, s -> s.loop = loop);
      if (loop == 0) return;
      long now = System.nanoTime();
      // Mixed to its end, but still heard: it goes on from there, behind what the output holds by now.
      if (ending.removeIf(s -> {
        if (s.id != streamID || now - s.until >= 0) return false;
        s.when = s.until;
        streams.add(s);
        return true;
      })) {
        streams.sort(java.util.Comparator.comparingInt(s -> s.id));
        mix();
      }
    }
  }

  @Implementation protected void setRate(int streamID, float rate) { change(streamID, s -> s.rate = speed(rate)); }

  @Implementation
  protected void _setVolume(int streamID, float leftVolume, float rightVolume) {
    change(streamID, s -> {
      s.left = leftVolume;
      s.right = rightVolume;
    });
  }

  /** PlayerBase's: the app may not be heard now, or may again. The streams go on. */
  @Implementation
  protected void _mute(boolean muting) {
    muted = muting;
  }

  @Implementation
  protected void autoPause() {
    synchronized (lock) {
      settle(System.nanoTime());
      for (Stream s : streams) if (!s.paused) s.paused = s.autoPaused = true;
    }
  }

  @Implementation
  protected void autoResume() {
    synchronized (lock) {
      settle(System.nanoTime());
      for (Stream s : streams) if (s.autoPaused) s.paused = s.autoPaused = false;
      mix();
    }
  }

  @Implementation
  protected void native_release() {
    loaded = null;
    loading.clear();
    sounds.clear();
    synchronized (lock) {
      released = true;
      streams.clear();
      ending.clear();
      lock.notifyAll();
      if (mixer == null && track != 0) AudioTap.released(track);  // or the mixer does
    }
  }

  // ---------------------------------------------------------------- the mixer

  /** Moves the streams to where they are at [now], before one begins or changes and at each turn of the mixer; under [lock]. */
  private void settle(long now) {
    streams.removeIf(s -> {
      if (now - s.when <= 0) return false;
      if (s.paused) {
        s.when = now;
      } else if (clock) {
        int frames = (int) Math.min(Integer.MAX_VALUE, (now - s.when) * RATE / 1_000_000_000L);
        s.when += frames * 1_000_000_000L / RATE;
        return !add(s, null, frames);
      }
      return false;
    });
  }

  /** Lets go of the streams whose end has been heard, and so of the sounds unloaded meanwhile; under [lock]. */
  private void ended(long now) {
    ending.removeIf(s -> now - s.until >= 0);
  }

  private boolean playing() {
    for (Stream s : streams) if (!s.paused) return true;
    return false;
  }

  /** Has the mixer run while a stream plays; under [lock]. */
  private void mix() {
    if (!playing()) return;
    if (mixer != null) {
      lock.notifyAll();
      return;
    }
    if (track == 0) track = SoundOut.track();
    AudioAttributes attributes = ReflectionHelpers.getField(real, "mAttributes");
    int stream = SoundOut.streamOf(attributes);
    mixer = new Thread(() -> mixing(stream), "apksim-soundpool");
    mixer.setDaemon(true);
    mixer.start();
  }

  private static final SoundOut.Control FULL = new SoundOut.Control() {
    @Override public boolean on() { return true; }
    @Override public float left() { return 1; }
    @Override public float right() { return 1; }
  };

  private void mixing(int stream) {
    SoundOut out = null;
    float[] sum = new float[BLOCK * 2];
    try {
      while (true) {
        boolean heard = SoundOut.heard();
        if (!heard && out != null) {
          // What it still held is not played: the streams are that far behind where they were mixed to.
          long played = System.nanoTime() + out.pendingMs() * 1_000_000;
          out.close();
          out = null;
          synchronized (lock) {
            for (Stream s : streams) if (!s.paused && s.at > 0) s.when = played;
            clock = true;
          }
        }
        synchronized (lock) {
          ended(System.nanoTime());
          if (!playing()) {
            // The output stays open for a moment: effects come one after another.
            if (!released) lock.wait(1000);
            ended(System.nanoTime());
            if (!playing()) return;
          }
          if (heard) {
            settle(System.nanoTime());
            clock = false;
            java.util.Arrays.fill(sum, 0);
            long until = System.nanoTime() + ((out == null ? 0 : out.pendingMs()) + BLOCK * 1000 / RATE) * 1_000_000;
            streams.removeIf(s -> {
              if (s.paused || add(s, sum, BLOCK)) return false;
              s.until = until;
              ending.add(s);
              return true;
            });
          } else {
            // Nobody could hear it: the streams go on, and end, by the clock.
            clock = true;
            settle(System.nanoTime());
            lock.wait(50);
            continue;
          }
        }
        if (out == null) out = new SoundOut(RATE, stream, track);
        if (muted) java.util.Arrays.fill(sum, 0);
        if (!out.write(sum, 2, FULL)) heardNothing(BLOCK);
      }
    } catch (InterruptedException e) {
      // Nobody does.
    } catch (RuntimeException | Error e) {
      System.err.println("[apksim] SoundPool: the output ended: " + e);
      synchronized (lock) {
        streams.clear();
      }
    } finally {
      if (out != null) out.close();
      synchronized (lock) {
        mixer = null;
        if (released) AudioTap.released(track);
        else mix();  // a stream that began meanwhile
      }
    }
  }

  /** An output that was refused: time passes all the same. */
  private static void heardNothing(int frames) throws InterruptedException {
    Thread.sleep(frames * 1000L / RATE);
  }

  /** Moves a stream on by [frames] of the output, adding what it plays to [sum] if there is one; false once it has ended. */
  private static boolean add(Stream s, float[] sum, int frames) {
    Sound sound = s.sound;
    int length = sound.pcm.length / sound.channels;
    double step = (double) sound.rate * s.rate / RATE;
    if (sum == null) {
      s.at += step * frames;
      while (s.at >= length) {
        if (s.loop == 0) return false;
        if (s.loop < 0) {
          s.at %= length;
          return true;
        }
        s.loop--;
        s.at -= length;
      }
      return true;
    }
    float left = Math.max(0, Math.min(1, s.left)), right = Math.max(0, Math.min(1, s.right));
    short[] pcm = sound.pcm;
    int c = sound.channels;
    for (int i = 0; i < frames; i++) {
      while (s.at >= length) {
        if (s.loop == 0) return false;
        if (s.loop > 0) s.loop--;
        s.at -= length;
      }
      int p = (int) s.at, q = p + 1 < length ? p + 1 : s.loop != 0 ? 0 : p;
      float f = (float) (s.at - p);
      sum[i * 2] += (pcm[p * c] * (1 - f) + pcm[q * c] * f) * left;
      sum[i * 2 + 1] += (pcm[p * c + c - 1] * (1 - f) + pcm[q * c + c - 1] * f) * right;
      s.at += step;
    }
    return true;
  }
}
