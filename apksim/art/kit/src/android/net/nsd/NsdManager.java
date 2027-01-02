package android.net.nsd;

import android.net.Network;
import android.net.NetworkRequest;
import android.os.Handler;
import android.os.Looper;
import java.net.InetAddress;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.Executor;

/**
 * Services on the local network. Nothing is said or asked on the computer's own network: an app finds the services it
 * registered itself, as it would on a phone alone in its network.
 */
public final class NsdManager {
  public static final String ACTION_NSD_STATE_CHANGED = "android.net.nsd.STATE_CHANGED", EXTRA_NSD_STATE = "nsd_state";
  public static final int NSD_STATE_DISABLED = 1, NSD_STATE_ENABLED = 2, PROTOCOL_DNS_SD = 1;
  public static final int FAILURE_INTERNAL_ERROR = 0, FAILURE_ALREADY_ACTIVE = 3, FAILURE_MAX_LIMIT = 4, FAILURE_OPERATION_NOT_RUNNING = 5, FAILURE_BAD_PARAMETERS = 6;

  public interface DiscoveryListener {
    void onStartDiscoveryFailed(String serviceType, int errorCode);
    void onStopDiscoveryFailed(String serviceType, int errorCode);
    void onDiscoveryStarted(String serviceType);
    void onDiscoveryStopped(String serviceType);
    void onServiceFound(NsdServiceInfo serviceInfo);
    void onServiceLost(NsdServiceInfo serviceInfo);
  }
  public interface RegistrationListener {
    void onRegistrationFailed(NsdServiceInfo serviceInfo, int errorCode);
    void onUnregistrationFailed(NsdServiceInfo serviceInfo, int errorCode);
    void onServiceRegistered(NsdServiceInfo serviceInfo);
    void onServiceUnregistered(NsdServiceInfo serviceInfo);
  }
  public interface ResolveListener {
    void onResolveFailed(NsdServiceInfo serviceInfo, int errorCode);
    void onServiceResolved(NsdServiceInfo serviceInfo);
    default void onResolutionStopped(NsdServiceInfo serviceInfo) {}
    default void onStopResolutionFailed(NsdServiceInfo serviceInfo, int errorCode) {}
  }
  public interface ServiceInfoCallback {
    void onServiceInfoCallbackRegistrationFailed(int errorCode);
    void onServiceUpdated(NsdServiceInfo serviceInfo);
    void onServiceLost();
    void onServiceInfoCallbackUnregistered();
  }

  private static final class Entry<T> {
    final T listener;
    final Executor executor;
    final NsdServiceInfo info;
    final String type;
    Entry(T listener, Executor executor, NsdServiceInfo info, String type) { this.listener = listener; this.executor = executor; this.info = info; this.type = type; }
  }
  private static final Object LOCK = new Object();
  private static final Map<Object, Entry<RegistrationListener>> registered = new LinkedHashMap<>();
  private static final Map<Object, Entry<DiscoveryListener>> searching = new LinkedHashMap<>();
  private static final Map<Object, Entry<ServiceInfoCallback>> watching = new LinkedHashMap<>();

  private static Executor main() { Handler h = new Handler(Looper.getMainLooper()); return r -> h.post(r); }

  /** _http._tcp from any way it is written: with dots around it, or subtypes after a comma. */
  private static String plain(String type) {
    if (type == null) return "";
    int comma = type.indexOf(',');
    String t = comma < 0 ? type : type.substring(0, comma);
    while (t.startsWith(".")) t = t.substring(1);
    while (t.endsWith(".")) t = t.substring(0, t.length() - 1);
    if (t.endsWith(".local")) t = t.substring(0, t.length() - 6);
    return t;
  }
  private static boolean valid(String type) { return plain(type).matches("_[a-zA-Z0-9-_]{1,61}[a-zA-Z0-9]\\._(tcp|udp)"); }

