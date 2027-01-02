package android.hardware;

import android.hardware.lights.Light;
import android.hardware.lights.LightState;
import android.hardware.lights.LightsManager;
import android.hardware.lights.LightsRequest;
import java.util.Collections;
import java.util.List;

/** What an input device has besides its keys: here no battery and no lights. */
public final class NoParts {
  private NoParts() {}
  public static final BatteryState BATTERY = new BatteryState() {
    @Override public boolean isPresent() { return false; }
    @Override public int getStatus() { return STATUS_UNKNOWN; }
    @Override public float getCapacity() { return Float.NaN; }
  };
  public static final LightsManager LIGHTS = new LightsManager() {
    @Override public List<Light> getLights() { return Collections.emptyList(); }
    @Override public LightState getLightState(Light light) { throw new IllegalArgumentException("light not found"); }
    @Override public LightsSession openSession() {
      return new LightsSession() {
        @Override public void requestLights(LightsRequest request) {}
        @Override public void close() {}
      };
    }
  };
}
