package android.transition;

import android.view.View;

public abstract class VisibilityPropagation extends TransitionPropagation {
  private static final String SEEN = "android:visibilityPropagation:visibility", CENTER = "android:visibilityPropagation:center";

  @Override public void captureValues(TransitionValues v) {
    Integer seen = (Integer) v.values.get(Visibility.SEEN);
    v.values.put(SEEN, seen != null ? seen : v.view.getVisibility());
    int[] at = new int[2];
    v.view.getLocationOnScreen(at);
    at[0] += Math.round(v.view.getTranslationX()) + v.view.getWidth() / 2;
    at[1] += Math.round(v.view.getTranslationY()) + v.view.getHeight() / 2;
    v.values.put(CENTER, at);
  }
  @Override public String[] getPropagationProperties() { return new String[] {SEEN, CENTER}; }
  public int getViewVisibility(TransitionValues v) {
    Integer seen = v == null ? null : (Integer) v.values.get(SEEN);
    return seen == null ? View.GONE : seen;
  }
  public int getViewX(TransitionValues v) { return part(v, 0); }
  public int getViewY(TransitionValues v) { return part(v, 1); }
  private static int part(TransitionValues v, int i) {
    int[] at = v == null ? null : (int[]) v.values.get(CENTER);
    return at == null ? -1 : at[i];
  }
}
