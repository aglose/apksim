package com.android.extensions.xr.media;

/** Spatial audio. Sounds play as on a phone: their place is kept but not heard. */
public final class XrSpatialAudioExtensions {
  private final SoundPoolExtensions soundPool = new SoundPoolExtensions();
  private final AudioTrackExtensions audioTrack = new AudioTrackExtensions();
  private final AudioManagerExtensions audioManager = new AudioManagerExtensions();
  private final MediaPlayerExtensions mediaPlayer = new MediaPlayerExtensions();

  public SoundPoolExtensions getSoundPoolExtensions() {
    return soundPool;
  }

  public AudioTrackExtensions getAudioTrackExtensions() {
    return audioTrack;
  }

  public AudioManagerExtensions getAudioManagerExtensions() {
    return audioManager;
  }

  public MediaPlayerExtensions getMediaPlayerExtensions() {
    return mediaPlayer;
  }
}
