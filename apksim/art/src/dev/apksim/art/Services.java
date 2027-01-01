package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** The app's own services, started and bound on the main thread as a phone does it. No other app has one to offer. */
final class Services {
  static final String TYPE = "Landroid/app/Service;";
  private static final String BINDER = "Landroid/os/IBinder;", NOTE = "Landroid/app/Notification;", INTENT = Intents.TYPE;
  private static final String CONNECTION = "Landroid/content/ServiceConnection;", CONTEXT = "Landroid/content/Context;";

  private static final class Running {
    final String name;
    final Obj service;
    int lastStart, foreground, held;
    boolean started;
    final Map<Intents.Filter, Bound> bound = new LinkedHashMap<>();
    Running(String name, Obj service) { this.name = name; this.service = service; }
  }
  private static final class Bound {
    final Obj intent;
    Object binder;
    boolean asked, unbound, rebind;
    final List<Link> links = new ArrayList<>();
    Bound(Obj intent) { this.intent = intent; }
  }
  private record Link(Running running, Bound bound, Object connection, Object executor, boolean create) {}
  /** A binding without BIND_AUTO_CREATE made before its service was. */
  private record Waiting(String name, Obj intent, Object connection, Object executor) {}
  /** What a ServiceConnection was last given for each service. */
  private static final class Client {
    final List<Link> links = new ArrayList<>();
    final Map<String, Object> active = new LinkedHashMap<>();
    List<ServicePlugins.Endpoint> external;
    JsSandbox sandbox;
  }

  private final Vm vm;
  private final Map<String, Running> running = new LinkedHashMap<>();
  private final Map<Obj, Running> byService = new IdentityHashMap<>();
  private final Map<Object, Client> clients = new IdentityHashMap<>();
  private final List<Waiting> waiting = new ArrayList<>();
  // The service record keeps the first Intent per filter even if its waiting client unbinds.
  private final Map<String, Map<Intents.Filter, Bound>> pendingBinds = new LinkedHashMap<>();

  private Services(Vm vm) { this.vm = vm; }

  static Services of(Vm vm) { return vm.state(Services.class, Services::new); }

  private Info resolve(Obj intent) {
    Intents i = Intents.of(intent);
    if (i.component == null && i.packageName == null)
      throw new Vm.Thrown(new IllegalArgumentException("Service Intent must be explicit: " + i));
    var found = Packages.resolve(vm, intent, Kind.SERVICE, 0);
    return found.isEmpty() ? null : found.get(0).info();
  }

  private Running create(String name, Obj intent) {
    synchronized (this) {
      Running known = running.get(name);
      if (known != null) return known;
    }
    Obj service = Factory.make(vm, Kind.SERVICE, name, intent);
    Running made = new Running(name, service);
    synchronized (this) {
      var pending = pendingBinds.remove(name);
      if (pending != null) made.bound.putAll(pending);
      running.put(name, made);
      byService.put(service, made);
    }
    Obj base = vm.allocate(CONTEXT);
    if (vm.framework.manifest.appInfo() != null) Themes.set(service, vm.framework.manifest.appInfo().theme());
    vm.call(service, "attachBaseContext", "(" + CONTEXT + ")V", base);
    vm.call(service, "onCreate", "()V");
    List<Waiting> ready;
    synchronized (this) {
      ready = waiting.stream().filter(w -> w.name.equals(name)).toList();
      waiting.removeAll(ready);
    }
    for (Waiting w : ready) connect(made, w.intent, w.connection, w.executor, false);
    return made;
  }

  synchronized List<Obj> all() { return new ArrayList<>(byService.keySet()); }

  /** ActivityManager.RunningServiceInfo of each running service. */
  synchronized ArrayList<Object> infos(int max) {
    ArrayList<Object> all = new ArrayList<>();
    for (Running r : running.values()) {
      if (all.size() >= max) break;
      all.add(Beans.make(vm, "Landroid/app/ActivityManager$RunningServiceInfo;", "service", name(r), "pid", Processes.pid(),
          "uid", Processes.UID, "process", Processes.name(vm), "foreground", r.foreground != 0 ? 1 : 0, "started", r.started ? 1 : 0));
    }
    return all;
  }

