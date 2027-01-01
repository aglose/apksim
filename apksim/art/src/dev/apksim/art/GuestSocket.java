package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.*;
import java.util.Objects;

/**
 * The app's java.net.Socket. A connection to a loopback port on which the app's own native code listens stays inside
 * the VM, as that listener does, with or without a network. During replay, HTTP clients speak to an in-memory stream.
 */
final class GuestSocket extends Socket {
  private final Vm vm;
  private ArmSockets.Joined end;
  ReplayWire wire;
  private Traffic traffic;
  private String logicalHost;
  private int logicalPort;
  private volatile boolean closed;
  private boolean noInput, noOutput;

  GuestSocket(Vm vm) { this.vm = vm; }
  GuestSocket(Vm vm, ArmSockets.Joined end) { this.vm = vm; this.end = end; }
  GuestSocket(Vm vm, Proxy proxy) { super(proxy); this.vm = vm; }

  /** Whether the app's native code listens there. */
  static boolean inside(Vm vm, Object to) {
    ArmRuntime arm = vm.natives.started();
    return arm != null && to instanceof InetSocketAddress at && at.getAddress() != null && arm.libc.looper.net.listens(at);
  }

  static void install(HostHooks.Table t) {
    String socket = "Ljava/net/Socket;", address = "Ljava/net/InetAddress;", string = "Ljava/lang/String;";
    t.on(socket, "<init>()V", (vm, self, a) -> { ((Vm.Obj) self).data = new GuestSocket(vm); return null; });
    t.on(socket, "<init>(Ljava/net/Proxy;)V", (vm, self, a) -> { ((Vm.Obj) self).data = new GuestSocket(vm, (Proxy) vm.bridge.toHost(a[0], Proxy.class)); return null; });
    t.on("Ljavax/net/SocketFactory;", "createSocket()" + socket, (vm, self, a) -> {
      Socket made = ((javax.net.SocketFactory) vm.bridge.toHost(self, javax.net.SocketFactory.class)).createSocket();
      if (made.getClass() != Socket.class) return made; // a factory of another kind
      made.close();
      return new GuestSocket(vm);
    });
    for (String host : new String[]{string, address}) {
      t.on(socket, "<init>(" + host + "I)V", (vm, self, a) -> { ((Vm.Obj) self).data = to(vm, a[0], (int) a[1]); return null; });
      t.on("Ljavax/net/SocketFactory;", "createSocket(" + host + "I)" + socket, (vm, self, a) -> {
        var factory = (javax.net.SocketFactory) vm.bridge.toHost(self, javax.net.SocketFactory.class);
        if (factory instanceof javax.net.ssl.SSLSocketFactory ssl) return toSsl(vm, ssl, a[0], (int) a[1]);
        if (factory == javax.net.SocketFactory.getDefault()) return to(vm, a[0], (int) a[1]);
        if (!vm.network) throw GuestNet.unreachable(a[0]);
        return a[0] instanceof String name ? factory.createSocket(name, (int) a[1]) : factory.createSocket((InetAddress) vm.bridge.toHost(a[0], InetAddress.class), (int) a[1]);
      });
      t.on("Ljavax/net/ssl/SSLSocketFactory;", "createSocket(" + host + "I)" + socket, (vm, self, a) -> {
        var ssl = (javax.net.ssl.SSLSocketFactory) vm.bridge.toHost(self, javax.net.ssl.SSLSocketFactory.class);
        return toSsl(vm, ssl, a[0], (int) a[1]);
      });
    }
  }

  private static Socket toSsl(Vm vm, javax.net.ssl.SSLSocketFactory factory, Object host, int port) throws IOException {
    String name = host instanceof String s ? s : host == null ? "localhost" : ((InetAddress) vm.bridge.toHost(host, InetAddress.class)).getHostName();
    GuestSocket raw = to(vm, host, port);
    try {
      if (raw.wire != null) return new ReplayTls(vm, raw, name, port, true, factory);
      Socket ssl = factory.createSocket(raw, name, port, true);
      if (vm.net.observing()) vm.net.registerTap(ssl, name, port, true);
      return ssl;
    } catch (IOException | RuntimeException e) {
      try { raw.close(); } catch (IOException ignored) {}
      throw e;
    }
  }

  private static GuestSocket to(Vm vm, Object host, int port) throws IOException {
    InetAddress at = host instanceof String name ? GuestNet.addresses(vm, name)[0] : host == null ? InetAddress.getLoopbackAddress() : (InetAddress) vm.bridge.toHost(host, InetAddress.class);
    GuestSocket made = new GuestSocket(vm);
    made.connect(new InetSocketAddress(at, port));
    return made;
  }

