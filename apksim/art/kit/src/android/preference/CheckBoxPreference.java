package android.preference;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.Checkable;

/** A preference with a check box. */
public class CheckBoxPreference extends TwoStatePreference {
  public CheckBoxPreference(Context context) { this(context, null); }
  public CheckBoxPreference(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.checkBoxPreferenceStyle); }
  public CheckBoxPreference(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public CheckBoxPreference(Context context, AttributeSet attrs, int style, int resource) { super(context, attrs, style, resource); }
  @Override protected void onBindView(View view) {
    super.onBindView(view);
    if (view.findViewById(android.R.id.checkbox) instanceof Checkable box) box.setChecked(checked);
    bindSummary(view);
  }
}
