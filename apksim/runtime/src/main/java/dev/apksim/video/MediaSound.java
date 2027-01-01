package dev.apksim.video;

import java.io.IOException;

/**
 * What a MediaPlayer's source sounds like ({@link ShadowSimMediaPlayer}). The player's clock leads: the sound starts at the
 * place it is told and runs beside it, and is placed again at each start, seek and resume. While nobody could hear it
 * ({@link SoundOut#heard}) nothing is read or decoded; a listener that comes later hears it from where the player then is.
 */
final class MediaSound {
  /** The player, asked from the sound's own thread. */
  interface Player {
    long positionMs();
    long durationMs();
    boolean looping();
    float left();
    float right();
    float speed();
    int stream();
  }

  /** A sound this far from the player's place is left as it is when the player starts (again): a loop runs through. */
  private static final int NEAR_MS = 150;

  private final MediaInput in;
  private final Player player;
  private final int track = SoundOut.track();
  /** What may still be played once the player's clock has come to the end: the sound began a moment after it. */
  private static final int TAIL_MS = 500;

  /** Held by the voice that reads: one replaced may still be in the app's own reader (MediaDataSource). */
  private final Object turn = new Object();

  private Voice voice;
  private int running;
  private boolean reading;  // guarded by [turn]
  private boolean closed;
  private volatile boolean unreadable;

  MediaSound(MediaInput in, Player player) {
    this.in = in;
    this.player = player;
  }

  /** Whether two places are next to each other; in a loop of [turn] ms, 0 for none, however many turns are between them. */
  static boolean near(double a, double b, long turn) {
    double apart = a - b;
    return Math.abs(turn > 0 ? Math.IEEEremainder(apart, turn) : apart) < NEAR_MS;
  }

  synchronized void play(long ms) {
    if (closed || unreadable) return;
    if (voice != null && voice.on() && !voice.last && voice.near(ms)) return;
    pause();
    voice = new Voice(ms);
    running++;
    Thread t = new Thread(voice, "apksim-media-sound");
    t.setDaemon(true);
    t.start();
  }

  /** Silence, now. */
  synchronized void pause() {
    if (voice != null) voice.on = false;
    voice = null;
    wake();
  }

  /** The player has come to the end: what is left of the sound, which began a moment after it, is still heard. */
  synchronized void finish() {
    if (voice != null) voice.last();
    wake();
  }

  private void wake() {
    AudioTap.wake();
    synchronized (turn) {
      turn.notifyAll();
    }
  }

  /** True when the end of it is still to be heard: a player that plays something else by then cuts it with {@link #pause}. */
  synchronized boolean close() {
    if (voice != null && !voice.last) pause();
    closed = true;
    if (running == 0) release();
    return voice != null;
  }

  private synchronized void left(Voice v) {
    if (voice == v) voice = null;
    if (--running == 0 && closed) release();
  }

  private void release() {
    AudioTap.released(track);
    try {
      in.close();
    } catch (IOException e) {
      // nothing is lost
    }
  }

  private final class Voice implements Runnable, SoundOut.Control {
    private final long start;
    volatile boolean on = true, last;
    private volatile long until = Long.MAX_VALUE;
    private volatile double place;  // of what was written last, in milliseconds of the sound's own time
    private volatile SoundOut out;
    private volatile boolean late;

    Voice(long start) {
      this.start = start;
      place = start;
    }

    @Override public boolean on() { return on && System.nanoTime() / 1_000_000 < until; }
    @Override public float left() { return player.left(); }
    @Override public float right() { return player.right(); }

    void last() {
      until = System.nanoTime() / 1_000_000 + TAIL_MS;
      last = true;
    }

    /** Whether it sounds as the player at [ms] should, a loop's end being next to its beginning. */
    boolean near(long ms) {
      SoundOut o = out;
      if (o == null) {  // it has not begun yet, or nobody listens: it begins where the player then is
        late = true;
        return true;
      }
      return MediaSound.near(place - o.pendingMs() * player.speed(), ms, player.looping() ? player.durationMs() : 0);
    }

