package android.media;

/** Audio/video synchronization settings. Unset fields throw IllegalStateException when read. */
public final class SyncParams {
  public static final int SYNC_SOURCE_DEFAULT = 0, SYNC_SOURCE_SYSTEM_CLOCK = 1,
      SYNC_SOURCE_AUDIO = 2, SYNC_SOURCE_VSYNC = 3;
  public static final int AUDIO_ADJUST_MODE_DEFAULT = 0, AUDIO_ADJUST_MODE_STRETCH = 1,
      AUDIO_ADJUST_MODE_RESAMPLE = 2;

  static final int SET_SYNC_SOURCE = 1, SET_AUDIO_ADJUST_MODE = 2, SET_TOLERANCE = 4, SET_FRAME_RATE = 8;

  private int set;
  private int syncSource = SYNC_SOURCE_DEFAULT;
  private int audioAdjustMode = AUDIO_ADJUST_MODE_DEFAULT;
  private float tolerance = 0.0f;
  private float frameRate = 0.0f;

  public SyncParams() {}

  public SyncParams allowDefaults() {
    set |= SET_SYNC_SOURCE | SET_AUDIO_ADJUST_MODE | SET_TOLERANCE;
    return this;
  }

  int fields() { return set; }

  public SyncParams setAudioAdjustMode(int audioAdjustMode) {
    this.audioAdjustMode = audioAdjustMode;
    set |= SET_AUDIO_ADJUST_MODE;
    return this;
  }

  public int getAudioAdjustMode() {
    if ((set & SET_AUDIO_ADJUST_MODE) == 0) throw new IllegalStateException("audio adjust mode not set");
    return audioAdjustMode;
  }

  public SyncParams setSyncSource(int syncSource) {
    this.syncSource = syncSource;
    set |= SET_SYNC_SOURCE;
    return this;
  }

  public int getSyncSource() {
    if ((set & SET_SYNC_SOURCE) == 0) throw new IllegalStateException("sync source not set");
    return syncSource;
  }

  public SyncParams setTolerance(float tolerance) {
    if (tolerance < 0.0f || tolerance >= 1.0f) throw new IllegalArgumentException("tolerance must be in [0, 1)");
    this.tolerance = tolerance;
    set |= SET_TOLERANCE;
    return this;
  }

  public float getTolerance() {
    if ((set & SET_TOLERANCE) == 0) throw new IllegalStateException("tolerance not set");
    return tolerance;
  }

  public SyncParams setFrameRate(float frameRate) {
    this.frameRate = frameRate;
    set |= SET_FRAME_RATE;
    return this;
  }

  public float getFrameRate() {
    if ((set & SET_FRAME_RATE) == 0) throw new IllegalStateException("frame rate not set");
    return frameRate;
  }
}
