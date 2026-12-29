package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.net.*;
import java.util.*;
import java.util.concurrent.TimeUnit;
import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * Endpoints inside one device. With --adb a Java ServerSocket uses a guest port, even when offline.
 * Never connect to a host socket by port number: another app (including adb itself) may own that port.
 */
final class AdbListeners {
  static final String SERVER = "Landroid/net/LocalServerSocket;", SOCKET = "Landroid/net/LocalSocket;",
      ADDRESS = "Landroid/net/LocalSocketAddress;", CREDENTIALS = "Landroid/net/Credentials;";
  private static final String NS = "Landroid/net/LocalSocketAddress$Namespace;";
  private static final InetAddress LOOP = InetAddress.getLoopbackAddress();
  private final Map<Object, Listener> listeners = new HashMap<>();
  private int port = 32768;
  private boolean enabled;

  private static AdbListeners of(Vm vm) { return vm.state(AdbListeners.class, unused -> new AdbListeners()); }
  static void enable(Vm vm) { of(vm).enabled = true; }
  static boolean enabled(Vm vm) { return of(vm).enabled; }

  /** Retain GuestNet's checks for any host socket. Resolve this only if an app uses a listener. */
  static Core.Op server(String name, String desc, Core.Op guarded) {
    if (name.equals("<init>") && !Set.of("()V", "(I)V", "(II)V", "(IILjava/net/InetAddress;)V").contains(desc))
      return guarded;
    if (name.equals("bind") && !desc.equals("(Ljava/net/SocketAddress;)V") && !desc.equals("(Ljava/net/SocketAddress;I)V"))
      return guarded;
    Core.Op library = Core.library(ServerSocket.class, "Ljava/net/ServerSocket;", name, desc);
    Core.Op ordinary = guarded == null ? library : guarded;
    return (vm, self, a) -> {
      AdbListeners device = of(vm);
      if (!device.enabled) return ordinary.call(vm, self, a);
      if (name.equals("bind"))
        return ((self instanceof Obj o ? o.data : self) instanceof Listener ? library : ordinary).call(vm, self, a);
      Listener listener = device.new Listener(vm);
      if (a.length != 0) {
        InetAddress ip = a.length == 3 ? (InetAddress) vm.bridge.toHost(a[2], InetAddress.class) : null;
        listener.bind(new InetSocketAddress(ip, (int) a[0]), a.length >= 2 ? (int) a[1] : 50);
      }
      ((Obj) self).data = listener;
      return null;
    };
  }

  private int free() throws BindException {
    for (int i = 32768; i < 61000; i++) {
      int p = port++;
      if (port >= 61000) port = 32768;
      if (!listeners.containsKey(p)) return p;
    }
    throw new BindException("No guest ports available");
  }

  private record Peer(ArmSockets.Joined end, boolean shell) {}

  private final class Listener extends ServerSocket {
    final Vm vm;
    private final ArrayDeque<Peer> pending = new ArrayDeque<>();
    private volatile Object key;
    private volatile InetSocketAddress bound;
    private int limit;
    private volatile int timeout;
    private volatile boolean closed;

    Listener(Vm vm) throws IOException { this.vm = vm; }

    void register(Object name, int backlog) throws IOException {
      synchronized (AdbListeners.this) {
        if (closed || key != null) throw new SocketException("Socket closed or already bound");
        if (listeners.putIfAbsent(name, this) != null) throw new BindException("Address already in use");
        key = name;
        limit = backlog <= 0 ? 50 : Math.min(128, backlog);
      }
    }

