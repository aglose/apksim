package android.preference;

import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.LayoutInflater;
import android.view.View;
import android.view.Window;
import android.widget.AdapterView;
import android.widget.ListAdapter;
import android.widget.ListView;
import android.widget.TextView;

/** A screen of preferences. One inside another is a row that opens the inner one. */
public final class PreferenceScreen extends PreferenceGroup implements AdapterView.OnItemClickListener, DialogInterface.OnDismissListener {
  private ListAdapter adapter;
  private Dialog dialog;

  PreferenceScreen(Context context, AttributeSet attrs) { super(context, attrs, android.R.attr.preferenceScreenStyle); }

  public ListAdapter getRootAdapter() { return adapter == null ? adapter = onCreateRootAdapter() : adapter; }
  protected ListAdapter onCreateRootAdapter() { return new Rows(this); }
  public void bind(ListView list) {
    list.setOnItemClickListener(this);
    list.setAdapter(getRootAdapter());
    onAttachedToActivity();
  }
  @Override protected void onClick() {
    if (getIntent() != null || getFragment() != null || getPreferenceCount() == 0) return;
    show(null);
  }
  private static native int theme(Context context);
  private void show(Bundle state) {
    Context context = getContext();
    View child = LayoutInflater.from(context).inflate(context.getResources().getIdentifier("preference_list_fragment_material", "layout", "android"), null);
    View empty = child.findViewById(android.R.id.empty);
    if (empty != null) empty.setVisibility(View.GONE);
    bind(child.findViewById(android.R.id.list));
    Dialog d = dialog = new Dialog(context, theme(context));
    if (TextUtils.isEmpty(getTitle())) d.getWindow().requestFeature(Window.FEATURE_NO_TITLE);
    else d.setTitle(getTitle());
    d.setContentView(child);
    d.getWindow().setLayout(-1, -1);
    d.setOnDismissListener(this);
    if (state != null) d.onRestoreInstanceState(state);
    getPreferenceManager().screens.add(d);
    d.show();
  }
  @Override public void onDismiss(DialogInterface d) {
    dialog = null;
    getPreferenceManager().screens.remove(d);
  }
  public Dialog getDialog() { return dialog; }
  @Override public void onItemClick(AdapterView parent, View view, int position, long id) {
    if (parent instanceof ListView list) position -= list.getHeaderViewsCount();
    if (getRootAdapter().getItem(position) instanceof Preference p) p.performClick(this);
  }
  @Override protected boolean isOnSameScreenAsChildren() { return false; }

  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    if (dialog == null || !dialog.isShowing()) return above;
    State s = new State(above);
    s.dialog = dialog.onSaveInstanceState();
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (!(state instanceof State s)) {
      super.onRestoreInstanceState(state);
      return;
    }
    super.onRestoreInstanceState(s.getSuperState());
    show(s.dialog);
  }
  private static final class State extends BaseSavedState {
    Bundle dialog;
    State(Parcelable above) { super(above); }
    State(Parcel in) { super(in); dialog = in.readBundle(); }
    @Override public void writeToParcel(Parcel out, int flags) { super.writeToParcel(out, flags); out.writeBundle(dialog); }
    public static final Parcelable.Creator<State> CREATOR = new Parcelable.Creator<>() {
      @Override public State createFromParcel(Parcel in) { return new State(in); }
      @Override public State[] newArray(int size) { return new State[size]; }
    };
  }
}