  Obj start(Obj peer, boolean foreground) {
    if (vm.processes != null) {
      Obj remote = vm.processes.startService(peer, foreground);
      if (remote != null) return remote;
    }
    Info info = resolve(peer);
    if (info == null) return null;
    Obj intent = Intents.arrived(vm, Intents.copy(peer), vm.loaders.app());
    Component component = new Component(vm.framework.context.pkg, info.name());
    vm.framework.loopers.postMain(() -> {
      Running r = create(info.name(), intent);
      r.started = true;
      int id = ++r.lastStart;
      vm.call(r.service, "onStartCommand", "(" + INTENT + "II)I", intent, 0, id);
    });
    return Component.peer(component);
  }

  /** Starts a service on behalf of another process, marking it started before returning. */
  void startFromRemote(Obj peer, boolean foreground) {
    Info info = resolve(peer);
    if (info == null) return;
    Obj intent = Intents.arrived(vm, Intents.copy(peer), vm.loaders.app());
    java.util.concurrent.CompletableFuture<Void> marked = new java.util.concurrent.CompletableFuture<>();
    vm.framework.loopers.postMain(() -> {
      Running r = create(info.name(), intent);
      r.started = true;
      int id = ++r.lastStart;
      marked.complete(null);
      vm.call(r.service, "onStartCommand", "(" + INTENT + "II)I", intent, 0, id);
    });
    try { marked.get(5, java.util.concurrent.TimeUnit.SECONDS); }
    catch (Exception ignored) {}
  }

  /** The service of a job, kept until release(). On the main thread. */
  Obj hold(String name) {
    Running r = create(name, null);
    synchronized (this) { r.held++; }
    return r.service;
  }

  void release(Obj service) {
    Running r;
    synchronized (this) {
      r = byService.get(service);
      if (r != null) r.held--;
    }
    if (r != null) reap(r);
  }

  private boolean stop(Running r, int id) {
    if (r == null || id >= 0 && id != r.lastStart) return false;
    r.started = false;
    vm.framework.loopers.postMain(() -> reap(r));
    return true;
  }

  boolean stop(Obj intent) {
    if (vm.processes != null) {
      Boolean remote = vm.processes.stopService(intent);
      if (remote != null) return remote;
    }
    return stopLocal(intent);
  }

  boolean stopLocal(Obj intent) {
    Info info = resolve(intent);
    Running r;
    synchronized (this) { r = info == null ? null : running.get(info.name()); }
    return r != null && r.started && stop(r, -1);
  }

  synchronized String describe() {
    if (running.isEmpty()) return "";
    StringBuilder sb = new StringBuilder();
    for (Running r : running.values()) {
      if (sb.length() > 0) sb.append('\n');
      sb.append(r.name).append(r.started ? " started" : " bound");
    }
    return sb.toString();
  }

  /** Destroy a service that nobody started or holds with BIND_AUTO_CREATE. */
  private void reap(Running r) {
    synchronized (this) {
      if (running.get(r.name) != r || r.started || r.held > 0) return;
      for (Bound b : r.bound.values()) for (Link link : b.links) if (link.create) return;
      running.remove(r.name);
      byService.remove(r.service);
    }
    for (Bound b : r.bound.values()) for (Link link : List.copyOf(b.links)) {
      synchronized (this) { Client c = clients.get(link.connection); if (c != null) c.links.remove(link); }
      tell(link, null, true);
    }
    for (Bound b : r.bound.values()) if (b.asked && !b.unbound) vm.call(r.service, "onUnbind", "(" + INTENT + ")Z", b.intent);
    if (r.foreground != 0) foreground(vm, r.foreground, null);
    vm.call(r.service, "onDestroy", "()V");
    Broadcasts.of(vm).destroyed(r.service);
  }

