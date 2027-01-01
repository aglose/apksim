package android.media;

import android.util.Range;
import static android.media.MediaFormat.*;

/** An immutable registry entry. Each capabilities query gives the caller its own arrays. */
public final class MediaCodecInfo {
  final String mime;
  final boolean nativeCodec;
  private final String name;
  private final boolean hardware;
  private final boolean encoder;
  MediaCodecInfo(String name, String mime, boolean encoder, int backend) {
    this.name = name;
    this.mime = mime;
    this.encoder = encoder;
    this.nativeCodec = backend == 2 || backend == 3;
    this.hardware = backend == 2 && mime.startsWith("video/");
  }
  public String getName() { return name; }
  public String getCanonicalName() { return name; }
  public boolean isEncoder() { return encoder; }
  public boolean isAlias() { return false; }
  public boolean isHardwareAccelerated() { return hardware; }
  public boolean isSoftwareOnly() { return !isHardwareAccelerated(); }
  public boolean isVendor() { return false; }
  public String[] getSupportedTypes() { return new String[]{mime}; }
  public CodecCapabilities getCapabilitiesForType(String type) {
    if (!mime.equalsIgnoreCase(type)) throw new IllegalArgumentException("Unsupported type " + type);
    return new CodecCapabilities(mime, encoder, nativeCodec);
  }

  public static final class CodecCapabilities {
    public static final int COLOR_FormatSurface = 0x7f000789, COLOR_FormatYUV420Planar = 19,
        COLOR_FormatYUV420SemiPlanar = 21, COLOR_FormatYUV420Flexible = 0x7f420888;
    public int[] colorFormats = new int[0];
    public CodecProfileLevel[] profileLevels = new CodecProfileLevel[0];
    private final String mime;
    private final VideoCapabilities video;
    private final AudioCapabilities audio;
    private final EncoderCapabilities encoder;

    public CodecCapabilities() { this("", false, false); }
    private CodecCapabilities(String mime, boolean encode, boolean nativeCodec) {
      this.mime = mime;
      encoder = encode ? new EncoderCapabilities(mime.startsWith("video/")) : null;
      audio = mime.startsWith("audio/") ? new AudioCapabilities(mime, encode) : null;
      video = mime.startsWith("video/") ? new VideoCapabilities(encode) : null;
      if (video != null) {
        colorFormats = !nativeCodec ? new int[]{COLOR_FormatSurface} : encode
            ? new int[]{COLOR_FormatYUV420Planar, COLOR_FormatYUV420SemiPlanar, COLOR_FormatYUV420Flexible, COLOR_FormatSurface}
            : new int[]{COLOR_FormatYUV420Planar, COLOR_FormatYUV420Flexible, COLOR_FormatSurface};
      }
      if (MIMETYPE_VIDEO_AVC.equals(mime)) profiles(CodecProfileLevel.AVCLevel52, 65536, 1, 2, 8);
      if (MIMETYPE_VIDEO_HEVC.equals(mime)) profiles(CodecProfileLevel.HEVCMainTierLevel51, 1, 2);
      if (MIMETYPE_VIDEO_VP9.equals(mime)) profiles(CodecProfileLevel.VP9Level51, 1);
      if (MIMETYPE_AUDIO_AAC.equals(mime)) profiles(0, encode ? new int[]{2} : new int[]{2, 5, 29});
    }
    private void profiles(int level, int... profiles) {
      profileLevels = new CodecProfileLevel[profiles.length];
      for (int i = 0; i < profiles.length; i++) {
        CodecProfileLevel entry = new CodecProfileLevel();
        entry.profile = profiles[i];
        entry.level = level;
        profileLevels[i] = entry;
      }
    }
    public String getMimeType() { return mime; }
    public MediaFormat getDefaultFormat() {
      MediaFormat format = new MediaFormat();
      format.setString(KEY_MIME, mime);
      return format;
    }
    public VideoCapabilities getVideoCapabilities() { return video; }
    public AudioCapabilities getAudioCapabilities() { return audio; }
    public EncoderCapabilities getEncoderCapabilities() { return encoder; }
    public boolean isFeatureRequired(String feature) { return false; }
    public boolean isFeatureSupported(String feature) { return false; }
    public boolean isFormatSupported(MediaFormat format) {
      if (format == null) return false;
      if (!mime.equalsIgnoreCase(format.getString(KEY_MIME))) return false;
      for (String feature : format.getFeatures()) if (format.getFeatureEnabled(feature)) return false;
      if (encoder != null && (!encoder.isBitrateModeSupported(format.getInteger(KEY_BITRATE_MODE, 1))
          || format.getInteger(KEY_BIT_RATE, 1) <= 0)) return false;
      int profile = format.getInteger(KEY_PROFILE, format.getInteger(KEY_AAC_PROFILE, 0));
      if (profile != 0) {
        boolean listed = false;
        for (CodecProfileLevel p : profileLevels)
          if (p.profile == profile && (audio != null || format.getInteger(KEY_LEVEL, 0) <= p.level)) listed = true;
        if (!listed) return false;
      }
      if (audio != null) {
        int channels = format.getInteger(KEY_CHANNEL_COUNT, 1);
        int pcm = format.getInteger(KEY_PCM_ENCODING, 2);
        return channels > 0 && channels <= audio.getMaxInputChannelCount()
            && audio.isSampleRateSupported(format.getInteger(KEY_SAMPLE_RATE, 48000))
            && (pcm == 2 || pcm == 4 || MIMETYPE_AUDIO_RAW.equals(mime))  // a decoder's output format says that it gives 16 bits all the same
            && (encoder == null || format.getInteger(KEY_AAC_PROFILE, 2) == 2);
      }
      if (video == null) return false;
      int color = format.getInteger(KEY_COLOR_FORMAT, colorFormats[0]);
      for (int supported : colorFormats) if (color == supported)
        return video.areSizeAndRateSupported(format.getInteger(KEY_WIDTH, 16), format.getInteger(KEY_HEIGHT, 16),
            format.getNumber(KEY_FRAME_RATE, 30).doubleValue());
      return false;
    }
  }