    @Override
    public void run() {
      long asked = System.nanoTime();
      boolean mine = false;
      try {
        mine = await();
        if (System.nanoTime() - asked > 50_000_000) late = true;
        if (mine) sound(asked);
      } catch (InterruptedException e) {
        // nobody interrupts it
      } finally {
        synchronized (turn) {
          if (mine) reading = false;
          turn.notifyAll();
        }
        MediaSound.this.left(this);
      }
    }

    /** Waits until nobody else reads. False when this one was replaced first: an app's reader that blocks leaves one waiting, not one a start. */
    private boolean await() throws InterruptedException {
      synchronized (turn) {
        while (reading && on()) turn.wait(last ? Math.max(1, until - System.nanoTime() / 1_000_000) : 0);
        if (reading || !on()) return false;
        return reading = true;
      }
    }

    private void sound(long asked) {
      SoundReader reader = null;
      try {
        long from = start;
        int rate = 0;
        while (on()) {
          if (!SoundOut.heard()) {
            drop();
            if (last || !AudioTap.awaitListener(() -> on() && !last)) return;
            from = -1;
            continue;
          }
          if (reader == null) {
            reader = SoundReader.open(in);
            if (reader == null) {
              unreadable = true;
              System.err.println("[apksim] MediaPlayer: a sound that is not decoded here plays silently (docs/internals/media.md)");
              return;
            }
          }
          if (out == null) {
            // It took long to open. At the player's end already: a short sound is still heard, from its beginning.
            if (!last && System.nanoTime() - asked > NEAR_MS * 1_000_000L) late = true;
            // Placed again: at the start asked for, or where the player is now when nobody was listening until now.
            if (from < 0 || late) from = player.positionMs();
            late = false;
            reader.seek(from);
            place = from;
          }
          // A loop is as long as the player's clock has it: what a file holds after that (a codec's padding) or lacks (a movie's
          // shorter sound) would add up, turn by turn.
          boolean loop = player.looping() && !last && place > 0 && player.durationMs() > 0;
          double left = loop ? player.durationMs() - place : 0;
          short[] pcm = loop && left <= 0 ? null : reader.next();
          if (pcm == null) {
            if (out == null) return;
            if (loop) {
              if (left >= 1) {
                short[] silence = new short[(int) (Math.min(left, 100) * reader.rate / 1000)];
                if (!out.write(silence, 1, this)) return;
                place += silence.length * 1000.0 / reader.rate;
                if (left > 100) continue;
              }
              reader.seek(0);
              place = 0;
              continue;
            }
            out.drain(this);
            return;
          }
          // A speed is an output of that many more samples a second: the pitch follows it.
          int wanted = Math.max(1000, Math.round(reader.rate * player.speed()));
          if (out == null || wanted != rate) {
            if (out != null) out.drain(this);
            drop();
            out = new SoundOut(rate = wanted, player.stream(), track);
          }
          int channels = Math.min(2, reader.channels);
          pcm = SoundReader.stereo(pcm, reader.channels);
          double over = place + pcm.length / channels * 1000.0 / reader.rate - player.durationMs();
          if (loop && over >= 1) {
            pcm = java.util.Arrays.copyOf(pcm, Math.max(0, pcm.length - (int) (over * reader.rate / 1000) * channels));
          }
          if (!out.write(pcm, channels, this)) return;
          place += pcm.length / channels * 1000.0 / reader.rate;
        }
      } catch (IOException | RuntimeException e) {
        if (on) System.err.println("[apksim] MediaPlayer: its sound ended: " + e);
      } catch (InterruptedException e) {
        // nobody interrupts it
      } finally {
        drop();
        if (reader != null) reader.close();
      }
    }

    private void drop() {
      if (out != null) out.close();
      out = null;
    }
  }
}
