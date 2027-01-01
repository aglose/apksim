package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.TimeUnit;

/** Test-only automation. Shell commands have the guest ADB allowlist and no access to a host shell. */
final class UiAutomation implements Dynamic.Target {
  private static final String TYPE = "Landroid/app/UiAutomation;";
  private static final String SERVICE = "Landroid/accessibilityservice/AccessibilityServiceInfo;";
  private static final String EVENT = "Landroid/view/accessibility/AccessibilityEvent;";
  private static final String INFO = AccessNodes.INFO, WINDOW = "Landroid/view/accessibility/AccessibilityWindowInfo;";
  private static final String EXECUTE = "executeAndWaitForEvent(Ljava/lang/Runnable;Landroid/app/UiAutomation$AccessibilityEventFilter;J)" + EVENT;
  // A synchronous command may emit a burst before its caller can start filtering. Never
  // block a publisher on that caller. Keep the ordered prefix and signal any missing tail.
  private static final class EventWait {
    final ArrayBlockingQueue<Obj> events = new ArrayBlockingQueue<>(1024);
    volatile boolean overflow;

    void offer(Vm vm, Obj event) {
      if (!overflow && !events.offer(Beans.copy(vm, event, EVENT))) overflow = true;
    }

    Vm.Thrown failure() {
      return overflow ? new Vm.Thrown(new IllegalStateException("accessibility event queue overflow"))
          : new Vm.Thrown(new java.util.concurrent.TimeoutException("No matching accessibility event"));
    }
  }

  private final List<EventWait> waits = new CopyOnWriteArrayList<>();
  private volatile Object listener;
  private volatile long lastEvent;

  static void publish(Vm vm, Obj event) {
    if (vm.instrumentation == null || vm.instrumentation.automation == null) return;
    UiAutomation automation = vm.instrumentation.automation;
    Object target = automation.listener;
    if (target == null && automation.waits.isEmpty()) return;
    Obj copy = Beans.copy(vm, event, EVENT);
    if (((int) Beans.value(copy, "eventType", "I") & (int) Beans.value(automation.service, "eventTypes", "I")) == 0) return;
    automation.lastEvent = vm.framework.nowNanos();
    if (Beans.value(copy, "source", Framework.VIEW) instanceof Obj obj && obj.data instanceof Widget w) {
      Win win = w.attachedWin();
      if (win != null) Beans.set(copy, "windowId", System.identityHashCode(win));
    }
    for (EventWait wait : automation.waits) wait.offer(vm, copy);
    if (target == null) return;
    Runnable deliver = () -> {
      if (target == automation.listener) vm.call(target, "onAccessibilityEvent", "(" + EVENT + ")V", copy);
    };
    // With no activity there is no subsequent window turn to dispatch the announcement.
    if (vm.threads.isMain() && vm.framework.finished()) deliver.run();
    else vm.framework.loopers.postMain(deliver);
  }

  static void toast(Vm vm, Object text) {
    if (vm.instrumentation == null || vm.instrumentation.automation == null || text == null) return;
    Obj event = Beans.make(vm, EVENT, "eventType", 64, "eventTime", vm.framework.now(),
        "className", "android.widget.Toast", "packageName", vm.framework.context.pkg, "text", new ArrayList<>(List.of(text)));
    publish(vm, event);
  }

  static void publish(Widget view, int type) {
    Vm vm = view.vm;
    if (vm.instrumentation == null || vm.instrumentation.automation == null) return;
    Obj event = Beans.make(vm, EVENT, "eventType", type, "eventTime", vm.framework.now());
    Nodes.event(view, event);
    if (view instanceof Text t && !t.text.isEmpty()) {
      Beans.set(event, "password", t.password ? 1 : 0);
      Beans.set(event, "text", new ArrayList<>(List.of(t.password ? "\u2022".repeat(t.text.length()) : t.shown)));
    }
    publish(vm, event);
  }

