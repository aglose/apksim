package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Questions about the device and the app's place on it whose answer needs a look at the engine, but no state of their own. */
final class DeviceFacts {
  private static final String TRANSITIONS = "Landroid/transition/TransitionManager;",
      CALLER = "Landroid/app/ComponentCaller;", LIST = "Ljava/util/List;", CAPTIONS = "Landroid/view/accessibility/CaptioningManager$CaptionStyle;";
  private DeviceFacts() {}

  private static final java.util.Set<String> ASKED = java.util.Set.of("Landroid/content/Context;", "Landroid/app/Activity;", "Landroid/content/pm/LauncherApps;", "Landroid/os/UserManager;",
      "Landroid/content/pm/ConfigurationInfo;", "Landroid/view/autofill/AutofillManager;", "Landroid/view/Display;", "Landroid/view/accessibility/CaptioningManager;", CAPTIONS);

  static boolean handles(String type) { return ASKED.contains(type); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(CAPTIONS)) return method.startsWith("has") ? 1 : method.equals("getTypeface()Landroid/graphics/Typeface;") ? null : Platform.MISSING;
    if (method.equals("getUserStyle()" + CAPTIONS)) return Beans.make(vm, CAPTIONS);
    Screen screen = self == null ? null : Launches.screen(self);
    switch (method) {
      case "getParams()Landroid/content/ContextParams;" -> { return vm.call(vm.construct("Landroid/content/ContextParams$Builder;"), "build", "()Landroid/content/ContextParams;"); }
      case "getUpdateableFlags()Landroid/content/Context$BindServiceFlags;" -> {
        return vm.callStatic("Landroid/content/Context$BindServiceFlags;", "of", "(J)Landroid/content/Context$BindServiceFlags;", 0L);
      }
      case "getProfiles()" + LIST, "getUserProfiles()" + LIST -> { return new ArrayList<>(List.of(vm.framework.context.instance(Processes.USER))); }
      case "getGlEsVersion()Ljava/lang/String;" -> { int gl = (int) Beans.value(self, "reqGlEsVersion", "I"); return (gl >> 16 & 0xffff) + "." + (gl & 0xffff); }
      case "getNextAutofillId()Landroid/view/autofill/AutofillId;" -> {
        if (vm.framework.stack.isEmpty()) return null; // no activity autofill client
        return vm.call(vm.construct("Landroid/view/View;", "(Landroid/content/Context;)V", vm.framework.app), "getAutofillId", "()Landroid/view/autofill/AutofillId;");
      }
      case "getShape()Landroid/view/DisplayShape;" -> { return shape(vm); }
    }
    if (screen == null || !owner.equals("Landroid/app/Activity;")) return Platform.MISSING;
    switch (method) {
      case "getInitialCaller()" + CALLER, "getCaller()" + CALLER -> { return vm.framework.context.instance(CALLER); }
      case "getCurrentCaller()" + CALLER ->
          throw new Vm.Thrown(new IllegalStateException("The caller is null because #getCurrentCaller should be called within #onNewIntent or #onActivityResult methods"));
      case "getContentTransitionManager()" + TRANSITIONS -> { return screen.window.getTransitionManager(); }
      case "setContentTransitionManager(" + TRANSITIONS + ")V" -> { screen.window.setTransitionManager((Obj) a[0]); return null; }
      case "shouldDockBigOverlays()Z" -> { return screen.dockOverlays ? 1 : 0; }
      case "setShouldDockBigOverlays(Z)V" -> { screen.dockOverlays = (int) a[0] != 0; return null; }
    }
    return Platform.MISSING;
  }

  static Object shape(Vm vm) { return vm.construct("Landroid/view/DisplayShape;", "(II)V", vm.framework.width, vm.framework.height); }

  /** Counters of Debug. What Android no longer counts has been 0 there for years, and binder calls to other processes do not exist here. */
  static Object debug(String method) {
    if (method.endsWith("()I")) {
      if (method.equals("getLoadedClassCount()I")) return java.lang.management.ManagementFactory.getClassLoadingMXBean().getLoadedClassCount();
      if (method.equals("getBinderReceivedTransactions()I") || method.equals("getBinderSentTransactions()I")) return -1;
      if (method.equals("getBinderLocalObjectCount()I")) return Math.max(1, Answers.serviceCount() / 4);
      if (method.equals("getBinderProxyObjectCount()I")) return Answers.serviceCount();
      if (method.equals("getBinderDeathObjectCount()I")) return 1;
      if (method.matches("get(GlobalClassInit(Count|Time)|(Global|Thread)External(Alloc|Freed)(Count|Size)|(Global|Thread)GcInvocationCount)\\(\\)I")) return 0;
      return Platform.MISSING;
    }
    long count = 0, time = 0;
    for (var gc : java.lang.management.ManagementFactory.getGarbageCollectorMXBeans()) { count += Math.max(0, gc.getCollectionCount()); time += Math.max(0, gc.getCollectionTime()); }
    Runtime heap = Runtime.getRuntime();
    Map<String, String> all = new LinkedHashMap<>();
    all.put("art.gc.gc-count", Long.toString(count));
    all.put("art.gc.gc-time", Long.toString(time));
    all.put("art.gc.bytes-allocated", Long.toString(heap.totalMemory() - heap.freeMemory()));
    all.put("art.gc.bytes-freed", "0");
    all.put("art.gc.blocking-gc-count", Long.toString(count));
    all.put("art.gc.blocking-gc-time", Long.toString(time));
    all.put("art.gc.gc-count-rate-histogram", "");
    all.put("art.gc.blocking-gc-count-rate-histogram", "");
    return all;
  }
}
