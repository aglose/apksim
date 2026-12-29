package dev.apksim.plugin;

import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;
import java.util.function.Predicate;

/**
 * A service plugin that can be built with just the API JAR and a JDK (no Android SDK).
 * Uses the same API 1 descriptor, instance lifetime and close contract as {@link ApksimPlugin}.
 * For Android-specific APIs, implement {@link ApksimPlugin} directly.
 */
public interface PortablePlugin extends ApksimPlugin {
  int FIRST_CALL_TRANSACTION = 1;
  int LAST_CALL_TRANSACTION = 0x00ffffff;
  int INTERFACE_TRANSACTION = 0x5f4e5446;
  int FLAG_ONEWAY = 1;

  int APP_FLAG_SYSTEM = 1;
  int APP_FLAG_INSTALLED = 1 << 23;

  void install(Registry registry) throws Exception;

  @Override default void onInstall(PluginContext context) throws Exception {
    install(context.portable());
  }

  /**
   * Registration is synchronous and valid only during {@link #install(Registry)}.
   * Use {@link #host()} for runtime operations that remain valid until {@link #close()}.
   */
  interface Registry {
    String packageName();
    void addPackage(String name, long version);
    default void addPackage(PackageSpec spec) { addPackage(spec.packageName(), spec.versionCode()); }
    void addBoundService(Component component, Predicate<Request> matches, Handler handler);
    default void addBoundService(ServiceSpec spec, Predicate<Request> matches, Handler handler) {
      addBoundService(spec.component(), matches, handler);
    }
    Host host();
  }

  /** Runtime host capabilities available from {@link #install(Registry)} until {@link #close()}. */
  interface Host {
    String packageName();
    boolean checkPermission(String permission);
    long elapsedRealtimeMs();
    long currentTimeMs();
    void postMain(Runnable task);
    void postMainDelayed(Runnable task, long delayMs);
    void runWithCallingUid(int uid, Runnable action);
    LocationFix currentLocation();
    AutoCloseable observeLocation(Consumer<LocationFix> observer);
    FdHandle createReadableFd(byte[] bytes) throws IOException;
    FdPipe createPipe() throws IOException;
    FdHandle openAppUri(String uri, String mode) throws IOException;
    List<ServiceSpec> queryAppServices(Request intent);
    List<Component> queryAppReceivers(Request intent);
    List<ActivitySpec> queryAppActivities(Request intent, boolean defaultOnly);
    AppBinding bindAppService(Request intent, Consumer<RemoteBinder> onConnected,
        Runnable onDisconnected, Runnable onNullBinding);
    void sendBroadcast(Request intent);
    AutoCloseable registerReceiver(String action, Consumer<Request> onReceive);
    boolean startAppActivity(Request intent);
    String[] stringArrayResource(String name);
    boolean isWatch();
    String deviceKind();
    String systemProperty(String key);
    void addShutdownHook(Runnable action);
  }

  record Component(String packageName, String className) {
    public String flattenToShortString() {
      if (className != null && packageName != null && className.startsWith(packageName + ".")) {
        return packageName + "/" + className.substring(packageName.length());
      }
      return packageName + "/" + className;
    }

    public String shortClassName() {
      if (className != null && packageName != null && className.startsWith(packageName + ".")) {
        return className.substring(packageName.length());
      }
      return className;
    }
  }

