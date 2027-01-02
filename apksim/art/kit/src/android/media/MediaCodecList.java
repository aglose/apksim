package android.media;

import java.util.ArrayList;

/** All the clear codecs the host can open. No aliases or secure-only components. */
public final class MediaCodecList {
  public static final int REGULAR_CODECS = 0, ALL_CODECS = 1;
  private static final MediaCodecInfo[] CODECS = discover();

  private static MediaCodecInfo[] discover() {
    ArrayList<MediaCodecInfo> list = new ArrayList<>();
    add(list, "avc", MediaFormat.MIMETYPE_VIDEO_AVC, false);
    add(list, "hevc", MediaFormat.MIMETYPE_VIDEO_HEVC, false);
    add(list, "vp9", MediaFormat.MIMETYPE_VIDEO_VP9, false);
    add(list, "aac", MediaFormat.MIMETYPE_AUDIO_AAC, false);
    add(list, "opus", MediaFormat.MIMETYPE_AUDIO_OPUS, false);
    add(list, "flac", MediaFormat.MIMETYPE_AUDIO_FLAC, false);
    add(list, "raw", MediaFormat.MIMETYPE_AUDIO_RAW, false);
    add(list, "avc", MediaFormat.MIMETYPE_VIDEO_AVC, true);
    add(list, "aac", MediaFormat.MIMETYPE_AUDIO_AAC, true);
    return list.toArray(new MediaCodecInfo[0]);
  }

  private static void add(ArrayList<MediaCodecInfo> list, String shortName, String mime, boolean encoder) {
    int backend = MediaCodec.backend(mime, encoder);
    if (backend != 0) list.add(new MediaCodecInfo("c2.apksim." + shortName + (encoder ? ".encoder" : ".decoder"),
        mime, encoder, backend));
  }

  public MediaCodecList(int kind) {}
  public static int getCodecCount() { return CODECS.length; }
  public static MediaCodecInfo getCodecInfoAt(int index) {
    if (index < 0 || index >= CODECS.length) throw new IllegalArgumentException();
    return CODECS[index];
  }
  public MediaCodecInfo[] getCodecInfos() { return CODECS.clone(); }
  static MediaCodecInfo lookup(String type, boolean encoder, boolean byName) {
    for (MediaCodecInfo info : CODECS)
      if (byName ? info.getName().equals(type) : info.isEncoder() == encoder && info.mime.equalsIgnoreCase(type)) return info;
    return null;
  }
  private String find(MediaFormat format, boolean encoder) {
    if (format == null) throw new NullPointerException("format is null");
    String mime = format.getString(MediaFormat.KEY_MIME);
    if (mime == null) return null;
    MediaCodecInfo info = lookup(mime, encoder, false);
    return info != null && info.getCapabilitiesForType(mime).isFormatSupported(format) ? info.getName() : null;
  }
  public String findDecoderForFormat(MediaFormat format) { return find(format, false); }
  public String findEncoderForFormat(MediaFormat format) { return find(format, true); }
}