    @Override public void bind(SocketAddress where, int backlog) throws IOException {
      if (where == null) where = new InetSocketAddress(0);
      if (!(where instanceof InetSocketAddress at) || at.isUnresolved()) throw new BindException("Invalid address");
      if (!at.getAddress().isAnyLocalAddress() && !at.getAddress().isLoopbackAddress())
        throw new BindException("Cannot assign requested address");
      if (vm.framework.manifest != null && vm.framework.context.permission("android.permission.INTERNET") != 0)
        throw new BindException("Permission denied");
      synchronized (AdbListeners.this) {
        int number = at.getPort() == 0 ? free() : at.getPort();
        register(number, backlog);
        bound = new InetSocketAddress(at.getAddress(), number);
      }
    }
    @Override public void bind(SocketAddress where) throws IOException { bind(where, 50); }
    @Override public boolean isBound() { return key != null; }
    @Override public boolean isClosed() { return closed; }
    @Override public int getLocalPort() { return bound == null ? -1 : bound.getPort(); }
    @Override public InetAddress getInetAddress() { return bound == null ? null : bound.getAddress(); }
    @Override public SocketAddress getLocalSocketAddress() { return bound; }
    @Override public void setSoTimeout(int ms) throws SocketException {
      if (closed) throw new SocketException("Socket closed");
      if (ms < 0) throw new IllegalArgumentException("Negative timeout");
      timeout = ms;
    }
    @Override public int getSoTimeout() { return timeout; }
    @Override public Socket accept() throws IOException { return new GuestSocket(vm, next().end()); }

    Peer next() throws IOException {
      synchronized (AdbListeners.this) {
        if (key == null) throw new SocketException("Not bound");
        int ms = timeout;
        long until = System.nanoTime() + ms * 1_000_000L;
        while (!closed && !vm.threads.closed) {
          if (!pending.isEmpty()) return pending.remove();
          long left = ms == 0 ? 100_000_000L : until - System.nanoTime();
          if (left <= 0) throw new SocketTimeoutException("Accept timed out");
          try { TimeUnit.NANOSECONDS.timedWait(AdbListeners.this, Math.min(left, 100_000_000L)); }
          catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new SocketException("Accept interrupted"); }
        }
        throw new SocketException("Socket closed");
      }
    }

