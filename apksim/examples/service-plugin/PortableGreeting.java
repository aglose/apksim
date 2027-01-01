package example;

import dev.apksim.plugin.PortablePlugin;

/** The same service as Greeting, built without the Android SDK. */
public final class PortableGreeting implements PortablePlugin {
  @Override public void install(Registry registry) {
    Component service = new Component("example.greeting", "example.greeting.Service");
    registry.addPackage(service.packageName(), 1);
    registry.addBoundService(service, request -> service.equals(request.component()), request -> (code, data, reply, flags) -> {
      if (code != 1 || reply == null) return false;
      reply.writeNoException();
      reply.writeString("Hello from apksim");
      return true;
    });
  }
}
