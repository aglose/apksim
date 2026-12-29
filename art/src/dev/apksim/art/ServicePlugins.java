package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URISyntaxException;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.BiConsumer;
import java.util.function.Consumer;

/**
 * Boundary between guest objects and local service plugins. Android classes used by a Java plugin
 * live in a separate loader. Neither these classes nor the plugin JARs enter the guest's class space.
 * One adapter per run, with a new Application (and normally new plugin loaders) per test.
 */
public final class ServicePlugins implements AutoCloseable {
  public record Name(String pkg, String name) {
    Component component() { return new Component(pkg, name); }
    static Name from(Component c) { return c == null ? null : new Name(c.pkg(), c.name()); }
  }
  public record FilterData(List<String> actions, List<String> categories, List<String> schemes,
      List<String> authorities, List<String> paths, List<String> pathPrefixes) {}
  public record Request(Name component, String action, String pkg, String type, String data,
      Set<String> categories, int flags, Map<String, Object> extras) {
    public Request(Name component, String action, String pkg, String type, String data,
        Set<String> categories, int flags) {
      this(component, action, pkg, type, data, categories, flags, Map.of());
    }
    static Request from(ServicePlugins host, Obj peer) {
      Intents i = Intents.of(peer);
      Map<String, Object> extras = i.extras == null ? Map.of() : host.exportExtras(i.extras);
      return new Request(Name.from(i.component), i.action, i.packageName, i.mimeType,
          i.data == null ? null : i.data.toString(),
          i.categories == null ? null : Set.copyOf(i.categories), i.flags, extras);
    }
  }
  public record Package(String pkg, long version, String versionName, int uid, int targetSdk,
      boolean enabled, int flags, List<byte[]> certificates) {
    public Package(String pkg, long version, String versionName, int uid, int targetSdk, boolean enabled) {
      this(pkg, version, versionName, uid, targetSdk, enabled, 0, List.of());
    }
  }
  public record Service(Name name, String permission, boolean exported, boolean enabled) {}
  public record Activity(Name name, String permission, boolean exported, boolean enabled) {}
  public record Binding(Name name, Endpoint binder, String permission) {
    public Binding(Name name, Endpoint binder) { this(name, binder, null); }
  }
  public record LocationData(String provider, double latitude, double longitude, float accuracy,
      long timeMs, long elapsedRealtimeNanos, boolean hasAltitude, double altitude,
      boolean hasSpeed, float speed, boolean hasBearing, float bearing) {}
  public record UriBox(String value) {}
  public record NamedParcel(String className, Consumer<Parcel> writer) {}
  public interface ParcelSnapshot {
    String className();
    void read(Consumer<Parcel> reader);
  }
  public interface ResultHandle {
    void send(int resultCode, Map<String, Object> extras);
  }
  public record MessageWire(int what, int arg1, int arg2, Object obj, Map<String, Object> data, BinderHandle replyTo) {}
  public interface FdBox extends AutoCloseable {
    InputStream openInputStream() throws IOException;
    OutputStream openOutputStream() throws IOException;
    byte[] readAllBytes() throws IOException;
    boolean isClosed();
    @Override void close() throws IOException;
  }
  public interface BinderHandle {
    String interfaceDescriptor();
    boolean isAlive();
    boolean transact(int code, Consumer<Parcel> data, Consumer<Parcel> reply, int flags) throws IOException;
    void linkToDeath(Runnable onDeath);
    boolean unlinkToDeath(Runnable onDeath);
  }
  public interface Endpoint {
    String descriptor();
    boolean transact(int code, Parcel data, Parcel reply, int flags) throws Exception;
    default void onUnbind() {}
  }
  public interface Parcel {
    Object call(String method, Object... args);
    Map<String, Object> readBundleData();
    void writeBundleData(Map<String, Object> data);
    Name readComponentName();
    void writeComponentName(Name name);
    String readUriString();
    void writeUriString(String uri);
    LocationData readLocationData();
    void writeLocationData(LocationData loc);
    FilterData readIntentFilterData();
    void writeIntentFilterData(FilterData filter);
    Request readIntentRequest();
    void writeIntentRequest(Request request);
    ResultHandle readResultHandle();
    MessageWire readMessageWire();
    void writeMessageWire(MessageWire msg);
    void writeCursorWindowData(int startPosition, int numColumns, List<Object[]> rows);
    FdBox readFileDescriptorBox();
    void writeFileDescriptorBox(FdBox fd);
    BinderHandle readBinderHandle();
    void writeEndpointBinder(Endpoint endpoint);
    void writeBinderHandle(BinderHandle handle);
    void writeExceptionValue(RuntimeException exception);
  }
  public interface Adapter extends AutoCloseable {
    void configure(ServicePlugins host, List<Path> paths) throws IOException;
    void install(String packageName);
    void reset();
    List<Package> packages();
    Package packageInfo(String pkg);
    Service serviceInfo(Name name);
    List<Service> services(String pkg);
    List<Service> query(Request request);
    Binding bind(Request request);
    @Override void close();
  }

