package dev.apksim.trace;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * Shadows for API 35+ {@code android.os.PerfettoTrace} and {@code android.os.PerfettoTrackEventExtra} so apps using
 * the platform Perfetto SDK emit slices, instants, counters, flows, and debug annotations into {@link PerfettoTracer}.
 */
public final class ShadowSimPerfettoTrace {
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

  private static final class CounterInt64State { volatile long value; }
  private static final class CounterDoubleState { volatile double value; }
  private static final class ArgBoolState { final String name; volatile boolean value; ArgBoolState(String n) { name = n; } }
  private static final class ArgInt64State { final String name; volatile long value; ArgInt64State(String n) { name = n; } }
  private static final class ArgDoubleState { final String name; volatile double value; ArgDoubleState(String n) { name = n; } }
  private static final class ArgStringState { final String name; volatile String value; ArgStringState(String n) { name = n; } }
  private static final class FlowState { volatile long flowId; volatile boolean terminating; }

  private static final class ExtraState {
    final List<Long> argPtrs = new ArrayList<>();
  }

  @Implements(className = "android.os.PerfettoTrace", isInAndroidSdk = false)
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

  @Implements(className = "android.os.PerfettoTrace$Category", isInAndroidSdk = false)
  public static class ShadowCategory {
    @Implementation
    protected static long native_init(String name, String tag, String severity) {
      return alloc(new CategoryState(name != null ? name : "perfetto"));
    }

    @Implementation
    protected static long native_delete() {
      return 0L;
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

    @Implementation
    protected static long native_get_extra_ptr(long ptr) {
      return ptr;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra", isInAndroidSdk = false)
  public static class ShadowTrackEventExtra {
    @Implementation
    protected static long native_init() {
      return alloc(new ExtraState());
    }

    @Implementation
    protected static long native_delete() {
      return 0L;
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
    protected static void native_emit(int type, long catPtr, String name, long extraPtr) {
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
          } else if (o instanceof CounterInt64State ci) {
            longVal = ci.value;
            hasLong = true;
          } else if (o instanceof CounterDoubleState cd) {
            doubleVal = cd.value;
            hasDouble = true;
          } else if (o instanceof FlowState fl) {
            if (fl.terminating) termFlowId = fl.flowId;
            else flowId = fl.flowId;
          } else if (o instanceof ArgBoolState ab) {
            if (args == null) args = new ArrayList<>();
            args.add(PerfettoTracer.Arg.ofBool(ab.name, ab.value));
          } else if (o instanceof ArgInt64State ai) {
            if (args == null) args = new ArrayList<>();
            args.add(PerfettoTracer.Arg.ofInt64(ai.name, ai.value));
          } else if (o instanceof ArgDoubleState ad) {
            if (args == null) args = new ArrayList<>();
            args.add(PerfettoTracer.Arg.ofDouble(ad.name, ad.value));
          } else if (o instanceof ArgStringState as) {
            if (args == null) args = new ArrayList<>();
            args.add(PerfettoTracer.Arg.ofString(as.name, as.value));
          }
        }
      }
      PerfettoTracer.emitTrackEvent(type, trackName, category, name,
          longVal, doubleVal, hasLong, hasDouble, flowId, termFlowId, args);
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$CounterInt64", isInAndroidSdk = false)
  public static class ShadowCounterInt64 {
    @Implementation protected static long native_init() { return alloc(new CounterInt64State()); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, long v) {
      if (HANDLES.get(ptr) instanceof CounterInt64State s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$CounterDouble", isInAndroidSdk = false)
  public static class ShadowCounterDouble {
    @Implementation protected static long native_init() { return alloc(new CounterDoubleState()); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, double v) {
      if (HANDLES.get(ptr) instanceof CounterDoubleState s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$NamedTrack", isInAndroidSdk = false)
  public static class ShadowNamedTrack {
    @Implementation protected static long native_init(long id, String name, long parentUuid) {
      return alloc(new NamedTrackState(name != null ? name : "track-" + id));
    }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$CounterTrack", isInAndroidSdk = false)
  public static class ShadowCounterTrack {
    @Implementation protected static long native_init(String name, long parentUuid) {
      return alloc(new CounterTrackState(name != null ? name : "counter"));
    }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$ArgBool", isInAndroidSdk = false)
  public static class ShadowArgBool {
    @Implementation protected static long native_init(String name) { return alloc(new ArgBoolState(name)); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, boolean v) {
      if (HANDLES.get(ptr) instanceof ArgBoolState s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$ArgInt64", isInAndroidSdk = false)
  public static class ShadowArgInt64 {
    @Implementation protected static long native_init(String name) { return alloc(new ArgInt64State(name)); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, long v) {
      if (HANDLES.get(ptr) instanceof ArgInt64State s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$ArgDouble", isInAndroidSdk = false)
  public static class ShadowArgDouble {
    @Implementation protected static long native_init(String name) { return alloc(new ArgDoubleState(name)); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, double v) {
      if (HANDLES.get(ptr) instanceof ArgDoubleState s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$ArgString", isInAndroidSdk = false)
  public static class ShadowArgString {
    @Implementation protected static long native_init(String name) { return alloc(new ArgStringState(name)); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_value(long ptr, String v) {
      if (HANDLES.get(ptr) instanceof ArgStringState s) s.value = v;
    }
  }

  @Implements(className = "android.os.PerfettoTrackEventExtra$Flow", isInAndroidSdk = false)
  public static class ShadowFlow {
    @Implementation protected static long native_init() { return alloc(new FlowState()); }
    @Implementation protected static long native_delete() { return 0L; }
    @Implementation protected static long native_get_extra_ptr(long ptr) { return ptr; }
    @Implementation protected static void native_set_process_flow(long ptr, long id) {
      if (HANDLES.get(ptr) instanceof FlowState s) { s.flowId = id; s.terminating = false; }
    }
    @Implementation protected static void native_set_process_terminating_flow(long ptr, long id) {
      if (HANDLES.get(ptr) instanceof FlowState s) { s.flowId = id; s.terminating = true; }
    }
  }
}
