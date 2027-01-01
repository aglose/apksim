package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** ProgressBar, SeekBar and RatingBar. */
class Progress extends Widget {
  static final String CALLBACK = "(Landroid/graphics/drawable/Drawable$Callback;)V";
  int min, max = 100, progress, secondary, minW, maxW, minH, maxH;
  boolean indeterminate, onlyIndeterminate;
  Obj bar, spin, tint, tintMode, backTint, secondTint, spinTint;
  private long started;
  private float shown = -1, shownFrom;
  private long shownAt;

  Progress(Vm vm, Obj peer) { super(vm, peer); skipDraw = false; minW = minH = 24; maxW = maxH = 48; /* pixels, on any density */ }
  @Override int defaultStyle() { return A.progressBarStyle; }
  @Override Object getAccessibilityClassName() { return "android.widget.ProgressBar"; }

  @Override void styled(Attrs a) {
    super.styled(a);
    tint = a.colors(A.progressTint);
    backTint = a.colors(A.progressBackgroundTint);
    secondTint = a.colors(A.secondaryProgressTint);
    spinTint = a.colors(A.indeterminateTint);
    if (a.has(A.progressTintMode)) tintMode = tintMode(a.i(A.progressTintMode, -1));
    minW = a.px(A.minWidth, minW);
    maxW = a.px(A.maxWidth, maxW);
    minH = a.px(A.minHeight, minH);
    maxH = a.px(A.maxHeight, maxH);
    // These are limits of the bar's own content here, not of the view.
    minimumWidth = minimumHeight = 0;
    Obj d = a.drawable(A.progressDrawable);
    if (d != null) setProgressDrawable(d);
    max = a.i(A.max, max);
    min = a.i(A.min, min);
    progress = Math.max(min, Math.min(max, a.i(A.progress, progress)));
    secondary = Math.max(min, Math.min(max, a.i(A.secondaryProgress, secondary)));
    d = a.drawable(A.indeterminateDrawable);
    if (d != null) setIndeterminateDrawable(d);
    onlyIndeterminate = a.b(A.indeterminateOnly, onlyIndeterminate);
    setIndeterminate(onlyIndeterminate || a.b(A.indeterminate, indeterminate));
    levels();
  }

  private Obj layer(int id) {
    if (bar == null || !vm.isInstance(bar, "Landroid/graphics/drawable/LayerDrawable;")) return null;
    return (Obj) vm.call(bar, "findDrawableByLayerId", "(I)Landroid/graphics/drawable/Drawable;", id);
  }
  private void tints() {
    Obj main = layer(0x0102000d), back = layer(0x01020000), second = layer(0x0102000f);
    if (tint != null || tintMode != null) tint(main != null ? main : bar, tint, tintMode);
    if (backTint != null) tint(back, backTint, null);
    if (secondTint != null) tint(second, secondTint, null);
  }
  float fraction(int v) { return max > min ? (float) (v - min) / (max - min) : 0; }
  void levels() {
    if (bar == null) return;
    Obj main = layer(0x0102000d), second = layer(0x0102000f);
    float at = shown < 0 ? fraction(progress) : shown;
    if (second != null) vm.call(second, "setLevel", "(I)Z", (int) (10000 * fraction(secondary)));
    vm.call(main != null ? main : bar, "setLevel", "(I)Z", (int) (10000 * at));
    invalidate();
  }

  boolean isIndeterminate() { return indeterminate; }
  void setIndeterminate(boolean v) {
    if (onlyIndeterminate && indeterminate || v == indeterminate) return;
    indeterminate = v;
    started = vm.framework.now();
    animated(v);
    invalidate();
  }
  private void animated(boolean run) {
    if (spin == null || !vm.isInstance(spin, "Landroid/graphics/drawable/Animatable;")) return;
    vm.call(spin, run && attached && visibility == 0 ? "start" : "stop", "()V");
  }
  @Override void onAttachedToWindow() { super.onAttachedToWindow(); if (indeterminate) { started = vm.framework.now(); animated(true); } }
  @Override void onDetachedFromWindow() { super.onDetachedFromWindow(); if (indeterminate) animated(false); }
  @Override void onVisibilityAggregated(boolean v) { if (indeterminate) animated(v); }

