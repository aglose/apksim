package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** What toolkits that bring their own widgets ask of the platform: windows of their own, hover, insets, held keys and keyboards. */
public final class WindowsTest {
  private static final String VIEW = "Landroid/view/View;", PARAMS = "Landroid/view/ViewGroup$LayoutParams;", WINDOWS = "Landroid/view/WindowManager;",
      LAYOUT = "Landroid/view/WindowManager$LayoutParams;", INSETS = "Landroid/view/WindowInsets;";
  private static Vm vm;
  private static Obj activity;

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void refused(String type, Runnable work) {
    try { work.run(); }
    catch (Vm.Thrown e) {
      if (e.toString().contains(type) || e.value.toString().contains(type) || e.value instanceof Obj o && o.type.contains(type)) return;
      throw e;
    }
    throw new AssertionError("expected " + type);
  }

  private static Obj text(String value) {
    Obj view = vm.construct("Landroid/widget/TextView;", "(Landroid/content/Context;)V", activity);
    vm.call(view, "setText", "(Ljava/lang/CharSequence;)V", value);
    return view;
  }

  private static Obj panel(int w, int h, int type, int flags, Object token, int x, int y) {
    Obj p = vm.construct(LAYOUT, "(IIIII)V", w, h, type, flags, -3);
    Lp.Window lp = (Lp.Window) p.data;
    lp.token = token;
    lp.gravity = 51;
    lp.x = x;
    lp.y = y;
    return p;
  }

  private static void frame() { vm.framework.invalidate(); vm.framework.tick(); }
  private static String place(Obj view) { Win w = vm.framework.windows.of(view); return w.x + "," + w.y + " " + w.width + "x" + w.height; }

  private static final String CONTROL = "Landroid/view/AttachedSurfaceControl;";
  private static Object control(Object owner) { return vm.call(owner, "getRootSurfaceControl", "()" + CONTROL); }

  private static void hostedView() {
    String type = SurfaceHosts.TYPE, pkg = SurfaceHosts.PACKAGE, attrs = SurfaceHosts.PARAMS;
    String ctor = "(" + Contexts.TYPE + Configs.DISPLAY + "Landroid/os/IBinder;)V";
    Object display = vm.call(activity, "getDisplay", "()" + Configs.DISPLAY);
    Obj host = vm.construct(type, ctor, activity, display, vm.construct("Landroid/os/Binder;"));
    Obj parent = vm.construct("Landroid/widget/FrameLayout;", "(" + Contexts.TYPE + ")V", activity);
    Obj child = text("hosted");
    vm.call(parent, "addView", "(" + VIEW + "II)V", child, -1, -1);
    Win active = vm.framework.windows.active;
    int windows = vm.framework.windows.all.size();
    vm.call(host, "setView", "(" + VIEW + "II)V", parent, 320, 80);
    Object handle = vm.call(host, "getSurfacePackage", "()" + pkg);
    Obj duplicate = vm.construct(pkg, "(" + pkg + ")V", handle);
    vm.call(handle, "release", "()V");
    frame();
    expect(parent, vm.call(host, "getView", "()" + VIEW));
    expect(1, vm.call(child, "isAttachedToWindow", "()Z"));
    expect(320, vm.call(child, "getWidth", "()I"));
    expect(80, vm.call(child, "getHeight", "()I"));
    expect(windows, vm.framework.windows.all.size());
    expect(active, vm.framework.windows.active);
    expect(null, vm.framework.windows.of(parent));
    Obj params = vm.construct(attrs, "(IIZ)V", 140, 90, 0);
    vm.call(host, "relayout", "(" + attrs + ")V", params);
    frame();
    expect(140, vm.call(child, "getWidth", "()I"));
    expect(90, vm.call(child, "getHeight", "()I"));
    vm.call(child, "setLayoutParams", "(" + PARAMS + ")V", vm.construct("Landroid/widget/FrameLayout$LayoutParams;", "(II)V", 32, 20));
    frame();
    expect(32, vm.call(child, "getWidth", "()I"));
    vm.call(host, "relayout", "(II)V", 200, 200);
    vm.call(host, "release", "()V");
    vm.call(duplicate, "release", "()V");
    frame();
    expect(0, vm.call(child, "isAttachedToWindow", "()Z"));
    expect(null, vm.call(parent, "getParent", "()Landroid/view/ViewParent;"));
    expect(null, vm.call(host, "getView", "()" + VIEW));
  }

  private static void surfaceControl() {
    Obj dialog = vm.construct("Landroid/app/Dialog;", "(Landroid/content/Context;I)V", activity, 16974382);
    Object window = vm.call(dialog, "getWindow", "()Landroid/view/Window;");
    Obj content = text("surface");
    vm.call(dialog, "setContentView", "(" + VIEW + ")V", content);
    expect(null, control(window));
    expect(null, control(content));
    vm.call(dialog, "show", "()V");
    frame();
    Object root = control(window);
    expect(true, vm.isInstance(root, CONTROL));
    expect(root, control(content));
    expect(root, control(vm.call(window, "getDecorView", "()" + VIEW)));
    String input = "()Landroid/window/InputTransferToken;";
    Object token = vm.call(root, "getInputTransferToken", input);
    expect(true, vm.isInstance(token, input.substring(2)));
    expect(token, vm.call(root, "getInputTransferToken", input));

    String type = "Landroid/view/AttachedSurfaceControl$OnBufferTransformHintChangedListener;";
    String argument = "(" + type + ")V";
    List<Integer> changes = new ArrayList<>();
    Obj listener = new Obj(type);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onBufferTransformHintChanged(I)V"); }
      public Object call(Vm vm, String key, Object[] words) { changes.add((int) words[1]); return null; }
    };
    expect(0, vm.call(root, "getBufferTransformHint", "()I"));
    vm.call(root, "addOnBufferTransformHintChangedListener", argument, listener);
    refused("previously registered", () -> vm.call(root, "addOnBufferTransformHintChangedListener", argument, listener));
    for (int turn : new int[]{1, 1, 2, 3}) {
      vm.framework.rotation = turn;
      frame();
    }
    expect(List.of(4, 3, 7), changes);
    expect(7, vm.call(root, "getBufferTransformHint", "()I"));
    vm.call(root, "removeOnBufferTransformHintChangedListener", argument, listener);
    vm.framework.rotation = 0;
    frame();
    expect(List.of(4, 3, 7), changes);

