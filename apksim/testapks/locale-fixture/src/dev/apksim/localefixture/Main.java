package dev.apksim.localefixture;

import android.app.Activity;
import android.app.LocaleManager;
import android.os.Build;
import android.os.Bundle;
import android.os.LocaleList;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.Locale;

public class Main extends Activity {
  private LocaleManager lm;
  private TextView seen;
  private String firstSystem;
  private boolean cleared;
  private long changedAt;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    // scripts/check-launch-locale.sh: -Dlocalefixture.setLocale=TAG sets the app's own locale, as an app's
    // LocaleManager.setApplicationLocales does, and the slot keeps it for the next launch.
    String own = System.getProperty("localefixture.setLocale");
    if (own != null) getSystemService(LocaleManager.class).setApplicationLocales(LocaleList.forLanguageTags(own));
    String live = System.getProperty("localefixture.live");
    if (own != null || live == null) {
      finish();
      return;
    }
    // scripts/check-live-locale.py: -Dlocalefixture.live=TAG keeps this activity up, with its app locale set to TAG. It
    // shows the locales it sees, and reads them again on a timer while attached (a device locale change does not recreate
    // it while the app has its own locale). TAG+clear: once the system locale has changed, the app clears its own locale,
    // as an app that resets its choice on a device change would.
    lm = getSystemService(LocaleManager.class);
    // Set once, when the activity is first made: a recreate must not set it again.
    if (state == null) lm.setApplicationLocales(LocaleList.forLanguageTags(live.split("\\+")[0]));
    clearOnChange = live.endsWith("+clear");
    seen = new TextView(this);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.addView(seen);
    setContentView(root);
    seen.post(new Runnable() {
      private String last;

      @Override
      public void run() {
        if (!seen.isAttachedToWindow()) return;
        String now = describe();
        if (!now.equals(last)) {
          seen.setText(now);
          last = now;
        }
        seen.postDelayed(this, 200);
      }
    });
  }

  private boolean clearOnChange;

  /** The locales as the app sees them: LocaleManager's system and app locales, and the configuration's. */
  private String describe() {
    String system = Build.VERSION.SDK_INT >= 33 ? lm.getSystemLocales().get(0).toLanguageTag() : "n/a";
    if (firstSystem == null) firstSystem = system;
    if (clearOnChange && !cleared && !system.equals(firstSystem)) {
      if (changedAt == 0) changedAt = System.currentTimeMillis();
      if (System.currentTimeMillis() - changedAt >= 2000) {  // a while after the change, so the app's own locale is seen first
        cleared = true;
        lm.setApplicationLocales(new LocaleList());
      }
    }
    LocaleList app = lm.getApplicationLocales();
    String appTag = app.isEmpty() ? "-" : app.get(0).toLanguageTag();
    Locale config = getResources().getConfiguration().getLocales().get(0);
    return "live: system=" + system + " app=" + appTag + " config=" + config.toLanguageTag()
        + " greeting=" + getString(R.string.greeting);
  }
}
