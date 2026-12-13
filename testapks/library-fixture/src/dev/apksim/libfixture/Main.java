package dev.apksim.libfixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;
import com.google.common.base.Joiner;
import java.util.Arrays;

/**
 * Library fixture (scripts/library-fixture-check.sh): the app brings its own com.google.common.base.Joiner, which
 * differs from the Guava apksim itself runs on. On a device an app sees only the framework, so its own copy must be
 * the one that answers. A failure throws, so the launch ends with the uncaught-exception status.
 */
public class Main extends Activity {
  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    String joined = new Joiner(", ", 1).join(Arrays.asList("a", "b"));
    if (!"app-joiner:a, b".equals(joined)) throw new IllegalStateException("libfixture: Joiner gave " + joined);
    Log.i("libfixture", "libfixture: ok (" + joined + ")");
    TextView text = new TextView(this);
    text.setText(joined);
    setContentView(text);
  }
}
