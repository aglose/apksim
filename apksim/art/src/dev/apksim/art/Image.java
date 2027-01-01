package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;

/** android.widget.ImageView and ImageButton. */
class Image extends Widget {
  private static final String DRAWABLE = "Landroid/graphics/drawable/Drawable;", SCALE = "Landroid/widget/ImageView$ScaleType;";
  Obj drawable, tintList, tintMode, colorFilter;
  private String scale = "FIT_CENTER";
  private AffineTransform matrix = new AffineTransform(), fitted;
  private boolean adjust, cropPadding, baselineBottom;
  private int maxWidth = Integer.MAX_VALUE, maxHeight = Integer.MAX_VALUE, wide = -1, tall = -1, level, baseline = -1, imageAlpha = 255;
  private int[] state;
  private int resource;
  private Object uri;

  Image(Vm vm, Obj peer) {
    super(vm, peer);
    skipDraw = false;
    if (role.equals("ImageButton")) focusable = true;
  }
  @Override int defaultStyle() { return role.equals("ImageButton") ? A.imageButtonStyle : 0; }
  @Override Object getAccessibilityClassName() { return role.equals("ImageButton") ? "android.widget.ImageButton" : "android.widget.ImageView"; }

  @Override void styled(Attrs a) {
    super.styled(a);
    Obj d = a.drawable(A.src);
    baselineBottom = a.b(A.baselineAlignBottom, false);
    baseline = a.px(A.baseline, -1);
    maxWidth = a.px(A.maxWidth, Integer.MAX_VALUE);
    maxHeight = a.px(A.maxHeight, Integer.MAX_VALUE);
    cropPadding = a.b(A.cropToPadding, false);
    String[] names = {"MATRIX", "FIT_XY", "FIT_START", "FIT_CENTER", "FIT_END", "CENTER", "CENTER_CROP", "CENTER_INSIDE"};
    if (a.b(A.adjustViewBounds, false)) setAdjustViewBounds(true);
    int kind = a.i(A.scaleType, -1);
    if (kind >= 0) scale = names[kind];
    tintList = a.colors(A.tint);
    if (a.has(A.tintMode)) tintMode = tintMode(a.i(A.tintMode, 5));
    else if (tintList != null) tintMode = enumOf(vm, "Landroid/graphics/PorterDuff$Mode;", "SRC_ATOP");
    if (d != null) vSetImage(d);
  }
  private void vSetImage(Obj d) {
    String desc = "(" + DRAWABLE + ")V";
    if (has("setImageDrawable", desc)) up("setImageDrawable", desc, d); else setImageDrawable(d);
  }

