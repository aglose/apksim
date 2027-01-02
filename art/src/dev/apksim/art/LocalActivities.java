package dev.apksim.art;

import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.*;

/** LocalActivityManager. Each child has its own decor embedded in the parent's window, outside the task stack. */
final class LocalActivities implements Hosts.Peer {
  private final Vm vm;
  private final Map<String, Screen> children = new LinkedHashMap<>();
  private final Extras states = new Extras();
  private Obj parent;
  private String current;
  private boolean single, created, resumed;

  LocalActivities(Vm vm, Obj peer) { this.vm = vm; }

  void init(Obj activity, boolean single) { parent = activity; this.single = single; }
  Obj getActivity(String id) { return children.containsKey(id) ? children.get(id).activity : null; }
  Obj getCurrentActivity() { return getActivity(current); }
  String getCurrentId() { return current; }

  void dispatchCreate(Obj saved) {
    created = true;
    if (saved != null) states.values.putAll(Extras.values(saved));
  }

  Obj startActivity(String id, Obj intent) {
    if (!created) throw new Vm.Thrown(new IllegalStateException("dispatchCreate must precede startActivity"));
    var found = Packages.resolve(vm, intent, Kind.ACTIVITY, Intents.of(intent).component == null ? 0x10000 : 0);
    if (found.isEmpty()) throw Platform.error(vm, "Landroid/content/ActivityNotFoundException;", "no activity for " + Intents.of(intent));
    var info = found.get(0).info();
    if (single && current != null && !current.equals(id)) vm.framework.pause(children.get(current));
    Screen child = children.get(id);
    if (child != null && (!child.info.name().equals(info.name()) || !Intents.of(child.intent).filter().equals(Intents.of(intent).filter()))) {
      destroyActivity(id, true);
      child = null;
    }
    if (child == null) {
      Obj activity = Factory.make(vm, Kind.ACTIVITY, info.target() == null ? info.name() : info.target(), intent);
      child = new Screen(vm.framework, activity, intent);
      child.task = ((Screen) parent.data).task;
      child.border = ((Screen) parent.data).border;
      child.info = info;
      child.parent = (Screen) parent.data;
      children.put(id, child);
      Obj saved = (Obj) states.values.remove(id);
      vm.call(activity, "attachBaseContext", "(Landroid/content/Context;)V", vm.allocate("Landroid/content/Context;"));
      child.lifecycle.run("Create", saved);
      child.lifecycle.run("Start", null);
      child.started = true;
      if (saved != null) vm.call(activity, "onRestoreInstanceState", "(Landroid/os/Bundle;)V", saved);
      vm.call(activity, "onPostCreate", "(Landroid/os/Bundle;)V", saved);
    }
    if (single) current = id;
    if (resumed) resume(child);
    return child.window.peer;
  }

  private void resume(Screen child) {
    if (child.resumed || child.finishing) return;
    // Framework.resume would put the decor in a separate top-level window.
    if (!child.started) {
      vm.call(child.activity, "onRestart", "()V");
      child.lifecycle.run("Start", null);
      child.started = true;
    }
    child.lifecycle.run("Resume", null);
    vm.call(child.activity, "onPostResume", "()V");
    child.resumed = true;
  }

  void dispatchResume() {
    resumed = true;
    if (!single) children.values().forEach(this::resume);
    else if (current != null) resume(children.get(current));
  }

  void dispatchPause(boolean finishing) {
    resumed = false;
    for (Screen child : children.values()) {
      child.finishing |= finishing;
      vm.framework.pause(child);
    }
  }

  void dispatchStop() { children.values().forEach(vm.framework::stop); }

  Obj saveInstanceState() {
    Extras result = states.copy();
    children.forEach((id, child) -> {
      Obj saved = vm.construct(Extras.BUNDLE);
      child.lifecycle.run("SaveInstanceState", saved);
      result.values.put(id, saved);
    });
    return result.values.isEmpty() ? null : Extras.peer(result);
  }

  Obj destroyActivity(String id, boolean finish) {
    if (finish) states.values.remove(id);
    Screen child = children.remove(id);
    if (child == null) return null;
    if (Objects.equals(id, current)) current = null;
    child.finishing |= finish;
    vm.framework.pause(child);
    vm.framework.stop(child);
    if (!finish && child.saved != null) states.values.put(id, child.saved);
    child.lifecycle.run("Destroy", null);
    child.childDestroyed = true;
    child.closeWindows();
    return child.window.peer;
  }

  void removeAllActivities() { dispatchDestroy(true); }
  void dispatchDestroy(boolean finishing) {
    for (String id : List.copyOf(children.keySet())) destroyActivity(id, finishing);
  }
}
