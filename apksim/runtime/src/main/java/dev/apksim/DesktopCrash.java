package dev.apksim;

import android.animation.AnimationHandler;
import android.os.Handler;
import android.os.Looper;
import android.os.Message;
import android.os.MessageQueue;
import android.os.SystemClock;
import android.view.Choreographer;
import android.view.View;
import android.view.ViewRootImpl;
import android.view.WindowManagerGlobal;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * Per-app Java crash attribution, window force-detachment, main-looper recovery, and runtime cleanup for shared-JVM
 * desktop mode. Keeps surviving apps alive and interactive when one desktop package throws an uncaught exception.
 */
final class DesktopCrash {
  private DesktopCrash() {}

  private static final int MAX_CAUSE_DEPTH = 20;

  /**
   * Resolves which desktop package owns the uncaught throwable {@code e} on thread {@code t}, or {@code null} when
   * crash containment is inactive/disabled, the error is uncontainable, or no desktop package can be attributed
   * (so genuine host bugs still fail loudly).
   */
  static String attribute(Thread t, Throwable e) {
    if (!DesktopIpc.active || e == null) return null;
    if (Boolean.FALSE.toString().equals(System.getProperty("apksim.desktopCrashContainment"))) return null;
    if (isUncontainable(e)) return null;

    // Tier 1: active dispatch context (main thread, or any thread inside DesktopIpc.withPackage).
    boolean isMain = false;
    try {
      Looper main = Looper.getMainLooper();
      isMain = main != null && main.getThread() == t;
    } catch (Throwable ignored) {
      // Fall through to stack/loader attribution.
    }
    try {
      if (t == Thread.currentThread()) {
        String current = DesktopIpc.currentPackage();
        if (current != null) return current;
      }
    } catch (Throwable ignored) {
      // Fall through to stack/loader attribution.
    }

    // On background threads, check the thread's isolated ClassLoader before walking stack frames so two apps bundling
    // the same library class (e.g. OkHttp/Coroutines) don't misattribute to whichever app registered first.
    if (!isMain) {
      String byLoader = attributeFromLoader(t);
      if (byLoader != null) return byLoader;
    }

    // Tier 2: walk throwable, causes, and suppressed exceptions looking for the first app-owned frame.
    Set<Throwable> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    Set<String> candidates = new LinkedHashSet<>();
    String byStack = attributeFromStack(e, seen, 0, candidates);
    if (byStack != null) return byStack;

    // Tier 3: main-thread context ClassLoader fallback (excluding the shared system loader so host bugs stay null).
    String byLoader = isMain ? attributeFromLoader(t) : null;
    if (byLoader != null || candidates.isEmpty()) return byLoader;
    // Only library code that several apps bring: an app's crash for certain, whose is a guess. The one in use, if it can be.
    String focused = Host.focusedDesktopPackage();
    return candidates.contains(focused) ? focused : candidates.iterator().next();
  }

  private static String attributeFromLoader(Thread t) {
    if (t == null) return null;
    ClassLoader system = ClassLoader.getSystemClassLoader();
    ClassLoader cl = t.getContextClassLoader();
    if (cl != null && cl != system) {
      String byLoader = DesktopIpc.packageOfLoader(cl);
      if (byLoader != null) return byLoader;
    }
    ClassLoader threadClassLoader = t.getClass().getClassLoader();
    if (threadClassLoader != null && threadClassLoader != system) {
      return DesktopIpc.packageOfLoader(threadClassLoader);
    }
    return null;
  }

  private static boolean isUncontainable(Throwable root) {
    Set<Throwable> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    return hasUncontainable(root, seen, 0);
  }

  private static boolean hasUncontainable(Throwable cur, Set<Throwable> seen, int depth) {
    if (cur == null || depth >= MAX_CAUSE_DEPTH || !seen.add(cur)) return false;
    if (cur instanceof OutOfMemoryError) return true;
    if (cur instanceof VirtualMachineError && !(cur instanceof StackOverflowError)) return true;
    if (hasUncontainable(cur.getCause(), seen, depth + 1)) return true;
    for (Throwable sup : cur.getSuppressed()) {
      if (hasUncontainable(sup, seen, depth + 1)) return true;
    }
    return false;
  }

