package dev.apksim;

import java.lang.invoke.CallSite;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Field;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.robolectric.internal.bytecode.ClassHandler;
import org.robolectric.internal.bytecode.InvokeDynamicSupport;
import org.robolectric.internal.bytecode.RobolectricInternals;
import org.robolectric.internal.bytecode.ShadowInvalidator;

/**
 * Checks apksim's InvokeDynamicSupport (docs/perf-plan.md, B1) on a plain JVM, through its real bootstrap methods and
 * ShadowInvalidator, with a stand-in ClassHandler whose shadows a check can switch: instance, static and constructor
 * sites bind to the shadow of the moment, keep it while nothing is invalidated, and take the new one after their class
 * is invalidated, while another class's sites keep theirs; and a binding that looked its target up before an
 * invalidation, published after it, still ends on the new target (the generation check). Exits 1 on any failure.
 * scripts/check-call-sites.sh runs it (CI).
 */
public final class CallSiteCheck {
  private CallSiteCheck() {}

  /** A framework class as the instrumenter leaves it: each method's original body, reached through a call site. */
  public static final class Target {
    public String hello() {
      return "original-hello";
    }

    public static String shout() {
      return "original-shout";
    }

    /** A native without a shadow, as the instrumenter leaves it: a body that answers the default. */
    public String nat(int x) {
      return null;
    }

    public static int snat() {
      return 0;
    }
  }

  /** A service manager: the shapes of answer the service report tells apart. */
  public static final class FakeManager {
    public String stand() {
      return "original";
    }

    public String value() {
      return "original";
    }

    public boolean fw() {
      return false;
    }

    public java.util.List<String> lst() {
      return new java.util.ArrayList<>();
    }

    public int nat() {
      return 0;
    }
  }

  public static String standA(FakeManager m) {
    return null;
  }

  public static String valueA(FakeManager m) {
    return "stand-in-value";
  }

  private static CallSite managerSite(String name, Class<?> ret, int isNative) throws Exception {
    MethodHandles.Lookup in = MethodHandles.privateLookupIn(FakeManager.class, MethodHandles.lookup());
    MethodHandle original = in.findVirtual(FakeManager.class, name, MethodType.methodType(ret));
    return InvokeDynamicSupport.bootstrap(in, name, MethodType.methodType(ret, FakeManager.class), original, isNative);
  }

  /** Another class, whose sites an invalidation of Target must leave alone. */
  public static final class Other {
    public String hello() {
      return "original-other";
    }
  }

  /** Shadow implementations, by name: "A" and "B" stand for two tests' shadow configurations. */
  public static String helloA(Target t) {
    return "A-hello";
  }

  public static String helloB(Target t) {
    return "B-hello";
  }

  public static String shoutA() {
    return "A-shout";
  }

  public static String shoutB() {
    return "B-shout";
  }

  public static Object createA(Target t) {
    return "A-shadow";
  }

  public static Object createB(Target t) {
    return "B-shadow";
  }

  public static String otherA(Other o) {
    return "A-other";
  }

  public static String otherB(Other o) {
    return "B-other";
  }

  /** The ClassHandler: answers with the current configuration's shadows; a lookup can be held to stage a race. */
  static final class Handler implements ClassHandler {
    volatile String config = "A";
    volatile CountDownLatch lookedUp;
    volatile CountDownLatch release;

    @Override
    public void classInitializing(Class<?> clazz) {}

    @Override
    public MethodHandle getShadowCreator(Class<?> theClass) {
      return find("create" + config, MethodType.methodType(Object.class, Target.class));
    }

    @Override
    public MethodHandle findShadowMethodHandle(Class<?> theClass, String name, MethodType type, boolean isStatic,
        boolean isNative) {
      if (name.equals("nat") || name.equals("snat")) return null;  // no shadow
      if (theClass == FakeManager.class) {
        return name.equals("stand") ? find("standA", MethodType.methodType(String.class, FakeManager.class))
            : name.equals("value") ? find("valueA", MethodType.methodType(String.class, FakeManager.class)) : null;
      }
      String seen = config;
      MethodHandle mh = theClass == Other.class ? find("other" + seen, MethodType.methodType(String.class, Other.class))
          : isStatic ? find("shout" + seen, MethodType.methodType(String.class))
          : find("hello" + seen, MethodType.methodType(String.class, Target.class));
      CountDownLatch held = release;
      if (held != null && Thread.currentThread().getName().equals("racer")) {
        lookedUp.countDown();
        try {
          held.await(10, TimeUnit.SECONDS);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
        }
      }
      return mh;
    }

    @Override
    public Object intercept(String signature, Object instance, Object[] params, Class<?> theClass) {
      return null;
    }