  public static final class VideoCapabilities {
    private final boolean encoder;
    private VideoCapabilities(boolean encoder) { this.encoder = encoder; }
    public int getWidthAlignment() { return encoder ? 2 : 1; }
    public int getHeightAlignment() { return getWidthAlignment(); }
    public Range getSupportedWidths() { return new Range(encoder ? 16 : 1, 4096); }
    public Range getSupportedHeights() { return getSupportedWidths(); }
    public Range getSupportedFrameRates() { return new Range(1, 120); }
    public Range getBitrateRange() { return new Range(1, Integer.MAX_VALUE); }
    public boolean isSizeSupported(int width, int height) {
      return getSupportedWidths().contains(width) && getSupportedHeights().contains(height)
          && (!encoder || ((width | height) & 1) == 0) && (long) width * height <= 4096 * 2160;
    }
    public Range getSupportedFrameRatesFor(int width, int height) {
      if (!isSizeSupported(width, height)) throw new IllegalArgumentException("Video dimensions");
      return new Range(1.0, 120.0);
    }
    public boolean areSizeAndRateSupported(int width, int height, double fps) {
      return isSizeSupported(width, height) && fps >= 1 && fps <= 120;
    }
    public java.util.List<MediaCodecInfo$VideoCapabilities$PerformancePoint> getSupportedPerformancePoints() {
      return java.util.Collections.singletonList(new MediaCodecInfo$VideoCapabilities$PerformancePoint(4096, 2160, 120));
    }
  }

  public static final class CodecProfileLevel {
    public static final int AACObjectLC = 2, AACObjectHE = 5, AACObjectHE_PS = 29, AACObjectELD = 39,
        AVCProfileConstrainedBaseline = 65536, AVCProfileBaseline = 1, AVCProfileMain = 2, AVCProfileExtended = 4,
        AVCProfileHigh = 8, AVCProfileHigh422 = 32, AVCProfileConstrainedHigh = 524288,
        AVCLevel31 = 512, AVCLevel52 = 65536, HEVCProfileMain = 1, HEVCProfileMain10 = 2,
        HEVCMainTierLevel51 = 65536, HEVCMainTierLevel52 = 262144, VP9Profile0 = 1, VP9Level51 = 512, VP9Level52 = 1024;
    public int profile, level;
    @Override public boolean equals(Object o) {
      return o instanceof CodecProfileLevel p && profile == p.profile && level == p.level;
    }
    @Override public int hashCode() { return 31 * profile + level; }
  }

  public static final class AudioCapabilities {
    private final int[] rates;  // null for any, up to the highest that FLAC can say
    private AudioCapabilities(String mime, boolean encoder) {
      rates = MIMETYPE_AUDIO_OPUS.equals(mime) ? new int[]{48000}
          : MIMETYPE_AUDIO_FLAC.equals(mime) || MIMETYPE_AUDIO_RAW.equals(mime) ? null : encoder
          ? new int[]{8000,11025,12000,16000,22050,24000,32000,44100,48000}
          : new int[]{8000,11025,12000,16000,22050,24000,32000,44100,48000,64000,88200,96000};
    }
    public int getMinInputChannelCount() { return 1; }
    public int getMaxInputChannelCount() { return 2; }
    public Range[] getInputChannelCountRanges() { return new Range[]{new Range(1, 2)}; }
    public int[] getSupportedSampleRates() { return rates == null ? null : rates.clone(); }
    public Range[] getSupportedSampleRateRanges() {
      if (rates == null) return new Range[]{new Range(1, 655350)};
      Range[] out = new Range[rates.length];
      for (int i = 0; i < rates.length; i++) out[i] = new Range(rates[i], rates[i]);
      return out;
    }
    public boolean isSampleRateSupported(int rate) { return rates == null ? rate >= 1 && rate <= 655350 : java.util.Arrays.binarySearch(rates, rate) >= 0; }
    public Range getBitrateRange() { return new Range(1, Integer.MAX_VALUE); }
  }

  public static final class EncoderCapabilities {
    public static final int BITRATE_MODE_VBR = 1, BITRATE_MODE_CBR = 2;
    private final boolean video;
    private EncoderCapabilities(boolean video) { this.video = video; }
    public boolean isBitrateModeSupported(int mode) { return mode == BITRATE_MODE_VBR || video && mode == BITRATE_MODE_CBR; }
    public Range getComplexityRange() { return new Range(0, 0); }
    public Range getQualityRange() { return new Range(0, 0); }
  }
}
