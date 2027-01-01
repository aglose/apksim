package dev.apksim.trace;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * Shadows for API 37 {@code com.android.internal.dev.perfetto.sdk.PerfettoTrace}, {@code PerfettoTrackEventExtra},
 * and {@code PerfettoNativeMemoryCleaner} so framework and app code using the platform Perfetto SDK emit slices,
 * instants, counters, flows, and debug annotations into {@link PerfettoTracer} and free handles cleanly on GC.
 */
public final class ShadowSimPerfettoTrace {
  private static final long FREE_FN_PTR = 1L;
  private static final AtomicLong NEXT_HANDLE = new AtomicLong(1000L);
  private static final ConcurrentHashMap<Long, Object> HANDLES = new ConcurrentHashMap<>();

  private ShadowSimPerfettoTrace() {}

  private static long alloc(Object obj) {
    long h = NEXT_HANDLE.getAndIncrement();
    HANDLES.put(h, obj);
    return h;
  }

  private record CategoryState(String name) {}
  private record NamedTrackState(String name) {}
  private record CounterTrackState(String name) {}

  private static final class CounterState {
    volatile boolean isDouble;
    volatile long longVal;
    volatile double doubleVal;
  }

  private static final class ArgState {
    final String name;
    volatile int kind;
    volatile boolean boolVal;
    volatile long longVal;
    volatile double doubleVal;
    volatile String strVal;

    ArgState(String name) {
      this.name = name != null ? name : "";
    }
  }

  private static final class FlowState {
    volatile long flowId;
    volatile boolean terminating;
  }

