package example.reader;

import android.app.Activity;
import android.app.Application;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.view.HapticFeedbackConstants;
import android.widget.Button;

/** Reads what guest-listener.jar listens for, often enough for --engine art to compile the calls. */
public final class Main extends Activity {
  public static final class App extends Application {
    @Override protected void attachBaseContext(Context base) {
      super.attachBaseContext(base);
      Settings.Secure.getString(base.getContentResolver(), Settings.Secure.ANDROID_ID);
    }
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    Button button = new Button(this);
    setContentView(button);
    for (int i = 0; i < 100; i++) button.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); // a View's
    if (read(200).length() != 16) throw new AssertionError("the answer");
    getPackageManager().getInstalledPackages(64);
    sendBroadcast(new Intent("example.reader.SENT"));
    if (getPackageManager().getSystemAvailableFeatures() == null) throw new AssertionError("features");
    ClipboardManager clipboard = getSystemService(ClipboardManager.class);
    clipboard.setPrimaryClip(ClipData.newPlainText("label", "text"));
    Thread other = new Thread(this::elsewhere);
    other.start();
    try {
      other.join();
    } catch (InterruptedException e) {
      throw new AssertionError(e);
    }
    System.err.println("reader: read");
  }

  private String read(int times) {
    String value = "";
    for (int i = 0; i < times; i++) value = Settings.Secure.getString(getContentResolver(), Settings.Secure.ANDROID_ID);
    return value;
  }

  private void elsewhere() { getSystemService(ClipboardManager.class).getPrimaryClip(); }
}
