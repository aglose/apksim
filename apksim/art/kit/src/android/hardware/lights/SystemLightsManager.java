package android.hardware.lights;

import android.content.Context;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/** Device lights are privileged, unlike the lights belonging to an input device. */
public final class SystemLightsManager extends LightsManager {
  private final Context context;

  SystemLightsManager(Context context) {
    this.context = context;
  }

  private void check() {
    context.enforceCallingOrSelfPermission("android.permission.CONTROL_DEVICE_LIGHTS", "Access denied");
  }

  @Override public List<Light> getLights() {
    check();
    return Collections.emptyList();
  }

  @Override public LightState getLightState(Light light) {
    Objects.requireNonNull(light);
    check();
    throw new IllegalArgumentException("Invalid light");
  }

  @Override public LightsSession openSession() {
    check();
    return new SystemLightsSession();
  }

  public final class SystemLightsSession extends LightsSession {
    private boolean closed;

    @Override public void requestLights(LightsRequest request) {
      Objects.requireNonNull(request);
      if (closed) return;
      check();
      // No controllable lights exist. There are no states to update.
    }

    @Override public void close() {
      if (!closed) {
        check();
        closed = true;
      }
    }
  }
}
