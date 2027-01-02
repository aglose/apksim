package android.media;

import java.util.List;

public final class EncoderProfiles {
  private final CamcorderProfile p;
  EncoderProfiles(CamcorderProfile profile) { p = profile; }
  public int getDefaultDurationSeconds() { return p.duration; }
  public int getRecommendedFileFormat() { return p.fileFormat; }
  public List<VideoProfile> getVideoProfiles() { return List.of(new VideoProfile(p)); }
  public List<AudioProfile> getAudioProfiles() { return List.of(new AudioProfile(p)); }

  public static final class VideoProfile {
    private final CamcorderProfile p;
    private VideoProfile(CamcorderProfile profile) { p = profile; }
    public int getCodec() { return p.videoCodec; }
    public String getMediaType() { return "video/avc"; }
    public int getBitrate() { return p.videoBitRate; }
    public int getFrameRate() { return p.videoFrameRate; }
    public int getWidth() { return p.videoFrameWidth; }
    public int getHeight() { return p.videoFrameHeight; }
    public int getProfile() { return -1; }
    public int getBitDepth() { return 8; }
    public int getChromaSubsampling() { return 0; }
    public int getHdrFormat() { return 0; }
  }

  public static final class AudioProfile {
    private final CamcorderProfile p;
    private AudioProfile(CamcorderProfile profile) { p = profile; }
    public int getCodec() { return p.audioCodec; }
    public String getMediaType() { return "audio/mp4a-latm"; }
    public int getBitrate() { return p.audioBitRate; }
    public int getChannels() { return p.audioChannels; }
    public int getSampleRate() { return p.audioSampleRate; }
    public int getProfile() { return -1; }
  }
}