    @Override
    public <T extends Throwable> T stripStackTrace(T throwable) {
      return throwable;
    }

    private static MethodHandle find(String name, MethodType type) {
      try {
        return MethodHandles.lookup().findStatic(CallSiteCheck.class, name, type);
      } catch (ReflectiveOperationException e) {
        throw new AssertionError(e);
      }
    }
  }

  private static int failures;

  private static void expect(String what, Object got, Object want) {
    boolean ok = want.equals(got);
    if (!ok) failures++;
    System.out.printf("%s %-62s %s%n", ok ? "ok  " : "FAIL", what, ok ? got : got + " (expected " + want + ")");
  }

  private static CallSite instanceSite(Class<?> c) throws Exception {
    MethodHandles.Lookup in = MethodHandles.privateLookupIn(c, MethodHandles.lookup());
    MethodHandle original = in.findVirtual(c, "hello", MethodType.methodType(String.class));
    return InvokeDynamicSupport.bootstrap(in, "hello", MethodType.methodType(String.class, c), original, 0);
  }

  private static CallSite staticSite() throws Exception {
    MethodHandles.Lookup in = MethodHandles.privateLookupIn(Target.class, MethodHandles.lookup());
    MethodHandle original = in.findStatic(Target.class, "shout", MethodType.methodType(String.class));
    return InvokeDynamicSupport.bootstrapStatic(in, "shout", MethodType.methodType(String.class), original, 0);
  }

  private static CallSite initSite() throws Exception {
    MethodHandles.Lookup in = MethodHandles.privateLookupIn(Target.class, MethodHandles.lookup());
    return InvokeDynamicSupport.bootstrapInit(in, "$$robo$init", MethodType.methodType(Object.class, Target.class));
  }

  private static void setStatic(String field, Object value) throws Exception {
    Field f = RobolectricInternals.class.getDeclaredField(field);
    f.setAccessible(true);
    f.set(null, value);
  }

