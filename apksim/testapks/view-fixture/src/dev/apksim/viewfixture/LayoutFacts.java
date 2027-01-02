package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.View.MeasureSpec;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

final class LayoutFacts {
  static void run(Activity c) {
    int[] layouts = {R.layout.linear, R.layout.relative, R.layout.table, R.layout.table_weights, R.layout.table_all, R.layout.grid, R.layout.frame, R.layout.widgets};
    for (int id : layouts) {
      String name = c.getResources().getResourceEntryName(id);
      say("layout." + name, () -> place(c, id, MeasureSpec.makeMeasureSpec(800, MeasureSpec.EXACTLY), 0, false));
      if (id != R.layout.grid) /* its children overlap there in an order nobody promises */ say("layout." + name + ".narrow", () -> place(c, id, MeasureSpec.makeMeasureSpec(300, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(400, MeasureSpec.AT_MOST), false));
      say("layout." + name + ".rtl", () -> place(c, id, MeasureSpec.makeMeasureSpec(800, MeasureSpec.EXACTLY), 0, true));
    }
    say("layout.table_weights.exact", () -> place(c, R.layout.table_weights, MeasureSpec.makeMeasureSpec(800, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(1142, MeasureSpec.EXACTLY), false));
    say("layout.free", () -> place(c, R.layout.linear, 0, 0, false));
    say("params", () -> {
      View v = LayoutInflater.from(c).inflate(R.layout.frame, null);
      FrameLayout.LayoutParams p = (FrameLayout.LayoutParams) v.findViewById(R.id.f1).getLayoutParams();
      return (v.getLayoutParams() == null) + " " + p.width + " " + p.height + " " + p.gravity + " " + p.leftMargin + " " + p.getMarginEnd() + " " + p.getMarginStart();
    });
    // What ConstraintLayout's own parameters do: work out left and right from start and end when told the direction.
    say("params.direction", () -> {
      final class Sided extends FrameLayout.LayoutParams {
        String side = "none";
        Sided() { super(10, 10); setMarginStart(7); }
        @Override public void resolveLayoutDirection(int direction) {
          super.resolveLayoutDirection(direction);
          side = direction == View.LAYOUT_DIRECTION_RTL ? "right" : "left";
        }
      }
      FrameLayout f = new FrameLayout(c);
      View v = new View(c);
      Sided own = new Sided();
      v.setLayoutParams(own);
      String set = own.side + own.leftMargin;
      c.addContentView(f, new ViewGroup.LayoutParams(50, 50));
      f.addView(v, new FrameLayout.LayoutParams(10, 10));
      v.setLayoutParams(own);
      f.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);
      f.measure(MeasureSpec.makeMeasureSpec(50, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(50, MeasureSpec.EXACTLY));
      String turned = own.side + own.leftMargin + "," + own.rightMargin;
      ((ViewGroup) f.getParent()).removeView(f);
      return set + " " + turned;
    });
    say("inflate.attach", () -> {
      FrameLayout f = new FrameLayout(c);
      View v = LayoutInflater.from(c).inflate(R.layout.linear, f, false);
      View all = LayoutInflater.from(c).inflate(R.layout.linear, f, true);
      return v.getLayoutParams().getClass().getName() + " " + (all == f) + " " + f.getChildCount() + " " + (v.getParent() == null);
    });
    say("spec", () -> View.resolveSize(50, MeasureSpec.makeMeasureSpec(30, MeasureSpec.AT_MOST)) + " " + Integer.toHexString(View.resolveSizeAndState(50, MeasureSpec.makeMeasureSpec(30, MeasureSpec.AT_MOST), 0)) + " " + View.getDefaultSize(9, 0) + " "
        + MeasureSpec.toString(ViewGroup.getChildMeasureSpec(MeasureSpec.makeMeasureSpec(100, MeasureSpec.AT_MOST), 20, ViewGroup.LayoutParams.MATCH_PARENT)) + " " + MeasureSpec.toString(ViewGroup.getChildMeasureSpec(0, 20, ViewGroup.LayoutParams.WRAP_CONTENT)));
    say("linear.weights", () -> {
      LinearLayout l = new LinearLayout(c);
      l.setWeightSum(4);
      for (int i = 0; i < 3; i++) { TextView t = new TextView(c); t.setMinWidth(i * 30); LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(i == 2 ? 100 : 0, 20 + i, i == 2 ? 0 : 1); p.gravity = i == 1 ? Gravity.BOTTOM : -1; l.addView(t, p); }
      l.setGravity(Gravity.CENTER);
      l.measure(MeasureSpec.makeMeasureSpec(600, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(100, MeasureSpec.EXACTLY));
      l.layout(0, 0, 600, 100);
      return Facts.tree(l);
    });
    say("linear.shrink", () -> {
      LinearLayout l = new LinearLayout(c);
      l.setOrientation(LinearLayout.VERTICAL);
      for (int i = 0; i < 3; i++) l.addView(new View(c), new LinearLayout.LayoutParams(-1, 100, i));
      l.measure(MeasureSpec.makeMeasureSpec(90, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(200, MeasureSpec.EXACTLY));
      l.layout(0, 0, 90, 200);
      return Facts.tree(l);
    });
    say("requestLayout", () -> {
      FrameLayout f = new FrameLayout(c);
      View v = new View(c);
      f.addView(v, 10, 10);
      boolean before = f.isLayoutRequested();
      f.measure(0, 0); f.layout(0, 0, 10, 10);
      boolean after = f.isLayoutRequested();
      v.requestLayout();
      return before + " " + after + " " + f.isLayoutRequested() + " " + v.isLayoutRequested();
    });
    say("order", () -> {
      FrameLayout f = new FrameLayout(c);
      View a = new View(c), b = new View(c), d = new View(c);
      f.addView(a); f.addView(b); f.addView(d, 0);
      f.bringChildToFront(d);
      String s = f.indexOfChild(a) + "" + f.indexOfChild(b) + f.indexOfChild(d);
      f.removeViewAt(1);
      return s + " " + f.getChildCount() + " " + (b.getParent() == null) + " " + f.indexOfChild(b) + " " + f.getChildAt(5);
    });
    say("addTwice", () -> { FrameLayout f = new FrameLayout(c); View v = new View(c); f.addView(v); f.addView(v); return "added"; });
    say("tag", () -> { View v = new View(c); v.setTag("t"); v.setTag(R.id.tag_key, 5); return v.getTag() + " " + v.getTag(R.id.tag_key) + " " + v.getTag(R.id.first) + " " + (new FrameLayout(c).findViewWithTag("t") == null); });
    say("transform", () -> {
      View v = new View(c);
      v.layout(10, 20, 110, 70);
      v.setTranslationX(5); v.setScaleX(2); v.setRotation(90);
      android.graphics.Rect h = new android.graphics.Rect();
      v.getHitRect(h);
      float[] m = new float[9];
      v.getMatrix().getValues(m);
      return v.getX() + " " + v.getPivotX() + " " + v.getPivotY() + " " + h.toShortString() + " " + Math.round(m[0]) + "," + Math.round(m[1]) + "," + Math.round(m[2]) + "," + Math.round(m[3]) + "," + Math.round(m[4]) + "," + Math.round(m[5]);
    });
    say("scroll", () -> {
      android.widget.ScrollView s = new android.widget.ScrollView(c);
      s.addView(new View(c), new FrameLayout.LayoutParams(50, 500));
      s.measure(MeasureSpec.makeMeasureSpec(100, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(200, MeasureSpec.EXACTLY));
      s.layout(0, 0, 100, 200);
      s.scrollTo(10, 1000);
      return s.getScrollX() + "," + s.getScrollY() + " " + s.canScrollVertically(1) + " " + s.canScrollVertically(-1) + " " + s.getMaxScrollAmount();
    });
  }

  private static String place(Activity c, int layout, int w, int h, boolean rtl) {
    FrameLayout parent = new FrameLayout(c), root = ((Main) c).root;
    root.addView(parent);
    if (rtl) parent.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);
    View v = LayoutInflater.from(c).inflate(layout, parent, false);
    parent.addView(v);
    if (rtl) v.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);
    v.measure(w, h);
    v.layout(0, 0, v.getMeasuredWidth(), v.getMeasuredHeight());
    String s = Facts.tree(v);
    root.removeView(parent);
    return s;
  }
}
