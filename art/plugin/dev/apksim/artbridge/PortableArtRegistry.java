package dev.apksim.artbridge;

import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.os.Binder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.art.ServicePlugins;
import dev.apksim.plugin.PortablePlugin.*;
import dev.apksim.plugin.internal.EndpointBindings;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;
import java.util.function.Predicate;

/**
 * ART-backed implementation of {@link dev.apksim.plugin.PortablePlugin.Registry} and
 * {@link dev.apksim.plugin.PortablePlugin.Host}. Bridges directly to {@link dev.apksim.art.ServicePlugins}.
 */
final class PortableArtRegistry implements Registry {
  private final ServicePlugins host;
  private final PluginAdapter.Registration registration;
  private final ArtHost artHost;

  PortableArtRegistry(ServicePlugins host, PluginAdapter.Registration registration) {
    this.host = host;
    this.registration = registration;
    this.artHost = new ArtHost();
  }

  @Override public String packageName() { return registration.application().getPackageName(); }
  @Override public Host host() { return artHost; }

  @Override public void addPackage(String name, long version) {
    addPackage(PackageSpec.of(name, version));
  }

  @Override public void addPackage(PackageSpec spec) {
    registration.check();
    Objects.requireNonNull(spec, "spec");
    PackageInfo info = new PackageInfo();
    info.packageName = spec.packageName();
    info.versionName = spec.versionName();
    info.setLongVersionCode(spec.versionCode());
    if (!spec.signingCertificates().isEmpty()) {
      Signature[] sigs = new Signature[spec.signingCertificates().size()];
      for (int i = 0; i < sigs.length; i++) sigs[i] = new Signature(spec.signingCertificates().get(i));
      info.signatures = sigs;
    }
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = spec.packageName();
    ai.name = spec.packageName();
    ai.uid = spec.uid() > 0 ? spec.uid() : 10900;
    ai.targetSdkVersion = spec.targetSdk() > 0 ? spec.targetSdk() : 35;
    ai.flags = spec.applicationFlags();
    ai.enabled = spec.enabled();
    info.applicationInfo = ai;

    List<ResolveInfo> resolved = new ArrayList<>();
    for (ServiceSpec svc : spec.services()) {
      ServiceInfo si = new ServiceInfo();
      si.packageName = svc.component().packageName();
      si.name = svc.component().className();
      si.permission = svc.permission();
      si.exported = svc.exported();
      si.enabled = svc.enabled();
      si.applicationInfo = ai;
      ResolveInfo ri = new ResolveInfo();
      ri.serviceInfo = si;
      resolved.add(ri);
    }
    registration.addPackage(info, resolved);
  }

  @Override public void addBoundService(Component component, Predicate<Request> matches, Handler handler) {
    addBoundService(new ServiceSpec(component), matches, handler);
  }

  @Override public void addBoundService(ServiceSpec spec, Predicate<Request> matches, Handler handler) {
    registration.check();
    Objects.requireNonNull(spec, "spec");
    Objects.requireNonNull(matches, "matches");
    Objects.requireNonNull(handler, "handler");
    ComponentName cn = new ComponentName(spec.component().packageName(), spec.component().className());
    if (!spec.enabled() || !spec.exported()) {
      registration.reserve(cn);
      return;
    }
    registration.addPortableService(
        cn,
        spec.permission(),
        intent -> intent != null && matches.test(fromAdapterIntent(intent)),
        guestReq -> {
          Request request = fromGuestRequest(guestReq);
          Endpoint ep = handler.bind(request);
          return ep == null ? null : toServiceEndpoint(ep, registration.bindings.acquire(ep, request));
        },
        javaIntent -> {
          Request request = fromAdapterIntent(javaIntent);
          Endpoint ep = handler.bind(request);
          return ep == null ? null : toJavaBinder(ep, registration.bindings.acquire(ep, request));
        });
  }

  // ---- Host ----

