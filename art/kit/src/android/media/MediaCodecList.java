package android.media;

/** The standalone engine only decodes clear video to a Surface with an optional host decoder. */
public final class MediaCodecList {
  public static final int REGULAR_CODECS = 0, ALL_CODECS = 1;
  private static final MediaCodecInfo[] CODECS = MediaCodec.available()
      ? new MediaCodecInfo[]{new MediaCodecInfo("video/avc"), new MediaCodecInfo("video/hevc")}
      : new MediaCodecInfo[0];

  public MediaCodecList(int kind) {}
  public static int getCodecCount() { return CODECS.length; }
  public static MediaCodecInfo getCodecInfoAt(int index) {
    if (index < 0 || index >= CODECS.length) throw new IllegalArgumentException();
    return CODECS[index];
  }
  public MediaCodecInfo[] getCodecInfos() { return CODECS.clone(); }
  public String findDecoderForFormat(MediaFormat format) {
    String mime = format.getString(MediaFormat.KEY_MIME);
    for (MediaCodecInfo info : CODECS)
      if (info.getName().equals(MediaCodec.defaultName(mime)) && info.getCapabilitiesForType(mime).isFormatSupported(format))
        return info.getName();
    return null;
  }
  public String findEncoderForFormat(MediaFormat format) { return null; }
}
