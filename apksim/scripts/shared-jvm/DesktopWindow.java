package check;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.drawable.ColorDrawable;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager.LayoutParams;

/** Chrome and pointer capture for one real activity window on the density-one desktop. */
final class DesktopWindow extends ColorDrawable {
  // Leave the shell's status, navigation and Back gesture regions usable.
  private static final int LEFT = 14, TOP = 44, RIGHT = 1219, BOTTOM = 752;
  private static final int CAPTION = 34, GRIP = 34, TILE_BUTTON = 84;
  private static final int MIN_WIDTH = 320;
  private static final int CASCADE_WIDTH = 395, CASCADE_HEIGHT = 560;
  private static final int ACCENT = 0xff72e8c6;
  private enum Gesture { MOVE, RESIZE, TILE, OUTSIDE }

  private final Window window;
  private final View decor;
  private final Rect slot;
  private final String title;
  private final int defaultIndex, defaultCount;
  private final boolean dynamic;
  private final int cascadeStep;
  private final Runnable tileAll;
  private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
  private int minHeight;
  private Gesture gesture;
  private int downX, downY, x, y, width, height;

  DesktopWindow(Window window, String title, Rect slot, int defaultIndex, int defaultCount,
      boolean dynamic, int cascadeStep, Runnable tileAll) {
    this.window = window;
    this.title = title;
    this.slot = slot;
    this.defaultIndex = defaultIndex;
    this.defaultCount = defaultCount;
    this.dynamic = dynamic;
    this.cascadeStep = cascadeStep;
    this.tileAll = tileAll;
    this.minHeight = dynamic || defaultCount > 3 ? 340 : 360;
    decor = window.getDecorView();
    // Give the caption its own space without reparenting the app's content or its Compose tree.
    // DecorView rewrites its child's margins when system insets change.
    View content = window.findViewById(android.R.id.content);
    content.setPadding(content.getPaddingLeft(), content.getPaddingTop() + CAPTION,
        content.getPaddingRight(), content.getPaddingBottom());
    decor.getOverlay().add(this);
    setBounds(0, 0, decor.getWidth(), decor.getHeight());
    decor.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) ->
        setBounds(0, 0, r - l, b - t));
    decor.getViewTreeObserver().addOnWindowFocusChangeListener(focused -> invalidateSelf());
    LayoutParams lp = window.getAttributes();
    lp.setFitInsetsTypes(0);
    lp.gravity = Gravity.LEFT | Gravity.TOP;
    lp.flags |= LayoutParams.FLAG_NOT_TOUCH_MODAL;
    restore();
  }

  // The frame belongs to the task slot. A revealed parent inherits changes made on its child.
  void restore() {
    if (slot.isEmpty()) {
      if (dynamic) cascade(cascadeStep);
      else tile(defaultIndex, defaultCount);
    } else {
      place(slot.left, slot.top, slot.width(), slot.height());
    }
  }

  void tile(int index, int count) {
    minHeight = count <= 3 ? 360 : 340;
    int columns = count <= 3 ? count : (count + 1) / 2;
    int row = index / columns;
    int cells = Math.min(columns, count - row * columns);
    int w = (RIGHT - LEFT + 10) / cells - 10;
    place(LEFT + (w + 10) * (index % columns), count <= 3 ? 56 : 52 + row * 350,
        w, count <= 3 ? 680 : 340);
  }

  void cascade(int step) {
    int k = Math.floorMod(step, 6);
    int left = Math.clamp(110 + k * 48, LEFT, RIGHT - CASCADE_WIDTH);
    int top = Math.clamp(64 + k * 24, TOP, BOTTOM - CASCADE_HEIGHT);
    place(left, top, CASCADE_WIDTH, CASCADE_HEIGHT);
  }

  void place(int left, int top, int w, int h) {
    LayoutParams lp = window.getAttributes();
    slot.set(left, top, left + w, top + h);
    lp.x = left;
    lp.y = top;
    lp.width = w;
    lp.height = h;
    window.setAttributes(lp);
    // A move alone doesn't change the view's dimensions, but the desktop must still redraw.
    decor.invalidate();
  }

  private boolean inside(float px, float py) {
    return px >= 0 && py >= 0 && px < decor.getWidth() && py < decor.getHeight();
  }

  boolean dispatch(MotionEvent event, Runnable raise) {
    int action = event.getActionMasked();
    if (action == MotionEvent.ACTION_DOWN) {
      gesture = null;
      float px = event.getX(), py = event.getY();
      // Host falls back to the bottom window for a press on the uncovered desktop.
      if (!inside(px, py)) {
        gesture = Gesture.OUTSIDE;
        return true;
      }
      raise.run();
      if (py < CAPTION) gesture = px >= decor.getWidth() - TILE_BUTTON ? Gesture.TILE : Gesture.MOVE;
      else if (px >= decor.getWidth() - GRIP && py >= decor.getHeight() - GRIP) gesture = Gesture.RESIZE;
      else return false;
      LayoutParams lp = window.getAttributes();
      x = lp.x;
      y = lp.y;
      width = lp.width;
      height = lp.height;
      downX = Math.round(event.getRawX());
      downY = Math.round(event.getRawY());
    }
    if (gesture == null) return false;
    if (action == MotionEvent.ACTION_CANCEL) {
      if (gesture == Gesture.MOVE || gesture == Gesture.RESIZE) place(x, y, width, height);
      gesture = null;
    } else if (action == MotionEvent.ACTION_MOVE || action == MotionEvent.ACTION_UP) {
      // Always use the original frame and screen delta. Relayout moves the local origin, and
      // the host can coalesce MOVE events. UP must commit the final position on its own.
      int dx = Math.round(event.getRawX()) - downX;
      int dy = Math.round(event.getRawY()) - downY;
      switch (gesture) {
        case MOVE -> place(Math.clamp(x + dx, LEFT, RIGHT - width),
            Math.clamp(y + dy, TOP, BOTTOM - height), width, height);
        case RESIZE -> place(x, y, Math.clamp(width + dx, MIN_WIDTH, RIGHT - x),
            Math.clamp(height + dy, minHeight, BOTTOM - y));
        case TILE -> {
          if (action == MotionEvent.ACTION_UP && inside(event.getX(), event.getY())
              && event.getY() < CAPTION && event.getX() >= width - TILE_BUTTON) tileAll.run();
        }
        case OUTSIDE -> { }
      }
      if (action == MotionEvent.ACTION_UP) gesture = null;
    }
    return true;
  }

  @Override public void draw(Canvas canvas) {
    Rect bounds = getBounds();
    int w = bounds.width(), h = bounds.height();
    boolean active = decor.hasWindowFocus();
    int bar = active ? 0xff123e40 : 0xff293440;
    paint.setColor(bar);
    canvas.drawRect(0, 0, w, CAPTION, paint);
    paint.setColor(active ? ACCENT : 0xff99aaba);
    canvas.drawCircle(16, 17, 4, paint);
    for (int i = -1; i <= 1; i++) {
      canvas.drawCircle(w / 2f + i * 6, 17, 1.6f, paint);
    }
    paint.setTextSize(14);
    paint.setColor(0xfff3f8fb);
    canvas.save();
    canvas.clipRect(28, 0, w / 2 - 14, CAPTION);
    canvas.drawText(title, 29, 22, paint);
    canvas.restore();
    paint.setTextSize(12);
    canvas.drawText("Tile all", w - 51, 21, paint);
    for (int i = 0; i < 3; i++) canvas.drawRect(w - 70 + i * 5, 12, w - 67 + i * 5, 22, paint);
    paint.setColor(bar);
    canvas.drawRoundRect(w - 28, h - 28, w + 8, h + 8, 8, 8, paint);
    paint.setColor(active ? ACCENT : 0xff8293a4);
    paint.setStrokeWidth(2);
    canvas.drawLine(w - 20, h - 7, w - 7, h - 20, paint);
    canvas.drawLine(w - 13, h - 7, w - 7, h - 13, paint);
    paint.setStyle(Paint.Style.STROKE);
    canvas.drawRect(1, 1, w - 1, h - 1, paint);
    paint.setStyle(Paint.Style.FILL);
  }

  @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