  Obj getProgressDrawable() { return bar; }
  void setProgressDrawable(Obj d) {
    if (d == bar) return;
    if (bar != null) vm.call(bar, "setCallback", CALLBACK, (Object) null);
    bar = d;
    if (d != null) {
      vm.call(d, "setCallback", CALLBACK, peer);
      Drawing.state(vm, d, getDrawableState());
      int h = Drawing.minimum(vm, d, false);
      if (maxH < h) { maxH = h; vRequestLayout(); }
      tints();
    }
    fit(width, height);
    levels();
  }
  void setProgressDrawableTiled(Obj d) { setProgressDrawable(d); }
  Obj getIndeterminateDrawable() { return spin; }
  void setIndeterminateDrawable(Obj d) {
    if (d == spin) return;
    if (spin != null) { animated(false); vm.call(spin, "setCallback", CALLBACK, (Object) null); }
    spin = d;
    if (d != null) {
      vm.call(d, "setCallback", CALLBACK, peer);
      Drawing.state(vm, d, getDrawableState());
      if (spinTint != null) tint(d, spinTint, spinMode);
    }
    fit(width, height);
    if (indeterminate) animated(true);
    invalidate();
  }
  void setIndeterminateDrawableTiled(Obj d) { setIndeterminateDrawable(d); }
  Obj getCurrentDrawable() { return indeterminate ? spin : bar; }
  void setProgressTintList(Obj v) { tint = v; tints(); invalidate(); }
  Obj getProgressTintList() { return tint; }
  void setProgressTintMode(Obj v) { tintMode = v; tints(); invalidate(); }
  void setProgressTintBlendMode(Obj v) { setProgressTintMode(blend(v)); }
  Obj getProgressTintMode() { return tintMode; }
  Obj getProgressTintBlendMode() { return blended(tintMode); }
  private Obj backMode, secondMode, spinMode;
  Obj getProgressBackgroundTintMode() { return backMode; }
  Obj getProgressBackgroundTintBlendMode() { return blended(backMode); }
  void setProgressBackgroundTintBlendMode(Obj v) { setProgressBackgroundTintMode(blend(v)); }
  void setSecondaryProgressTintMode(Obj v) { secondMode = v; tint(layer(0x0102000f), secondTint, v); invalidate(); }
  void setSecondaryProgressTintBlendMode(Obj v) { setSecondaryProgressTintMode(blend(v)); }
  Obj getSecondaryProgressTintMode() { return secondMode; }
  Obj getSecondaryProgressTintBlendMode() { return blended(secondMode); }
  Obj getIndeterminateTintMode() { return spinMode; }
  Obj getIndeterminateTintBlendMode() { return blended(spinMode); }
  void setIndeterminateTintBlendMode(Obj v) { setIndeterminateTintMode(blend(v)); }
  void setProgressBackgroundTintList(Obj v) { backTint = v; tints(); invalidate(); }
  Obj getProgressBackgroundTintList() { return backTint; }
  void setProgressBackgroundTintMode(Obj v) { backMode = v; tint(layer(0x01020000), backTint, v); invalidate(); }
  void setSecondaryProgressTintList(Obj v) { secondTint = v; tints(); invalidate(); }
  Obj getSecondaryProgressTintList() { return secondTint; }
  void setIndeterminateTintList(Obj v) { spinTint = v; tint(spin, v, spinMode); invalidate(); }
  Obj getIndeterminateTintList() { return spinTint; }
  void setIndeterminateTintMode(Obj v) { spinMode = v; tint(spin, spinTint, v); invalidate(); }
  int getProgress() { return indeterminate ? 0 : progress; }
  int getSecondaryProgress() { return indeterminate ? 0 : secondary; }
  int getMax() { return max; }
  int getMin() { return min; }
  void setMax(int v) { v = Math.max(min, v); if (v == max) return; max = v; progress = Math.min(progress, max); levels(); changed(fraction(progress), false); }
  void setMin(int v) { v = Math.min(max, v); if (v == min) return; min = v; progress = Math.max(progress, min); levels(); changed(fraction(progress), false); }
  void setProgress(int v) { put(v, false, false); }
  void setProgress(int v, boolean animate) { put(v, false, animate); }
  boolean put(int v, boolean user, boolean animate) {
    if (indeterminate) return false;
    v = Math.max(min, Math.min(max, v));
    if (v == progress) return false;
    if (animate && attached) { shownFrom = shown < 0 ? fraction(progress) : shown; shownAt = vm.framework.now(); shown = shownFrom; }
    else shown = -1;
    progress = v;
    levels();
    changed(fraction(v), user);
    return true;
  }
  void changed(float scale, boolean user) {}
  @Override int accessible(Obj info) {
    if (indeterminate) return 0;
    Beans.set(info, "rangeInfo", vm.callStatic(AccessNodes.RANGE, "obtain", "(IFFF)" + AccessNodes.RANGE, 0,
        Float.floatToIntBits(min), Float.floatToIntBits(max), Float.floatToIntBits(progress)));
    return 0;
  }
  void setSecondaryProgress(int v) { if (indeterminate) return; secondary = Math.max(min, Math.min(max, v)); levels(); }
  void incrementProgressBy(int by) { setProgress(progress + by); }
  void incrementSecondaryProgressBy(int by) { setSecondaryProgress(secondary + by); }
  void setMinWidth(int v) { minW = v; vRequestLayout(); }
  void setMaxWidth(int v) { maxW = v; vRequestLayout(); }
  void setMinHeight(int v) { minH = v; vRequestLayout(); }
  void setMaxHeight(int v) { maxH = v; vRequestLayout(); }
  int getMinWidth() { return minW; }
  int getMaxWidth() { return maxW; }
  int getMinHeight() { return minH; }
  int getMaxHeight() { return maxH; }
  boolean isAnimating() { return indeterminate && attached; }
  @Override boolean speaks() { return true; }
  private Obj curve;
  int spinTime = 4000;
  void setInterpolator(Obj i) { curve = i; }
  void setInterpolator(Obj c, int id) { curve = Interpolators.load(vm, c, id); }
  Object getInterpolator() { return curve; }

