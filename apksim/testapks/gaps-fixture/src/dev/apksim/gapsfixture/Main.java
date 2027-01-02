package dev.apksim.gapsfixture;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.FeatureInfo;
import android.media.MediaRecorder;
import android.net.Uri;
import android.os.Bundle;
import android.os.Process;
import android.telephony.SmsManager;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.TextView;
import java.io.File;
import java.util.Collections;
import java.util.TreeSet;

/**
 * Does one thing apksim lacks per gapsfixture://NAME link, or as it starts per system feature gapsfixture.NAME
 * (apksim --feature, for a check with no control channel), and nothing of them by itself.
 */
public final class Main extends Activity {
  static int pid;

  static void say(String line) {
    System.err.println("gapsfixture: " + line);
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    pid = Process.myPid();
    TextView t = new TextView(this);
    t.setText("gaps fixture");
    setContentView(t);
    TreeSet<String> all = new TreeSet<>(Collections.reverseOrder());  // web-* first, what ends the process after it
    for (FeatureInfo f : getPackageManager().getSystemAvailableFeatures()) {
      if (f.name != null && f.name.startsWith("gapsfixture.")) all.add(f.name.substring("gapsfixture.".length()));
    }
    for (String what : all) perform(what);
  }

  @Override
  protected void onNewIntent(Intent intent) {
    Uri u = intent.getData();
    if (u != null) perform(u.getHost());
  }

  private void perform(String what) {
    say("doing " + what);
    try {
      act(what);
    } catch (RuntimeException e) {
      if (what.equals("throw")) throw e;
      say(what + " threw " + e);
      return;
    }
    say("did " + what);
  }

  private WebView web() {
    WebView w = new WebView(this);
    w.setWebViewClient(new WebViewClient() {
      @Override
      public void onPageFinished(WebView view, String url) {
        say("onPageFinished " + url);
      }
    });
    return w;
  }

  private void act(String what) {
    switch (what) {
      case "processes":
        startService(new Intent(this, Parts.Remote.class));
        startService(new Intent(this, Parts.Isolated.class));
        sendBroadcast(new Intent(this, Parts.Receiver.class));
        say("provider type " + getContentResolver().getType(Uri.parse("content://dev.apksim.gapsfixture.sync/x")));
        break;
      case "web-blank":  // a view made and warmed up: no page asked for
        web().loadUrl("about:blank");
        break;
      case "web-url":
        web().loadUrl("https://example.com/");
        break;
      case "web-file":
        web().loadUrl("file:///android_asset/page.html");
        break;
      case "web-headers":
        web().loadUrl("https://example.com/", Collections.singletonMap("X-A", "b"));
        break;
      case "web-data":
        web().loadData("<p>hello</p>", "text/html", "utf-8");
        break;
      case "web-base":
        web().loadDataWithBaseURL("https://example.com/", "<p>hello</p>", "text/html", "utf-8", null);
        break;
      case "web-post":
        web().postUrl("https://example.com/", new byte[] {1});
        break;
      case "sms":
        SmsManager.getDefault().sendTextMessage("5551234", null, "hello", null, null);
        break;
      case "recorder":
        record();
        break;
      case "missing":
        say("missing returned " + Native.missing());
        break;
      case "crash":
        Native.crash();
        break;
      case "gles-crash":
        Gles.crash();
        break;
      case "gles-abort":
        Gles.abort();
        break;
      case "gles-lookup":
        Native.lookup();
        say("found EGL");
        break;
      case "abort":
        Native.abort();
        break;
      case "no-library":
        System.loadLibrary("notintheapk");
        break;
      case "syscall":
        say("syscall returned " + Native.syscall());
        break;
      case "throw":
        throw new IllegalStateException("thrown by the fixture");
      default:
        say("unknown " + what);
    }
  }

  private void record() {
    File f = new File(getCacheDir(), "sound.m4a");
    MediaRecorder r = new MediaRecorder();
    r.setAudioSource(MediaRecorder.AudioSource.MIC);
    r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
    r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
    r.setOutputFile(f.getPath());
    try {
      r.prepare();
    } catch (java.io.IOException e) {
      throw new IllegalStateException(e);
    }
    r.start();
    r.stop();
    r.release();
    say("recorded " + (f.exists() ? f.length() + " bytes" : "no file"));
  }

  /** Imports OpenGL ES, which its calls need and a Mac may lack (scripts/gles-check.py). */
  static final class Gles {
    static {
      System.loadLibrary("gapsgles");
    }

    static native void crash();

    static native void abort();
  }

  /** Loaded on its first use, so the other cases run without the library. */
  static final class Native {
    static {
      System.loadLibrary("gapsfixture");
    }

    static native int missing();

    static native void crash();

    static native void abort();

    static native void lookup();

    static native int syscall();
  }
}
