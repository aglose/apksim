package org.robolectric.internal.bytecode;

import java.lang.invoke.CallSite;
import java.lang.invoke.ConstantCallSite;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.robolectric.util.ReflectionHelpers;

/**
 * apksim's copy of Robolectric 4.18.1's InvokeDynamicSupport, ahead of it on the class path: the bootstrap every
 * framework method's trampoline links through. Same entry points, same choice of target (the shadow method, or the
 * original), but bound straight to it.
 *
 * <p>Robolectric binds each site to {@code SwitchPoint.guardWithTest(catchException(target, cleanStackTrace),
 * fallback)}: the guard so a later test with other shadows can re-bind, the catch to strip {@code $$robo$$} frames from
 * every exception passing through. Building those chains (a LambdaForm per shape, a few thousand hidden classes) was a
 * quarter of a cold launch, and each framework call ran through them until C2 inlined it (test runs stop at C1). apksim
 * runs one set of shadows per process, so instead each site is bound directly, and {@link ShadowInvalidator} resets the
 * sites of the classes it invalidates to a fallback that binds again at their next call, which is when Robolectric's
 * guard would have re-bound them.
 *
 * <p>Stack traces are cleaned where apksim shows them instead (dev.apksim.StackTraces), unless
 * {@code -Dapksim.cleanStackTraces=true} keeps Robolectric's per-site cleaning. {@code -Dapksim.directCallSites=false}
 * restores Robolectric's binding altogether (A/B).
 */
public class InvokeDynamicSupport {
  /** Exposed for flattened framework classes (dev.apksim.FrameworkFlattener) with no shadow in their hierarchy. */
  public static final Object NO_SHADOW = ShadowWrangler.NO_SHADOW;

  /** Set by Sandbox.configure (reflectively, by name). */
  @SuppressWarnings("unused")
  private static Interceptors INTERCEPTORS;

  private static final MethodHandle BIND_CALL_SITE;
  private static final MethodHandle BIND_INIT_CALL_SITE;
  private static final MethodHandle EXCEPTION_HANDLER;
  private static final MethodHandle GET_SHADOW;
  private static final MethodHandle NOTHING;

  private static final boolean DIRECT = !"false".equals(System.getProperty("apksim.directCallSites"));
  private static final boolean CLEAN = !DIRECT || Boolean.getBoolean("apksim.cleanStackTraces");
  /**
   * Non-instrument app launches and standbys keep one immutable ShadowMap for the life of the process: non-manager
   * call sites never need rebinding, so they can bind to a {@link ConstantCallSite} without retaining a
   * {@link MethodCallSite}, original {@link MethodHandle}, or {@link #SITES} entry (~1-1.5 MB Tenured + C1 deps).
   * Manager classes stay mutable in {@link #SITES} so {@code gaps services on|off} ({@link dev.apksim.ServiceReport})
   * can still rebind them dynamically.
   */
  private static final boolean SINGLE_SHADOW_MAP = Boolean.getBoolean("apksim.singleShadowMap");

  /** Sites bound directly, by the name of the class that declares them: what an invalidation must reset. */
  private static final Map<String, List<RoboCallSite>> SITES = new HashMap<>();
  /**
   * Counts invalidations (under SITES' lock). A binding looks its target up first and publishes it after: one that saw
   * an invalidation come in between publishes the fallback instead, so its next call looks the target up again.
   */
  private static long generation;

  static {
    try {
      MethodHandles.Lookup lookup = MethodHandles.lookup();
      BIND_CALL_SITE = lookup.findStatic(InvokeDynamicSupport.class, "bindCallSite",
          MethodType.methodType(MethodHandle.class, MethodCallSite.class));
      BIND_INIT_CALL_SITE = lookup.findStatic(InvokeDynamicSupport.class, "bindInitCallSite",
          MethodType.methodType(MethodHandle.class, RoboCallSite.class));
      MethodHandle clean = lookup.findStatic(RobolectricInternals.class, "cleanStackTrace",
          MethodType.methodType(Throwable.class, Throwable.class));
      EXCEPTION_HANDLER = MethodHandles.filterArguments(MethodHandles.throwException(void.class, Throwable.class), 0, clean);
      GET_SHADOW = lookup.findVirtual(ShadowedObject.class, "$$robo$getData", MethodType.methodType(Object.class));
    } catch (NoSuchMethodException | IllegalAccessException e) {
      throw new AssertionError(e);
    }
    NOTHING = MethodHandles.constant(Void.class, null).asType(MethodType.methodType(void.class));
  }

  public InvokeDynamicSupport() {}

  public static CallSite bootstrapInit(MethodHandles.Lookup caller, String name, MethodType type) {
    Class<?> owner = caller.lookupClass();
    if (DIRECT && !CLEAN && SINGLE_SHADOW_MAP && !dev.apksim.ServiceReport.isManagerName(owner.getName())) {
      MethodHandle mh = RobolectricInternals.getShadowCreator(owner);
      return new ConstantCallSite(mh.asType(type));
    }
    RoboCallSite site = new RoboCallSite(type, owner);
    bindInitCallSite(site);
    return site;
  }

