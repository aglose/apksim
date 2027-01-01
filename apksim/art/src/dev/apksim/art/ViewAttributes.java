package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;
import java.util.Map;

/**
 * The attributes few views have, each of which is one call of a setter. A view asks for those its XML and styles name,
 * so the others cost it nothing; a theme's own default for one of them is not read here.
 */
final class ViewAttributes {
  private ViewAttributes() {}
  private interface Set<T> { void to(T view, Attrs a, int key); }
  private record Row<T>(Class<T> of, Set<T> set) {
    boolean apply(Widget w, Attrs a, int key) {
      if (!of.isInstance(w)) return false;
      set.to(of.cast(w), a, key);
      return true;
    }
  }
  private static final Map<Integer, Row<?>[]> ROWS = new HashMap<>();
  private static <T> void on(Class<T> of, int key, Set<T> set) {
    ROWS.merge(key, new Row<?>[] {new Row<>(of, set)}, (x, y) -> { Row<?>[] all = java.util.Arrays.copyOf(x, x.length + 1); all[x.length] = y[0]; return all; });
  }

  static void apply(Widget w, Attrs a) {
    a.named(key -> {
      Row<?>[] rows = ROWS.get(key);
      if (rows != null && a.has(key)) for (Row<?> r : rows) if (r.apply(w, a, key)) break;
    });
  }