  private final class ArtHost implements Host {
    @Override public String packageName() { return registration.application().getPackageName(); }
    @Override public boolean checkPermission(String permission) { return host.checkPermission(permission); }
    @Override public long elapsedRealtimeMs() { return host.elapsedRealtimeMs(); }
    @Override public long currentTimeMs() { return host.currentTimeMs(); }
    @Override public void postMain(Runnable task) { host.post(task); }
    @Override public void postMainDelayed(Runnable task, long delayMs) { host.postDelayed(task, delayMs); }
    @Override public void runWithCallingUid(int uid, Runnable action) { host.runWithCallingUid(uid, action); }

    @Override public LocationFix currentLocation() {
      ServicePlugins.LocationData d = host.currentLocation();
      return d == null ? null : fromLocationData(d);
    }

    @Override public AutoCloseable observeLocation(Consumer<LocationFix> observer) {
      return host.observeLocation(d -> observer.accept(d == null ? null : fromLocationData(d)));
    }

    @Override public FdHandle createReadableFd(byte[] bytes) throws IOException {
      return new ArtFd(host.createReadableFd(bytes));
    }

    @Override public FdPipe createPipe() throws IOException {
      ServicePlugins.FdBox[] ends = host.createPipe();
      return new FdPipe(new ArtFd(ends[0]), new ArtFd(ends[1]));
    }

    @Override public FdHandle openAppUri(String uri, String mode) throws IOException {
      return new ArtFd(host.openAppUri(uri, mode));
    }

    @Override public List<ServiceSpec> queryAppServices(Request intent) {
      List<ServicePlugins.Service> list = host.queryAppServices(toGuestRequest(intent));
      List<ServiceSpec> out = new ArrayList<>(list.size());
      for (ServicePlugins.Service s : list) {
        out.add(new ServiceSpec(new Component(s.name().pkg(), s.name().name()), s.permission(), s.exported(), s.enabled()));
      }
      return out;
    }

    @Override public List<Component> queryAppReceivers(Request intent) {
      List<ServicePlugins.Name> list = host.queryAppReceivers(toGuestRequest(intent));
      List<Component> out = new ArrayList<>(list.size());
      for (ServicePlugins.Name n : list) out.add(new Component(n.pkg(), n.name()));
      return out;
    }

    @Override public List<ActivitySpec> queryAppActivities(Request intent, boolean defaultOnly) {
      List<ServicePlugins.Activity> list = host.queryAppActivities(toGuestRequest(intent), defaultOnly);
      List<ActivitySpec> out = new ArrayList<>(list.size());
      for (ServicePlugins.Activity a : list) {
        out.add(new ActivitySpec(new Component(a.name().pkg(), a.name().name()), a.permission(), a.exported(), a.enabled()));
      }
      return out;
    }

    @Override public AppBinding bindAppService(Request intent, Consumer<RemoteBinder> onConnected,
        Runnable onDisconnected, Runnable onNullBinding) {
      AutoCloseable unbind = host.bindAppService(
          toGuestRequest(intent),
          b -> { if (onConnected != null) onConnected.accept(b == null ? null : new ArtBinder(b)); },
          onDisconnected,
          onNullBinding);
      if (unbind == null) return null;
      return () -> {
        try { unbind.close(); } catch (Exception ignored) {}
      };
    }

    @Override public void sendBroadcast(Request intent) {
      host.sendBroadcast(toGuestRequest(intent));
    }

    @Override public AutoCloseable registerReceiver(String action, Consumer<Request> onReceive) {
      return host.registerReceiver(action, req -> onReceive.accept(fromGuestRequest(req)));
    }

    @Override public boolean startAppActivity(Request intent) {
      return host.startAppActivity(toGuestRequest(intent));
    }

    @Override public String[] stringArrayResource(String name) { return host.stringArrayResource(name); }
    @Override public boolean isWatch() { return host.isWatch(); }
    @Override public String deviceKind() { return host.deviceKind(); }
    @Override public String systemProperty(String key) { return host.systemProperty(key); }
    @Override public void addShutdownHook(Runnable action) { host.addShutdownHook(action); }
  }

  // ---- Endpoint / Binder / Fd wrappers ----