  public static CallSite bootstrap(MethodHandles.Lookup caller, String name, MethodType type, MethodHandle original,
      int isNative) throws IllegalAccessException {
    Class<?> owner = caller.lookupClass();
    if (DIRECT && !CLEAN && SINGLE_SHADOW_MAP && !dev.apksim.ServiceReport.isManagerName(owner.getName())) {
      return new ConstantCallSite(resolveDirect(owner, name, type, original, false, isNative == 1));
    }
    MethodCallSite site = new MethodCallSite(owner, type, name, original, MethodCallSite.Kind.REGULAR,
        isNative == 1);
    bindCallSite(site);
    return site;
  }

  public static CallSite bootstrapStatic(MethodHandles.Lookup caller, String name, MethodType type, MethodHandle original,
      int isNative) throws IllegalAccessException {
    Class<?> owner = caller.lookupClass();
    if (DIRECT && !CLEAN && SINGLE_SHADOW_MAP && !dev.apksim.ServiceReport.isManagerName(owner.getName())) {
      return new ConstantCallSite(resolveDirect(owner, name, type, original, true, isNative == 1));
    }
    MethodCallSite site = new MethodCallSite(owner, type, name, original, MethodCallSite.Kind.STATIC,
        isNative == 1);
    bindCallSite(site);
    return site;
  }

  private static MethodHandle resolveDirect(Class<?> owner, String name, MethodType type, MethodHandle original,
      boolean isStatic, boolean isNative) throws IllegalAccessException {
    MethodHandle mh = RobolectricInternals.findShadowMethodHandle(owner, name, type, isStatic, isNative);
    if (mh == null) {
      mh = original;
      if (isNative && dev.apksim.Gaps.ON) {
        mh = dev.apksim.Gaps.count(owner, name, type, isStatic, mh);
      }
    } else if (!isStatic) {
      Class<?> shadowType = mh.type().parameterType(0);
      if (!shadowType.equals(owner)) {
        mh = MethodHandles.filterArguments(mh, 0, GET_SHADOW.asType(MethodType.methodType(shadowType, type.parameterType(0))));
      }
    }
    if (dev.apksim.PluginCalls.on) mh = dev.apksim.PluginCalls.watched(owner, name, type, isStatic, mh);
    try {
      return mh.asType(type);
    } catch (java.lang.invoke.WrongMethodTypeException e) {
      throw new RuntimeException((isStatic ? owner : type.parameterType(0)) + "." + name, e);
    }
  }

  public static CallSite bootstrapIntrinsic(MethodHandles.Lookup caller, String name, MethodType type, String callee) {
    MethodHandle mh = getMethodHandle(callee, name, type);
    if (mh == null) throw new IllegalArgumentException("Could not find intrinsic for " + callee + ":" + name);
    return new ConstantCallSite(mh.asType(type));
  }

  private static MethodHandle getMethodHandle(String className, String methodName, MethodType type) {
    Interceptor interceptor = INTERCEPTORS.findInterceptor(className, methodName);
    if (interceptor != null) {
      try {
        // reload interceptor in sandbox...
        Class<? extends Interceptor> theClass = ReflectionHelpers.loadClass(RobolectricInternals.getClassLoader(),
            interceptor.getClass().getName()).asSubclass(Interceptor.class);
        return ReflectionHelpers.newInstance(theClass).getMethodHandle(methodName, type);
      } catch (NoSuchMethodException | IllegalAccessException e) {
        throw new RuntimeException(e);
      }
    }
    if (type.parameterCount() != 0) return MethodHandles.dropArguments(NOTHING, 0, type.parameterArray());
    return NOTHING;
  }

  private static long generation() {
    synchronized (SITES) {
      return generation;
    }
  }

  private static MethodHandle bindInitCallSite(RoboCallSite site) {
    long gen = generation();
    MethodHandle mh = RobolectricInternals.getShadowCreator(site.getTheClass());
    return bind(site, mh, BIND_INIT_CALL_SITE, gen);
  }