  Obj getDrawable() { return drawable; }
  void setImageDrawable(Obj d) {
    if (d == drawable) return;
    resource = 0;
    uri = null;
    int w = wide, h = tall;
    update(d);
    if (w != wide || h != tall) vRequestLayout();
    invalidate();
  }
  private void update(Obj d) {
    if (drawable != null) {
      vm.call(drawable, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", (Object) null);
      if (attached) vm.call(drawable, "setVisible", "(ZZ)Z", 0, 0);
    }
    drawable = d;
    fitted = null;
    if (d == null) { wide = tall = -1; return; }
    vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
    if (attached) vm.call(d, "setLayoutDirection", "(I)Z", getLayoutDirection());
    Drawing.state(vm, d, getDrawableState());
    vm.call(d, "setVisible", "(ZZ)Z", bit(visibility == 0), 1);
    vm.call(d, "setLevel", "(I)Z", level);
    wide = Drawing.intrinsic(vm, d, true);
    tall = Drawing.intrinsic(vm, d, false);
    applyTint();
    configure();
  }
  private void applyTint() {
    if (drawable == null) return;
    if (tintList != null || tintMode != null) {
      drawable = (Obj) vm.call(drawable, "mutate", "()" + DRAWABLE);
      if (tintList != null) vm.call(drawable, "setTintList", "(" + Colors.LIST + ")V", tintList);
      if (tintMode != null) vm.call(drawable, "setTintMode", "(Landroid/graphics/PorterDuff$Mode;)V", tintMode);
    }
    if (filtered) vm.call(drawable, "setColorFilter", "(Landroid/graphics/ColorFilter;)V", colorFilter);
    if (imageAlpha != 255) { drawable = (Obj) vm.call(drawable, "mutate", "()" + DRAWABLE); vm.call(drawable, "setAlpha", "(I)V", imageAlpha); }
  }
  private boolean filtered;

  void setImageResource(int id) {
    if (id != 0 && id == resource && uri == null) return;
    int w = wide, h = tall;
    update(id == 0 ? null : drawable(id));
    resource = id;
    if (w != wide || h != tall) vRequestLayout();
    invalidate();
  }
  void setImageBitmap(Obj bitmap) {
    Obj d = null;
    if (bitmap != null) {
      d = vm.allocate("Landroid/graphics/drawable/BitmapDrawable;");
      vm.call(d, "<init>", "(Landroid/content/res/Resources;Landroid/graphics/Bitmap;)V", getResources(), bitmap);
    }
    vSetImage(d);
  }
  void setImageURI(Object u) {
    if (u == null) { setImageDrawable(null); return; }
    Object resolver = vm.call(context, "getContentResolver", "()Landroid/content/ContentResolver;");
    Object in = vm.call(resolver, "openInputStream", "(Landroid/net/Uri;)Ljava/io/InputStream;", u);
    Obj bitmap = (Obj) vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeStream", "(Ljava/io/InputStream;)Landroid/graphics/Bitmap;", in);
    setImageBitmap(bitmap);
    uri = u;
  }
  void setImageIcon(Obj icon) { setImageDrawable(icon == null ? null : (Obj) vm.call(icon, "loadDrawable", "(Landroid/content/Context;)" + DRAWABLE, context)); }
  void setImageState(int[] v, boolean merge) { state = v; mergeState = merge; if (drawable != null) { vRefresh(); resizeFrom(); } }
  private boolean mergeState;
  @Override int[] onCreateDrawableState(int extra) {
    if (state == null) return super.onCreateDrawableState(extra);
    return mergeState ? mergeDrawableStates(super.onCreateDrawableState(extra + state.length), state) : state;
  }
  void setImageLevel(int v) { level = v; if (drawable != null) { vm.call(drawable, "setLevel", "(I)Z", v); resizeFrom(); } }
  private void resizeFrom() {
    int w = Drawing.intrinsic(vm, drawable, true), h = Drawing.intrinsic(vm, drawable, false);
    if (w == wide && h == tall) return;
    wide = w;
    tall = h;
    fitted = null;
    vRequestLayout();
  }
  void setScaleType(Obj v) {
    if (v == null) throw new Vm.Thrown(new NullPointerException());
    if (scale.equals(v.data)) return;
    scale = (String) v.data;
    fitted = null;
    vRequestLayout();
    invalidate();
  }
  Obj getScaleType() { return enumOf(vm, SCALE, scale); }
  Obj getImageMatrix() {
    configure();
    Obj out = vm.construct("Landroid/graphics/Matrix;");
    ((AffineTransform) out.data).setTransform(fitted == null ? new AffineTransform() : fitted);
    return out;
  }
  void setImageMatrix(Obj m) {
    AffineTransform next = m == null ? new AffineTransform() : new AffineTransform((AffineTransform) m.data);
    if (next.equals(matrix)) return;
    matrix = next;
    fitted = null;
    invalidate();
  }
  void animateTransform(Obj m) { setImageMatrix(m); }
  void setAdjustViewBounds(boolean v) { adjust = v; if (v) setScaleType(enumOf(vm, SCALE, "FIT_CENTER")); }
  boolean getAdjustViewBounds() { return adjust; }
  int getMaxWidth() { return maxWidth; }
  void setMaxWidth(int v) { maxWidth = v; }
  int getMaxHeight() { return maxHeight; }
  void setMaxHeight(int v) { maxHeight = v; }
  boolean getCropToPadding() { return cropPadding; }
  void setCropToPadding(boolean v) { if (cropPadding != v) { cropPadding = v; invalidate(); } }
  void setBaseline(int v) { baseline = v; vRequestLayout(); }
  void setBaselineAlignBottom(boolean v) { baselineBottom = v; vRequestLayout(); }
  boolean getBaselineAlignBottom() { return baselineBottom; }
  @Override int getBaseline() { return baselineBottom ? measuredHeight : baseline; }
  void setImageTintList(Obj v) { tintList = v; if (tintMode == null) tintMode = enumOf(vm, "Landroid/graphics/PorterDuff$Mode;", "SRC_IN"); if (v == null && drawable != null) vm.call(drawable, "setTintList", "(" + Colors.LIST + ")V", (Object) null); applyTint(); invalidate(); }
  Obj getImageTintList() { return tintList; }
  void setImageTintMode(Obj v) { tintMode = v; applyTint(); invalidate(); }
  Obj getImageTintMode() { return tintMode; }
  Obj getImageTintBlendMode() { return blended(tintMode); }
  void setImageTintBlendMode(Obj v) { setImageTintMode(blend(v)); }
  void setColorFilter(int color) { setColorFilter(color, enumOf(vm, "Landroid/graphics/PorterDuff$Mode;", "SRC_ATOP")); }
  void setColorFilter(int color, Obj mode) { setColorFilter(Drawables.filter(vm, new Object[]{color, mode})); }
  void setColorFilter(Obj f) {
    if (filtered && f == colorFilter) return;
    colorFilter = f;
    filtered = true;
    if (drawable != null) drawable = (Obj) vm.call(drawable, "mutate", "()" + DRAWABLE);
    applyTint();
    invalidate();
  }
  void clearColorFilter() { setColorFilter(null); }
  Obj getColorFilter() { return colorFilter; }
  void setImageAlpha(int v) { if (imageAlpha == (v & 255)) return; imageAlpha = v & 255; if (drawable != null) { drawable = (Obj) vm.call(drawable, "mutate", "()" + DRAWABLE); vm.call(drawable, "setAlpha", "(I)V", imageAlpha); } invalidate(); }
  int getImageAlpha() { return imageAlpha; }
  void setAlpha(int v) { setImageAlpha(v); }

  @Override boolean verifyDrawable(Obj d) { return d != null && d == drawable || super.verifyDrawable(d); }
  @Override void invalidateDrawable(Obj d) { if (d == drawable && d != null) resizeFrom(); super.invalidateDrawable(d); }
  @Override void drawableStateChanged() {
    super.drawableStateChanged();
    if (drawable != null && Drawing.state(vm, drawable, getDrawableState())) { resizeFrom(); invalidate(); }
  }
  @Override void drawableHotspotChanged(float x, float y) {
    super.drawableHotspotChanged(x, y);
    if (drawable != null) vm.call(drawable, "setHotspot", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y));
  }
  @Override void jumpDrawablesToCurrentState() { super.jumpDrawablesToCurrentState(); if (drawable != null) vm.call(drawable, "jumpToCurrentState", "()V"); }
  @Override void onRtlPropertiesChanged(int dir) { if (drawable != null) vm.call(drawable, "setLayoutDirection", "(I)Z", dir); }
  @Override void onVisibilityAggregated(boolean v) { super.onVisibilityAggregated(v); if (drawable != null) vm.call(drawable, "setVisible", "(ZZ)Z", bit(v), 0); }
  @Override void onAttachedToWindow() { super.onAttachedToWindow(); if (drawable != null) vm.call(drawable, "setVisible", "(ZZ)Z", bit(visibility == 0), 0); }
  @Override void onDetachedFromWindow() { super.onDetachedFromWindow(); if (drawable != null) vm.call(drawable, "setVisible", "(ZZ)Z", 0, 0); }

