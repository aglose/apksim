package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** Lifecycle observers and the activity's own calls, with its fragments (art/kit, android.app.Fragments) told in between. */
final class Lifecycle {
  static final String FRAGMENTS = "Landroid/app/Fragments;";
  private static final String B = "Landroid/os/Bundle;", MENU = "Landroid/view/Menu;", INFLATER = "Landroid/view/MenuInflater;", ITEM = "Landroid/view/MenuItem;";
  private final List<Object> applicationCallbacks;
  final List<Object> callbacks = new ArrayList<>();
  private final Obj activity;
  private final Vm vm;
  private Obj manager; // the fragments, from the first use on
  private int state;
  boolean destroyed; // as Activity.mDestroyed: from just before onDestroy
  Object kept; // the fragments and loaders that the activity before this one kept

  Lifecycle(Vm vm, Obj activity, List<Object> applicationCallbacks) {
    this.vm = vm;
    this.activity = activity;
    this.applicationCallbacks = applicationCallbacks;
  }

  private void dispatch(List<Object> list, String name, String signature, Object[] args, boolean reverse) {
    if (list.isEmpty()) return;
    Object[] copy = list.toArray();
    for (int i = 0; i < copy.length; i++) {
      Object observer = copy[reverse ? copy.length - 1 - i : i];
      // The extra pre/post methods are interface defaults since API 29.
      if (vm.hasMethod(observer, name, signature)) vm.call(observer, name, signature, args);
    }
  }

  private void notify(String suffix, Obj state, boolean reverse) {
    if (applicationCallbacks.isEmpty() && callbacks.isEmpty()) return;
    boolean bundle = suffix.endsWith("Created") || suffix.endsWith("SaveInstanceState");
    Object[] args = bundle ? new Object[]{activity, state} : new Object[]{activity};
    String signature = bundle ? "(Landroid/app/Activity;Landroid/os/Bundle;)V" : "(Landroid/app/Activity;)V";
    String name = "onActivity" + suffix;
    if (!reverse) dispatch(applicationCallbacks, name, signature, args, false);
    dispatch(callbacks, name, signature, args, reverse);
    if (reverse) dispatch(applicationCallbacks, name, signature, args, false);
  }

  void run(String event, Obj state) {
    String suffix = switch (event) {
      case "Create" -> "Created";
      case "Start" -> "Started";
      case "Resume" -> "Resumed";
      case "Pause" -> "Paused";
      case "Stop" -> "Stopped";
      case "Destroy" -> "Destroyed";
      case "SaveInstanceState" -> event;
      default -> throw new IllegalArgumentException(event);
    };
    boolean leaving = event.equals("Pause") || event.equals("Stop") || event.equals("Destroy");
    if (vm.instrumentation != null && event.equals("Create")) vm.instrumentation.activity(vm, activity, "PRE_ON_CREATE");
    notify("Pre" + suffix, state, leaving);
    if (event.equals("Destroy")) destroyed = true;
    if (leaving) fragments(event, event.equals("Destroy") ? 0 : event.equals("Stop") ? 2 : 3);
    else if (event.equals("Start") && manager != null) vm.call(manager, "executePendingTransactions", "()Z");
    call(event, state);
    notify(suffix, state, leaving);
    if (event.equals("Create")) fragments("Created", 2);
    if (event.equals("Start") || event.equals("Resume")) fragments(event, event.equals("Start") ? 3 : 4);
    notify("Post" + suffix, state, leaving);
    if (vm.instrumentation != null && !event.equals("SaveInstanceState")) vm.instrumentation.activity(vm, activity, suffix);
  }

  /** The activity's own callback. */
  void call(String event, Obj state) {
    boolean bundle = event.endsWith("Create") || event.endsWith("InstanceState");
    Object[] args = bundle ? new Object[] {activity, state} : new Object[] {activity};
    if (vm.instrumentation != null
        && vm.instrumentation.calls(vm, "callActivityOn" + event, bundle ? "(Landroid/app/Activity;Landroid/os/Bundle;)V" : "(Landroid/app/Activity;)V", args)) return;
    if (bundle) vm.call(activity, "on" + event, "(Landroid/os/Bundle;)V", state);
    else vm.call(activity, callback(event), "()V");
  }

  /** The activity's method for Instrumentation.callActivityOn[event]. */
  static String callback(String event) { return event.equals("UserLeaving") ? "onUserLeaveHint" : "on" + event; }

  private void fragments(String event, int now) {
    state = now;
    if (manager != null) vm.call(manager, "event", "(Ljava/lang/String;)V", event);
  }

  Obj manager() {
    if (manager == null) {
      manager = (Obj) vm.construct(FRAGMENTS, "(Landroid/app/Activity;)V", activity);
      if (state > 0) vm.call(manager, "dispatch", "(I)V", state);
    }
    return manager;
  }

  /** Activity.onCreate: what the activity before this one saved and kept. */
  void restore(Obj saved) {
    state = 1;
    boolean any = saved != null && vm.call(saved, "getBundle", "(Ljava/lang/String;)" + B, "android:fragments") != null;
    if (any || kept != null || manager != null) {
      state = 0;
      vm.call(manager(), "restoreFor", "(" + B + "Ljava/lang/Object;)V", saved, kept);
      state = 1;
    }
    kept = null;
  }
  void save(Obj out) { if (manager != null) vm.call(manager, "saveFor", "(" + B + ")V", out); }
  Object keep() { return manager == null ? null : vm.call(manager, "keep", "()Ljava/lang/Object;"); }

  /** Whether a fragment asked for this result and has it now. */
  boolean result(int request, int code, Obj data) {
    return manager != null && (int) vm.call(manager, "result", "(IILandroid/content/Intent;)Z", request, code, data) != 0;
  }
  boolean permitted(int request, String[] names, int[] results) {
    return manager != null && (int) vm.call(manager, "permitted", "(I[Ljava/lang/String;[I)Z", request, names, results) != 0;
  }
  /** Whether Back has a fragment change to undo. */
  boolean backs() { return manager != null && (int) vm.call(manager, "getBackStackEntryCount", "()I") > 0; }
  /** Back undoes the last fragment change that was put on the back stack. */
  boolean back() {
    return manager != null && (int) vm.call(manager, "isStateSaved", "()Z") == 0 && (int) vm.call(manager, "popBackStackImmediate", "()Z") != 0;
  }
  int createMenu(Object menu, Object inflater) { return manager == null ? 0 : (int) vm.call(manager, "createMenu", "(" + MENU + INFLATER + ")Z", menu, inflater); }
  int prepareMenu(Object menu) { return manager == null ? 0 : (int) vm.call(manager, "prepareMenu", "(" + MENU + ")Z", menu); }
  boolean selected(Object item, boolean context) { return manager != null && (int) vm.call(manager, "selected", "(" + ITEM + "Z)Z", item, context ? 1 : 0) != 0; }
  void menuClosed(Object menu) { if (manager != null) vm.call(manager, "menuClosed", "(" + MENU + ")V", menu); }
  void configured(Object config) { if (manager != null) vm.call(manager, "configured", "(Landroid/content/res/Configuration;)V", config); }
  void trimmed(Object level) { if (manager != null) vm.call(manager, "trimmed", "(I)V", level); }
}
