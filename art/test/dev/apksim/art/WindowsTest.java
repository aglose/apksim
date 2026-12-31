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
    app.stack.push(screen);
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
    scenarioResume();
    System.out.println("windows, hover, keys and keyboards checks passed");
  }
}
