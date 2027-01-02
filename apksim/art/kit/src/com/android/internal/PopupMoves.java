package com.android.internal;

import android.transition.Transition;
import android.transition.TransitionListenerAdapter;
import android.transition.TransitionManager;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;

/** The transitions an app gives a PopupWindow: they run on the popup's content, inside the popup's own window. */
public final class PopupMoves {
  private PopupMoves() {}

  /** Bring the content in once the window has its first layout. */
  public static void enter(ViewGroup holder, Transition given) {
    Transition t = on(holder, given);
    show(holder, View.INVISIBLE);
    holder.getViewTreeObserver().addOnGlobalLayoutListener(new ViewTreeObserver.OnGlobalLayoutListener() {
      @Override public void onGlobalLayout() {
        holder.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        TransitionManager.beginDelayedTransition(holder, t);
        show(holder, View.VISIBLE);
      }
    });
  }

  /** Take the content out, then tell the window to close. */
  public static void exit(ViewGroup holder, Transition given, Runnable close) {
    Transition t = on(holder, given);
    t.addListener(new TransitionListenerAdapter() {
      @Override public void onTransitionEnd(Transition x) { x.removeListener(this); close.run(); }
    });
    TransitionManager.endTransitions(holder);
    TransitionManager.beginDelayedTransition(holder, t);
    show(holder, View.INVISIBLE);
  }

  private static Transition on(ViewGroup holder, Transition given) {
    Transition t = given.clone();
    for (int i = 0; i < holder.getChildCount(); i++) t.addTarget(holder.getChildAt(i));
    return t;
  }
  private static void show(ViewGroup holder, int how) { for (int i = 0; i < holder.getChildCount(); i++) holder.getChildAt(i).setVisibility(how); }
}
