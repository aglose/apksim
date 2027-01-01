package com.android.extensions.xr.media;

import android.media.SoundPool;

/** A pool's sounds from a node or all round: played, not placed. */
public final class SoundPoolExtensions {
  public int playAsPointSource(SoundPool soundPool, int soundID, PointSourceParams params, float volume, int priority,
      int loop, float rate) {
    return soundPool.play(soundID, volume, volume, priority, loop, rate);
  }

  public int playAsSoundField(SoundPool soundPool, int soundID, SoundFieldAttributes attributes, float volume,
      int priority, int loop, float rate) {
    return soundPool.play(soundID, volume, volume, priority, loop, rate);
  }

  public int getSpatialSourceType(SoundPool soundPool, int streamID) {
    return SpatializerExtensions.SOURCE_TYPE_DEFAULT;
  }
}