  /** Portable representation of an Android {@code IntentFilter}. */
  record IntentFilterSpec(
      List<String> actions,
      List<String> categories,
      List<String> schemes,
      List<String> authorities,
      List<String> paths,
      List<String> pathPrefixes) {
    public IntentFilterSpec {
      actions = actions == null ? List.of() : List.copyOf(actions);
      categories = categories == null ? List.of() : List.copyOf(categories);
      schemes = schemes == null ? List.of() : List.copyOf(schemes);
      authorities = authorities == null ? List.of() : List.copyOf(authorities);
      paths = paths == null ? List.of() : List.copyOf(paths);
      pathPrefixes = pathPrefixes == null ? List.of() : List.copyOf(pathPrefixes);
    }

    public static IntentFilterSpec ofAction(String action) {
      return new IntentFilterSpec(List.of(action), List.of(), List.of(), List.of(), List.of(), List.of());
    }

    /** Matches an action and optional URI string using Android's IntentFilter semantics for wearable/service filters. */
    public boolean matches(String action, String uriString) {
      if (!actions.isEmpty() && (action == null || !actions.contains(action))) return false;
      if (schemes.isEmpty() && authorities.isEmpty() && paths.isEmpty() && pathPrefixes.isEmpty()) return true;
      if (uriString == null) return false;
      java.net.URI parsed;
      try {
        parsed = java.net.URI.create(uriString);
      } catch (IllegalArgumentException e) {
        return false;
      }
      if (!schemes.isEmpty() && (parsed.getScheme() == null || !schemes.contains(parsed.getScheme()))) return false;
      if (!authorities.isEmpty()) {
        String host = parsed.getHost();
        boolean matched = false;
        for (String auth : authorities) {
          if ("*".equals(auth) || (host != null && auth.equals(host))) {
            matched = true;
            break;
          }
        }
        if (!matched) return false;
      }
      if (!paths.isEmpty() || !pathPrefixes.isEmpty()) {
        String path = parsed.getPath();
        if (path == null) return false;
        boolean matched = paths.contains(path);
        if (!matched) {
          for (String prefix : pathPrefixes) {
            if (path.startsWith(prefix)) {
              matched = true;
              break;
            }
          }
        }
        if (!matched) return false;
      }
      return true;
    }
  }

  record ServiceSpec(
      Component component,
      String permission,
      boolean exported,
      boolean enabled,
      List<IntentFilterSpec> filters) {
    public ServiceSpec {
      Objects.requireNonNull(component, "component");
      filters = filters == null ? List.of() : List.copyOf(filters);
    }

    public ServiceSpec(Component component) {
      this(component, null, true, true, List.of());
    }

    public ServiceSpec(Component component, String permission, boolean exported, boolean enabled) {
      this(component, permission, exported, enabled, List.of());
    }
  }

  record ActivitySpec(Component component, String permission, boolean exported, boolean enabled) {}

  /** Synthetic package metadata including X.509 DER signing certificates and declared services. */
  record PackageSpec(
      String packageName,
      long versionCode,
      String versionName,
      List<byte[]> signingCertificates,
      int uid,
      int targetSdk,
      int applicationFlags,
      boolean enabled,
      List<ServiceSpec> services) {
    public PackageSpec {
      Objects.requireNonNull(packageName, "packageName");
      signingCertificates = signingCertificates == null ? List.of()
          : signingCertificates.stream().map(byte[]::clone).toList();
      services = services == null ? List.of() : List.copyOf(services);
    }

    public static PackageSpec of(String packageName, long versionCode) {
      return new PackageSpec(packageName, versionCode, null, List.of(), 0, 35, APP_FLAG_INSTALLED, true, List.of());
    }
  }

  /** Distinguishes an Android {@code Uri} value from a plain {@code String} inside {@link BundleData}. */
  record UriValue(String value) {}

  /** Writes a named {@code Parcelable} (such as a client library class) into a Parcel or {@link BundleData}. */
  record NamedParcelable(String className, Consumer<Output> writer) {
    public NamedParcelable {
      Objects.requireNonNull(className, "className");
      Objects.requireNonNull(writer, "writer");
    }
  }

  /** Read-only view of an arbitrary (including R8-renamed) {@code Parcelable} encountered inside a {@link BundleData}. */
  interface ParcelableRef {
    String className();
    void read(Consumer<Input> reader);
  }

  /** Portable handle to an Android {@code ResultReceiver}. */
  @FunctionalInterface interface ResultCallback {
    void send(int resultCode, BundleData data);
  }

  /** Portable representation of an Android {@code Message} for {@code Messenger} IPC. */
  record MessageData(int what, int arg1, int arg2, Object obj, BundleData data, RemoteBinder replyTo) {
    public MessageData(int what, Object obj, BundleData data, RemoteBinder replyTo) {
      this(what, 0, 0, obj, data, replyTo);
    }
  }

