package dev.apksim;

import android.view.View;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.IdentityHashMap;
import java.util.WeakHashMap;

/**
 * Recomposition counts, as Layout Inspector shows them: how often each restartable composable's body ran and how
 * often it was skipped, since `ui recompositions on` or the last `reset`.
 *
 * <p>Android Studio gets them from JVMTI hooks on the composer's startRestartGroup and skipToGroupEnd. Here they come
 * from the Compose runtime's own CompositionObserver (Compose 1.9+, the shape it has kept to 1.13): set on a host's
 * root composition, it is told of every recompose scope entered and left there and in the compositions under it (a
 * lazy list's items, a dialog), and a scope left with its `skipped` flag set was skipped. No class is changed and
 * nothing is loaded until counting is turned on; turned off, the observers are disposed and Compose runs as before.
 * A scope is tied to the tree by InspectCalls, which finds it in its group's slots.
 *
 * <p>The observer is a java.lang.reflect.Proxy of the app's own interface (about 0.2 µs a call), called on whatever
 * thread composes: the counts are guarded by one lock, which the main thread holds for a few nanoseconds at a time.
 */
final class InspectCounts {
  private InspectCounts() {}

  private static volatile boolean on;
  private static String unavailable;
  private static final Object LOCK = new Object();
  /** Scope -> {compositions, skips}. Guarded by LOCK. */
  private static IdentityHashMap<Object, int[]> counts = new IdentityHashMap<>();
  private static volatile long generation;
  /** Root composition -> the handle that removes its observer. Main thread. */
  private static final WeakHashMap<Object, Object> OBSERVED = new WeakHashMap<>();
  private static Object proxy;
  private static ClassLoader proxyLoader;
  private static Method skipped, setObserver, getOriginal, dispose;

  static boolean on() {
    return on;
  }

  /** Changes when a scope is counted for the first time: InspectCalls then looks for where it is. */
  static long generation() {
    return generation;
  }

  static int[] of(Object scope) {
    synchronized (LOCK) {
      int[] c = counts.get(scope);
      return c == null ? null : c.clone();
    }
  }

  static String state() {
    return on ? "on" : unavailable != null || Inspect.namesUnavailable() ? "unavailable" : "off";
  }

  static String note() {
    return unavailable;
  }

  static void set(boolean value) {
    if (value == on) return;
    on = value;
    unavailable = null;
    if (!value) {
      for (Object handle : OBSERVED.values()) {
        try {
          if (dispose != null && handle != null) dispose.invoke(handle);
        } catch (ReflectiveOperationException | RuntimeException e) {
          // the composition is gone
        }
      }
      OBSERVED.clear();
      reset();
    }
    Inspect.bump();
  }

  static void reset() {
    synchronized (LOCK) {
      counts = new IdentityHashMap<>();
      generation++;
    }
    Inspect.bump();
  }

  /** Counts this host's compositions from now on, if they are not counted yet. Main thread; never throws. */
  static void observe(View host, ClassLoader loader) {
    if (!on || unavailable != null) return;
    try {
      int tag = InspectCalls.tagId(host, "wrapped_composition_tag");
      Object wrapped = tag == 0 ? null : host.getTag(tag);
      if (wrapped == null) return;  // not composed yet
      if (getOriginal == null || proxyLoader != loader) getOriginal = InspectCompose.method(wrapped.getClass(), "getOriginal");
      Object composition = getOriginal == null ? null : getOriginal.invoke(wrapped);
      if (composition == null || OBSERVED.containsKey(composition)) return;
      if (proxy == null || proxyLoader != loader) {
        Class<?> observer = Class.forName("androidx.compose.runtime.tooling.CompositionObserver", false, loader);
        // The shape counted on: scopes entered and left. Compose 1.7 and 1.8 had another (onBeginScopeComposition).
        observer.getMethod("onScopeExit", Class.forName("androidx.compose.runtime.RecomposeScope", false, loader));
        proxy = Proxy.newProxyInstance(loader, new Class<?>[] {observer}, new Handler());
        proxyLoader = loader;
        setObserver = null;
        skipped = null;
      }
      if (setObserver == null) {
        for (Method m : composition.getClass().getMethods()) {
          if (m.getName().equals("setObserver") && m.getParameterCount() == 1 && m.getParameterTypes()[0].isInstance(proxy)) setObserver = m;
        }
        if (setObserver == null) throw new NoSuchMethodException("Composition.setObserver");
      }
      Object handle = setObserver.invoke(composition, proxy);
      if (handle != null && dispose == null) dispose = InspectCompose.method(handle.getClass(), "dispose");
      OBSERVED.put(composition, handle);
    } catch (ReflectiveOperationException | LinkageError | RuntimeException e) {
      unavailable = "this app's Compose runtime has no CompositionObserver apksim can use (Compose 1.9 or later, not minified): " + e;
      on = false;
    }
  }

  private static final class Handler implements InvocationHandler {
    @Override
    public Object invoke(Object self, Method method, Object[] args) {
      switch (method.getName()) {
        case "onScopeExit" -> {
          Object scope = args[0];
          boolean skip = false;
          try {
            Method m = skipped;
            if (m == null) skipped = m = InspectCompose.method(scope.getClass(), "getSkipped");
            if (m != null) skip = (Boolean) m.invoke(scope);
          } catch (ReflectiveOperationException | RuntimeException e) {
            // counted as a composition
          }
          synchronized (LOCK) {
            int[] c = counts.get(scope);
            if (c == null) {
              counts.put(scope, c = new int[2]);
              generation++;
            }
            c[skip ? 1 : 0]++;
          }
        }
        case "onScopeDisposed" -> {
          synchronized (LOCK) {
            counts.remove(args[0]);
          }
        }
        case "onEndComposition" -> Inspect.bump();
        case "hashCode" -> {
          return System.identityHashCode(self);
        }
        case "equals" -> {
          return self == args[0];
        }
        case "toString" -> {
          return "apksim recomposition counter";
        }
        default -> {
          // onBeginComposition, onScopeEnter, onReadInScope, onScopeInvalidated: not needed
        }
      }
      return null;
    }
  }
}
