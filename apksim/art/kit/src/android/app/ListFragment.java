package android.app;

import android.os.Bundle;
import android.os.Handler;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ListAdapter;
import android.widget.ListView;
import android.widget.ProgressBar;
import android.widget.TextView;

/** A fragment that shows a list: its own layout, or the app's with a ListView named android.R.id.list. */
public class ListFragment extends Fragment {
  private static final int PROGRESS = 0x00ff0002, BOX = 0x00ff0003, EMPTY = 0x00ff0001;
  private final Handler handler = new Handler();
  private final Runnable focus = this::focusable;
  private ListAdapter adapter;
  private ListView list;
  private View empty, progress, box;
  private TextView standardEmpty;
  private CharSequence emptyText;
  private boolean shown;

  @Override public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
    android.content.Context c = getContext();
    int fill = ViewGroup.LayoutParams.MATCH_PARENT, wrap = ViewGroup.LayoutParams.WRAP_CONTENT;
    FrameLayout root = new FrameLayout(c);
    LinearLayout waiting = new LinearLayout(c);
    waiting.setId(PROGRESS);
    waiting.setOrientation(LinearLayout.VERTICAL);
    waiting.setVisibility(View.GONE);
    waiting.setGravity(Gravity.CENTER);
    waiting.addView(new ProgressBar(c, null, android.R.attr.progressBarStyleLarge), new FrameLayout.LayoutParams(wrap, wrap));
    root.addView(waiting, new FrameLayout.LayoutParams(fill, fill));
    FrameLayout holder = new FrameLayout(c);
    holder.setId(BOX);
    TextView none = new TextView(c);
    none.setId(EMPTY);
    none.setGravity(Gravity.CENTER);
    none.setTextAppearance(android.R.style.TextAppearance_Small);
    holder.addView(none, new FrameLayout.LayoutParams(fill, fill));
    ListView made = new ListView(c);
    made.setId(android.R.id.list);
    made.setDrawSelectorOnTop(false);
    holder.addView(made, new FrameLayout.LayoutParams(fill, fill));
    root.addView(holder, new FrameLayout.LayoutParams(fill, fill));
    root.setLayoutParams(new FrameLayout.LayoutParams(fill, fill));
    return root;
  }
  @Override public void onViewCreated(View view, Bundle state) {
    super.onViewCreated(view, state);
    ensure();
  }
  @Override public void onDestroyView() {
    handler.removeCallbacks(focus);
    list = null;
    shown = false;
    empty = progress = box = null;
    standardEmpty = null;
    super.onDestroyView();
  }
  private void focusable() { list.focusableViewAvailable(list); }
  public void onListItemClick(ListView l, View v, int position, long id) {}

  public void setListAdapter(ListAdapter adapter) {
    boolean had = this.adapter != null;
    this.adapter = adapter;
    if (list == null) return;
    list.setAdapter(adapter);
    if (!shown && !had) setListShown(true, getView().getWindowToken() != null);
  }
  public ListAdapter getListAdapter() { return adapter; }
  public ListView getListView() { ensure(); return list; }
  public void setSelection(int position) { ensure(); list.setSelection(position); }
  public int getSelectedItemPosition() { ensure(); return list.getSelectedItemPosition(); }
  public long getSelectedItemId() { ensure(); return list.getSelectedItemId(); }
  public void setEmptyText(CharSequence text) {
    ensure();
    if (standardEmpty == null) throw new IllegalStateException("Can't be used with a custom content view");
    standardEmpty.setText(text);
    if (emptyText == null) list.setEmptyView(standardEmpty);
    emptyText = text;
  }
  public void setListShown(boolean shown) { setListShown(shown, true); }
  public void setListShownNoAnimation(boolean shown) { setListShown(shown, false); }
  private void setListShown(boolean show, boolean animate) {
    ensure();
    if (progress == null) throw new IllegalStateException("Can't be used with a custom content view");
    if (shown == show) return;
    shown = show;
    View in = show ? box : progress, out = show ? progress : box;
    if (animate) {
      out.startAnimation(android.view.animation.AnimationUtils.loadAnimation(getContext(), android.R.anim.fade_out));
      in.startAnimation(android.view.animation.AnimationUtils.loadAnimation(getContext(), android.R.anim.fade_in));
    } else {
      out.clearAnimation();
      in.clearAnimation();
    }
    out.setVisibility(View.GONE);
    in.setVisibility(View.VISIBLE);
  }

  private void ensure() {
    if (list != null) return;
    View root = getView();
    if (root == null) throw new IllegalStateException("Content view not yet created");
    if (root instanceof ListView l) list = l;
    else {
      standardEmpty = root.findViewById(EMPTY);
      if (standardEmpty == null) empty = root.findViewById(android.R.id.empty);
      else standardEmpty.setVisibility(View.GONE);
      progress = root.findViewById(PROGRESS);
      box = root.findViewById(BOX);
      View raw = root.findViewById(android.R.id.list);
      if (raw == null) throw new RuntimeException("Your content must have a ListView whose id attribute is 'android.R.id.list'");
      if (!(raw instanceof ListView l)) throw new RuntimeException("Content has view with id attribute 'android.R.id.list' that is not a ListView class");
      list = l;
      if (empty != null) list.setEmptyView(empty);
      else if (emptyText != null) {
        standardEmpty.setText(emptyText);
        list.setEmptyView(standardEmpty);
      }
    }
    shown = true;
    list.setOnItemClickListener((parent, v, position, id) -> onListItemClick((ListView) parent, v, position, id));
    if (adapter != null) {
      ListAdapter a = adapter;
      adapter = null;
      setListAdapter(a);
    } else if (progress != null) setListShown(false, false);
    handler.post(focus);
  }
}
