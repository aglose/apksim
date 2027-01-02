package android.preference;

import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import java.util.ArrayList;
import java.util.List;

/** The rows of a screen: its preferences, with those of each category after its heading. */
final class Rows extends BaseAdapter {
  private final PreferenceGroup group;
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final Runnable sync = this::sync;
  private List<Preference> rows = new ArrayList<>();
  private final List<String> types = new ArrayList<>();
  private boolean counted;

  Rows(PreferenceGroup group) {
    this.group = group;
    listen(group);
    sync();
  }
  private void listen(Preference p) {
    p.changed = this::notifyDataSetChanged;
    p.rebuilt = () -> {
      handler.removeCallbacks(sync);
      handler.post(sync);
    };
  }
  private void sync() {
    List<Preference> now = new ArrayList<>();
    flatten(now, group);
    rows = now;
    notifyDataSetChanged();
  }
  private void flatten(List<Preference> out, PreferenceGroup from) {
    from.sort();
    for (int i = 0; i < from.getPreferenceCount(); i++) {
      Preference p = from.getPreference(i);
      out.add(p);
      if (!counted && p.isRecycleEnabled()) kind(p, true);
      if (p instanceof PreferenceGroup g && g.isOnSameScreenAsChildren()) flatten(out, g);
      listen(p);
    }
  }
  private static String name(Preference p) { return p.getClass().getName() + " " + p.getLayoutResource() + " " + p.getWidgetLayoutResource(); }
  private int kind(Preference p, boolean add) {
    int at = types.indexOf(name(p));
    if (at < 0 && add) {
      types.add(name(p));
      at = types.size() - 1;
    }
    return at;
  }

  @Override public int getCount() { return rows.size(); }
  @Override public Preference getItem(int position) { return position < 0 || position >= rows.size() ? null : rows.get(position); }
  @Override public long getItemId(int position) { return position < 0 || position >= rows.size() ? Long.MIN_VALUE : getItem(position).id; }
  @Override public View getView(int position, View reuse, ViewGroup parent) {
    Preference p = getItem(position);
    return p.getView(getItemViewType(position) == IGNORE_ITEM_VIEW_TYPE ? null : reuse, parent);
  }
  @Override public boolean isEnabled(int position) { return position < 0 || position >= rows.size() || getItem(position).isSelectable(); }
  @Override public boolean areAllItemsEnabled() { return false; }
  @Override public boolean hasStableIds() { return true; }
  @Override public int getItemViewType(int position) {
    counted = true;
    Preference p = getItem(position);
    int kind = p.isRecycleEnabled() ? kind(p, false) : -1;
    return kind < 0 ? IGNORE_ITEM_VIEW_TYPE : kind;
  }
  @Override public int getViewTypeCount() {
    counted = true;
    return Math.max(1, types.size());
  }
}
