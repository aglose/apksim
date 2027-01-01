package dev.apksim.sound;

import android.app.Activity;
import android.content.Intent;
import android.content.res.AssetFileDescriptor;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaDataSource;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.media.SoundPool;
import android.os.Bundle;
import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Plays a steady tone through MediaPlayer in each format, and in each way of the player and of SoundPool, for
 * scripts/sound-check.py to hear: a button for each, and the `do` extra of an intent does the same. Each format's tone has a pitch of its own. What
 * the app sees goes to the log under the tag Sound.
 */
public class Sounds extends Activity {
  private static final String[] WAYS = {
    "wav", "mp3", "ogg", "opus", "m4a", "movie", "webm", "flac", "loop", "pause", "resume", "seek", "speed", "quiet", "stop", "next", "early",
    "seek-fast", "slow", "source", "source-twice", "source-late", "source-stuck", "again", "kept", "beat", "late", "hole", "cut", "seek-end", "call",
    "effect", "effect-mp3", "effect-flac", "effects-loop", "effects-pause", "effects-resume", "effects-stop", "fast", "effects-steal",
    "effects-beat", "effects-opus", "effects-mp4", "effects-hole", "effects-slot", "effects-oldest", "effects-clock", "effects-late", "effects-big", "effects-gone", "effects-mix"
  };

