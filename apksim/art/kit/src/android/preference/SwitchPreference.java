package android.preference;

import android.R.attr;
import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.Checkable;
import android.widget.Switch;

/** A preference with a switch. */
public class SwitchPreference extends TwoStatePreference {
  private CharSequence textOn, textOff;

  public SwitchPreference(Context context) { this(context, null); }
  public SwitchPreference(Context context, AttributeSet attrs) { this(context, attrs, attr.switchPreferenceStyle); }
  public SwitchPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public SwitchPreference(Context context, AttributeSet attrs, int style, int resource) {
    super(context, attrs, style, resource);
    Values v = new Values(context, attrs, style, resource, attr.switchTextOn, attr.switchTextOff);
    textOn = v.text(attr.switchTextOn);
    textOff = v.text(attr.switchTextOff);
    v.done();
  }
  @Override protected void onBindView(View view) {
    super.onBindView(view);
    View box = view.findViewById(0x01020040); // com.android.internal.R.id.switch_widget
    if (box instanceof Checkable c) {
      if (box instanceof Switch s) s.setOnCheckedChangeListener(null);
      c.setChecked(checked);
      if (box instanceof Switch s) {
        s.setTextOn(textOn);
        s.setTextOff(textOff);
        s.setOnCheckedChangeListener((button, to) -> {
          if (callChangeListener(to)) setChecked(to);
          else button.setChecked(!to);
        });
      }
    }
    bindSummary(view);
  }
  public void setSwitchTextOn(CharSequence s) { textOn = s; notifyChanged(); }
  public void setSwitchTextOff(CharSequence s) { textOff = s; notifyChanged(); }
  public void setSwitchTextOn(int res) { setSwitchTextOn(getContext().getString(res)); }
  public void setSwitchTextOff(int res) { setSwitchTextOff(getContext().getString(res)); }
  public CharSequence getSwitchTextOn() { return textOn; }
  public CharSequence getSwitchTextOff() { return textOff; }
}