  static Object source(Vm vm, Obj event) {
    if (!(Beans.value(event, "source", Framework.VIEW) instanceof Obj obj) || !(obj.data instanceof Widget view)) return null;
    int id = event.fields.containsKey("sourceId") ? (int) Beans.value(event, "sourceId", "I") : -1;
    return InstrumentationApi.main(vm, () -> {
      Win win = view.attachedWin();
      if (win == null || !view.isShown() || System.identityHashCode(win) != (int) Beans.value(event, "windowId", "I")) return null;
      return snapshot(vm, view, id, null, window(vm, win, 0), new java.util.HashSet<>());
    });
  }

  // RecyclerView moves its children, including within one tall row, without changing View.scrollY.
  private record Position(int x, int y, Widget first, int left, int top) {
    static Position of(Widget w) {
      Widget first = w.children.isEmpty() ? null : (Widget) w.children.get(0);
      return new Position(w.extent("computeHorizontalScrollOffset"), w.extent("computeVerticalScrollOffset"),
          first, first == null ? 0 : first.l, first == null ? 0 : first.t);
    }
  }

  private static final class Before {
    private final List<Win> windows;
    private final java.util.Map<Widget, Position> scrolls = new java.util.LinkedHashMap<>();

    Before(Vm vm) {
      windows = reported(vm.framework);
      var views = new ArrayList<Widget>();
      for (Win win : windows) Nodes.visible(win.root, views);
      for (Widget view : views) if (view.scrolls()) scrolls.put(view, Position.of(view));
    }

    void changed(Vm vm) {
      InstrumentationApi.idle(vm);
      List<Win> now = reported(vm.framework);
      scrolls.forEach((view, before) -> {
        if (!view.attached || !view.isShown() || !now.contains(view.attachedWin())) return;
        Position after = Position.of(view);
        if (before.equals(after)) return;
        Obj event = Beans.make(vm, EVENT, "eventType", 4096, "eventTime", vm.framework.now(),
            "scrollX", after.x, "scrollY", after.y, "scrollDeltaX", after.x - before.x, "scrollDeltaY", after.y - before.y,
            "maxScrollX", Math.max(0, view.extent("computeHorizontalScrollRange") - view.extent("computeHorizontalScrollExtent")),
            "maxScrollY", Math.max(0, view.extent("computeVerticalScrollRange") - view.extent("computeVerticalScrollExtent")));
        vm.call(view.peer, "onInitializeAccessibilityEvent", "(" + EVENT + ")V", event);
        Beans.set(event, "source", view.peer);
        publish(vm, event);
      });
      if (!windows.equals(now)) {
        for (int type : new int[]{32, 2048, 4194304})
          publish(vm, Beans.make(vm, EVENT, "eventType", type, "eventTime", vm.framework.now(), "packageName", vm.framework.context.pkg));
      }
    }
  }

  // The action and filter belong to the calling test thread. Only view access goes to the main looper.
  private Obj execute(Vm vm, Object command, Object filter, long timeout) {
    Before before = (Before) InstrumentationApi.main(vm, () -> new Before(vm));
    EventWait wait = new EventWait();
    waits.add(wait);
    try {
      vm.call(command, "run", "()V");
      InstrumentationApi.main(vm, () -> { before.changed(vm); return null; });
      long start = System.nanoTime(), budget = TimeUnit.MILLISECONDS.toNanos(Math.max(0, timeout));
      for (;;) {
        if (wait.overflow && wait.events.isEmpty()) throw wait.failure();
        Obj event = wait.events.poll(budget - (System.nanoTime() - start), TimeUnit.NANOSECONDS);
        if (event == null) throw wait.failure();
        if ((int) vm.call(filter, "accept", "(" + EVENT + ")Z", event) != 0) return event;
        if (System.nanoTime() - start >= budget) throw wait.failure();
      }
    } catch (InterruptedException interrupted) {
      Thread.currentThread().interrupt();
      throw new Vm.Thrown(interrupted);
    } finally { waits.remove(wait); }
  }