    vm.call(dialog, "dismiss", "()V");
    frame();
    expect(null, control(content));
    expect(null, control(window));
    refused("no input channel", () -> vm.call(root, "getInputTransferToken", input));
    vm.call(dialog, "show", "()V");
    frame();
    expect(true, control(content) != null && control(content) != root);
    vm.call(dialog, "dismiss", "()V");
    frame();
  }

  /** Change a floating window's background and then let it wrap its content again. */
  private static void dialogContent() {
    Obj dialog = vm.construct("Landroid/app/Dialog;", "(Landroid/content/Context;)V", activity);
    Object window = vm.call(dialog, "getWindow", "()Landroid/view/Window;");
    Obj content = text("one line");
    vm.call(dialog, "requestWindowFeature", "(I)Z", 1);
    vm.call(dialog, "setContentView", "(" + VIEW + ")V", content);
    String drawable = "Landroid/graphics/drawable/Drawable;";
    Obj plain = Drawables.vmColor(vm, 0xffffffff);
    Obj inset = vm.construct("Landroid/graphics/drawable/InsetDrawable;", "(" + drawable + "I)V", plain, 12);
    vm.call(window, "setBackgroundDrawable", "(" + drawable + ")V", inset);
    vm.call(window, "setLayout", "(II)V", 320, 240);
    vm.call(dialog, "show", "()V");
    frame();
    Widget child = (Widget) content.data;
    expect(296, child.width);
    expect(216, child.height);
    vm.call(window, "setBackgroundDrawable", "(" + drawable + ")V", Drawables.vmColor(vm, 0xff000000));
    frame();
    expect(320, child.width);
    expect(240, child.height);
    vm.call(window, "setLayout", "(II)V", 320, Lp.WRAP);
    frame();
    expect(true, child.height > 0 && child.height < 240);
    expect(child.height, child.attachedWin().height);
    vm.call(dialog, "dismiss", "()V");
  }

  private static void transformAtLayout() {
    List<Integer> sizes = new ArrayList<>(), layouts = new ArrayList<>();
    Obj peer = vm.allocate(VIEW);
    Widget child = new Widget(vm, peer) {
      private int hint() { return (int) vm.call(control(peer), "getBufferTransformHint", "()I"); }
      @Override void onSizeChanged(int w, int h, int oldW, int oldH) { sizes.add(hint()); }
      @Override void onLayout(boolean changed, int l, int t, int r, int b) { layouts.add(hint()); }
    };
    peer.data = child;
    child.init(activity);
    Screen owner = vm.framework.stack.element();
    Lp.Window params = (Lp.Window) panel(100, 100, 1000, 8, owner.window.win.token(), 0, 0).data;
    Win window = vm.framework.windows.add(child, params, owner);
    vm.framework.rotation = 1;
    frame();
    vm.framework.rotation = 2;
    params.width = 120;
    window.requestLayout();
    frame();
    expect(List.of(4, 3), sizes);
    expect(sizes, layouts);
    vm.framework.windows.remove(window);
    vm.framework.rotation = 0;
    frame();
  }

  private static void windows() {
    Object manager = vm.call(activity, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "window");
    Obj content = text("behind");
    vm.call(activity, "setContentView", "(" + VIEW + ")V", content);
    frame();
    Object token = vm.call(content, "getApplicationWindowToken", "()Landroid/os/IBinder;");
    String add = "(" + VIEW + PARAMS + ")V";

    // A panel counts its position from the window that owns it and stays on the screen.
    Obj floating = text("floating"), at = panel(200, 100, 1000, 8, token, 60, 300);
    vm.call(manager, "addView", add, floating, at);
    frame();
    expect("60,300 200x100", place(floating));
    expect(true, vm.framework.nodes().contains("floating"));
    expect(1, vm.call(floating, "isAttachedToWindow", "()Z"));
    // The touch region is in panel-local coordinates. The view behind accepts touches through holes.
    Object region = vm.construct("Landroid/graphics/Region;", "(IIII)V", 0, 0, 20, 20);
    Object root = control(floating);
    vm.call(root, "setTouchableRegion", "(Landroid/graphics/Region;)V", region);
    vm.call(region, "setEmpty", "()V");
    frame();
    expect(floating, vm.framework.windows.at(69, 309).root.peer);
    expect(control(content), vm.framework.windows.at(99, 309).rootPeer());
    // A non-modal window still watches the first down outside its custom region.
    List<Integer> outside = new ArrayList<>();
    Obj watch = new Obj("Landroid/view/View$OnTouchListener;");
    watch.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onTouch("); }
      public Object call(Vm vm, String key, Object[] words) {
        outside.add((int) vm.call(words[2], "getActionMasked", "()I"));
        return 1;
      }
    };
    vm.call(floating, "setOnTouchListener", "(Landroid/view/View$OnTouchListener;)V", watch);
    ((Lp.Window) at.data).flags |= 0x40000 | 32; // WATCH_OUTSIDE_TOUCH | NOT_TOUCH_MODAL
    vm.call(manager, "updateViewLayout", add, floating, at);
    frame();
    Windows windows = vm.framework.windows;
    for (int x : new int[]{99, 280}) { // in the hole, then beyond the panel bounds
      for (int action : new int[]{0, 2, 1})
        windows.touch(action, 10, 11, new int[]{0}, new float[]{x}, new float[]{309});
    }
    expect(List.of(4, 4), outside);
    windows.hover(99, 309);
    expect(List.of(4, 4), outside);
    vm.call(root, "setTouchableRegion", "(Landroid/graphics/Region;)V", (Object) null);
    frame();
    expect(floating, vm.framework.windows.at(99, 309).root.peer);
    ((Lp.Window) at.data).x = 5000;
    vm.call(manager, "updateViewLayout", add, floating, at);
    frame();
    expect("622,300 200x100", place(floating));
    ((Lp.Window) at.data).flags |= 0x200; // no limits
    vm.call(manager, "updateViewLayout", add, floating, at);
    frame();
    expect("5000,300 200x100", place(floating));

    refused("already been added", () -> vm.call(manager, "addView", add, floating, at));
    // Only the activity's own manager can supply the missing parent window token.
    expect(manager, vm.call(activity, "getWindowManager", "()" + WINDOWS));
    Obj childView = text("child"), childParams = panel(10, 10, 1000, 8, null, 0, 0);
    vm.call(manager, "addView", add, childView, childParams);
    expect(token, ((Lp.Window) childParams.data).token);
    vm.call(manager, "removeViewImmediate", "(" + VIEW + ")V", childView);
    Object global = vm.framework.context.instance(WINDOWS);
    refused("BadToken", () -> vm.call(global, "addView", add, text("orphan"), panel(10, 10, 1000, 8, null, 0, 0)));
    refused("BadToken", () -> vm.call(manager, "addView", add, text("invalid"), panel(10, 10, 1000, 8, vm.allocate("Landroid/os/Binder;"), 0, 0)));
    refused("BadToken", () -> vm.call(manager, "addView", add, text("overlay"), panel(10, 10, 2038, 8, null, 0, 0)));
    vm.call(manager, "removeViewImmediate", "(" + VIEW + ")V", floating);
    expect(0, vm.call(floating, "isAttachedToWindow", "()Z"));
    refused("not attached to window manager", () -> vm.call(manager, "removeView", "(" + VIEW + ")V", floating));

    // Subwindows stay ordered around their parent even when added in the opposite order.
    Obj above = text("above"), media = text("media"), front = text("panel"), overlay = text("overlay");
    vm.call(manager, "addView", add, above, panel(20, 20, 1005, 8, token, 0, 0));
    vm.call(manager, "addView", add, overlay, panel(20, 20, 1004, 8, token, 0, 0));
    vm.call(manager, "addView", add, front, panel(20, 20, 1000, 8, token, 0, 0));
    vm.call(manager, "addView", add, media, panel(20, 20, 1001, 8, token, 0, 0));
    expect(List.of(media, overlay, vm.framework.stack.element().window.win.root.peer, front, above),
        vm.framework.windows.shown().stream().map(w -> w.root.peer).toList());
    for (Obj child : List.of(above, media, front, overlay)) vm.call(manager, "removeViewImmediate", "(" + VIEW + ")V", child);

    // The views' parents end at the window's root, which is no view.
    Object parent = vm.call(content, "getParent", "()Landroid/view/ViewParent;");
    while (vm.isInstance(parent, VIEW)) parent = vm.call(parent, "getParent", "()Landroid/view/ViewParent;");
    expect(true, vm.isInstance(parent, "Landroid/view/ViewParent;"));
    expect(parent, control(vm.call(activity, "getWindow", "()Landroid/view/Window;")));

    Object insets = vm.call(content, "getRootWindowInsets", "()" + INSETS);
    List<String> bars = new ArrayList<>();
    for (Object r : (List<?>) vm.call(insets, "getBoundingRects", "(I)Ljava/util/List;", 3)) bars.add(java.util.Arrays.toString(Rects.get((Obj) r)));
    expect(List.of("[0, 0, 822, 48]", "[0, 1734, 822, 1782]"), bars);
  }

  /** Bars hidden before the window is on the screen stay hidden there, as an intro screen does it in onCreate. */
  private static void hiddenBars() {
    for (boolean hide : new boolean[]{false, true}) {
      Obj dialog = vm.construct("Landroid/app/Dialog;", "(Landroid/content/Context;I)V", activity, 16974382 /* Theme_Material_NoActionBar */);
      Object window = vm.call(dialog, "getWindow", "()Landroid/view/Window;");
      Obj content = text("intro");
      vm.call(dialog, "setContentView", "(" + VIEW + ")V", content);
      if (hide) vm.call(vm.call(window, "getInsetsController", "()Landroid/view/WindowInsetsController;"), "hide", "(I)V", 7);
      vm.call(dialog, "show", "()V");
      frame();
      Object insets = vm.call(content, "getRootWindowInsets", "()" + INSETS);
      expect(hide ? 0 : 48, Insets.type((Obj) insets, 1)[1]);
      expect(hide ? 0 : 1, vm.call(insets, "isVisible", "(I)Z", 1));
      vm.call(dialog, "dismiss", "()V");
      frame();
    }
  }

  private static void metricsVisibility() {
    Object window = vm.call(activity, "getWindow", "()Landroid/view/Window;");
    Object controller = vm.call(window, "getInsetsController", "()Landroid/view/WindowInsetsController;");
    Object manager = vm.call(activity, "getWindowManager", "()" + WINDOWS);
    for (int mask : new int[]{1, 2, 3, 0}) {
      vm.call(controller, "show", "(I)V", 3);
      vm.call(controller, "hide", "(I)V", mask);
      frame();
      for (String query : List.of("getCurrentWindowMetrics", "getMaximumWindowMetrics")) {
        Object metrics = vm.call(manager, query, "()" + Configs.BOUNDS);
        Obj insets = (Obj) vm.call(metrics, "getWindowInsets", "()" + INSETS);
        expect((mask & 1) == 0 ? 1 : 0, vm.call(insets, "isVisible", "(I)Z", 1));
        expect((mask & 2) == 0 ? 1 : 0, vm.call(insets, "isVisible", "(I)Z", 2));
        expect((mask & 1) == 0 ? 48 : 0, Insets.type(insets, 1)[1]);
        expect((mask & 2) == 0 ? 48 : 0, Insets.type(insets, 2)[3]);
        int[] stable = Rects.get((Obj) vm.call(insets, "getInsetsIgnoringVisibility", "(I)Landroid/graphics/Insets;", 3));
        expect(48, stable[1]);
        expect(48, stable[3]);
      }
    }
    vm.call(window, "addFlags", "(I)V", 0x400);
    frame();
    Obj global = vm.framework.context.instance(WINDOWS);
    for (Object m : List.of(manager, global)) {
      Object metrics = vm.call(m, "getCurrentWindowMetrics", "()" + Configs.BOUNDS);
      Obj insets = (Obj) vm.call(metrics, "getWindowInsets", "()" + INSETS);
      expect(m == manager ? 0 : 48, Insets.type(insets, 1)[1]);
      expect(48, Insets.type(insets, 2)[3]);
    }
    vm.call(window, "clearFlags", "(I)V", 0x400);
    frame();
  }

  private static void hover() {
    List<Integer> seen = new ArrayList<>();
    Obj target = text("target"), listener = new Obj("Landroid/view/View$OnHoverListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onHover("); }
      public Object call(Vm vm, String key, Object[] words) { seen.add((int) vm.call(words[2], "getActionMasked", "()I")); return 1; }
    };
    vm.call(target, "setOnHoverListener", "(Landroid/view/View$OnHoverListener;)V", listener);
    vm.call(activity, "setContentView", "(" + VIEW + ")V", target);
    frame();
    vm.framework.windows.hover(400, 800);
    vm.framework.windows.hover(410, 800);
    expect(List.of(9, 7, 7), seen); // enter, move, move
  }

  private static void keys() {
    Obj state = vm.construct(KeyTracking.TYPE);
    Object me = new Object();
    Obj down = vm.construct("Landroid/view/KeyEvent;", "(II)V", 0, 4), up = vm.construct("Landroid/view/KeyEvent;", "(II)V", 1, 4);
    String start = "(Landroid/view/KeyEvent;Ljava/lang/Object;)V", one = "(Landroid/view/KeyEvent;)";
    vm.call(state, "startTracking", start, down, me);
    expect(1, vm.call(state, "isTracking", one + "Z", down));
    vm.call(state, "handleUpEvent", one + "V", up);
    expect(1, vm.call(up, "isTracking", "()Z"));
    expect(0, vm.call(up, "isCanceled", "()Z"));
    expect(0, vm.call(state, "isTracking", one + "Z", down));
    refused("down event", () -> vm.call(state, "startTracking", start, up, me));
    Obj late = vm.construct("Landroid/view/KeyEvent;", "(II)V", 1, 4);
    vm.call(state, "startTracking", start, down, me);
    vm.call(state, "performedLongPress", one + "V", down);
    vm.call(state, "handleUpEvent", one + "V", late);
    expect(1, vm.call(late, "isCanceled", "()Z"));
  }

  /** The listeners an app extends to handle only some gestures decline the rest. */
  private static void gestures() {
    Obj simple = vm.construct("Landroid/view/GestureDetector$SimpleOnGestureListener;"), scale = vm.construct("Landroid/view/ScaleGestureDetector$SimpleOnScaleGestureListener;");
    expect(0, vm.call(simple, "onDown", "(Landroid/view/MotionEvent;)Z", (Object) null));
    expect(1, vm.call(scale, "onScaleBegin", "(Landroid/view/ScaleGestureDetector;)Z", (Object) null));
  }

  private static void keyboards() {
    Object manager = vm.call(activity, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "input_method");
    List<?> on = (List<?>) vm.call(manager, "getEnabledInputMethodList", "()Ljava/util/List;");
    expect(1, on.size());
    expect("com.android.inputmethod.latin/.LatinIME", vm.call(on.get(0), "getId", "()Ljava/lang/String;"));
    expect("com.android.inputmethod.latin", vm.call(on.get(0), "getPackageName", "()Ljava/lang/String;"));
  }

  /** An app may say in code which languages it speaks. */
  private static void languages() {
    String config = "Landroid/app/LocaleConfig;", list = "Landroid/os/LocaleList;";
    Object manager = vm.call(activity, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "locale");
    expect(null, vm.call(manager, "getOverrideLocaleConfig", "()" + config));
    Object said = vm.construct(config, "(" + list + ")V", vm.callStatic(list, "forLanguageTags", "(Ljava/lang/String;)" + list, "de,pt-BR"));
    vm.call(manager, "setOverrideLocaleConfig", "(" + config + ")V", said);
    Object read = vm.call(manager, "getOverrideLocaleConfig", "()" + config);
    expect("de,pt-BR", vm.call(vm.call(read, "getSupportedLocales", "()" + list), "toLanguageTags", "()Ljava/lang/String;"));
    expect(0, vm.call(read, "getStatus", "()I"));
    expect(1, vm.call(vm.construct(config, "(Landroid/content/Context;)V", activity), "getStatus", "()I")); // its manifest names none
  }

  private static Obj node(Obj info, String description) {
    if (description.equals(vm.call(info, "getContentDescription", "()Ljava/lang/CharSequence;"))) return info;
    int n = (int) vm.call(info, "getChildCount", "()I");
    for (int i = 0; i < n; i++) {
      Obj found = node((Obj) vm.call(info, "getChild", "(I)" + AccessNodes.INFO, i), description);
      if (found != null) return found;
    }
    return null;
  }

  private static void automation() throws Exception {
    var path = java.nio.file.Path.of("testapks/keyboard-fixture/keyboard-fixture.apk");
    vm.instrumentation = new InstrumentationApi(vm, path, "en-US", Apk.read(path).manifest(), java.util.Map.of());
    Obj ui = UiAutomation.of(vm);
    Obj button = vm.construct("Landroid/widget/Button;", "(Landroid/content/Context;)V", activity);
    vm.call(button, "setContentDescription", "(Ljava/lang/CharSequence;)V", "target");
    vm.call(button, "setAllCaps", "(Z)V", 0);
    vm.call(button, "setText", "(Ljava/lang/CharSequence;)V", "Press");
    vm.call(activity, "setContentView", "(" + VIEW + ")V", button);
    frame();
    String root = "()" + AccessNodes.INFO;
    Obj target = node((Obj) vm.call(ui, "getRootInActiveWindow", root), "target");
    expect(target, node((Obj) vm.call(ui, "getRootInActiveWindow", root), "target"));
    String find = "(Ljava/lang/String;)Ljava/util/List;";
    Obj tree = (Obj) vm.call(ui, "getRootInActiveWindow", root);
    expect(List.of(target), vm.call(tree, "findAccessibilityNodeInfosByText", find, "ReSs"));
    expect(List.of(target), vm.call(tree, "findAccessibilityNodeInfosByText", find, "ARGE"));
    expect(List.of(), vm.call(tree, "findAccessibilityNodeInfosByText", find, "other"));
    // Providers can retain covered icons on partially clipped rows. Keep them searchable,
    // but only a higher, clickable sibling completely covering the icon hides its target.
    Obj icon = node(tree, "target");
    Beans.set(icon, "BoundsInScreen", new java.awt.Rectangle(40, 40, 10, 10));
    Beans.set(tree, "scrollable", 1);
    Beans.set(tree, "drawingOrder", 2);
    Obj overlay = Beans.make(vm, AccessNodes.INFO, "drawingOrder", 1, "visibleToUser", 1, "clickable", 1,
        "BoundsInScreen", new java.awt.Rectangle(35, 35, 20, 20));
    List<Obj> siblings = List.of(tree, overlay);
    UiAutomation.virtualVisibility(siblings);
    expect(1, vm.call(icon, "isVisibleToUser", "()Z"));
    Beans.set(overlay, "drawingOrder", 3);
    Beans.set(overlay, "BoundsInScreen", new java.awt.Rectangle(45, 45, 20, 20));
    UiAutomation.virtualVisibility(siblings);
    expect(1, vm.call(icon, "isVisibleToUser", "()Z"));
    Beans.set(overlay, "BoundsInScreen", new java.awt.Rectangle(35, 35, 20, 20));
    UiAutomation.virtualVisibility(siblings);
    expect(0, vm.call(icon, "isVisibleToUser", "()Z"));
    expect(List.of(icon), vm.call(tree, "findAccessibilityNodeInfosByText", find, "target"));
    // Direct lookups include invisible descendants. Resource names match exactly, unlike text.
    Beans.set(icon, "viewIdResourceName", "fixture:id/target");
    expect(List.of(icon), vm.call(tree, "findAccessibilityNodeInfosByViewId", find, "fixture:id/target"));
    expect(List.of(), vm.call(tree, "findAccessibilityNodeInfosByViewId", find, "target"));
    expect(List.of(), vm.call(tree, "findAccessibilityNodeInfosByViewId", find, "fixture:id/Target"));
    String event = "Landroid/view/accessibility/AccessibilityEvent;";
    String filterType = "Landroid/app/UiAutomation$AccessibilityEventFilter;";
    String execute = "(Ljava/lang/Runnable;" + filterType + "J)" + event;
    Obj filter = new Obj(filterType);
    filter.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("accept(" + event + ")Z"); }
      public Object call(Vm vm, String key, Object[] words) { return vm.call(words[1], "getEventType", "()I").equals(1) ? 1 : 0; }
    };
    Runnable click = () -> vm.call(target, "performAction", "(I)Z", AccessNodes.CLICK);
    Obj received = (Obj) vm.call(ui, "executeAndWaitForEvent", execute, click, filter, 100L);
    expect(target, vm.call(received, "getSource", root));
    expect(vm.call(target, "getWindowId", "()I"), vm.call(received, "getWindowId", "()I"));
    expect(List.of("Press"), vm.call(received, "getText", "()Ljava/util/List;"));
    // A rejected event times out. An earlier accepted event is not replayed.
    Runnable selected = () -> vm.call(button, "sendAccessibilityEvent", "(I)V", 4);
    refused("TimeoutException", () -> vm.call(ui, "executeAndWaitForEvent", execute, selected, filter, 1L));
    // The matching event can be late in a burst delivered synchronously by the command.
    Runnable burst = () -> {
      for (int i = 0; i < 256; i++) selected.run();
      click.run();
    };
    Obj late = (Obj) vm.call(ui, "executeAndWaitForEvent", execute, burst, filter, 1000L);
    expect(target, vm.call(late, "getSource", root));
    Runnable overflow = () -> {
      for (int i = 0; i < 1100; i++) selected.run();
      click.run();
    };
    refused("accessibility event queue overflow", () -> vm.call(ui, "executeAndWaitForEvent", execute, overflow, filter, 1000L));
    // The failed waiter must not affect subsequent waits.
    Obj next = (Obj) vm.call(ui, "executeAndWaitForEvent", execute, click, filter, 100L);
    expect(target, vm.call(next, "getSource", root));
    vm.call(activity, "setContentView", "(" + VIEW + ")V", text("next"));
    frame();
    expect(0, vm.call(target, "performAction", "(I)Z", AccessNodes.CLICK));
    expect(null, vm.call(received, "getSource", root));
  }

  private static void scenarioResume() {
    Screen top = vm.framework.stack.element();
    top.intent = Intents.launcher("android.app.Activity", "fixture");
    Behind task = vm.framework.behind;
    task.resumeScenario();
    expect(true, top.resumed);
    expect(true, task.backed(top));
    frame();
    expect(false, top.started);
    // An ordinary app sending the AndroidX cleanup action cannot bring itself back.
    Obj intent = vm.construct("Landroid/content/Intent;", "(Ljava/lang/String;)V",
        "androidx.test.core.app.InstrumentationActivityInvoker.FINISH_EMPTY_ACTIVITIES");
    vm.call(activity, "sendBroadcast", "(Landroid/content/Intent;)V", intent);
    frame();
    expect(true, task.away);
    task.resumeScenario();
    expect(true, top.resumed);
    expect(true, task.backed(top));
    frame();
    task.lock();
    task.resumeScenario();
    expect(true, task.locked && task.away && !top.started);
    task.back();
    task.leave(true);
    task.resumeScenario();
    expect(true, task.away && !top.started);
    task.back();
    vm.call(activity, "setVisible", "(Z)V", 0);
    expect(false, top.window.win.visible);
    expect(4, top.window.win.root.visibility);
    vm.call(activity, "setVisible", "(Z)V", 1);
    expect(true, top.window.win.visible);
    expect(0, top.window.win.root.visibility);

    // A failure bundle may see through framework hiding only. Returning to INVISIBLE
    // via GONE is still the app's choice and must survive a subsequent show.
    Win win = top.window.win;
    vm.call(activity, "setVisible", "(Z)V", 0);
    expect(true, win.hiddenByWindow());
    expect(false, Nodes.read(win.root, win.hiddenByWindow()).isEmpty());
    vm.call(win.root.peer, "setVisibility", "(I)V", 8);
    vm.call(win.root.peer, "setVisibility", "(I)V", 4);
    expect(false, win.hiddenByWindow());
    expect(true, Nodes.read(win.root, win.hiddenByWindow()).isEmpty());
    vm.call(activity, "setVisible", "(Z)V", 1);
    expect(4, win.root.visibility);
    vm.call(win.root.peer, "setVisibility", "(I)V", 0);
  }

  private static void initiallyHidden() {
    Framework app = vm.framework;
    Obj peer = vm.construct("Landroid/app/Activity;");
    Screen screen = new Screen(app, peer, Intents.explicit("fixture", "android.app.Activity"));
    app.pause(app.stack.element());
    app.change(s -> s.push(screen));
    vm.call(peer, "attachBaseContext", "(Landroid/content/Context;)V", vm.allocate("Landroid/content/Context;"));
    screen.lifecycle.run("Create", null);
    vm.call(peer, "setVisible", "(Z)V", 0);
    screen.lifecycle.run("Start", null);
    screen.started = true;
    app.resume(screen);
    frame();
    expect(null, screen.window.win);
    Object manager = vm.call(peer, "getWindowManager", "()" + WINDOWS);
    Runnable panel = () -> vm.call(manager, "addView", "(" + VIEW + PARAMS + ")V", text("no parent"), panel(10, 10, 1000, 8, null, 0, 0));
    refused("BadToken", panel);
    vm.call(peer, "setVisible", "(Z)V", 1);
    frame();
    expect(true, screen.window.win != null && screen.window.win.visible && screen.window.win.attached());
    expect(screen.window.win, app.windows.top());
    app.destroy(screen);
    refused("BadToken", panel);
  }

  /** A hosted tree has no display traversal to retry a canceled draw or consume an invalidate. */
  private static void hostedDraw(boolean hold) {
    Vm test = new Vm(List.of(), "fixture");
    test.networkAllowed = test.network = false;
    Framework fw = test.framework;
    long[] time = {1000};
    fw.clock = () -> time[0];
    fw.launch("Landroid/app/Activity;");
    Obj context = fw.stack.element().activity;
    Obj host = test.construct(SurfaceHosts.TYPE, "(" + Contexts.TYPE + Configs.DISPLAY + "Landroid/os/IBinder;)V",
        context, test.call(context, "getDisplay", "()" + Configs.DISPLAY), null);
    Group panel = Views.make(test, "Landroid/widget/FrameLayout;", context, Group.class);
    int[] draws = {0}, passes = {0};
    Widget child = new Widget(test, test.allocate(VIEW)) {
      @Override void onDraw(Obj canvas) {
        if (++draws[0] == 2) invalidate(); // next frame, not the same turn
      }
    };
    child.init(context);
    panel.addView(child, Views.frame(test, 40, 20));
    Obj listener = new Obj("Landroid/view/ViewTreeObserver$OnPreDrawListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onPreDraw()Z"); }
      public Object call(Vm vm, String key, Object[] words) { return ++passes[0] == 1 && hold ? 0 : 1; }
    };
    ((Observers) panel.getViewTreeObserver().data).addOnPreDrawListener(listener);
    test.call(host, "setView", "(" + VIEW + "II)V", panel.peer, 40, 20);
    fw.tick();
    expect(hold ? 0 : 1, draws[0]);
    if (hold) {
      time[0] += 20;
      fw.tick();
      expect(1, draws[0]);
    }
    child.invalidate();
    child.invalidate();
    time[0] += 20;
    fw.tick();
    expect(2, draws[0]);
    time[0] += 20;
    fw.tick();
    expect(3, draws[0]);
    expect(hold ? 4 : 3, passes[0]);
    panel.invalidate();
    time[0] += 20;
    fw.tick();
    expect(hold ? 5 : 4, passes[0]);
    expect(3, draws[0]); // the child was clean
    child.invalidate();
    test.call(host, "release", "()V");
    time[0] += 20;
    fw.tick();
    expect(3, draws[0]);
    expect(false, child.attached);
  }

  /** What a window at 60,300 hears of a touch, each as action, action index, then id:x,y in its own coordinates. */
  private static List<String> touches;
  private static List<Long> downTimes;
  private static Obj touched;
  private static Runnable whenTouched; // once, as the next event comes

  private static void touchWindow() {
    touches = new ArrayList<>();
    downTimes = new ArrayList<>();
    touched = text("touched");
    Obj listener = new Obj("Landroid/view/View$OnTouchListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onTouch("); }
      public Object call(Vm vm, String key, Object[] words) {
        Object e = words[2];
        StringBuilder line = new StringBuilder().append(vm.call(e, "getActionMasked", "()I")).append(' ').append(vm.call(e, "getActionIndex", "()I"));
        for (int i = 0; i < (int) vm.call(e, "getPointerCount", "()I"); i++)
          line.append(' ').append(vm.call(e, "getPointerId", "(I)I", i)).append(':').append(Math.round(Float.intBitsToFloat((int) vm.call(e, "getX", "(I)F", i))))
              .append(',').append(Math.round(Float.intBitsToFloat((int) vm.call(e, "getY", "(I)F", i))));
        touches.add(line.toString());
        downTimes.add((long) vm.call(e, "getDownTime", "()J"));
        Runnable then = whenTouched;
        whenTouched = null;
        if (then != null) then.run();
        return 1;
      }
    };
    vm.call(touched, "setOnTouchListener", "(Landroid/view/View$OnTouchListener;)V", listener);
    Object manager = vm.call(activity, "getWindowManager", "()" + WINDOWS);
    vm.call(manager, "addView", "(" + VIEW + PARAMS + ")V", touched, panel(400, 400, 1000, 8, null, 60, 300));
    frame();
    expect("60,300 400x400", place(touched));
  }

  private static void closeTouchWindow() {
    vm.call(vm.call(activity, "getWindowManager", "()" + WINDOWS), "removeViewImmediate", "(" + VIEW + ")V", touched);
    frame();
  }

  private static void touch(String answer, String line) throws Exception { expect(answer, vm.framework.command("touch " + line)); }

  /** All that was heard since the last call, of one gesture. */
  private static void heard(String... lines) {
    expect(List.of(lines), touches);
    expect(1L, downTimes.stream().distinct().count());
    touches.clear();
    downTimes.clear();
  }

  private static void independentFingers() throws Exception {
    touchWindow();
    String last = "error: cannot lift the last finger with second-up", none = "error: no touch is down";
    for (String line : List.of("second-down 1 2", "second-up 1 2", "move 1 2", "move id 1 1 2", "up 1 2", "up 1 2 3", "cancel 1 2")) touch(none, line);
    touch("error: pointer id must be 0 to 31", "down 70 310 32");
    touch("error: pointer id must be 0 to 31", "down 70 310 -1");
    touch("error: invalid touch arguments", "down 70 310 x");
    expect(List.of(), touches);

    // The first finger lifts, comes back and lifts again while another stays down.
    touch("ok", "down 70 310");
    touch(last, "second-up 70 310 0");
    touch("ok", "second-down 160 400 1");
    touch("error: pointer 1 is not free", "second-down 160 400");
    touch("error: pointer 32 is not free", "second-down 160 400 32");
    touch("error: pointer 0 is not the only finger down", "up 70 310 0");
    touch("ok", "second-up 71 311 0");
    touch("ok", "move id 1 170 410");
    touch(last, "second-up 170 410");
    touch("error: pointer 0 is not down", "second-up 170 410 0");
    touch("error: pointer 0 is not down", "up 170 410 0");
    touch("ok", "second-down 80 320 0");
    touch("ok", "move id 0 81 321 1 171 411");
    touch("ok", "second-up 82 322 0");
    touch("ok", "up 172 412 1");
    touch(none, "up 172 412 1");
    heard("0 0 0:10,10", "5 1 0:10,10 1:100,100", "6 0 0:11,11 1:100,100", "2 0 1:110,110", "5 0 0:20,20 1:110,110",
        "2 0 0:21,21 1:111,111", "6 0 0:22,22 1:111,111", "1 0 1:112,112");

    // Any finger can be the first.
    touch("ok", "down 70 310 2");
    touch("error: a touch is already down", "down 70 310 3");
    touch("ok", "second-down 80 320 0");
    touch("ok", "second-up 80 320 0");
    touch("ok", "up 70 310 2");
    heard("0 0 2:10,10", "5 0 0:20,20 2:10,10", "6 0 0:20,20 2:10,10", "1 0 2:10,10");

    // Without an ID, up ends the gesture with the fingers that are left.
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320 1");
    touch("ok", "second-down 90 330 4");
    touch("ok", "second-up 70 310 0");
    touch("ok", "up 85 325");
    heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "5 2 0:10,10 1:20,20 4:30,30", "6 0 0:10,10 1:20,20 4:30,30", "6 1 1:25,25 4:30,30", "1 0 1:25,25");

    // A refused move changes no finger and sends nothing.
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320 1");
    touch("error: pointer 9 is not down", "move 75 315 1 85 325 9 1 1");
    touch("error: invalid touch arguments", "move 75 315 1 85 x");
    touch("error: usage: touch move X Y [ID X Y]...", "move 75 315 1 85");
    touch("ok", "move id 1 80 320");
    touch("ok", "second-up 70 310 0");
    touch("error: pointer 0 is not down", "move 75 315");
    touch("error: pointer 0 is not down", "move 75 315 1 85 325");
    touch("error: pointer 9 is not down", "move id 1 85 325 9 1 1");
    touch("error: pointer 32 is not down", "move id 1 85 325 32 1 1");
    touch("error: invalid touch arguments", "move id 1 85 y");
    touch("error: usage: touch move id ID X Y [ID X Y]...", "move id 1 85");
    touch("error: usage: touch move id ID X Y [ID X Y]...", "move id 1 85 325 4");
    touch("ok", "second-down 90 330 4"); // shows where pointer 1 is
    touch("ok", "cancel");
    touch("error: no touch is down", "cancel");
    heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "2 0 0:10,10 1:20,20", "6 0 0:10,10 1:20,20", "5 1 1:20,20 4:30,30", "3 0 1:20,20 4:30,30");

    // The older form of a whole gesture is as it was.
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320");
    touch("ok", "move 71 311 1 81 321");
    touch("ok", "second-up 82 322");
    touch("ok", "up 72 312");
    heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "2 0 0:11,11 1:21,21", "6 1 0:11,11 1:22,22", "1 0 0:12,12");

    // A cancel from the system names the fingers that are down, and the touch can still be ended after it.
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320 1");
    touch("ok", "second-up 70 310 0");
    Windows windows = vm.framework.windows;
    expect(80f, windows.pointer[0]);
    expect(320f, windows.pointer[1]);
    windows.cancelTouch();
    windows.cancelTouch();
    expect(null, windows.pointer);
    touch("ok", "move id 1 90 330");
    touch("ok", "up 90 330 1");
    heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "6 0 0:10,10 1:20,20", "3 0 1:20,20");

    // So it can when the window under it goes.
    touch("ok", "down 70 310 3");
    closeTouchWindow();
    expect(null, windows.pointer);
    touch("ok", "up 70 310 3");
    touch("ok", "down 5 5");
    touch("ok", "cancel 5 5");
    heard("0 0 3:10,10");
  }

  /** A drag begun by the finger that is left goes on from it, not from the one that lifted. */
  private static void dragAfterLift() throws Exception {
    touchWindow();
    touch("ok", "down 70 310");
    touch("ok", "second-down 160 400 1");
    touch("ok", "second-up 70 310 0");
    Obj shadow = vm.construct("Landroid/view/View$DragShadowBuilder;", "(" + VIEW + ")V", touched);
    expect(true, Drags.start((Widget) touched.data, null, shadow, null, 0));
    heard("0 0 0:10,10", "5 1 0:10,10 1:100,100", "6 0 0:10,10 1:100,100", "3 0 1:100,100");
    touch("ok", "move id 1 170 410");
    touch("ok", "up 170 410 1");
    expect(List.of(), touches);
    expect(null, vm.framework.windows.drag);
    closeTouchWindow();
  }

  /** A finger that comes or lifts brings where the others are by then, in the one event. */
  private static void fingersBringTheOthers() throws Exception {
    touchWindow();
    touch("ok", "down 70 310");
    touch("ok", "second-down 160 400 1 0 75 315");
    touch("ok", "second-down 170 410 4 1 165 405 0 76 316");
    touch("ok", "second-up 77 317 0 4 171 411 1 166 406");
    touch("ok", "second-up 172 412 4 1 167 407");
    touch("ok", "up 167 407 1");
    heard("0 0 0:10,10", "5 1 0:15,15 1:100,100", "5 2 0:16,16 1:105,105 4:110,110", "6 0 0:17,17 1:106,106 4:111,111",
        "6 1 1:107,107 4:112,112", "1 0 1:107,107");

    // A wrong line moves no finger, whichever part of it is wrong.
    String usage = "error: usage: touch down|move|up|cancel|second-down|second-up X Y [ID], second-down|second-up X Y ID [OTHER_ID X Y]...";
    String invalid = "error: invalid touch arguments";
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320 1");
    touch("error: pointer 9 is not down", "second-down 90 330 2 0 1 1 9 1 1");
    touch("error: pointer 2 is named twice", "second-down 90 330 2 0 1 1 2 1 1");
    touch("error: pointer 0 is named twice", "second-up 90 330 0 1 1 1 0 1 1");
    touch("error: pointer 32 is not down", "second-up 90 330 0 1 1 1 32 1 1");
    touch("error: pointer -1 is not down", "second-up 90 330 0 1 1 1 -1 1 1");
    for (String line : List.of("second-down 90 330 2 0", "second-down 90 330 2 0 1", "second-up 90 330 0 1 1", "cancel 1 2 3", "cancel 1", "cancel 1 2 3 4 5",
        "up 1 2 3 4", "down 1 2 3 4 5 6", "")) touch(usage, line);
    for (String bad : List.of("NaN", "Infinity", "-Infinity", "1e99", "x"))
      for (String line : List.of("down B 2", "down 1 B", "second-down B 2 2", "second-down 1 B 2", "second-down 1 2 2 0 1 1 1 B 1", "second-down 1 2 2 0 1 1 1 1 B",
          "second-up B 2 0", "second-up 1 B 0", "second-up 1 2 0 1 B 1", "move B 2", "move 1 B", "move 1 2 1 B 1", "move 1 2 1 1 B", "move id 1 B 2",
          "move id 1 2 B", "move id 0 1 1 1 B 2", "up B 2", "up 1 B", "cancel B 2", "cancel 1 B")) touch(invalid, line.replace("B", bad));
    touch("ok", "second-up 80 320 1"); // both are where they were
    touch("ok", "up 70 310 0");
    heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "6 1 0:10,10 1:20,20", "1 0 0:10,10");
    closeTouchWindow();
  }

  private static Object buffer(String name) throws Exception {
    var field = Windows.class.getDeclaredField(name);
    field.setAccessible(true);
    return field.get(vm.framework.windows);
  }

  private static void first(int id, float x, float y) {
    Windows windows = vm.framework.windows;
    expect(id, windows.firstFinger());
    expect(x + "," + y, windows.pointer[0] + "," + windows.pointer[1]);
  }

  /** The fingers that are down are kept in the same arrays, and a cancel has only those that are left. */
  private static void fingersReuseBuffers() throws Exception {
    touchWindow();
    Windows windows = vm.framework.windows;
    touch("ok", "down 70 310");
    touch("ok", "second-down 80 320 1");
    Object ids = buffer("activeIds"), xs = buffer("activeXs"), ys = buffer("activeYs");
    touch("ok", "second-down 90 330 4");
    touch("ok", "move id 1 85 325 4 95 335");
    first(0, 70, 310);
    touch("ok", "second-up 70 310 0");
    first(1, 85, 325);
    touches.clear();
    windows.cancelTouch();
    expect(List.of("3 0 1:25,25 4:35,35"), touches); // in the window's own coordinates
    expect(null, windows.pointer);
    touch("ok", "up 85 325"); // the gesture is over for the window
    expect(1, touches.size());

    // Down to one finger and up again, with pointer 0 gone first and then back.
    touch("ok", "down 70 310");
    first(0, 70, 310);
    touch("ok", "second-down 80 320 1");
    first(0, 70, 310);
    touch("ok", "second-up 70 310 0");
    first(1, 80, 320);
    touch("ok", "move id 1 81 321");
    first(1, 81, 321);
    touch("ok", "second-down 90 330 2");
    first(1, 81, 321);
    touch("ok", "second-down 60 300 0");
    first(0, 60, 300);
    touch("ok", "second-up 81 321 1");
    first(0, 60, 300);
    touch("ok", "second-up 90 330 2");
    first(0, 60, 300);
    touch("ok", "up 60 300 0");
    expect(null, windows.pointer);
    if (ids != buffer("activeIds") || xs != buffer("activeXs") || ys != buffer("activeYs")) throw new AssertionError("new arrays for the same fingers");

    // More fingers than there was room for, then fewer, which a cancel must not pad.
    touch("ok", "down 70 310");
    for (int id = 1; id < 6; id++) touch("ok", "second-down " + (70 + id) + " " + (310 + id) + " " + id);
    for (int id = 0; id < 4; id++) touch("ok", "second-up " + (70 + id) + " " + (310 + id) + " " + id);
    first(4, 74, 314);
    touches.clear();
    windows.cancelTouch();
    expect(List.of("3 0 4:14,14 5:15,15"), touches);
    touch("ok", "cancel 0 0");
    touches.clear();
    downTimes.clear();
    closeTouchWindow();
  }

  private static List<String> drags;

  /** The touched view takes drags, and one begins with the first finger that is down. */
  private static void dragTouched() {
    drags = new ArrayList<>();
    Obj listener = new Obj("Landroid/view/View$OnDragListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onDrag("); }
      public Object call(Vm vm, String key, Object[] words) {
        Object e = words[2];
        int action = (int) vm.call(e, "getAction", "()I");
        drags.add(action == Drags.LOCATION || action == Drags.DROP ? action + " " + Math.round(Float.intBitsToFloat((int) vm.call(e, "getX", "()F")))
            + "," + Math.round(Float.intBitsToFloat((int) vm.call(e, "getY", "()F"))) : "" + action);
        return 1;
      }
    };
    vm.call(touched, "setOnDragListener", "(Landroid/view/View$OnDragListener;)V", listener);
    Obj shadow = vm.construct("Landroid/view/View$DragShadowBuilder;", "(" + VIEW + ")V", touched);
    expect(true, Drags.start((Widget) touched.data, null, shadow, null, 0));
    frame();
  }

  private static void dragged(String... events) {
    expect(List.of(events), drags);
    drags.clear();
  }

  /** What is dragged stays with the finger that holds it, and falls when that one lifts. */
  private static void dragKeepsItsFinger() throws Exception {
    touchWindow();
    touch("ok", "down 70 310");
    touch("ok", "second-down 160 400 1");
    dragTouched();
    dragged("1", "5", "2 10,10");
    touch("ok", "move id 1 170 410");
    touch("ok", "move id 0 80 320 1 180 420");
    dragged("2 10,10", "2 20,20");
    touch("ok", "second-up 85 325 0");
    dragged("3 25,25", "4");
    expect(null, vm.framework.windows.drag);
    touches.clear();
    touch("ok", "move id 1 190 430");
    touch("ok", "up 190 430 1");
    expect(List.of(), touches);
    dragged();

    // The one that holds it need not have the lowest id, and another can lift.
    touch("ok", "down 70 310 3");
    dragTouched();
    touch("ok", "second-down 160 400 0");
    touch("ok", "move id 0 170 410 3 90 330");
    touch("ok", "second-up 170 410 0");
    expect(true, vm.framework.windows.drag != null);
    touch("ok", "up 95 335 3");
    dragged("1", "5", "2 10,10", "2 10,10", "2 30,30", "2 30,30", "3 35,35", "4");
    closeTouchWindow();
  }

  /** The app leaves the screen under a touch: it hears a cancel, and the next touch begins anew. */
  private static void leaveUnderTouch() throws Exception {
    touchWindow();
    Framework fw = vm.framework;
    for (String[] way : new String[][]{{"home", "resume"}, {"lock", "unlock"}}) {
      touch("ok", "down 70 310");
      touch("ok", "second-down 80 320 1");
      expect("ok", fw.command(way[0]));
      heard("0 0 0:10,10", "5 1 0:10,10 1:20,20", "3 0 0:10,10 1:20,20");
      expect("ok", fw.command(way[1]));
      frame();
      touch("error: no touch is down", "up 70 310");
      touch("ok", "down 70 310");
      touch("ok", "up 70 310");
      heard("0 0 0:10,10", "1 0 0:10,10");
    }
    // Also under a drag, and while a command is still moving the finger.
    touch("ok", "down 70 310");
    dragTouched();
    expect("ok", fw.command("home"));
    dragged("1", "5", "2 10,10", "4");
    expect(null, fw.windows.drag);
    expect("ok", fw.command("resume"));
    frame();
    touches.clear();
    downTimes.clear();
    for (String line : List.of("swipe 70 310 70 500 100", "pinch 200 450 50 90 100", "tap 70 310")) {
      whenTouched = () -> fw.loopers.postMain(() -> fw.behind.leave(false)); // as moveTaskToBack does
      String answer = fw.command(line);
      if (answer.startsWith("error")) throw new AssertionError(line + ": " + answer);
      expect(true, fw.behind.away);
      if (!touches.get(touches.size() - 1).startsWith("3 ")) throw new AssertionError(line + ": " + touches);
      expect("ok", fw.command("resume"));
      frame();
      touches.clear();
      downTimes.clear();
    }
    touch("ok", "down 70 310");
    touch("ok", "up 70 310");
    heard("0 0 0:10,10", "1 0 0:10,10");
    closeTouchWindow();
  }

  /** A finger that comes back with the id of one that lifted does not jump there from where that one was. */
  private static void velocityOfReusedFinger() {
    Motion.Velocity v = Motion.Velocity.obtain(vm);
    int[] both = {0, 1}, one = {1};
    v.addMovement(Motion.make(vm, 0, 1000, 1000, new int[]{0}, new float[]{100}, new float[]{100}));
    v.addMovement(Motion.make(vm, 5 | 1 << 8, 1000, 1010, both, new float[]{100, 500}, new float[]{100, 500}));
    v.addMovement(Motion.make(vm, 2, 1000, 1020, both, new float[]{110, 510}, new float[]{100, 500}));
    v.addMovement(Motion.make(vm, 6, 1000, 1030, both, new float[]{110, 510}, new float[]{100, 500}));
    v.computeCurrentVelocity(1000);
    expect(true, v.getXVelocity(0) > 100); // what lifted had its pace
    v.addMovement(Motion.make(vm, 2, 1000, 1040, one, new float[]{530}, new float[]{500}));
    v.addMovement(Motion.make(vm, 5, 1000, 1060, both, new float[]{900, 550}, new float[]{900, 500}));
    v.computeCurrentVelocity(1000);
    expect(0f, v.getXVelocity(0));
    expect(0f, v.getYVelocity(0));
    expect(1000, Math.round(v.getXVelocity(1))); // the one that stayed keeps its own: 10 px every 10 ms
    v.addMovement(Motion.make(vm, 2, 1000, 1070, both, new float[]{905, 560}, new float[]{900, 500}));
    v.computeCurrentVelocity(1000);
    expect(500, Math.round(v.getXVelocity(0)));
    expect(0f, v.getYVelocity(0));
  }

  private static void restartUnderTouch() throws Exception {
    Vm test = new Vm(List.of(), "fixture");
    test.networkAllowed = test.network = false;
    Framework fw = test.framework;
    fw.launch("Landroid/app/Activity;");
    expect("ok", fw.command("touch down 70 310 2"));
    expect("ok", fw.command("restart"));
    expect("error: no touch is down", fw.command("touch up 70 310 2"));
    expect("ok", fw.command("touch down 70 310"));
    expect("ok", fw.command("touch up 70 310"));

    // Nor does a drag go on into the new screen.
    Vm was = vm;
    Obj before = activity;
    vm = test;
    try {
      activity = fw.stack.element().activity;
      touchWindow();
      touch("ok", "down 70 310");
      dragTouched();
      expect("ok", fw.command("restart"));
      dragged("1", "5", "2 10,10", "4");
      expect(null, fw.windows.drag);
      expect(null, fw.windows.pointer);
      activity = fw.stack.element().activity;
      frame();
      touchWindow();
      touch("ok", "down 70 310");
      touch("ok", "up 70 310");
      heard("0 0 0:10,10", "1 0 0:10,10");
    } finally {
      vm = was;
      activity = before;
    }
  }

  /** Further fingers in a stream that shows the three buttons. */
  private static void fingersBesideButtons() throws Exception {
    Framework fw = vm.framework;
    Control control = new Control(-1, null);
    ScreenStream stream = control.stream;
    String second = "touch second-down 80 320 1", lift = "touch second-up 80 320 0", move = "touch move id 1 80 320";
    ArtSystemBars.of(vm).configure(null, "buttons", false);
    try (var open = new java.io.PipedOutputStream()) {
      var in = new java.io.PipedInputStream(open);
      Thread viewer = new Thread(() -> {
        try {
          dev.apksim.FrameStream.serve(new String[]{"stream", "80", "bars"}, in, java.io.OutputStream.nullOutputStream(),
              new java.io.PrintWriter(java.io.Writer.nullWriter()));
        } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      });
      viewer.setDaemon(true);
      viewer.start();
      for (int i = 0; i < 500 && !dev.apksim.FrameStream.active(); i++) Thread.sleep(10);
      expect(true, dev.apksim.FrameStream.active());
      int x = fw.width / 2, y = fw.height - 5;
      for (String line : List.of("touch down 70 310 2", second, move, lift, "touch move 70 310 1 80 320", "touch up 70 310 2"))
        expect(line, stream.input(fw, line));
      expect("ping", stream.input(fw, "touch down " + x + " " + y + " 2"));
      for (String line : List.of(second, move, lift, "touch move " + x + " " + y)) expect("ping", stream.input(fw, line));
      expect("home", stream.input(fw, "touch up " + x + " " + y + " 2"));
      expect(second, stream.input(fw, second)); // the press is over

      // Only the finger on the button lets it go.
      for (String down : List.of("touch down " + x + " " + y + " 2", "touch down " + x + " " + y)) {
        expect("ping", stream.input(fw, down));
        expect("ping", stream.input(fw, "touch up " + x + " " + y + " 5"));
        expect("ping", stream.input(fw, "touch move " + x + " " + y));
        expect("home", stream.input(fw, "touch up " + x + " " + y + (down.endsWith(" 2") ? " 2" : " 0")));
      }
      expect("ping", stream.input(fw, "touch down " + x + " " + y + " 2"));
      expect("home", stream.input(fw, "touch up " + x + " " + y)); // the older form names none
      expect("ping", stream.input(fw, "touch down " + x + " " + y + " 2"));
      expect("ping", stream.input(fw, "touch cancel 0 0"));
      expect("touch up " + x + " " + y + " 2", stream.input(fw, "touch up " + x + " " + y + " 2"));
      expect("ping", stream.input(fw, "touch down " + x + " " + y + " 2"));
      expect("ping", stream.input(fw, "touch cancel"));
      expect("touch up " + x + " " + y + " 2", stream.input(fw, "touch up " + x + " " + y + " 2"));
      expect("ping", stream.input(fw, "touch down " + x + " " + y + " 2"));
      stream.cancelInput();
      for (String line : List.of("touch up " + x + " " + y + " 2", "touch down " + x + " " + y + " z", "touch down " + x + " " + y + " 32", "touch down NaN " + y))
        expect(line, stream.input(fw, line)); // the app's side answers what is wrong
      expect(second, stream.input(fw, second)); // none of them pressed it
      fw.behind.away = true;
      for (String line : List.of(second, move, lift)) expect("ping", stream.input(fw, line));
      fw.behind.away = false;
      pressEndsWithItsScreen(stream, y);
      pressEndsWithItsGuest(control, fw, x + " " + y);
    } finally { ArtSystemBars.of(vm).configure(null, null, false); }
  }

  /** A button held while its screen goes away does nothing when the finger lifts from the next one. */
  private static void pressEndsWithItsScreen(ScreenStream stream, int y) throws Exception {
    Vm test = new Vm(List.of(), "fixture");
    test.networkAllowed = test.network = false;
    Framework fw = test.framework;
    fw.launch("Landroid/app/Activity;");
    ArtSystemBars.of(test).configure(null, "buttons", false);
    fw.onCancelInput = stream::cancelInput;
    for (float at : new float[]{0.3f, 0.5f}) {
      String button = at == 0.3f ? "back" : "home", where = Math.round(fw.width * at) + " " + y, up = "touch up " + where + " 2";
      Runnable press = () -> expect("ping", stream.input(fw, "touch down " + where + " 2"));
      press.run();
      expect(button, stream.input(fw, up)); // without anything between
      press.run();
      expect("ok", fw.command("restart"));
      expect(up, stream.input(fw, up));
      expect("error: no touch is down", fw.command(up));
      for (Runnable leave : List.<Runnable>of(() -> fw.behind.leave(true), () -> fw.behind.leave(false), () -> fw.behind.lock())) {
        press.run();
        leave.run();
        fw.behind.back();
        expect(up, stream.input(fw, up));
      }
    }

    // The launcher has the buttons too: locked from there, and left for it with no activity.
    String where = fw.width / 2 + " " + y, up = "touch up " + where + " 2";
    fw.launcher.enable();
    fw.behind.leave(true);
    expect(true, fw.launcher.isShown());
    expect("ping", stream.input(fw, "touch down " + where + " 2"));
    fw.behind.lock();
    fw.behind.back();
    expect(up, stream.input(fw, up));
    fw.closeAll(); // shows the launcher again
    fw.launcher.leave();
    fw.behind.away = false;
    expect("ping", stream.input(fw, "touch down " + where + " 2"));
    fw.behind.leave(true);
    expect(true, fw.behind.away && fw.launcher.isShown());
    expect(up, stream.input(fw, up));
  }

  /** The connection outlives an app that is launched again in a new guest, a press does not. */
  private static void pressEndsWithItsGuest(Control control, Framework fw, String where) {
    expect("ping", control.stream.input(fw, "touch down " + where + " 2"));
    control.restarted();
    expect("touch up " + where + " 2", control.stream.input(fw, "touch up " + where + " 2"));
  }

  public static void main(String[] args) throws Exception {
    hostedDraw(false);
    hostedDraw(true);
    vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    vm.framework.launch("Landroid/app/Activity;");
    activity = vm.framework.stack.element().activity;
    windows();
    dialogContent();
    surfaceControl();
    hostedView();
    transformAtLayout();
    hiddenBars();
    metricsVisibility();
    hover();
    keys();
    gestures();
    keyboards();
    languages();
    initiallyHidden();
    automation();
    independentFingers();
    fingersBringTheOthers();
    fingersReuseBuffers();
    dragAfterLift();
    dragKeepsItsFinger();
    leaveUnderTouch();
    velocityOfReusedFinger();
    fingersBesideButtons();
    restartUnderTouch();
    scenarioResume();
    System.out.println("windows, touches, hover, keys and keyboards checks passed");
  }
}
