package dev.apksim.platformfixture;

import android.app.Activity;
import android.app.Fragment;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.AttributeSet;
import android.util.Log;
import android.view.LayoutInflater;
import android.view.Menu;
import android.view.MenuInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.LinearLayout;

/** A platform fragment that logs what is called on it. */
public class Part extends Fragment {
  static void log(String what) { Log.i("parts", what); }

  static Part of(String name) {
    Part p = new Part();
    Bundle b = new Bundle();
    b.putString("name", name);
    p.setArguments(b);
    return p;
  }

  private void say(String what) { log((getArguments() == null ? getTag() : getArguments().getString("name")) + " " + what); }
  private static String kept(Bundle state) { return state == null ? "" : " saved " + state.getString("mark"); }

  @Override public void onInflate(Context c, AttributeSet attrs, Bundle state) { super.onInflate(c, attrs, state); say("inflate"); }
  @Override public void onAttach(Context c) { super.onAttach(c); say("attach " + (getActivity() == c)); }
  @Override public void onCreate(Bundle state) {
    super.onCreate(state);
    say("create" + kept(state));
    if ("menu".equals(getTag())) setHasOptionsMenu(true);
    if ("nest".equals(getTag()) && state == null) getChildFragmentManager().beginTransaction().add(Part.of("child"), "child").commit();
  }
  @Override public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
    say("view " + (container != null));
    LinearLayout row = new LinearLayout(getActivity());
    EditText e = new EditText(getActivity());
    e.setId(77);
    row.addView(e);
    return row;
  }
  @Override public void onViewCreated(View v, Bundle state) { say("viewCreated " + (v == getView())); }
  @Override public void onActivityCreated(Bundle state) { super.onActivityCreated(state); say("activityCreated"); }
  @Override public void onViewStateRestored(Bundle state) { super.onViewStateRestored(state); say("restored '" + text().getText() + "'"); }
  @Override public void onStart() { super.onStart(); say("start"); }
  @Override public void onResume() { super.onResume(); say("resume " + isVisible() + isAdded()); }
  @Override public void onPause() { super.onPause(); say("pause"); }
  @Override public void onStop() { super.onStop(); say("stop"); }
  @Override public void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); out.putString("mark", getTag()); say("save"); }
  @Override public void onDestroyView() { super.onDestroyView(); say("destroyView"); }
  @Override public void onDestroy() { super.onDestroy(); say("destroy"); }
  @Override public void onDetach() { super.onDetach(); say("detach"); }
  @Override public void onHiddenChanged(boolean hidden) { say("hidden " + hidden); }
  @Override public void onActivityResult(int request, int result, Intent data) { say("result " + request + " " + result + " " + (data == null ? null : data.getAction())); }
  @Override public void onCreateOptionsMenu(Menu menu, MenuInflater inflater) { say("menu"); menu.add(0, 5, 0, "Pick"); }
  @Override public boolean onOptionsItemSelected(MenuItem item) { say("picked " + item.getTitle()); return true; }
  EditText text() { return getView().findViewById(77); }

  /** Answers its caller at once. */
  public static class Reply extends Activity {
    @Override protected void onCreate(Bundle state) {
      super.onCreate(state);
      setResult(RESULT_OK, new Intent("reply"));
      finish();
    }
  }
}