  private interface Snapshot extends Dynamic.Target, Vm.Data {
    List<Obj> children();
  }

  // A provider can retain descendants of a partially visible scroll row for accessibility
  // traversal. A clickable sibling drawn over the scroller still obscures descendants that
  // are wholly under it. Keep them queryable, but don't advertise them as visible targets.
  static void virtualVisibility(List<Obj> siblings) {
    for (Obj list : siblings) {
      if ((int) Beans.value(list, "scrollable", "Z") == 0 || !(list.fields.get("drawingOrder") instanceof Integer order)
          || !(list.fields.get("BoundsInScreen") instanceof Rectangle frame)) continue;
      for (Obj overlay : siblings) {
        if (overlay.fields != null && overlay.fields.get("drawingOrder") instanceof Integer above && above > order
            && (int) Beans.value(overlay, "visibleToUser", "Z") != 0 && (int) Beans.value(overlay, "clickable", "Z") != 0
            && overlay.fields.get("BoundsInScreen") instanceof Rectangle bounds && frame.intersects(bounds))
          obscure(list, bounds);
      }
    }
  }

  private static void obscure(Obj node, Rectangle bounds) {
    if (node.fields != null && node.fields.get("BoundsInScreen") instanceof Rectangle frame) {
      if (!bounds.intersects(frame)) return;
      if (bounds.contains(frame)) Beans.set(node, "visibleToUser", 0);
    }
    if (node.data instanceof Snapshot snapshot) for (Obj child : snapshot.children()) obscure(child, bounds);
  }

  private static boolean hasText(Obj node, String text) {
    for (String field : List.of("text", "contentDescription")) {
      Object value = Beans.value(node, field, "Ljava/lang/CharSequence;");
      if (value != null && Framework.text(value).toLowerCase(java.util.Locale.ROOT).contains(text)) return true;
    }
    return false;
  }

  private static void find(Obj node, java.util.function.Predicate<Obj> matches, List<Obj> hits) {
    if (matches.test(node)) hits.add(node);
    if (node.data instanceof Snapshot snapshot) for (Obj child : snapshot.children()) find(child, matches, hits);
  }