  private Obj name(Running r) { return Component.peer(new Component(vm.framework.context.pkg, r.name)); }

  /** Android keeps the connection dispatcher even when no service accepted this bind. */
  private synchronized boolean refused(Object connection) {
    clients.computeIfAbsent(connection, k -> new Client());
    return false;
  }

  boolean bind(Obj peer, Object connection, long flags, Object executor) {
    if (connection == null) throw new Vm.Thrown(new IllegalArgumentException("connection is null"));
    if (vm.framework.plugins != null) {
      var binding = vm.framework.plugins.bind(peer);
      if (binding != null) {
        if (binding.permission() != null && vm.framework.context.permission(binding.permission()) != 0) {
          throw new Vm.Thrown(new SecurityException("Not allowed to bind to service " + binding.name().pkg()
              + "/" + binding.name().name() + ": requires " + binding.permission()));
        }
        if (binding.binder() == null) return refused(connection);
        Obj binder = Binders.external(vm, binding.binder());
        Obj name = Component.peer(binding.name().component());
        Client client;
        synchronized (this) {
          client = clients.computeIfAbsent(connection, k -> new Client());
          if (client.external == null) client.external = new ArrayList<>(1);
          client.external.add(binding.binder());
        }
        Tasks.execute(vm, executor, () -> {
          synchronized (this) { if (clients.get(connection) != client) return; }
          vm.call(connection, "onServiceConnected", "(" + Component.TYPE + BINDER + ")V", name, binder);
        });
        return true;
      }
    }
    Object[] own = vm.framework.guestPlugins == null ? null : vm.framework.guestPlugins.bind(peer);
    if (own != null) {
      if (own[1] == null) return refused(connection);
      Client client;
      synchronized (this) { client = clients.computeIfAbsent(connection, k -> new Client()); }
      Tasks.execute(vm, executor, () -> {
        synchronized (this) { if (clients.get(connection) != client) return; }
        vm.call(connection, "onServiceConnected", "(" + Component.TYPE + BINDER + ")V", own[0], own[1]);
      });
      return true;
    }
    Component component = Intents.of(peer).component;
    if (JsSandbox.COMPONENT.equals(component)) {
      var engine = JsSandbox.engine();
      if (engine == null) return refused(connection);
      Client client;
      synchronized (this) {
        client = clients.computeIfAbsent(connection, k -> new Client());
        if (client.sandbox != null) return true;
        client.sandbox = new JsSandbox(vm, engine, () -> Tasks.execute(vm, executor, () -> {
          synchronized (this) { if (clients.get(connection) != client) return; }
          vm.call(connection, "onServiceDisconnected", "(" + Component.TYPE + ")V", Component.peer(component));
        }));
      }
      Tasks.execute(vm, executor, () -> {
        synchronized (this) { if (clients.get(connection) != client) return; }
        vm.call(connection, "onServiceConnected", "(" + Component.TYPE + BINDER + ")V",
            Component.peer(component), client.sandbox.binder);
      });
      return true;
    }
    Obj wearBinder = ArtWearTiles.systemBinder(vm, peer);
    if (wearBinder != null) {
      Obj name = Component.peer(new Component("com.google.android.wearable.app", "dev.apksim.TileUpdates"));
      Client client;
      synchronized (this) { client = clients.computeIfAbsent(connection, k -> new Client()); }
      Tasks.execute(vm, executor, () -> {
        synchronized (this) { if (clients.get(connection) != client) return; }
        vm.call(connection, "onServiceConnected", "(" + Component.TYPE + BINDER + ")V", name, wearBinder);
      });
      return true;
    }
    if (vm.processes != null && vm.processes.bindService(peer, connection, flags, executor)) return true;
    return bindLocal(peer, connection, flags, executor);
  }

  /** A binding of another process ({@link ArtProcesses}), in place of its ServiceConnection. */
  interface Listener { void heard(int what, Object binder); }
  static final int CONNECTED = 40, DISCONNECTED = 41, DIED = 42, NULL = 43;

