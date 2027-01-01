package dev.apksim.mic;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaRecorder;
import android.graphics.Canvas;
import android.os.Bundle;
import android.view.Surface;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.IOException;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** Listens to the microphone and shows what it heard, for scripts/mic-check.py. */
public class Listen extends Activity {
  private static final int RATE = 16000;
  private TextView heard;
  private int times;
  private MediaRecorder memo;
  private boolean paused, stopsWhenDestroyed;
  private static MediaRecorder kept;  // as a service would, through process-death
  private static Surface film, keptFilm;
  private static String destroyed = "nothing yet";  // what the last activity's end came to

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout rows = new LinearLayout(this);
    rows.setOrientation(LinearLayout.VERTICAL);
    rows.setPadding(0, 200, 0, 0);
    heard = new TextView(this);
    heard.setText(destroyed);
    rows.addView(heard);
    button(rows, "Record", () -> new Thread(this::record, "recorder").start());
    button(rows, "Memo", () -> memo(MediaRecorder.AudioSource.MIC, false));
    button(rows, "Call", () -> memo(MediaRecorder.AudioSource.VOICE_CALL, false));
    button(rows, "Pause or go on", this::pause);
    button(rows, "End memo", this::endMemo);
    button(rows, "Read memo", () -> read(""));
    button(rows, "Stop when destroyed", () -> stopsWhenDestroyed = true);
    button(rows, "Film", () -> memo(MediaRecorder.AudioSource.MIC, true));
    button(rows, "Keep it", () -> {
      kept = memo;
      keptFilm = film;
      show("kept");
    });
    button(rows, "Forget it", this::forget);
    button(rows, "Stop kept", this::stopKept);
    button(rows, "File", this::file);
    button(rows, "Open another", () -> startActivity(new Intent(this, Listen.class)));
    setContentView(rows);
    requestPermissions(new String[] {Manifest.permission.RECORD_AUDIO}, 1);
  }

  @Override
  protected void onDestroy() {
    super.onDestroy();
    if (!stopsWhenDestroyed) return;
    try {
      memo.stop();
      memo.release();
      destroyed = "stopped when destroyed";
    } catch (RuntimeException e) {
      destroyed = "when destroyed: " + e;
    }
  }

  private void button(LinearLayout rows, String name, Runnable press) {
    Button b = new Button(this);
    b.setText(name);
    b.setAllCaps(false);
    b.setOnClickListener(v -> press.run());
    rows.addView(b);
  }

  private void show(String what) {
    runOnUiThread(() -> heard.setText(++times + ": " + what));
  }

  /** Three seconds of an AudioRecord. */
  private void record() {
    AudioRecord r = new AudioRecord(MediaRecorder.AudioSource.MIC, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, RATE);
    if (r.getState() != AudioRecord.STATE_INITIALIZED) {
      show("no microphone");
      return;
    }
    r.startRecording();
    short[] sound = new short[RATE * 3];
    int n = 0;
    for (int got = 1; n < sound.length && got > 0; n += Math.max(got, 0)) got = r.read(sound, n, sound.length - n);
    r.stop();
    r.release();
    show("AudioRecord, " + n + " samples" + seconds(sound, n, RATE));
  }

  /** A MediaRecorder, until endMemo(). */
  private void memo(int source, boolean video) {
    try {
      memo = new MediaRecorder(this);
      memo.setAudioSource(source);
      if (video) memo.setVideoSource(MediaRecorder.VideoSource.SURFACE);
      memo.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
      memo.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
      memo.setAudioSamplingRate(RATE);
      if (video) {
        memo.setVideoEncoder(MediaRecorder.VideoEncoder.H264);
        memo.setVideoSize(64, 64);
      }
      memo.setOutputFile(getFilesDir() + "/memo.m4a");
      memo.prepare();
      film = video ? memo.getSurface() : null;
      memo.start();
      if (video) draw(6);
      else show("memo, amplitude " + memo.getMaxAmplitude());
    } catch (IOException | RuntimeException e) {
      show("memo: " + e);
    }
  }

  /** Leaves the recorder collected and its finalizer not run: the one before it, of {@link #slow}, takes its time. */
  private void forget() {
    CountDownLatch began = new CountDownLatch(1);
    slow(began);
    boolean collected = false;
    try {
      for (int i = 0; i < 10 && !began.await(200, TimeUnit.MILLISECONDS); i++) System.gc();
      WeakReference<Object> recorder = new WeakReference<>(memo);
      memo = null;
      for (int i = 0; i < 10 && !(collected = recorder.get() == null); i++) System.gc();
    } catch (InterruptedException e) {
      throw new IllegalStateException(e);
    }
    show(began.getCount() == 0 && collected ? "forgotten" : "not collected");
  }

  private static void slow(CountDownLatch began) {
    new Object() {
      @Override
      protected void finalize() throws Throwable {
        began.countDown();
        Thread.sleep(6000);
      }
    };
  }

  private void draw(int pictures) {
    if (pictures == 0) {
      show("film");
      return;
    }
    picture(film, pictures);
    heard.postDelayed(() -> draw(pictures - 1), 50);
  }

  private static void picture(Surface film, int number) {
    Canvas canvas = film.lockCanvas(null);
    canvas.drawColor(0xff102030 + number * 0x101010);
    film.unlockCanvasAndPost(canvas);
  }

  /** What an app may still do with a recorder that it did not stop. */
  private void stopKept() {
    try {
      if (keptFilm != null) {
        if (!keptFilm.isValid() || kept.getSurface() != keptFilm) throw new IllegalStateException("its Surface is gone");
        picture(keptFilm, 9);
      }
      kept.pause();
      kept.resume();
      if (keptFilm != null) picture(keptFilm, 10);
      kept.stop();
      kept.release();
      show("stopped the one kept");
    } catch (RuntimeException e) {
      show("the one kept: " + e);
    }
  }

  private void file() {
    try {
      byte[] all = Files.readAllBytes(Paths.get(getFilesDir() + "/memo.m4a"));
      show("file of " + all.length + " bytes, " + Arrays.hashCode(all));
    } catch (IOException e) {
      show("file: " + e);
    }
  }

  private void pause() {
    if (paused) memo.resume();
    else memo.pause();
    paused = !paused;
  }

  private void endMemo() {
    int loudest = memo.getMaxAmplitude();
    memo.stop();
    memo.release();
    read(", amplitude " + loudest);
  }

  private void read(String more) {
    new Thread(() -> {
      try {
        short[] sound = new short[RATE * 60];
        int n = decode(getFilesDir() + "/memo.m4a", sound);
        show("MediaRecorder, " + n + " samples" + seconds(sound, n, RATE) + more);
      } catch (IOException | RuntimeException e) {
        show("memo: " + e);
      }
    }, "player").start();
  }

  /** The file's sound, of one channel at RATE. */
  private static int decode(String file, short[] sound) throws IOException {
    MediaExtractor movie = new MediaExtractor();
    movie.setDataSource(file);
    MediaFormat format = movie.getTrackFormat(0);
    movie.selectTrack(0);
    MediaCodec codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
    codec.configure(format, null, null, 0);
    codec.start();
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    int n = 0;
    for (boolean read = false; (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) == 0; ) {
      int in = read ? -1 : codec.dequeueInputBuffer(10_000);
      if (in >= 0) {
        int size = movie.readSampleData(codec.getInputBuffer(in), 0);
        read = size < 0;
        codec.queueInputBuffer(in, 0, Math.max(size, 0), Math.max(movie.getSampleTime(), 0), read ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
        movie.advance();
      }
      int out = codec.dequeueOutputBuffer(info, 10_000);
      if (out < 0) continue;
      ByteBuffer pcm = codec.getOutputBuffer(out);
      pcm.position(info.offset).limit(info.offset + info.size);
      ShortBuffer samples = pcm.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer();
      int count = Math.min(samples.remaining(), sound.length - n);
      samples.get(sound, n, count);
      n += count;
      codec.releaseOutputBuffer(out, false);
    }
    codec.release();
    movie.release();
    return n;
  }

  /** Of each second: how often the sound rises through zero, which is a tone's pitch, and its loudest sample. An encoder's noise is no tone. */
  private static String seconds(short[] sound, int n, int rate) {
    StringBuilder b = new StringBuilder();
    boolean low = false;
    for (int from = 0; from + rate <= n; from += rate) {
      int hz = 0, peak = 0;
      for (int i = from; i < from + rate; i++) {
        if (low && sound[i] > 500) hz++;
        if (Math.abs(sound[i]) > 500) low = sound[i] < 0;
        peak = Math.max(peak, Math.abs(sound[i]));
      }
      b.append(", ").append(hz).append(" Hz peak ").append(peak);
    }
    return b.toString();
  }
}
