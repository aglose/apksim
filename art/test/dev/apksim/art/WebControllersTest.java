package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/** WebView controller state is local to each guest. No native browser is required to run this check. */
public final class WebControllersTest {
  private static final String CONFIG = "Landroid/webkit/TracingConfig;", BUILDER = "Landroid/webkit/TracingConfig$Builder;";
  private static final String TRACE = "Landroid/webkit/TracingController;", WORKERS = "Landroid/webkit/ServiceWorkerController;";

  private static void check(boolean ok) { if (!ok) throw new AssertionError(); }

  private static Object settings(Vm vm) {
    Object workers = vm.callStatic(WORKERS, "getInstance", "()" + WORKERS);
    return vm.call(workers, "getServiceWorkerWebSettings", "()Landroid/webkit/ServiceWorkerWebSettings;");
  }

  private static final String JS = "org.chromium.android_webview.js_sandbox.common.IJsSandbox";
  private static Parcels transact(Vm vm, Obj binder, String type, int code, String script, Obj callback) {
    Obj data = Parcels.peer(vm, new Parcels()), reply = Parcels.peer(vm, new Parcels());
    vm.call(data, "writeInterfaceToken", "(Ljava/lang/String;)V", JS + type);
    if (script != null) {
      Parcels.of(data).writeString(script);
      Parcels.of(data).writeBinder(callback);
    }
    check((int) vm.call(binder, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", code, data, reply, 0) == 1);
    Parcels.of(reply).readExceptionCheck(vm);
    return Parcels.of(reply);
  }

  private static void sandbox(Vm vm) throws InterruptedException {
    Obj provider = Web.getCurrentWebViewPackage(vm);
    long code = (long) vm.call(provider, "getLongVersionCode", "()J");
    check(code == (int) Beans.value(provider, "versionCode", "I"));
    var intent = Intents.explicit((String) Beans.value(provider, "packageName", "L"),
        "org.chromium.android_webview.js_sandbox.service.JsSandboxService0");
    Obj connection = new Obj("Landroid/content/ServiceConnection;");
    var connected = new java.util.ArrayList<Obj>();
    connection.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onServiceConnected("); }
      public Object call(Vm guest, String key, Object[] words) { connected.add((Obj) words[2]); return null; }
    };
    Services services = Services.of(vm);
    boolean bound = services.bind(intent, connection, 1, null);
    check(bound == (code > 1) && bound == (JsSandbox.engine() != null));
    services.unbind(connection);
    if (bound) check(services.bind(intent, connection, 1, null));
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) {}
    check(connected.size() == (bound ? 1 : 0)); // unbinding cancelled the first callback
    if (!bound) return;
    Obj service = connected.get(0);
    String[] features = transact(vm, service, "Service", 2, null, null).readStrings(vm);
    check(List.of(features).equals(List.of("ISOLATE_TERMINATION")));
    Obj isolate = transact(vm, service, "Service", 1, null, null).readBinder(vm);
    var answers = new LinkedBlockingQueue<String>();
    Obj callback = Binders.host(vm, JS + "IsolateCallback", (what, data, reply, flags) -> {
      vm.call(data, "enforceInterface", "(Ljava/lang/String;)V", JS + "IsolateCallback");
      if (what == 2) check(Parcels.of(data).readInt() == 0);
      answers.add(what + " " + Parcels.of(data).readString());
      return true;
    });
    for (String script : List.of("var x = '🌍'; x", "throw new Error('oops')", "x + '!'"))
      transact(vm, isolate, "Isolate", 1, script, callback);
    check("1 🌍".equals(answers.poll(5, TimeUnit.SECONDS)));
    check(String.valueOf(answers.poll(5, TimeUnit.SECONDS)).startsWith("2 Uncaught Error: oops"));
    check("1 🌍!".equals(answers.poll(5, TimeUnit.SECONDS)));
    transact(vm, isolate, "Isolate", 1, "while (true) {}", callback);
    services.unbind(connection);
    long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5);
    while (vm.threads.active() && System.nanoTime() < end) Thread.sleep(5);
    check(!vm.threads.active() && answers.isEmpty());
  }

