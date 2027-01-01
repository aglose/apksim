package dev.apksim.trace;

import android.os.Trace;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowTrace;

/**
 * Running-instance shadow for {@link Trace} that feeds {@link PerfettoTracer} when tracing is active and returns
 * immediately on a single volatile check when tracing is off.
 *
 * <p>Test runs ({@code --instrument}) keep Robolectric's {@link ShadowTrace} so tests asserting on
 * {@code ShadowTrace.getCurrentAsyncSections()} keep working unchanged.
 */
@Implements(value = Trace.class, isInAndroidSdk = false)
public class ShadowSimTrace extends ShadowTrace {

  @Implementation
  protected static boolean isEnabled() {
    return PerfettoTracer.enabled;
  }

  @Implementation
  protected static boolean isTagEnabled(long traceTag) {
    return PerfettoTracer.enabled && traceTag != 0L;
  }

  @Implementation
  protected static boolean nativeIsTagEnabled(long traceTag) {
    return PerfettoTracer.enabled && traceTag != 0L;
  }

  @Implementation
  protected static long nativeGetEnabledTags() {
    return PerfettoTracer.enabled ? ~0L : 0L;
  }

  @Implementation
  protected static void setAppTracingAllowed(boolean allowed) {
  }

  @Implementation
  protected static void setTracingEnabled(boolean allowed, int debugFlags) {
  }

  @Implementation
  protected static void beginSection(String sectionName) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginSection("app", sectionName);
  }

  @Implementation
  protected static void endSection() {
    if (PerfettoTracer.enabled) PerfettoTracer.endSection("app");
  }

  @Implementation
  protected static void traceBegin(long traceTag, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginSection(tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void traceEnd(long traceTag) {
    if (PerfettoTracer.enabled) PerfettoTracer.endSection(tagCategory(traceTag));
  }

  @Implementation
  protected static void nativeTraceBegin(long traceTag, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginSection(tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void nativeTraceEnd(long traceTag) {
    if (PerfettoTracer.enabled) PerfettoTracer.endSection(tagCategory(traceTag));
  }

  @Implementation
  protected static void beginAsyncSection(String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection(null, "app", methodName, cookie);
  }

  @Implementation
  protected static void endAsyncSection(String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection(null, "app", methodName, cookie);
  }

  @Implementation
  protected static void asyncTraceBegin(long traceTag, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection(null, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void asyncTraceEnd(long traceTag, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection(null, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void nativeAsyncTraceBegin(long traceTag, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection(null, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void nativeAsyncTraceEnd(long traceTag, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection(null, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void asyncTraceForTrackBegin(long traceTag, String trackName, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection(trackName, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void asyncTraceForTrackEnd(long traceTag, String trackName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection(trackName, tagCategory(traceTag), null, cookie);
  }

  @Implementation
  protected static void nativeAsyncTraceForTrackBegin(long traceTag, String trackName, String methodName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection(trackName, tagCategory(traceTag), methodName, cookie);
  }

  @Implementation
  protected static void nativeAsyncTraceForTrackEnd(long traceTag, String trackName, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection(trackName, tagCategory(traceTag), null, cookie);
  }

  @Implementation
  protected static void instant(long traceTag, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.instant(null, tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void nativeInstant(long traceTag, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.instant(null, tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void instantForTrack(long traceTag, String trackName, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.instant(trackName, tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void nativeInstantForTrack(long traceTag, String trackName, String methodName) {
    if (PerfettoTracer.enabled) PerfettoTracer.instant(trackName, tagCategory(traceTag), methodName);
  }

  @Implementation
  protected static void setCounter(String counterName, long counterValue) {
    if (PerfettoTracer.enabled) PerfettoTracer.counter("app", counterName, counterValue);
  }

  @Implementation
  protected static void setCounter(long traceTag, String counterName, long counterValue) {
    if (PerfettoTracer.enabled) PerfettoTracer.counter(tagCategory(traceTag), counterName, counterValue);
  }

  @Implementation
  protected static void traceCounter(long traceTag, String counterName, int counterValue) {
    if (PerfettoTracer.enabled) PerfettoTracer.counter(tagCategory(traceTag), counterName, counterValue);
  }

  @Implementation
  protected static void nativeTraceCounter(long traceTag, String counterName, long counterValue) {
    if (PerfettoTracer.enabled) PerfettoTracer.counter(tagCategory(traceTag), counterName, counterValue);
  }

  private static String tagCategory(long tag) {
    if ((tag & Trace.TRACE_TAG_APP) != 0) return "app";
    if ((tag & Trace.TRACE_TAG_VIEW) != 0) return "view";
    if ((tag & Trace.TRACE_TAG_GRAPHICS) != 0) return "gfx";
    if ((tag & Trace.TRACE_TAG_INPUT) != 0) return "input";
    if ((tag & Trace.TRACE_TAG_ACTIVITY_MANAGER) != 0) return "am";
    if ((tag & Trace.TRACE_TAG_WINDOW_MANAGER) != 0) return "wm";
    if ((tag & Trace.TRACE_TAG_RESOURCES) != 0) return "res";
    if ((tag & Trace.TRACE_TAG_DATABASE) != 0) return "db";
    if ((tag & Trace.TRACE_TAG_NETWORK) != 0) return "net";
    if ((tag & Trace.TRACE_TAG_AUDIO) != 0) return "audio";
    if ((tag & Trace.TRACE_TAG_VIDEO) != 0) return "video";
    if ((tag & Trace.TRACE_TAG_CAMERA) != 0) return "camera";
    return "android";
  }
}