  static {
    Class<Widget> v = Widget.class;
    on(v, A.outlineSpotShadowColor, (w, a, k) -> w.setOutlineSpotShadowColor(a.color(k, 0xff000000)));
    on(v, A.outlineAmbientShadowColor, (w, a, k) -> w.setOutlineAmbientShadowColor(a.color(k, 0xff000000)));
    on(v, A.fadeScrollbars, (w, a, k) -> w.setScrollbarFadingEnabled(a.b(k, true)));
    on(v, A.scrollbarFadeDuration, (w, a, k) -> w.setScrollBarFadeDuration(a.i(k, 250)));
    on(v, A.scrollbarDefaultDelayBeforeFade, (w, a, k) -> w.setScrollBarDefaultDelayBeforeFade(a.i(k, 300)));
    on(v, A.scrollbarThumbVertical, (w, a, k) -> w.setVerticalScrollbarThumbDrawable(a.drawable(k)));
    on(v, A.scrollbarThumbHorizontal, (w, a, k) -> w.setHorizontalScrollbarThumbDrawable(a.drawable(k)));
    on(v, A.scrollbarTrackVertical, (w, a, k) -> w.setVerticalScrollbarTrackDrawable(a.drawable(k)));
    on(v, A.scrollbarTrackHorizontal, (w, a, k) -> w.setHorizontalScrollbarTrackDrawable(a.drawable(k)));
    on(v, A.scrollbarAlwaysDrawVerticalTrack, (w, a, k) -> w.trackAlwaysV = a.b(k, false));
    on(v, A.scrollbarAlwaysDrawHorizontalTrack, (w, a, k) -> w.trackAlwaysH = a.b(k, false));
    on(v, A.verticalScrollbarPosition, (w, a, k) -> w.setVerticalScrollbarPosition(a.i(k, 0)));
    on(v, A.hapticFeedbackEnabled, (w, a, k) -> w.setHapticFeedbackEnabled(a.b(k, true)));
    on(v, A.soundEffectsEnabled, (w, a, k) -> w.setSoundEffectsEnabled(a.b(k, true)));
    on(v, A.focusedByDefault, (w, a, k) -> w.setFocusedByDefault(a.b(k, false)));
    on(v, A.filterTouchesWhenObscured, (w, a, k) -> w.setFilterTouchesWhenObscured(a.b(k, false)));
    on(v, A.forceDarkAllowed, (w, a, k) -> w.setForceDarkAllowed(a.b(k, true)));
    on(v, A.importantForAutofill, (w, a, k) -> w.setImportantForAutofill(a.i(k, 0)));
    on(v, A.importantForContentCapture, (w, a, k) -> w.setImportantForContentCapture(a.i(k, 0)));
    on(v, A.defaultFocusHighlightEnabled, (w, a, k) -> w.setDefaultFocusHighlightEnabled(a.b(k, true)));
    on(v, A.accessibilityTraversalBefore, (w, a, k) -> w.setAccessibilityTraversalBefore(a.res(k, -1)));
    on(v, A.accessibilityTraversalAfter, (w, a, k) -> w.setAccessibilityTraversalAfter(a.res(k, -1)));
    on(v, A.accessibilityDataSensitive, (w, a, k) -> w.setAccessibilityDataSensitive(a.i(k, 0)));
    on(v, A.supplementalDescription, (w, a, k) -> w.setSupplementalDescription(a.text(k)));
    on(v, A.nextClusterForward, (w, a, k) -> w.setNextClusterForwardId(a.res(k, -1)));
    on(v, A.preferKeepClear, (w, a, k) -> w.setPreferKeepClear(a.b(k, false)));
    on(v, A.allowClickWhenDisabled, (w, a, k) -> w.setAllowClickWhenDisabled(a.b(k, false)));
    on(v, A.autoHandwritingEnabled, (w, a, k) -> w.setAutoHandwritingEnabled(a.b(k, true)));
    on(v, A.contentSensitivity, (w, a, k) -> w.setContentSensitivity(a.i(k, 0)));

    Class<Text> t = Text.class;
    on(t, A.elegantTextHeight, (w, a, k) -> w.setElegantTextHeight(a.b(k, false)));
    on(t, A.fallbackLineSpacing, (w, a, k) -> w.setFallbackLineSpacing(a.b(k, true)));
    on(t, A.firstBaselineToTopHeight, (w, a, k) -> w.setFirstBaselineToTopHeight(a.px(k, 0)));
    on(t, A.lastBaselineToBottomHeight, (w, a, k) -> w.setLastBaselineToBottomHeight(a.px(k, 0)));
    on(t, A.fontVariationSettings, (w, a, k) -> w.setFontVariationSettings(a.string(k)));
    on(t, A.lineBreakWordStyle, (w, a, k) -> w.setLineBreakWordStyle(a.i(k, 0)));
    on(t, A.marqueeRepeatLimit, (w, a, k) -> w.setMarqueeRepeatLimit(a.i(k, 3)));
    on(t, A.scrollHorizontally, (w, a, k) -> { if (a.b(k, false)) w.setHorizontallyScrolling(true); });
    on(t, A.textLocale, (w, a, k) -> w.setTextLocales(w.vm.callStatic("Landroid/os/LocaleList;", "forLanguageTags", "(Ljava/lang/String;)Landroid/os/LocaleList;", a.string(k))));
    on(t, A.textScaleX, (w, a, k) -> w.setTextScaleX(a.f(k, 1)));
    on(t, A.useBoundsForWidth, (w, a, k) -> w.setUseBoundsForWidth(a.b(k, false)));
    on(Text.Complete.class, A.completionHintView, (w, a, k) -> w.hintView = a.res(k, 0));

    Class<Progress> p = Progress.class;
    on(p, A.progressTintMode, (w, a, k) -> w.setProgressTintMode(w.tintMode(a.i(k, -1))));
    on(p, A.progressBackgroundTintMode, (w, a, k) -> w.setProgressBackgroundTintMode(w.tintMode(a.i(k, -1))));
    on(p, A.secondaryProgressTintMode, (w, a, k) -> w.setSecondaryProgressTintMode(w.tintMode(a.i(k, -1))));
    on(p, A.indeterminateTintMode, (w, a, k) -> w.setIndeterminateTintMode(w.tintMode(a.i(k, -1))));
    on(Progress.Seek.class, A.thumbTintMode, (w, a, k) -> w.setThumbTintMode(w.tintMode(a.i(k, -1))));
    on(Progress.Seek.class, A.tickMarkTintMode, (w, a, k) -> w.setTickMarkTintMode(w.tintMode(a.i(k, -1))));
    on(Buttons.Switch.class, A.thumbTintMode, (w, a, k) -> w.setThumbTintMode(w.tintMode(a.i(k, -1))));
    on(Buttons.Switch.class, A.trackTintMode, (w, a, k) -> w.setTrackTintMode(w.tintMode(a.i(k, -1))));
    on(Buttons.Switch.class, A.switchTextAppearance, (w, a, k) -> w.setSwitchTextAppearance((Obj) w.context, a.res(k, 0)));
    on(Buttons.CheckedText.class, A.checkMarkTintMode, (w, a, k) -> w.setCheckMarkTintMode(w.tintMode(a.i(k, -1))));
    on(Progress.class, A.indeterminateDuration, (w, a, k) -> w.spinTime = Math.max(1, a.i(k, 4000)));
    on(Progress.class, A.interpolator, (w, a, k) -> { if (a.res(k, 0) != 0) w.setInterpolator((Obj) w.context, a.res(k, 0)); });
    on(Lists.Rows.class, A.textFilterEnabled, (w, a, k) -> w.setTextFilterEnabled(a.b(k, false)));
    on(Lists.Rows.class, A.smoothScrollbar, (w, a, k) -> w.setSmoothScrollbarEnabled(a.b(k, true)));
    on(Lists.Rows.class, A.fastScrollStyle, (w, a, k) -> w.setFastScrollStyle(a.res(k, 0)));
    on(Lists.Rows.class, A.fastScrollAlwaysVisible, (w, a, k) -> w.setFastScrollAlwaysVisible(a.b(k, false)));
    on(Bars.class, A.collapseIcon, (w, a, k) -> w.collapseIcon = a.drawable(k));
    on(Bars.class, A.collapseContentDescription, (w, a, k) -> w.collapseDescription = a.text(k));
    on(Bars.class, A.logoDescription, (w, a, k) -> w.setLogoDescription(a.text(k)));
  }
}
