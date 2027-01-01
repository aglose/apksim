package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.Gravity;
import android.view.View;
import android.widget.ImageView;

final class DrawableFacts {
  /** Colours of a drawing at points, one per 10 pixels. */
  static String sample(int w, int h, java.util.function.Consumer<Canvas> draw) {
    Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    draw.accept(new Canvas(b));
    StringBuilder s = new StringBuilder();
    for (int y = 5; y < h; y += 10) { for (int x = 5; x < w; x += 10) s.append(name(b.getPixel(x, y))); s.append('/'); }
    return s.toString();
  }
  private static String name(int c) {
    if (c >>> 24 < 16) return ".";
    int r = c >> 16 & 255, g = c >> 8 & 255, b = c & 255;
    return r > 200 && g > 200 && b > 200 ? "W" : r > g && r > b ? "R" : g > r && g > b ? "G" : b > r && b > g ? "B" : "k";
  }
  static void run(Activity c) {
    for (ImageView.ScaleType t : ImageView.ScaleType.values()) say("scale." + t, () -> {
      ImageView v = new ImageView(c);
      Bitmap b = Bitmap.createBitmap(40, 20, Bitmap.Config.ARGB_8888);
      b.eraseColor(Color.RED);
      for (int y = 0; y < 20; y++) for (int x = 20; x < 40; x++) b.setPixel(x, y, Color.BLUE);
      v.setImageDrawable(new BitmapDrawable((android.content.res.Resources) null, b));
      v.setScaleType(t);
      v.setPadding(10, 0, 0, 0);
      v.layout(0, 0, 90, 60);
      float[] m = new float[9];
      v.getImageMatrix().getValues(m);
      return sample(90, 60, v::draw) + " " + m[0] + " " + m[2] + " " + m[4] + " " + m[5];
    });
    say("layers", () -> { LayerDrawable d = (LayerDrawable) c.getDrawable(R.drawable.layers); d.setBounds(0, 0, 60, 40); return d.getNumberOfLayers() + " " + d.getDrawable(1).getBounds().toShortString() + " " + d.findDrawableByLayerId(R.id.back).getBounds().toShortString() + " " + d.getLayerInsetLeft(1); });
    say("states", () -> { StateListDrawable d = (StateListDrawable) c.getDrawable(R.drawable.states); d.setBounds(0, 0, 20, 10); String s = d.getCurrent().getClass().getSimpleName(); boolean ch = d.setState(new int[] {android.R.attr.state_checked}); return s + ch + d.getCurrent().getClass().getSimpleName() + d.setState(new int[] {android.R.attr.state_checked}) + " " + d.getStateCount(); });
    say("states.shared", () -> {
      Drawable own = new Drawable() {
        @Override public void draw(Canvas canvas) {}
        @Override public void setAlpha(int alpha) {}
        @Override public void setColorFilter(ColorFilter filter) {}
        @Override public int getOpacity() { return PixelFormat.OPAQUE; }
      };
      Drawable plain = new ColorDrawable(Color.RED);
      LayerDrawable outer = new LayerDrawable(new Drawable[] {plain, own});
      StateListDrawable list = new StateListDrawable();
      list.addState(new int[0], own);
      String s = (outer.getConstantState() == null) + " " + (new LayerDrawable(new Drawable[] {plain}).getConstantState() == null) + " " + (new InsetDrawable(own, 1).getConstantState() == null) + " "
          + (list.getConstantState() == null) + " " + (own.getCallback() == list);
      own.invalidateSelf();
      return s;
    });
    say("gradient", () -> { GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, new int[] {Color.RED, Color.BLUE}); g.setCornerRadius(20); g.setBounds(0, 0, 60, 40); return sample(60, 40, g::draw) + g.getOpacity(); });
    say("inset", () -> { Drawable d = c.getDrawable(R.drawable.inset); d.setBounds(0, 0, 50, 30); return ((InsetDrawable) d).getDrawable().getBounds().toShortString(); });
    say("clip", () -> { ClipDrawable d = new ClipDrawable(new ColorDrawable(Color.GREEN), Gravity.START, ClipDrawable.HORIZONTAL); d.setBounds(0, 0, 60, 10); d.setLevel(5000); return sample(60, 10, d::draw) + d.getLevel(); });
    say("tint", () -> { Drawable d = c.getDrawable(R.drawable.low).mutate(); d.setTint(Color.BLUE); d.setBounds(0, 0, 20, 10); return sample(20, 10, d::draw); });
    say("alpha", () -> { Drawable d = new ColorDrawable(0x80ff0000); d.setAlpha(128); return Integer.toHexString(((ColorDrawable) d).getColor()) + " " + d.getAlpha() + " " + d.getOpacity(); });
    say("background", () -> { View v = new View(c); v.setPadding(1, 1, 1, 1); v.setBackgroundResource(R.drawable.box); v.layout(0, 0, 40, 20); return v.getPaddingLeft() + "," + v.getPaddingTop() + "," + v.getPaddingRight() + "," + v.getPaddingBottom() + " " + v.getBackground().getBounds() + " " + sample(40, 20, v::draw); });
    for (int layer : new int[] {View.LAYER_TYPE_NONE, View.LAYER_TYPE_SOFTWARE, View.LAYER_TYPE_HARDWARE}) say("layer." + layer, () -> {
      android.widget.FrameLayout f = new android.widget.FrameLayout(c);
      f.setClipChildren(false);
      f.setBackgroundColor(Color.RED);
      f.addView(new View(c) {
        @Override protected void onDraw(Canvas canvas) {
          Paint p = new Paint();
          p.setColor(Color.BLUE);
          canvas.drawRect(-10, 0, 40, 20, p);
          p.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.CLEAR));
          canvas.drawRect(0, 0, 20, 20, p);
        }
      });
      f.getChildAt(0).setLayerType(layer, null);
      f.layout(0, 0, 60, 40);
      f.getChildAt(0).layout(10, 10, 50, 30);
      return sample(60, 40, f::draw);
    });
    say("children", () -> {
      android.widget.FrameLayout f = new android.widget.FrameLayout(c);
      View a = new View(c), b = new View(c);
      a.setBackgroundColor(Color.RED); b.setBackgroundColor(Color.BLUE);
      f.addView(a); f.addView(b);
      f.layout(0, 0, 50, 30); a.layout(0, 0, 30, 30); b.layout(10, 10, 70, 20);
      String flat = sample(50, 30, f::draw);
      a.setElevation(5);
      b.setScaleX(.5f); b.setPivotX(0);
      f.setScrollY(-10);
      return flat + " " + sample(50, 30, f::draw);
    });
  }

  /** Draws its first child into a picture when something below changed, as views that mask others do. */
  private static final class Mirror extends android.widget.FrameLayout {
    String told = "", shown = "";
    boolean stale = true;
    Mirror(Activity c) { super(c); setWillNotDraw(false); }
    @Override public void onDescendantInvalidated(View child, View target) {
      super.onDescendantInvalidated(child, target);
      if (child == getChildAt(0)) { stale = true; told = child.getClass().getSimpleName() + ">" + target.getClass().getSimpleName(); }
    }
    @Override protected void dispatchDraw(Canvas canvas) {
      super.dispatchDraw(canvas);
      if (!stale) return;
      stale = false;
      shown += sample(40, 20, getChildAt(0)::draw) + " ";
    }
  }
  static void live(Main c, Runnable then) {
    Mirror m = new Mirror(c);
    android.widget.FrameLayout inner = new android.widget.FrameLayout(c);
    ImageView leaf = new ImageView(c);
    leaf.setBackground(new ColorDrawable(Color.GREEN));
    inner.addView(leaf, 20, 20);
    m.addView(inner, 40, 20);
    c.root.removeAllViews();
    c.root.addView(m, 40, 20);
    c.root.postDelayed(() -> {
      say("mirror.first", () -> m.shown);
      m.shown = m.told = "";
      leaf.setTranslationX(20);
      say("mirror.moved", () -> m.told);
      m.invalidate(); // a move below draws nothing again by itself
      c.root.postDelayed(() -> {
        say("mirror.second", () -> m.shown);
        then.run();
      }, 200);
    }, 300);
  }
}
