package android.os;

import java.util.List;
import java.util.Objects;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

/** The system's profiler, which this device lacks: a request is told that it failed, and no trigger ever fires. */
public final class ProfilingManager {
  public static final int PROFILING_TYPE_HEAP_PROFILE = 2, PROFILING_TYPE_JAVA_HEAP_DUMP = 1,
      PROFILING_TYPE_STACK_SAMPLING = 3, PROFILING_TYPE_SYSTEM_TRACE = 4;
  private final List<Object[]> all = new CopyOnWriteArrayList<>();
  ProfilingManager() {}

  @SuppressWarnings("unchecked")
  public void requestProfiling(int type, Bundle parameters, String tag, CancellationSignal cancel, Executor executor, Consumer<ProfilingResult> done) {
    if (type < PROFILING_TYPE_JAVA_HEAP_DUMP || type > PROFILING_TYPE_SYSTEM_TRACE) throw new IllegalArgumentException("Invalid profiling type.");
    if ((executor == null) != (done == null)) throw new IllegalArgumentException("Executor and listener must both be provided or both be null.");
    ProfilingResult result = new ProfilingResult(ProfilingResult.ERROR_FAILED_EXECUTING, null, tag, "apksim has no profiler", 0);
    if (done != null) executor.execute(() -> done.accept(result));
    for (Object[] one : all) ((Executor) one[0]).execute(() -> ((Consumer<ProfilingResult>) one[1]).accept(result));
  }
  public void registerForAllProfilingResults(Executor executor, Consumer<ProfilingResult> done) {
    all.add(new Object[]{Objects.requireNonNull(executor), Objects.requireNonNull(done)});
  }
  public void unregisterForAllProfilingResults(Consumer<ProfilingResult> done) { all.removeIf(one -> done == null || one[1] == done); }
  public void addProfilingTriggers(List<ProfilingTrigger> triggers) { Objects.requireNonNull(triggers); }
  public void addAllProfilingTriggers() {}
  public void removeProfilingTriggersByType(int[] types) { Objects.requireNonNull(types); }
  public void clearProfilingTriggers() {}
}
