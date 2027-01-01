package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** CompoundButton and its kinds, CheckedTextView and RadioGroup. */
final class Buttons {
  static final int[] CHECKED = {0x010100a0};
  private static final String LISTENER = "(Landroid/widget/CompoundButton;Z)V";
  private Buttons() {}

  static class Compound extends Text {
    boolean on, broadcasting, fromCode;
    Obj button, buttonTint, buttonMode;
    Object listener, internal;
    Compound(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return role.equals("CheckBox") ? A.checkboxStyle : 0; }
    @Override Object getAccessibilityClassName() { return "android.widget." + (role.equals("CompoundButton") ? "CompoundButton" : role); }
    @Override void styled(Attrs a) {
      super.styled(a);
      buttonTint = a.colors(A.buttonTint);
      if (a.has(A.buttonTintMode)) buttonMode = tintMode(a.i(A.buttonTintMode, -1));
      Obj d = a.drawable(A.button);
      if (d != null) setButtonDrawable(d);
      vChecked(a.b(A.checked, false));
    }
    final void vChecked(boolean v) { if (has("setChecked", "(Z)V")) up("setChecked", "(Z)V", bit(v)); else setChecked(v); }
    boolean isChecked() { return on; }
    void setChecked(boolean v) {
      fromCode = true;
      if (on == v) return;
      on = v;
      vRefresh();
      if (broadcasting) return;
      broadcasting = true;
      try {
        if (listener != null) vm.call(listener, "onCheckedChanged", LISTENER, peer, bit(v));
        if (parent instanceof RadioBox g && this instanceof Radio r) g.changed(r, v);
      } finally { broadcasting = false; }
    }
    void toggle() { vChecked(!on); }
    @Override int getAutofillType() { return isEnabled() ? 2 : 0; }
    @Override Obj getAutofillValue() { return isEnabled() ? fills(2, bit(on)) : null; }
    @Override void autofill(Obj value) { if (isEnabled() && kind(value) == 2) vChecked((int) Beans.value(value, "toggleValue", "Z") != 0); }
    void setOnCheckedChangeListener(Object o) { listener = o; }
    @Override boolean performClick() {
      if (has("toggle", "()V")) up("toggle", "()V"); else toggle();
      super.performClick();
      return true;
    }
    @Override int[] onCreateDrawableState(int extra) { return on ? mergeDrawableStates(super.onCreateDrawableState(extra + 1), CHECKED) : super.onCreateDrawableState(extra); }
    Obj getButtonDrawable() { return button; }
    void setButtonDrawable(int id) { setButtonDrawable(id == 0 ? null : drawable(id)); }
    void setButtonDrawable(Obj d) {
      if (d == button) return;
      if (button != null) vm.call(button, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", (Object) null);
      button = d;
      if (d != null) {
        vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
        Drawing.state(vm, d, getDrawableState());
        setMinHeight(Drawing.intrinsic(vm, d, false));
        tint(d, buttonTint, buttonMode);
      }
      vRequestLayout();
      invalidate();
    }
    void setButtonTintList(Obj v) { buttonTint = v; tint(button, v, buttonMode); invalidate(); }
    Obj getButtonTintList() { return buttonTint; }
    void setButtonTintMode(Obj v) { buttonMode = v; tint(button, buttonTint, v); invalidate(); }
    void setButtonTintBlendMode(Obj v) { setButtonTintMode(blend(v)); }
    Obj getButtonTintMode() { return buttonMode; }
    Obj getButtonTintBlendMode() { return blended(buttonMode); }
    @Override boolean verifyDrawable(Obj d) { return d != null && d == button || super.verifyDrawable(d); }
    @Override void drawableStateChanged() { super.drawableStateChanged(); if (button != null && Drawing.state(vm, button, getDrawableState())) invalidate(); }
    @Override void jumpDrawablesToCurrentState() { super.jumpDrawablesToCurrentState(); if (button != null) vm.call(button, "jumpToCurrentState", "()V"); }
    @Override int getCompoundPaddingLeft() { return super.getCompoundPaddingLeft() + (rtl() || button == null ? 0 : Drawing.intrinsic(vm, button, true)); }
    @Override int getCompoundPaddingRight() { return super.getCompoundPaddingRight() + (!rtl() || button == null ? 0 : Drawing.intrinsic(vm, button, true)); }
    @Override void onDraw(Obj canvas) {
      if (button != null) {
        int w = Drawing.intrinsic(vm, button, true), h = Drawing.intrinsic(vm, button, false);
        int top = switch (gravity & 0x70) { case 0x50 -> height - h; case 0x10 -> (height - h) / 2; default -> 0; };
        int left = rtl() ? width - w : 0;
        Drawing.bounds(vm, button, left, top, left + w, top + h);
        if (backgroundDrawable != null)
          vm.call(backgroundDrawable, "setHotspotBounds", "(IIII)V", left, top, left + w, top + h);
      }
      super.onDraw(canvas);
      if (button != null) { GuestCanvas c = (GuestCanvas) canvas.data; Drawing.at(c, scrollX, scrollY, () -> Drawing.draw(vm, button, c)); }
    }
    @Override Obj onSaveInstanceState() { return saved(on); }
    @Override void onRestoreInstanceState(Obj state) {
      if (state == null || !(state.data instanceof Saved s) || s.values().length != 1) { super.onRestoreInstanceState(state); return; }
      vChecked((boolean) s.values()[0]);
      vRequestLayout();
    }
  }

