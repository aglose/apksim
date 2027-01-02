package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** SurfaceControlViewHost uses a windowless root. There is no input channel or cross-surface compositor. */
final class SurfaceHosts implements Hosts.Peer {
  static final String TYPE = "Landroid/view/SurfaceControlViewHost;", PACKAGE = "Landroid/view/SurfaceControlViewHost$SurfacePackage;",
      PARAMS = "Landroid/view/SurfaceControlViewHost$LayoutParams;";
  private final Vm vm;
  private Obj looper;
  private Screen owner;
  private Win window;
  private boolean released;

  SurfaceHosts(Vm vm, Obj peer) { this.vm = vm; }

  // The legacy Binder and the newer InputTransferToken are both optional.
  void init(Obj context, Obj display, Obj token) {
    if (context == null || display == null) throw new Vm.Thrown(new NullPointerException());
    looper = vm.framework.loopers.looper();
    if (looper == null) throw new Vm.Thrown(new RuntimeException("SurfaceControlViewHost requires a Looper"));
    owner = Launches.screen(context);
  }

  void setView(View view, int width, int height) { setView(view, new Params(width, height)); }
  void setView(View view, Params params) {
    if (view == null || params == null) throw new Vm.Thrown(new NullPointerException());
    if (looper != vm.framework.loopers.looper()) throw new Vm.Thrown(new IllegalStateException("View attached on another thread"));
    if (released || window != null) throw new Vm.Thrown(new IllegalStateException("SurfaceControlViewHost already used"));
    Lp.Window lp = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    params.apply(lp);
    // Use Win's normal attach, measure, layout, draw and detach callbacks, but keep this root
    // outside Windows.all so it cannot take focus, receive touches or appear in a screenshot.
    window = new Win(vm.framework, (Widget) view, lp, owner);
    window.windowless = true;
    window.requestLayout();
  }

  View getView() { return window == null ? null : window.root; }

  void relayout(int width, int height) { relayout(new Params(width, height)); }
  void relayout(Params params) {
    if (params == null) throw new Vm.Thrown(new NullPointerException());
    if (window == null) throw new Vm.Thrown(new IllegalStateException("No hosted view"));
    params.apply(window.params);
    window.root.setLayoutParams(window.params);
    window.systemUi();
  }

  void release() {
    if (released) return;
    released = true;
    owner = null;
    Win old = window;
    window = null;
    if (old != null) old.close();
  }

  Obj getSurfacePackage() {
    if (released) return null;
    Obj peer = vm.allocate(PACKAGE);
    Package copy = new Package(vm, peer);
    copy.host = this;
    peer.data = copy;
    return peer;
  }

  boolean transferTouchGestureToHost() { return false; }
  boolean requestInputFocus(boolean focused) { return false; }

  /** Each local handle can be copied and released independently of the hosted root. */
  static final class Package implements Hosts.Peer {
    private SurfaceHosts host;
    Package(Vm vm, Obj peer) {}
    void init(Package other) {
      if (other == null) throw new Vm.Thrown(new NullPointerException());
      host = other.host;
    }
    int describeContents() { return 0; }
    void release() { host = null; }
    Obj getInputTransferToken() { return null; }
    void notifyDetachedFromWindow() {
      SurfaceHosts current = host;
      if (current != null) current.vm.framework.loopers.post(current.looper, Loopers.task(current::release), 0);
    }
    void notifyConfigurationChanged(Obj config) {
      SurfaceHosts current = host;
      if (current == null) return;
      current.vm.framework.loopers.post(current.looper, Loopers.task(() -> {
        Win target = current.window;
        if (target == null) return;
        target.root.vConfigured(config);
        target.systemUi();
      }), 0);
    }
  }

  static final class Params implements Hosts.Peer {
    private int width, height;
    private boolean focusable;
    private String title = "";
    Params(Vm vm, Obj peer) {}
    Params(int width, int height) { init(width, height, true); }
    void init(int width, int height, boolean focusable) {
      this.width = width;
      this.height = height;
      this.focusable = focusable;
    }
    int getWidth() { return width; }
    int getHeight() { return height; }
    boolean isFocusable() { return focusable; }
    String getTitle() { return title; }
    void setTitle(String value) { title = value; }
    private void apply(Lp.Window lp) {
      lp.init(width, height, 2, 0x01000000 | (focusable ? 0 : 8), -2);
      lp.fitTypes = 0;
      lp.setTitle(title);
    }
  }
}
