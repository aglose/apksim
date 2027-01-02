package dev.apksim.graphicsfixture;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Resources;
import android.graphics.*;
import android.graphics.drawable.*;
import android.graphics.drawable.shapes.*;
import android.view.Gravity;

final class DrawablePages {
  private static final int[] PRESSED = {android.R.attr.state_enabled, android.R.attr.state_pressed};
  private static final int[] ENABLED = {android.R.attr.state_enabled}, CHECKED = {android.R.attr.state_checked, android.R.attr.state_enabled};

  private static void show(Canvas c, Drawable d) { d.setBounds(10, 10, 110, 110); d.draw(c); }

  static void drawables(MainActivity.Sheet s, Context context) {
    int[] ids = {R.drawable.shape_round, R.drawable.shape_corners, R.drawable.shape_dash, R.drawable.shape_linear, R.drawable.shape_linear90,
        R.drawable.shape_radial, R.drawable.shape_radial_percent, R.drawable.shape_sweep, R.drawable.shape_ring, R.drawable.shape_line,
        R.drawable.layers, R.drawable.inset, R.drawable.bitmap_tile, R.drawable.bitmap_mirror, R.drawable.bitmap_gravity, R.drawable.bitmap_tint,
        R.drawable.patch, R.drawable.bubble, R.drawable.checker, R.drawable.color, R.drawable.transition, R.drawable.vector_star, R.drawable.vector_arc,
        R.drawable.vector_evenodd, R.drawable.vector_groups, R.drawable.vector_clip, R.drawable.vector_alpha, R.drawable.vector_trim,
        R.drawable.vector_stroke, R.drawable.vector_gradient, R.drawable.animated, R.mipmap.adaptive, R.drawable.icon, R.color.plain, R.drawable.ripple, R.drawable.scale, R.drawable.clip};
    Resources r = context.getResources();
    for (int id : ids) {
      Drawable d = context.getDrawable(id);
      s.add(r.getResourceEntryName(id), (c, p) -> show(c, d));
    }
    Object[][] levels = {{R.drawable.shape_ring_ratio, 6000}, {R.drawable.clip, 3000}, {R.drawable.clip_v, 6000}, {R.drawable.scale, 5000}, {R.drawable.rotate, 3333}, {R.drawable.levels, 1}, {R.drawable.levels, 5}};
    for (Object[] pair : levels) {
      Drawable d = context.getDrawable((int) pair[0]);
      d.setLevel((int) pair[1]);
      s.add(r.getResourceEntryName((int) pair[0]) + " level " + pair[1], (c, p) -> show(c, d));
    }
    Object[][] states = {{R.drawable.states, PRESSED}, {R.drawable.states, ENABLED}, {R.drawable.states, CHECKED}, {R.drawable.states, new int[0]}, {R.drawable.state_color_shape, ENABLED}, {R.drawable.state_color_shape, PRESSED}};
    for (Object[] pair : states) {
      Drawable d = context.getDrawable((int) pair[0]);
      d.setState((int[]) pair[1]);
      s.add(r.getResourceEntryName((int) pair[0]) + " state " + ((int[]) pair[1]).length, (c, p) -> show(c, d));
    }
    AnimatedVectorDrawable moving = (AnimatedVectorDrawable) context.getDrawable(R.drawable.animated);
    moving.start();
    s.add("animated end", (c, p) -> {
      show(c, moving);
      if (moving.isRunning()) c.getClass(); // the frame that ends it draws again by itself
    });
  }

