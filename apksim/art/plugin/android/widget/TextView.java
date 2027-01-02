package android.widget;

import android.content.Context;
import android.graphics.Canvas;
import java.awt.Font;
import java.awt.font.FontRenderContext;
import android.view.View;

public class TextView extends View {
  private CharSequence text = "";
  private int color = 0xff000000, gravity;
  private float size = 24;
  public TextView(Context context) { super(context); }
  public void setText(CharSequence value) { text = value == null ? "" : value; invalidate(); }
  public CharSequence getText() { return text; }
  public void setTextColor(int value) { color = value; invalidate(); }
  public void setGravity(int value) { gravity = value; invalidate(); }
  public void setTextSize(float value) { size = value; requestLayout(); }
  @Override protected void onMeasure(int w, int h) {
    var font = new Font(Font.DIALOG, Font.PLAIN, 1).deriveFont(size);
    var bounds = font.getStringBounds(text.toString(), new FontRenderContext(null, true, true));
    setMeasuredDimension(resolveSize((int) Math.ceil(bounds.getWidth()) + getPaddingLeft() + getPaddingRight(), w),
        resolveSize((int) Math.ceil(bounds.getHeight()) + getPaddingTop() + getPaddingBottom(), h));
  }
  @Override protected void onDraw(Canvas canvas) {
    try (Canvas content = canvas.child(getPaddingLeft(), getPaddingTop(),
        getWidth() - getPaddingLeft() - getPaddingRight(), getHeight() - getPaddingTop() - getPaddingBottom())) {
      content.label(text.toString(), color, gravity, size);
    }
  }
}
