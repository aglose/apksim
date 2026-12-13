package dev.apksim.splitfixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;
import java.util.Arrays;

/**
 * Split fixture (scripts/split-fixture-check.sh): an app delivered as a base APK and splits, as Play installs it. The
 * German greeting is only in the language split, the xhdpi value only in the density split, the native library only in
 * the ABI splits and the Feature class only in the feature split's DEX. Launched with --locale de-DE on the phone
 * (xhdpi), each must come from its split; a failure throws, so the launch ends with the uncaught-exception status.
 */
public class Main extends Activity {
  static native int answer();

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    String greeting = getString(R.string.greeting);
    String density = getString(R.string.density_tag);
    System.loadLibrary("splitfixture");
    int nat = answer();
    String feature;
    try {
      feature = String.valueOf(Class.forName("dev.apksim.splitfixture.feature.Feature").getDeclaredConstructor().newInstance());
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("splitfixture: no feature class", e);
    }
    String[] splits = getApplicationInfo().splitNames;
    String line = "greeting=" + greeting + " density=" + density + " native=" + nat + " feature=" + feature
        + " splits=" + (splits == null ? "none" : String.join(",", sorted(splits)));
    if (!greeting.equals("Hallo") || !density.equals("xhdpi") || nat != 42 || !feature.equals("feature-ok") || splits == null) {
      throw new IllegalStateException("splitfixture: " + line);
    }
    Log.i("splitfixture", "splitfixture: ok " + line);
    TextView text = new TextView(this);
    text.setText(greeting);
    setContentView(text);
  }

  private static String[] sorted(String[] a) {
    String[] c = a.clone();
    Arrays.sort(c);
    return c;
  }
}