  public static void main(String[] args) throws Throwable {
    Handler handler = new Handler();
    ShadowInvalidator invalidator = new ShadowInvalidator();
    setStatic("classHandler", handler);
    setStatic("shadowInvalidator", invalidator);
    System.out.println("call sites " + (!"false".equals(System.getProperty("apksim.directCallSites"))
        ? "bound directly" : "bound as Robolectric binds them"));

    Target t = new Target();
    Other o = new Other();
    CallSite hello = instanceSite(Target.class);
    CallSite shout = staticSite();
    CallSite init = initSite();
    CallSite other = instanceSite(Other.class);
    expect("instance site, configuration A", (String) hello.dynamicInvoker().invokeExact(t), "A-hello");
    expect("static site, configuration A", (String) shout.dynamicInvoker().invokeExact(), "A-shout");
    expect("constructor site, configuration A", (Object) init.dynamicInvoker().invokeExact(t), "A-shadow");
    expect("another class's site, configuration A", (String) other.dynamicInvoker().invokeExact(o), "A-other");

    handler.config = "B";
    invalidator.invalidateClasses(List.of(Target.class.getName()));
    expect("instance site after Target is invalidated", (String) hello.dynamicInvoker().invokeExact(t), "B-hello");
    expect("static site after Target is invalidated", (String) shout.dynamicInvoker().invokeExact(), "B-shout");
    expect("constructor site after Target is invalidated", (Object) init.dynamicInvoker().invokeExact(t), "B-shadow");
    expect("another class's site keeps its binding", (String) other.dynamicInvoker().invokeExact(o), "A-other");
    expect("the same site again (now bound to B)", (String) hello.dynamicInvoker().invokeExact(t), "B-hello");

    handler.config = "A";
    invalidator.invalidateClasses(List.of(Target.class.getName(), Other.class.getName()));
    expect("instance site after a second invalidation", (String) hello.dynamicInvoker().invokeExact(t), "A-hello");
    expect("another class's site once it is invalidated too", (String) other.dynamicInvoker().invokeExact(o), "A-other");

    // The race: a new site's binding looks up configuration A, then an invalidation (to B) completes, then the binding
    // publishes. Its next call must reach B.
    handler.config = "A";
    handler.lookedUp = new CountDownLatch(1);
    handler.release = new CountDownLatch(1);
    CallSite[] raced = new CallSite[1];
    Throwable[] failed = new Throwable[1];
    Thread racer = new Thread(() -> {
      try {
        raced[0] = instanceSite(Target.class);
      } catch (Throwable e) {
        failed[0] = e;
      }
    }, "racer");
    racer.start();
    if (!handler.lookedUp.await(10, TimeUnit.SECONDS)) throw new AssertionError("the racing binding never looked up");
    handler.config = "B";
    invalidator.invalidateClasses(List.of(Target.class.getName()));
    handler.release.countDown();
    racer.join(10_000);
    handler.release = null;
    if (failed[0] != null) throw failed[0];
    expect("a binding that raced an invalidation reaches the new shadow", (String) raced[0].dynamicInvoker().invokeExact(t), "B-hello");
    expect("and keeps it", (String) raced[0].dynamicInvoker().invokeExact(t), "B-hello");
    handler.config = "A";
    invalidator.invalidateClasses(List.of(Target.class.getName()));
    expect("and is invalidated with its class afterwards", (String) raced[0].dynamicInvoker().invokeExact(t), "A-hello");

    // The gap tripwire: a native with no shadow is counted; the same method not marked native is not.
    MethodHandles.Lookup in = MethodHandles.privateLookupIn(Target.class, MethodHandles.lookup());
    MethodType natType = MethodType.methodType(String.class, Target.class, int.class);
    MethodHandle natOriginal = in.findVirtual(Target.class, "nat", MethodType.methodType(String.class, int.class));
    CallSite nat = InvokeDynamicSupport.bootstrap(in, "nat", natType, natOriginal, 1);
    CallSite snat = InvokeDynamicSupport.bootstrapStatic(in, "snat", MethodType.methodType(int.class),
        in.findStatic(Target.class, "snat", MethodType.methodType(int.class)), 1);
    CallSite plain = InvokeDynamicSupport.bootstrap(in, "nat", natType, natOriginal, 0);
    Gaps.reset();
    expect("an unshadowed native answers its default body", (String) nat.dynamicInvoker().invokeExact(t, 5) == null, true);
    String ignored = (String) nat.dynamicInvoker().invokeExact(t, 6);
    expect("a static one too", (int) snat.dynamicInvoker().invokeExact(), 0);
    ignored = (String) plain.dynamicInvoker().invokeExact(t, 7);
    String gaps = Gaps.report();
    System.out.println(gaps);
    String cls = Target.class.getName();
    expect("gaps names the instance native, twice", gaps.contains(cls + ".nat(I)Ljava/lang/String;: x2"), true);
    expect("gaps names the static native, once", gaps.contains(cls + ".snat()I: x1"), true);
    expect("most called first", gaps.indexOf(".nat(") < gaps.indexOf(".snat("), true);
    expect("the exit line", String.valueOf(Gaps.exitLine()).startsWith("[apksim] gaps: 2 unshadowed framework natives called: "), true);
    String cut = " x2, ... (apksim gaps)", whole = ".snat x1 (apksim gaps)";
    expect("cut short past its limit", Gaps.exitLine(1).endsWith(cut), true);
    for (int i = 0; i < 8; i++) {  // ten in all
      MethodHandle h = Gaps.count(Target.class, "more" + i, MethodType.methodType(void.class), true, MethodHandles.empty(MethodType.methodType(void.class)));
      h.invokeExact();
      h.invokeExact();
    }
    expect("eight by default", Gaps.exitLine().endsWith(cut), true);
    System.setProperty("apksim.gapsAtExit", "true");
    expect("and every one with apksim.gapsAtExit", Gaps.exitLine().endsWith(whole), true);
    System.clearProperty("apksim.gapsAtExit");
    // A native in the baseline gets no counter at all: its handle comes back as it went in.
    MethodHandle plainNative = MethodHandles.constant(boolean.class, false).asType(MethodType.methodType(boolean.class))
        ;
    MethodHandle traceHandle = MethodHandles.dropArguments(plainNative, 0, long.class);
    MethodType traceType = MethodType.methodType(boolean.class, long.class);
    expect("baseline file is read", Gaps.baseline().contains("android.os.Trace.nativeIsTagEnabled(J)Z"), true);
    expect("a baseline native is bound uncounted",
        Gaps.count(Class.forName("android.os.Trace", false, CallSiteCheck.class.getClassLoader()), "nativeIsTagEnabled",
            traceType, true, traceHandle) == traceHandle, true);
    expect("and a non-baseline one is wrapped", Gaps.count(Target.class, "other", traceType, true, traceHandle) != traceHandle, true);
    Gaps.reset();
    expect("reset forgets the counts", Gaps.report().startsWith("no unshadowed"), true);

    // The service report (E3): a call on a framework service manager is counted by who answered it (a shadow, the
    // framework's own code, an unshadowed native) and by whether the answer looks like a default (null/false/0/empty).
    expect("the report is off until asked", ServiceReport.report(false).contains("off"), true);
    ServiceReport.watch(FakeManager.class.getName());
    CallSite early = managerSite("fw", boolean.class, 0);  // bound while the report is off
    ServiceReport.setOn(true);
    ServiceReport.reset();
    CallSite stand = managerSite("stand", String.class, 0);
    CallSite value = managerSite("value", String.class, 0);
    CallSite fw = managerSite("fw", boolean.class, 0);
    CallSite lst = managerSite("lst", java.util.List.class, 0);
    CallSite mnat = managerSite("nat", int.class, 1);
    FakeManager fm = new FakeManager();
    Object seen = null;
    for (int i = 0; i < 2; i++) seen = (String) stand.dynamicInvoker().invokeExact(fm);
    String v = (String) value.dynamicInvoker().invokeExact(fm);
    boolean f = (boolean) fw.dynamicInvoker().invokeExact(fm);
    boolean fEarly = (boolean) early.dynamicInvoker().invokeExact(fm);
    java.util.List<?> l = (java.util.List<?>) lst.dynamicInvoker().invokeExact(fm);
    int n = (int) mnat.dynamicInvoker().invokeExact(fm);
    expect("the answers pass through unchanged", seen == null && "stand-in-value".equals(v) && !f && !fEarly && l.isEmpty() && n == 0, true);
    String fmName = FakeManager.class.getName();
    String svc = ServiceReport.report(false);
    System.out.println(svc);
    expect("the header counts methods and default answers", svc.startsWith("services: 5 methods called, 4 with a default answer"), true);
    expect("a shadow's null is a stand-in's default", svc.contains("stand()Ljava/lang/String;: x2, 2 default (stand-in)"), true);
    expect("the framework's own code is named", svc.contains("fw()Z: x2, 2 default (framework)"), true);
    expect("an empty collection is a default", svc.contains("lst()Ljava/util/List;: x1, 1 default (framework)"), true);
    expect("an unshadowed native is one by construction", svc.contains("nat()I: x1, 1 default (native, no stand-in)"), true);
    expect("an answer with a value is left out of the short list", svc.contains("value()"), false);
    expect("and in the long one", ServiceReport.report(true).contains("value()Ljava/lang/String;: x1 (stand-in)"), true);
    expect("grouped by the manager", svc.contains(fmName + "\n"), true);
    expect("an empty string, map, array and char 0 are defaults",
        ServiceReport.isDefault("") && ServiceReport.isDefault(java.util.Map.of()) && ServiceReport.isDefault(new int[0])
            && ServiceReport.isDefault('\0') && !ServiceReport.isDefault("x") && !ServiceReport.isDefault(1), true);
    ServiceReport.setOn(false);
    ServiceReport.reset();
    expect("off again", ServiceReport.report(true).contains("off"), true);

    // A plugin's calls= (PluginCalls): told before the method runs, and still told once the site is bound anew.
    List<String> heard = new java.util.ArrayList<>();
    PluginCalls.add("listener", List.of(Target.class.getName() + ".hello", Target.class.getName() + ".hello", Target.class.getName() + ".nat"));
    CallSite watched = instanceSite(Target.class);
    CallSite unnamed = instanceSite(Other.class);
    CallSite withArgument = InvokeDynamicSupport.bootstrap(in, "nat", natType, natOriginal, 0);
    PluginCalls.starting();
    expect("a call from before the plugins are there", (String) watched.dynamicInvoker().invokeExact(t), "A-hello");
    PluginCalls.add("listener", (className, method, with, at) -> {
      heard.add(className.substring(className.lastIndexOf('$') + 1) + "." + method + java.util.Arrays.toString(with));
      java.util.Arrays.fill(with, null);
      if (method.equals("nat")) throw new IllegalStateException("the plugin's own trouble");
    });
    PluginCalls.installed();
    expect("is told once they are", heard, List.of("Target.hello[]"));
    handler.config = "B";
    invalidator.invalidateClasses(List.of(Target.class.getName()));
    expect("a method that a plugin named, bound anew", (String) watched.dynamicInvoker().invokeExact(t), "B-hello");
    expect("one that nobody named", (String) unnamed.dynamicInvoker().invokeExact(o), "A-other");
    expect("one whose listener throws", (String) withArgument.dynamicInvoker().invokeExact(t, 5) == null, true);
    expect("each told once, with its arguments", heard, List.of("Target.hello[]", "Target.hello[]", "Target.nat[5]"));
    PluginCalls.clear();
    ignored = (String) watched.dynamicInvoker().invokeExact(t);
    expect("and nobody between two tests", heard.size(), 3);

    System.out.println(failures == 0 ? "call sites: all checks pass" : "call sites: " + failures + " failed");
    System.exit(failures == 0 ? 0 : 1);
  }
}
