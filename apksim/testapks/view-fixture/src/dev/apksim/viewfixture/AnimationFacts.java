package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.animation.*;
import android.app.Activity;
import android.graphics.Path;
import android.view.View;
import android.view.animation.*;
import java.util.ArrayList;
import java.util.List;

final class AnimationFacts {
  static void run(Activity c) {
    TimeInterpolator[] all = {new LinearInterpolator(), new AccelerateInterpolator(), new AccelerateInterpolator(1.5f), new DecelerateInterpolator(), new DecelerateInterpolator(2.5f), new AccelerateDecelerateInterpolator(), new AnticipateInterpolator(), new OvershootInterpolator(3), new AnticipateOvershootInterpolator(), new BounceInterpolator(), new CycleInterpolator(2), new PathInterpolator(.4f, 0, .2f, 1), new PathInterpolator(.3f, .7f),
        AnimationUtils.loadInterpolator(c, android.R.interpolator.fast_out_slow_in), AnimationUtils.loadInterpolator(c, android.R.interpolator.fast_out_extra_slow_in)};
    for (int i = 0; i < all.length; i++) { TimeInterpolator t = all[i]; say("curve." + i, () -> { StringBuilder s = new StringBuilder(); for (float x : new float[] {0, .1f, .35f, .5f, .8f, 1}) s.append(Math.round(t.getInterpolation(x) * 100)).append(' '); return s; }); }
    say("animator.values", () -> {
      ValueAnimator a = ValueAnimator.ofInt(0, 100, 50);
      a.setDuration(200); a.setInterpolator(null); a.setRepeatCount(1); a.setRepeatMode(ValueAnimator.REVERSE);
      StringBuilder s = new StringBuilder();
      for (int t : new int[] {0, 50, 100, 150, 200, 250, 399, 400}) { a.setCurrentPlayTime(t); s.append(a.getAnimatedValue()).append(' '); }
      return s + "" + a.getTotalDuration() + " " + a.getAnimatedFraction();
    });
    say("animator.color", () -> { ValueAnimator a = ValueAnimator.ofArgb(0xff000000, 0x80ffffff); a.setInterpolator(null); a.setCurrentFraction(.5f); return Integer.toHexString((int) a.getAnimatedValue()); });
    say("animator.property", () -> { View v = new View(c); ObjectAnimator a = ObjectAnimator.ofFloat(v, "translationX", 0, 80); a.setInterpolator(new LinearInterpolator()); a.setDuration(100); a.setCurrentPlayTime(25); return v.getTranslationX() + " " + a.getPropertyName() + " " + a.getValues().length; });
    say("animator.path", () -> { View v = new View(c); Path p = new Path(); p.lineTo(100, 0); p.lineTo(100, 100); ObjectAnimator a = ObjectAnimator.ofFloat(v, View.X, View.Y, p); a.setInterpolator(null); a.setCurrentFraction(.75f); return Math.round(v.getX()) + "," + Math.round(v.getY()); });
    say("animator.set", () -> {
      AnimatorSet s = new AnimatorSet();
      Animator a = ValueAnimator.ofFloat(0, 1).setDuration(100), b = ValueAnimator.ofFloat(0, 1).setDuration(50), d = ValueAnimator.ofFloat(0, 1).setDuration(70);
      a.setStartDelay(10);
      s.play(a).before(b).with(d);
      return s.getTotalDuration() + " " + s.getChildAnimations().size() + " " + s.isStarted();
    });
    say("animator.xml", () -> {
      AnimatorSet s = (AnimatorSet) AnimatorInflater.loadAnimator(c, R.animator.grow);
      ObjectAnimator move = (ObjectAnimator) s.getChildAnimations().get(0), both = (ObjectAnimator) s.getChildAnimations().get(1);
      View v = new View(c);
      both.setTarget(v); both.setInterpolator(null); both.setCurrentFraction(.5f);
      return s.getTotalDuration() + " " + move.getPropertyName() + " " + move.getDuration() + " " + v.getAlpha() + " " + v.getRotation();
    });
    say("animator.states", () -> { StateListAnimator s = AnimatorInflater.loadStateListAnimator(c, R.animator.lift); View v = new View(c); v.setStateListAnimator(s); v.setClickable(true); v.setPressed(true); v.jumpDrawablesToCurrentState(); String on = v.getTranslationZ() + " " + v.getElevation(); v.setPressed(false); v.jumpDrawablesToCurrentState(); return on + " " + v.getTranslationZ(); });
    say("animation.set", () -> {
      AnimationSet s = (AnimationSet) AnimationUtils.loadAnimation(c, R.anim.slide);
      s.initialize(200, 100, 400, 300);
      s.setStartTime(1000);
      Transformation t = new Transformation();
      StringBuilder o = new StringBuilder();
      for (int ms : new int[] {1000, 1050, 1150, 1200, 1300, 1500}) {
        t.clear();
        boolean more = s.getTransformation(ms, t);
        float[] m = new float[9];
        t.getMatrix().getValues(m);
        o.append(Math.round(m[2])).append('/').append(Math.round(t.getAlpha() * 100)).append(more).append(' ');
      }
      return o + "" + s.getDuration() + " " + s.computeDurationHint() + " " + s.getAnimations().size();
    });
    say("animation.edges", () -> {
      AnimationSet s = (AnimationSet) AnimationUtils.loadAnimation(c, R.anim.edge);
      s.initialize(200, 100, 400, 300);
      s.setStartTime(1000);
      Transformation t = new Transformation();
      boolean more = s.getTransformation(1099, t);
      float[] m = new float[9];
      t.getMatrix().getValues(m);
      return Math.round(m[2]) + " " + m[0] + " " + t.getAlpha() + more + s.getAnimations().size();
    });
    say("evaluators", () -> new RectEvaluator().evaluate(.5f, new android.graphics.Rect(0, 0, 10, 10), new android.graphics.Rect(10, 20, 30, 40)).toShortString() + " " + new IntEvaluator().evaluate(.3f, 0, 10) + " " + new PointFEvaluator().evaluate(.5f, new android.graphics.PointF(0, 0), new android.graphics.PointF(4, 6)));
    say("keyframes", () -> { ValueAnimator a = ValueAnimator.ofPropertyValuesHolder(PropertyValuesHolder.ofKeyframe("k", Keyframe.ofFloat(0, 0), Keyframe.ofFloat(.2f, 10), Keyframe.ofFloat(1, 0))); a.setInterpolator(null); a.setCurrentFraction(.6f); return a.getAnimatedValue("k") + " " + a.getAnimatedValue(); });
    say("fade", () -> { AlphaAnimation a = new AlphaAnimation(0, 1); a.setFillAfter(true); a.setRepeatCount(2); return a.getDuration() + " " + a.isFillEnabled() + a.getFillAfter() + a.getFillBefore() + " " + a.getRepeatCount() + " " + a.hasStarted() + " " + a.getInterpolator().getClass().getSimpleName(); });
  }
}
