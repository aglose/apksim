package com.android.extensions.xr.space;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Rect;
import android.os.Bundle;
import com.android.extensions.xr.node.Node;
import dev.apksim.xr.XrScene;

/** A panel for another activity. Here one activity is shown at a time, so the panel stays empty, and says so. */
public final class ActivityPanel {
  private final Node node = new Node();

  public void launchActivity(Intent intent, Bundle options) {
    XrScene.gap("an activity panel stays empty: " + intent);
  }

  public void moveActivity(Activity activity) {
    XrScene.gap("an activity panel stays empty: " + activity.getClass().getName());
  }

  public Node getNode() {
    return node;
  }

  public void setWindowBounds(Rect windowBounds) {}

  public void delete() {}
}