  private static final class ExtraState {
    final List<Long> argPtrs = new ArrayList<>();
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoNativeMemoryCleaner", isInAndroidSdk = false)
  public static class ShadowNativeMemoryCleaner {
    @Implementation
    protected static void applyNativeFunction(long freeFunction, long ptr) {
      if (freeFunction == FREE_FN_PTR && ptr != 0L) {
        HANDLES.remove(ptr);
      }
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrace", isInAndroidSdk = false)
  public static class ShadowPerfettoTrace {
    @Implementation
    protected static void native_register(boolean isBackendInProcess) {
    }

    @Implementation
    protected static long native_get_process_track_uuid() {
      return 1L;
    }

    @Implementation
    protected static long native_get_thread_track_uuid(long tid) {
      return 100L + tid;
    }

    @Implementation
    protected static void native_activate_trigger(String name, int ttlMs) {
    }

    @Implementation
    protected static long native_start_session(boolean isBackendInProcess, byte[] config) {
      return PerfettoTracer.startSdkSession();
    }

    @Implementation
    protected static byte[] native_stop_session(long ptr) {
      return PerfettoTracer.stopSdkSession(ptr);
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrace$Category", isInAndroidSdk = false)
  public static class ShadowCategory {
    @Implementation
    protected static long native_init(String name, String[] tags) {
      return alloc(new CategoryState(name != null ? name : "perfetto"));
    }

    @Implementation
    protected static long native_delete() {
      return FREE_FN_PTR;
    }

    @Implementation
    protected static void native_register(long ptr) {
    }

    @Implementation
    protected static void native_unregister(long ptr) {
    }

    @Implementation
    protected static boolean native_is_enabled(long ptr) {
      return PerfettoTracer.enabled;
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra", isInAndroidSdk = false)
  public static class ShadowTrackEventExtra {
    @Implementation
    protected static long native_init() {
      return alloc(new ExtraState());
    }

    @Implementation
    protected static long native_delete() {
      return FREE_FN_PTR;
    }

    @Implementation
    protected static void native_add_arg(long ptr, long extraPtr) {
      if (HANDLES.get(ptr) instanceof ExtraState st) {
        synchronized (st) {
          st.argPtrs.add(extraPtr);
        }
      }
    }

    @Implementation
    protected static void native_clear_args(long ptr) {
      if (HANDLES.get(ptr) instanceof ExtraState st) {
        synchronized (st) {
          st.argPtrs.clear();
        }
      }
    }

    @Implementation
    public static void native_emit(int type, long catPtr, String name, long extraPtr) {
      if (!PerfettoTracer.enabled) return;
      String category = "perfetto";
      if (HANDLES.get(catPtr) instanceof CategoryState cs) {
        category = cs.name;
      }
      String trackName = null;
      long longVal = 0L;
      double doubleVal = 0.0;
      boolean hasLong = false;
      boolean hasDouble = false;
      long flowId = 0L;
      long termFlowId = 0L;
      List<PerfettoTracer.Arg> args = null;

      if (extraPtr != 0L && HANDLES.get(extraPtr) instanceof ExtraState st) {
        List<Long> ptrs;
        synchronized (st) {
          ptrs = new ArrayList<>(st.argPtrs);
        }
        for (long p : ptrs) {
          Object o = HANDLES.get(p);
          if (o instanceof NamedTrackState nt) {
            trackName = nt.name;
          } else if (o instanceof CounterTrackState ct) {
            trackName = ct.name;
            if (name == null || name.isEmpty()) name = ct.name;
          } else if (o instanceof CounterState cs) {
            if (cs.isDouble) {
              doubleVal = cs.doubleVal;
              hasDouble = true;
            } else {
              longVal = cs.longVal;
              hasLong = true;
            }
          } else if (o instanceof FlowState fl) {
            if (fl.terminating) termFlowId = fl.flowId;
            else flowId = fl.flowId;
          } else if (o instanceof ArgState as && as.kind != 0) {
            if (args == null) args = new ArrayList<>();
            switch (as.kind) {
              case PerfettoTracer.Arg.BOOL -> args.add(PerfettoTracer.Arg.ofBool(as.name, as.boolVal));
              case PerfettoTracer.Arg.INT64 -> args.add(PerfettoTracer.Arg.ofInt64(as.name, as.longVal));
              case PerfettoTracer.Arg.DOUBLE -> args.add(PerfettoTracer.Arg.ofDouble(as.name, as.doubleVal));
              case PerfettoTracer.Arg.STRING -> args.add(PerfettoTracer.Arg.ofString(as.name, as.strVal));
            }
          }
        }
      }
      PerfettoTracer.emitTrackEvent(type, trackName, category, name,
          longVal, doubleVal, hasLong, hasDouble, flowId, termFlowId, args);
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra$Arg", isInAndroidSdk = false)
  public static class ShadowArg {
    @Implementation protected static long native_init(String name) { return alloc(new ArgState(name)); }
    @Implementation protected static long native_delete() { return FREE_FN_PTR; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value_bool(long ptr, boolean v) {
      if (HANDLES.get(ptr) instanceof ArgState s) { s.kind = PerfettoTracer.Arg.BOOL; s.boolVal = v; }
    }
    @Implementation protected static void native_set_value_int64(long ptr, long v) {
      if (HANDLES.get(ptr) instanceof ArgState s) { s.kind = PerfettoTracer.Arg.INT64; s.longVal = v; }
    }
    @Implementation protected static void native_set_value_double(long ptr, double v) {
      if (HANDLES.get(ptr) instanceof ArgState s) { s.kind = PerfettoTracer.Arg.DOUBLE; s.doubleVal = v; }
    }
    @Implementation protected static void native_set_value_string(long ptr, String v) {
      if (HANDLES.get(ptr) instanceof ArgState s) { s.kind = PerfettoTracer.Arg.STRING; s.strVal = v; }
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra$Counter", isInAndroidSdk = false)
  public static class ShadowCounter {
    @Implementation protected static long native_init() { return alloc(new CounterState()); }
    @Implementation protected static long native_delete() { return FREE_FN_PTR; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value_int64(long ptr, long v) {
      if (HANDLES.get(ptr) instanceof CounterState s) { s.isDouble = false; s.longVal = v; }
    }
    @Implementation protected static void native_set_value_double(long ptr, double v) {
      if (HANDLES.get(ptr) instanceof CounterState s) { s.isDouble = true; s.doubleVal = v; }
    }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra$NamedTrack", isInAndroidSdk = false)
  public static class ShadowNamedTrack {
    @Implementation protected static long native_init(long id, String name, long parentUuid) {
      return alloc(new NamedTrackState(name != null ? name : "track-" + id));
    }
    @Implementation protected static long native_delete() { return FREE_FN_PTR; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra$CounterTrack", isInAndroidSdk = false)
  public static class ShadowCounterTrack {
    @Implementation protected static long native_init(String name, long parentUuid) {
      return alloc(new CounterTrackState(name != null ? name : "counter"));
    }
    @Implementation protected static long native_delete() { return FREE_FN_PTR; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
  }

  @Implements(className = "com.android.internal.dev.perfetto.sdk.PerfettoTrackEventExtra$Flow", isInAndroidSdk = false)
  public static class ShadowFlow {
    @Implementation protected static long native_init() { return alloc(new FlowState()); }
    @Implementation protected static long native_delete() { return FREE_FN_PTR; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_process_flow(long ptr, long id) {
      if (HANDLES.get(ptr) instanceof FlowState s) { s.flowId = id; s.terminating = false; }
    }
    @Implementation protected static void native_set_process_terminating_flow(long ptr, long id) {
      if (HANDLES.get(ptr) instanceof FlowState s) { s.flowId = id; s.terminating = true; }
    }
  }
}