  static void code(MainActivity.Sheet s, Context context) {
    Resources r = context.getResources();
    s.add("gradient radii", (c, p) -> {
      GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[]{0xffff0000, 0xff0000ff, 0xff00ff00});
      g.setCornerRadii(new float[]{40, 40, 10, 10, 0, 0, 20, 50}); g.setStroke(4, 0xff000000, 10, 5); show(c, g);
    });
    s.add("gradient alpha", (c, p) -> { GradientDrawable g = new GradientDrawable(); g.setColor(0xffff0000); g.setStroke(16, 0xff0000ff); g.setCornerRadius(20); g.setAlpha(120); show(c, g); });
    s.add("gradient positions", (c, p) -> { GradientDrawable g = new GradientDrawable(); g.setColors(new int[]{0xffff0000, 0xff0000ff, 0xff00ff00}, new float[]{0, .1f, 1}); g.setOrientation(GradientDrawable.Orientation.RIGHT_LEFT); show(c, g); });
    for (GradientDrawable.Orientation o : GradientDrawable.Orientation.values()) s.add("orientation " + o, (c, p) -> show(c, new GradientDrawable(o, new int[]{0xffff0000, 0xff0000ff})));
    s.add("tint", (c, p) -> { Drawable d = context.getDrawable(R.drawable.vector_star).mutate(); d.setTint(0xff008800); show(c, d); });
    s.add("tint mode", (c, p) -> { Drawable d = context.getDrawable(R.drawable.vector_star).mutate(); d.setTint(0xff008800); d.setTintMode(PorterDuff.Mode.MULTIPLY); show(c, d); });
    s.add("filter", (c, p) -> { Drawable d = context.getDrawable(R.drawable.photo).mutate(); d.setColorFilter(0x8000ff00, PorterDuff.Mode.SRC_ATOP); show(c, d); });
    s.add("layer code", (c, p) -> {
      LayerDrawable l = new LayerDrawable(new Drawable[]{new ColorDrawable(0xffcccccc), context.getDrawable(R.drawable.vector_star), new ColorDrawable(0x800000ff)});
      l.setLayerInset(0, 5, 5, 5, 5); l.setLayerSize(1, 48, 48); l.setLayerGravity(1, Gravity.BOTTOM | Gravity.RIGHT); l.setLayerInset(2, 40, 0, 0, 60); show(c, l);
    });
    s.add("inset code", (c, p) -> show(c, new InsetDrawable(new ColorDrawable(0xff008888), 10, 20, 30, 5)));
    s.add("shape oval", (c, p) -> { ShapeDrawable d = new ShapeDrawable(new OvalShape()); d.getPaint().setColor(0xff990099); show(c, d); });
    s.add("shape arc", (c, p) -> { ShapeDrawable d = new ShapeDrawable(new ArcShape(20, 200)); d.getPaint().setColor(0xff990099); show(c, d); });
    s.add("shape round", (c, p) -> { ShapeDrawable d = new ShapeDrawable(new RoundRectShape(new float[]{30, 30, 30, 30, 0, 0, 0, 0}, new RectF(12, 12, 12, 12), new float[]{10, 10, 10, 10, 10, 10, 10, 10})); d.getPaint().setColor(0xff990099); show(c, d); });
    s.add("shape path", (c, p) -> { Path path = new Path(); path.moveTo(0, 0); path.lineTo(10, 5); path.lineTo(0, 10); path.close(); show(c, new ShapeDrawable(new PathShape(path, 10, 10))); });
    s.add("paint drawable", (c, p) -> { PaintDrawable d = new PaintDrawable(0xffaa7700); d.setCornerRadius(24); show(c, d); });
    s.add("bitmap drawable", (c, p) -> { BitmapDrawable d = new BitmapDrawable(r, ((BitmapDrawable) context.getDrawable(R.drawable.checker)).getBitmap()); d.setTileModeXY(Shader.TileMode.REPEAT, Shader.TileMode.MIRROR); d.setAlpha(150); show(c, d); });
    s.add("list code", (c, p) -> { StateListDrawable l = new StateListDrawable(); l.addState(new int[]{android.R.attr.state_pressed}, new ColorDrawable(0xffff0000)); l.addState(new int[0], new ColorDrawable(0xff00ff00)); l.setState(PRESSED); show(c, l); });
    s.add("adaptive", (c, p) -> show(c, new AdaptiveIconDrawable(new ColorDrawable(0xff224466), context.getDrawable(R.drawable.icon_front))));
    s.add("color list", (c, p) -> show(c, new ColorStateListDrawable(ColorStateList.valueOf(0xff995511))));
    s.add("constant state", (c, p) -> { Drawable d = context.getDrawable(R.drawable.layers); show(c, d.getConstantState().newDrawable(r)); });
    s.add("intrinsic", (c, p) -> { Drawable d = context.getDrawable(R.drawable.vector_star); d.setBounds(0, 0, d.getIntrinsicWidth(), d.getIntrinsicHeight()); d.draw(c); Rect pad = new Rect(); context.getDrawable(R.drawable.bubble).getPadding(pad); p.setColor(0xff000000); c.drawRect(60 + pad.left, 60 + pad.top, 110 - pad.right, 110 - pad.bottom, p); });
    s.add("custom", (c, p) -> show(c, new Drawable() {
      @Override public void draw(Canvas k) { Rect b = getBounds(); p.setColor(0xff0066ff); k.drawOval(b.left, b.top, b.right, b.bottom, p); }
      @Override public void setAlpha(int a) {} @Override public void setColorFilter(ColorFilter f) {} @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }));
    s.add("custom in layers", (c, p) -> show(c, new LayerDrawable(new Drawable[]{new ColorDrawable(0xffffcc00), new InsetDrawable(context.getDrawable(R.drawable.vector_arc), 20)})));
  }
}