  static final class Radio extends Compound {
    Radio(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.radioButtonStyle; }
    @Override void toggle() { if (!on) super.toggle(); }
  }

  static final class Toggle extends Compound {
    private Object textOn, textOff;
    Toggle(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.buttonStyleToggle; }
    @Override void styled(Attrs a) {
      super.styled(a);
      textOn = a.text(A.textOn);
      textOff = a.text(A.textOff);
      sync();
    }
    private void sync() {
      if (on && textOn != null) setText(textOn);
      else if (!on && textOff != null) setText(textOff);
    }
    @Override void setChecked(boolean v) { super.setChecked(v); sync(); }
    Object getTextOn() { return textOn; }
    Object getTextOff() { return textOff; }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTextOn(Object v) { textOn = v; if (on) sync(); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTextOff(Object v) { textOff = v; if (!on) sync(); }
  }

  static final class Switch extends Compound {
    private Obj thumb, track, thumbTint, trackTint, thumbMode, trackMode;
    private Object textOn, textOff;
    private int minWidth, padding, thumbPad, switchWidth, switchHeight, thumbWidth;
    private boolean showText, split, dragging, down;
    private float position, startX, lastX;
    private long moved;
    private float from;
    Switch(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.switchStyle; }
    @Override void styled(Attrs a) {
      thumb = own(a.drawable(A.thumb));
      track = own(a.drawable(A.track));
      textOn = a.text(A.textOn);
      textOff = a.text(A.textOff);
      showText = a.b(A.showText, true);
      thumbPad = a.px(A.thumbTextPadding, 0);
      minWidth = a.px(A.switchMinWidth, 0);
      padding = a.px(A.switchPadding, 0);
      split = a.b(A.splitTrack, false);
      thumbTint = a.colors(A.thumbTint);
      trackTint = a.colors(A.trackTint);
      tint(thumb, thumbTint, null);
      tint(track, trackTint, null);
      super.styled(a);
      position = on ? 1 : 0;
      if (minByLines && !a.has(A.minHeight)) setMinHeight(0);
      vStateChanged();
    }
    private Obj own(Obj d) { if (d != null) vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer); return d; }
    Obj getThumbDrawable() { return thumb; }
    Obj getTrackDrawable() { return track; }
    void setThumbDrawable(Obj d) { thumb = own(d); vRequestLayout(); }
    void setTrackDrawable(Obj d) { track = own(d); vRequestLayout(); }
    void setThumbResource(int id) { setThumbDrawable(drawable(id)); }
    void setTrackResource(int id) { setTrackDrawable(drawable(id)); }
    void setThumbTintList(Obj v) { thumbTint = v; tint(thumb, v, thumbMode); invalidate(); }
    void setTrackTintList(Obj v) { trackTint = v; tint(track, v, trackMode); invalidate(); }
    Obj getThumbTintList() { return thumbTint; }
    Obj getTrackTintList() { return trackTint; }
    void setThumbTintMode(Obj v) { thumbMode = v; tint(thumb, thumbTint, v); invalidate(); }
    void setTrackTintMode(Obj v) { trackMode = v; tint(track, trackTint, v); invalidate(); }
    Obj getThumbTintMode() { return thumbMode; }
    Obj getTrackTintMode() { return trackMode; }
    void setThumbTintBlendMode(Obj v) { setThumbTintMode(blend(v)); }
    void setTrackTintBlendMode(Obj v) { setTrackTintMode(blend(v)); }
    Obj getThumbTintBlendMode() { return blended(thumbMode); }
    Obj getTrackTintBlendMode() { return blended(trackMode); }
    private Obj icon(Obj v) { return v == null ? null : (Obj) vm.call(v, "loadDrawable", "(Landroid/content/Context;)Landroid/graphics/drawable/Drawable;", context); }
    void setThumbIcon(Obj v) { setThumbDrawable(icon(v)); }
    void setTrackIcon(Obj v) { setTrackDrawable(icon(v)); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTextOn(Object v) { textOn = v; vRequestLayout(); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTextOff(Object v) { textOff = v; vRequestLayout(); }
    Object getTextOn() { return textOn; }
    Object getTextOff() { return textOff; }
    void setShowText(boolean v) { showText = v; vRequestLayout(); }
    boolean getShowText() { return showText; }
    void setSwitchMinWidth(int v) { minWidth = v; vRequestLayout(); }
    int getSwitchMinWidth() { return minWidth; }
    void setSwitchPadding(int v) { padding = v; vRequestLayout(); }
    int getSwitchPadding() { return padding; }
    void setThumbTextPadding(int v) { thumbPad = v; vRequestLayout(); }
    int getThumbTextPadding() { return thumbPad; }
    void setSplitTrack(boolean v) { split = v; invalidate(); }
    boolean getSplitTrack() { return split; }
    void setSwitchTypeface(Obj f) { switchFace = f; }
    void setSwitchTypeface(Obj f, int style) { switchFace = f; }
    private Obj switchFace;
    private Obj labelPaint, labelColors; // of the words on the thumb, when they do not look like the view's own text
    void setSwitchTextAppearance(Obj context, int style) {
      if (style == 0) return;
      Look look = new Look();
      look.read(Attrs.style(vm, context, style));
      labelPaint = vm.construct("Landroid/text/TextPaint;", "(Landroid/graphics/Paint;)V", paint);
      GuestCanvas.Ink own = GuestCanvas.ink(labelPaint);
      labelColors = look.color;
      if (look.size > 0) own.textSize = look.size;
      if (look.spacing != null) own.letterSpacing = look.spacing;
      Obj face = face(look, switchFace);
      if (face != null) own.typeface = face;
      vRequestLayout();
    }
    @Override void setChecked(boolean v) {
      boolean was = on;
      super.setChecked(v);
      if (was == on && !dragging) return;
      from = position;
      moved = attached && laidOut ? vm.framework.now() : 0;
      if (moved == 0) position = on ? 1 : 0;
      invalidate();
    }
    @Override void drawableStateChanged() {
      super.drawableStateChanged();
      int[] state = getDrawableState();
      boolean changed = thumb != null && Drawing.state(vm, thumb, state);
      if (track != null) changed |= Drawing.state(vm, track, state);
      if (changed) invalidate();
    }
    @Override void jumpDrawablesToCurrentState() {
      super.jumpDrawablesToCurrentState();
      if (thumb != null) vm.call(thumb, "jumpToCurrentState", "()V");
      if (track != null) vm.call(track, "jumpToCurrentState", "()V");
      moved = 0;
      position = on ? 1 : 0;
    }
    @Override boolean verifyDrawable(Obj d) { return d != null && (d == thumb || d == track) || super.verifyDrawable(d); }
    private int[] insets(Obj d) { int[] p = d == null ? null : Drawing.padding(vm, d); return p == null ? new int[4] : p; }
    private int label(Object v) { return v == null || !showText ? 0 : (int) Math.ceil(TextLayouts.desiredWidth(vm, v, 0, v.toString().length(), labelPaint == null ? paint : labelPaint)); }
    @Override void onMeasure(int ws, int hs) {
      int tw = thumb == null ? 0 : Drawing.intrinsic(vm, thumb, true), th = thumb == null ? 0 : Drawing.intrinsic(vm, thumb, false);
      int[] tp = insets(thumb), p = insets(track);
      int trackH = track == null ? 0 : Drawing.intrinsic(vm, track, false);
      thumbWidth = Math.max(tw - tp[0] - tp[2], showText ? Math.max(label(textOn), label(textOff)) + thumbPad * 2 : 0);
      switchWidth = Math.max(minWidth, 2 * thumbWidth + Math.max(p[0], tp[0]) + Math.max(p[2], tp[2]));
      switchHeight = Math.max(trackH, th);
      super.onMeasure(ws, hs);
      if (measuredHeight < switchHeight) setMeasuredDimension(getMeasuredWidthAndState(), switchHeight);
    }
    @Override int getCompoundPaddingRight() { return super.getCompoundPaddingRight() + (rtl() ? 0 : switchWidth + (text.isEmpty() ? 0 : padding)); }
    @Override int getCompoundPaddingLeft() { return super.getCompoundPaddingLeft() + (rtl() ? switchWidth + (text.isEmpty() ? 0 : padding) : 0); }
    private int[] box() {
      int left = rtl() ? padLeft : width - padRight - switchWidth;
      int top = switch (gravity & 0x70) { case 0x50 -> height - padBottom - switchHeight; case 0x10 -> (padTop + height - padBottom) / 2 - switchHeight / 2; default -> padTop; };
      return new int[]{left, top, left + switchWidth, top + switchHeight};
    }
    @Override void onDraw(Obj canvas) {
      super.onDraw(canvas);
      if (moved != 0) {
        float t = (vm.framework.now() - moved) / 250f;
        if (t >= 1) { moved = 0; position = on ? 1 : 0; }
        else { t = (float) (Math.cos((t + 1) * Math.PI) / 2 + .5); position = from + ((on ? 1 : 0) - from) * t; postInvalidateOnAnimation(); }
      }
      GuestCanvas c = (GuestCanvas) canvas.data;
      int[] b = box(), p = insets(track), tp = insets(thumb);
      if (track != null) { Drawing.bounds(vm, track, b[0], b[1], b[2], b[3]); if (!split) Drawing.draw(vm, track, c); }
      if (thumb == null) return;
      int range = switchWidth - thumbWidth - Math.max(p[0], tp[0]) - Math.max(p[2], tp[2]);
      int x = Math.round((rtl() ? 1 - position : position) * range) + b[0] + Math.max(p[0], tp[0]);
      Drawing.bounds(vm, thumb, x - tp[0], b[1], x + thumbWidth + tp[2], b[3]);
      if (backgroundDrawable != null) vm.call(backgroundDrawable, "setHotspotBounds", "(IIII)V", x - tp[0], b[1], x + thumbWidth + tp[2], b[3]);
      Drawing.draw(vm, thumb, c);
      Object label = position > .5f ? textOn : textOff;
      if (showText && label != null) {
        String s = label.toString();
        Obj with = labelPaint == null ? paint : labelPaint;
        GuestCanvas.Ink ink = GuestCanvas.ink(with);
        ink.color = labelColors == null ? curColor : Colors.at(labelColors, getDrawableState());
        float[] m = Typefaces.metrics(ink);
        vm.call(canvas, "drawText", "(Ljava/lang/String;FFLandroid/graphics/Paint;)V", s, Float.floatToIntBits(x + (thumbWidth - label(label)) / 2f),
            Float.floatToIntBits((b[1] + b[3]) / 2f - (m[0] + m[1]) / 2), with);
      }
    }
    @Override boolean onTouchEvent(Motion e) {
      switch (e.masked()) {
        case 0 -> {
          int[] b = box();
          down = enabled && e.x() >= b[0] && e.x() < b[2] && e.y() >= b[1] && e.y() < b[3];
          startX = lastX = e.x();
        }
        case 2 -> {
          if (down && !dragging && Math.abs(e.x() - startX) > 16) {
            dragging = true;
            claim(true);
            lastX = e.x();
          }
          if (dragging) {
            float by = (e.x() - lastX) / Math.max(1, switchWidth - thumbWidth);
            position = Math.max(0, Math.min(1, position + (rtl() ? -by : by)));
            lastX = e.x();
            invalidate();
            return true;
          }
        }
        case 1, 3 -> {
          down = false;
          if (dragging) {
            boolean next = e.masked() == 1 ? position > .5f : on;
            Motion cancel = e.copy();
            cancel.action = 3;
            super.onTouchEvent(cancel);
            if (next != on) vChecked(next); else { from = position; moved = vm.framework.now(); invalidate(); }
            dragging = false;
            return true;
          }
        }
        default -> {}
      }
      return super.onTouchEvent(e);
    }
  }

  static final class CheckedText extends Text {
    private boolean on;
    private Obj mark, markTint, markMode;
    CheckedText(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.checkedTextViewStyle; }
    @Override Object getAccessibilityClassName() { return "android.widget.CheckedTextView"; }
    @Override void styled(Attrs a) {
      super.styled(a);
      markTint = a.colors(A.checkMarkTint);
      Obj d = a.drawable(A.checkMark);
      if (d != null) setCheckMarkDrawable(d);
      setChecked(a.b(A.checked, false));
    }
    boolean isChecked() { return on; }
    void setChecked(boolean v) { if (on != v) { on = v; vRefresh(); } }
    void toggle() { if (has("setChecked", "(Z)V")) up("setChecked", "(Z)V", bit(!on)); else setChecked(!on); }
    Obj getCheckMarkDrawable() { return mark; }
    void setCheckMarkDrawable(int id) { setCheckMarkDrawable(id == 0 ? null : drawable(id)); }
    void setCheckMarkDrawable(Obj d) {
      mark = d;
      if (d != null) {
        vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
        Drawing.state(vm, d, getDrawableState());
        tint(d, markTint, markMode);
        setMinHeight(Math.max(minByLines ? 0 : minHeightV, Drawing.intrinsic(vm, d, false)));
      }
      vRequestLayout();
    }
    void setCheckMarkTintList(Obj v) { markTint = v; tint(mark, v, markMode); invalidate(); }
    Obj getCheckMarkTintList() { return markTint; }
    void setCheckMarkTintMode(Obj v) { markMode = v; tint(mark, markTint, v); invalidate(); }
    Obj getCheckMarkTintMode() { return markMode; }
    void setCheckMarkTintBlendMode(Obj v) { setCheckMarkTintMode(blend(v)); }
    Obj getCheckMarkTintBlendMode() { return blended(markMode); }
    @Override int getCompoundPaddingRight() { return super.getCompoundPaddingRight() + (mark == null || rtl() ? 0 : Drawing.intrinsic(vm, mark, true)); }
    @Override int getCompoundPaddingLeft() { return super.getCompoundPaddingLeft() + (mark == null || !rtl() ? 0 : Drawing.intrinsic(vm, mark, true)); }
    @Override int[] onCreateDrawableState(int extra) { return on ? mergeDrawableStates(super.onCreateDrawableState(extra + 1), CHECKED) : super.onCreateDrawableState(extra); }
    @Override void drawableStateChanged() { super.drawableStateChanged(); if (mark != null && Drawing.state(vm, mark, getDrawableState())) invalidate(); }
    @Override boolean verifyDrawable(Obj d) { return d != null && d == mark || super.verifyDrawable(d); }
    @Override void onDraw(Obj canvas) {
      super.onDraw(canvas);
      if (mark == null) return;
      int w = Drawing.intrinsic(vm, mark, true), h = Drawing.intrinsic(vm, mark, false);
      int top = switch (gravity & 0x70) { case 0x50 -> height - h; case 0x10 -> (height - h) / 2; default -> 0; };
      int right = rtl() ? padLeft + w : width - padRight;
      Drawing.bounds(vm, mark, scrollX + right - w, top, scrollX + right, top + h);
      Drawing.draw(vm, mark, (GuestCanvas) canvas.data);
    }
  }

  static final class RadioBox extends Box.Linear {
    private int checked = -1;
    private Object listener;
    private boolean quiet;
    RadioBox(Vm vm, Obj peer) { super(vm, peer); }
    @Override void init(Obj context, Obj set) { super.init(context, set); if (accessibility == 0) accessibility = 1; }
    @Override Lp.Linear make() { return Lp.make(vm, "Landroid/widget/RadioGroup$LayoutParams;", Lp.Radio.class); }
    @Override Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = lp.height = Lp.WRAP; return lp; }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Radio; }
    @Override void styled(Attrs a) {
      super.styled(a);
      setOrientation(a.i(A.orientation, 1));
      checked = a.res(A.checkedButton, -1);
    }
    @Override Object getAccessibilityClassName() { return "android.widget.RadioGroup"; }
    @Override int getAutofillType() { return isEnabled() ? 3 : 0; }
    @Override Obj getAutofillValue() {
      if (isEnabled()) for (int i = 0; i < getChildCount(); i++) if (widgets().get(i).id == checked) return fills(3, i);
      return null;
    }
    @Override void autofill(Obj value) {
      if (!isEnabled() || kind(value) != 3) return;
      int at = (int) Beans.value(value, "listValue", "I");
      if (at >= 0 && at < getChildCount()) check(widgets().get(at).id);
    }
    @Override void added(View child) {
      super.added(child);
      if (!(child instanceof Radio r)) return;
      if (r.id == -1) r.id = vm.framework.nextViewId();
      if (r.on) { if (checked != -1 && checked != r.id) mark(checked, false); changedTo(r.id); }
      else if (checked == r.id) mark(checked, true);
    }
    // Turning a button off reports it as checked first, then what is: apps see both calls on a phone.
    void changed(Radio r, boolean on) {
      if (quiet) return;
      if (checked != -1) mark(checked, false);
      changedTo(r.id);
    }
    private void mark(int id, boolean on) {
      quiet = true;
      try { set(id, on); } finally { quiet = false; }
    }
    private void set(int id, boolean on) { if (find(id) instanceof Radio c) c.vChecked(on); }
    private void changedTo(int id) {
      checked = id;
      if (listener != null) vm.call(listener, "onCheckedChanged", "(Landroid/widget/RadioGroup;I)V", peer, id);
    }
    void check(int id) {
      if (id != -1 && id == checked) return;
      if (checked != -1) set(checked, false);
      if (id != -1) set(id, true);
      changedTo(id);
    }
    void clearCheck() { check(-1); }
    int getCheckedRadioButtonId() { return checked; }
    void setOnCheckedChangeListener(Object o) { listener = o; }
  }
}
