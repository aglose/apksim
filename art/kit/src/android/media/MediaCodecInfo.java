package android.media;

import android.util.Range;

/** The software Surface decoders that MediaCodec can actually create. */
public final class MediaCodecInfo {
  private final String mime;

  MediaCodecInfo(String mime) { this.mime = mime; }
  public String getName() { return MediaCodec.defaultName(mime); }
  public String getCanonicalName() { return getName(); }
  public boolean isEncoder() { return false; }
  public boolean isAlias() { return false; }
  public boolean isHardwareAccelerated() { return false; }
  public boolean isSoftwareOnly() { return true; }
  public boolean isVendor() { return false; }
  public String[] getSupportedTypes() { return new String[]{mime}; }
  public CodecCapabilities getCapabilitiesForType(String type) {
    if (!mime.equalsIgnoreCase(type)) throw new IllegalArgumentException("Unsupported type " + type);
    return new CodecCapabilities(mime);
  }

  public static final class CodecCapabilities {
    public static final int COLOR_FormatSurface = 0x7f000789;
    public int[] colorFormats = {COLOR_FormatSurface};
    public CodecProfileLevel[] profileLevels = new CodecProfileLevel[0];
    private final String mime;
    private final VideoCapabilities video = new VideoCapabilities();

    public CodecCapabilities() { this(""); }
    private CodecCapabilities(String mime) { this.mime = mime; }
    public String getMimeType() { return mime; }
    public MediaFormat getDefaultFormat() {
      MediaFormat format = new MediaFormat();
      format.setString(MediaFormat.KEY_MIME, mime);
      return format;
    }
    public VideoCapabilities getVideoCapabilities() { return video; }
    public AudioCapabilities getAudioCapabilities() { return null; }
    public EncoderCapabilities getEncoderCapabilities() { return null; }
    public boolean isFeatureRequired(String feature) { return false; }
    public boolean isFeatureSupported(String feature) { return false; }
    public boolean isFormatSupported(MediaFormat format) {
      if (!mime.equalsIgnoreCase(format.getString(MediaFormat.KEY_MIME))) return false;
      for (String feature : format.getFeatures()) if (format.getFeatureEnabled(feature)) return false;
      return format.getInteger(MediaFormat.KEY_COLOR_FORMAT, COLOR_FormatSurface) == COLOR_FormatSurface
          && video.isSizeSupported(format.getInteger(MediaFormat.KEY_WIDTH, 1), format.getInteger(MediaFormat.KEY_HEIGHT, 1));
    }
  }

  public static final class VideoCapabilities {
    private VideoCapabilities() {}
    public int getWidthAlignment() { return 1; }
    public int getHeightAlignment() { return 1; }
    public Range getSupportedWidths() { return new Range(1, 4096); }
    public Range getSupportedHeights() { return new Range(1, 4096); }
    public boolean isSizeSupported(int width, int height) {
      return width > 0 && height > 0 && width <= 4096 && height <= 4096 && (long) width * height <= 4096 * 2160;
    }
    public boolean areSizeAndRateSupported(int width, int height, double fps) {
      return isSizeSupported(width, height) && fps > 0 && fps <= 120;
    }
  }

  public static final class CodecProfileLevel { public int profile, level; }
  public static final class AudioCapabilities { private AudioCapabilities() {} }
  public static final class EncoderCapabilities { private EncoderCapabilities() {} }
}
