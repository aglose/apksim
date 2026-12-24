package com.android.extensions.xr.media;

import android.media.AudioTrack;
import java.util.Collections;
import java.util.Map;
import java.util.WeakHashMap;

/** A track's place: kept for asking, not heard. */
public final class AudioTrackExtensions {
  private final Map<AudioTrack, PointSourceParams> points = Collections.synchronizedMap(new WeakHashMap<>());

  public PointSourceParams getPointSourceParams(AudioTrack track) {
    return points.get(track);
  }

  /** Null: what a builder was given does not reach its track. */
  public SoundFieldAttributes getSoundFieldAttributes(AudioTrack track) {
    return null;
  }

  public int getSpatialSourceType(AudioTrack track) {
    return points.containsKey(track) ? SpatializerExtensions.SOURCE_TYPE_POINT_SOURCE : SpatializerExtensions.SOURCE_TYPE_DEFAULT;
  }

  public void setPointSourceParams(AudioTrack track, PointSourceParams params) {
    points.put(track, params);
  }

  public AudioTrack.Builder setPointSourceParams(AudioTrack.Builder builder, PointSourceParams params) {
    return builder;
  }

  public AudioTrack.Builder setSoundFieldAttributes(AudioTrack.Builder builder, SoundFieldAttributes attributes) {
    return builder;
  }
}
