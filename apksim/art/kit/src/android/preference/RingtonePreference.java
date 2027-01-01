package android.preference;

import android.R.attr;
import android.content.Context;
import android.content.Intent;
import android.content.res.TypedArray;
import android.media.RingtoneManager;
import android.net.Uri;
import android.text.TextUtils;
import android.util.AttributeSet;

/** A sound, picked in the system's ringtone picker. */
public class RingtonePreference extends Preference implements PreferenceManager.OnActivityResultListener {
  private int type, request;
  private boolean showDefault, showSilent;

  public RingtonePreference(Context context) { this(context, null); }
  public RingtonePreference(Context context, AttributeSet attrs) { this(context, attrs, attr.ringtonePreferenceStyle); }
  public RingtonePreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public RingtonePreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.ringtoneType, attr.showDefault, attr.showSilent);
    type = v.number(attr.ringtoneType, RingtoneManager.TYPE_RINGTONE);
    showDefault = v.flag(attr.showDefault, true);
    showSilent = v.flag(attr.showSilent, true);
    v.done();
  }
  public int getRingtoneType() { return type; }
  public void setRingtoneType(int type) { this.type = type; }
  public boolean getShowDefault() { return showDefault; }
  public void setShowDefault(boolean show) { showDefault = show; }
  public boolean getShowSilent() { return showSilent; }
  public void setShowSilent(boolean show) { showSilent = show; }
  @Override protected void onClick() {
    Intent pick = new Intent(RingtoneManager.ACTION_RINGTONE_PICKER);
    onPrepareRingtonePickerIntent(pick);
    PreferenceFragment f = getPreferenceManager().fragment;
    if (f != null) f.startActivityForResult(pick, request);
    else getPreferenceManager().activity.startActivityForResult(pick, request);
  }
  protected void onPrepareRingtonePickerIntent(Intent pick) {
    pick.putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, onRestoreRingtone());
    pick.putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, showDefault);
    if (showDefault) pick.putExtra(RingtoneManager.EXTRA_RINGTONE_DEFAULT_URI, RingtoneManager.getDefaultUri(getRingtoneType()));
    pick.putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, showSilent);
    pick.putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, type);
    pick.putExtra(RingtoneManager.EXTRA_RINGTONE_TITLE, getTitle());
  }
  protected void onSaveRingtone(Uri uri) { persistString(uri != null ? uri.toString() : ""); }
  protected Uri onRestoreRingtone() {
    String s = getPersistedString(null);
    return TextUtils.isEmpty(s) ? null : Uri.parse(s);
  }
  @Override protected Object onGetDefaultValue(TypedArray a, int index) { return a.getString(index); }
  @Override protected void onSetInitialValue(boolean restore, Object v) {
    if (!restore && !TextUtils.isEmpty((String) v)) onSaveRingtone(Uri.parse((String) v));
  }
  @Override protected void onAttachedToHierarchy(PreferenceManager manager) {
    super.onAttachedToHierarchy(manager);
    manager.results.add(this);
    request = manager.nextRequestCode();
  }
  @Override public boolean onActivityResult(int code, int result, Intent data) {
    if (code != request) return false;
    if (data != null) {
      Uri uri = data.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI);
      if (callChangeListener(uri != null ? uri.toString() : "")) onSaveRingtone(uri);
    }
    return true;
  }
}
