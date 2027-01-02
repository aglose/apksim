package com.android.extensions.xr.media;

import android.media.AudioManager;

/** Sound effects from a node: played, not placed. */
public final class AudioManagerExtensions {
  public void playSoundEffectAsPointSource(AudioManager audioManager, int effectType, PointSourceParams params) {
    audioManager.playSoundEffect(effectType);
  }
}