  @Override void onMeasure(int ws, int hs) {
    int w = 0, h = 0;
    float aspect = 0;
    boolean resizeW = false, resizeH = false;
    if (drawable != null) {
      w = Math.max(1, wide);
      h = Math.max(1, tall);
      if (adjust && wide > 0 && tall > 0) { resizeW = mode(ws) != EXACTLY; resizeH = mode(hs) != EXACTLY; aspect = (float) w / h; }
    }
    int px = padLeft + padRight, py = padTop + padBottom, mw, mh;
    if (resizeW || resizeH) {
      mw = adjusted(w + px, maxWidth, ws);
      mh = adjusted(h + py, maxHeight, hs);
      if (aspect != 0 && mh - py > 0 && Math.abs((float) (mw - px) / (mh - py) - aspect) > 1e-7) {
        boolean done = false;
        if (resizeW) {
          int next = (int) (aspect * (mh - py)) + px;
          if (!resizeH) mw = adjusted(next, maxWidth, ws);
          if (next <= mw) { mw = next; done = true; }
        }
        if (!done && resizeH) {
          int next = (int) ((mw - px) / aspect) + py;
          if (!resizeW) mh = adjusted(next, maxHeight, hs);
          if (next <= mh) mh = next;
        }
      }
      setMeasuredDimension(mw, mh);
      return;
    }
    setMeasuredDimension(resolveSizeAndState(Math.max(w + px, suggestedWidth()), ws, 0), resolveSizeAndState(Math.max(h + py, suggestedHeight()), hs, 0));
  }
  private static int adjusted(int want, int max, int spec) {
    return switch (mode(spec)) { case EXACTLY -> size(spec); case AT_MOST -> Math.min(Math.min(want, size(spec)), max); default -> Math.min(want, max); };
  }
  @Override boolean setFrame(int l, int t, int r, int b) { boolean changed = super.setFrame(l, t, r, b); if (changed) fitted = null; return changed; }
  @Override void setPadding(int l, int t, int r, int b) { super.setPadding(l, t, r, b); fitted = null; }

