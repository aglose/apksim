package android.app;

import android.os.Bundle;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TabHost;
import android.widget.TabWidget;
import android.widget.TextView;

/** The standard tab strip and content frame, or the app's own layout with the same ids. */
@Deprecated
public class TabActivity extends ActivityGroup {
  private TabHost host;
  private String defaultTag;
  private int defaultIndex = -1;

  public TabHost getTabHost() {
    if (host == null) {
      TabHost root = new TabHost(this, null);
      root.setId(android.R.id.tabhost);
      LinearLayout column = new LinearLayout(this);
      column.setOrientation(LinearLayout.VERTICAL);
      TabWidget tabs = new TabWidget(this);
      tabs.setId(android.R.id.tabs);
      FrameLayout content = new FrameLayout(this);
      content.setId(android.R.id.tabcontent);
      column.addView(tabs, -1, -2);
      column.addView(content, new LinearLayout.LayoutParams(-1, 0, 1));
      root.addView(column);
      setContentView(root);
    }
    return host;
  }

  public TabWidget getTabWidget() { return getTabHost().getTabWidget(); }
  public void setDefaultTab(int index) { defaultIndex = index; defaultTag = null; }
  public void setDefaultTab(String tag) { defaultTag = tag; defaultIndex = -1; }

  @Override public void onContentChanged() {
    super.onContentChanged();
    host = findViewById(android.R.id.tabhost);
    if (host == null) throw new IllegalStateException("TabActivity requires a TabHost with id android.R.id.tabhost");
    host.setup(getLocalActivityManager());
  }
  @Override protected void onChildTitleChanged(Activity child, CharSequence title) {
    if (child == getCurrentActivity() && getTabHost().getCurrentTabView() instanceof TextView label) label.setText(title);
  }
  @Override protected void onPostCreate(Bundle state) {
    super.onPostCreate(state);
    if (getTabHost().getCurrentTab() == -1) host.setCurrentTab(0);
  }
  @Override protected void onRestoreInstanceState(Bundle state) {
    super.onRestoreInstanceState(state);
    String tag = state.getString("currentTab");
    if (tag != null) getTabHost().setCurrentTabByTag(tag);
    if (getTabHost().getCurrentTab() == -1) {
      if (defaultTag != null) host.setCurrentTabByTag(defaultTag);
      else host.setCurrentTab(defaultIndex);
    }
  }
  @Override protected void onSaveInstanceState(Bundle state) {
    super.onSaveInstanceState(state);
    String tag = getTabHost().getCurrentTabTag();
    if (tag != null) state.putString("currentTab", tag);
  }
}
