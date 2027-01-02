package android.hardware.camera2.params;

import android.view.Surface;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/** One camera stream, optionally shared by several consumers. */
public final class OutputConfiguration {
  private final List<Surface> outputs = new ArrayList<>();
  private final int group;
  private boolean shared;
  private int mirror, timestamp;
  private long use;
  private long dynamic = 1;
  private String physical;

  public OutputConfiguration(Surface surface) { this(-1, surface); }
  public OutputConfiguration(int group, Surface surface) {
    this.group = group;
    outputs.add(Objects.requireNonNull(surface));
  }
  public Surface getSurface() { return outputs.get(0); }
  public List<Surface> getSurfaces() { return Collections.unmodifiableList(outputs); }
  public int getSurfaceGroupId() { return group; }
  public void enableSurfaceSharing() { shared = true; }
  public int getMaxSharedSurfaceCount() { return 4; }
  public void addSurface(Surface surface) {
    if (!shared) throw new IllegalStateException("Surface sharing is disabled");
    if (outputs.contains(surface) || outputs.size() >= getMaxSharedSurfaceCount()) throw new IllegalArgumentException();
    outputs.add(Objects.requireNonNull(surface));
  }
  public void removeSurface(Surface surface) {
    if (surface == getSurface() || !outputs.remove(surface)) throw new IllegalArgumentException();
  }
  public void setPhysicalCameraId(String id) { physical = id; }
  public String getPhysicalCameraId() { return physical; }
  public void setMirrorMode(int mode) { mirror = mode; }
  public int getMirrorMode() { return mirror; }
  public void setTimestampBase(int base) { timestamp = base; }
  public int getTimestampBase() { return timestamp; }
  public void setDynamicRangeProfile(long profile) { dynamic = profile; }
  public long getDynamicRangeProfile() { return dynamic; }
  public void setStreamUseCase(long usage) { use = usage; }
  public long getStreamUseCase() { return use; }
}