  private int fitW, fitH;
  private void configure() {
    if (drawable == null || width == 0 && height == 0 || fitted != null && fitW == width - padLeft - padRight && fitH == height - padTop - padBottom) return;
    int vw = width - padLeft - padRight, vh = height - padTop - padBottom;
    fitW = vw;
    fitH = vh;
    fitted = new AffineTransform();
    if (wide <= 0 || tall <= 0 || scale.equals("FIT_XY")) { Drawing.bounds(vm, drawable, 0, 0, vw, vh); return; }
    Drawing.bounds(vm, drawable, 0, 0, wide, tall);
    float sx = (float) vw / wide, sy = (float) vh / tall;
    if (scale.equals("MATRIX")) { fitted = matrix; return; }
    if (vw == wide && vh == tall) return;
    switch (scale) {
      case "CENTER" -> fitted.translate(Math.round((vw - wide) * .5f), Math.round((vh - tall) * .5f));
      case "CENTER_CROP" -> {
        float s = Math.max(sx, sy);
        fitted.translate(Math.round((vw - wide * s) * .5f), Math.round((vh - tall * s) * .5f));
        fitted.scale(s, s);
      }
      case "CENTER_INSIDE" -> {
        float s = Math.min(1, Math.min(sx, sy));
        fitted.translate(Math.round((vw - wide * s) * .5f), Math.round((vh - tall * s) * .5f));
        fitted.scale(s, s);
      }
      default -> {
        float s = Math.min(sx, sy), k = scale.equals("FIT_START") ? 0 : scale.equals("FIT_END") ? 1 : .5f;
        fitted.translate((vw - wide * s) * k, (vh - tall * s) * k);
        fitted.scale(s, s);
      }
    }
  }
  @Override void onDraw(Obj canvas) {
    if (drawable == null || wide == 0 || tall == 0) return;
    configure();
    GuestCanvas c = (GuestCanvas) canvas.data;
    int count = c.save();
    try {
      if (cropPadding) c.clip(new java.awt.Rectangle(scrollX + padLeft, scrollY + padTop, width - padLeft - padRight, height - padTop - padBottom), "INTERSECT");
      c.concat(AffineTransform.getTranslateInstance(padLeft, padTop));
      if (fitted != null && !fitted.isIdentity()) c.concat(fitted);
      Drawing.draw(vm, drawable, c);
    } finally { while (c.saveCount() > count) c.restore(); }
  }
  @Override boolean isOpaque() { return super.isOpaque() || drawable != null && imageAlpha == 255 && scale.equals("FIT_XY") && (int) vm.call(drawable, "getOpacity", "()I") == -1; }
  @Override boolean hasOverlappingRendering() { return backgroundDrawable != null; }
}
