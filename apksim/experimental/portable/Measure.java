package dev.apksim.wear;

import dev.apksim.plugin.PortablePlugin;
import dev.apksim.plugin.PortablePlugin.Endpoint;
import java.util.List;

/** Watch-only MeasureClient discovery and capabilities, sharing the runtime's protobuf writer. */
public final class Measure implements PortablePlugin, Endpoint {
  private static final String PACKAGE = "com.google.android.wearable.healthservices";
  private static final String ACTION = "hs.measureclient.BIND";

  @Override public void install(Registry registry) {
    if (!registry.host().isWatch()) return;
    Component name = new Component(PACKAGE, PACKAGE + ".MeasureService");
    ServiceSpec service = new ServiceSpec(name, null, true, true, List.of(IntentFilterSpec.ofAction(ACTION)));
    registry.addPackage(new PackageSpec(PACKAGE, 1, "1", List.of(), 10903, 35,
        APP_FLAG_SYSTEM | APP_FLAG_INSTALLED, true, List.of(service)));
    registry.addBoundService(service, r -> r.component() == null
        ? ACTION.equals(r.action()) && (r.packageName() == null || PACKAGE.equals(r.packageName()))
        : name.equals(r.component()), r -> this);
  }

  @Override public String interfaceDescriptor() { return "androidx.health.services.client.impl.IMeasureApiService"; }

  @Override public boolean transact(int code, Input in, Output out, int flags) {
    in.enforceInterface(interfaceDescriptor());
    switch (code) {
      case 1 -> {
        out.writeNoException();
        out.writeInt(1);
      }
      case 4 -> {
        byte[] caps = new Proto.Writer().message(1, c -> c.message(1, type ->
            type.string(1, "HeartRate").varint(2, 2).varint(3, 1))).toBytes();
        out.writeNoException();
        out.writeInt(1);
        out.writeByteArray(caps);
      }
      default -> { return false; }
    }
    return true;
  }
}