  private ServicePlugins.Endpoint toServiceEndpoint(Endpoint ep, Runnable release) {
    return new ServicePlugins.Endpoint() {
      @Override public String descriptor() { return ep.interfaceDescriptor(); }
      @Override public boolean transact(int code, ServicePlugins.Parcel data, ServicePlugins.Parcel reply, int flags) {
        if (code == dev.apksim.plugin.PortablePlugin.INTERFACE_TRANSACTION && ep.interfaceDescriptor() != null && reply != null) {
          reply.call("writeString(Ljava/lang/String;)V", ep.interfaceDescriptor());
          return true;
        }
        return ep.transact(code, new ArtInput(data), reply == null ? null : new ArtOutput(reply), flags);
      }
      @Override public void onUnbind() { if (release != null) release.run(); }
    };
  }

  private Binder toJavaBinder(Endpoint ep, Runnable release) {
    Binder binder = new EndpointBindings.BoundBinder(release) {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code == INTERFACE_TRANSACTION && ep.interfaceDescriptor() != null && reply != null) {
          reply.writeString(ep.interfaceDescriptor());
          return true;
        }
        return ep.transact(code, new ArtInput(data.peer()), reply == null ? null : new ArtOutput(reply.peer()), flags)
            || super.onTransact(code, data, reply, flags);
      }
    };
    if (ep.interfaceDescriptor() != null) binder.attachInterface(null, ep.interfaceDescriptor());
    return binder;
  }

  private static final class ArtFd implements FdHandle {
    final ServicePlugins.FdBox box;
    ArtFd(ServicePlugins.FdBox box) { this.box = Objects.requireNonNull(box); }
    @Override public InputStream openInputStream() throws IOException { return box.openInputStream(); }
    @Override public OutputStream openOutputStream() throws IOException { return box.openOutputStream(); }
    @Override public byte[] readAllBytes() throws IOException { return box.readAllBytes(); }
    @Override public boolean isClosed() { return box.isClosed(); }
    @Override public void close() throws IOException { box.close(); }
  }

  private final class ArtBinder implements RemoteBinder {
    final ServicePlugins.BinderHandle raw;
    ArtBinder(ServicePlugins.BinderHandle raw) { this.raw = Objects.requireNonNull(raw); }

    @Override public String interfaceDescriptor() { return raw.interfaceDescriptor(); }
    @Override public boolean isAlive() { return raw.isAlive(); }

    @Override public boolean transact(int code, Consumer<Output> data, Consumer<Input> reply, int flags)
        throws IOException {
      return raw.transact(
          code,
          data == null ? null : p -> data.accept(new ArtOutput(p)),
          reply == null ? null : p -> reply.accept(new ArtInput(p)),
          flags);
    }

    @Override public void linkToDeath(Runnable onDeath) { raw.linkToDeath(onDeath); }
    @Override public boolean unlinkToDeath(Runnable onDeath) { return raw.unlinkToDeath(onDeath); }
    @Override public boolean equals(Object o) { return o instanceof ArtBinder other && raw.equals(other.raw); }
    @Override public int hashCode() { return raw.hashCode(); }
  }

  private final class ArtInput implements Input {
    private final ServicePlugins.Parcel p;
    ArtInput(ServicePlugins.Parcel p) { this.p = p; }

    @Override public int readInt() { return (int) p.call("readInt()I"); }
    @Override public long readLong() { return (long) p.call("readLong()J"); }
    @Override public String readString() { return (String) p.call("readString()Ljava/lang/String;"); }
    @Override public byte[] readByteArray() { return (byte[]) p.call("createByteArray()[B"); }
    @Override public int[] readIntArray() { return (int[]) p.call("createIntArray()[I"); }
    @Override public long[] readLongArray() { return (long[]) p.call("createLongArray()[J"); }
    @Override public float[] readFloatArray() { return (float[]) p.call("createFloatArray()[F"); }
    @Override public double[] readDoubleArray() { return (double[]) p.call("createDoubleArray()[D"); }
    @Override public boolean[] readBooleanArray() { return (boolean[]) p.call("createBooleanArray()[Z"); }
    @Override public String[] readStringArray() { return (String[]) p.call("createStringArray()[Ljava/lang/String;"); }
    @SuppressWarnings("unchecked")
    @Override public List<String> readStringList() { return (List<String>) p.call("createStringArrayList()Ljava/util/ArrayList;"); }
    @Override public int dataPosition() { return (int) p.call("dataPosition()I"); }
    @Override public void setDataPosition(int position) { p.call("setDataPosition(I)V", position); }
    @Override public int dataSize() { return (int) p.call("dataSize()I"); }
    @Override public int dataAvail() { return (int) p.call("dataAvail()I"); }
    @Override public void enforceInterface(String descriptor) { p.call("enforceInterface(Ljava/lang/String;)V", descriptor); }
    @Override public void enforceNoDataAvail() { p.call("enforceNoDataAvail()V"); }
    @Override public void readException() { p.call("readException()V"); }
    @Override public byte[] marshall() { return (byte[]) p.call("marshall()[B"); }
    @Override public BundleData readBundle() {
      Map<String, Object> raw = p.readBundleData();
      return raw == null ? null : fromHostMap(raw);
    }
    @Override public String readParcelableClassName() { return readString(); }
    @Override public Component readComponent() {
      ServicePlugins.Name n = p.readComponentName();
      return n == null ? null : new Component(n.pkg(), n.name());
    }
    @Override public String readUri() { return p.readUriString(); }
    @Override public LocationFix readLocation() {
      ServicePlugins.LocationData d = p.readLocationData();
      return d == null ? null : fromLocationData(d);
    }
    @Override public IntentFilterSpec readIntentFilter() {
      ServicePlugins.FilterData f = p.readIntentFilterData();
      return f == null ? null : new IntentFilterSpec(f.actions(), f.categories(), f.schemes(), f.authorities(), f.paths(), f.pathPrefixes());
    }
    @Override public Request readIntent() {
      ServicePlugins.Request r = p.readIntentRequest();
      return r == null ? null : fromGuestRequest(r);
    }
    @Override public ResultCallback readResultReceiver() {
      ServicePlugins.ResultHandle rh = p.readResultHandle();
      return rh == null ? null : (code, data) -> rh.send(code, data == null ? null : toHostMap(data));
    }
    @Override public MessageData readMessage() {
      ServicePlugins.MessageWire w = p.readMessageWire();
      if (w == null) return null;
      return new MessageData(w.what(), w.arg1(), w.arg2(), fromHostValue(w.obj()),
          w.data() == null ? null : fromHostMap(w.data()),
          w.replyTo() == null ? null : new ArtBinder(w.replyTo()));
    }
    @Override public FdHandle readFileDescriptor() {
      ServicePlugins.FdBox fd = p.readFileDescriptorBox();
      return fd == null ? null : new ArtFd(fd);
    }
    @Override public RemoteBinder readStrongBinder() {
      ServicePlugins.BinderHandle b = p.readBinderHandle();
      return b == null ? null : new ArtBinder(b);
    }
  }

  private final class ArtOutput implements Output {
    private final ServicePlugins.Parcel p;
    ArtOutput(ServicePlugins.Parcel p) { this.p = p; }

    @Override public void writeNoException() { p.call("writeNoException()V"); }
    @Override public void writeInt(int value) { p.call("writeInt(I)V", value); }
    @Override public void writeLong(long value) { p.call("writeLong(J)V", value); }
    @Override public void writeString(String value) { p.call("writeString(Ljava/lang/String;)V", value); }
    @Override public void writeByteArray(byte[] value) { p.call("writeByteArray([B)V", (Object) value); }
    @Override public void writeByteArray(byte[] value, int offset, int count) { p.call("writeByteArray([BII)V", value, offset, count); }
    @Override public void writeIntArray(int[] value) { p.call("writeIntArray([I)V", (Object) value); }
    @Override public void writeLongArray(long[] value) { p.call("writeLongArray([J)V", (Object) value); }
    @Override public void writeFloatArray(float[] value) { p.call("writeFloatArray([F)V", (Object) value); }
    @Override public void writeDoubleArray(double[] value) { p.call("writeDoubleArray([D)V", (Object) value); }
    @Override public void writeBooleanArray(boolean[] value) { p.call("writeBooleanArray([Z)V", (Object) value); }
    @Override public void writeStringArray(String[] value) { p.call("writeStringArray([Ljava/lang/String;)V", (Object) value); }
    @Override public void writeStringList(List<String> value) { p.call("writeStringList(Ljava/util/List;)V", value); }
    @Override public int dataPosition() { return (int) p.call("dataPosition()I"); }
    @Override public void setDataPosition(int position) { p.call("setDataPosition(I)V", position); }
    @Override public int dataSize() { return (int) p.call("dataSize()I"); }
    @Override public void writeInterfaceToken(String descriptor) { p.call("writeInterfaceToken(Ljava/lang/String;)V", descriptor); }
    @Override public void writeException(RuntimeException exception) { p.writeExceptionValue(exception); }
    @Override public void unmarshall(byte[] bytes, int offset, int count) { p.call("unmarshall([BII)V", bytes, offset, count); }
    @Override public void writeBundle(BundleData bundle) {
      p.writeBundleData(bundle == null ? null : toHostMap(bundle));
    }
    @Override public void writeParcelable(String className, Consumer<Output> body) {
      if (className == null) { writeString(null); return; }
      writeString(className);
      body.accept(this);
    }
    @Override public void writeComponent(Component component) {
      p.writeComponentName(new ServicePlugins.Name(component.packageName(), component.className()));
    }
    @Override public void writeUri(String uri) { p.writeUriString(uri); }
    @Override public void writeLocation(LocationFix location) { p.writeLocationData(toLocationData(location)); }
    @Override public void writeIntentFilter(IntentFilterSpec filter) {
      p.writeIntentFilterData(new ServicePlugins.FilterData(filter.actions(), filter.categories(),
          filter.schemes(), filter.authorities(), filter.paths(), filter.pathPrefixes()));
    }
    @Override public void writeIntent(Request intent) { p.writeIntentRequest(toGuestRequest(intent)); }
    @Override public void writeMessage(MessageData message) {
      p.writeMessageWire(new ServicePlugins.MessageWire(
          message.what(), message.arg1(), message.arg2(),
          toHostValue(message.obj()),
          message.data() == null ? null : toHostMap(message.data()),
          message.replyTo() == null ? null : ((ArtBinder) message.replyTo()).raw));
    }
    @Override public void writeCursorWindow(int startPosition, int numColumns, List<Object[]> rows) {
      p.writeCursorWindowData(startPosition, numColumns, rows);
    }
    @Override public void writeFileDescriptor(FdHandle fd) {
      p.writeFileDescriptorBox(fd == null ? null : ((ArtFd) fd).box);
    }
    @Override public void writeStrongBinder(Endpoint endpoint) {
      p.writeEndpointBinder(endpoint == null ? null : toServiceEndpoint(endpoint, null));
    }
    @Override public void writeStrongBinder(RemoteBinder binder) {
      p.writeBinderHandle(binder == null ? null : ((ArtBinder) binder).raw);
    }
  }

  // ---- Conversions ----

  private Request fromAdapterIntent(Intent intent) {
    ComponentName cn = intent.getComponent();
    Component comp = cn == null ? null : new Component(cn.getPackageName(), cn.getClassName());
    Map<String, Object> rawExtras = intent.rawExtras();
    BundleData extras = rawExtras.isEmpty() ? BundleData.empty() : fromHostMap(rawExtras);
    return new Request(comp, intent.getAction(), intent.getPackage(), intent.getType(),
        intent.getDataString(), intent.getCategories() == null ? Set.of() : intent.getCategories(),
        intent.getFlags(), extras);
  }

  private Request fromGuestRequest(ServicePlugins.Request r) {
    Component comp = r.component() == null ? null : new Component(r.component().pkg(), r.component().name());
    BundleData extras = r.extras() == null || r.extras().isEmpty() ? BundleData.empty() : fromHostMap(r.extras());
    return new Request(comp, r.action(), r.pkg(), r.type(), r.data(),
        r.categories() == null ? Set.of() : r.categories(), r.flags(), extras);
  }

  private ServicePlugins.Request toGuestRequest(Request r) {
    ServicePlugins.Name comp = r.component() == null ? null
        : new ServicePlugins.Name(r.component().packageName(), r.component().className());
    Map<String, Object> extras = r.extras().isEmpty() ? Map.of() : toHostMap(r.extras());
    return new ServicePlugins.Request(comp, r.action(), r.packageName(), r.type(), r.data(),
        r.categories(), r.flags(), extras);
  }

  private static LocationFix fromLocationData(ServicePlugins.LocationData d) {
    return new LocationFix(d.provider(), d.latitude(), d.longitude(), d.accuracy(), d.timeMs(),
        d.elapsedRealtimeNanos(), d.hasAltitude(), d.altitude(), d.hasSpeed(), d.speed(), d.hasBearing(), d.bearing());
  }

  private static ServicePlugins.LocationData toLocationData(LocationFix f) {
    return new ServicePlugins.LocationData(f.provider(), f.latitude(), f.longitude(), f.accuracy(), f.timeMs(),
        f.elapsedRealtimeNanos(), f.hasAltitude(), f.altitude(), f.hasSpeed(), f.speed(), f.hasBearing(), f.bearing());
  }

  private BundleData fromHostMap(Map<String, Object> raw) {
    BundleData out = new BundleData();
    raw.forEach((k, v) -> out.put(k, fromHostValue(v)));
    return out;
  }

  @SuppressWarnings("unchecked")
  private Object fromHostValue(Object v) {
    if (v == null) return null;
    if (v instanceof Map<?, ?> m) return fromHostMap((Map<String, Object>) m);
    if (v instanceof ServicePlugins.Name n) return new Component(n.pkg(), n.name());
    if (v instanceof ServicePlugins.UriBox u) return new UriValue(u.value());
    if (v instanceof ServicePlugins.Request r) return fromGuestRequest(r);
    if (v instanceof ServicePlugins.LocationData l) return fromLocationData(l);
    if (v instanceof ServicePlugins.FdBox fd) return new ArtFd(fd);
    if (v instanceof ServicePlugins.BinderHandle b) return new ArtBinder(b);
    if (v instanceof ServicePlugins.ResultHandle rh) {
      return (ResultCallback) (code, data) -> rh.send(code, data == null ? null : toHostMap(data));
    }
    if (v instanceof ServicePlugins.ParcelSnapshot snap) {
      return new ParcelableRef() {
        @Override public String className() { return snap.className(); }
        @Override public void read(Consumer<Input> reader) {
          snap.read(p -> reader.accept(new ArtInput(p)));
        }
      };
    }
    if (v instanceof List<?> list) {
      List<Object> converted = new ArrayList<>(list.size());
      for (Object item : list) converted.add(fromHostValue(item));
      return converted;
    }
    return v;
  }

  private Map<String, Object> toHostMap(BundleData data) {
    Map<String, Object> out = new LinkedHashMap<>();
    data.asMap().forEach((k, v) -> out.put(k, toHostValue(v)));
    return out;
  }

  private Object toHostValue(Object v) {
    if (v == null) return null;
    if (v instanceof BundleData b) return toHostMap(b);
    if (v instanceof Component c) return new ServicePlugins.Name(c.packageName(), c.className());
    if (v instanceof UriValue u) return new ServicePlugins.UriBox(u.value());
    if (v instanceof Request r) return toGuestRequest(r);
    if (v instanceof LocationFix l) return toLocationData(l);
    if (v instanceof FdHandle fd) return ((ArtFd) fd).box;
    if (v instanceof RemoteBinder b) return ((ArtBinder) b).raw;
    if (v instanceof Endpoint ep) return toServiceEndpoint(ep, null);
    if (v instanceof NamedParcelable np) {
      return new ServicePlugins.NamedParcel(np.className(), p -> np.writer().accept(new ArtOutput(p)));
    }
    if (v instanceof List<?> list) {
      List<Object> converted = new ArrayList<>(list.size());
      for (Object item : list) converted.add(toHostValue(item));
      return converted;
    }
    return v;
  }
}
