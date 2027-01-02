package dev.apksim.viewfixture;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.util.Log;
import android.view.View;
import android.widget.FrameLayout;

/** Reports how the view system lays out, styles, draws and answers. */
public class Main extends Activity {
  FrameLayout root;
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    root = new FrameLayout(this);
    setContentView(root);
    ResourceFacts.run(this);
    WrapperFacts.run(this);
    LayoutFacts.run(this);
    WidgetFacts.run(this);
    TextFacts.run(this);
    AnimationFacts.run(this);
    DrawableFacts.run(this);
    SceneFacts.run(this);
    SmallFacts.run(this);
    MoreFacts.run(this);
    StateFacts.run(this);
    root.getViewTreeObserver().addOnGlobalLayoutListener(new android.view.ViewTreeObserver.OnGlobalLayoutListener() {
      @Override public void onGlobalLayout() {
        root.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        new Handler(getMainLooper()).postDelayed(() -> live(), 300);
      }
    });
  }

  private void live() {
    WidgetFacts.nodes(this);
    StateFacts.live(this);
    PickerFacts.run(this);
    EventFacts.run(this);
    SceneFacts.live(this, () -> DrawableFacts.live(this, () -> WindowFacts.run(this, () -> SmallFacts.live(this, () -> {
      Log.i("viewfixture", "done=true");
      finish();
    }))));
  }
  View child(int layout) {
    root.removeAllViews();
    getLayoutInflater().inflate(layout, root, true);
    return root.getChildAt(0);
  }
}
