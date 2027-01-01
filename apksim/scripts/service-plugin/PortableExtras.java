package check;

import dev.apksim.plugin.PortablePlugin;
import java.util.Arrays;

/** Echo nested extras from a real Android bind and a separate Parcel, with different values in each. */
public final class PortableExtras implements PortablePlugin {
  @Override public void install(Registry registry) {
    Component name = new Component("example.extras", "example.extras.Echo");
    registry.addPackage(name.packageName(), 1);
    registry.addBoundService(name, request -> name.equals(request.component()) && request.hasCategory("check")
        && "bound".equals(request.extras().getString("source")), request -> (code, in, out, flags) -> {
      if (code != FIRST_CALL_TRANSACTION) return false;
      in.enforceInterface("example.extras.Echo");
      BundleData body = in.readBundle();
      in.enforceNoDataAvail();
      BundleData nested = request.extras().getBundle("payload");
      if (nested == null || !nested.getBoolean("ok", false)
          || !Arrays.equals(nested.getByteArray("bytes"), new byte[]{-1, 0, 7})
          || body == null || body.getLong("number", 0) != 0x100000001L) return false;
      out.writeNoException();
      out.writeBundle(body.copy().putBundle("payload", nested));
      return true;
    });
  }
}
