package dev.apksim.issues;

import android.app.Activity;
import android.os.Bundle;
import android.os.Process;
import android.system.Os;
import android.widget.TextView;

/** #1190 and #1455. Only the parent library is loaded explicitly, from a worker. */
public class NativeIds extends Activity {
  private static native int nativeTid();
  private static native int nativeSdk();

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    int[] worker = new int[1];
    Thread thread = new Thread(() -> {
      System.loadLibrary("issueparent");
      int id = nativeTid();
      if (id == Process.myTid() && id == Os.gettid() && id != Process.myPid()) worker[0] = id;
    });
    thread.start();
    try {
      thread.join(5000);
    } catch (InterruptedException e) {
      throw new AssertionError(e);
    }
    int id = nativeTid();
    TextView result = new TextView(this);
    if (worker[0] > 0 && id > 0 && id == Process.myTid() && id == Os.gettid()) {
      String info = id == Process.myPid() ? "JNI agrees main=pid" : "JNI agrees main!=pid";
      result.setText(info + " sdk=" + nativeSdk() + " java=" + android.os.Build.VERSION.SDK_INT);
    } else {
      result.setText("JNI mismatch worker=" + worker[0] + " native=" + id + " managed=" + Process.myTid());
    }
    setContentView(result);
  }
}