  private final Handler handler = new Handler();
  private TextView state;
  private MediaPlayer player;
  private volatile boolean slow;
  private volatile boolean late;
  private volatile int reads;  // of 400 ms, once it is prepared; the rest take no time
  private SoundPool pool;
  private int stream;

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout column = new LinearLayout(this);
    column.setOrientation(LinearLayout.VERTICAL);
    state = new TextView(this);
    state.setText("Now: nothing");
    column.addView(state);
    LinearLayout row = null;
    for (String way : WAYS) {
      if (row == null || row.getChildCount() == 3) {  // all of them on a phone's screen: `tap-text` does not scroll
        row = new LinearLayout(this);
        column.addView(row);
      }
      Button b = new Button(this);
      b.setText(way);
      b.setOnClickListener(v -> act(way));
      row.addView(b);
    }
    ScrollView scroll = new ScrollView(this);
    scroll.addView(column);
    setContentView(scroll);
    onNewIntent(getIntent());
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    String way = intent.getStringExtra("do");
    if (way != null) act(way);
  }

  private void say(String text) {
    Log.i("Sound", text);
    runOnUiThread(() -> state.setText("Now: " + text));
  }

  private void act(String way) {
    say(way);
    switch (way) {
      case "wav" -> play(R.raw.wav, false, 1f);
      case "mp3" -> play(R.raw.mp3, false, 1f);
      case "ogg" -> play(R.raw.vorbis, false, 1f);
      case "opus" -> play(R.raw.opus, false, 1f);
      case "m4a" -> play(R.raw.aac, false, 1f);
      case "movie" -> play(R.raw.movie, false, 1f);
      case "loop" -> play(R.raw.short_wav, true, 1f);
      case "quiet" -> play(R.raw.wav, false, 0.1f);
      case "pause" -> player.pause();
      case "resume" -> player.start();
      case "seek" -> player.seekTo(1500);
      case "speed" -> player.setPlaybackParams(new PlaybackParams().setSpeed(2f));
      case "webm" -> play(R.raw.webm, false, 1f);
      case "flac" -> play(R.raw.flac, false, 1f);
      case "early" -> early();
      case "seek-fast" -> {
        player.pause();
        player.seekTo(2000);
        player.start();
      }
      case "slow" -> {
        play(R.raw.wav, false, 1f);
        player.setPlaybackParams(new PlaybackParams().setSpeed(0.5f));
      }
      case "source" -> source(false);
      case "source-twice" -> source(true);
      case "source-late" -> {
        reads = 2;
        source(false);
      }
      case "source-stuck" -> stuck();
      case "again" -> again();
      case "kept" -> kept();
      case "beat" -> play(R.raw.beat, true, 1f);
      case "late" -> play(R.raw.late, false, 1f);
      case "hole" -> play(R.raw.hole, false, 1f);
      case "cut" -> play(R.raw.cut, false, 1f);
      case "seek-end" -> {
        play(R.raw.late, false, 1f);  // silent where it begins, not where it ends
        handler.postDelayed(() -> player.seekTo(player.getDuration() - 100), 100);
      }
      case "call" -> call();
      case "stop" -> {
        player.release();
        player = null;
      }
      case "next" -> {
        MediaPlayer first = MediaPlayer.create(this, R.raw.short_wav);
        MediaPlayer second = MediaPlayer.create(this, R.raw.mp3);
        first.setNextMediaPlayer(second);
        first.setOnCompletionListener(p -> say("first completed, second playing=" + second.isPlaying()));
        first.start();
      }
      case "effect" -> effect(R.raw.effect_ogg, 0, 1f);
      case "effect-mp3" -> effect(R.raw.mp3, 0, 1f);
      case "effect-flac" -> effect(R.raw.flac, 0, 1f);
      case "effects-loop" -> effect(R.raw.effect_ogg, -1, 1f);
      case "fast" -> effect(R.raw.effect_ogg, 0, 2f);
      case "effects-beat" -> effect(R.raw.beat, -1, 1f);
      case "effects-opus" -> effect(R.raw.beat_opus, -1, 1f);
      case "effects-mp4" -> effect(R.raw.beat_mp4, -1, 1f);
      case "effects-hole" -> effect(R.raw.hole, 0, 1f);
      case "effects-steal" -> steal();
      case "effects-slot" -> slot();
      case "effects-late" -> lateLoop();
      case "effects-big" -> big();
      case "effects-gone" -> gone();
      case "effects-clock" -> clock();
      case "effects-oldest" -> oldest();
      case "effects-mix" -> mix();
      case "effects-pause" -> pool.autoPause();
      case "effects-resume" -> pool.autoResume();
      case "effects-stop" -> pool.stop(stream);
      default -> say("unknown: " + way);
    }
  }

  private void play(int res, boolean loop, float volume) {
    if (player != null) player.release();
    player = MediaPlayer.create(this, res);
    if (player == null) {
      say("MediaPlayer.create gave null");
      return;
    }
    say("playing " + player.getDuration() + " ms");
    player.setLooping(loop);
    player.setVolume(volume, volume);
    long start = SystemClock.elapsedRealtime();
    player.setOnCompletionListener(p -> say("completed after " + (SystemClock.elapsedRealtime() - start) + " ms, at " + p.getCurrentPosition() + " of " + p.getDuration()));
    player.start();
    handler.postDelayed(() -> {
      if (player != null && player.isPlaying()) Log.i("Sound", "position after 500 ms: " + player.getCurrentPosition());
    }, 500);
  }

  /** On the stream of a phone call, whose volume is turned down. */
  private void call() {
    if (player != null) player.release();
    AudioManager volumes = getSystemService(AudioManager.class);
    volumes.setStreamVolume(AudioManager.STREAM_VOICE_CALL, 1, 0);
    player = new MediaPlayer();
    player.setAudioStreamType(AudioManager.STREAM_VOICE_CALL);
    try (AssetFileDescriptor fd = getResources().openRawResourceFd(R.raw.wav)) {
      player.setDataSource(fd.getFileDescriptor(), fd.getStartOffset(), fd.getLength());
      player.prepare();
    } catch (IOException e) {
      say("" + e);
    }
    player.start();
  }

  /** Loads a sound, and plays it once the pool says that it is there. */
  private void effect(int res, int loops, float rate) {
    if (pool != null) pool.release();
    pool = new SoundPool.Builder().setMaxStreams(4)
        .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).build()).build();
    pool.setOnLoadCompleteListener((p, id, status) -> {
      stream = p.play(id, 1f, 1f, 1, loops, rate);
      say("loaded " + id + " status " + status + ", stream " + stream);
    });
    try (AssetFileDescriptor fd = getResources().openRawResourceFd(res)) {
      pool.load(fd, 1);
    } catch (IOException e) {
      say("" + e);
    }
  }

  /** One stream: a sound of a lower priority is refused, one of the same takes the place of the first, and is unloaded as it plays. */
  private void steal() {
    if (pool != null) pool.release();
    pool = new SoundPool.Builder().setMaxStreams(1).build();
    int[] ids = new int[2];
    pool.setOnLoadCompleteListener((p, id, status) -> {
      if (id != ids[1]) return;  // loaded in order
      int first = p.play(ids[0], 1f, 1f, 1, 0, 1f), refused = p.play(ids[1], 1f, 1f, 0, 0, 1f);
      handler.postDelayed(() -> say("steal: first " + (first != 0) + ", refused " + (refused == 0) + ", second "
          + (p.play(ids[1], 1f, 1f, 1, 0, 1f) != 0) + ", unloaded " + p.unload(ids[1])), 1000);
    });
    ids[0] = pool.load(this, R.raw.mp3, 1);
    ids[1] = pool.load(this, R.raw.effect_ogg, 1);
  }

  /** One stream: how long a sound of a lower priority is refused, which should be as long as the first one plays. */
  private void slot() {
    if (pool != null) pool.release();
    pool = new SoundPool.Builder().setMaxStreams(1).build();
    pool.setOnLoadCompleteListener((p, id, status) -> {
      p.play(id, 1f, 1f, 2, 0, 1f);
      long start = SystemClock.elapsedRealtime();
      handler.postDelayed(new Runnable() {
        @Override
        public void run() {
          if (p.play(id, 1f, 1f, 1, 0, 1f) == 0) handler.postDelayed(this, 5);
          else say("slot: free after " + (SystemClock.elapsedRealtime() - start) + " ms");
        }
      }, 5);
    });
    pool.load(this, R.raw.effect_ogg, 1);
  }

  /** Two streams of the same priority, and a third as the second, of 800 ms, ends: the first gives way. */
  private void oldest() {
    if (pool != null) pool.release();
    pool = new SoundPool.Builder().setMaxStreams(2).build();
    int[] ids = new int[2];
    pool.setOnLoadCompleteListener((p, id, status) -> {
      if (id != ids[1]) return;  // loaded in order
      p.play(ids[0], 1f, 1f, 1, 0, 1f);
      p.play(id, 1f, 1f, 1, 0, 1f);
      long start = SystemClock.elapsedRealtime();
      handler.postDelayed(() -> {
        p.play(id, 1f, 1f, 1, 0, 1f);
        say("oldest: after " + (SystemClock.elapsedRealtime() - start) + " ms");
      }, 770);
    });
    ids[0] = pool.load(this, R.raw.wav, 1);
    ids[1] = pool.load(this, R.raw.effect_ogg, 1);
  }

  /** As a loop goes on, four times: how long a stream of 769 ms has its place, the shortest. */
  private void clock() {
    if (pool != null) pool.release();
    pool = new SoundPool.Builder().setMaxStreams(2).build();
    long[] times = {0, 9999, 0};  // when it began, the shortest, how many
    pool.setOnLoadCompleteListener((p, id, status) -> {
      p.play(id, 1f, 1f, 3, -1, 1f);
      handler.postDelayed(new Runnable() {
        @Override
        public void run() {
          if (times[0] != 0) {
            if (p.play(id, 1f, 1f, 1, 0, 1f) == 0) {
              handler.postDelayed(this, 5);
              return;
            }
            times[1] = Math.min(times[1], SystemClock.elapsedRealtime() - times[0]);
            times[0] = 0;
            if (++times[2] == 4) {
              say("clock: free after " + times[1] + " ms");
              p.autoPause();
              return;
            }
            handler.postDelayed(this, 40);  // between two of the pool's looks at the clock
            return;
          }
          times[0] = SystemClock.elapsedRealtime();
          p.play(id, 1f, 1f, 2, 0, 1.04f);  // in the place of the one of priority 1
          handler.postDelayed(this, 5);
        }
      }, 330);
    });
    pool.load(this, R.raw.effect_ogg, 1);
  }

  /** A loop asked for in a sound's last moments, at four of them: how many go on, which a second sound in a pool of one tells. */
  private void lateLoop() {
    int[] on = {0};
    for (int i = 0; i < 4; i++) {
      int at = 750 + 10 * i;  // of 800
      SoundPool one = new SoundPool.Builder().setMaxStreams(1).build();
      one.setOnLoadCompleteListener((p, id, status) -> {
        int late = p.play(id, 1f, 1f, 2, 0, 1f);
        handler.postDelayed(() -> p.setLoop(late, -1), at);
        handler.postDelayed(() -> {
          if (p.play(id, 1f, 1f, 1, 0, 1f) == 0) on[0]++;
          p.release();
        }, 1300);
      });
      one.load(this, R.raw.effect_ogg, 1);
    }
    handler.postDelayed(() -> say("late: " + on[0] + " of 4 go on"), 2500);
  }

  /** Sixteen sounds of 1 MB, played once and unloaded: what of them stays in memory. */
  private void big() {
    if (pool != null) pool.release();
    File file = new File(getCacheDir(), "big.wav");
    int bytes = 1 << 20, rate = 384000;
    ByteBuffer b = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN);
    b.put("RIFF".getBytes()).putInt(36 + bytes).put("WAVEfmt ".getBytes()).putInt(16).putShort((short) 1).putShort((short) 1);
    b.putInt(rate).putInt(rate * 2).putShort((short) 2).putShort((short) 16).put("data".getBytes()).putInt(bytes);
    try (FileOutputStream out = new FileOutputStream(file)) {
      out.write(b.array());
    } catch (IOException e) {
      say("" + e);
    }
    long before = used();
    pool = new SoundPool.Builder().setMaxStreams(16).build();
    pool.setOnLoadCompleteListener((p, id, status) -> {
      p.play(id, 1f, 1f, 1, 0, 2f);  // 0.7 s
      p.unload(id);
    });
    for (int i = 0; i < 16; i++) pool.load(file.getPath(), 1);
    handler.postDelayed(() -> say("big: " + (used() - before >> 20) + " MB stay"), 4000);
  }

  /** How long a pool's sound takes to load behind sixty of a pool that has been released. */
  private void gone() {
    SoundPool old = new SoundPool.Builder().build();
    for (int i = 0; i < 60; i++) old.load(this, R.raw.vorbis, 1);
    old.release();
    long asked = SystemClock.elapsedRealtime();
    SoundPool one = new SoundPool.Builder().build();
    one.setOnLoadCompleteListener((p, id, status) -> {
      say("gone: loaded after " + (SystemClock.elapsedRealtime() - asked) + " ms");
      p.release();
    });
    one.load(this, R.raw.effect_ogg, 1);
  }

  private static long used() {
    for (int i = 0; i < 3; i++) System.gc();
    return Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory();
  }

  /** Four streams of a loud sound at once, louder than 16 bits hold until the volume, about a half, is applied. */
  private void mix() {
    if (pool != null) pool.release();
    AudioManager volumes = getSystemService(AudioManager.class);
    int most = volumes.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
    volumes.setStreamVolume(AudioManager.STREAM_MUSIC, most / 2, 0);
    say("mix: volume " + volumes.getStreamVolume(AudioManager.STREAM_MUSIC) + " of " + most);
    pool = new SoundPool.Builder().setMaxStreams(4)
        .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).build()).build();
    pool.setOnLoadCompleteListener((p, id, status) -> {
      for (int i = 0; i < 4; i++) p.play(id, 1f, 1f, 1, 0, 1f);
    });
    pool.load(this, R.raw.wav, 1);
  }

  /** Started twenty times while the app's own reader is stuck: how many threads wait for it. */
  private void stuck() {
    reads = 8;
    source(false);
    for (int i = 1; i <= 20; i++) {
      handler.postDelayed(player::pause, 200 + 40 * i);
      handler.postDelayed(player::start, 220 + 40 * i);
    }
    handler.postDelayed(() -> {
      int threads = 0;
      for (Thread t : Thread.getAllStackTraces().keySet()) if (t.getName().equals("apksim-media-sound")) threads++;
      say("stuck: " + threads + " threads");
    }, 1100);
  }

  /** A sound that goes on after its file's stated end of 1 s. */
  private byte[] longer() throws IOException {
    try (InputStream in = getResources().openRawResource(R.raw.webm)) {
      byte[] all = in.readAllBytes();
      int at = 0;
      while (all[at] != 0x44 || all[at + 1] != (byte) 0x89) at++;  // Duration
      if (all[at + 2] == (byte) 0x88) ByteBuffer.wrap(all).putDouble(at + 3, 1000);
      else ByteBuffer.wrap(all).putFloat(at + 3, 1000);
      return all;
    }
  }

  /** A sound that goes on after its file's stated end of 1 s, and the next one in the same player as soon as that has come. */
  private void again() {
    if (player != null) player.release();
    player = new MediaPlayer();
    try {
      byte[] all = longer();
      player.setDataSource(new MediaDataSource() {
        @Override public long getSize() { return all.length; }
        @Override public void close() {}
        @Override
        public int readAt(long position, byte[] buffer, int offset, int size) {
          if (position >= all.length) return -1;
          int n = (int) Math.min(size, all.length - position);
          System.arraycopy(all, (int) position, buffer, offset, n);
          return n;
        }
      });
      player.setOnCompletionListener(p -> {
        say("again: the first has ended");
        p.setOnCompletionListener(null);
        p.reset();
        try (AssetFileDescriptor next = getResources().openRawResourceFd(R.raw.wav)) {
          p.setDataSource(next);
          p.prepare();
          p.start();
        } catch (IOException e) {
          say("" + e);
        }
      });
      player.prepare();
      player.start();
    } catch (IOException e) {
      say("" + e);
    }
  }

  /** A sound that goes on after its end, with 32 MB behind it in a file with no name, which is read into memory: what stays of it in a player that is reset and kept. */
  private void kept() {
    if (player != null) player.release();
    File file = new File(getCacheDir(), "kept.webm");
    long before = used();
    player = new MediaPlayer();
    try (java.io.RandomAccessFile all = new java.io.RandomAccessFile(file, "rw")) {
      all.write(longer());
      all.setLength(32 << 20);
      file.delete();
      player.setDataSource(all.getFD());
      player.prepare();
    } catch (IOException e) {
      say("" + e);
      return;
    }
    player.setOnCompletionListener(p -> {
      say("kept: " + (used() - before >> 20) + " MB at its end");
      p.reset();
      handler.postDelayed(() -> say("kept: " + (used() - before >> 20) + " MB stay"), 1500);
    });
    player.start();
  }

  /** The app's own reader; [twice] is one so slow that a pause and a start come while it reads. */
  private void source(boolean twice) {
    if (player != null) player.release();
    slow = late = false;
    player = new MediaPlayer();
    try (InputStream in = getResources().openRawResource(R.raw.aac)) {
      byte[] all = in.readAllBytes();
      player.setDataSource(new MediaDataSource() {
        private int inside, most;
        @Override public long getSize() { return all.length; }
        @Override public void close() {}
        @Override
        public int readAt(long position, byte[] buffer, int offset, int size) {
          if (late && reads-- > 0) SystemClock.sleep(400);
          if (slow) {
            synchronized (this) {
              most = Math.max(most, ++inside);
            }
            SystemClock.sleep(150);
            synchronized (this) {
              inside--;
            }
            say("readers " + most);
          }
          if (position >= all.length) return -1;
          int n = (int) Math.min(size, all.length - position);
          System.arraycopy(all, (int) position, buffer, offset, n);
          return n;
        }
      });
    } catch (IOException e) {
      say("" + e);
    }
    player.setOnPreparedListener(p -> {
      slow = twice;
      late = true;
      p.start();
      if (!twice) return;
      handler.postDelayed(p::pause, 50);
      handler.postDelayed(p::start, 60);
    });
    player.prepareAsync();
  }

  /** A speed set before the player is prepared, which it keeps. */
  private void early() {
    if (player != null) player.release();
    player = new MediaPlayer();
    try (AssetFileDescriptor fd = getResources().openRawResourceFd(R.raw.mp3)) {
      player.setDataSource(fd.getFileDescriptor(), fd.getStartOffset(), fd.getLength());
      player.setPlaybackParams(new PlaybackParams().setSpeed(1.5f));
      player.prepare();
    } catch (IOException e) {
      say("" + e);
    }
    player.setOnSeekCompleteListener(p -> say("at " + p.getCurrentPosition()));
    player.start();
  }
}