  boolean bindLocal(Obj peer, Object connection, long flags, Object executor) {
    Info info = resolve(peer);
    if (info == null) return refused(connection);
    Obj intent = Intents.arrived(vm, Intents.copy(peer), vm.loaders.app());
    boolean create = (flags & 1) != 0;
    synchronized (this) { clients.computeIfAbsent(connection, k -> new Client()); }
    vm.framework.loopers.postMain(() -> {
      Running r;
      synchronized (this) {
        if (!clients.containsKey(connection)) return; // unbound before it was connected
        r = running.get(info.name());
        if (r == null && !create) {
          pendingBinds.computeIfAbsent(info.name(), k -> new LinkedHashMap<>())
              .computeIfAbsent(Intents.of(intent).filter(), k -> new Bound(intent));
          waiting.add(new Waiting(info.name(), intent, connection, executor));
          return;
        }
      }
      if (r == null) r = create(info.name(), intent);
      connect(r, intent, connection, executor, create);
      reap(r); // unless its onCreate unbound the connection, this binding holds it
    });
    return true;
  }

  private void connect(Running r, Obj intent, Object connection, Object executor, boolean create) {
    Bound b = r.bound.computeIfAbsent(Intents.of(intent).filter(), k -> new Bound(intent));
    Link link = new Link(r, b, connection, executor, create);
    synchronized (this) {
      Client c = clients.get(connection);
      if (c == null) return;
      c.links.add(link);
      b.links.add(link);
    }
    if (!b.asked) {
      b.asked = true;
      b.binder = vm.call(r.service, "onBind", "(" + INTENT + ")" + BINDER, b.intent);
    } else if (b.unbound && b.rebind) vm.call(r.service, "onRebind", "(" + INTENT + ")V", intent);
    b.unbound = false;
    tell(link, b.binder, false);
  }

  /** What the connection hears of its service. One that has this binder of the service already hears nothing. */
  private void tell(Link link, Object binder, boolean dead) {
    Object to = link.connection;
    if (to instanceof Listener client) { // each of its own connections hears of it as below
      client.heard(dead ? DIED : binder == null ? NULL : CONNECTED, dead ? null : binder);
      return;
    }
    Obj name = name(link.running);
    String one = "(" + Component.TYPE + ")V";
    Tasks.execute(vm, link.executor, () -> {
      Object old;
      synchronized (this) {
        Client c = clients.get(to);
        if (c == null) return; // unbound since
        old = c.active.get(link.running.name);
        if (old != null && old == binder) return;
        if (binder != null) c.active.put(link.running.name, binder); else c.active.remove(link.running.name);
      }
      if (old != null) vm.call(to, "onServiceDisconnected", one, name);
      // Both optional callbacks have empty default implementations on ServiceConnection.
      if (dead) {
        if (vm.hasMethod(to, "onBindingDied", one)) vm.call(to, "onBindingDied", one, name);
      }
      else if (binder != null) vm.call(to, "onServiceConnected", "(" + Component.TYPE + BINDER + ")V", name, binder);
      else if (vm.hasMethod(to, "onNullBinding", one)) vm.call(to, "onNullBinding", one, name);
    });
  }

  void unbind(Object connection) {
    boolean remote = vm.processes != null && vm.processes.unbindService(connection);
    Client client;
    synchronized (this) {
      client = clients.remove(connection);
      waiting.removeIf(w -> w.connection == connection);
    }
    if (client == null) {
      if (remote) return;
      throw new Vm.Thrown(new IllegalArgumentException("Service not registered: " + connection));
    }
    unbindClient(client);
  }

  void unbindLocal(Object connection) {
    Client client;
    synchronized (this) {
      client = clients.remove(connection);
      waiting.removeIf(w -> w.connection == connection);
    }
    if (client != null) unbindClient(client);
  }

