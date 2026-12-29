package dev.apksim.sound;

import android.app.Activity;
import android.content.Intent;
import android.content.res.AssetFileDescriptor;
import android.media.AudioManager;
import android.media.MediaDataSource;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.os.Bundle;
import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;
import java.io.InputStream;

/**
 * Plays a steady tone through MediaPlayer in each format, and in each way of the player, for scripts/sound-check.py to
 * hear: a button for each, and the `do` extra of an intent does the same. Each format's tone has a pitch of its own. What
 * the app sees goes to the log under the tag Sound.
 */
public class Sounds extends Activity {
  private static final String[] WAYS = {
    "wav", "mp3", "ogg", "opus", "m4a", "movie", "webm", "loop", "pause", "resume", "seek", "speed", "quiet", "stop", "next", "early",
    "seek-fast", "slow", "source", "source-twice", "source-late", "beat", "late", "hole", "cut", "seek-end", "call"
  };

  private final Handler handler = new Handler();
  private TextView state;
  private MediaPlayer player;
  private volatile boolean slow;
  private volatile boolean late;
  private volatile int reads;  // of 400 ms, once it is prepared; the rest take no time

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