  @Override public void connect(SocketAddress to, int timeout) throws IOException {
    if (closed || isClosed()) throw new SocketException("Socket closed");
    if (isConnected()) throw new SocketException("already connected");
    if (to instanceof InetSocketAddress at && (end = AdbListeners.join(vm, at)) != null) return;
    if (!inside(vm, to)) {
      if (to instanceof InetSocketAddress at) {
        String host = resolveLogicalHost(at);
        int port = at.getPort();
        if (vm.replay != null && Connectivity.track(vm, this)) {
          IOException recordedFail = vm.replay.connectFailure(host, port);
          if (recordedFail != null) {
            vm.net.noteFailure(host + ":" + port + " connect failed: " + recordedFail);
            throw recordedFail;
          }
          shape(timeout);
          logicalHost = host;
          logicalPort = port;
          wire = new ReplayWire(vm, at, false, this::getSoTimeout);
          return;
        }
        if (vm.network && vm.net.inspector.concerns(host) && Connectivity.track(vm, this)) {
          shape(timeout);
          logicalHost = host;
          logicalPort = port;
          wire = new ReplayWire(vm, at, true, this::getSoTimeout);
          return;
        }
        if (!vm.network || !Connectivity.track(vm, this)) {
          if (at.getAddress() != null && at.getAddress().isLoopbackAddress()) {
            IOException err = new ConnectException("failed to connect to " + to + ": connect failed: ECONNREFUSED (Connection refused)");
            vm.net.noteFailure(host + ":" + port + " connect failed: " + err);
            throw err;
          }
          IOException err = GuestNet.unreachable(to);
          vm.net.noteFailure(host + ":" + port + " connect failed: " + err);
          throw err;
        }
        GuestNetwork.Route mapped = vm.net.routeForHost(host);
        SocketAddress target = mapped != null
            ? new InetSocketAddress(mapped.host(), mapped.port() > 0 ? mapped.port() : port) : to;
        long startWall = System.currentTimeMillis(), t0 = System.nanoTime();
        try {
          super.connect(target, shape(timeout));
        } catch (IOException e) {
          vm.net.recordConnectFailure(host, port, e, startWall, (System.nanoTime() - t0) / 1_000_000L);
          throw e;
        }
        logicalHost = host;
        logicalPort = port;
        if (vm.net.observing()) vm.net.registerTap(this, host, port, false);
        return;
      }
      if (!vm.network || !Connectivity.track(vm, this)) {
        IOException err = GuestNet.unreachable(to);
        vm.net.noteFailure("connect failed: " + err);
        throw err;
      }
      super.connect(to, shape(timeout));
      return;
    }
    end = vm.natives.armRuntime().libc.looper.net.join((InetSocketAddress) to);
  }

  private String resolveLogicalHost(InetSocketAddress at) {
    if (at.getAddress() != null) {
      String mapped = vm.net.hostForAddress(at.getAddress());
      if (mapped != null) return mapped;
    }
    return at.getHostString();
  }
  @Override public void connect(SocketAddress to) throws IOException { connect(to, 0); }

  private int shape(int timeout) throws IOException {
    if (Connectivity.profile(vm) == dev.apksim.net.TrafficProfile.ONLINE) return timeout;
    traffic = new Traffic(vm);
    int left = traffic.connect(timeout);
    open();
    return left;
  }

  private void open() throws SocketException { if (closed) throw new SocketException("Socket closed"); }

  @Override public InputStream getInputStream() throws IOException {
    if (end == null) {
      open();
      InputStream in = wire == null ? super.getInputStream() : wire;
      return traffic == null ? in : traffic.input(in, getSoTimeout());
    }
    open();
    return new InputStream() {
      @Override public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
      }
      @Override public int read(byte[] to, int at, int length) throws IOException {
        Objects.checkFromIndexSize(at, length, to.length);
        if (length == 0) return 0;
        if (noInput) return -1;
        return end.read(to, at, length, getSoTimeout());
      }
      @Override public int available() throws IOException { open(); return end.available(); }
      @Override public void close() throws IOException { GuestSocket.this.close(); }
    };
  }
  @Override public OutputStream getOutputStream() throws IOException {
    if (end == null) {
      open();
      OutputStream out = wire == null ? super.getOutputStream() : wire.request;
      return traffic == null ? out : traffic.output(out);
    }
    open();
    return new OutputStream() {
      @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}, 0, 1); }
      @Override public void write(byte[] from, int at, int length) throws IOException {
        Objects.checkFromIndexSize(at, length, from.length);
        if (noOutput) throw new SocketException("Broken pipe");
        end.write(from, at, length);
      }
      @Override public void close() throws IOException { GuestSocket.this.close(); }
    };
  }
  @Override public void close() throws IOException {
    if (wire != null) wire.close();
    if (end != null && !closed) end.close();
    closed = true;
    super.close();
  }
  @Override public void shutdownInput() throws IOException { if (end == null) super.shutdownInput(); else { open(); noInput = true; } }
  @Override public void shutdownOutput() throws IOException {
    if (end == null) { super.shutdownOutput(); return; }
    open();
    noOutput = true;
    end.finish();
  }
  @Override public boolean isConnected() { return wire != null || end != null || super.isConnected(); }
  @Override public boolean isBound() { return wire != null || end != null || super.isBound(); }
  @Override public boolean isInputShutdown() { return end == null ? super.isInputShutdown() : noInput; }
  @Override public boolean isOutputShutdown() { return end == null ? super.isOutputShutdown() : noOutput; }
  @Override public InetAddress getInetAddress() { return wire != null ? wire.peer.getAddress() : end == null ? super.getInetAddress() : end.to.getAddress(); }
  @Override public int getPort() { return wire != null ? wire.peer.getPort() : end == null ? super.getPort() : end.to.getPort(); }
  @Override public SocketAddress getRemoteSocketAddress() { return wire != null ? wire.peer : end == null ? super.getRemoteSocketAddress() : end.to; }
  @Override public InetAddress getLocalAddress() { return end == null ? super.getLocalAddress() : end.to.getAddress(); }
  @Override public int getLocalPort() { return end == null ? super.getLocalPort() : end.port; }
  @Override public SocketAddress getLocalSocketAddress() { return end == null ? super.getLocalSocketAddress() : new InetSocketAddress(end.to.getAddress(), end.port); }
  @Override public String toString() {
    return end == null ? super.toString() : "Socket[address=" + end.to.getAddress() + ",port=" + end.to.getPort() + ",localPort=" + end.port + "]";
  }
}
