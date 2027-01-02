package dev.apksim.webview;

import android.app.AlertDialog;
import android.content.Context;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.ArrayAdapter;
import java.util.function.IntConsumer;
import org.json.JSONArray;
import org.json.JSONObject;

/** The choices of a page's {@code <select>}, as Chromium shows them on a phone: a dialog with a list (SelectPopupDialog). */
final class SelectDialog {
  private SelectDialog() {}

  /** `chosen` is called once: with the option's place, or -1. */
  static void show(Context context, JSONObject m, IntConsumer chosen) {
    JSONArray options = m.optJSONArray("options");
    int n = options == null ? 0 : options.length();
    String[] labels = new String[n];
    for (int i = 0; i < n; i++) labels[i] = options.optJSONObject(i).optString("l");
    int[] choice = {-1};
    ArrayAdapter<String> list = new ArrayAdapter<>(context, android.R.layout.simple_list_item_single_choice, labels) {
      @Override public boolean isEnabled(int i) {
        return !options.optJSONObject(i).optBoolean("d");
      }

      @Override public boolean areAllItemsEnabled() {
        return false;
      }

      @Override public View getView(int i, View old, ViewGroup parent) {
        View v = super.getView(i, old, parent);
        v.setEnabled(isEnabled(i));
        return v;
      }
    };
    AlertDialog d = new AlertDialog.Builder(context).setSingleChoiceItems(list, m.optInt("at", -1), (dialog, which) -> {
      choice[0] = which;
      dialog.dismiss();
    }).create();
    d.setOnDismissListener(x -> chosen.accept(choice[0]));
    try {
      d.show();
    } catch (WindowManager.BadTokenException e) {  // a WebView of no activity: Chromium shows none either
      chosen.accept(-1);
    }
  }
}
