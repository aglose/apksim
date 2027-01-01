package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** HardwareRenderer plays the recorded node into a Surface synchronously, on the caller's thread. */
final class SurfaceRenderer implements Hosts.Peer {
  static final String REQUEST = "Landroid/graphics/HardwareRenderer$FrameRenderRequest;";
  private final Vm vm;
  private GuestSurface target;
  private RenderNodes.Node root;
  private boolean stopped, opaque = true;

  SurfaceRenderer(Vm vm, Obj peer) { this.vm = vm; }
  static boolean isDrawingEnabled(Vm vm) { return vm.framework.drawingEnabled; }
  static void setDrawingEnabled(Vm vm, boolean enabled) {
    vm.framework.drawingEnabled = enabled;
    if (enabled) vm.framework.surfacePosted();
  }

  void setSurface(Obj surface) {
    GuestSurface s = surface != null && surface.data instanceof GuestSurface to ? to : null;
    if (surface != null && (s == null || !s.valid() || s.readerFormat == 35 || s.readerFormat == 256))
      throw new Vm.Thrown(new IllegalArgumentException("Surface is not drawable"));
    target = s; // the app's Surface may let go of it meanwhile
  }
  void setContentRoot(Obj node) { root = node == null ? null : (RenderNodes.Node) node.data; }
  void clearContent() { root = null; }
  void setOpaque(boolean value) { opaque = value; }
  boolean isOpaque() { return opaque; }
  void start() { stopped = false; }
  void stop() { stopped = true; }
  void destroy() { target = null; root = null; }

  Obj createRenderRequest() {
    Obj request = vm.allocate(REQUEST);
    request.data = new Request(request);
    return request;
  }

  final class Request implements Hosts.Peer {
    private final Obj peer;
    private Object executor, callback;
    Request(Obj peer) { this.peer = peer; }

    // There is no separate presentation queue. A frame is visible by the time syncAndDraw returns.
    Obj setWaitForPresent(boolean wait) { return peer; }
    Obj setVsyncTime(long time) { return peer; }
    Obj setFrameCommitCallback(Object executor, Object callback) {
      this.executor = executor;
      this.callback = callback;
      return peer;
    }

    int syncAndDraw() {
      if (stopped || !isDrawingEnabled(vm)) return 4; // SYNC_CONTEXT_IS_STOPPED
      if (target == null || !target.render(root))
        return 2; // SYNC_LOST_SURFACE_REWARD_IF_FOUND
      if (callback != null) {
        Object action = callback;
        callback = null;
        vm.call(executor, "execute", "(Ljava/lang/Runnable;)V", action);
      }
      return 0;
    }
  }
}
