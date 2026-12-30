package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Guest side of the API 1 greeting example. Pass its JAR and optionally the independent probe. */
public final class ServicePluginTest {
  private static final String PKG = "example.greeting", SERVICE = PKG + ".Service", CONNECTION = "Landroid/content/ServiceConnection;";

  public static void main(String[] args) throws Exception {
    try (ServicePlugins plugins = ServicePlugins.open(null, Arrays.stream(args).map(Path::of).toList())) {
      Object before = null;
      for (int test = 0; test < 4; test++) {
        Vm vm = new Vm(List.of(), "check.client");
        vm.network = false;
        plugins.attach(vm);
        try {
          vm.framework.application(null);
          exercise(vm);
          typedParcels(vm, plugins);
          location(vm, plugins);
          if (args.length >= 3) {
            extensions(vm, plugins);
            systemService(vm);
            Object own = service(vm, "check.own");
            if (own == before) throw new AssertionError("system service of the guest before");
            before = own;
          }
        } finally {
          plugins.reset();
        }
        if (service(vm, "check.own") != null) throw new AssertionError("system service outlived its plugin");
      }
    }
    System.out.println("ServicePluginTest: passed");
  }

  private static void extensions(Vm vm, ServicePlugins plugins) throws Exception {
    Framework fw = vm.framework;
    fw.launch("Landroid/app/Activity;");
    if (!fw.command("example.echo two words").equals("hello two words")
        || !fw.command("example.multiline").startsWith("error:")
        || !fw.command("activity").equals("android.app.Activity")) throw new AssertionError("command routing");
    Obj intent = Intents.explicit("example.external", "example.external.Chooser");
    if (plugins.activity(intent, 8) != null) throw new AssertionError("unexpected match");
    Intents.of(intent).action = "example.choose";
    Screen caller = fw.stack.element();
    fw.pause(caller);
    Launches.start(vm, caller.activity, intent, 8);
    fw.tick();
    Framework.Result result = caller.results.remove();
    if (result.request() != 8 || result.code() != -1 || !"example.answer".equals(Intents.of(result.data()).action)
        || !"hello".equals(vm.call(result.data(), "getStringExtra", "(Ljava/lang/String;)Ljava/lang/String;", "text")))
      throw new AssertionError("activity result " + result);
  }

  private static Object service(Vm vm, String name) {
    return vm.callStatic("Landroid/os/ServiceManager;", "getService", "(Ljava/lang/String;)Landroid/os/IBinder;", name);
  }

