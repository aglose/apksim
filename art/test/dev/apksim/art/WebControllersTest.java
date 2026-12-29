package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;

/** WebView controller state is local to each guest. No browser package is required to run this check. */
public final class WebControllersTest {
  private static final String CONFIG = "Landroid/webkit/TracingConfig;", BUILDER = "Landroid/webkit/TracingConfig$Builder;";
  private static final String TRACE = "Landroid/webkit/TracingController;", WORKERS = "Landroid/webkit/ServiceWorkerController;";

  private static void check(boolean ok) { if (!ok) throw new AssertionError(); }

  private static Object settings(Vm vm) {
    Object workers = vm.callStatic(WORKERS, "getInstance", "()" + WORKERS);
    return vm.call(workers, "getServiceWorkerWebSettings", "()Landroid/webkit/ServiceWorkerWebSettings;");
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    check((Web.getCurrentWebViewPackage(vm) != null) == dev.apksim.webview.Mac.installed());
    vm.nativeWebView = true;
    check(Web.getCurrentWebViewPackage(vm) != null);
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