    @Override public void close() throws IOException {
      synchronized (AdbListeners.this) {
        closed = true;
        listeners.remove(key, this);
        while (!pending.isEmpty()) pending.remove().end().close();
        AdbListeners.this.notifyAll();
      }
      super.close();
    }
  }

  private synchronized ArmSockets.Joined connect(Object key, InetSocketAddress at, boolean shell) throws IOException {
    Listener server = listeners.get(key);
    if (server == null) return null;
    if (server.pending.size() >= server.limit) throw new ConnectException("Listener busy");
    int source = free();
    Object lock = new Object();
    ArmLooper.Pipe[] pair = ArmLooper.pair();
    server.pending.add(new Peer(new ArmSockets.Joined(lock, pair[1], new InetSocketAddress(at.getAddress(), source), at.getPort()), shell));
    notifyAll();
    return new ArmSockets.Joined(lock, pair[0], at, source);
  }

  static ArmSockets.Joined join(Vm vm, InetSocketAddress at) throws IOException {
    if (at.isUnresolved() || !(at.getAddress().isLoopbackAddress() || at.getAddress().isAnyLocalAddress())) return null;
    return of(vm).connect(at.getPort(), at, false);
  }

  /** Never resolve a host name or interpret a host path in an adb OPEN packet. */
  static Socket forward(Vm vm, String service) throws IOException {
    String name = null;
    int port = 0;
    if (service.startsWith("tcp:")) {
      String value = service.substring(4);
      if (!value.matches("[0-9]{1,5}") || (port = Integer.parseInt(value)) < 1 || port > 65535)
        throw new ConnectException("Invalid guest port");
    } else if (service.startsWith("localabstract:")) {
      name = service.substring("localabstract:".length());
      validate(name);
    } else throw new ConnectException("Unsupported destination");
    InetSocketAddress at = new InetSocketAddress(LOOP, port);
    ArmSockets.Joined end = of(vm).connect(name == null ? port : name, at, true);
    ArmRuntime arm = vm.natives.started();
    if (end == null && arm != null) end = arm.libc.looper.net.forward(at, name);
    if (end == null) throw new ConnectException("Connection refused");
    return new GuestSocket(vm, end);
  }

  private static void validate(String name) throws IOException {
    if (name.isEmpty() || name.indexOf(0) >= 0 || name.getBytes(UTF_8).length > 107) throw new IOException("Invalid abstract name");
  }

  private record Accepted(GuestSocket socket, String name, int uid) {}
  private record Credentials(int pid, int uid, int gid) {}

  static Object local(Vm vm, String type, String key, Obj self, Object[] args) {
    try {
      AdbListeners device = of(vm);
      if (type.equals(SERVER)) {
        switch (key) {
          case "<init>(Ljava/lang/String;)V" -> {
            String name = (String) Objects.requireNonNull(args[0]);
            validate(name);
            Listener listener = device.new Listener(vm);
            listener.register(name, 50);
            self.data = listener;
            return null;
          }
          case "accept()" + SOCKET -> {
            Listener listener = (Listener) self.data;
            Peer peer = listener.next();
            Obj result = vm.allocate(SOCKET);
            result.data = new Accepted(new GuestSocket(vm, peer.end()), (String) listener.key, peer.shell() ? 2000 : Processes.UID);
            return result;
          }
          case "close()V" -> { ((Listener) self.data).close(); return null; }
          case "getLocalSocketAddress()" + ADDRESS -> {
            return vm.construct(ADDRESS, "(Ljava/lang/String;)V", ((Listener) self.data).key);
          }
          default -> { return Platform.MISSING; }
        }
      }
      if (type.equals(ADDRESS)) {
        return switch (key) {
          case "<init>(Ljava/lang/String;)V", "<init>(Ljava/lang/String;" + NS + ")V" -> {
            if (args.length == 2 && !"ABSTRACT".equals(((Obj) args[1]).data)) yield Platform.MISSING;
            self.data = Objects.requireNonNull(args[0]);
            yield null;
          }
          case "getName()Ljava/lang/String;" -> self.data;
          case "getNamespace()" + NS -> vm.framework.graphics.constant(NS, "ABSTRACT");
          default -> Platform.MISSING;
        };
      }
      if (type.equals(CREDENTIALS)) {
        return switch (key) {
          case "<init>(III)V" -> { self.data = new Credentials((int) args[0], (int) args[1], (int) args[2]); yield null; }
          case "getUid()I" -> ((Credentials) self.data).uid;
          case "getPid()I" -> ((Credentials) self.data).pid;
          case "getGid()I" -> ((Credentials) self.data).gid;
          default -> Platform.MISSING;
        };
      }
      if (key.equals("<init>()V") || key.equals("<init>(I)V") && (int) args[0] == 2) {
        self.data = new Accepted(new GuestSocket(vm), null, Processes.UID);
        return null;
      }
      if (!(self.data instanceof Accepted peer)) return Platform.MISSING;
      GuestSocket socket = peer.socket;
      return switch (key) {
        case "connect(" + ADDRESS + ")V" -> {
          if (socket.isClosed() || socket.isConnected()) throw new SocketException("Socket closed or connected");
          String name = (String) ((Obj) args[0]).data;
          validate(name);
          ArmSockets.Joined end = device.connect(name, new InetSocketAddress(LOOP, 0), false);
          if (end == null) throw new ConnectException("Connection refused");
          socket.close();
          self.data = new Accepted(new GuestSocket(vm, end), null, Processes.UID);
          yield null;
        }
        case "getLocalSocketAddress()" + ADDRESS -> peer.name == null ? null : vm.construct(ADDRESS, "(Ljava/lang/String;)V", peer.name);
        case "getPeerCredentials()" + CREDENTIALS -> {
          if (!socket.isConnected() || socket.isClosed()) throw new SocketException("Not connected");
          yield vm.construct(CREDENTIALS, "(III)V", Processes.pid(), peer.uid, peer.uid);
        }
        case "getInputStream()Ljava/io/InputStream;" -> socket.getInputStream();
        case "getOutputStream()Ljava/io/OutputStream;" -> socket.getOutputStream();
        case "setSoTimeout(I)V" -> { socket.setSoTimeout((int) args[0]); yield null; }
        case "getSoTimeout()I" -> socket.getSoTimeout();
        case "isConnected()Z", "isBound()Z" -> socket.isConnected() ? 1 : 0;
        case "shutdownInput()V" -> { socket.shutdownInput(); yield null; }
        case "shutdownOutput()V" -> { socket.shutdownOutput(); yield null; }
        case "close()V" -> { socket.close(); yield null; }
        default -> Platform.MISSING;
      };
    } catch (IOException failure) { throw new Vm.Thrown(failure); }
  }
}
