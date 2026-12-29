package dev.apksim;

import android.app.Application;
import android.content.ActivityNotFoundException;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.content.res.Resources;
import android.database.CursorWindow;
import android.location.Location;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Parcelable;
import android.os.Process;
import android.os.RemoteException;
import android.os.ResultReceiver;
import android.os.SystemClock;
import android.os.UserHandle;
import com.android.internal.os.IResultReceiver;
import dev.apksim.plugin.PortablePlugin.*;
import dev.apksim.plugin.PortablePlugin.Host;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import dev.apksim.plugin.internal.EndpointBindings;
import java.util.function.Consumer;
import java.util.function.Predicate;
import org.robolectric.shadows.ShadowBinder;

/**
 * Full Robolectric-backed implementation of {@link dev.apksim.plugin.PortablePlugin.Registry} and
 * {@link dev.apksim.plugin.PortablePlugin.Host}. Loaded only when a {@code PortablePlugin} is installed.
 */
final class PortableRuntimeRegistry implements Registry {
  private static final int WINDOW_BYTES = 1 << 20;
  private static final List<Consumer<Location>> LOCATION_OBSERVERS = new CopyOnWriteArrayList<>();

  private final Application app;
  private final ServicePlugins.Context context;
  private final RuntimeHost host;
  private final EndpointBindings bindings = new EndpointBindings();

  PortableRuntimeRegistry(Application app, ServicePlugins.Context context) {
    this.app = app;
    this.context = context;
    this.host = new RuntimeHost();
    context.trackCleanup(bindings);
  }

  @Override public String packageName() { return app.getPackageName(); }
  @Override public Host host() { return host; }

  @Override public void addPackage(String name, long version) {
    addPackage(PackageSpec.of(name, version));
  }

  @Override public void addPackage(PackageSpec spec) {
    context.checkInstall();
    Objects.requireNonNull(spec, "spec");
    PackageInfo info = new PackageInfo();
    info.packageName = spec.packageName();
    info.versionName = spec.versionName();
    info.setLongVersionCode(spec.versionCode());
    if (!spec.signingCertificates().isEmpty()) {
      Signature[] sigs = new Signature[spec.signingCertificates().size()];
      for (int i = 0; i < sigs.length; i++) sigs[i] = new Signature(spec.signingCertificates().get(i));
      info.signatures = sigs;
      try {
        info.signingInfo = new android.content.pm.SigningInfo(new android.content.pm.SigningDetails(
            sigs, android.content.pm.SigningInfo.VERSION_SIGNING_BLOCK_V2));
      } catch (java.security.cert.CertificateException e) {
        throw new IllegalArgumentException("invalid signing certificate for " + spec.packageName(), e);
      }
    }
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = spec.packageName();
    ai.name = spec.packageName();
    ai.uid = spec.uid() > 0 ? spec.uid() : 10900;
    ai.targetSdkVersion = spec.targetSdk() > 0 ? spec.targetSdk() : 35;
    ai.flags = spec.applicationFlags();
    ai.enabled = spec.enabled();
    info.applicationInfo = ai;

    List<ResolveInfo> services = new ArrayList<>();
    for (ServiceSpec svc : spec.services()) {
      ServiceInfo si = new ServiceInfo();
      si.packageName = svc.component().packageName();
      si.name = svc.component().className();
      si.permission = svc.permission();
      si.exported = svc.exported();
      si.enabled = svc.enabled();
      si.applicationInfo = ai;
      if (svc.filters().isEmpty()) {
        ResolveInfo ri = new ResolveInfo();
        ri.serviceInfo = si;
        services.add(ri);
      } else {
        for (IntentFilterSpec f : svc.filters()) {
          ResolveInfo ri = new ResolveInfo();
          ri.serviceInfo = si;
          ri.filter = toIntentFilter(f);
          services.add(ri);
        }
      }
    }
    ExternalBinders.registerPackage(app, info, List.of(), services);
  }

  @Override public void addBoundService(Component component, Predicate<Request> matches, Handler handler) {
    addBoundService(new ServiceSpec(component), matches, handler);
  }

  @Override public void addBoundService(ServiceSpec spec, Predicate<Request> matches, Handler handler) {
    context.checkInstall();
    Objects.requireNonNull(spec, "spec");
    Objects.requireNonNull(matches, "matches");
    Objects.requireNonNull(handler, "handler");
    ComponentName cn = toComponentName(spec.component());
    context.reserveService(cn);
    if (!spec.enabled() || !spec.exported()) return;
    ExternalBinders.register(
        cn,
        spec.permission(),
        intent -> intent != null && matches.test(fromIntent(intent)),
        intent -> {
          Request request = fromIntent(intent);
          Endpoint ep = handler.bind(request);
          if (ep == null) return null;
          return toBinder(ep, bindings.acquire(ep, request));
        },
        context.isLasting());
    context.registeredService(cn);
  }