  public void registerService(NsdServiceInfo serviceInfo, int protocolType, RegistrationListener listener) { registerService(serviceInfo, protocolType, main(), listener); }
  public void registerService(NsdServiceInfo serviceInfo, int protocolType, Executor executor, RegistrationListener listener) {
    if (protocolType != PROTOCOL_DNS_SD) throw new IllegalArgumentException("Unsupported protocol");
    if (serviceInfo.getServiceName() == null || serviceInfo.getServiceName().isEmpty() || serviceInfo.getServiceType() == null || serviceInfo.getServiceType().isEmpty())
      throw new IllegalArgumentException("Service name or type cannot be empty");
    if (serviceInfo.getPort() < 0) throw new IllegalArgumentException("Invalid port");
    if (executor == null || listener == null) throw new NullPointerException("listener cannot be null");
    NsdServiceInfo made = new NsdServiceInfo(serviceInfo);
    if (!valid(made.getServiceType())) { executor.execute(() -> listener.onRegistrationFailed(serviceInfo, FAILURE_BAD_PARAMETERS)); return; }
    synchronized (LOCK) {
      if (registered.containsKey(listener)) throw new IllegalArgumentException("listener already in use");
      String name = made.getServiceName();
      for (int i = 2; named(made.getServiceName(), made.getServiceType()) != null; i++) made.setServiceName(name + " (" + i + ")");
      registered.put(listener, new Entry<>(listener, executor, made, plain(made.getServiceType())));
      NsdServiceInfo answer = new NsdServiceInfo();
      answer.setServiceName(made.getServiceName());
      executor.execute(() -> listener.onServiceRegistered(answer));
      for (Entry<DiscoveryListener> e : searching.values()) if (e.type.equals(plain(made.getServiceType()))) { NsdServiceInfo f = found(made); e.executor.execute(() -> e.listener.onServiceFound(f)); }
      for (Entry<ServiceInfoCallback> e : watching.values()) if (same(e.info, made)) { NsdServiceInfo r = resolved(made); e.executor.execute(() -> e.listener.onServiceUpdated(r)); }
    }
  }
  public void unregisterService(RegistrationListener listener) {
    synchronized (LOCK) {
      Entry<RegistrationListener> e = registered.remove(listener);
      if (e == null) throw new IllegalArgumentException("listener not registered");
      e.executor.execute(() -> listener.onServiceUnregistered(e.info));
      for (Entry<DiscoveryListener> d : searching.values()) if (d.type.equals(e.type)) d.executor.execute(() -> d.listener.onServiceLost(found(e.info)));
      for (Entry<ServiceInfoCallback> w : watching.values()) if (same(w.info, e.info)) w.executor.execute(() -> w.listener.onServiceLost());
    }
  }

  public void discoverServices(String serviceType, int protocolType, DiscoveryListener listener) { discoverServices(serviceType, protocolType, (Network) null, main(), listener); }
  public void discoverServices(String serviceType, int protocolType, NetworkRequest networkRequest, Executor executor, DiscoveryListener listener) { discoverServices(serviceType, protocolType, (Network) null, executor, listener); }
  public void discoverServices(String serviceType, int protocolType, Network network, Executor executor, DiscoveryListener listener) {
    if (serviceType == null || serviceType.isEmpty()) throw new IllegalArgumentException("Service type cannot be empty");
    if (protocolType != PROTOCOL_DNS_SD) throw new IllegalArgumentException("Unsupported protocol");
    if (executor == null || listener == null) throw new NullPointerException("listener cannot be null");
    if (!valid(serviceType)) { executor.execute(() -> listener.onStartDiscoveryFailed(serviceType, FAILURE_BAD_PARAMETERS)); return; }
    synchronized (LOCK) {
      if (searching.containsKey(listener)) throw new IllegalArgumentException("listener already in use");
      searching.put(listener, new Entry<>(listener, executor, null, plain(serviceType)));
      executor.execute(() -> listener.onDiscoveryStarted(serviceType));
      for (Entry<RegistrationListener> e : new ArrayList<>(registered.values())) if (e.type.equals(plain(serviceType))) executor.execute(() -> listener.onServiceFound(found(e.info)));
    }
  }
  public void stopServiceDiscovery(DiscoveryListener listener) {
    synchronized (LOCK) {
      Entry<DiscoveryListener> e = searching.remove(listener);
      if (e == null) throw new IllegalArgumentException("service discovery not active on listener");
      e.executor.execute(() -> listener.onDiscoveryStopped(e.type));
    }
  }

