package dev.apksim.issues;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.system.Os;
import android.widget.TextView;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** #1455. Bound the self-post wait so even a deadlocking branch reports its result. */
public class Guard extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView result = new TextView(this);
    int pid = Process.myPid();
    int tid = Process.myTid();
    Handler main = new Handler(Looper.getMainLooper());
    try {
      if (pid != tid) {
        CountDownLatch posted = new CountDownLatch(1);
        main.post(() -> posted.countDown());
        result.setText((posted.await(400, TimeUnit.MILLISECONDS) ? "unexpected dispatch" : "self-post timed out")
            + " pid=" + pid + " tid=" + tid);
      } else {
        if (Os.gettid() != tid || Os.getpid() != pid) throw new AssertionError("main IDs disagree");
        int[] workers = new int[2];
        Thread[] threads = new Thread[2];
        for (int i = 0; i < 2; i++) {
          final int index = i;
          threads[i] = new Thread(() -> {
            int id = Process.myTid();
            if (id > 0 && id != pid && id == Os.gettid() && Process.myPid() == pid && id == Process.myTid())
              workers[index] = id;
          });
          threads[i].start();
        }
        for (Thread t : threads) t.join(2000);
        if (workers[0] == 0 || workers[1] == 0 || workers[0] == workers[1]) throw new AssertionError("worker IDs");
        result.setText("guard passed pid=" + pid + " tid=" + tid);
      }
    } catch (InterruptedException e) {
      throw new AssertionError(e);
    }
    setContentView(result);
  }
}