  /** Each service query sees the actual view tree including nodes from virtual providers. */
  private record NodeKey(Widget view, int id) {}
  private static Obj snapshot(Vm vm, Widget view, int id, Obj parent, Obj window, java.util.Set<NodeKey> seen) {
    if (!seen.add(new NodeKey(view, id))) return null;
    Object provider = AccessNodes.provider(vm, view.peer, view.accessibilityDelegate);
    Obj info = provider == null ? Nodes.create(view) : (Obj) vm.call(provider, "createAccessibilityNodeInfo", "(I)" + INFO, id);
    if (info == null) return null;
    // The service keeps clipped nodes for direct queries. WebView marks elements it can scroll into view.
    Rectangle bounds = AccessNodes.screenBounds(info);
    if (!bounds.intersects(0, 0, vm.framework.width, vm.framework.height)) {
      // A provider may reuse this node when its bounds change on a later frame.
      if (provider != null) info = Beans.copy(vm, info, INFO);
      Beans.set(info, "BoundsInScreen", bounds);
      if (!AccessNodes.offscreen(vm, info)) Beans.set(info, "visibleToUser", 0);
    }
    var children = new java.util.ArrayList<Obj>();
    if (provider == null) {
      Beans.set(info, "importantForAccessibility", view.isImportantForAccessibility() ? 1 : 0);
      for (View child : view.children) if (child.visibility == 0 && child instanceof Widget w) {
        Obj found = snapshot(vm, w, -1, info, window, seen);
        if (found != null) children.add(found);
      }
    } else for (Object child : new java.util.ArrayList<>(AccessNodes.children(info))) {
      Widget w = child instanceof Obj obj && obj.data instanceof Widget other ? other : view;
      Obj found = snapshot(vm, w, child instanceof Integer number ? number : -1, info, window, seen);
      if (found != null) children.add(found);
    }
    if (provider != null && children.size() > 1) virtualVisibility(children);
    class ServiceNode implements Snapshot {
      public List<Obj> children() { return children; }
      final NodeKey identity = new NodeKey(view, id);
      @Override public boolean equals(Object other) { return other instanceof ServiceNode node && node.identity.equals(identity); }
      @Override public int hashCode() { return identity.hashCode(); }
      public boolean matches(String key) {
        return key.startsWith("getChild(") || key.startsWith("getParent(") || key.equals("getChildCount()I")
            || key.equals("findAccessibilityNodeInfosByText(Ljava/lang/String;)Ljava/util/List;")
            || key.equals("findAccessibilityNodeInfosByViewId(Ljava/lang/String;)Ljava/util/List;")
            || key.equals("performAction(I)Z") || key.equals("performAction(ILandroid/os/Bundle;)Z")
            || key.equals("getWindow()" + WINDOW) || key.equals("getWindowId()I") || key.equals("refresh()Z");
      }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("findAccessibilityNodeInfosBy")) {
          List<Obj> hits = new ArrayList<>();
          if (words[1] instanceof String query && !query.isEmpty()) {
            if (key.startsWith("findAccessibilityNodeInfosByViewId("))
              find((Obj) words[0], node -> query.equals(Beans.value(node, "viewIdResourceName", "Ljava/lang/String;")), hits);
            else {
              String text = query.toLowerCase(java.util.Locale.ROOT);
              find((Obj) words[0], node -> hasText(node, text), hits);
            }
          }
          return hits;
        }
        if (key.startsWith("performAction(")) return InstrumentationApi.main(guest, () -> {
          if (!view.attached || !view.isShown()) return 0;
          Object args = words.length > 2 ? words[2] : null;
          if (provider != null) return guest.call(provider, "performAction", "(IILandroid/os/Bundle;)Z", id, words[1], args);
          return guest.call(view.peer, "performAccessibilityAction", "(ILandroid/os/Bundle;)Z", words[1], args);
        });
        if (key.startsWith("getChild(")) {
          int index = (int) words[1];
          return index >= 0 && index < children.size() ? children.get(index) : null;
        }
        if (key.startsWith("getParent(")) return parent;
        if (key.startsWith("getWindowId(")) return Beans.value(window, "id", "I");
        if (key.startsWith("getWindow(")) return window;
        if (key.equals("refresh()Z")) return InstrumentationApi.main(guest, () -> {
          if (!view.attached || !view.isShown()) return 0;
          Obj fresh = snapshot(guest, view, id, parent, window, new java.util.HashSet<>());
          if (fresh == null) return 0;
          Obj current = (Obj) words[0];
          current.fields = fresh.fields;
          current.data = fresh.data;
          return 1;
        });
        return children.size();
      }
    }
    info.data = new ServiceNode();
    return info;
  }

  // A modal window takes touches over the whole display. A non-modal one only covers its frame.
  private static List<Win> reported(Framework app) {
    List<Win> shown = app.windows.shown();
    List<Win> result = new ArrayList<>();
    Win focused = app.windows.top();
    var available = new java.awt.geom.Area(new java.awt.Rectangle(app.width, app.height));
    for (int i = shown.size() - 1; i >= 0; i--) {
      Win win = shown.get(i);
      if (!win.owner.started || !win.root.isShown()) continue;
      var bounds = new java.awt.Rectangle(win.x, win.y, win.width, win.height);
      // WindowManager uses Region.quickReject, which compares bounding boxes even for a region with holes.
      if (win != focused && ((win.params.flags & 16) != 0 || !available.getBounds().intersects(bounds))) continue;
      result.add(win);
      if ((win.params.flags & (8 | 32)) == 0) available.reset();
      else available.subtract(new java.awt.geom.Area(bounds));
      if (available.isEmpty() && result.contains(focused)) break;
    }
    return result;
  }

  private static Obj window(Vm vm, Win win, int layer) {
    Obj window = Beans.make(vm, WINDOW, "id", System.identityHashCode(win), "displayId", 0, "layer", layer,
        "type", 1, "focused", win.focused ? 1 : 0, "active", vm.framework.windows.top() == win ? 1 : 0);
    window.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("getRoot(") || key.equals("getBoundsInScreen(Landroid/graphics/Rect;)V") || key.equals("recycle()V"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("getBoundsInScreen(")) {
          vm.call(words[1], "set", "(IIII)V", win.x, win.y, win.x + win.width, win.y + win.height);
          return null;
        }
        if (key.equals("recycle()V")) return null; // no object pool
        return InstrumentationApi.main(guest, () -> win.removed ? null : snapshot(guest, win.root, -1, null, window, new java.util.HashSet<>()));
      }
    };
    return window;
  }

  private volatile Obj service;
  private final Obj peer = new Obj(TYPE);

  private UiAutomation(Vm vm) {
    peer.data = this;
    service = Beans.make(vm, SERVICE, "eventTypes", -1, "feedbackType", 16, "flags", 0x12, "notificationTimeout", 0L);
  }
  static Obj of(Vm vm) {
    return (Obj) InstrumentationApi.main(vm, () -> {
      if (vm.instrumentation.automation == null) vm.instrumentation.automation = new UiAutomation(vm);
      LateTrees.of(vm).enable(vm);
      return vm.instrumentation.automation.peer;
    });
  }

  @Override public boolean matches(String method) {
    return switch (method) {
      case EXECUTE, "takeScreenshot()Landroid/graphics/Bitmap;", "setOnAccessibilityEventListener(Landroid/app/UiAutomation$OnAccessibilityEventListener;)V",
          "setRotation(I)Z", "getWindows()Ljava/util/List;", "getWindowsOnAllDisplays()Landroid/util/SparseArray;", "waitForIdle(JJ)V", "getServiceInfo()" + SERVICE, "setServiceInfo(" + SERVICE + ")V",
          "executeShellCommand(Ljava/lang/String;)Landroid/os/ParcelFileDescriptor;",
          "injectInputEvent(Landroid/view/InputEvent;Z)Z", "injectInputEvent(Landroid/view/InputEvent;ZZ)Z",
          "grantRuntimePermission(Ljava/lang/String;Ljava/lang/String;)V",
          "revokeRuntimePermission(Ljava/lang/String;Ljava/lang/String;)V",
          "getRootInActiveWindow()Landroid/view/accessibility/AccessibilityNodeInfo;" -> true;
      default -> false;
    };
  }

  @Override public Object call(Vm vm, String key, Object[] words) {
    if (key.equals(EXECUTE)) return execute(vm, words[1], words[2], (long) words[3]);
    if (key.equals("waitForIdle(JJ)V")) {
      long start = vm.framework.nowNanos(), quiet = (long) words[1], limit = (long) words[3];
      // The clock of a test run skips quiet time. The app's workers get some of it for real, after each event again.
      long seen = lastEvent, real = System.nanoTime();
      while ((vm.framework.nowNanos() - lastEvent) / 1_000_000L < quiet) {
        if ((vm.framework.nowNanos() - start) / 1_000_000L >= limit) throw new Vm.Thrown(new java.util.concurrent.TimeoutException());
        if (lastEvent != seen) { seen = lastEvent; real = System.nanoTime(); }
        try { if (System.nanoTime() - real < 50_000_000L) Thread.sleep(5); else vm.framework.sleep(5); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new Vm.Thrown(e); }
      }
    }
    boolean callerOffMain = !vm.threads.isMain();
    return InstrumentationApi.main(vm, () -> {
      if (key.equals("takeScreenshot()Landroid/graphics/Bitmap;")) {
        // Transfer ownership to the guest. Returning this frame to Scratch could change a saved screenshot.
        for (Win win : vm.framework.windows.shown()) if ((win.params.flags & 0x2000) != 0) return null; // FLAG_SECURE
        return Bitmaps.peer(vm, vm.framework.render());
      }
      if (key.equals("waitForIdle(JJ)V")) {
        // A fragment committed since the last frame may still have zero-sized, invisible nodes.
        InstrumentationApi.idle(vm);
        if (vm.framework.dirty && !vm.framework.finished()) vm.framework.idleTurn(true);
        return null;
      }
      if (key.startsWith("setOnAccessibilityEventListener")) { listener = words[1]; return null; }
      if (key.equals("setRotation(I)Z")) {
        int to = (int) words[1];
        if (to < -2 || to > 3) throw new Vm.Thrown(new IllegalArgumentException("rotation"));
        // -2 unfreezes, -1 freezes at the current angle. The simulated phone has no
        // automatic orientation sensor, so both leave the current rotation unchanged.
        if (to >= 0) {
          int turns = (to - vm.framework.rotation + 4) % 4;
          for (int i = 0; i < (turns == 3 ? 1 : turns); i++) {
            String result = DisplayControls.command(vm.framework, "rotate", turns == 3 ? "left" : "right");
            if (!result.equals("ok")) return 0;
          }
          InstrumentationApi.idle(vm);
        }
        return 1;
      }
      if (key.startsWith("getWindows")) {
        var result = new java.util.ArrayList<Obj>();
        var shown = reported(vm.framework);
        for (Win win : shown) result.add(window(vm, win, shown.size() - 1 - result.size()));
        if (key.startsWith("getWindowsOnAllDisplays")) {
          Obj array = vm.construct("Landroid/util/SparseArray;");
          vm.call(array, "put", "(ILjava/lang/Object;)V", 0, result);
          return array;
        }
        return result;
      }
      if (key.startsWith("getServiceInfo")) return Beans.copy(vm, service, SERVICE);
      if (key.startsWith("setServiceInfo")) {
        service = Beans.copy(vm, (Obj) words[1], SERVICE);
        return null;
      }
      if (key.startsWith("executeShellCommand")) {
        try {
          String cmd = (String) words[1];
          boolean sync = callerOffMain && cmd != null
              && (cmd.contains("apksim network") || cmd.contains("svc wifi") || cmd.contains("svc data")
                  || cmd.contains("cmd wifi") || cmd.contains("cmd phone") || cmd.contains("apksim settle"));
          if (sync) InstrumentationApi.idle(vm);
          byte[] data;
          try { data = new AdbShell(vm, null).run(cmd); }
          catch (AdbTools.Exit e) { // a caller has no exit status to read, only what was printed
            if (e.out == null) throw e;
            data = e.out.getBytes(java.nio.charset.StandardCharsets.UTF_8);
          }
          if (sync) InstrumentationApi.idle(vm);
          return Descriptors.output(vm, data);
        } catch (IOException e) { throw new Vm.Thrown(e); }
      }
      if (key.startsWith("injectInputEvent")) {
        // Both overloads dispatch the real event. Sync drains pending input work even if
        // waitForAnimations is false. There is no separate window animation controller.
        boolean delivered = TestInput.inject(vm.framework, (Obj) words[1], false);
        if (delivered) lastEvent = vm.framework.nowNanos();
        if ((int) words[2] != 0) InstrumentationApi.idle(vm);
        return delivered ? 1 : 0;
      }
      if (key.startsWith("getRootInActiveWindow")) {
        Win top = vm.framework.windows.top();
        return top == null || !top.owner.started || !top.root.isShown() ? null : snapshot(vm, top.root, -1, null, window(vm, top, 0), new java.util.HashSet<>());
      }
      if (!vm.framework.context.pkg.equals(words[1]))
        throw new Vm.Thrown(new IllegalArgumentException("unknown package " + words[1]));
      vm.framework.context.permissions.automate((String) words[2], key.startsWith("grant"));
      return null;
    });
  }
}