  // ---- Host implementation ----

  private final class RuntimeHost implements Host {
    @Override public String packageName() { return app.getPackageName(); }

    @Override public boolean checkPermission(String permission) {
      return permission != null
          && app.checkPermission(permission, Process.myPid(), Process.myUid()) == PackageManager.PERMISSION_GRANTED;
    }

    @Override public long elapsedRealtimeMs() { return SystemClock.elapsedRealtime(); }
    @Override public long currentTimeMs() { return SimClock.currentTimeMillis(); }

    @Override public void postMain(Runnable task) {
      new android.os.Handler(Looper.getMainLooper()).post(Objects.requireNonNull(task));
    }

    @Override public void postMainDelayed(Runnable task, long delayMs) {
      new android.os.Handler(Looper.getMainLooper()).postDelayed(Objects.requireNonNull(task), Math.max(0L, delayMs));
    }

    @Override public void runWithCallingUid(int uid, Runnable action) {
      ShadowBinder.CallingIdentity next = ShadowBinder.CallingIdentity.newBuilder()
          .setUid(uid)
          .setPid(Binder.getCallingPid())
          .setUserHandle(UserHandle.getUserHandleForUid(uid))
          .build();
      ShadowBinder.CallingIdentity previous = ShadowBinder.setCallingIdentityForCurrentThread(next);
      try {
        action.run();
      } finally {
        ShadowBinder.setCallingIdentityForCurrentThread(previous);
      }
    }

    private volatile boolean observed;
    private volatile LocationFix latest;

    @Override public LocationFix currentLocation() {
      if (observed) return latest;
      LocationManager lm = app.getSystemService(LocationManager.class);
      if (lm != null) {
        Location loc = lm.getLastKnownLocation(LocationManager.FUSED_PROVIDER);
        if (loc == null) loc = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER);
        if (loc != null) return fromLocation(loc);
      }
      String prop = System.getProperty("apksim.location");
      if (prop == null || prop.isBlank()) return null;
      String[] parts = prop.trim().split("[,\\s]+");
      if (parts.length < 2) return null;
      try {
        return new LocationFix("fused", Double.parseDouble(parts[0]), Double.parseDouble(parts[1]), 5f,
            SimClock.currentTimeMillis(), SystemClock.elapsedRealtimeNanos());
      } catch (NumberFormatException ignored) {
        return null;
      }
    }

    @Override public AutoCloseable observeLocation(Consumer<LocationFix> observer) {
      Objects.requireNonNull(observer, "observer");
      Consumer<Location> adapted = loc -> {
        latest = loc == null ? null : fromLocation(loc);
        observed = true;
        observer.accept(latest);
      };
      synchronized (LOCATION_OBSERVERS) {
        LOCATION_OBSERVERS.add(adapted);
        LocationSim.setPluginObserver(PortableRuntimeRegistry::dispatchLocation);
      }
      AutoCloseable handle = () -> {
        synchronized (LOCATION_OBSERVERS) {
          LOCATION_OBSERVERS.remove(adapted);
          if (LOCATION_OBSERVERS.isEmpty()) LocationSim.setPluginObserver(null);
        }
      };
      context.trackCleanup(handle);
      return handle;
    }

    @Override public FdHandle createReadableFd(byte[] bytes) throws IOException {
      Objects.requireNonNull(bytes, "bytes");
      File file = File.createTempFile("apksim-portable-fd", null);
      try {
        Files.write(file.toPath(), bytes);
        ParcelFileDescriptor pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
        return new PfdHandle(pfd);
      } finally {
        file.delete();
      }
    }

    @Override public FdPipe createPipe() throws IOException {
      ParcelFileDescriptor[] ends = RemoteFds.pipe();
      return new FdPipe(new PfdHandle(ends[0]), new PfdHandle(ends[1]));
    }

    @Override public FdHandle openAppUri(String uri, String mode) throws IOException {
      Objects.requireNonNull(uri, "uri");
      Uri parsed = Uri.parse(uri);
      ParcelFileDescriptor pfd;
      if ("file".equals(parsed.getScheme()) && parsed.getPath() != null) {
        pfd = ParcelFileDescriptor.open(new File(parsed.getPath()), ParcelFileDescriptor.parseMode(mode));
      } else {
        pfd = app.getContentResolver().openFileDescriptor(parsed, mode);
      }
      if (pfd == null) throw new IOException("could not open URI: " + uri);
      return new PfdHandle(pfd);
    }

