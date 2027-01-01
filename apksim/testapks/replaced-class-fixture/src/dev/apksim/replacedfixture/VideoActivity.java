package dev.apksim.replacedfixture;

import android.app.Activity;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.FrameLayout;
import android.widget.VideoView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;

/** A VideoView that plays a file of three seconds (silence in a WAV, so no decoder is asked for) to its end. */
public class VideoActivity extends Activity {
  private long started;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    VideoView view = new VideoView(this);
    Say.line("VideoView made");
    view.setOnPreparedListener(p -> {
      Say.line("prepared, " + view.getDuration() + " ms");
      view.start();
      started = SystemClock.elapsedRealtime();
      view.postDelayed(() -> Say.line("playing " + view.isPlaying() + ", position moved "
          + (view.getCurrentPosition() > 0 && view.getCurrentPosition() < 3000)), 400);
    });
    view.setOnCompletionListener(p -> {
      long ms = SystemClock.elapsedRealtime() - started;
      Say.line("completed after its length " + (ms >= 2900));
      view.stopPlayback();
      Say.line("playing " + view.isPlaying());
      finishAndRemoveTask();
    });
    view.setOnErrorListener((p, what, extra) -> {
      Say.line("error " + what + " " + extra);
      return true;
    });
    FrameLayout root = new FrameLayout(this);
    root.addView(view, new FrameLayout.LayoutParams(-1, 600));
    setContentView(root);
    try {
      view.setVideoURI(Uri.fromFile(silence()));
    } catch (IOException e) {
      throw new IllegalStateException(e);
    }
  }

  private File silence() throws IOException {
    int data = 48000;  // 3 s of 8 kHz 16-bit mono
    File f = new File(getCacheDir(), "silence.wav");
    java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(44 + data).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    b.put("RIFF".getBytes()).putInt(36 + data).put("WAVEfmt ".getBytes()).putInt(16).putShort((short) 1).putShort((short) 1)
        .putInt(8000).putInt(16000).putShort((short) 2).putShort((short) 16).put("data".getBytes()).putInt(data);
    try (FileOutputStream out = new FileOutputStream(f)) {
      out.write(b.array());
    }
    return f;
  }
}