  private final URLClassLoader loader;
  private final Adapter adapter;
  private volatile Vm vm;
  private boolean closed;
  private final List<AutoCloseable> vmCleanups = new ArrayList<>();
  private final List<Runnable> shutdownHooks = new ArrayList<>();

  private ServicePlugins(URLClassLoader loader, Adapter adapter) {
    this.loader = loader;
    this.adapter = adapter;
  }

  static ServicePlugins open(Vm vm, List<Path> paths) throws IOException {
    Path jar;
    try {
      jar = Path.of(ServicePlugins.class.getProtectionDomain().getCodeSource().getLocation().toURI()).resolveSibling("art-plugin.jar");
    } catch (URISyntaxException e) {
      throw new IOException("cannot find ART service plugin adapter", e);
    }
    if (!Files.isRegularFile(jar)) throw new IOException("missing " + jar + ", rebuild ART with plugin support");
    URLClassLoader loader = new URLClassLoader(new URL[]{jar.toUri().toURL()}, ServicePlugins.class.getClassLoader());
    try {
      Adapter adapter = loader.loadClass("dev.apksim.artbridge.PluginAdapter").asSubclass(Adapter.class).getConstructor().newInstance();
      ServicePlugins host = new ServicePlugins(loader, adapter);
      adapter.configure(host, paths);
      if (vm != null) host.attach(vm);
      return host;
    } catch (ReflectiveOperationException e) {
      loader.close();
      throw new IOException("cannot load ART service plugin adapter", e);
    } catch (IOException | RuntimeException | Error e) {
      loader.close();
      throw e;
    }
  }

  void attach(Vm vm) {
    if (closed || this.vm != null) throw new IllegalStateException("plugins already attached or closed");
    this.vm = vm;
    vm.framework.plugins = this;
  }

  void install() { adapter.install(vm.framework.context.pkg); }

  void reset() {
    if (vm == null) return;
    try {
      List<AutoCloseable> cleanups;
      synchronized (vmCleanups) {
        cleanups = new ArrayList<>(vmCleanups);
        vmCleanups.clear();
      }
      for (int i = cleanups.size() - 1; i >= 0; i--) {
        try { cleanups.get(i).close(); }
        catch (Throwable e) { System.err.println("[apksim] service plugin host cleanup failed: " + e); }
      }
      adapter.reset();
    } finally {
      vm.framework.plugins = null;
      vm = null;
    }
  }

  @Override public void close() {
    if (closed) return;
    closed = true;
    try {
      reset();
      adapter.close();
      List<Runnable> hooks;
      synchronized (shutdownHooks) {
        hooks = new ArrayList<>(shutdownHooks);
        shutdownHooks.clear();
      }
      for (Runnable r : hooks) {
        try { r.run(); } catch (Throwable e) { System.err.println("[apksim] plugin shutdown hook failed: " + e); }
      }
    } finally {
      try { loader.close(); } catch (IOException e) { System.err.println("[apksim] service adapter cleanup failed: " + e); }
    }
  }

  private void trackCleanup(AutoCloseable cleanup) {
    synchronized (vmCleanups) { vmCleanups.add(cleanup); }
  }

  // ---- Host capabilities exposed to artbridge ----

  public void post(Runnable task) {
    Vm current = vm;
    if (current != null) current.framework.loopers.postMain(task);
  }

  public void postDelayed(Runnable task, long delayMs) {
    Vm current = vm;
    if (current != null) current.framework.loopers.postMain(task, Math.max(0L, delayMs));
  }

  public boolean checkPermission(String permission) {
    Vm current = vm;
    return current != null && permission != null && current.framework.context.permission(permission) == 0;
  }

  public long elapsedRealtimeMs() {
    Vm current = vm;
    return current == null ? 0L : current.framework.now();
  }

  public long currentTimeMs() {
    return System.currentTimeMillis();
  }

  public void runWithCallingUid(int uid, Runnable action) {
    Binders.runWithCallingUid(uid, action);
  }

  public LocationData currentLocation() {
    Vm current = vm;
    if (current == null) return null;
    Locations.Point p = Locations.current(current);
    if (p == null) return null;
    return new LocationData("fused", p.latitude(), p.longitude(), 5f, p.time(), p.elapsed(),
        false, 0.0, false, 0f, false, 0f);
  }

  public AutoCloseable observeLocation(Consumer<LocationData> observer) {
    Vm current = vm;
    if (current == null) return () -> {};
    AutoCloseable reg = Locations.observe(current, p -> observer.accept(p == null ? null
        : new LocationData("fused", p.latitude(), p.longitude(), 5f, p.time(), p.elapsed(),
            false, 0.0, false, 0f, false, 0f)));
    trackCleanup(reg);
    return reg;
  }

  public FdBox createReadableFd(byte[] bytes) throws IOException {
    Vm current = vm;
    if (current == null) throw new IOException("VM not attached");
    return new GuestFd(current, Descriptors.output(current, bytes));
  }

  public FdBox[] createPipe() throws IOException {
    Vm current = vm;
    if (current == null) throw new IOException("VM not attached");
    Obj[] ends = Descriptors.pipeObjects(current);
    return new FdBox[]{new GuestFd(current, ends[0]), new GuestFd(current, ends[1])};
  }

