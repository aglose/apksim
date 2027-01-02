package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import java.io.FileDescriptor;
import java.io.PrintWriter;

/** A fragment in a dialog of its own. */
public class DialogFragment extends Fragment implements DialogInterface.OnCancelListener, DialogInterface.OnDismissListener {
  public static final int STYLE_NORMAL = 0, STYLE_NO_TITLE = 1, STYLE_NO_FRAME = 2, STYLE_NO_INPUT = 3;

  private int style, theme, entry = -1;
  private boolean cancelable = true, shows = true, viewGone, dismissed, shownByUs;
  private Dialog dialog;

  public void setStyle(int style, int theme) {
    this.style = style;
    if (style == STYLE_NO_FRAME || style == STYLE_NO_INPUT) this.theme = android.content.res.Resources.getSystem().getIdentifier("Theme.DeviceDefault.Dialog.NoFrame", "style", "android");
    if (theme != 0) this.theme = theme;
  }
  public void show(FragmentManager manager, String tag) {
    dismissed = false;
    shownByUs = true;
    manager.beginTransaction().add(this, tag).commit();
  }
  public int show(FragmentTransaction transaction, String tag) {
    dismissed = false;
    shownByUs = true;
    transaction.add(this, tag);
    viewGone = false;
    return entry = transaction.commit();
  }
  public void dismiss() { dismiss(false); }
  public void dismissAllowingStateLoss() { dismiss(true); }
  private void dismiss(boolean loss) {
    if (dismissed) return;
    dismissed = true;
    shownByUs = false;
    if (dialog != null) {
      dialog.dismiss();
      dialog = null;
    }
    viewGone = true;
    if (entry >= 0) {
      getFragmentManager().popBackStack(entry, FragmentManager.POP_BACK_STACK_INCLUSIVE);
      entry = -1;
      return;
    }
    FragmentTransaction t = getFragmentManager().beginTransaction().remove(this);
    if (loss) t.commitAllowingStateLoss();
    else t.commit();
  }

  public Dialog getDialog() { return dialog; }
  public int getTheme() { return theme; }
  public void setCancelable(boolean cancelable) {
    this.cancelable = cancelable;
    if (dialog != null) dialog.setCancelable(cancelable);
  }
  public boolean isCancelable() { return cancelable; }
  public void setShowsDialog(boolean shows) { this.shows = shows; }
  public boolean getShowsDialog() { return shows; }

  @Override public void onAttach(Context context) {
    super.onAttach(context);
    if (!shownByUs) dismissed = false;
  }
  @Override public void onDetach() {
    super.onDetach();
    if (!shownByUs && !dismissed) dismissed = true;
  }
  @Override public void onCreate(Bundle state) {
    super.onCreate(state);
    shows = container == 0;
    if (state == null) return;
    style = state.getInt("android:style", STYLE_NORMAL);
    theme = state.getInt("android:theme", 0);
    cancelable = state.getBoolean("android:cancelable", true);
    shows = state.getBoolean("android:showsDialog", shows);
    entry = state.getInt("android:backStackId", -1);
  }
  @Override public LayoutInflater onGetLayoutInflater(Bundle state) {
    if (!shows) return super.onGetLayoutInflater(state);
    dialog = onCreateDialog(state);
    if (style == STYLE_NO_INPUT) dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
    if (style != STYLE_NORMAL) dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
    return super.onGetLayoutInflater(state).cloneInContext(dialog.getContext());
  }
  public Dialog onCreateDialog(Bundle state) { return new Dialog(getActivity(), getTheme()); }
  @Override public void onCancel(DialogInterface dialog) {}
  @Override public void onDismiss(DialogInterface dialog) { if (!viewGone) dismiss(true); }

  @Override public void onActivityCreated(Bundle state) {
    super.onActivityCreated(state);
    if (!shows) return;
    View view = getView();
    if (view != null) {
      if (view.getParent() != null) throw new IllegalStateException("DialogFragment can not be attached to a container view");
      dialog.setContentView(view);
    }
    dialog.setOwnerActivity(getActivity());
    dialog.setCancelable(cancelable);
    dialog.setOnCancelListener(this);
    dialog.setOnDismissListener(this);
    Bundle saved = state == null ? null : state.getBundle("android:savedDialogState");
    if (saved != null) dialog.onRestoreInstanceState(saved);
  }
  @Override public void onStart() {
    super.onStart();
    if (dialog == null) return;
    viewGone = false;
    dialog.show();
  }
  @Override public void onSaveInstanceState(Bundle out) {
    super.onSaveInstanceState(out);
    if (dialog != null) out.putBundle("android:savedDialogState", dialog.onSaveInstanceState());
    if (style != STYLE_NORMAL) out.putInt("android:style", style);
    if (theme != 0) out.putInt("android:theme", theme);
    if (!cancelable) out.putBoolean("android:cancelable", false);
    if (!shows) out.putBoolean("android:showsDialog", false);
    if (entry != -1) out.putInt("android:backStackId", entry);
  }
  @Override public void onStop() {
    super.onStop();
    if (dialog != null) dialog.hide();
  }
  @Override public void onDestroyView() {
    super.onDestroyView();
    if (dialog == null) return;
    viewGone = true; // it goes with the fragment, and does not remove it
    dialog.dismiss();
    dialog = null;
  }
  @Override public void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {
    super.dump(prefix, fd, out, args);
    out.println(prefix + "mStyle=" + style + " mTheme=0x" + Integer.toHexString(theme) + " mCancelable=" + cancelable + " mShowsDialog=" + shows + " mDialog=" + dialog);
  }
}
