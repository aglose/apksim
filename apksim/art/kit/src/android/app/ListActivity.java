package android.app;

import android.os.Bundle;
import android.os.Handler;
import android.view.View;
import android.widget.ListAdapter;
import android.widget.ListView;

/** An activity around a list: its own, or the app's layout with a ListView named android.R.id.list. */
public class ListActivity extends Activity {
  protected ListAdapter mAdapter;
  protected ListView mList;
  private final Handler handler = new Handler();
  private boolean finishedStart;
  private final Runnable focus = this::focusable;
  private void focusable() { mList.focusableViewAvailable(mList); }

  protected void onListItemClick(ListView l, View v, int position, long id) {}
  @Override protected void onRestoreInstanceState(Bundle state) {
    ensure();
    super.onRestoreInstanceState(state);
  }
  @Override protected void onDestroy() {
    handler.removeCallbacks(focus);
    super.onDestroy();
  }
  @Override public void onContentChanged() {
    super.onContentChanged();
    View empty = findViewById(android.R.id.empty);
    mList = findViewById(android.R.id.list);
    if (mList == null) throw new RuntimeException("Your content must have a ListView whose id attribute is 'android.R.id.list'");
    if (empty != null) mList.setEmptyView(empty);
    mList.setOnItemClickListener((parent, v, position, id) -> onListItemClick((ListView) parent, v, position, id));
    if (finishedStart) setListAdapter(mAdapter);
    handler.post(focus);
    finishedStart = true;
  }
  public void setListAdapter(ListAdapter adapter) {
    synchronized (this) {
      ensure();
      mAdapter = adapter;
      mList.setAdapter(adapter);
    }
  }
  public void setSelection(int position) { mList.setSelection(position); }
  public int getSelectedItemPosition() { return mList.getSelectedItemPosition(); }
  public long getSelectedItemId() { return mList.getSelectedItemId(); }
  public ListView getListView() { ensure(); return mList; }
  public ListAdapter getListAdapter() { return mAdapter; }
  private void ensure() {
    if (mList == null) setContentView(android.R.layout.list_content);
  }
}
