package dev.apksim;

import dev.apksim.trace.PerfettoTracer;

/**
 * Bridge between native {@code ATrace_*} shims ({@code native/atrace.c}) and {@link PerfettoTracer}.
 *
 * <p>Loaded lazily when tracing is toggled or when an ELF library calls an {@code ATrace_*} function. Keeping the
 * native enabled flag in {@code atrace.c} lets {@code ATrace_isEnabled()} stay a single atomic load when tracing is
 * off.
 */
public final class NativeTrace {
  private static volatile boolean nativeReady;

  private NativeTrace() {}

  /** Called by {@code atrace.c} once {@code libelfloader} has initialized its JNI hooks. */
  public static void markReady() {
    nativeReady = true;
    if (PerfettoTracer.enabled) {
      try {
        nativeSetEnabled(true);
      } catch (UnsatisfiedLinkError ignored) {
      }
    }
  }

  /** Pushes the current tracing state to {@code atrace.c} if {@code libelfloader} is loaded. */
  public static void setEnabled(boolean on) {
    if (!nativeReady) return;
    try {
      nativeSetEnabled(on);
    } catch (UnsatisfiedLinkError ignored) {
    }
  }

  private static native void nativeSetEnabled(boolean on);

  // Called from native/atrace.c via JNI
  public static void beginSection(String name) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginSection("native", name);
  }

  public static void endSection() {
    if (PerfettoTracer.enabled) PerfettoTracer.endSection("native");
  }

  public static void beginAsyncSection(String name, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.beginAsyncSection("native", "native", name, cookie);
  }

  public static void endAsyncSection(String name, int cookie) {
    if (PerfettoTracer.enabled) PerfettoTracer.endAsyncSection("native", "native", name, cookie);
  }

  public static void setCounter(String name, long value) {
    if (PerfettoTracer.enabled) PerfettoTracer.counter("native", name, value);
  }
}