  @Override boolean verifyDrawable(Obj d) { return d != null && (d == bar || d == spin) || super.verifyDrawable(d); }
  @Override void drawableStateChanged() {
    super.drawableStateChanged();
    boolean changed = bar != null && Drawing.state(vm, bar, getDrawableState());
    if (spin != null) changed |= Drawing.state(vm, spin, getDrawableState());
    if (changed) invalidate();
  }
  @Override void jumpDrawablesToCurrentState() { super.jumpDrawablesToCurrentState(); if (bar != null) vm.call(bar, "jumpToCurrentState", "()V"); if (spin != null) vm.call(spin, "jumpToCurrentState", "()V"); }

  @Override void onMeasure(int ws, int hs) {
    int w = 0, h = 0;
    Obj d = getCurrentDrawable();
    if (d != null) {
      w = Math.max(minW, Math.min(maxW, Drawing.intrinsic(vm, d, true)));
      h = Math.max(minH, Math.min(maxH, Drawing.intrinsic(vm, d, false)));
    }
    setMeasuredDimension(resolveSizeAndState(w + padLeft + padRight, ws, 0), resolveSizeAndState(h + padTop + padBottom, hs, 0));
  }
  @Override void onSizeChanged(int w, int h, int ow, int oh) { fit(w, h); }
  void fit(int w, int h) {
    int rw = w - padLeft - padRight, rh = h - padTop - padBottom, right = rw, bottom = rh, top = 0, left = 0;
    if (spin != null) {
      int iw = Drawing.intrinsic(vm, spin, true), ih = Drawing.intrinsic(vm, spin, false);
      if (onlyIndeterminate && !vm.isInstance(spin, "Landroid/graphics/drawable/AnimationDrawable;") && iw > 0 && ih > 0) {
        float want = (float) iw / ih, have = rh == 0 ? want : (float) rw / rh;
        if (Math.abs(want - have) > 1e-6) {
          if (have > want) { int use = (int) (rh * want); left = (rw - use) / 2; right = left + use; }
          else { int use = (int) (rw / want); top = (rh - use) / 2; bottom = top + use; }
        }
      }
      Drawing.bounds(vm, spin, left, top, right, bottom);
    }
    if (bar != null) Drawing.bounds(vm, bar, 0, 0, Math.max(0, rw), Math.max(0, rh));
  }
  @Override void onDraw(Obj canvas) {
    if (shown >= 0) {
      float t = (vm.framework.now() - shownAt) / 80f;
      if (t >= 1) shown = -1; else { shown = shownFrom + (fraction(progress) - shownFrom) * t; postInvalidateOnAnimation(); }
      Obj main = layer(0x0102000d);
      if (bar != null) vm.call(main != null ? main : bar, "setLevel", "(I)Z", (int) (10000 * (shown < 0 ? fraction(progress) : shown)));
    }
    Obj d = getCurrentDrawable();
    if (d == null) return;
    GuestCanvas c = (GuestCanvas) canvas.data;
    if (indeterminate && attached && !vm.isInstance(d, "Landroid/graphics/drawable/Animatable;")) {
      float turn = (vm.framework.now() - started) % spinTime / (float) spinTime;
      // Drawables that turn with their level are driven from here.
      vm.call(d, "setLevel", "(I)Z", (int) (10000 * (curve == null ? turn : Interpolators.at(vm, curve, turn))));
      postInvalidateOnAnimation();
    }
    Drawing.at(c, rtl() && bar == d ? width - padRight : padLeft, padTop, () -> {
      if (rtl() && bar == d) c.concat(java.awt.geom.AffineTransform.getScaleInstance(-1, 1));
      Drawing.draw(vm, d, c);
    });
  }
  @Override Obj onSaveInstanceState() { return saved(progress, secondary); }
  @Override void onRestoreInstanceState(Obj state) {
    if (state == null || !(state.data instanceof Saved s) || s.values().length != 2) { super.onRestoreInstanceState(state); return; }
    setProgress((int) s.values()[0]);
    setSecondaryProgress((int) s.values()[1]);
  }

