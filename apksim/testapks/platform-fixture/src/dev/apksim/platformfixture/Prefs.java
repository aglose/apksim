package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Part.log;

import android.app.AlertDialog;
import android.app.Fragment;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.Handler;
import android.preference.CheckBoxPreference;
import android.preference.DialogPreference;
import android.preference.EditTextPreference;
import android.preference.ListPreference;
import android.preference.MultiSelectListPreference;
import android.preference.Preference;
import android.preference.PreferenceActivity;
import android.preference.PreferenceFragment;
import android.preference.PreferenceManager;
import android.preference.PreferenceScreen;
import android.preference.SwitchPreference;
import android.view.View;
import android.widget.ListAdapter;
import android.widget.ListView;
import android.widget.TextView;
import java.util.ArrayDeque;
import java.util.List;
import java.util.TreeMap;
import java.util.TreeSet;

/** A settings screen with headers: goes through its preferences, their dialogs, a nested screen and a recreation, and logs it. */
public class Prefs extends PreferenceActivity {
  private static int stage;
  private final Handler handler = new Handler();
  private final ArrayDeque<Runnable> steps = new ArrayDeque<>();

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    log("- " + (getIntent().hasExtra(EXTRA_SHOW_FRAGMENT) ? "fragment" : "headers") + " " + (state != null) + " " + hasHeaders() + " " + isMultiPane());
  }
  @Override public void onBuildHeaders(List<Header> target) {
    loadHeadersFromResource(res("headers"), target);
    for (Header h : target) log("header " + h.getTitle(getResources()) + "|" + h.getSummary(getResources()) + "|" + h.fragment + "|" + (h.fragmentArguments == null ? null : h.fragmentArguments.getString("from")) + "|" + (h.intent == null ? null : h.intent.getAction() + h.intent.getData()) + "|" + (h.id == HEADER_ID_UNDEFINED));
  }
  @Override protected boolean isValidFragment(String name) { log("isValidFragment " + name); return name.startsWith("dev.apksim"); }
  private int res(String name) { return getResources().getIdentifier(name, "xml", getPackageName()); }

  @Override protected void onResume() {
    super.onResume();
    if (stage == 0) { stage = 1; plan0(); plan1(); }
    else if (stage == 3) { stage = 4; plan2(); }
    else return;
    handler.postDelayed(this::next, 500);
  }
  private void next() {
    Runnable r = steps.poll();
    if (r == null) return;
    r.run();
    handler.postDelayed(this::next, 300);
  }
  private void step(String name, Runnable r) { steps.add(() -> { log("- " + name); r.run(); }); }

  private void plan0() {
    step("list", () -> {
      rows(getListView());
      getListView().performItemClick(getListView().getChildAt(0), 0, getListAdapter().getItemId(0));
    });
  }

  private Main main() { return (Main) getFragmentManager().findFragmentById(getResources().getIdentifier("prefs", "id", "android")); }
  private Preference p(String key) { return main().findPreference(key); }
  private void click(String key) {
    ListView list = list();
    ListAdapter a = list.getAdapter();
    for (int i = 0; i < a.getCount(); i++) if (a.getItem(i) == p(key)) { list.performItemClick(list.getChildAt(i), i, a.getItemId(i)); return; }
    log("no row " + key);
  }
  private ListView list() { return main().getView().findViewById(android.R.id.list); }
  static void rows(ListView list) {
    ListAdapter a = list.getAdapter();
    log(a.getCount() + " rows, " + a.areAllItemsEnabled());
    for (int i = 0; i < a.getCount(); i++) {
      View v = list.getChildAt(i);
      if (v == null) { log("not shown " + i); continue; }
      TextView title = v.findViewById(android.R.id.title), summary = v.findViewById(android.R.id.summary);
      View box = v.findViewById(android.R.id.checkbox);
      if (box == null) box = v.findViewById(v.getResources().getIdentifier("switch_widget", "id", "android"));
      log("row " + title.getText() + "|" + (summary == null || summary.getVisibility() != View.VISIBLE ? "" : summary.getText()) + "|" + a.isEnabled(i) + v.isEnabled()
          + (box instanceof android.widget.Checkable ? "|" + ((android.widget.Checkable) box).isChecked() : ""));
    }
  }
  private void stored() {
    TreeMap<String, Object> all = new TreeMap<>(PreferenceManager.getDefaultSharedPreferences(this).getAll());
    if (all.get("days") instanceof java.util.Set) all.put("days", new TreeSet<>((java.util.Set<?>) all.get("days")));
    log("stored " + all);
  }
  private void press(String key, int button) { ((AlertDialog) ((DialogPreference) p(key)).getDialog()).getButton(button).performClick(); }

  private void plan1() {
    step("rows", () -> {
      log("title " + getTitle() + " " + main().getArguments().getString("from"));
      rows(list());
      stored();
      log("about " + p("about").getExtras().getString("kind") + " " + p("about").getOrder() + " " + p("size").getOrder() + " " + p("web").getFragment() + " " + p("web").getExtras().getInt("n"));
      log("types " + p("sync").getClass().getSimpleName() + " " + (p("more") instanceof PreferenceScreen) + " " + main().getPreferenceScreen().getPreferenceCount() + " " + main().getPreferenceScreen().getKey());
      PreferenceManager.setDefaultValues(this, res("inner"), false);
      log("defaults " + PreferenceManager.getDefaultSharedPreferencesName(this) + " " + getSharedPreferences(PreferenceManager.KEY_HAS_SET_DEFAULT_VALUES, 0).getAll());
    });
    step("toggle", () -> { click("sync"); });
    step("toggled", () -> { rows(list()); stored(); click("wifi"); click("sync"); click("wifi"); });
    step("both on", () -> { rows(list()); stored(); });
    step("refused", () -> {
      p("sync").setOnPreferenceChangeListener((q, v) -> { log("asked " + q.getKey() + " " + v); return false; });
      click("sync");
      log("still " + ((CheckBoxPreference) p("sync")).isChecked());
      p("sync").setOnPreferenceChangeListener(null);
      p("about").setOnPreferenceClickListener(q -> { log("clicked " + q); return true; });
      click("about");
    });
    step("edit", () -> { click("name"); });
    step("typed", () -> {
      EditTextPreference e = (EditTextPreference) p("name");
      log("dialog " + e.getDialog().isShowing() + " " + e.getDialogTitle() + " " + e.getEditText().getText() + " " + e.getEditText().isShown() + " " + e.getEditText().getFilters().length);
      e.getEditText().setText("somebody else");
      log("text " + e.getEditText().getText());
      press("name", AlertDialog.BUTTON_POSITIVE);
    });
    step("cancel", () -> { log("name " + ((EditTextPreference) p("name")).getText() + " " + ((EditTextPreference) p("name")).getDialog()); click("name"); });
    step("cancelled", () -> { ((EditTextPreference) p("name")).getEditText().setText("no"); press("name", AlertDialog.BUTTON_NEGATIVE); });
    step("size", () -> { stored(); click("size"); });
    step("pick", () -> {
      ListView l = ((AlertDialog) ((ListPreference) p("size")).getDialog()).getListView();
      log("choices " + l.getCount() + " at " + l.getCheckedItemPosition());
      l.performItemClick(l.getChildAt(1), 1, 1);
    });
    step("days", () -> {
      ListPreference s = (ListPreference) p("size");
      log("size " + s.getValue() + " " + s.getEntry() + " " + s.getSummary() + " " + s.findIndexOfValue("s") + " " + s.getDialog());
      click("days");
    });
    step("check", () -> {
      ListView l = ((AlertDialog) ((MultiSelectListPreference) p("days")).getDialog()).getListView();
      log("checked " + l.isItemChecked(0) + l.isItemChecked(1) + l.isItemChecked(2));
      l.performItemClick(l.getChildAt(0), 0, 0);
      l.performItemClick(l.getChildAt(1), 1, 1);
      press("days", AlertDialog.BUTTON_POSITIVE);
    });
    step("nested", () -> { log("days " + ((MultiSelectListPreference) p("days")).getValues()); stored(); click("more"); });
    step("inside", () -> {
      PreferenceScreen more = (PreferenceScreen) p("more");
      ListView l = more.getDialog().findViewById(android.R.id.list);
      rows(l);
      l.performItemClick(l.getChildAt(0), 0, 0);
      log("under " + p("under").isEnabled());
    });
    step("back", () -> { rows(((PreferenceScreen) p("more")).getDialog().findViewById(android.R.id.list)); ((PreferenceScreen) p("more")).getDialog().dismiss(); });
    step("change", () -> {
      log("closed " + ((PreferenceScreen) p("more")).getDialog());
      Preference extra = new Preference(this);
      extra.setTitle("Extra");
      extra.setKey("extra");
      extra.setSummary("Added");
      main().getPreferenceScreen().addPreference(extra);
      main().getPreferenceScreen().removePreference(p("web"));
      p("size").setEnabled(false);
      ((SwitchPreference) p("wifi")).setSummary("Seldom");
      log("order " + extra.getOrder() + " " + extra.isPersistent() + " " + p("web"));
    });
    step("recreate", () -> { rows(list()); click("name"); stage = 3; recreate(); });
  }

  private void plan2() {
    step("restored", () -> {
      EditTextPreference e = (EditTextPreference) p("name");
      log("open " + (e.getDialog() != null && e.getDialog().isShowing()));
      e.getDialog().dismiss();
      rows(list());
      click("web");
    });
    step("inner", () -> {
      Fragment f = getFragmentManager().findFragmentById(getResources().getIdentifier("prefs", "id", "android"));
      log(f.getClass().getSimpleName() + " " + f.getArguments().getInt("n") + " " + getFragmentManager().getBackStackEntryCount());
      rows(f.getView().findViewById(android.R.id.list));
      onBackPressed();
    });
    step("popped", () -> { log("main " + (main() != null) + " " + getFragmentManager().getBackStackEntryCount() + " " + hasHeaders() + " " + getTitle()); onBackPressed(); });
    step("headers", () -> { log("headers " + hasHeaders() + " " + getTitle() + " " + isFinishing()); onBackPressed(); log("finishing " + isFinishing()); });
  }

  public static class Main extends PreferenceFragment implements SharedPreferences.OnSharedPreferenceChangeListener {
    @Override public void onCreate(Bundle state) {
      super.onCreate(state);
      addPreferencesFromResource(getResources().getIdentifier("settings", "xml", getActivity().getPackageName()));
      log("created " + (state != null));
    }
    @Override public void onResume() { super.onResume(); getPreferenceManager().getSharedPreferences().registerOnSharedPreferenceChangeListener(this); }
    @Override public void onPause() { super.onPause(); getPreferenceManager().getSharedPreferences().unregisterOnSharedPreferenceChangeListener(this); }
    @Override public void onSharedPreferenceChanged(SharedPreferences s, String key) { log("changed " + key); }
    @Override public boolean onPreferenceTreeClick(PreferenceScreen screen, Preference p) { log("tree " + screen.getKey() + " " + p.getKey()); return super.onPreferenceTreeClick(screen, p); }
  }
  public static class Inner extends PreferenceFragment {
    @Override public void onCreate(Bundle state) {
      super.onCreate(state);
      addPreferencesFromResource(getResources().getIdentifier("inner", "xml", getActivity().getPackageName()));
    }
  }
}