  /** The first frame only one app can have made; those of a class several apps bring add these to {@code candidates}. */
  private static String attributeFromStack(Throwable cur, Set<Throwable> seen, int depth, Set<String> candidates) {
    if (cur == null || depth >= MAX_CAUSE_DEPTH || !seen.add(cur)) return null;
    StackTraceElement[] trace = cur.getStackTrace();
    if (trace != null) {
      for (StackTraceElement frame : trace) {
        String cls = frame.getClassName();
        if (cls == null || cls.isEmpty() || isJdkClass(cls)) continue;
        List<String> pkgs = DesktopIpc.packagesOfClass(cls.replace('.', '/'));
        if (pkgs.size() == 1) return pkgs.get(0);
        candidates.addAll(pkgs);
      }
    }
    String fromCause = attributeFromStack(cur.getCause(), seen, depth + 1, candidates);
    if (fromCause != null) return fromCause;
    for (Throwable sup : cur.getSuppressed()) {
      String fromSup = attributeFromStack(sup, seen, depth + 1, candidates);
      if (fromSup != null) return fromSup;
    }
    return null;
  }

  private static boolean isJdkClass(String cls) {
    return cls.startsWith("java.") || cls.startsWith("javax.") || cls.startsWith("jdk.")
        || cls.startsWith("sun.") || cls.startsWith("dalvik.");
  }

  /**
   * Synchronously detaches a crashing package's window even if {@code ViewRootImpl.performTraversals} threw and left
   * {@code mIsInTraversal == true} (which would otherwise defer {@code ViewRootImpl.die(true)} via {@code MSG_DIE}).
   */
  static void forceDetachWindow(View view) {
    if (view == null) return;
    WindowManagerGlobal wmg = WindowManagerGlobal.getInstance();
    if (view.getParent() instanceof ViewRootImpl root) {
      Handler owner = ReflectionHelpers.getField(root, "mHandler");
      if (owner != null && owner.getLooper() != null && !owner.getLooper().isCurrentThread()) {
        Handler.createAsync(owner.getLooper()).post(() -> {
          if (view.getParent() == root) forceDetachNow(wmg, root, view);
        });
        return;
      }
      forceDetachNow(wmg, root, view);
    } else {
      try {
        wmg.removeView(view, true);
      } catch (Throwable ignored) {
        // Already detached or not registered.
      }
    }
  }

  private static void forceDetachNow(WindowManagerGlobal wmg, ViewRootImpl root, View view) {
    try {
      ReflectionHelpers.setField(root, "mIsInTraversal", false);
    } catch (Throwable ignored) {
      // Field absent on an unexpected SDK.
    }
    try {
      ReflectionHelpers.callInstanceMethod(root, "unscheduleTraversals");
    } catch (Throwable ignored) {
      // Best-effort barrier cleanup.
    }
    try {
      wmg.removeView(view, true);
    } catch (Throwable ignored) {
      // If onDetachedFromWindow threw before doRemoveView ran, purge the root so it cannot poison future frames.
      try {
        ReflectionHelpers.callInstanceMethod(wmg, "doRemoveView",
            ClassParameter.from(ViewRootImpl.class, root));
      } catch (Throwable alsoIgnored) {
        // Nothing else to clean.
      }
    }
  }

  /**
   * Recovers surviving windows and animations after a traversal/draw exception on the shared main looper.
   *
   * <p>When {@code Choreographer.doCallbacks} throws during a crashing window's callback, its {@code finally} block
   * recycles all remaining callbacks in that queue — including surviving windows' {@code mTraversalCallback}s — while
   * leaving their {@code mTraversalScheduled == true} and sync barriers stuck in {@code MessageQueue}. Re-scheduling
   * those roots removes the orphaned barrier and requests a fresh vsync; re-arming {@code Choreographer} resumes any
   * surviving animations queued in other callback slots.
   */
  static void recoverMainLooper() {
    Looper main = Looper.getMainLooper();
    try {
      WindowManagerGlobal wmg = WindowManagerGlobal.getInstance();
      Object lock = ReflectionHelpers.getField(wmg, "mLock");
      List<ViewRootImpl> roots;
      synchronized (lock) {
        List<ViewRootImpl> current = ReflectionHelpers.getField(wmg, "mRoots");
        roots = current == null ? List.of() : new ArrayList<>(current);
      }
      for (ViewRootImpl root : roots) {
        if (root == null) continue;
        try {
          Handler owner = ReflectionHelpers.getField(root, "mHandler");
          if (owner != null && owner.getLooper() != main) continue;
          if (Boolean.TRUE.equals(ReflectionHelpers.getField(root, "mTraversalScheduled"))) {
            ReflectionHelpers.callInstanceMethod(root, "unscheduleTraversals");
            ReflectionHelpers.callInstanceMethod(root, "scheduleTraversals");
          }
        } catch (Throwable ignored) {
          // Keep recovering the remaining surviving roots.
        }
      }
    } catch (Throwable ignored) {
      // Best-effort root recovery.
    }

    try {
      Choreographer choreographer = Choreographer.getInstance();
      Object lock = ReflectionHelpers.getField(choreographer, "mLock");
      synchronized (lock) {
        boolean scheduled = Boolean.TRUE.equals(ReflectionHelpers.getField(choreographer, "mFrameScheduled"));
        if (!scheduled && hasPendingCallbacks(choreographer)) {
          ReflectionHelpers.callInstanceMethod(choreographer, "scheduleFrameLocked",
              ClassParameter.from(long.class, SystemClock.uptimeMillis()));
        }
      }
    } catch (Throwable ignored) {
      // Best-effort choreographer recovery.
    }
  }

