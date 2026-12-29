package dev.apksim.video;

import android.media.PlaybackParams;
import org.robolectric.util.ReflectionHelpers;

/** What the native side of MediaPlayer and AudioTrack does with PlaybackParams (issue 1633). */
final class PlaybackRates {
  private PlaybackRates() {}

  /** AUDIO_PLAYBACK_RATE_DEFAULT: its fallback mode is FAIL, not the Java constant named DEFAULT. */
  static PlaybackParams defaults() {
    return new PlaybackParams().setSpeed(1).setPitch(1)
        .setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL)
        .setAudioStretchMode(PlaybackParams.AUDIO_STRETCH_MODE_DEFAULT);
  }

  /** The fields the caller set, as bits: speed 1, pitch 2, fallback mode 4, stretch mode 8. The others' getters throw. */
  static int fields(PlaybackParams params) {
    return ReflectionHelpers.getField(params, "mSet");
  }

  /** A new object: [base], which has every field, with the fields [change] sets. */
  static PlaybackParams merge(PlaybackParams base, PlaybackParams change) {
    int set = fields(change);
    return new PlaybackParams()
        .setSpeed(((set & 1) != 0 ? change : base).getSpeed())
        .setPitch(((set & 2) != 0 ? change : base).getPitch())
        .setAudioFallbackMode(((set & 4) != 0 ? change : base).getAudioFallbackMode())
        .setAudioStretchMode(((set & 8) != 0 ? change : base).getAudioStretchMode());
  }
}
