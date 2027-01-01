package dev.apksim.xr;

import android.os.Binder;
import android.os.IBinder;
import android.view.View;
import com.android.extensions.xr.function.Consumer;
import com.android.extensions.xr.node.InputEvent;
import com.android.extensions.xr.node.Node;
import com.android.extensions.xr.node.ReformOptions;
import com.android.extensions.xr.passthrough.PassthroughState;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/** What the headset keeps for a {@link Node}. Read and written under {@link XrScene}'s lock. */
public final class SceneNode {
  public final Node node;
  public String name;
  public float[] position = {0, 0, 0};
  public float[] orientation = {0, 0, 0, 1};
  public float[] scale = {1, 1, 1};
  public float alpha = 1;
  /** As the app said it, or null: such a node shows nothing of its own and does not hide what is below it (Compose for XR's rows). */
  public Boolean visible;
  /** The SurfaceControlViewHost whose view it shows ({@link XrScene#content}). */
  public Object content;
  /** 0: the headset's default. */
  public float pixelsPerMetre;
  public float cornerRadius;
  /** An anchor's token: the node is where the anchor is, whatever its parent. */
  public IBinder anchor;
  public ReformOptions reform;
  public Executor inputExecutor;
  public Consumer<InputEvent> inputListener;
  /** NaN: the app has not asked. */
  float passthrough = Float.NaN;
  SceneNode parent;
  final List<SceneNode> children = new ArrayList<>();
  private Token token;

  /** A node in a parcel, which stays in this process. */
  private static final class Token extends Binder {
    final Node node;

    Token(Node node) {
      this.node = node;
    }
  }

  public SceneNode(Node node) {
    this.node = node;
  }

  public synchronized IBinder token() {
    if (token == null) token = new Token(node);
    return token;
  }

  public static Node of(IBinder token) {
    return token instanceof Token t ? t.node : null;
  }

  public void setParent(SceneNode to) {
    for (SceneNode n = to; n != null; n = n.parent) {
      if (n == this) throw new IllegalArgumentException("a node cannot be under itself: " + name);
    }
    if (parent != null) parent.children.remove(this);
    parent = to;
    if (to != null) to.children.add(this);
  }

  public void setPassthrough(float opacity, int mode) {
    passthrough = mode == PassthroughState.PASSTHROUGH_MODE_OFF ? Float.NaN : opacity;
  }

  public View view() {
    return XrScene.view(content);
  }

  /** Its transform in the world. */
  float[] world() {
    float[] own = XrMath.compose(position, orientation, scale);
    if (anchor != null) {
      float[] at = Perception.anchorMatrix(anchor);
      if (at != null) return XrMath.multiply(at, own);
    }
    return parent == null ? own : XrMath.multiply(parent.world(), own);
  }

  /** Under [scene], with nothing hidden on the way. */
  boolean shownIn(SceneNode scene) {
    if (visible == null) return false;
    for (SceneNode n = this; n != null; n = n.parent) {
      if (n.visible != null && !n.visible) return false;
      if (n == scene) return true;
    }
    return false;
  }

  /** What it or a node under it asked for (SceneCore has a node for this alone), or NaN. */
  float askedPassthrough() {
    float asked = passthrough;
    for (int i = 0; Float.isNaN(asked) && i < children.size(); i++) asked = children.get(i).askedPassthrough();
    return asked;
  }

  boolean under(SceneNode scene) {
    SceneNode n = this;
    while (n != null && n != scene) n = n.parent;
    return n != null;
  }

  float worldAlpha() {
    float a = 1;
    for (SceneNode n = this; n != null; n = n.parent) a *= n.alpha;
    return Math.max(0, Math.min(1, a));
  }
}
