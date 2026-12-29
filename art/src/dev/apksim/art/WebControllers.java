package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/** WebView's process-wide settings and trace, scoped to a single guest VM. */
final class WebControllers {
  private static final String WORKERS = "Landroid/webkit/ServiceWorkerController;";
  private static final String SETTINGS = "Landroid/webkit/ServiceWorkerWebSettings;";
  private static final String TRACING = "Landroid/webkit/TracingController;";
  private static final String CONFIG = "Landroid/webkit/TracingConfig;";

  static void hosts() {
    Hosts.host(WORKERS, Workers.class);
    Hosts.host(SETTINGS, Settings.class);
    Hosts.host("Landroid/webkit/ServiceWorkerClient;", Client.class);
    Hosts.host(TRACING, Tracing.class);
    Hosts.host(CONFIG, Config.class);
    Hosts.host("Landroid/webkit/TracingConfig$Builder;", Builder.class);
  }

  static final class Client implements Hosts.Peer {
    Client(Vm vm, Obj peer) {}
    Obj shouldInterceptRequest(Obj request) { return null; }
  }

  static final class Workers implements Hosts.Peer {
    final Obj peer, settings;
    private Obj client;

    Workers(Vm vm) {
      peer = vm.allocate(WORKERS);
      peer.data = this;
      settings = vm.allocate(SETTINGS);
      settings.data = new Settings(vm);
    }

    static Obj getInstance(Vm vm) { return vm.state(Workers.class, Workers::new).peer; }
    Obj getServiceWorkerWebSettings() { return settings; }
    synchronized void setServiceWorkerClient(Obj value) {
      if (value != null && client == null)
        System.err.println("[apksim] the offline WebView does not run service workers");
      client = value;
    }
  }

  static final class Settings implements Hosts.Peer {
    private final Vm vm;
    private volatile int cache = -1; // LOAD_DEFAULT
    private volatile boolean content = true, file = true, block;
    Settings(Vm vm) {
      this.vm = vm;
      block = !internet();
    }
    private boolean internet() { return vm.framework.context.permission("android.permission.INTERNET") == 0; }
    void setCacheMode(int mode) { cache = mode; }
    int getCacheMode() { return cache; }
    void setAllowContentAccess(boolean allow) { content = allow; }
    boolean getAllowContentAccess() { return content; }
    void setAllowFileAccess(boolean allow) { file = allow; }
    boolean getAllowFileAccess() { return file; }
    boolean getBlockNetworkLoads() { return block; }
    void setBlockNetworkLoads(boolean flag) {
      if (!flag && !internet()) throw new Vm.Thrown(new SecurityException("missing INTERNET permission"));
      block = flag;
    }
  }

  static final class Builder implements Hosts.Peer {
    private final Vm vm;
    private final Obj peer;
    private final List<String> included = new ArrayList<>();
    private int categories, mode = 1;
    Builder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    Obj addCategories(int[] flags) {
      for (int flag : flags) categories |= flag;
      return peer;
    }
    Obj addCategories(Object[] names) {
      for (Object name : names) included.add((String) name);
      return peer;
    }
    Obj addCategories(Object names) { return addCategories((Object[]) vm.call(names, "toArray", "()[Ljava/lang/Object;")); }
    Obj setTracingMode(int value) { mode = value; return peer; }
    Obj build() {
      Obj config = vm.allocate(CONFIG);
      config.data = new Config(categories, mode, List.copyOf(included));
      return config;
    }
  }

  private record Config(int flags, int mode, List<String> names) implements Hosts.Peer {
    int getPredefinedCategories() { return flags; }
    int getTracingMode() { return mode; }
    List<String> getCustomIncludedCategories() { return new ArrayList<>(names); }
  }

  // Record only simulator navigation events. Never include page data or a URL in the trace.
  static void navigation(Vm vm) {
    vm.state(Tracing.class, Tracing::new).navigation();
  }

  static final class Tracing implements Hosts.Peer {
    private final Vm vm;
    final Obj peer;
    private Config config;
    private boolean stopping;
    private final ArrayDeque<String> events = new ArrayDeque<>();
    Tracing(Vm vm) {
      this.vm = vm;
      peer = vm.allocate(TRACING);
      peer.data = this;
    }
    static Obj getInstance(Vm vm) { return vm.state(Tracing.class, Tracing::new).peer; }
    synchronized boolean isTracing() { return config != null; }
    synchronized void start(Config requested) {
      if (requested == null) throw new Vm.Thrown(new IllegalArgumentException("missing tracing config"));
      if (isTracing()) throw new Vm.Thrown(new IllegalStateException("already tracing"));
      for (String category : requested.names)
        if (category.startsWith("-") || category.contains(","))
          throw new Vm.Thrown(new IllegalArgumentException("invalid trace category"));
      config = requested;
    }
    private synchronized void navigation() {
      if (config == null || stopping || (config.flags & 3) == 0 && !config.names.contains("android_webview")) return;
      if (events.size() >= 1024) {
        if (config.mode == 0) return;
        events.removeFirst();
      }
      events.add("{\"name\":\"WebView.navigate\",\"cat\":\"android_webview\",\"ph\":\"i\",\"s\":\"t\",\"ts\":"
          + vm.framework.nowNanos() / 1000 + ",\"pid\":" + Processes.pid() + ",\"tid\":" + Thread.currentThread().getId() + "}");
    }
    synchronized boolean stop(Object output, Object executor) {
      if (!isTracing() || stopping) return false;
      if (output != null && executor == null) throw new Vm.Thrown(new NullPointerException("executor"));
      stopping = true;
      vm.framework.loopers.postMain(() -> {
        String json;
        synchronized (this) {
          json = "{\"traceEvents\":[" + String.join(",", events) + "]}";
          config = null;
          stopping = false;
          events.clear();
        }
        if (output != null) Tasks.execute(vm, executor, () -> {
          try {
            try { vm.call(output, "write", "([B)V", json.getBytes(StandardCharsets.UTF_8)); }
            finally { vm.call(output, "close", "()V"); }
          } catch (Vm.Thrown e) {
            if (!vm.isInstance(e.value, "Ljava/io/IOException;")) throw e;
            System.err.println("[apksim] WebView trace could not be written: " + e);
          }
        });
      });
      return true;
    }
  }
}