  /** Portable location fix backed by the active simulator's location controls. */
  record LocationFix(
      String provider,
      double latitude,
      double longitude,
      float accuracy,
      long timeMs,
      long elapsedRealtimeNanos,
      boolean hasAltitude,
      double altitude,
      boolean hasSpeed,
      float speed,
      boolean hasBearing,
      float bearing) {
    public LocationFix(String provider, double latitude, double longitude, float accuracy,
        long timeMs, long elapsedRealtimeNanos) {
      this(provider, latitude, longitude, accuracy, timeMs, elapsedRealtimeNanos,
          false, 0.0, false, 0f, false, 0f);
    }
  }

  /** Portable key-value map corresponding to {@code android.os.Bundle}. */
  final class BundleData {
    private static final BundleData EMPTY = new BundleData(Map.of(), true);
    private final Map<String, Object> entries;
    private final boolean frozen;

    public BundleData() {
      this.entries = new LinkedHashMap<>();
      this.frozen = false;
    }

    private BundleData(Map<String, Object> entries, boolean frozen) {
      this.entries = frozen ? Collections.unmodifiableMap(new LinkedHashMap<>(entries)) : new LinkedHashMap<>(entries);
      this.frozen = frozen;
    }

    public static BundleData empty() { return EMPTY; }
    public static BundleData of(Map<String, Object> map) { return new BundleData(map, false); }

    private void checkMutable() {
      if (frozen) throw new UnsupportedOperationException("immutable BundleData");
    }

    public BundleData put(String key, Object value) {
      checkMutable();
      entries.put(key, value);
      return this;
    }
    public BundleData putString(String key, String value) { return put(key, value); }
    public BundleData putInt(String key, int value) { return put(key, value); }
    public BundleData putLong(String key, long value) { return put(key, value); }
    public BundleData putBoolean(String key, boolean value) { return put(key, value); }
    public BundleData putFloat(String key, float value) { return put(key, value); }
    public BundleData putDouble(String key, double value) { return put(key, value); }
    public BundleData putByteArray(String key, byte[] value) { return put(key, value); }
    public BundleData putStringArray(String key, String[] value) { return put(key, value); }
    public BundleData putBundle(String key, BundleData value) { return put(key, value); }
    public BundleData putComponent(String key, Component value) { return put(key, value); }
    public BundleData putUri(String key, String value) { return put(key, value == null ? null : new UriValue(value)); }
    public BundleData putIntent(String key, Request value) { return put(key, value); }
    public BundleData putBinder(String key, RemoteBinder value) { return put(key, value); }
    public BundleData putEndpoint(String key, Endpoint value) { return put(key, value); }
    public BundleData putParcelable(String key, NamedParcelable value) { return put(key, value); }
    public BundleData putParcelableList(String key, List<NamedParcelable> value) {
      return put(key, value == null ? null : new ArrayList<>(value));
    }

    public Object get(String key) { return entries.get(key); }
    public boolean containsKey(String key) { return entries.containsKey(key); }
    public String getString(String key) { return entries.get(key) instanceof String s ? s : null; }
    public int getInt(String key, int fallback) { return entries.get(key) instanceof Number n ? n.intValue() : fallback; }
    public long getLong(String key, long fallback) { return entries.get(key) instanceof Number n ? n.longValue() : fallback; }
    public boolean getBoolean(String key, boolean fallback) { return entries.get(key) instanceof Boolean b ? b : fallback; }
    public byte[] getByteArray(String key) { return entries.get(key) instanceof byte[] b ? b : null; }
    public BundleData getBundle(String key) { return entries.get(key) instanceof BundleData b ? b : null; }
    public Component getComponent(String key) { return entries.get(key) instanceof Component c ? c : null; }
    public Request getIntent(String key) { return entries.get(key) instanceof Request r ? r : null; }
    public RemoteBinder getBinder(String key) { return entries.get(key) instanceof RemoteBinder b ? b : null; }
    public ParcelableRef getParcelableRef(String key) { return entries.get(key) instanceof ParcelableRef p ? p : null; }
    public ResultCallback getResultCallback(String key) { return entries.get(key) instanceof ResultCallback c ? c : null; }
    public Set<String> keys() { return Collections.unmodifiableSet(entries.keySet()); }
    public Map<String, Object> asMap() { return Collections.unmodifiableMap(entries); }
    public boolean isEmpty() { return entries.isEmpty(); }
    public int size() { return entries.size(); }

