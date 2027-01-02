package android.media;

import java.util.List;
import java.util.Objects;
import java.util.concurrent.Executor;

/** Spatial sound, which this device does not have. Its state never changes, so nothing is told to a listener. */
public class Spatializer {
  public static final int SPATIALIZER_IMMERSIVE_LEVEL_OTHER = -1, SPATIALIZER_IMMERSIVE_LEVEL_NONE = 0, SPATIALIZER_IMMERSIVE_LEVEL_MULTICHANNEL = 1, SPATIALIZER_IMMERSIVE_LEVEL_MCHAN_BED_PLUS_OBJECTS = 2;
  Spatializer() {}
  public boolean isAvailable() { return false; }
  public boolean isEnabled() { return false; }
  public boolean isHeadTrackerAvailable() { return false; }
  public int getImmersiveAudioLevel() { return SPATIALIZER_IMMERSIVE_LEVEL_NONE; }
  public boolean canBeSpatialized(AudioAttributes attributes, AudioFormat format) { Objects.requireNonNull(attributes); Objects.requireNonNull(format); return false; }
  public List<Integer> getSpatializedChannelMasks() { return List.of(); }
  public void addOnSpatializerStateChangedListener(Executor executor, OnSpatializerStateChangedListener listener) { Objects.requireNonNull(executor); Objects.requireNonNull(listener); }
  public void removeOnSpatializerStateChangedListener(OnSpatializerStateChangedListener listener) { Objects.requireNonNull(listener); }
  public void addOnHeadTrackerAvailableListener(Executor executor, OnHeadTrackerAvailableListener listener) { Objects.requireNonNull(executor); Objects.requireNonNull(listener); }
  public void removeOnHeadTrackerAvailableListener(OnHeadTrackerAvailableListener listener) { Objects.requireNonNull(listener); }
  public interface OnSpatializerStateChangedListener { void onSpatializerEnabledChanged(Spatializer spat, boolean enabled); void onSpatializerAvailableChanged(Spatializer spat, boolean available); }
  public interface OnHeadTrackerAvailableListener { void onHeadTrackerAvailableChanged(Spatializer spatializer, boolean available); }
}