  private static MethodHandle bindCallSite(MethodCallSite site) throws IllegalAccessException {
    long gen = generation();
    MethodHandle mh = RobolectricInternals.findShadowMethodHandle(site.getTheClass(), site.getName(), site.type(),
        site.isStatic(), site.isNative());
    String how = mh != null ? "stand-in" : site.isNative() ? "native, no stand-in" : "framework";
    if (mh == null) {
      mh = site.getOriginal();
      // A native with no shadow runs Robolectric's default body: counted (dev.apksim.Gaps), the one binding that is.
      if (site.isNative() && dev.apksim.Gaps.ON) {
        mh = dev.apksim.Gaps.count(site.getTheClass(), site.getName(), site.type(), site.isStatic(), mh);
      }
    } else if (!site.isStatic()) {
      Class<?> shadowType = mh.type().parameterType(0);
      if (!shadowType.equals(site.getTheClass())) {
        mh = MethodHandles.filterArguments(mh, 0, GET_SHADOW.asType(MethodType.methodType(shadowType, site.thisType())));
      }
    }
    // The service report (dev.apksim.ServiceReport), when asked for: a manager's calls and default answers, counted.
    mh = dev.apksim.ServiceReport.wrap(site.getTheClass(), site.getName(), site.type(), site.isStatic(), how, mh);
    if (dev.apksim.PluginCalls.on) mh = dev.apksim.PluginCalls.watched(site.getTheClass(), site.getName(), site.type(), site.isStatic(), mh);
    try {
      return bind(site, CLEAN ? cleanStackTraces(mh) : mh, BIND_CALL_SITE, gen);
    } catch (Throwable t) {
      t.printStackTrace();
      System.err.println(site.getTheClass());
      throw t;
    }
  }

  private static MethodHandle bind(RoboCallSite site, MethodHandle mh, MethodHandle binder, long gen) {
    if (!DIRECT) return bindWithFallback(site, mh, binder);
    try {
      mh = mh.asType(site.type());
    } catch (java.lang.invoke.WrongMethodTypeException e) {
      throw failed(site, e);
    }
    // Registered and published under the lock invalidated() takes, so neither can come between the two.
    synchronized (SITES) {
      if (gen != generation) {
        // Shadows changed since mh was looked up: the call that bound runs through the fallback, which looks again.
        MethodHandle again = fallback(site, binder);
        site.setTarget(again);
        return again;
      }
      // Each site is in the list once: it binds again only after invalidated() took it out.
      SITES.computeIfAbsent(site.getTheClass().getName(), k -> new ArrayList<>()).add(site);
      site.setTarget(mh);
    }
    return mh;
  }

  /**
   * The classes' shadows changed (ShadowInvalidator): their sites bind again at their next call, as Robolectric's
   * SwitchPoint fallback would. Their entries are dropped; a re-bind registers the site again.
   */
  static void invalidated(Collection<String> classNames) {
    invalidated(classNames, null);
  }

  /** The names are chosen under the lock that bumps the generation, so no binding falls between the two. */
  private static void invalidated(Collection<String> classNames, java.util.function.Predicate<String> match) {
    if (!DIRECT) return;
    List<RoboCallSite> reset = new ArrayList<>();
    synchronized (SITES) {
      generation++;
      if (match != null) {
        classNames = new ArrayList<>();
        for (String n : SITES.keySet()) if (match.test(n)) classNames.add(n);
      }
      for (String name : classNames) {
        List<RoboCallSite> list = SITES.remove(name);
        if (list == null) continue;
        for (RoboCallSite site : list) {
          site.setTarget(fallback(site, site instanceof MethodCallSite ? BIND_CALL_SITE : BIND_INIT_CALL_SITE));
          reset.add(site);
        }
      }
    }
    // A MutableCallSite's new target need not reach threads already running through it until synced (Robolectric's
    // SwitchPoint invalidation did that for its guarded sites): before invalidation returns, every thread sees the
    // fallback.
    if (!reset.isEmpty()) java.lang.invoke.MutableCallSite.syncAll(reset.toArray(new java.lang.invoke.MutableCallSite[0]));
  }

  /** Resets the sites of every class whose name {@code match} accepts, as an invalidation of it would. */
  public static void rebindWhere(java.util.function.Predicate<String> match) {
    invalidated(null, match);
  }

  /** Calls binder(site) to get the target, then invokes it with the call's arguments. */
  private static MethodHandle fallback(RoboCallSite site, MethodHandle binder) {
    return MethodHandles.foldArguments(MethodHandles.exactInvoker(site.type()), binder.bindTo(site));
  }

  /** Robolectric's own binding: guarded by the class's SwitchPoint, re-bound through the fallback when invalidated. */
  private static MethodHandle bindWithFallback(RoboCallSite site, MethodHandle mh, MethodHandle binder) {
    java.lang.invoke.SwitchPoint switchPoint = RobolectricInternals.getShadowInvalidator().getSwitchPoint(site.getTheClass());
    MethodType type = site.type();
    try {
      mh = switchPoint.guardWithTest(mh.asType(type), fallback(site, binder));
    } catch (java.lang.invoke.WrongMethodTypeException e) {
      throw failed(site, e);
    }
    site.setTarget(mh);
    return mh;
  }

  private static RuntimeException failed(RoboCallSite site, RuntimeException e) {
    if (site instanceof MethodCallSite m) return new RuntimeException(m.thisType() + "." + m.getName(), e);
    return e;
  }

  private static MethodHandle cleanStackTraces(MethodHandle mh) {
    MethodType type = EXCEPTION_HANDLER.type().changeReturnType(mh.type().returnType());
    return MethodHandles.catchException(mh, Throwable.class, EXCEPTION_HANDLER.asType(type));
  }
}
