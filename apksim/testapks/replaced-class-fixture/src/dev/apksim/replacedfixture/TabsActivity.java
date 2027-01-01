package dev.apksim.replacedfixture;

import android.app.TabActivity;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.widget.TabHost;
import android.widget.TextView;

/** The deprecated TabActivity: its own layout, a tab of plain views and a tab that is an activity. */
@SuppressWarnings("deprecation")
public class TabsActivity extends TabActivity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    TabHost host = getTabHost();
    TabHost.TabContentFactory text = tag -> {
      TextView t = new TextView(this);
      t.setText(tag);
      return t;
    };
    host.addTab(host.newTabSpec("one").setIndicator("One").setContent(text));
    host.addTab(host.newTabSpec("two").setIndicator("Two").setContent(text));
    host.addTab(host.newTabSpec("child").setIndicator("Child").setContent(new Intent(this, Child.class)));
    if (getIntent().getBooleanExtra("stay", false)) return;  // the test APK, which looks at the tabs itself
    Handler main = new Handler(getMainLooper());
    main.postDelayed(() -> {
      Say.line("TabActivity's tabs " + getTabWidget().getTabCount() + ", in the window " + host.isAttachedToWindow()
          + ", laid out " + (getTabWidget().getHeight() > 0));
      host.setCurrentTabByTag("two");
      Say.line("tab " + host.getCurrentTabTag() + " shows " + (host.getCurrentView() instanceof TextView));
      host.setCurrentTabByTag("child");
      Say.line("tab " + host.getCurrentTabTag() + " holds "
          + (getCurrentActivity() == null ? null : getCurrentActivity().getClass().getSimpleName()));
      main.postDelayed(this::finishAndRemoveTask, 300);
    }, 300);
  }
}
