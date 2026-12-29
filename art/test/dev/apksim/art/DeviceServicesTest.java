package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.function.Consumer;

/** Service lookup, privileged device lights, assistant access, and web installer bind failures. */
public final class DeviceServicesTest {
  private static final String S = "Ljava/lang/String;", LIGHTS = "Landroid/hardware/lights/LightsManager;",
      SESSION = "Landroid/hardware/lights/LightsManager$LightsSession;", CONTROL = "android.permission.CONTROL_DEVICE_LIGHTS";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void denied(Vm vm, Runnable task) {
    try { task.run(); throw new AssertionError("expected SecurityException"); }
    catch (Vm.Thrown e) { if (!vm.isInstance(e.value, "Ljava/lang/SecurityException;")) throw e; }
  }

  private static Object service(Vm vm, String name, String type) {
    Obj context = vm.allocate(Contexts.TYPE);
    Vm.Type cls = new Vm.Type(type);
    expect(name, vm.call(context, "getSystemServiceName", "(Ljava/lang/Class;)" + S, cls));
    Object manager = vm.call(context, "getSystemService", "(" + S + ")Ljava/lang/Object;", name);
    expect(true, vm.isInstance(manager, type));
    expect(manager, vm.call(context, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", cls));
    return manager;
  }

  private static void lights(Vm vm) {
    Object manager = service(vm, "lights", LIGHTS);
    expect("Landroid/hardware/lights/SystemLightsManager;", vm.type(manager));
    expect(Permissions.SIGNATURE, Permissions.level(CONTROL));
    denied(vm, () -> vm.call(manager, "getLights", "()Ljava/util/List;"));
    denied(vm, () -> vm.call(manager, "openSession", "()" + SESSION));
    denied(vm, () -> vm.call(manager, "getLightState", "(Landroid/hardware/lights/Light;)Landroid/hardware/lights/LightState;",
        vm.allocate("Landroid/hardware/lights/Light;")));
    // An input device's lights are separate and do not require the device-wide grant.
    Object input = vm.callField("Landroid/hardware/NoParts;", "LIGHTS", LIGHTS);
    expect(List.of(), vm.call(input, "getLights", "()Ljava/util/List;"));
    // Supply an already privileged install only in this VM. The app cannot grant this at runtime.
    vm.framework.context.permissions.setGranted(List.of(CONTROL));
    expect(List.of(), vm.call(manager, "getLights", "()Ljava/util/List;"));
    Object session = vm.call(manager, "openSession", "()" + SESSION);
    vm.call(session, "close", "()V");
    vm.call(session, "close", "()V");
    vm.framework.context.permissions.setGranted(List.of());
    denied(vm, () -> vm.call(manager, "getLights", "()Ljava/util/List;"));
  }

  private static void voice(Vm vm) {
    Object manager = service(vm, "voiceinteraction", VoiceInteraction.TYPE);
    expect(0, vm.call(manager, "canReadScreenContext", "()Z"));
    expect(2, vm.call(manager, "getReadScreenContextRequestState", "()I"));
    Object request = vm.call(manager, "createRequestReadScreenContextIntent", "()" + Intents.TYPE);
    expect("android.app.voiceinteraction.action.REQUEST_READ_SCREEN_CONTEXT", Intents.of(request).action);
    expect("com.android.permissioncontroller", Intents.of(request).packageName);
    expect(0, vm.call(manager, "canReadScreenContext", "()Z"));
  }

  private static Obj callback(String type, String key, Consumer<Object[]> run) {
    Obj receiver = new Obj(type);
    receiver.data = new Dynamic.Target() {
      public boolean matches(String method) { return method.equals(key); }
      public Object call(Vm vm, String method, Object[] words) { run.accept(words); return null; }
    };
    return receiver;
  }

  private static void web(Vm vm) {
    Object manager = service(vm, "web_app", WebApps.TYPE);
    expect(0, vm.call(manager, "isAvailable", "()Z"));
    DeviceSettings.putAll(vm, Map.of("global.enable_webapp_minter", "1"));
    expect(1, vm.call(manager, "isAvailable", "()Z"));
    DeviceSettings.putAll(vm, Map.of("global.enable_webapp_minter", "invalid"));
    expect(0, vm.call(manager, "isAvailable", "()Z"));
    String manifest = "https://example.invalid/manifest.json";
    Obj builder = vm.construct(WebApps.BUILDER, "(Ljava/lang/CharSequence;" + S + ")V", "Demo", manifest);
    Object request = vm.call(builder, "build", "()" + WebApps.INSTALL);
    expect("Demo", vm.call(request, "getTitle", "()Ljava/lang/CharSequence;"));
    expect(manifest, vm.call(request, "getManifestUrl", "()" + S));
    Obj query = vm.construct(WebApps.QUERY, "(" + S + ")V", "fixture");
    expect("fixture", vm.call(query, "getPackageName", "()" + S));
    List<Object> queue = new ArrayList<>(), results = new ArrayList<>();
    String executor = "Ljava/util/concurrent/Executor;", install = "Ljava/util/function/ObjIntConsumer;", lookup = "Ljava/util/function/IntConsumer;";
    Obj target = callback(executor, "execute(Ljava/lang/Runnable;)V", words -> queue.add(words[1]));
    vm.call(manager, "install", "(" + WebApps.INSTALL + executor + install + ")V", request, target,
        callback(install, "accept(Ljava/lang/Object;I)V", words -> { expect(null, Vm.ref(words[1])); results.add(words[2]); }));
    vm.call(manager, "query", "(" + WebApps.QUERY + executor + lookup + ")V", query, target,
        callback(lookup, "accept(I)V", words -> results.add(words[1])));
    expect(List.of(), queue);
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* bind attempts */ }
    expect(2, queue.size());
    expect(List.of(), results);
    for (Object task : queue) vm.call(task, "run", "()V");
    expect(List.of(2, 2), results);
  }

  public static void main(String[] args) throws Exception {
    var apk = Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk"));
    apk.manifest().startTag("uses-permission", Map.of("android:name", CONTROL));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = apk.manifest();
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      lights(vm);
      voice(vm);
      web(vm);
    }
    System.out.println("DeviceServicesTest: passed");
  }
}