  private static void systemService(Vm vm) {
    Object own = service(vm, "check.own");
    if (own == null || service(vm, "check.own") != own || service(vm, "alarm") != null) throw new AssertionError("system service lookup");
    Object data = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    Object reply = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    vm.call(data, "writeInterfaceToken", "(Ljava/lang/String;)V", "check.IOwn");
    vm.call(data, "writeString", "(Ljava/lang/String;)V", "guest");
    if ((int) vm.call(own, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", 1, data, reply, 0) == 0) throw new AssertionError("transact");
    vm.call(reply, "readException", "()V");
    if (!"hello guest".equals(vm.call(reply, "readString", "()Ljava/lang/String;"))) throw new AssertionError("system service reply");
  }

  private static void location(Vm vm, ServicePlugins plugins) throws Exception {
    if (plugins.currentLocation() != null) throw new AssertionError("fix leaked across guests");
    var fixes = new ArrayList<ServicePlugins.LocationData>();
    try (var registration = plugins.observeLocation(fixes::add)) {
      Locations.command(vm, "bike");
      var moving = plugins.currentLocation();
      if (!moving.hasSpeed() || moving.speed() != 6f || !moving.hasBearing() || moving.bearing() != 90f
          || !moving.equals(fixes.get(0))) throw new AssertionError("moving fix " + fixes);
      Locations.command(vm, "1 2");
      var still = plugins.currentLocation();
      if (still.hasSpeed() || still.hasBearing() || !still.equals(fixes.get(1)))
        throw new AssertionError("stationary fix " + fixes);
    }
    Locations.command(vm, "none");
    if (plugins.currentLocation() != null || fixes.size() != 2) throw new AssertionError("observer outlived registration");
  }

  // Cross the boundary in both directions. A plugin reading back its own writes would miss
  // a disagreement with the guest's Parcelable layout, such as a lost Messenger acknowledgement.
  private static void typedParcels(Vm vm, ServicePlugins plugins) throws Exception {
    var message = new ServicePlugins.MessageWire(2, 42, 7, null, Map.of("ack", true), null);
    var intent = new ServicePlugins.Request(null, "sample", PKG, null, null, Set.of("category"), 123,
        Map.of("payload", "hello"));
    Obj parcel = (Obj) vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    try {
      ServicePlugins.Parcel adapter = plugins.parcel(parcel);
      adapter.writeMessageWire(message);
      adapter.writeIntentRequest(intent);
      Parcels data = Parcels.of(parcel);
      data.writeInt(300);
      data.setPosition(0);
      Obj msg = (Obj) data.readPlatform(vm, Loopers.MESSAGE);
      Obj request = (Obj) data.readPlatform(vm, Intents.TYPE);
      if (data.readInt() != 300) throw new AssertionError("guest parcel alignment");
      data.setPosition(0);
      Parcels.write(vm, Loopers.MESSAGE, msg, data, 0);
      Parcels.write(vm, Intents.TYPE, request, data, 0);
      data.writeInt(400);
      data.setPosition(0);
      if (!message.equals(adapter.readMessageWire())) throw new AssertionError("message fields");
      if (!intent.equals(adapter.readIntentRequest())) throw new AssertionError("intent fields");
      if (data.readInt() != 400) throw new AssertionError("plugin parcel alignment");
      Obj binder = vm.construct(Binders.BINDER);
      int start = data.position();
      data.writeBinder(binder);
      data.setPosition(start);
      var handle = adapter.readBinderHandle();
      if (handle == null || data.position() != start + 28) throw new AssertionError("plugin binder read");
      adapter.writeBinderHandle(handle);
      data.setPosition(start + 28);
      if (data.readBinder(vm) != binder) throw new AssertionError("plugin binder write");

      int before = Descriptors.of(vm).openNumbers().length;
      int at = data.position();
      try (var source = plugins.createReadableFd(new byte[]{42})) {
        adapter.writeFileDescriptorBox(source);
      }
      data.setPosition(at);
      Obj file = (Obj) data.readPlatform(vm, Descriptors.PFD);
      int reply = data.position();
      try { Parcels.write(vm, Descriptors.PFD, file, data, 0); }
      finally { Descriptors.release(vm, file); }
      data.setPosition(reply);
      try (var reader = adapter.readFileDescriptorBox()) {
        vm.call(parcel, "setDataSize", "(I)V", at);
        if (!Arrays.equals(new byte[]{42}, reader.readAllBytes())) throw new AssertionError("plugin descriptor");
      }
      if (Descriptors.of(vm).openNumbers().length != before) throw new AssertionError("leaked plugin descriptor");
    } finally {
      vm.call(parcel, "recycle", "()V");
    }
  }

  private static void exercise(Vm vm) {
    Object app = vm.framework.app;
    Obj request = Intents.explicit(PKG, SERVICE);
    Object pm = vm.call(app, "getPackageManager", "()" + Packages.PM);
    Object info = vm.call(pm, "getPackageInfo", "(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;", PKG, 0);
    if ((long) vm.call(info, "getLongVersionCode", "()J") != 1L) throw new AssertionError("package version");
    Obj result = (Obj) vm.call(pm, "resolveService", "(" + Intents.TYPE + "I)Landroid/content/pm/ResolveInfo;", request, 0);
    Obj service = (Obj) Beans.value(result, "serviceInfo", "L");
    if (!SERVICE.equals(Beans.value(service, "name", "L"))) throw new AssertionError("discovery");

    List<Object> binders = new ArrayList<>();
    Obj connection = new Obj(CONNECTION);
    connection.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onServiceConnected("); }
      public Object call(Vm vm, String key, Object[] words) {
        if (!Component.of(words[1]).equals(new Component(PKG, SERVICE))) throw new AssertionError("component");
        binders.add(words[2]);
        return null;
      }
    };
    // Cancel a queued connection. Re-using the same connection must not revive the stale callback.
    for (int attempt = 0; attempt < 2; attempt++) {
      if ((int) vm.call(app, "bindService", "(" + Intents.TYPE + CONNECTION + "I)Z", request, connection, 1) == 0)
        throw new AssertionError("bind");
      if (attempt == 0) vm.call(app, "unbindService", "(" + CONNECTION + ")V", connection);
    }
    for (int i = 0; i < 20 && vm.framework.loopers.dispatch(vm.framework.now()); i++) {}
    if (binders.size() != 1) throw new AssertionError("connected " + binders.size() + " times");
    Object data = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    Object reply = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    try {
      String signature = "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z";
      if ((int) vm.call(binders.get(0), "transact", signature, 2, data, reply, 0) != 0) throw new AssertionError("unknown code");
      if ((int) vm.call(binders.get(0), "transact", signature, 1, data, reply, 0) == 0) throw new AssertionError("transact");
      vm.call(reply, "readException", "()V");
      if (!"Hello from apksim".equals(vm.call(reply, "readString", "()Ljava/lang/String;"))) throw new AssertionError("reply");
    } finally {
      vm.call(data, "recycle", "()V");
      vm.call(reply, "recycle", "()V");
      vm.call(app, "unbindService", "(" + CONNECTION + ")V", connection);
    }
  }
}
