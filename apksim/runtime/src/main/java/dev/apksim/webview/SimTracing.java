package dev.apksim.webview;

import android.os.Handler;
import android.os.Looper;
import android.webkit.TracingConfig;
import android.webkit.TracingController;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Objects;
import java.util.concurrent.Executor;

/**
 * TracingController.getInstance(), which was null (issue 1326). It starts, stops and refuses as on an API 37 emulator, but
 * WebKit has no Chromium trace to give: what stop() writes is a valid one without events, and start() says so once.
 */
final class SimTracing extends TracingController {
  private static SimTracing instance;

  private boolean tracing;
  private boolean stopping;

  static synchronized SimTracing get() {
    if (instance == null) instance = new SimTracing();
    return instance;
  }

  static synchronized void reset() {
    instance = null;
  }

  @Override
  public synchronized void start(TracingConfig config) {
    if (config == null) throw new IllegalArgumentException("tracingConfig cannot be null");
    if (tracing) throw new IllegalStateException("cannot start tracing: tracing is already enabled");
    for (String c : config.getCustomIncludedCategories()) {
      if (c.startsWith("-") || c.contains(",")) {
        throw new IllegalArgumentException("category patterns starting with '-' or containing ',' are not allowed");
      }
    }
    tracing = true;
    SimWebView.once("a TracingController trace has no events");
  }

  /** The end comes on the main thread later, as on a device: until then isTracing() is true and start() refuses. */
  @Override
  public synchronized boolean stop(OutputStream out, Executor executor) {
    if (!tracing || stopping) return false;
    if (out != null) Objects.requireNonNull(executor, "executor");
    stopping = true;
    new Handler(Looper.getMainLooper()).post(() -> {
      synchronized (this) {
        tracing = stopping = false;
      }
      if (out != null) executor.execute(() -> write(out));
    });
    return true;
  }

  @Override
  public synchronized boolean isTracing() {
    return tracing;
  }

  private static void write(OutputStream out) {
    try (out) {
      out.write("{\"traceEvents\":[]}".getBytes(StandardCharsets.UTF_8));
    } catch (IOException e) {
      System.err.println("[apksim] webview: the trace was not written: " + e);
    }
  }

  public Object $$robo$getData() {
    return RoboData.of(this);
  }
}