  private void unbindClient(Client client) {
    if (client.sandbox != null) client.sandbox.close();
    if (client.external != null) {
      for (ServicePlugins.Endpoint ext : List.copyOf(client.external)) {
        try { ext.onUnbind(); }
        catch (Throwable t) { System.err.println("[apksim] service plugin onUnbind failed: " + t); }
      }
    }
    vm.framework.loopers.postMain(() -> {
      for (Link link : List.copyOf(client.links)) {
        link.bound.links.remove(link);
        if (link.bound.links.isEmpty() && !link.bound.unbound) {
          link.bound.unbound = true;
          link.bound.rebind = (int) vm.call(link.running.service, "onUnbind", "(" + INTENT + ")Z", link.bound.intent) != 0;
        }
        reap(link.running);
      }
    });
  }

  static Object peek(Vm vm, Obj intent) {
    Services all = of(vm);
    Info info = all.resolve(intent);
    synchronized (all) {
      Running r = info == null ? null : all.running.get(info.name());
      Bound b = r == null ? null : r.bound.get(Intents.of(intent).filter());
      return b == null ? null : b.binder;
    }
  }

  synchronized List<Component> live() {
    return running.keySet().stream().map(n -> new Component(vm.framework.context.pkg, n)).toList();
  }

  /** The Context methods of this subject. */
  static Object context(Vm vm, String method, Object[] a) {
    int open = method.indexOf('(');
    Services all = of(vm);
    return switch (method.substring(0, open)) {
      case "startService" -> all.start((Obj) a[0], false);
      case "startForegroundService" -> all.start((Obj) a[0], true);
      case "stopService" -> all.stop((Obj) a[0]) ? 1 : 0;
      case "bindService", "bindServiceAsUser" -> {
        if (method.startsWith("bindServiceAsUser")) {
          if (a.length != 4) yield Platform.MISSING;
          if (!(a[3] instanceof Obj user) || user.data instanceof Integer id && id != 0)
            throw new Vm.Thrown(new SecurityException("cannot bind across users"));
        }
        boolean executor = method.contains("Ljava/util/concurrent/Executor;");
        Object flags = a[executor ? 1 : 2], connection = a[executor ? 3 : 1];
        long bits = flags instanceof Integer i ? i : (Long) ((Obj) flags).data;
        yield all.bind((Obj) a[0], connection, bits, executor ? a[2] : null) ? 1 : 0;
      }
      case "unbindService" -> { all.unbind(a[0]); yield null; }
      default -> Platform.MISSING;
    };
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals("Landroid/content/Context$BindServiceFlags;")) {
      if (method.startsWith("of(J)")) {
        Obj out = new Obj(owner);
        out.data = a[0];
        return out;
      }
      return method.equals("getValue()J") ? self.data : Platform.MISSING;
    }
    if (self == null) return Platform.MISSING;
    Services all = of(vm);
    if (owner.equals(WORK)) return work(vm, all, method, self, a);
    Running r;
    synchronized (all) { r = all.byService.get(self); }
    switch (method) {
      case "<init>()V", "onCreate()V", "onDestroy()V", "onLowMemory()V", "onTrimMemory(I)V", "onStart(" + INTENT + "I)V", "onRebind(" + INTENT + ")V",
           "onTaskRemoved(" + INTENT + ")V", "onTimeout(I)V", "onTimeout(II)V", "onConfigurationChanged(Landroid/content/res/Configuration;)V" -> { return null; }
      case "onStartCommand(" + INTENT + "II)I" -> {
        vm.call(self, "onStart", "(" + INTENT + "I)V", a[0], a[2]);
        return vm.framework.manifest != null && vm.framework.manifest.targetSdk() < 5 ? 0 : 1; // START_STICKY
      }
      case "onUnbind(" + INTENT + ")Z" -> { return 0; }
      case "getApplication()Landroid/app/Application;" -> { return vm.framework.app; }
      case "stopSelf()V" -> { all.stop(r, -1); return null; }
      case "stopSelf(I)V" -> { all.stop(r, (int) a[0]); return null; }
      case "stopSelfResult(I)Z" -> { return all.stop(r, (int) a[0]) ? 1 : 0; }
      case "startForeground(I" + NOTE + ")V", "startForeground(I" + NOTE + "I)V" -> {
        if ((int) a[0] == 0 || a[1] == null) throw new Vm.Thrown(new IllegalArgumentException("null notification or id 0"));
        Info info = r == null ? null : vm.framework.manifest.component(Kind.SERVICE, r.name);
        if (info != null && vm.framework.manifest.targetSdk() >= 34 && info.number("foregroundServiceType", 0) == 0)
          throw Platform.error(vm, "Landroid/app/MissingForegroundServiceTypeException;",
              "Starting FGS without a type  callerApp=" + vm.framework.context.pkg + " targetSDK=" + vm.framework.manifest.targetSdk());
        if (r != null) r.foreground = (int) a[0];
        foreground(vm, (int) a[0], (Obj) a[1]);
        return null;
      }
      case "stopForeground(Z)V", "stopForeground(I)V" -> {
        if (r == null || r.foreground == 0) return null;
        if (((int) a[0] & 1) != 0) foreground(vm, r.foreground, null); // true, or STOP_FOREGROUND_REMOVE
        else vm.call(vm.framework.context.instance(NOTES), "detach", "(I)V", r.foreground);
        r.foreground = 0;
        return null;
      }
      case "getForegroundServiceType()I" -> {
        return r == null || r.foreground == 0 ? 0 : vm.framework.manifest.component(Kind.SERVICE, r.name).number("foregroundServiceType", 0);
      }
    }
    return Platform.MISSING;
  }

  private static final String NOTES = "Landroid/app/NotificationManager;";

  /** Shows a foreground service's notification, or takes it down (null). */
  private static void foreground(Vm vm, int id, Obj notification) {
    vm.call(vm.framework.context.instance(NOTES), "foreground", "(I" + NOTE + ")V", id, notification);
  }

  /** IntentService: one worker thread that handles each start in turn, then stops the service. */
  static final String WORK = "Landroid/app/IntentService;";
  private record Worker(Obj thread, Obj handler) {}
  private final Map<Obj, Object> workers = new IdentityHashMap<>();

  private static Object work(Vm vm, Services all, String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(Ljava/lang/String;)V" -> { synchronized (all) { all.workers.put(self, String.valueOf(a[0])); } return null; }
      case "setIntentRedelivery(Z)V" -> { return null; } // only matters when the system kills the process midway
      case "onCreate()V" -> {
        Obj thread = vm.allocate(Loopers.THREAD), handler = vm.allocate(Loopers.HANDLER);
        vm.call(thread, "<init>", "(Ljava/lang/String;)V", "IntentService[" + all.workers.get(self) + "]");
        vm.call(thread, "start", "()V");
        vm.call(handler, "<init>", "(Landroid/os/Looper;)V", vm.call(thread, "getLooper", "()Landroid/os/Looper;"));
        synchronized (all) { all.workers.put(self, new Worker(thread, handler)); }
        return null;
      }
      case "onStartCommand(" + INTENT + "II)I" -> { vm.call(self, "onStart", "(" + INTENT + "I)V", a[0], a[2]); return 2; } // START_NOT_STICKY
      case "onStart(" + INTENT + "I)V" -> {
        Worker w = (Worker) all.workers.get(self);
        Tasks.post(vm, w.handler, () -> {
          vm.call(self, "onHandleIntent", "(" + INTENT + ")V", a[0]);
          vm.call(self, "stopSelf", "(I)V", a[1]);
        });
        return null;
      }
      case "onDestroy()V" -> {
        Object w;
        synchronized (all) { w = all.workers.remove(self); }
        if (w instanceof Worker worker) vm.call(worker.thread, "quit", "()Z");
        return null;
      }
      case "onBind(" + INTENT + ")" + BINDER -> { return null; }
    }
    return Platform.MISSING;
  }
}