  @Deprecated public void resolveService(NsdServiceInfo serviceInfo, ResolveListener listener) { resolveService(serviceInfo, main(), listener); }
  @Deprecated public void resolveService(NsdServiceInfo serviceInfo, Executor executor, ResolveListener listener) {
    if (serviceInfo.getServiceName() == null || serviceInfo.getServiceName().isEmpty()) throw new IllegalArgumentException("Service name or type cannot be empty");
    if (executor == null || listener == null) throw new NullPointerException("listener cannot be null");
    synchronized (LOCK) {
      NsdServiceInfo there = named(serviceInfo.getServiceName(), serviceInfo.getServiceType());
      if (there == null) executor.execute(() -> listener.onResolveFailed(serviceInfo, FAILURE_INTERNAL_ERROR));
      else { NsdServiceInfo r = resolved(there); executor.execute(() -> listener.onServiceResolved(r)); }
    }
  }
  /** Resolving is done at once, so there is never one to stop. */
  public void stopServiceResolution(ResolveListener listener) { throw new IllegalArgumentException("listener not registered"); }

  public void registerServiceInfoCallback(NsdServiceInfo serviceInfo, Executor executor, ServiceInfoCallback listener) {
    if (executor == null || listener == null) throw new NullPointerException("listener cannot be null");
    synchronized (LOCK) {
      if (watching.containsKey(listener)) throw new IllegalArgumentException("listener already in use");
      watching.put(listener, new Entry<>(listener, executor, new NsdServiceInfo(serviceInfo), plain(serviceInfo.getServiceType())));
      NsdServiceInfo there = named(serviceInfo.getServiceName(), serviceInfo.getServiceType());
      if (there != null) { NsdServiceInfo r = resolved(there); executor.execute(() -> listener.onServiceUpdated(r)); }
    }
  }
  public void unregisterServiceInfoCallback(ServiceInfoCallback listener) {
    synchronized (LOCK) {
      Entry<ServiceInfoCallback> e = watching.remove(listener);
      if (e == null) throw new IllegalArgumentException("listener not registered");
      e.executor.execute(listener::onServiceInfoCallbackUnregistered);
    }
  }

  private static boolean same(NsdServiceInfo a, NsdServiceInfo b) { return b.getServiceName().equalsIgnoreCase(a.getServiceName()) && plain(a.getServiceType()).equals(plain(b.getServiceType())); }
  private static NsdServiceInfo named(String name, String type) {
    for (Entry<RegistrationListener> e : registered.values()) if (e.info.getServiceName().equalsIgnoreCase(name) && e.type.equals(plain(type))) return e.info;
    return null;
  }
  private static NsdServiceInfo found(NsdServiceInfo from) {
    NsdServiceInfo f = new NsdServiceInfo();
    f.setServiceName(from.getServiceName());
    f.setServiceType(plain(from.getServiceType()) + "."); // with the dot, as the system gives it
    f.setSubtypes(from.getSubtypes());
    return f;
  }
  private static NsdServiceInfo resolved(NsdServiceInfo from) {
    NsdServiceInfo r = new NsdServiceInfo(from);
    r.setServiceType("." + plain(from.getServiceType()));
    if (from.getHostAddresses().isEmpty()) r.setHost(InetAddress.getLoopbackAddress());
    return r;
  }
}