  public FdBox openAppUri(String uri, String mode) throws IOException {
    Vm current = vm;
    if (current == null) throw new IOException("VM not attached");
    GuestUri parsed = new GuestUri(uri);
    Obj pfd;
    if ("file".equals(parsed.scheme()) && parsed.path() != null) {
      Obj file = current.construct("Ljava/io/File;", "(Ljava/lang/String;)V", parsed.path());
      pfd = Descriptors.open(current, file, Descriptors.parse(mode));
    } else {
      Obj resolver = (Obj) current.call(current.framework.app, "getContentResolver", "()Landroid/content/ContentResolver;");
      pfd = (Obj) current.call(resolver, "openFileDescriptor",
          "(" + GuestUri.TYPE + "Ljava/lang/String;)" + Descriptors.PFD, GuestUri.peer(parsed), mode);
    }
    if (pfd == null) throw new IOException("could not open URI: " + uri);
    return new GuestFd(current, pfd);
  }

  public List<Service> queryAppServices(Request request) {
    Vm current = vm;
    if (current == null) return List.of();
    Obj intent = toGuestIntent(current, request);
    List<Service> out = new ArrayList<>();
    for (Packages.Found f : Packages.resolve(current, intent, Kind.SERVICE, 0)) {
      Info info = f.info();
      out.add(new Service(new Name(current.framework.context.pkg, info.name()),
          info.attribute("permission"), info.exported(), Packages.of(current).enabled(info)));
    }
    return out;
  }

  public List<Name> queryAppReceivers(Request request) {
    Vm current = vm;
    if (current == null) return List.of();
    Obj intent = toGuestIntent(current, request);
    List<Name> out = new ArrayList<>();
    for (Packages.Found f : Packages.resolve(current, intent, Kind.RECEIVER, 0)) {
      out.add(new Name(current.framework.context.pkg, f.info().name()));
    }
    return out;
  }

  public List<Activity> queryAppActivities(Request request, boolean defaultOnly) {
    Vm current = vm;
    if (current == null) return List.of();
    Obj intent = toGuestIntent(current, request);
    int flags = defaultOnly ? 0x10000 : 0;
    List<Activity> out = new ArrayList<>();
    for (Packages.Found f : Packages.resolve(current, intent, Kind.ACTIVITY, flags)) {
      Info info = f.info();
      out.add(new Activity(new Name(current.framework.context.pkg, info.name()),
          info.attribute("permission"), info.exported(), Packages.of(current).enabled(info)));
    }
    return out;
  }