  private static boolean hasPendingCallbacks(Choreographer choreographer) {
    Object[] queues = ReflectionHelpers.getField(choreographer, "mCallbackQueues");
    if (queues == null) return false;
    for (Object q : queues) {
      if (q != null && ReflectionHelpers.getField(q, "mHead") != null) return true;
    }
    return false;
  }

  /**
   * Best-effort cleanup of stale main-queue messages, {@code AnimationHandler} callbacks, and background threads
   * belonging to a crashed desktop package.
   */
  static void cleanupPackageRuntime(String pkg) {
    if (pkg == null) return;
    ClassLoader loader = DesktopIpc.loaderOf(pkg);
    boolean isolatedLoader = loader != null && loader != ClassLoader.getSystemClassLoader();

    // 1. Remove pending messages on the main MessageQueue whose callback or target belongs to pkg.
    try {
      MessageQueue queue = Looper.getMainLooper().getQueue();
      if (queue != null) {
        List<Message> removed = new ArrayList<>();
        synchronized (queue) {
          Message prev = null;
          Message cur = ReflectionHelpers.getField(queue, "mMessages");
          while (cur != null) {
            Message next = ReflectionHelpers.getField(cur, "next");
            Handler target = ReflectionHelpers.getField(cur, "target");
            Runnable callback = ReflectionHelpers.getField(cur, "callback");
            // Never touch sync barriers (target == null).
            if (target != null && (belongsToPackage(callback, pkg, loader, isolatedLoader)
                || belongsToPackage(target, pkg, loader, isolatedLoader))) {
              if (prev == null) ReflectionHelpers.setField(queue, "mMessages", next);
              else ReflectionHelpers.setField(prev, "next", next);
              ReflectionHelpers.setField(cur, "next", null);
              removed.add(cur);
            } else {
              prev = cur;
            }
            cur = next;
          }
        }
        for (Message m : removed) {
          try {
            ReflectionHelpers.callInstanceMethod(m, "recycleUnchecked");
          } catch (Throwable ignored) {
            // Message already recycled or in use.
          }
        }
      }
    } catch (Throwable ignored) {
      // Best-effort MessageQueue sweep.
    }

    // 2. Remove AnimationHandler callbacks belonging to pkg on the main thread.
    try {
      AnimationHandler ah = AnimationHandler.sAnimatorHandler.get();
      if (ah != null) {
        ArrayList<AnimationHandler.AnimationFrameCallback> callbacks =
            ReflectionHelpers.getField(ah, "mAnimationCallbacks");
        if (callbacks != null && !callbacks.isEmpty()) {
          for (AnimationHandler.AnimationFrameCallback cb : new ArrayList<>(callbacks)) {
            if (belongsToPackage(cb, pkg, loader, isolatedLoader)) {
              try {
                ah.removeCallback(cb);
              } catch (Throwable ignored) {
                // Best-effort callback removal.
              }
            }
          }
        }
      }
    } catch (Throwable ignored) {
      // Best-effort AnimationHandler cleanup.
    }

    // 3. Interrupt background threads owned by this package's isolated ClassLoader.
    if (isolatedLoader) {
      try {
        Thread main = Looper.getMainLooper().getThread();
        List<Thread> toStop = new ArrayList<>();
        for (Thread t : Thread.getAllStackTraces().keySet()) {
          if (t == main || t.getName().startsWith(Crashes.OWN_THREADS)) continue;
          if (t.getContextClassLoader() == loader) toStop.add(t);
        }
        for (Thread t : toStop) {
          try {
            t.setUncaughtExceptionHandler((thread, ex) -> {});
          } catch (Throwable ignored) {
            // Best-effort UEH silencing.
          }
        }
        for (Thread t : toStop) {
          try {
            t.interrupt();
          } catch (Throwable ignored) {
            // Thread may have already exited.
          }
        }
      } catch (Throwable ignored) {
        // Best-effort background thread shutdown.
      }
    }
  }

  private static boolean belongsToPackage(Object obj, String pkg, ClassLoader loader, boolean isolatedLoader) {
    if (obj == null) return false;
    Class<?> c = obj.getClass();
    if (isolatedLoader && c.getClassLoader() == loader) return true;
    return !isJdkClass(c.getName()) && DesktopIpc.owns(pkg, c);
  }
}
