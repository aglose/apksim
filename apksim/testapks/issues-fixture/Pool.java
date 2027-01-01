package dev.apksim.issues;

import android.app.Activity;
import android.os.Bundle;
import android.widget.TextView;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** #1194. Picasso resizes an executor subclass, raising the core size first. */
public class Pool extends Activity {
  static final class Loader extends ThreadPoolExecutor {
    Loader() { super(3, 3, 0, TimeUnit.MILLISECONDS, new LinkedBlockingQueue<>()); }
    void resize() {
      setCorePoolSize(4);
      if (getMaximumPoolSize() != 3 || getCorePoolSize() != 4) throw new AssertionError();
      setMaximumPoolSize(4);
    }
  }
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    Loader pool = new Loader();
    pool.resize();
    pool.shutdown();
    TextView result = new TextView(this);
    result.setText("pool passed");
    setContentView(result);
  }
}
