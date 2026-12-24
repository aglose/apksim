package com.android.extensions.xr.systemui;

import android.content.Context;
import com.android.extensions.xr.XrExtensionResult;
import com.android.extensions.xr.function.Consumer;
import java.util.concurrent.Executor;

/** The headset's own panels (its taskbar and so on), of which there are none here. */
public final class XrSystemUiController {
  public void showUiElement(Context context, int systemUiElement, Executor executor, Consumer<XrExtensionResult> callback) {
    applied(executor, callback);
  }

  public void hideUiElement(Context context, int systemUiElement, Executor executor, Consumer<XrExtensionResult> callback) {
    applied(executor, callback);
  }

  public void tidyUp(Context context, Executor executor, Consumer<XrExtensionResult> callback) {
    applied(executor, callback);
  }

  private static void applied(Executor executor, Consumer<XrExtensionResult> callback) {
    executor.execute(() -> callback.accept(new XrExtensionResult(XrExtensionResult.XR_RESULT_IGNORED_ALREADY_APPLIED)));
  }
}
