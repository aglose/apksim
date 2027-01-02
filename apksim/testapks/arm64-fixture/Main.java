package dev.apksim.armprobe;

import android.app.Activity;
import android.os.Build;
import android.os.Bundle;
import android.widget.TextView;

/** Two workers calibrate sensor readings using an ARM64-only library. */
public final class Main extends Activity {
  private static native int calibrate(int[] samples);
  private static native double scale(long a, long b, long c, long d, long e, long f, long g, long h, double factor);
  private static native String label(String name);

  // Called back through JNI once per batch.
  private static int normalize(int total) {
    return total / 8 - 55;
  }

  private static int batch(int seed) {
    int[] samples = new int[16];
    for (int i = 0; i < samples.length; i++) samples[i] = seed + i;
    int value = calibrate(samples);
    for (int i = 0; i < samples.length; i++) {
      if (samples[i] != (seed + i) * 3 + 5) throw new AssertionError("array write");
    }
    if (value != 6 * seed) throw new AssertionError("callback");
    // The last two longs arrive on the stack. Keep significant bits above bit 32.
    double result = scale(1, 2, 3, 4, 5, 6, 1L << 35, value, 0.25);
    if (result != ((1L << 35) + 21 + value) * 0.25) throw new AssertionError("ABI");
    return value;
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    System.loadLibrary("sensor");
    int[] sums = new int[2];
    Thread[] workers = new Thread[2];
    for (int i = 0; i < workers.length; i++) {
      int index = i;
      workers[i] = new Thread(() -> {
        for (int j = 1; j <= 8; j++) sums[index] += batch(index * 8 + j);
      });
      workers[i].start();
    }
    try {
      for (Thread worker : workers) {
        worker.join(10000);
        if (worker.isAlive()) throw new AssertionError("worker timeout");
      }
    } catch (InterruptedException e) {
      throw new AssertionError(e);
    }
    if (sums[0] != 216 || sums[1] != 600) throw new AssertionError("totals");
    TextView text = new TextView(this);
    text.setText(label("rosneS") + " total " + (sums[0] + sums[1]) + " " + Build.SUPPORTED_ABIS[0]);
    setContentView(text);
  }
}
