package dev.apksim.mic;

import android.Manifest;
import android.app.Activity;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.os.Bundle;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Listens to the microphone and shows what it heard, for scripts/mic-check.py. */
public class Listen extends Activity {
  private static final int RATE = 16000;
  private TextView heard;
  private int times;

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout rows = new LinearLayout(this);
    rows.setOrientation(LinearLayout.VERTICAL);
    rows.setPadding(0, 200, 0, 0);
    heard = new TextView(this);
    heard.setText("nothing yet");
    rows.addView(heard);
    button(rows, "Record", () -> new Thread(this::record, "recorder").start());
    setContentView(rows);
    requestPermissions(new String[] {Manifest.permission.RECORD_AUDIO}, 1);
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

  /** Of each second: how often the sound rises through zero, which is a tone's pitch, and its loudest sample. */
  private static String seconds(short[] sound, int n, int rate) {
    StringBuilder b = new StringBuilder();
    for (int from = 0; from + rate <= n; from += rate) {
      int hz = 0, peak = 0;
      for (int i = from; i < from + rate; i++) {
        if (i > from && sound[i - 1] < 0 && sound[i] >= 0) hz++;
        peak = Math.max(peak, Math.abs(sound[i]));
      }
      b.append(", ").append(hz).append(" Hz peak ").append(peak);
    }
    return b.toString();
  }
}
