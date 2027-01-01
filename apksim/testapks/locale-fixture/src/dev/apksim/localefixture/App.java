package dev.apksim.localefixture;

import android.app.Application;
import android.app.LocaleManager;
import android.os.Build;
import android.util.Log;
import java.util.Locale;

public class App extends Application {
  @Override
  public void onCreate() {
    super.onCreate();
    Log.i("localefixture", "default=" + Locale.getDefault().toLanguageTag()
        + " configuration=" + getResources().getConfiguration().getLocales().get(0).toLanguageTag()
        + " greeting=" + getString(R.string.greeting));
    // The device's locale as LocaleManager reports it (API 33+), which an app's own locale must not change.
    if (Build.VERSION.SDK_INT >= 33) {
      Log.i("localefixture-system", "system=" + getSystemService(LocaleManager.class).getSystemLocales().get(0).toLanguageTag());
    }
  }
}
