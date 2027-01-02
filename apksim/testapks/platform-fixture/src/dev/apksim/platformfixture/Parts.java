package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Part.log;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Dialog;
import android.app.DialogFragment;
import android.app.Fragment;
import android.app.FragmentManager;
import android.app.ListFragment;
import android.app.LoaderManager;
import android.content.AsyncTaskLoader;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.Loader;
import android.os.Bundle;
import android.os.Handler;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.ListView;
import java.util.ArrayDeque;

/** Moves platform fragments through transactions, the back stack, dialogs, lists, loaders and a recreation, and logs it. */
public class Parts extends Activity implements LoaderManager.LoaderCallbacks<String> {
  private final Handler handler = new Handler();
  private final ArrayDeque<Runnable> steps = new ArrayDeque<>();
  private final Runnable next = this::next;
  private static boolean again;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (state != null) log("started by " + (getIntent() == null ? "nothing" : "its intent")); // what setIntent(null) said is forgotten
    log("- activity " + (state != null));
    setContentView(res("layout", "parts"));
    log("- content");
    getLoaderManager().initLoader(1, null, this);
  }
  @Override public void onAttachFragment(Fragment f) { log("onAttachFragment " + f.getTag()); }

  @Override protected void onResume() {
    super.onResume();
    if (steps.isEmpty()) plan();
    after(300);
  }
  private void next() {
    if (isFinishing() || !steps.isEmpty() && !hasWindowFocus() && !dialogOpen()) return;
    Runnable r = steps.poll();
    if (r == null) return;
    r.run();
    after(200);
  }
  /** One step waits at a time: on a slow machine the activity for a result ends before the step left by onResume has run. */
  private void after(int ms) {
    handler.removeCallbacks(next);
    handler.postDelayed(next, ms);
  }
  private boolean dialogOpen() { return getFragmentManager().findFragmentByTag("ask") != null; }
  private void step(String name, Runnable r) { steps.add(() -> { log("- " + name); r.run(); }); }
  private int res(String type, String name) { return getResources().getIdentifier(name, type, getPackageName()); }
  private FragmentManager fm() { return getFragmentManager(); }
  private void state() {
    StringBuilder s = new StringBuilder("state");
    for (Fragment f : fm().getFragments()) s.append(' ').append(f.getTag()).append(f.isHidden() ? "-" : "").append(f.isResumed() ? "+" : "");
    log(s + " / " + fm().getBackStackEntryCount());
  }

  private void plan() {
    if (again) {
      step("after", this::state);
      step("typed", () -> log("text " + ((Part) fm().findFragmentByTag("b")).text().getText() + " args " + fm().findFragmentByTag("b").getArguments().getString("name")));
      step("pop both", () -> { log("popped " + fm().popBackStackImmediate("first", FragmentManager.POP_BACK_STACK_INCLUSIVE)); state(); });
      step("back", () -> { onBackPressed(); log("finishing " + isFinishing()); });
      return;
    }
    step("add", () -> { fm().beginTransaction().add(res("id", "slot"), Part.of("a"), "a").commit(); log("committed " + fm().executePendingTransactions()); state(); });
    step("replace", () -> {
      fm().addOnBackStackChangedListener(() -> log("stack " + fm().getBackStackEntryCount()));
      ((Part) fm().findFragmentByTag("a")).text().setText("kept");
      log("id " + fm().beginTransaction().replace(res("id", "slot"), Part.of("b"), "b").addToBackStack("first").commit());
      fm().executePendingTransactions();
      state();
    });
    step("pop", () -> { fm().popBackStack(); });
    step("popped", this::state);
    step("hide", () -> { fm().beginTransaction().hide(fm().findFragmentByTag("a")).commitNow(); state(); fm().beginTransaction().show(fm().findFragmentByTag("a")).commitNow(); });
    step("detach", () -> { Fragment a = fm().findFragmentByTag("a"); fm().beginTransaction().detach(a).commitNow(); log(a.isDetached() + " " + a.getView()); fm().beginTransaction().attach(a).commitNow(); });
    step("result", () -> fm().findFragmentByTag("a").startActivityForResult(new Intent(this, Part.Reply.class), 12));
    step("nest", () -> { fm().beginTransaction().add(Part.of("nest"), "nest").commit(); fm().executePendingTransactions(); log("child " + (fm().findFragmentByTag("nest").getChildFragmentManager().findFragmentByTag("child").getParentFragment() != null)); });
    step("unnest", () -> { fm().beginTransaction().remove(fm().findFragmentByTag("nest")).commitNow(); state(); });
    step("list", () -> { Rows r = new Rows(); fm().beginTransaction().add(res("id", "slot"), r, "rows").commitNow(); log("rows " + r.getListAdapter().getCount() + " " + r.getListView().getAdapter().getCount()); });
    step("click", () -> { Rows r = (Rows) fm().findFragmentByTag("rows"); r.getListView().performItemClick(r.getListView().getChildAt(1), 1, 1); fm().beginTransaction().remove(r).commit(); });
    step("dialog", () -> new Ask().show(fm(), "ask"));
    step("asked", () -> { Ask a = (Ask) fm().findFragmentByTag("ask"); log("showing " + a.getDialog().isShowing() + " " + a.getShowsDialog() + " " + a.isCancelable()); a.getDialog().cancel(); });
    step("answered", () -> { log("ask " + fm().findFragmentByTag("ask")); state(); });
    step("loader", () -> { log("loader " + getLoaderManager().getLoader(1).isStarted()); getLoaderManager().restartLoader(1, null, this); });
    step("no container", () -> {
      try { fm().beginTransaction().add(12345, new Part(), "lost").commitNow(); } catch (IllegalArgumentException e) { log("refused"); }
    });
    step("deep", () -> {
      Fragment lost = fm().findFragmentByTag("lost");
      if (lost != null) fm().beginTransaction().remove(lost).commit();
      fm().beginTransaction().replace(res("id", "slot"), Part.of("b"), "b").addToBackStack("first").commit();
      fm().executePendingTransactions();
      ((Part) fm().findFragmentByTag("b")).text().setText("typed");
      fm().beginTransaction().add(Part.of("c"), "c").addToBackStack("second").commit();
      fm().executePendingTransactions();
      state();
    });
    step("recreate", () -> { again = true; setIntent(null); recreate(); });
  }

  public static class Rows extends ListFragment {
    @Override public void onActivityCreated(Bundle state) {
      super.onActivityCreated(state);
      setListAdapter(new ArrayAdapter<>(getActivity(), android.R.layout.simple_list_item_1, new String[]{"one", "two"}));
    }
    @Override public void onListItemClick(ListView l, View v, int position, long id) { log("clicked " + position + " " + l.getItemAtPosition(position)); }
  }

  public static class Ask extends DialogFragment {
    @Override public Dialog onCreateDialog(Bundle state) { log("onCreateDialog"); return new AlertDialog.Builder(getActivity()).setTitle("Sure?").setPositiveButton("Yes", null).create(); }
    @Override public void onCancel(DialogInterface d) { log("cancelled"); }
    @Override public void onDismiss(DialogInterface d) { super.onDismiss(d); log("dismissed"); }
  }

  @Override public Loader<String> onCreateLoader(int id, Bundle args) { log("onCreateLoader " + id); return new Slow(this); }
  @Override public void onLoadFinished(Loader<String> l, String data) { log("loaded " + data + " " + l.getId()); }
  @Override public void onLoaderReset(Loader<String> l) { log("reset " + l.getId()); }

  static class Slow extends AsyncTaskLoader<String> {
    private String data;
    Slow(Context c) { super(c); }
    @Override protected void onStartLoading() { if (data != null) deliverResult(data); else forceLoad(); }
    @Override public String loadInBackground() { return "data"; }
    @Override public void deliverResult(String d) { data = d; if (isStarted()) super.deliverResult(d); }
  }
}
