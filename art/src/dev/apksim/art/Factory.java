package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.Objects;

/** Makes the application and its components, through the AppComponentFactory the manifest names if the APK has it. */
final class Factory {
  static final String TYPE = "Landroid/app/AppComponentFactory;";
  private static final String LOADER = "Ljava/lang/ClassLoader;", S = "Ljava/lang/String;";
  private Obj factory;
  private boolean known;

  private synchronized Obj factory(Vm vm) {
    if (!known) {
      known = true;
      ArtManifest manifest = vm.framework.manifest;
      String name = manifest == null || manifest.appInfo() == null ? null : manifest.appInfo().attribute("appComponentFactory");
      if (name != null) {
        String type = descriptor(name.startsWith(".") ? manifest.packageName() + name : name);
        if (vm.definition(type) != null) factory = vm.construct(type);
      }
    }
    return factory;
  }

  private static String descriptor(String name) { return "L" + name.replace('.', '/') + ";"; }

  /** As a device does it: a test run's own runner makes the activities, and its super.newActivity asks the factory. */
  static Obj make(Vm vm, Kind kind, String name, Obj intent) {
    return kind == Kind.ACTIVITY && vm.instrumentation != null && vm.instrumentation.own()
        ? vm.instrumentation.newActivity(vm, name, intent) : byFactory(vm, kind, name, intent);
  }

  static Obj byFactory(Vm vm, Kind kind, String name, Obj intent) {
    Obj factory = vm.state(Factory.class, v -> new Factory()).factory(vm);
    if (factory == null) return vm.construct(descriptor(name));
    Object loader = vm.loaders.app();
    if (kind == Kind.APPLICATION || kind == Kind.PROVIDER) return (Obj) Objects.requireNonNull(vm.call(factory,
        kind == Kind.PROVIDER ? "instantiateProvider" : "instantiateApplication",
        "(" + LOADER + S + ")Landroid/" + (kind == Kind.PROVIDER ? "content/ContentProvider;" : "app/Application;"), loader, name));
    String method = kind == Kind.ACTIVITY ? "instantiateActivity" : kind == Kind.SERVICE ? "instantiateService" : "instantiateReceiver";
    String result = kind == Kind.ACTIVITY ? "Landroid/app/Activity;" : kind == Kind.SERVICE ? Services.TYPE : Broadcasts.TYPE;
    return (Obj) Objects.requireNonNull(vm.call(factory, method, "(" + LOADER + S + Intents.TYPE + ")" + result, loader, name, intent));
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (method.equals("<init>()V")) return null;
    if (method.startsWith("instantiateClassLoader(")) return a[0];
    if (!method.startsWith("instantiate")) return Platform.MISSING;
    try { return vm.construct(descriptor((String) a[1])); }
    catch (UnsupportedOperationException e) {
      if (!e.getMessage().startsWith("missing class ")) throw e;
      throw new Vm.Thrown(new ClassNotFoundException((String) a[1]));
    }
  }
}