    @Override public List<ServiceSpec> queryAppServices(Request intent) {
      List<ResolveInfo> found = app.getPackageManager().queryIntentServices(toIntent(intent), 0);
      List<ServiceSpec> out = new ArrayList<>(found.size());
      for (ResolveInfo ri : found) {
        if (ri != null && ri.serviceInfo != null) {
          ServiceInfo si = ri.serviceInfo;
          out.add(new ServiceSpec(new Component(si.packageName, si.name), si.permission, si.exported, si.enabled));
        }
      }
      return out;
    }

    @Override public List<Component> queryAppReceivers(Request intent) {
      List<ResolveInfo> found = app.getPackageManager().queryBroadcastReceivers(toIntent(intent), 0);
      List<Component> out = new ArrayList<>(found.size());
      for (ResolveInfo ri : found) {
        if (ri != null && ri.activityInfo != null) {
          out.add(new Component(ri.activityInfo.packageName, ri.activityInfo.name));
        }
      }
      return out;
    }

    @Override public List<ActivitySpec> queryAppActivities(Request intent, boolean defaultOnly) {
      int flags = defaultOnly ? PackageManager.MATCH_DEFAULT_ONLY : 0;
      List<ResolveInfo> found = app.getPackageManager().queryIntentActivities(toIntent(intent), flags);
      List<ActivitySpec> out = new ArrayList<>(found.size());
      for (ResolveInfo ri : found) {
        if (ri != null && ri.activityInfo != null) {
          ActivityInfo ai = ri.activityInfo;
          out.add(new ActivitySpec(new Component(ai.packageName, ai.name), ai.permission, ai.exported, ai.enabled));
        }
      }
      return out;
    }

