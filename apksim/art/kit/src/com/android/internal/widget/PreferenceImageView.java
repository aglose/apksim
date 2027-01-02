package com.android.internal.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.widget.ImageView;

/** The icon of a settings row in the platform's layouts: an image whose largest size holds however large its drawable is. */
public class PreferenceImageView extends ImageView {
  public PreferenceImageView(Context context) { this(context, null); }
  public PreferenceImageView(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public PreferenceImageView(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public PreferenceImageView(Context context, AttributeSet attrs, int style, int resource) { super(context, attrs, style, resource); }
  @Override protected void onMeasure(int width, int height) { super.onMeasure(within(width, getMaxWidth()), within(height, getMaxHeight())); }
  private static int within(int spec, int max) {
    int mode = MeasureSpec.getMode(spec);
    boolean free = mode == MeasureSpec.UNSPECIFIED;
    return max != Integer.MAX_VALUE && (free || mode == MeasureSpec.AT_MOST && max < MeasureSpec.getSize(spec)) ? MeasureSpec.makeMeasureSpec(max, MeasureSpec.AT_MOST) : spec;
  }
}