  private static void provider(Vm vm, boolean browser) {
    String name = "com.android.webview";
    Obj current = Web.getCurrentWebViewPackage(vm);
    check(name.equals(Beans.value(current, "packageName", "L")));
    Object pm = vm.allocate(Packages.PM);
    Obj info = (Obj) vm.call(pm, "getPackageInfo", "(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;", name, 0);
    check(vm.call(current, "getLongVersionCode", "()J").equals(vm.call(info, "getLongVersionCode", "()J")));
    Obj app = (Obj) vm.call(pm, "getApplicationInfo", "(Ljava/lang/String;I)Landroid/content/pm/ApplicationInfo;", name, 0);
    int uid = (int) vm.call(pm, "getPackageUid", "(Ljava/lang/String;I)I", name, 0);
    check(uid == (int) Beans.value(app, "uid", "I"));
    check(name.equals(vm.call(pm, "getNameForUid", "(I)Ljava/lang/String;", uid)));
    check(List.of((String[]) vm.call(pm, "getPackagesForUid", "(I)[Ljava/lang/String;", uid)).equals(List.of(name)));
    for (String method : List.of("getInstalledPackages", "getInstalledApplications")) {
      List<?> entries = (List<?>) vm.call(pm, method, "(I)Ljava/util/List;", 0);
      check(entries.stream().filter(e -> name.equals(Beans.value((Obj) e, "packageName", "L"))).count() == 1);
    }
    check(Packages.hasFeature(vm, "android.software.webview") == browser);
    check(Packages.features(vm).contains("android.software.webview") == browser);
    List<String> features = List.of((String[]) vm.callStatic(Web.GLUE, "supportedFeatures", "()[Ljava/lang/String;"));
    check(features.contains("ALGORITHMIC_DARKENING"));
    check(features.contains("PROXY_OVERRIDE") == browser);
    if (!browser) check(features.size() == 1);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    provider(vm, dev.apksim.webview.Mac.installed());
    sandbox(vm);
    vm.nativeWebView = true;
    provider(vm, true);
    vm.call(settings(vm), "setCacheMode", "(I)V", 2);
    check((int) vm.call(settings(vm), "getCacheMode", "()I") == 2);
    Vm fresh = new Vm(List.of(), "fixture");
    check((int) fresh.call(settings(fresh), "getCacheMode", "()I") == -1);

    Object trace = vm.callStatic(TRACE, "getInstance", "()" + TRACE);
    Object builder = vm.construct(BUILDER);
    vm.call(builder, "addCategories", "([I)" + BUILDER, new int[]{2});
    Object config = vm.call(builder, "build", "()" + CONFIG);
    vm.call(trace, "start", "(" + CONFIG + ")V", config);
    WebControllers.navigation(vm);
    Obj output = new Obj("Ljava/io/OutputStream;");
    var bytes = new ByteArrayOutputStream();
    boolean[] closed = {false};
    output.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("write([B)V") || key.equals("close()V"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("write")) bytes.writeBytes((byte[]) words[1]);
        else closed[0] = true;
        return null;
      }
    };
    String stop = "(Ljava/io/OutputStream;Ljava/util/concurrent/Executor;)Z";
    check((int) vm.call(trace, "stop", stop, output, vm.framework.loopers.mainExecutor()) == 1);
    check((int) vm.call(trace, "stop", stop, output, vm.framework.loopers.mainExecutor()) == 0);
    check(!closed[0]);
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* drain callbacks */ }
    check(closed[0] && bytes.toString(StandardCharsets.UTF_8).contains("WebView.navigate"));
    check((int) vm.call(trace, "isTracing", "()Z") == 0);
    System.out.println("WebView controller checks passed");
  }
}