    public BundleData copy() { return new BundleData(entries, false); }
    @Override public String toString() { return "BundleData" + entries; }
  }

  /**
   * Portable representation of an Android {@code Intent}.
   * All fields are optional. The intent's package can differ from its explicit component.
   */
  record Request(
      Component component,
      String action,
      String packageName,
      String type,
      String data,
      Set<String> categories,
      int flags,
      BundleData extras) {
    public Request {
      categories = categories == null ? Set.of() : Collections.unmodifiableSet(new LinkedHashSet<>(categories));
      extras = extras == null ? BundleData.empty() : extras;
    }

    /** Original 3-argument constructor kept for binary and source compatibility. */
    public Request(Component component, String action, String packageName) {
      this(component, action, packageName, null, null, Set.of(), 0, BundleData.empty());
    }

    public static Request ofAction(String action) {
      return new Request(null, action, null, null, null, Set.of(), 0, BundleData.empty());
    }

    public static Request ofComponent(Component component) {
      return new Request(component, null, null, null, null, Set.of(), 0, BundleData.empty());
    }

    public Request withComponent(Component c) { return new Request(c, action, packageName, type, data, categories, flags, extras); }
    public Request withAction(String a) { return new Request(component, a, packageName, type, data, categories, flags, extras); }
    public Request withPackage(String p) { return new Request(component, action, p, type, data, categories, flags, extras); }
    public Request withType(String t) { return new Request(component, action, packageName, t, data, categories, flags, extras); }
    public Request withData(String d) { return new Request(component, action, packageName, type, d, categories, flags, extras); }
    public Request withFlags(int f) { return new Request(component, action, packageName, type, data, categories, f, extras); }
    public Request withExtras(BundleData e) { return new Request(component, action, packageName, type, data, categories, flags, e); }
    public Request withCategory(String cat) {
      Set<String> next = new LinkedHashSet<>(categories);
      next.add(cat);
      return new Request(component, action, packageName, type, data, next, flags, extras);
    }
    public boolean hasCategory(String cat) { return categories.contains(cat); }
  }

  /** Portable handle to an Android {@code ParcelFileDescriptor}. */
  interface FdHandle extends Closeable {
    InputStream openInputStream() throws IOException;
    OutputStream openOutputStream() throws IOException;
    byte[] readAllBytes() throws IOException;
    boolean isClosed();
    @Override void close() throws IOException;
  }

  /** A pair of connected pipe ends ({@code readEnd} reads what is written to {@code writeEnd}). */
  record FdPipe(FdHandle readEnd, FdHandle writeEnd) implements Closeable {
    @Override public void close() throws IOException {
      IOException first = null;
      try { if (readEnd != null) readEnd.close(); } catch (IOException e) { first = e; }
      try { if (writeEnd != null) writeEnd.close(); } catch (IOException e) { if (first == null) first = e; }
      if (first != null) throw first;
    }
  }

  /** Active binding to an app service, created by {@link Host#bindAppService}. */
  interface AppBinding extends Closeable {
    @Override void close();
  }

  /**
   * Portable handle to a client or app {@code IBinder}.
   * Implementations use underlying binder identity for {@code equals} and {@code hashCode}.
   */
  interface RemoteBinder {
    String interfaceDescriptor();
    boolean isAlive();
    boolean transact(int code, Consumer<Output> data, Consumer<Input> reply, int flags) throws IOException;
    default boolean transactOneway(int code, Consumer<Output> data) throws IOException {
      return transact(code, data, null, FLAG_ONEWAY);
    }
    default void sendMessage(MessageData message) throws IOException {
      transactOneway(FIRST_CALL_TRANSACTION, out -> {
        out.writeInterfaceToken("android.os.IMessenger");
        out.writeInt(1);
        out.writeMessage(message);
      });
    }
    void linkToDeath(Runnable onDeath);
    boolean unlinkToDeath(Runnable onDeath);
  }