    @Override public AppBinding bindAppService(Request intent, Consumer<RemoteBinder> onConnected,
        Runnable onDisconnected, Runnable onNullBinding) {
      ServiceConnection conn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          if (onConnected != null) onConnected.accept(service == null ? null : new BinderHandle(service));
        }
        @Override public void onServiceDisconnected(ComponentName name) {
          if (onDisconnected != null) onDisconnected.run();
        }
        @Override public void onNullBinding(ComponentName name) {
          if (onNullBinding != null) onNullBinding.run();
        }
      };
      boolean bound = app.bindService(toIntent(intent), Context.BIND_AUTO_CREATE, Runnable::run, conn);
      if (!bound) return null;
      AppBinding binding = () -> {
        try { app.unbindService(conn); } catch (IllegalArgumentException ignored) {}
      };
      context.trackCleanup(binding);
      return binding;
    }

    @Override public void sendBroadcast(Request intent) {
      app.sendBroadcast(toIntent(intent));
    }

    @Override public AutoCloseable registerReceiver(String action, Consumer<Request> onReceive) {
      Objects.requireNonNull(action, "action");
      Objects.requireNonNull(onReceive, "onReceive");
      BroadcastReceiver receiver = new BroadcastReceiver() {
        @Override public void onReceive(Context ctx, Intent intent) {
          onReceive.accept(fromIntent(intent));
        }
        public Object $$robo$getData() {
          try {
            return BroadcastReceiver.class.getField("__robo_data__").get(this);
          } catch (ReflectiveOperationException e) {
            throw new IllegalStateException(e);
          }
        }
      };
      app.registerReceiver(receiver, new IntentFilter(action), Context.RECEIVER_EXPORTED);
      AutoCloseable handle = () -> {
        try { app.unregisterReceiver(receiver); } catch (IllegalArgumentException ignored) {}
      };
      context.trackCleanup(handle);
      return handle;
    }

    @Override public boolean startAppActivity(Request intent) {
      try {
        app.startActivity(toIntent(intent));
        return true;
      } catch (ActivityNotFoundException | SecurityException e) {
        return false;
      }
    }

    @Override public String[] stringArrayResource(String name) {
      Resources res = app.getResources();
      int id = res.getIdentifier(name, "array", app.getPackageName());
      return id == 0 ? new String[0] : res.getStringArray(id);
    }

    @Override public boolean isWatch() { return Device.current().watch(); }
    @Override public String deviceKind() { return Device.current().kind(); }
    @Override public String systemProperty(String key) { return System.getProperty(key); }
    @Override public void addShutdownHook(Runnable action) { Standby.onHalt(action); }
  }

  private static void dispatchLocation(Location loc) {
    for (Consumer<Location> observer : LOCATION_OBSERVERS) {
      observer.accept(loc);
    }
  }

  // ---- Binder & Parcel bridging ----

  private Binder toBinder(Endpoint endpoint) {
    return toBinder(endpoint, null);
  }

  private Binder toBinder(Endpoint endpoint, Runnable release) {
    Binder binder = new EndpointBindings.BoundBinder(release) {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code == INTERFACE_TRANSACTION && endpoint.interfaceDescriptor() != null && reply != null) {
          reply.writeString(endpoint.interfaceDescriptor());
          return true;
        }
        return endpoint.transact(code, new Reader(data), reply == null ? null : new Writer(reply), flags)
            || super.onTransact(code, data, reply, flags);
      }
    };
    if (endpoint.interfaceDescriptor() != null) binder.attachInterface(null, endpoint.interfaceDescriptor());
    return binder;
  }

  private final class BinderHandle implements RemoteBinder {
    final IBinder raw;
    private final Map<Runnable, IBinder.DeathRecipient> deaths = new IdentityHashMap<>();

    BinderHandle(IBinder raw) { this.raw = Objects.requireNonNull(raw); }

    @Override public String interfaceDescriptor() {
      try { return raw.getInterfaceDescriptor(); } catch (RemoteException e) { return null; }
    }

    @Override public boolean isAlive() { return raw.isBinderAlive(); }

    @Override public boolean transact(int code, Consumer<Output> dataWriter, Consumer<Input> replyReader, int flags)
        throws IOException {
      Parcel data = Parcel.obtain();
      Parcel reply = replyReader != null ? Parcel.obtain() : null;
      try {
        if (dataWriter != null) dataWriter.accept(new Writer(data));
        boolean ok = raw.transact(code, data, reply, flags);
        if (reply != null) {
          reply.setDataPosition(0);
          replyReader.accept(new Reader(reply));
        }
        return ok;
      } catch (RemoteException e) {
        throw new IOException("Binder transaction failed: " + e.getMessage(), e);
      } finally {
        data.recycle();
        if (reply != null) reply.recycle();
      }
    }

    @Override public void linkToDeath(Runnable onDeath) {
      Objects.requireNonNull(onDeath);
      IBinder.DeathRecipient recipient = onDeath::run;
      synchronized (deaths) { deaths.put(onDeath, recipient); }
      try { raw.linkToDeath(recipient, 0); } catch (RemoteException ignored) {}
    }

    @Override public boolean unlinkToDeath(Runnable onDeath) {
      IBinder.DeathRecipient recipient;
      synchronized (deaths) { recipient = deaths.remove(onDeath); }
      return recipient != null && raw.unlinkToDeath(recipient, 0);
    }

    @Override public boolean equals(Object o) { return o instanceof BinderHandle other && raw.equals(other.raw); }
    @Override public int hashCode() { return raw.hashCode(); }
  }

  private static final class PfdHandle implements FdHandle {
    final ParcelFileDescriptor pfd;
    private volatile boolean closed;

    PfdHandle(ParcelFileDescriptor pfd) { this.pfd = Objects.requireNonNull(pfd); }

    @Override public InputStream openInputStream() {
      return new FileInputStream(pfd.getFileDescriptor()) {
        @Override public void close() throws IOException {
          try { super.close(); } finally { PfdHandle.this.close(); }
        }
      };
    }

    @Override public OutputStream openOutputStream() {
      return new FileOutputStream(pfd.getFileDescriptor()) {
        @Override public void close() throws IOException {
          try { super.close(); } finally { PfdHandle.this.close(); }
        }
      };
    }

    @Override public byte[] readAllBytes() throws IOException {
      try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(pfd)) {
        closed = true;
        return in.readAllBytes();
      }
    }

    @Override public boolean isClosed() { return closed; }

    @Override public void close() throws IOException {
      if (!closed) {
        closed = true;
        pfd.close();
      }
    }
  }

  private final class Reader implements Input {
    private final Parcel p;
    Reader(Parcel p) { this.p = p; }

    @Override public float readFloat() { return p.readFloat(); }
    @Override public double readDouble() { return p.readDouble(); }
    @Override public int readInt() { return p.readInt(); }
    @Override public long readLong() { return p.readLong(); }
    @Override public String readString() { return p.readString(); }
    @Override public byte[] readByteArray() { return p.createByteArray(); }
    @Override public int[] readIntArray() { return p.createIntArray(); }
    @Override public long[] readLongArray() { return p.createLongArray(); }
    @Override public float[] readFloatArray() { return p.createFloatArray(); }
    @Override public double[] readDoubleArray() { return p.createDoubleArray(); }
    @Override public boolean[] readBooleanArray() { return p.createBooleanArray(); }
    @Override public String[] readStringArray() { return p.createStringArray(); }
    @Override public List<String> readStringList() { return p.createStringArrayList(); }
    @Override public int dataPosition() { return p.dataPosition(); }
    @Override public void setDataPosition(int position) { p.setDataPosition(position); }
    @Override public int dataSize() { return p.dataSize(); }
    @Override public int dataAvail() { return p.dataAvail(); }
    @Override public void enforceInterface(String descriptor) { p.enforceInterface(descriptor); }
    @Override public void enforceNoDataAvail() { p.enforceNoDataAvail(); }
    @Override public void readException() { p.readException(); }
    @Override public byte[] marshall() { return p.marshall(); }
    @Override public BundleData readBundle() {
      Bundle b = p.readBundle(app.getClassLoader());
      return b == null ? null : fromBundle(b);
    }
    @Override public String readParcelableClassName() { return p.readString(); }
    @Override public Component readComponent() {
      ComponentName cn = ComponentName.CREATOR.createFromParcel(p);
      return cn == null ? null : new Component(cn.getPackageName(), cn.getClassName());
    }
    @Override public String readUri() {
      Uri u = Uri.CREATOR.createFromParcel(p);
      return u == null ? null : u.toString();
    }
    @Override public LocationFix readLocation() {
      Location l = Location.CREATOR.createFromParcel(p);
      return l == null ? null : fromLocation(l);
    }
    @Override public IntentFilterSpec readIntentFilter() {
      IntentFilter f = IntentFilter.CREATOR.createFromParcel(p);
      return f == null ? null : fromIntentFilter(f);
    }
    @Override public Request readIntent() {
      Intent i = Intent.CREATOR.createFromParcel(p);
      return i == null ? null : fromIntent(i);
    }
    @Override public ResultCallback readResultReceiver() {
      ResultReceiver rr = ResultReceiver.CREATOR.createFromParcel(p);
      return rr == null ? null : toResultCallback(rr);
    }
    @Override public MessageData readMessage() {
      Message m = Message.CREATOR.createFromParcel(p);
      return m == null ? null : fromMessage(m);
    }
    @Override public FdHandle readFileDescriptor() {
      ParcelFileDescriptor fd = ParcelFileDescriptor.CREATOR.createFromParcel(p);
      return fd == null ? null : new PfdHandle(fd);
    }
    @Override public RemoteBinder readStrongBinder() {
      IBinder b = p.readStrongBinder();
      return b == null ? null : new BinderHandle(b);
    }
  }

  private final class Writer implements Output {
    private final Parcel p;
    Writer(Parcel p) { this.p = p; }

    @Override public void writeNoException() { p.writeNoException(); }
    @Override public void writeFloat(float value) { p.writeFloat(value); }
    @Override public void writeDouble(double value) { p.writeDouble(value); }
    @Override public void writeInt(int value) { p.writeInt(value); }
    @Override public void writeLong(long value) { p.writeLong(value); }
    @Override public void writeString(String value) { p.writeString(value); }
    @Override public void writeByteArray(byte[] value) { p.writeByteArray(value); }
    @Override public void writeByteArray(byte[] value, int offset, int count) { p.writeByteArray(value, offset, count); }
    @Override public void writeIntArray(int[] value) { p.writeIntArray(value); }
    @Override public void writeLongArray(long[] value) { p.writeLongArray(value); }
    @Override public void writeFloatArray(float[] value) { p.writeFloatArray(value); }
    @Override public void writeDoubleArray(double[] value) { p.writeDoubleArray(value); }
    @Override public void writeBooleanArray(boolean[] value) { p.writeBooleanArray(value); }
    @Override public void writeStringArray(String[] value) { p.writeStringArray(value); }
    @Override public void writeStringList(List<String> value) { p.writeStringList(value); }
    @Override public int dataPosition() { return p.dataPosition(); }
    @Override public void setDataPosition(int position) { p.setDataPosition(position); }
    @Override public int dataSize() { return p.dataSize(); }
    @Override public void writeInterfaceToken(String descriptor) { p.writeInterfaceToken(descriptor); }
    @Override public void writeException(RuntimeException exception) { p.writeException(exception); }
    @Override public void unmarshall(byte[] bytes, int offset, int count) { p.unmarshall(bytes, offset, count); }
    @Override public void writeBundle(BundleData bundle) { p.writeBundle(bundle == null ? null : toBundle(bundle)); }
    @Override public void writeParcelable(String className, Consumer<Output> body) {
      if (className == null) { p.writeString(null); return; }
      p.writeString(className);
      body.accept(this);
    }
    @Override public void writeComponent(Component component) {
      toComponentName(component).writeToParcel(p, 0);
    }
    @Override public void writeUri(String uri) {
      Uri.writeToParcel(p, uri == null ? null : Uri.parse(uri));
    }
    @Override public void writeLocation(LocationFix location) {
      toLocation(location).writeToParcel(p, 0);
    }
    @Override public void writeIntentFilter(IntentFilterSpec filter) {
      toIntentFilter(filter).writeToParcel(p, 0);
    }
    @Override public void writeIntent(Request intent) {
      toIntent(intent).writeToParcel(p, 0);
    }
    @Override public void writeMessage(MessageData message) {
      toMessage(message).writeToParcel(p, 0);
    }
    @Override public void writeCursorWindow(int startPosition, int numColumns, List<Object[]> rows) {
      try (CursorWindow window = new CursorWindow("portable", WINDOW_BYTES)) {
        window.setStartPosition(startPosition);
        window.setNumColumns(numColumns);
        int r = startPosition;
        for (Object[] row : rows) {
          if (!window.allocRow()) throw new IllegalStateException("CursorWindow full at row " + r);
          for (int c = 0; c < row.length; c++) {
            Object v = row[c];
            boolean ok = v == null ? window.putNull(r, c)
                : v instanceof byte[] bytes ? window.putBlob(bytes, r, c)
                : v instanceof Number num && (v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte)
                    ? window.putLong(num.longValue(), r, c)
                : v instanceof Number num ? window.putDouble(num.doubleValue(), r, c)
                : window.putString(String.valueOf(v), r, c);
            if (!ok) {
              window.freeLastRow();
              throw new IllegalStateException("CursorWindow cell too large at row " + r + " col " + c);
            }
          }
          r++;
        }
        window.writeToParcel(p, 0);
      }
    }
    @Override public void writeFileDescriptor(FdHandle fd) {
      if (fd == null) { p.writeInt(0); return; }
      ((PfdHandle) fd).pfd.writeToParcel(p, 0);
    }
    @Override public void writeStrongBinder(Endpoint endpoint) {
      p.writeStrongBinder(endpoint == null ? null : toBinder(endpoint));
    }
    @Override public void writeStrongBinder(RemoteBinder binder) {
      p.writeStrongBinder(binder == null ? null : ((BinderHandle) binder).raw);
    }
  }

  // ---- Converters ----

  private static ComponentName toComponentName(Component c) {
    return new ComponentName(c.packageName(), c.className());
  }

  private Request fromIntent(Intent intent) {
    if (intent == null) return null;
    ComponentName cn = intent.getComponent();
    Component comp = cn == null ? null : new Component(cn.getPackageName(), cn.getClassName());
    Set<String> cats = intent.getCategories();
    Bundle rawExtras = intent.getExtras();
    BundleData extras = rawExtras == null ? BundleData.empty() : fromBundle(rawExtras);
    return new Request(comp, intent.getAction(), intent.getPackage(), intent.getType(),
        intent.getDataString(), cats == null ? Set.of() : cats, intent.getFlags(), extras);
  }

  private Intent toIntent(Request request) {
    Intent intent = new Intent();
    if (request.action() != null) intent.setAction(request.action());
    if (request.data() != null && request.type() != null) intent.setDataAndType(Uri.parse(request.data()), request.type());
    else if (request.data() != null) intent.setData(Uri.parse(request.data()));
    else if (request.type() != null) intent.setType(request.type());
    if (request.packageName() != null) intent.setPackage(request.packageName());
    if (request.component() != null) intent.setComponent(toComponentName(request.component()));
    for (String cat : request.categories()) intent.addCategory(cat);
    if (request.flags() != 0) intent.setFlags(request.flags());
    if (!request.extras().isEmpty()) intent.putExtras(toBundle(request.extras()));
    return intent;
  }

  private static LocationFix fromLocation(Location l) {
    return new LocationFix(
        l.getProvider(),
        l.getLatitude(),
        l.getLongitude(),
        l.getAccuracy(),
        l.getTime(),
        l.getElapsedRealtimeNanos(),
        l.hasAltitude(), l.hasAltitude() ? l.getAltitude() : 0.0,
        l.hasSpeed(), l.hasSpeed() ? l.getSpeed() : 0f,
        l.hasBearing(), l.hasBearing() ? l.getBearing() : 0f);
  }

  private static Location toLocation(LocationFix fix) {
    Location l = new Location(fix.provider());
    l.setLatitude(fix.latitude());
    l.setLongitude(fix.longitude());
    l.setAccuracy(fix.accuracy());
    l.setTime(fix.timeMs());
    l.setElapsedRealtimeNanos(fix.elapsedRealtimeNanos());
    if (fix.hasAltitude()) l.setAltitude(fix.altitude());
    if (fix.hasSpeed()) l.setSpeed(fix.speed());
    if (fix.hasBearing()) l.setBearing(fix.bearing());
    return l;
  }

  private static IntentFilter toIntentFilter(IntentFilterSpec spec) {
    IntentFilter filter = new IntentFilter();
    for (String a : spec.actions()) filter.addAction(a);
    for (String c : spec.categories()) filter.addCategory(c);
    for (String s : spec.schemes()) filter.addDataScheme(s);
    for (String auth : spec.authorities()) filter.addDataAuthority(auth, null);
    for (String p : spec.paths()) filter.addDataPath(p, android.os.PatternMatcher.PATTERN_LITERAL);
    for (String p : spec.pathPrefixes()) filter.addDataPath(p, android.os.PatternMatcher.PATTERN_PREFIX);
    return filter;
  }

  private static IntentFilterSpec fromIntentFilter(IntentFilter filter) {
    List<String> actions = new ArrayList<>();
    for (int i = 0; i < filter.countActions(); i++) actions.add(filter.getAction(i));
    List<String> categories = new ArrayList<>();
    for (int i = 0; i < filter.countCategories(); i++) categories.add(filter.getCategory(i));
    List<String> schemes = new ArrayList<>();
    for (int i = 0; i < filter.countDataSchemes(); i++) schemes.add(filter.getDataScheme(i));
    List<String> authorities = new ArrayList<>();
    for (int i = 0; i < filter.countDataAuthorities(); i++) authorities.add(filter.getDataAuthority(i).getHost());
    List<String> paths = new ArrayList<>();
    List<String> prefixes = new ArrayList<>();
    for (int i = 0; i < filter.countDataPaths(); i++) {
      android.os.PatternMatcher pm = filter.getDataPath(i);
      if (pm.getType() == android.os.PatternMatcher.PATTERN_PREFIX) prefixes.add(pm.getPath());
      else paths.add(pm.getPath());
    }
    return new IntentFilterSpec(actions, categories, schemes, authorities, paths, prefixes);
  }

  private ResultCallback toResultCallback(ResultReceiver rr) {
    return (code, data) -> {
      Parcel p = Parcel.obtain();
      try {
        rr.writeToParcel(p, 0);
        p.setDataPosition(0);
        IResultReceiver.Stub.asInterface(p.readStrongBinder()).send(code, data == null ? null : toBundle(data));
      } catch (RemoteException e) {
        System.err.println("[apksim] portable ResultReceiver delivery failed: " + e);
      } finally {
        p.recycle();
      }
    };
  }

  private MessageData fromMessage(Message m) {
    Object obj = convertFromAndroid(m.obj);
    Bundle peek = m.peekData();
    BundleData data = peek == null ? null : fromBundle(peek);
    RemoteBinder replyTo = m.replyTo == null ? null : new BinderHandle(m.replyTo.getBinder());
    return new MessageData(m.what, m.arg1, m.arg2, obj, data, replyTo);
  }

  private Message toMessage(MessageData md) {
    Message m = Message.obtain();
    m.what = md.what();
    m.arg1 = md.arg1();
    m.arg2 = md.arg2();
    m.obj = convertToAndroid(md.obj());
    if (md.data() != null) m.setData(toBundle(md.data()));
    if (md.replyTo() != null) m.replyTo = new Messenger(((BinderHandle) md.replyTo()).raw);
    return m;
  }

  @SuppressWarnings("deprecation")
  private BundleData fromBundle(Bundle b) {
    b.setClassLoader(app.getClassLoader());
    BundleData out = new BundleData();
    for (String key : b.keySet()) {
      out.put(key, convertFromAndroid(b.get(key)));
    }
    return out;
  }

  private Object convertFromAndroid(Object value) {
    if (value == null) return null;
    if (value instanceof String || value instanceof Number || value instanceof Boolean
        || value instanceof Character || value instanceof byte[] || value instanceof int[]
        || value instanceof long[] || value instanceof float[] || value instanceof double[]
        || value instanceof boolean[] || value instanceof String[]) {
      return value;
    }
    if (value instanceof Bundle nested) return fromBundle(nested);
    if (value instanceof ComponentName cn) return new Component(cn.getPackageName(), cn.getClassName());
    if (value instanceof Uri u) return new UriValue(u.toString());
    if (value instanceof Intent i) return fromIntent(i);
    if (value instanceof Location l) return fromLocation(l);
    if (value instanceof IBinder b) return new BinderHandle(b);
    if (value instanceof Messenger m) return new BinderHandle(m.getBinder());
    if (value instanceof ParcelFileDescriptor pfd) return new PfdHandle(pfd);
    if (value instanceof ResultReceiver rr) return toResultCallback(rr);
    if (value instanceof Parcelable parcelable) {
      return new ParcelableRef() {
        @Override public String className() { return parcelable.getClass().getName(); }
        @Override public void read(Consumer<Input> reader) {
          Parcel tmp = Parcel.obtain();
          try {
            parcelable.writeToParcel(tmp, 0);
            tmp.setDataPosition(0);
            reader.accept(new Reader(tmp));
          } finally {
            tmp.recycle();
          }
        }
      };
    }
    if (value instanceof List<?> list) {
      List<Object> converted = new ArrayList<>(list.size());
      for (Object item : list) converted.add(convertFromAndroid(item));
      return converted;
    }
    return value;
  }

  private Bundle toBundle(BundleData data) {
    Bundle out = new Bundle();
    for (Map.Entry<String, Object> entry : data.asMap().entrySet()) {
      String k = entry.getKey();
      Object v = entry.getValue();
      if (v == null) out.putString(k, null);
      else if (v instanceof String s) out.putString(k, s);
      else if (v instanceof Integer n) out.putInt(k, n);
      else if (v instanceof Long n) out.putLong(k, n);
      else if (v instanceof Boolean b) out.putBoolean(k, b);
      else if (v instanceof Float f) out.putFloat(k, f);
      else if (v instanceof Double d) out.putDouble(k, d);
      else if (v instanceof Byte b) out.putByte(k, b);
      else if (v instanceof Short s) out.putShort(k, s);
      else if (v instanceof byte[] a) out.putByteArray(k, a);
      else if (v instanceof int[] a) out.putIntArray(k, a);
      else if (v instanceof long[] a) out.putLongArray(k, a);
      else if (v instanceof float[] a) out.putFloatArray(k, a);
      else if (v instanceof double[] a) out.putDoubleArray(k, a);
      else if (v instanceof boolean[] a) out.putBooleanArray(k, a);
      else if (v instanceof String[] a) out.putStringArray(k, a);
      else if (v instanceof BundleData nested) out.putBundle(k, toBundle(nested));
      else if (v instanceof Component c) out.putParcelable(k, toComponentName(c));
      else if (v instanceof UriValue u) out.putParcelable(k, Uri.parse(u.value()));
      else if (v instanceof Request req) out.putParcelable(k, toIntent(req));
      else if (v instanceof LocationFix loc) out.putParcelable(k, toLocation(loc));
      else if (v instanceof FdHandle fd) out.putParcelable(k, ((PfdHandle) fd).pfd);
      else if (v instanceof RemoteBinder b) out.putBinder(k, ((BinderHandle) b).raw);
      else if (v instanceof Endpoint ep) out.putBinder(k, toBinder(ep));
      else if (v instanceof NamedParcelable np) out.putParcelable(k, instantiateNamedParcelable(np));
      else if (v instanceof List<?> list) {
        if (!list.isEmpty() && list.get(0) instanceof String) {
          ArrayList<String> sl = new ArrayList<>(list.size());
          for (Object o : list) sl.add((String) o);
          out.putStringArrayList(k, sl);
        } else {
          ArrayList<Parcelable> pl = new ArrayList<>(list.size());
          for (Object o : list) {
            if (o instanceof NamedParcelable np) pl.add(instantiateNamedParcelable(np));
            else pl.add((Parcelable) convertToAndroid(o));
          }
          out.putParcelableArrayList(k, pl);
        }
      } else throw new IllegalArgumentException("Unsupported Bundle value " + v.getClass().getName());
    }
    return out;
  }

  private Object convertToAndroid(Object v) {
    if (v == null) return null;
    if (v instanceof BundleData b) return toBundle(b);
    if (v instanceof Request r) return toIntent(r);
    if (v instanceof Component c) return toComponentName(c);
    if (v instanceof UriValue u) return Uri.parse(u.value());
    if (v instanceof LocationFix loc) return toLocation(loc);
    if (v instanceof FdHandle fd) return ((PfdHandle) fd).pfd;
    if (v instanceof RemoteBinder b) return ((BinderHandle) b).raw;
    if (v instanceof Endpoint ep) return toBinder(ep);
    if (v instanceof NamedParcelable np) return instantiateNamedParcelable(np);
    return v;
  }

  // A plugin can supply the wire format, but the receiving app must have the actual CREATOR.
  private Parcelable instantiateNamedParcelable(NamedParcelable np) {
    Parcel tmp = Parcel.obtain();
    try {
      tmp.writeString(np.className());
      np.writer().accept(new Writer(tmp));
      tmp.setDataPosition(0);
      return tmp.readParcelable(app.getClassLoader());
    } finally {
      tmp.recycle();
    }
  }
}
