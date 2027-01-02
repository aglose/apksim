package android.preference;

import android.R.attr;
import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.DialogInterface;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.LayoutInflater;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.TextView;

/** A preference that is changed in a dialog. */
public abstract class DialogPreference extends Preference implements DialogInterface.OnClickListener, DialogInterface.OnDismissListener, PreferenceManager.OnActivityDestroyListener {
  private CharSequence title, message, positive, negative;
  private Drawable icon;
  private int iconRes, layout, which;
  private Dialog dialog;

  public DialogPreference(Context context) { this(context, null); }
  public DialogPreference(Context context, AttributeSet attrs) { this(context, attrs, attr.dialogPreferenceStyle); }
  public DialogPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public DialogPreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.dialogTitle, attr.dialogMessage, attr.dialogIcon, attr.positiveButtonText, attr.negativeButtonText, attr.dialogLayout);
    title = v.string(attr.dialogTitle);
    if (title == null) title = getTitle();
    message = v.string(attr.dialogMessage);
    iconRes = v.res(attr.dialogIcon);
    positive = v.string(attr.positiveButtonText);
    negative = v.string(attr.negativeButtonText);
    layout = v.res(attr.dialogLayout);
    v.done();
  }

  public void setDialogTitle(CharSequence s) { title = s; }
  public void setDialogTitle(int res) { title = getContext().getString(res); }
  public CharSequence getDialogTitle() { return title; }
  public void setDialogMessage(CharSequence s) { message = s; }
  public void setDialogMessage(int res) { message = getContext().getString(res); }
  public CharSequence getDialogMessage() { return message; }
  public void setDialogIcon(Drawable d) { icon = d; }
  public void setDialogIcon(int res) { iconRes = res; }
  public Drawable getDialogIcon() {
    if (icon == null && iconRes != 0) icon = getContext().getDrawable(iconRes);
    return icon;
  }
  public void setPositiveButtonText(CharSequence s) { positive = s; }
  public void setPositiveButtonText(int res) { positive = getContext().getString(res); }
  public CharSequence getPositiveButtonText() { return positive; }
  public void setNegativeButtonText(CharSequence s) { negative = s; }
  public void setNegativeButtonText(int res) { negative = getContext().getString(res); }
  public CharSequence getNegativeButtonText() { return negative; }
  public void setDialogLayoutResource(int res) { layout = res; }
  public int getDialogLayoutResource() { return layout; }

  protected void onPrepareDialogBuilder(AlertDialog.Builder builder) {}
  @Override protected void onClick() { if (dialog == null || !dialog.isShowing()) showDialog(null); }
  protected void showDialog(Bundle state) {
    which = DialogInterface.BUTTON_NEGATIVE;
    AlertDialog.Builder b = new AlertDialog.Builder(getContext()).setTitle(title).setIcon(getDialogIcon()).setPositiveButton(positive, this).setNegativeButton(negative, this);
    View content = onCreateDialogView();
    if (content != null) {
      onBindDialogView(content);
      b.setView(content);
    } else b.setMessage(message);
    onPrepareDialogBuilder(b);
    getPreferenceManager().destroyed.add(this);
    Dialog d = dialog = b.create();
    if (state != null) d.onRestoreInstanceState(state);
    if (typed()) {
      Window w = d.getWindow();
      w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
    }
    d.setOnDismissListener(this);
    d.show();
  }
  boolean typed() { return false; }
  protected View onCreateDialogView() { return layout == 0 ? null : LayoutInflater.from(getContext()).inflate(layout, null); }
  protected void onBindDialogView(View view) {
    TextView t = view.findViewById(android.R.id.message);
    if (t == null) return;
    if (!TextUtils.isEmpty(message)) t.setText(message);
    t.setVisibility(TextUtils.isEmpty(message) ? View.GONE : View.VISIBLE);
  }
  @Override public void onClick(DialogInterface dialog, int which) { this.which = which; }
  @Override public void onDismiss(DialogInterface d) {
    getPreferenceManager().destroyed.remove(this);
    dialog = null;
    onDialogClosed(which == DialogInterface.BUTTON_POSITIVE);
  }
  protected void onDialogClosed(boolean positive) {}
  public Dialog getDialog() { return dialog; }
  @Override public void onActivityDestroy() { if (dialog != null && dialog.isShowing()) dialog.dismiss(); }

  @Override protected Parcelable onSaveInstanceState() {
    Parcelable above = super.onSaveInstanceState();
    if (dialog == null || !dialog.isShowing()) return above;
    Open s = new Open(above);
    s.dialog = dialog.onSaveInstanceState();
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    if (!(state instanceof Open s)) {
      super.onRestoreInstanceState(state);
      return;
    }
    super.onRestoreInstanceState(s.getSuperState());
    showDialog(s.dialog);
  }
  private static final class Open extends BaseSavedState {
    Bundle dialog;
    Open(Parcelable above) { super(above); }
    Open(Parcel in) { super(in); dialog = in.readBundle(); }
    @Override public void writeToParcel(Parcel out, int flags) { super.writeToParcel(out, flags); out.writeBundle(dialog); }
    public static final Parcelable.Creator<Open> CREATOR = new Parcelable.Creator<>() {
      @Override public Open createFromParcel(Parcel in) { return new Open(in); }
      @Override public Open[] newArray(int size) { return new Open[size]; }
    };
  }

  /** The value of a preference that does not store it. */
  static final class Kept extends BaseSavedState {
    String value;
    Kept(Parcelable above, String value) { super(above); this.value = value; }
    Kept(Parcel in) { super(in); value = in.readString(); }
    @Override public void writeToParcel(Parcel out, int flags) { super.writeToParcel(out, flags); out.writeString(value); }
    public static final Parcelable.Creator<Kept> CREATOR = new Parcelable.Creator<>() {
      @Override public Kept createFromParcel(Parcel in) { return new Kept(in); }
      @Override public Kept[] newArray(int size) { return new Kept[size]; }
    };
  }
}