  public AutoCloseable bindAppService(Request request, Consumer<BinderHandle> onConnected,
      Runnable onDisconnected, Runnable onNullBinding) {
    Vm current = vm;
    if (current == null) return null;
    Obj intent = toGuestIntent(current, request);
    Obj connection = new Obj("Landroid/content/ServiceConnection;");
    connection.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.startsWith("onServiceConnected(") || key.startsWith("onServiceDisconnected(") || key.startsWith("onNullBinding(");
      }
      @Override public Object call(Vm v, String key, Object[] words) {
        if (key.startsWith("onServiceConnected(") && onConnected != null) {
          onConnected.accept(words[2] instanceof Obj b ? new GuestBinder(v, b) : null);
        } else if (key.startsWith("onServiceDisconnected(") && onDisconnected != null) {
          onDisconnected.run();
        } else if (key.startsWith("onNullBinding(") && onNullBinding != null) {
          onNullBinding.run();
        }
        return null;
      }
    };
    boolean ok = Services.of(current).bind(intent, connection, 1, null);
    if (!ok) return null;
    AutoCloseable unbind = () -> {
      try { Services.of(current).unbind(connection); } catch (Vm.Thrown ignored) {}
    };
    trackCleanup(unbind);
    return unbind;
  }

  public void sendBroadcast(Request request) {
    Vm current = vm;
    if (current == null) return;
    Obj intent = toGuestIntent(current, request);
    Broadcasts.of(current).send(intent, null, false, null, null, null);
  }

  public AutoCloseable registerReceiver(String action, Consumer<Request> onReceive) {
    Vm current = vm;
    if (current == null) return () -> {};
    AutoCloseable reg = Broadcasts.of(current).registerHost(action, intent -> onReceive.accept(Request.from(this, intent)));
    trackCleanup(reg);
    return reg;
  }

  public boolean startAppActivity(Request request) {
    Vm current = vm;
    if (current == null) return false;
    Obj intent = toGuestIntent(current, request);
    try {
      Launches.start(current, null, intent, -1);
      return true;
    } catch (RuntimeException e) {
      return false;
    }
  }

  public String[] stringArrayResource(String name) {
    Vm current = vm;
    if (current == null || name == null) return new String[0];
    try {
      Obj res = current.framework.context.instance("Landroid/content/res/Resources;");
      int id = (int) current.call(res, "getIdentifier",
          "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I", name, "array", current.framework.context.pkg);
      if (id == 0) return new String[0];
      Object arr = current.call(res, "getStringArray", "(I)[Ljava/lang/String;", id);
      return arr instanceof String[] s ? s : new String[0];
    } catch (RuntimeException e) {
      return new String[0];
    }
  }

  public boolean isWatch() {
    Vm current = vm;
    return current != null && current.framework.profile.watch();
  }

  public String deviceKind() {
    Vm current = vm;
    return current == null ? "phone" : current.framework.profile.kind();
  }

  public String systemProperty(String key) {
    return System.getProperty(key);
  }

  public void addShutdownHook(Runnable action) {
    synchronized (shutdownHooks) { shutdownHooks.add(action); }
  }

  // ---- Parcel & guest object bridging ----

  public Parcel obtain() {
    return parcel((Obj) Parcels.call(vm, Parcels.TYPE, "obtain()" + Parcels.TYPE, null, new Object[0]));
  }

  Parcel parcel(Obj peer) {
    if (peer == null) return null;
    Vm current = vm;
    return new GuestParcel(current, peer);
  }

  private final class GuestFd implements FdBox {
    final Vm targetVm;
    final Obj pfd;

    GuestFd(Vm targetVm, Obj pfd) {
      this.targetVm = targetVm;
      this.pfd = Objects.requireNonNull(pfd);
    }

    @Override public InputStream openInputStream() throws IOException {
      try { return Descriptors.hostInputStream(targetVm, pfd); }
      catch (Vm.Thrown e) { throw new IOException(e.getMessage(), e); }
    }

    @Override public OutputStream openOutputStream() throws IOException {
      try { return Descriptors.hostOutputStream(targetVm, pfd); }
      catch (Vm.Thrown e) { throw new IOException(e.getMessage(), e); }
    }

    @Override public byte[] readAllBytes() throws IOException {
      try (InputStream in = openInputStream()) {
        return in.readAllBytes();
      }
    }

    @Override public boolean isClosed() { return Descriptors.isClosed(pfd); }

    @Override public void close() throws IOException {
      try { Descriptors.close(targetVm, pfd); }
      catch (Vm.Thrown e) { throw new IOException(e.getMessage(), e); }
    }
  }

  private final class GuestBinder implements BinderHandle {
    final Vm targetVm;
    final Obj binder;

    GuestBinder(Vm targetVm, Obj binder) {
      this.targetVm = targetVm;
      this.binder = Objects.requireNonNull(binder);
    }

    @Override public String interfaceDescriptor() {
      Object d = targetVm.call(binder, "getInterfaceDescriptor", "()Ljava/lang/String;");
      return d instanceof String s ? s : null;
    }

    @Override public boolean isAlive() {
      return (int) targetVm.call(binder, "isBinderAlive", "()Z") != 0;
    }

    @Override public boolean transact(int code, Consumer<Parcel> dataWriter, Consumer<Parcel> replyReader, int flags)
        throws IOException {
      Obj data = (Obj) Parcels.call(targetVm, Parcels.TYPE, "obtain()" + Parcels.TYPE, null, new Object[0]);
      Obj reply = replyReader != null
          ? (Obj) Parcels.call(targetVm, Parcels.TYPE, "obtain()" + Parcels.TYPE, null, new Object[0])
          : null;
      try {
        if (dataWriter != null) dataWriter.accept(new GuestParcel(targetVm, data));
        Object ok = targetVm.call(binder, "transact",
            "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", code, data, reply, flags);
        if (reply != null) {
          Parcels.call(targetVm, Parcels.TYPE, "setDataPosition(I)V", reply, new Object[]{0});
          replyReader.accept(new GuestParcel(targetVm, reply));
        }
        return ok instanceof Integer i && i != 0;
      } catch (Vm.Thrown e) {
        if (e.value instanceof RuntimeException re) throw re;
        throw new IOException("guest binder transact failed: " + e.getMessage(), e);
      } finally {
        Parcels.call(targetVm, Parcels.TYPE, "recycle()V", data, new Object[0]);
        if (reply != null) Parcels.call(targetVm, Parcels.TYPE, "recycle()V", reply, new Object[0]);
      }
    }

    @Override public void linkToDeath(Runnable onDeath) {}
    @Override public boolean unlinkToDeath(Runnable onDeath) { return false; }

    @Override public boolean equals(Object o) { return o instanceof GuestBinder other && binder == other.binder; }
    @Override public int hashCode() { return System.identityHashCode(binder); }
  }

  private final class GuestParcel implements Parcel {
    final Vm current;
    final Obj peer;

    GuestParcel(Vm current, Obj peer) {
      this.current = current;
      this.peer = peer;
    }

    @Override public Object call(String method, Object... args) {
      try {
        Object answer = Parcels.call(current, Parcels.TYPE, method, peer, args);
        if (answer == Platform.MISSING) throw new UnsupportedOperationException("Parcel." + method);
        return answer;
      } catch (Vm.Thrown e) {
        if (e.value instanceof RuntimeException cause) throw cause;
        throw e;
      }
    }

    @Override public Map<String, Object> readBundleData() {
      Obj b = Parcels.of(peer).readBundle(current, Extras.BUNDLE, null);
      return b == null ? null : exportExtras(Extras.of(b));
    }

    @Override public void writeBundleData(Map<String, Object> data) {
      Obj b = data == null ? null : toGuestBundle(current, data);
      Parcels.of(peer).writeBundle(current, b);
    }

    @Override public Name readComponentName() {
      Object c = Parcels.of(peer).readPlatform(current, Component.TYPE);
      return c instanceof Obj o ? Name.from(Component.of(o)) : null;
    }

    @Override public void writeComponentName(Name name) {
      Parcels.write(current, Component.TYPE, Component.peer(name.component()), Parcels.of(peer), 0);
    }

    @Override public String readUriString() {
      Object u = Parcels.of(peer).readPlatform(current, GuestUri.TYPE);
      return u instanceof Obj o ? GuestUri.of(o).toString() : null;
    }

    @Override public void writeUriString(String uri) {
      if (uri == null) {
        Parcels.of(peer).writeInt(0);
      } else {
        Parcels.write(current, GuestUri.TYPE, GuestUri.parse(uri), Parcels.of(peer), 0);
      }
    }

    @Override public LocationData readLocationData() {
      Obj creator = (Obj) current.definition(Locations.LOCATION).staticValue("CREATOR");
      Obj l = (Obj) current.call(creator, "createFromParcel", "(" + Parcels.TYPE + ")Ljava/lang/Object;", peer);
      if (l == null) return null;
      return exportLocation(current, l);
    }

    @Override public void writeLocationData(LocationData loc) {
      Obj l = toGuestLocation(current, loc);
      current.call(l, "writeToParcel", "(" + Parcels.TYPE + "I)V", peer, 0);
    }

    @Override public FilterData readIntentFilterData() {
      Object o = Parcels.of(peer).readObject(current);
      if (!(o instanceof Obj obj) || !(obj.data instanceof ArtFilter f)) return null;
      return exportFilter(f);
    }

    @Override public void writeIntentFilterData(FilterData filter) {
      Obj o = new Obj(IntentFilters.TYPE);
      o.data = toArtFilter(filter);
      Parcels.of(peer).writeObject(o);
    }

    // Guests flatten Intent and Message fields into the parcel. Use the platform codecs in
    // both directions, including the Messenger reply, so subsequent reads stay aligned.
    @Override public Request readIntentRequest() {
      Object o = Parcels.of(peer).readPlatform(current, Intents.TYPE);
      return o instanceof Obj obj && obj.data instanceof Intents ? Request.from(ServicePlugins.this, obj) : null;
    }

    @Override public void writeIntentRequest(Request request) {
      Parcels.write(current, Intents.TYPE, toGuestIntent(current, request), Parcels.of(peer), 0);
    }

    @Override public ResultHandle readResultHandle() {
      Object o = Parcels.of(peer).readObject(current);
      return o instanceof Obj obj && obj.type.equals(Binders.RECEIVER) ? toResultHandle(current, obj) : null;
    }

    @Override public MessageWire readMessageWire() {
      Object o = Parcels.of(peer).readPlatform(current, Loopers.MESSAGE);
      return o instanceof Obj obj && obj.type.equals(Loopers.MESSAGE) ? exportMessage(current, obj) : null;
    }

    @Override public void writeMessageWire(MessageWire msg) {
      Parcels.write(current, Loopers.MESSAGE, toGuestMessage(current, msg), Parcels.of(peer), 0);
    }

    @Override public void writeCursorWindowData(int startPosition, int numColumns, List<Object[]> rows) {
      Obj w = current.construct(Cursors.WINDOW, "(Ljava/lang/String;)V", "portable");
      current.call(w, "setStartPosition", "(I)V", startPosition);
      current.call(w, "setNumColumns", "(I)Z", numColumns);
      int r = startPosition;
      for (Object[] row : rows) {
        if ((int) current.call(w, "allocRow", "()Z") == 0) {
          throw new IllegalStateException("CursorWindow full at row " + r);
        }
        for (int c = 0; c < row.length; c++) {
          Object v = row[c];
          int ok;
          if (v == null) ok = (int) current.call(w, "putNull", "(II)Z", r, c);
          else if (v instanceof byte[] bytes) ok = (int) current.call(w, "putBlob", "([BII)Z", bytes, r, c);
          else if (v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte)
            ok = (int) current.call(w, "putLong", "(JII)Z", ((Number) v).longValue(), r, c);
          else if (v instanceof Number num)
            ok = (int) current.call(w, "putDouble", "(DII)Z", Double.doubleToRawLongBits(num.doubleValue()), r, c);
          else ok = (int) current.call(w, "putString", "(Ljava/lang/String;II)Z", String.valueOf(v), r, c);
          if (ok == 0) {
            current.call(w, "freeLastRow", "()V");
            throw new IllegalStateException("CursorWindow cell too large at row " + r + " col " + c);
          }
        }
        r++;
      }
      Parcels.of(peer).writeObject(w);
    }

    @Override public FdBox readFileDescriptorBox() {
      Object o = Parcels.of(peer).readObject(current);
      if (!(o instanceof Obj obj)) return null;
      Obj dup = (Obj) current.call(obj, "dup", "()" + Descriptors.PFD);
      return new GuestFd(current, dup);
    }

    @Override public void writeFileDescriptorBox(FdBox fd) {
      if (fd == null) {
        Parcels.of(peer).writeObject(null);
      } else {
        Obj dup = (Obj) current.call(((GuestFd) fd).pfd, "dup", "()" + Descriptors.PFD);
        Parcels.of(peer).writeObject(dup);
      }
    }

    @Override public BinderHandle readBinderHandle() {
      Object o = Parcels.of(peer).readObject(current);
      return o instanceof Obj obj ? new GuestBinder(current, obj) : null;
    }

    @Override public void writeEndpointBinder(Endpoint endpoint) {
      Parcels.of(peer).writeObject(endpoint == null ? null : Binders.external(current, endpoint));
    }

    @Override public void writeBinderHandle(BinderHandle handle) {
      Parcels.of(peer).writeObject(handle == null ? null : ((GuestBinder) handle).binder);
    }

    @Override public void writeExceptionValue(RuntimeException exception) {
      Parcels.call(current, Parcels.TYPE, "writeException(Ljava/lang/Exception;)V", peer, new Object[]{exception});
    }
  }

  // ---- Guest <-> Host conversion helpers ----

  private Map<String, Object> exportExtras(Extras extras) {
    Map<String, Object> out = new LinkedHashMap<>();
    synchronized (extras.values) {
      extras.values.forEach((k, v) -> out.put(k, exportValue(vm, v)));
    }
    return out;
  }

  private Object exportValue(Vm current, Object raw) {
    Object value = Interpreter.identity(raw);
    if (value == null) return null;
    if (value instanceof String || value instanceof Number || value instanceof Boolean
        || value instanceof Character || value instanceof byte[] || value instanceof int[]
        || value instanceof long[] || value instanceof float[] || value instanceof double[]
        || value instanceof boolean[] || value instanceof String[]) {
      return value;
    }
    if (value instanceof List<?> list) {
      List<Object> converted = new ArrayList<>(list.size());
      for (Object item : list) converted.add(exportValue(current, item));
      return converted;
    }
    if (value instanceof Obj obj) {
      if (obj.data instanceof Extras nested) return exportExtras(nested);
      if (obj.data instanceof Intents) return Request.from(this, obj);
      if (obj.type.equals(Component.TYPE)) return Name.from(Component.of(obj));
      if (obj.type.equals(GuestUri.TYPE)) return new UriBox(GuestUri.of(obj).toString());
      if (obj.type.equals(Locations.LOCATION)) return exportLocation(current, obj);
      if (obj.type.equals(Descriptors.PFD)) return new GuestFd(current, obj);
      if (current.isInstance(obj, Binders.RECEIVER)) return toResultHandle(current, obj);
      if (obj.type.equals(Binders.MESSENGER) && obj.data instanceof Obj b) return new GuestBinder(current, b);
      if (current != null && current.isInstance(obj, Binders.IBINDER)) return new GuestBinder(current, obj);
      if (current != null && current.isInstance(obj, Parcels.PARCELABLE)) {
        String className = obj.type.substring(1, obj.type.length() - 1).replace('/', '.');
        return new ParcelSnapshot() {
          @Override public String className() { return className; }
          @Override public void read(Consumer<Parcel> reader) {
            Obj tmp = (Obj) Parcels.call(current, Parcels.TYPE, "obtain()" + Parcels.TYPE, null, new Object[0]);
            try {
              current.call(obj, "writeToParcel", "(" + Parcels.TYPE + "I)V", tmp, 0);
              Parcels.call(current, Parcels.TYPE, "setDataPosition(I)V", tmp, new Object[]{0});
              reader.accept(new GuestParcel(current, tmp));
            } finally {
              Parcels.call(current, Parcels.TYPE, "recycle()V", tmp, new Object[0]);
            }
          }
        };
      }
    }
    return value;
  }

  private Obj toGuestBundle(Vm current, Map<String, Object> data) {
    Extras extras = new Extras();
    data.forEach((k, v) -> extras.values.put(k, toGuestValue(current, v)));
    return Extras.peer(extras);
  }

  @SuppressWarnings("unchecked")
  private Object toGuestValue(Vm current, Object value) {
    if (value == null) return null;
    if (value instanceof String || value instanceof Number || value instanceof Boolean
        || value instanceof Character || value instanceof byte[] || value instanceof int[]
        || value instanceof long[] || value instanceof float[] || value instanceof double[]
        || value instanceof boolean[] || value instanceof String[]) {
      return value;
    }
    if (value instanceof Map<?, ?> map) return toGuestBundle(current, (Map<String, Object>) map);
    if (value instanceof Name n) return Component.peer(n.component());
    if (value instanceof UriBox u) return GuestUri.parse(u.value());
    if (value instanceof Request r) return toGuestIntent(current, r);
    if (value instanceof LocationData l) return toGuestLocation(current, l);
    if (value instanceof GuestFd fd) return fd.pfd;
    if (value instanceof GuestBinder b) return b.binder;
    if (value instanceof Endpoint ep) return Binders.external(current, ep);
    if (value instanceof NamedParcel np) {
      return new Parcels.Named(np.className(), p -> np.writer().accept(new GuestParcel(current, p)));
    }
    if (value instanceof List<?> list) {
      ArrayList<Object> out = new ArrayList<>(list.size());
      for (Object item : list) out.add(toGuestValue(current, item));
      return out;
    }
    return value;
  }

  private Obj toGuestIntent(Vm current, Request r) {
    Intents intent = new Intents();
    intent.action = r.action();
    intent.packageName = r.pkg();
    intent.mimeType = r.type();
    if (r.data() != null) intent.data = new GuestUri(r.data());
    if (r.component() != null) intent.component = r.component().component();
    if (r.categories() != null && !r.categories().isEmpty()) intent.categories = new LinkedHashSet<>(r.categories());
    intent.flags = r.flags();
    if (r.extras() != null && !r.extras().isEmpty()) {
      intent.extras = Extras.of(toGuestBundle(current, r.extras()));
    }
    return Intents.peer(intent);
  }

  private static LocationData exportLocation(Vm current, Obj l) {
    String provider = (String) current.call(l, "getProvider", "()Ljava/lang/String;");
    double lat = Double.longBitsToDouble((long) current.call(l, "getLatitude", "()D"));
    double lng = Double.longBitsToDouble((long) current.call(l, "getLongitude", "()D"));
    float acc = Float.intBitsToFloat((int) current.call(l, "getAccuracy", "()F"));
    long time = (long) current.call(l, "getTime", "()J");
    long elapsed = (long) current.call(l, "getElapsedRealtimeNanos", "()J");
    boolean hasAlt = (int) current.call(l, "hasAltitude", "()Z") != 0;
    double alt = hasAlt ? Double.longBitsToDouble((long) current.call(l, "getAltitude", "()D")) : 0.0;
    boolean hasSpd = (int) current.call(l, "hasSpeed", "()Z") != 0;
    float spd = hasSpd ? Float.intBitsToFloat((int) current.call(l, "getSpeed", "()F")) : 0f;
    boolean hasBrg = (int) current.call(l, "hasBearing", "()Z") != 0;
    float brg = hasBrg ? Float.intBitsToFloat((int) current.call(l, "getBearing", "()F")) : 0f;
    return new LocationData(provider, lat, lng, acc, time, elapsed, hasAlt, alt, hasSpd, spd, hasBrg, brg);
  }

  private static Obj toGuestLocation(Vm current, LocationData loc) {
    Obj l = current.construct(Locations.LOCATION, "(Ljava/lang/String;)V", loc.provider());
    current.call(l, "setLatitude", "(D)V", Double.doubleToLongBits(loc.latitude()));
    current.call(l, "setLongitude", "(D)V", Double.doubleToLongBits(loc.longitude()));
    current.call(l, "setAccuracy", "(F)V", Float.floatToRawIntBits(loc.accuracy()));
    current.call(l, "setTime", "(J)V", loc.timeMs());
    current.call(l, "setElapsedRealtimeNanos", "(J)V", loc.elapsedRealtimeNanos());
    if (loc.hasAltitude()) current.call(l, "setAltitude", "(D)V", Double.doubleToLongBits(loc.altitude()));
    if (loc.hasSpeed()) current.call(l, "setSpeed", "(F)V", Float.floatToRawIntBits(loc.speed()));
    if (loc.hasBearing()) current.call(l, "setBearing", "(F)V", Float.floatToRawIntBits(loc.bearing()));
    return l;
  }

  private static FilterData exportFilter(ArtFilter f) {
    List<String> auths = f.authorities.stream().map(ArtFilter.Authority::host).toList();
    List<String> paths = new ArrayList<>(), prefixes = new ArrayList<>();
    for (ArtFilter.Path p : f.paths) {
      if (p.kind() == 1) prefixes.add(p.text());
      else paths.add(p.text());
    }
    return new FilterData(List.copyOf(f.actions), List.copyOf(f.categories), List.copyOf(f.schemes),
        auths, paths, prefixes);
  }

  private static ArtFilter toArtFilter(FilterData data) {
    ArtFilter f = new ArtFilter();
    f.actions.addAll(data.actions());
    f.categories.addAll(data.categories());
    f.schemes.addAll(data.schemes());
    for (String a : data.authorities()) f.authorities.add(new ArtFilter.Authority(a, -1));
    for (String p : data.paths()) f.paths.add(new ArtFilter.Path(p, 0));
    for (String p : data.pathPrefixes()) f.paths.add(new ArtFilter.Path(p, 1));
    return f;
  }

  private ResultHandle toResultHandle(Vm current, Obj receiver) {
    return (code, extras) -> {
      Obj bundle = extras == null ? null : toGuestBundle(current, extras);
      current.framework.loopers.postMain(() ->
          current.call(receiver, "send", "(I" + Extras.BUNDLE + ")V", code, bundle));
    };
  }

  private MessageWire exportMessage(Vm current, Obj msg) {
    Map<String, Object> f = msg.fields == null ? Map.of() : msg.fields;
    int what = f.get("what") instanceof Integer i ? i : 0;
    int arg1 = f.get("arg1") instanceof Integer i ? i : 0;
    int arg2 = f.get("arg2") instanceof Integer i ? i : 0;
    Object obj = exportValue(current, f.get("obj"));
    Map<String, Object> data = f.get("data") instanceof Obj b && b.data instanceof Extras ex ? exportExtras(ex) : null;
    BinderHandle replyTo = null;
    if (f.get("replyTo") instanceof Obj m && m.data instanceof Obj b) replyTo = new GuestBinder(current, b);
    return new MessageWire(what, arg1, arg2, obj, data, replyTo);
  }

  private Obj toGuestMessage(Vm current, MessageWire wire) {
    Obj msg = (Obj) current.callStatic(Loopers.MESSAGE, "obtain", "()" + Loopers.MESSAGE);
    msg.fields.put("what", wire.what());
    msg.fields.put("arg1", wire.arg1());
    msg.fields.put("arg2", wire.arg2());
    if (wire.obj() != null) msg.fields.put("obj", Interpreter.boxed(toGuestValue(current, wire.obj())));
    if (wire.data() != null) msg.fields.put("data", toGuestBundle(current, wire.data()));
    if (wire.replyTo() != null) {
      Obj messenger = current.allocate(Binders.MESSENGER);
      messenger.data = ((GuestBinder) wire.replyTo()).binder;
      msg.fields.put("replyTo", messenger);
    }
    return msg;
  }

  // ---- PackageManager & Services hooks ----

  Binding bind(Obj intent) { return adapter.bind(Request.from(this, intent)); }

  private static final String PM = "Landroid/content/pm/";

  private Obj application(Package p) {
    return Beans.make(vm, PM + "ApplicationInfo;", "packageName", p.pkg, "processName", p.pkg, "uid", p.uid,
        "targetSdkVersion", p.targetSdk, "enabled", p.enabled ? 1 : 0, "flags", p.flags);
  }

  private Obj describe(Package p, int flags) {
    Obj out = Beans.make(vm, PM + "PackageInfo;", "packageName", p.pkg, "applicationInfo", application(p),
        "versionName", p.versionName, "versionCode", (int) p.version, "longVersionCode", p.version);
    if ((flags & 4) != 0) { // GET_SERVICES
      List<Service> services = adapter.services(p.pkg).stream()
          .filter(s -> s.enabled || (flags & 0x200) != 0).toList();
      if (!services.isEmpty()) {
        Object array = Interpreter.newArray(vm, "[" + PM + "ServiceInfo;", services.size());
        for (int i = 0; i < services.size(); i++) Interpreter.arrayPut(vm, array, i, service(services.get(i)));
        Beans.set(out, "services", array);
      }
    }
    if ((flags & 0x40) != 0 && p.certificates != null && !p.certificates.isEmpty()) {
      Beans.set(out, "signatures", Packages.signatures(vm, p.certificates));
    }
    if ((flags & 0x08000000) != 0 && p.certificates != null && !p.certificates.isEmpty()) {
      Obj signingInfo = vm.allocate(PM + "SigningInfo;");
      signingInfo.data = p.certificates;
      Beans.set(out, "signingInfo", signingInfo);
    }
    return out;
  }

  Obj packageInfo(String pkg, boolean app, int flags) {
    Package p = adapter.packageInfo(pkg);
    return p == null ? null : app ? application(p) : describe(p, flags);
  }

  void installed(List<Object> result, boolean app, int flags) {
    for (Package p : adapter.packages()) result.add(app ? application(p) : describe(p, flags));
  }

  Integer packageUid(String pkg) {
    Package p = adapter.packageInfo(pkg);
    return p == null ? null : p.uid;
  }

  String[] packagesForUid(int uid) {
    List<String> matched = new ArrayList<>();
    for (Package p : adapter.packages()) {
      if (p.uid == uid && p.uid != 0) matched.add(p.pkg);
    }
    return matched.isEmpty() ? null : matched.toArray(String[]::new);
  }

  List<byte[]> packageCertificates(String pkg) {
    Package p = adapter.packageInfo(pkg);
    return p == null ? null : p.certificates;
  }

  List<byte[]> uidCertificates(int uid) {
    for (Package p : adapter.packages()) {
      if (p.uid == uid && p.uid != 0) return p.certificates;
    }
    return null;
  }

  private Obj service(Service s) {
    Package p = adapter.packageInfo(s.name.pkg);
    if (p == null) p = new Package(s.name.pkg, 0, null, 0, 0, true);
    return Beans.make(vm, PM + "ServiceInfo;", "name", s.name.name, "packageName", s.name.pkg, "permission", s.permission,
        "enabled", s.enabled ? 1 : 0, "exported", s.exported ? 1 : 0, "applicationInfo", application(p));
  }

  Obj serviceInfo(Component name) {
    Service s = adapter.serviceInfo(Name.from(name));
    return s == null ? null : service(s);
  }

  void query(Obj intent, List<Object> result) {
    for (Service s : adapter.query(Request.from(this, intent)))
      result.add(Beans.make(vm, PM + "ResolveInfo;", "serviceInfo", service(s)));
  }
}
