package com.android.extensions.xr;

import android.app.Activity;
import android.app.ActivityOptions;
import android.hardware.display.VirtualDisplay;
import android.hardware.display.VirtualDisplayConfig;
import android.media.projection.MediaProjection;
import android.os.Bundle;
import android.os.Handler;
import android.view.View;
import android.view.ViewGroup;
import com.android.extensions.xr.function.Consumer;
import com.android.extensions.xr.media.XrSpatialAudioExtensions;
import com.android.extensions.xr.node.Box3;
import com.android.extensions.xr.node.Mat4f;
import com.android.extensions.xr.node.Node;
import com.android.extensions.xr.node.NodeTransaction;
import com.android.extensions.xr.node.ReformEvent;
import com.android.extensions.xr.node.ReformOptions;
import com.android.extensions.xr.node.Vec3;
import com.android.extensions.xr.space.ActivityPanel;
import com.android.extensions.xr.space.ActivityPanelLaunchParameters;
import com.android.extensions.xr.space.HitTestResult;
import com.android.extensions.xr.space.SpatialState;
import com.android.extensions.xr.space.VisibilityState;
import com.android.extensions.xr.splitengine.SystemRendererConnection;
import com.android.extensions.xr.subspace.Subspace;
import com.android.extensions.xr.systemui.XrSystemUiController;
import dev.apksim.xr.XrScene;
import java.util.List;
import java.util.concurrent.Executor;

/**
 * The library an Android XR headset has on its system image, which Jetpack XR's SceneCore talks to. The app's own
 * SceneCore runs unchanged on it (a release build's too: these names are the system's, so R8 leaves them alone); the
 * scene is {@link XrScene}'s. As the first headset's: spatial API version 1, which has no way to ask for the version.
 */
public final class XrExtensions {
  public static final String CATEGORY_KHR_IMMERSIVE_HMD = "org.khronos.openxr.intent.category.IMMERSIVE_HMD";
  public static final String METADATA_USE_EXPERIMENTAL_OPENXR_FEATURE =
      "com.android.extensions.xr.uses_experimental_openxr_feature";
  public static final int NO_SKYBOX = 0;
  public static final int ENVIRONMENT_SKYBOX_APP_LIGHTING_ONLY = 1;
  public static final int ENVIRONMENT_SKYBOX_APP = 2;
  public static final int HIT_TEST_FILTER_INCLUDE_INSIDE_ACTIVITY = 1;
  public static final int HIT_TEST_FILTER_INCLUDE_OUTSIDE_ACTIVITY = 2;

  private static final Config CONFIG = new Config();
  private static final XrSpatialAudioExtensions AUDIO = new XrSpatialAudioExtensions();
  private static final XrSystemUiController SYSTEM_UI = new XrSystemUiController();

  public int getApiVersion() {
    return 1;
  }

  public Config getConfig() {
    return CONFIG;
  }

  public Node createNode() {
    return new Node();
  }

  public NodeTransaction createNodeTransaction() {
    return new NodeTransaction();
  }

  public Subspace createSubspace(SystemRendererConnection systemRendererConnection, int subspaceId) {
    return new Subspace(subspaceId);
  }

  public SystemRendererConnection createSystemRendererConnection(Activity activity, Executor workScheduler) {
    return new SystemRendererConnection();
  }

  public XrSpatialAudioExtensions getXrSpatialAudioExtensions() {
    return AUDIO;
  }

  public XrSystemUiController getXrSystemUiController() {
    return SYSTEM_UI;
  }

  public void attachSpatialScene(Activity activity, Node sceneNode, Node windowNode, Executor executor,
      Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.attach(activity, sceneNode, windowNode));
  }

  public void detachSpatialScene(Activity activity, Executor executor, Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.attach(activity, null, null));
  }

  public void setMainWindowSize(Activity activity, int width, int height, Executor executor,
      Consumer<XrExtensionResult> callback) {
    XrScene.resizeWindow(activity, width, height, result -> answer(executor, callback, result));
  }

  public void setPreferredAspectRatio(Activity activity, float preferredRatio, Executor executor,
      Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.preferAspectRatio(activity, preferredRatio));
  }

  public void attachSpatialEnvironment(Activity activity, Node environmentNode, int environmentSkyboxMode,
      Executor executor, Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.environment(activity, environmentNode));
  }

  public void detachSpatialEnvironment(Activity activity, Executor executor, Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.environment(activity, null));
  }

  public void requestFullSpaceMode(Activity activity, boolean requestEnter, Executor executor,
      Consumer<XrExtensionResult> callback) {
    answer(executor, callback, XrScene.fullSpace(activity, requestEnter));
  }

  public SpatialState getSpatialState(Activity activity) {
    return XrScene.state(activity);
  }

  public void setSpatialStateCallback(Activity activity, Executor executor, Consumer<SpatialState> callback) {
    XrScene.onState(activity, executor, callback);
  }

  public void clearSpatialStateCallback(Activity activity) {
    XrScene.onState(activity, null, null);
  }

  public void setVisibilityStateCallback(Activity activity, Executor executor, Consumer<VisibilityState> visibilityCallback) {
    XrScene.onVisibility(activity, executor, visibilityCallback);
  }

  public void clearVisibilityStateCallback(Activity activity) {
    XrScene.onVisibility(activity, null, null);
  }

  /** Panels are drawn over each other by their distance, always. */
  public void enablePanelDepthTest(Activity activity, boolean enabled) {}

  public ActivityPanel createActivityPanel(Activity host, ActivityPanelLaunchParameters launchParameters) {
    return new ActivityPanel();
  }

  public void hitTest(Activity activity, Vec3 origin, Vec3 direction, int filter, Executor executor,
      Consumer<HitTestResult> callback) {
    HitTestResult result = XrScene.hitTest(activity, origin, direction, filter);
    executor.execute(() -> callback.accept(result));
  }

  /** XR_REFERENCE_SPACE_TYPE_UNBOUNDED_ANDROID: what the library asks OpenXR for poses in. */
  public int getOpenXrWorldReferenceSpaceType() {
    return 1000467000;
  }

  public Box3 getRecommendedContentBoxInFullSpace() {
    return new Box3(-1.73f / 2, -1.61f / 2, -0.5f, 1.73f / 2, 1.61f / 2, 0.5f);
  }

  public ReformOptions createReformOptions(Executor executor, Consumer<ReformEvent> callback) {
    return new ReformOptions(executor, callback);
  }

  public List<Node> listNodesWithSurfacePackages() {
    return XrScene.contentNodes();
  }

  public Bundle setFullSpaceStartMode(Bundle bundle) {
    bundle.putBoolean(XrScene.START_FULL_SPACE, true);
    return bundle;
  }

  public Bundle setFullSpaceStartModeWithEnvironmentInherited(Bundle bundle) {
    return setFullSpaceStartMode(bundle);
  }

  public ActivityOptions activityOptionsSetInitialTaskTransform(ActivityOptions activityOptions, Mat4f worldTransform) {
    return activityOptions;
  }

  public VirtualDisplay mediaProjectionCreateVirtualDisplay(MediaProjection mediaProjection,
      VirtualDisplayConfig.Builder config, VirtualDisplay.Callback callback, Handler handler) {
    throw new UnsupportedOperationException("not on this headset (spatial API version 1)");
  }

  public void addFindableView(View view, ViewGroup group) {}

  public void removeFindableView(View view, ViewGroup group) {}

  private static void answer(Executor executor, Consumer<XrExtensionResult> callback, int result) {
    executor.execute(() -> callback.accept(new XrExtensionResult(result)));
  }
}
