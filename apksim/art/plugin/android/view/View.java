package android.view;

import android.content.Context;
import android.graphics.Canvas;
import java.util.Objects;

/** Host-side plugin view. Its coordinates are relative to its parent. */
public class View {
  public static final int VISIBLE = 0, INVISIBLE = 4, GONE = 8, NO_ID = -1;
  private final Context context;
  private int background, left, top, right, bottom, measuredWidth, measuredHeight, visibility, id = NO_ID;
  private int pl, pt, pr, pb;
  private boolean enabled = true;
  private OnClickListener click;
  private ViewGroup.LayoutParams params;
  ViewGroup parent;

  public View(Context context) { this.context = Objects.requireNonNull(context); }
  public Context getContext() { return context; }
  public int getWidth() { return right - left; }
  public int getHeight() { return bottom - top; }
  public int getLeft() { return left; }
  public int getTop() { return top; }
  public int getRight() { return right; }
  public int getBottom() { return bottom; }
  public int getMeasuredWidth() { return measuredWidth; }
  public int getMeasuredHeight() { return measuredHeight; }
  public int getVisibility() { return visibility; }
  public void setVisibility(int value) { visibility = value; requestLayout(); }
  public void setEnabled(boolean value) { enabled = value; invalidate(); }
  public boolean isEnabled() { return enabled; }
  public void setId(int id) { this.id = id; }
  public int getId() { return id; }
  @SuppressWarnings("unchecked")
  public <T extends View> T findViewById(int id) { return id != NO_ID && this.id == id ? (T) this : null; }
  public ViewGroup.LayoutParams getLayoutParams() { return params; }
  public void setLayoutParams(ViewGroup.LayoutParams value) { params = Objects.requireNonNull(value); requestLayout(); }
  public void setPadding(int l, int t, int r, int b) { pl = l; pt = t; pr = r; pb = b; requestLayout(); }
  public int getPaddingLeft() { return pl; }
  public int getPaddingTop() { return pt; }
  public int getPaddingRight() { return pr; }
  public int getPaddingBottom() { return pb; }
  public void setBackgroundColor(int color) { background = color; invalidate(); }
  public void invalidate() { android.os.Looper.invalidateView(); }
  public void requestLayout() { invalidate(); }
  public boolean post(Runnable task) { context.getMainExecutor().execute(task); return true; }
  public interface OnClickListener { void onClick(View v); }
  public void setOnClickListener(OnClickListener listener) { click = listener; }
  public boolean performClick() {
    if (click == null) return false;
    click.onClick(this);
    return true;
  }
  public boolean clickAt(int x, int y) {
    return visibility == VISIBLE && enabled && x >= 0 && x < getWidth() && y >= 0 && y < getHeight() && performClick();
  }
  public static final class MeasureSpec {
    public static final int EXACTLY = 1 << 30, AT_MOST = 2 << 30, UNSPECIFIED = 0;
    public static int makeMeasureSpec(int size, int mode) { return getSize(size) | mode; }
    public static int getSize(int spec) { return spec & 0x3fffffff; }
    public static int getMode(int spec) { return spec & 0xc0000000; }
  }
  public static int resolveSize(int size, int spec) {
    return switch (MeasureSpec.getMode(spec)) {
      case MeasureSpec.EXACTLY -> MeasureSpec.getSize(spec);
      case MeasureSpec.AT_MOST -> Math.min(size, MeasureSpec.getSize(spec));
      default -> size;
    };
  }
  public final void measure(int w, int h) { onMeasure(w, h); }
  protected void onMeasure(int w, int h) { setMeasuredDimension(MeasureSpec.getSize(w), MeasureSpec.getSize(h)); }
  protected final void setMeasuredDimension(int w, int h) { measuredWidth = w; measuredHeight = h; }
  public void layout(int l, int t, int r, int b) {
    boolean changed = l != left || t != top || r != right || b != bottom;
    int w = getWidth(), h = getHeight();
    left = l; top = t; right = r; bottom = b;
    if (w != getWidth() || h != getHeight()) onSizeChanged(getWidth(), getHeight(), w, h);
    onLayout(changed, l, t, r, b);
  }
  protected void onSizeChanged(int w, int h, int oldWidth, int oldHeight) {}
  protected void onLayout(boolean changed, int l, int t, int r, int b) {}
  public void draw(Canvas canvas) {
    if (visibility != VISIBLE) return;
    canvas.drawColor(background);
    onDraw(canvas);
    dispatchDraw(canvas);
  }
  protected void dispatchDraw(Canvas canvas) {}
  protected void onDraw(Canvas canvas) {}
}