  /** AbsSeekBar and SeekBar. */
  static class Seek extends Progress {
    private Obj thumb, tick, thumbTint, tickTint;
    private int offset, increment = 1;
    boolean dragging;
    Object listener;
    private float startX, disabledAlpha = 1;
    private boolean splitTrack;
    Seek(Vm vm, Obj peer) { super(vm, peer); focusable = true; }
    @Override int defaultStyle() { return A.seekBarStyle; }
    @Override Object getAccessibilityClassName() { return "android.widget.SeekBar"; }
    @Override void styled(Attrs a) {
      super.styled(a);
      thumbTint = a.colors(A.thumbTint);
      disabledAlpha = a.f(A.disabledAlpha, 1);
      splitTrack = a.b(A.splitTrack, false);
      setThumb(a.drawable(A.thumb));
      if (a.has(A.thumbOffset)) setThumbOffset(a.px(A.thumbOffset, 0));
      tick = a.drawable(A.tickMark);
      tickTint = a.colors(A.tickMarkTint);
      tint(tick, tickTint, null);
      if (max > 20 * increment) increment = Math.max(1, Math.round(max / 20f));
    }
    Obj getThumb() { return thumb; }
    void setThumb(Obj d) {
      if (thumb == d && d != null) return;
      if (thumb != null) vm.call(thumb, "setCallback", CALLBACK, (Object) null);
      thumb = d;
      if (d != null) {
        vm.call(d, "setCallback", CALLBACK, peer);
        offset = Drawing.intrinsic(vm, d, true) / 2;
        Drawing.state(vm, d, getDrawableState());
        tint(d, thumbTint, null);
      }
      vRequestLayout();
      invalidate();
    }
    void setThumbOffset(int v) { offset = v; invalidate(); }
    int getThumbOffset() { return offset; }
    void setThumbTintList(Obj v) { thumbTint = v; tint(thumb, v, thumbMode); invalidate(); }
    Obj getThumbTintList() { return thumbTint; }
    private Obj thumbMode, tickMode;
    void setThumbTintMode(Obj v) { thumbMode = v; tint(thumb, thumbTint, v); invalidate(); }
    Obj getThumbTintMode() { return thumbMode; }
    void setThumbTintBlendMode(Obj v) { setThumbTintMode(blend(v)); }
    Obj getThumbTintBlendMode() { return blended(thumbMode); }
    Obj getTickMarkTintList() { return tickTint; }
    void setTickMarkTintMode(Obj v) { tickMode = v; tint(tick, tickTint, v); invalidate(); }
    Obj getTickMarkTintMode() { return tickMode; }
    void setTickMarkTintBlendMode(Obj v) { setTickMarkTintMode(blend(v)); }
    Obj getTickMarkTintBlendMode() { return blended(tickMode); }
    void setTickMark(Obj d) { tick = d; invalidate(); }
    Obj getTickMark() { return tick; }
    void setTickMarkTintList(Obj v) { tickTint = v; tint(tick, v, null); invalidate(); }
    void setSplitTrack(boolean v) { splitTrack = v; invalidate(); }
    boolean getSplitTrack() { return splitTrack; }
    @Override int accessible(Obj info) {
      super.accessible(info);
      if (!enabled || indeterminate || !tracks()) return 0;
      vm.call(info, "addAction", "(" + AccessNodes.ACTION + ")V", AccessNodes.action(vm, SET, null));
      return (progress > min ? AccessNodes.SCROLL_BACKWARD : 0) | (progress < max ? AccessNodes.SCROLL_FORWARD : 0);
    }
    private static final int SET = 0x0102003d; // accessibilityActionSetProgress
    @Override boolean act(int action, Obj args) {
      if (!enabled || !tracks()) return false;
      int to;
      if (action == AccessNodes.SCROLL_FORWARD || action == AccessNodes.SCROLL_BACKWARD) {
        int by = Math.max(1, Math.round((max - min) / 20f));
        to = progress + (action == AccessNodes.SCROLL_FORWARD ? by : -by);
      } else if (action == SET && args != null)
        to = (int) Float.intBitsToFloat((int) vm.call(args, "getFloat", "(Ljava/lang/String;F)F", "android.view.accessibility.action.ARGUMENT_PROGRESS_VALUE", Float.floatToIntBits(progress)));
      else return false;
      if (!put(to, true, false)) return false;
      if (this instanceof Rating r) r.tell(true);
      return true;
    }
    void setKeyProgressIncrement(int v) { increment = Math.abs(v); }
    int getKeyProgressIncrement() { return increment; }
    void setOnSeekBarChangeListener(Object o) { listener = o; }
    @Override void changed(float scale, boolean user) {
      if (listener != null) vm.call(listener, "onProgressChanged", "(Landroid/widget/SeekBar;IZ)V", peer, progress, bit(user));
      invalidate();
    }
    @Override boolean verifyDrawable(Obj d) { return d != null && (d == thumb || d == tick) || super.verifyDrawable(d); }
    @Override void drawableStateChanged() {
      super.drawableStateChanged();
      if (bar != null && disabledAlpha < 1) vm.call(bar, "setAlpha", "(I)V", enabled ? 255 : (int) (255 * disabledAlpha));
      if (thumb != null && Drawing.state(vm, thumb, getDrawableState())) invalidate();
    }
    @Override void drawableHotspotChanged(float x, float y) { super.drawableHotspotChanged(x, y); if (thumb != null) vm.call(thumb, "setHotspot", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y)); }
    @Override void onMeasure(int ws, int hs) {
      Obj d = getCurrentDrawable();
      int th = thumb == null ? 0 : Drawing.intrinsic(vm, thumb, false), w = 0, h = 0;
      if (d != null) {
        w = Math.max(minW, Math.min(maxW, Drawing.intrinsic(vm, d, true)));
        h = Math.max(th, Math.max(minH, Math.min(maxH, Drawing.intrinsic(vm, d, false))));
      }
      setMeasuredDimension(resolveSizeAndState(w + padLeft + padRight, ws, 0), resolveSizeAndState(h + padTop + padBottom, hs, 0));
    }
    @Override void fit(int w, int h) {
      super.fit(w, h);
      if (bar == null) return;
      int room = h - padTop - padBottom, use = Math.min(maxH, room), top = (room - use) / 2;
      Drawing.bounds(vm, bar, 0, top, Math.max(0, w - padLeft - padRight), top + use);
    }
    @Override void onDraw(Obj canvas) {
      GuestCanvas c = (GuestCanvas) canvas.data;
      super.onDraw(canvas);
      int room = width - padLeft - padRight;
      if (tick != null && max - min > 1) {
        int w = Drawing.intrinsic(vm, tick, true), h = Drawing.intrinsic(vm, tick, false), hw = w >= 0 ? w / 2 : 1, hh = h >= 0 ? h / 2 : 1;
        for (int i = 0; i <= max - min; i++) {
          double x = padLeft + (double) room * i / (max - min);
          Drawing.bounds(vm, tick, -hw, -hh, hw, hh);
          Drawing.at(c, x, height / 2.0, () -> Drawing.draw(vm, tick, c));
        }
      }
      if (thumb == null) return;
      int w = Drawing.intrinsic(vm, thumb, true), h = Drawing.intrinsic(vm, thumb, false), track = room - w + offset * 2;
      float at = fraction(progress);
      int x = Math.round((rtl() ? 1 - at : at) * track) + padLeft - offset, y = padTop + (height - padTop - padBottom - h) / 2;
      Drawing.bounds(vm, thumb, x, y, x + w, y + h);
      if (backgroundDrawable != null) vm.call(backgroundDrawable, "setHotspotBounds", "(IIII)V", x, y, x + w, y + h);
      Drawing.draw(vm, thumb, c);
    }
    private void track(Motion e) {
      vHotspot(e.x(), e.y());
      int room = width - padLeft - padRight;
      float at = Math.max(0, Math.min(1, (e.x() - padLeft) / Math.max(1, room)));
      put(Math.round(min + (rtl() ? 1 - at : at) * (max - min)), true, false);
    }
    void startTrackingTouch() { dragging = true; if (listener != null) vm.call(listener, "onStartTrackingTouch", "(Landroid/widget/SeekBar;)V", peer); }
    void stopTrackingTouch() { dragging = false; if (listener != null) vm.call(listener, "onStopTrackingTouch", "(Landroid/widget/SeekBar;)V", peer); }
    private void begin(Motion e) {
      vPressed(true);
      startTrackingTouch();
      track(e);
      claim(true);
    }
    boolean scrollsInside() {
      for (View p = parent; p instanceof Group g; p = p.parent) if (g.vDelayPress()) return true;
      return false;
    }
    @Override boolean onTouchEvent(Motion e) {
      if (!enabled || !tracks()) return false;
      switch (e.masked()) {
        case 0 -> { startX = e.x(); if (!scrollsInside()) begin(e); }
        case 2 -> { if (dragging) track(e); else if (Math.abs(e.x() - startX) > 16) begin(e); }
        case 1 -> {
          if (dragging) track(e); else { startTrackingTouch(); track(e); }
          stopTrackingTouch();
          vPressed(false);
          invalidate();
        }
        case 3 -> { if (dragging) { stopTrackingTouch(); vPressed(false); } invalidate(); }
        default -> {}
      }
      return true;
    }
    boolean tracks() { return true; }
    @Override boolean onKeyDown(int code, Keys e) {
      int by = switch (code) { case 21, 69 -> -increment; case 22, 70, 81 -> increment; default -> 0; };
      if (rtl()) by = -by;
      if (by != 0 && enabled && put(progress + by, true, true)) return true;
      return super.onKeyDown(code, e);
    }
  }

  static final class Rating extends Seek {
    private int stars = 5, before = -1;
    private Object changedListener;
    private boolean indicator;
    Rating(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.ratingBarStyle; }
    @Override Object getAccessibilityClassName() { return "android.widget.RatingBar"; }
    @Override void styled(Attrs a) {
      super.styled(a);
      setIsIndicator(a.b(A.isIndicator, indicator));
      stars = a.i(A.numStars, stars);
      float rating = a.f(A.rating, -1), step = a.f(A.stepSize, .5f);
      setStepSize(step >= 0 ? step : .5f);
      if (rating >= 0) setRating(rating);
    }
    @Override boolean tracks() { return !indicator; }
    void setIsIndicator(boolean v) { indicator = v; if (v) focusable = false; }
    boolean isIndicator() { return indicator; }
    void setNumStars(int v) { if (v > 0) { stars = v; vRequestLayout(); } }
    int getNumStars() { return stars; }
    private float per() { return max > 0 ? (float) max / stars : 1; }
    void setRating(float v) { setProgress(Math.round(v * per())); }
    float getRating() { return progress / per(); }
    void setStepSize(float v) { if (v <= 0) return; float r = getRating(); max = Math.round(stars / v); progress = Math.round(r * per()); levels(); }
    float getStepSize() { return (float) stars / max; }
    void setOnRatingBarChangeListener(Object o) { changedListener = o; }
    Object getOnRatingBarChangeListener() { return changedListener; }
    private void tell(boolean user) { if (changedListener != null) vm.call(changedListener, "onRatingChanged", "(Landroid/widget/RatingBar;FZ)V", peer, Float.floatToIntBits(getRating()), bit(user)); }
    @Override void changed(float scale, boolean user) { invalidate(); if (!user) tell(false); }
    @Override void startTrackingTouch() { before = progress; dragging = true; }
    @Override void stopTrackingTouch() { dragging = false; if (progress != before) tell(true); }
    @Override void onMeasure(int ws, int hs) {
      super.onMeasure(ws, hs);
      if (bar == null) return;
      int one = Drawing.intrinsic(vm, bar, true);
      if (one > 0) setMeasuredDimension(resolveSizeAndState(one * stars + padLeft + padRight, ws, 0), measuredHeight);
    }
    @Override void onDraw(Obj canvas) {
      Obj d = bar;
      if (d == null) return;
      GuestCanvas c = (GuestCanvas) canvas.data;
      int one = Math.max(1, (width - padLeft - padRight) / stars);
      // One star image is repeated, each with its own share of the rating.
      for (int i = 0; i < stars; i++) {
        float full = Math.max(0, Math.min(1, getRating() - i));
        for (int id : new int[]{0x0102000d, 0x0102000f}) {
          Obj layer = (Obj) (vm.isInstance(d, "Landroid/graphics/drawable/LayerDrawable;") ? vm.call(d, "findDrawableByLayerId", "(I)Landroid/graphics/drawable/Drawable;", id) : null);
          if (layer != null) vm.call(layer, "setLevel", "(I)Z", (int) (full * 10000));
        }
        Drawing.bounds(vm, d, 0, 0, one, height - padTop - padBottom);
        Drawing.at(c, padLeft + i * one, padTop, () -> Drawing.draw(vm, d, c));
      }
    }
  }
}