  @FunctionalInterface interface Handler {
    /** Return null to refuse this bind. */
    Endpoint bind(Request request);
  }

  @FunctionalInterface interface Endpoint {
    /** The arguments are borrowed for this call. The reply may be null for a one-way transaction. */
    boolean transact(int code, Input data, Output reply, int flags);
    /** Optional AIDL interface descriptor returned for {@link #INTERFACE_TRANSACTION}. */
    default String interfaceDescriptor() { return null; }
    /** Called when all client connections to this bound endpoint unbind. */
    default void onUnbind(Request request) {}
    /** Called if a client rebinds after {@link #onUnbind(Request)}. */
    default void onRebind(Request request) {}
    /** Called on plugin teardown or test reset. */
    default void onDestroy() {}
  }

  interface Input {
    int readInt();
    long readLong();
    String readString();
    default boolean readBoolean() { return readInt() != 0; }
    default byte readByte() { return (byte) readInt(); }
    default short readShort() { return (short) readInt(); }
    default float readFloat() { return Float.intBitsToFloat(readInt()); }
    default double readDouble() { return Double.longBitsToDouble(readLong()); }
    byte[] readByteArray();
    int[] readIntArray();
    long[] readLongArray();
    float[] readFloatArray();
    double[] readDoubleArray();
    boolean[] readBooleanArray();
    String[] readStringArray();
    List<String> readStringList();
    int dataPosition();
    void setDataPosition(int position);
    int dataSize();
    int dataAvail();
    void enforceInterface(String descriptor);
    void enforceNoDataAvail();
    void readException();
    byte[] marshall();
    BundleData readBundle();
    String readParcelableClassName();
    Component readComponent();
    String readUri();
    LocationFix readLocation();
    IntentFilterSpec readIntentFilter();
    Request readIntent();
    ResultCallback readResultReceiver();
    MessageData readMessage();
    FdHandle readFileDescriptor();
    RemoteBinder readStrongBinder();
  }

  interface Output {
    void writeNoException();
    void writeInt(int value);
    void writeLong(long value);
    void writeString(String value);
    default void writeBoolean(boolean value) { writeInt(value ? 1 : 0); }
    default void writeByte(byte value) { writeInt(value); }
    default void writeShort(short value) { writeInt(value); }
    default void writeFloat(float value) { writeInt(Float.floatToRawIntBits(value)); }
    default void writeDouble(double value) { writeLong(Double.doubleToRawLongBits(value)); }
    void writeByteArray(byte[] value);
    void writeByteArray(byte[] value, int offset, int count);
    void writeIntArray(int[] value);
    void writeLongArray(long[] value);
    void writeFloatArray(float[] value);
    void writeDoubleArray(double[] value);
    void writeBooleanArray(boolean[] value);
    void writeStringArray(String[] value);
    void writeStringList(List<String> value);
    int dataPosition();
    void setDataPosition(int position);
    int dataSize();
    void writeInterfaceToken(String descriptor);
    void writeException(RuntimeException exception);
    void unmarshall(byte[] bytes, int offset, int count);
    void writeBundle(BundleData bundle);
    void writeParcelable(String className, Consumer<Output> body);
    void writeComponent(Component component);
    void writeUri(String uri);
    void writeLocation(LocationFix location);
    void writeIntentFilter(IntentFilterSpec filter);
    void writeIntent(Request intent);
    void writeMessage(MessageData message);
    void writeCursorWindow(int startPosition, int numColumns, List<Object[]> rows);
    void writeFileDescriptor(FdHandle fd);
    void writeStrongBinder(Endpoint endpoint);
    void writeStrongBinder(RemoteBinder binder);
  }
}
