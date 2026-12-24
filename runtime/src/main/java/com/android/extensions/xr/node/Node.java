package com.android.extensions.xr.node;

import android.os.Parcel;
import android.os.Parcelable;
import android.view.AttachedSurfaceControl;
import android.view.View;
import com.android.extensions.xr.function.Consumer;
import dev.apksim.xr.SceneNode;
import dev.apksim.xr.XrScene;
import java.io.Closeable;
import java.util.concurrent.Executor;

/** A node of the scene; what it holds is in {@link SceneNode}. */
public final class Node implements Parcelable {
  public static final int POINTER_CAPTURE_STATE_PAUSED = 0;
  public static final int POINTER_CAPTURE_STATE_ACTIVE = 1;
  public static final int POINTER_CAPTURE_STATE_STOPPED = 2;

  public final SceneNode state = new SceneNode(this);

  public void listenForInput(Executor executor, Consumer<InputEvent> listener) {
    XrScene.edit(() -> {
      state.inputExecutor = executor;
      state.inputListener = listener;
    });
  }

  public void stopListeningForInput() {
    listenForInput(null, null);
  }

  public void setNonPointerFocusTarget(AttachedSurfaceControl focusTarget) {}

  public void requestPointerCapture(Executor executor, Consumer<Integer> stateCallback) {
    XrScene.capture(state, executor, stateCallback);
  }

  public void stopPointerCapture() {
    XrScene.stopCapture(state);
  }

  public View getRootView() {
    return state.view();
  }

  public Closeable subscribeToTransform(Executor executor, Consumer<NodeTransform> transformCallback) {
    return XrScene.subscribe(state, executor, transformCallback);
  }

  @Override
  public int describeContents() {
    return 0;
  }

  @Override
  public void writeToParcel(Parcel out, int flags) {
    out.writeStrongBinder(state.token());
  }

  public static final Creator<Node> CREATOR = new Creator<>() {
    @Override
    public Node createFromParcel(Parcel in) {
      return SceneNode.of(in.readStrongBinder());
    }

    @Override
    public Node[] newArray(int size) {
      return new Node[size];
    }
  };
}
