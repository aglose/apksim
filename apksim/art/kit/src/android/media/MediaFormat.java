package android.media;

import java.nio.ByteBuffer;
import java.util.AbstractSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.Map;
import java.util.Set;

/** The keys and values that describe a track or a codec. */
public final class MediaFormat {
  public static final int COLOR_RANGE_FULL = 1, COLOR_RANGE_LIMITED = 2, COLOR_STANDARD_BT2020 = 6,
      COLOR_STANDARD_BT601_NTSC = 4, COLOR_STANDARD_BT601_PAL = 2, COLOR_STANDARD_BT709 = 1, COLOR_TRANSFER_HLG = 7,
      COLOR_TRANSFER_LINEAR = 1, COLOR_TRANSFER_SDR_VIDEO = 3, COLOR_TRANSFER_ST2084 = 6,
      FLAG_SECURITY_MODEL_MEMORY_SAFE = 2, FLAG_SECURITY_MODEL_SANDBOXED = 1, PICTURE_TYPE_B = 3, PICTURE_TYPE_I = 1,
      PICTURE_TYPE_P = 2, PICTURE_TYPE_UNKNOWN = 0, TYPE_BYTE_BUFFER = 5, TYPE_FLOAT = 3, TYPE_INTEGER = 1,
      TYPE_LONG = 2, TYPE_NULL = 0, TYPE_STRING = 4, VIDEO_ENCODING_STATISTICS_LEVEL_1 = 1,
      VIDEO_ENCODING_STATISTICS_LEVEL_NONE = 0;
  public static final String KEY_AAC_DRC_ALBUM_MODE = "aac-drc-album-mode",
      KEY_AAC_DRC_ATTENUATION_FACTOR = "aac-drc-cut-level", KEY_AAC_DRC_BOOST_FACTOR = "aac-drc-boost-level",
      KEY_AAC_DRC_EFFECT_TYPE = "aac-drc-effect-type", KEY_AAC_DRC_HEAVY_COMPRESSION = "aac-drc-heavy-compression",
      KEY_AAC_DRC_OUTPUT_LOUDNESS = "aac-drc-output-loudness",
      KEY_AAC_DRC_TARGET_REFERENCE_LEVEL = "aac-target-ref-level",
      KEY_AAC_ENCODED_TARGET_LEVEL = "aac-encoded-target-level",
      KEY_AAC_MAX_OUTPUT_CHANNEL_COUNT = "aac-max-output-channel_count", KEY_AAC_PROFILE = "aac-profile",
      KEY_AAC_SBR_MODE = "aac-sbr-mode", KEY_ALLOW_FRAME_DROP = "allow-frame-drop",
      KEY_AUDIO_PRESENTATION_ID = "audio-presentation-id", KEY_AUDIO_SESSION_ID = "audio-session-id",
      KEY_BITRATE_MODE = "bitrate-mode", KEY_BIT_RATE = "bitrate",
      KEY_BUFFER_BATCH_MAX_OUTPUT_SIZE = "buffer-batch-max-output-size",
      KEY_BUFFER_BATCH_THRESHOLD_OUTPUT_SIZE = "buffer-batch-threshold-output-size",
      KEY_CAPTION_SERVICE_NUMBER = "caption-service-number", KEY_CAPTURE_RATE = "capture-rate",
      KEY_CHANNEL_COUNT = "channel-count", KEY_CHANNEL_MASK = "channel-mask", KEY_CODECS_STRING = "codecs-string",
      KEY_COLOR_FORMAT = "color-format", KEY_COLOR_RANGE = "color-range", KEY_COLOR_STANDARD = "color-standard",
      KEY_COLOR_TRANSFER = "color-transfer", KEY_COLOR_TRANSFER_REQUEST = "color-transfer-request",
      KEY_COMPLEXITY = "complexity", KEY_CREATE_INPUT_SURFACE_SUSPENDED = "create-input-buffers-suspended",
      KEY_CROP_BOTTOM = "crop-bottom", KEY_CROP_LEFT = "crop-left", KEY_CROP_RIGHT = "crop-right",
      KEY_CROP_TOP = "crop-top", KEY_DURATION = "durationUs", KEY_ENCODER_DELAY = "encoder-delay",
      KEY_ENCODER_PADDING = "encoder-padding", KEY_FLAC_COMPRESSION_LEVEL = "flac-compression-level",
      KEY_FRAME_RATE = "frame-rate", KEY_GRID_COLUMNS = "grid-cols", KEY_GRID_ROWS = "grid-rows",
      KEY_HAPTIC_CHANNEL_COUNT = "haptic-channel-count", KEY_HARDWARE_AV_SYNC_ID = "hw-av-sync-id",
      KEY_HDR10_PLUS_INFO = "hdr10-plus-info", KEY_HDR_ST2094_50_INFO = "hdr-st2094-50-info",
      KEY_HDR_STATIC_INFO = "hdr-static-info", KEY_HEIGHT = "height", KEY_IMPORTANCE = "importance",
      KEY_INTRA_REFRESH_PERIOD = "intra-refresh-period", KEY_IS_ADTS = "is-adts", KEY_IS_AUTOSELECT = "is-autoselect",
      KEY_IS_DEFAULT = "is-default", KEY_IS_FORCED_SUBTITLE = "is-forced-subtitle",
      KEY_I_FRAME_INTERVAL = "i-frame-interval", KEY_LANGUAGE = "language", KEY_LATENCY = "latency",
      KEY_LEVEL = "level", KEY_LOW_LATENCY = "low-latency", KEY_MAX_B_FRAMES = "max-bframes",
      KEY_MAX_FPS_TO_ENCODER = "max-fps-to-encoder", KEY_MAX_HEIGHT = "max-height",
      KEY_MAX_INPUT_SIZE = "max-input-size", KEY_MAX_OUTPUT_CHANNEL_COUNT = "max-output-channel-count",
      KEY_MAX_PTS_GAP_TO_ENCODER = "max-pts-gap-to-encoder", KEY_MAX_WIDTH = "max-width", KEY_MIME = "mime",
      KEY_MPEGH_COMPATIBLE_SETS = "mpegh-compatible-sets",
      KEY_MPEGH_PROFILE_LEVEL_INDICATION = "mpegh-profile-level-indication",
      KEY_MPEGH_REFERENCE_CHANNEL_LAYOUT = "mpegh-reference-channel-layout", KEY_NUM_SLOTS = "num-slots",
      KEY_OPERATING_RATE = "operating-rate", KEY_OUTPUT_REORDER_DEPTH = "output-reorder-depth",
      KEY_PCM_ENCODING = "pcm-encoding", KEY_PICTURE_PROFILE_ID = "picture-profile-id",
      KEY_PICTURE_PROFILE_INSTANCE = "picture-profile-instance", KEY_PICTURE_TYPE = "picture-type",
      KEY_PIXEL_ASPECT_RATIO_HEIGHT = "sar-height", KEY_PIXEL_ASPECT_RATIO_WIDTH = "sar-width",
      KEY_PREPEND_HEADER_TO_SYNC_FRAMES = "prepend-sps-pps-to-idr-frames", KEY_PRIORITY = "priority",
      KEY_PROFILE = "profile", KEY_PUSH_BLANK_BUFFERS_ON_STOP = "push-blank-buffers-on-shutdown",
      KEY_QUALITY = "quality", KEY_REPEAT_PREVIOUS_FRAME_AFTER = "repeat-previous-frame-after",
      KEY_ROTATION = "rotation-degrees", KEY_SAMPLE_RATE = "sample-rate", KEY_SECURITY_MODEL = "security-model",
      KEY_SLICE_HEIGHT = "slice-height", KEY_SLOW_MOTION_MARKERS = "slow-motion-markers", KEY_STRIDE = "stride",
      KEY_TEMPORAL_LAYERING = "ts-schema", KEY_TEMPORAL_LAYER_ID = "temporal-layer-id",
      KEY_TILE_HEIGHT = "tile-height", KEY_TILE_WIDTH = "tile-width", KEY_TRACK_ID = "track-id",
      KEY_VIDEO_BITRATE_LAYERING = "video-bitrate-layering",
      KEY_VIDEO_ENCODING_STATISTICS_LEVEL = "video-encoding-statistics-level",
      KEY_VIDEO_QP_AVERAGE = "video-qp-average", KEY_VIDEO_QP_B_MAX = "video-qp-b-max",
      KEY_VIDEO_QP_B_MIN = "video-qp-b-min", KEY_VIDEO_QP_I_MAX = "video-qp-i-max",
      KEY_VIDEO_QP_I_MIN = "video-qp-i-min", KEY_VIDEO_QP_MAX = "video-qp-max", KEY_VIDEO_QP_MIN = "video-qp-min",
      KEY_VIDEO_QP_P_MAX = "video-qp-p-max", KEY_VIDEO_QP_P_MIN = "video-qp-p-min", KEY_WIDTH = "width",
      LOG_SESSION_ID = "log-session-id", MIMETYPE_AUDIO_AAC = "audio/mp4a-latm",
      MIMETYPE_AUDIO_AAC_ELD = "audio/mp4a.40.39", MIMETYPE_AUDIO_AAC_HE_V1 = "audio/mp4a.40.05",
      MIMETYPE_AUDIO_AAC_HE_V2 = "audio/mp4a.40.29", MIMETYPE_AUDIO_AAC_LC = "audio/mp4a.40.02",
      MIMETYPE_AUDIO_AAC_XHE = "audio/mp4a.40.42", MIMETYPE_AUDIO_AC3 = "audio/ac3", MIMETYPE_AUDIO_AC4 = "audio/ac4",
      MIMETYPE_AUDIO_AMR_NB = "audio/3gpp", MIMETYPE_AUDIO_AMR_WB = "audio/amr-wb",
      MIMETYPE_AUDIO_DOLBY_MAT = "audio/vnd.dolby.mat", MIMETYPE_AUDIO_DOLBY_TRUEHD = "audio/vnd.dolby.mlp",
      MIMETYPE_AUDIO_DRA = "audio/vnd.dra", MIMETYPE_AUDIO_DTS = "audio/vnd.dts",
      MIMETYPE_AUDIO_DTS_HD = "audio/vnd.dts.hd", MIMETYPE_AUDIO_DTS_UHD = "audio/vnd.dts.uhd",
      MIMETYPE_AUDIO_EAC3 = "audio/eac3", MIMETYPE_AUDIO_EAC3_JOC = "audio/eac3-joc",
      MIMETYPE_AUDIO_FLAC = "audio/flac", MIMETYPE_AUDIO_G711_ALAW = "audio/g711-alaw",
      MIMETYPE_AUDIO_G711_MLAW = "audio/g711-mlaw", MIMETYPE_AUDIO_IAMF = "audio/iamf",
      MIMETYPE_AUDIO_IEC61937 = "audio/x-iec61937", MIMETYPE_AUDIO_MPEG = "audio/mpeg",
      MIMETYPE_AUDIO_MPEGH_BL_L3 = "audio/mhm1.03", MIMETYPE_AUDIO_MPEGH_BL_L4 = "audio/mhm1.04",
      MIMETYPE_AUDIO_MPEGH_LC_L3 = "audio/mhm1.0d", MIMETYPE_AUDIO_MPEGH_LC_L4 = "audio/mhm1.0e",
      MIMETYPE_AUDIO_MPEGH_MHA1 = "audio/mha1", MIMETYPE_AUDIO_MPEGH_MHM1 = "audio/mhm1",
      MIMETYPE_AUDIO_MSGSM = "audio/gsm", MIMETYPE_AUDIO_OPUS = "audio/opus", MIMETYPE_AUDIO_QCELP = "audio/qcelp",
      MIMETYPE_AUDIO_RAW = "audio/raw", MIMETYPE_AUDIO_SCRAMBLED = "audio/scrambled",
      MIMETYPE_AUDIO_VORBIS = "audio/vorbis", MIMETYPE_IMAGE_ANDROID_HEIC = "image/vnd.android.heic",
      MIMETYPE_IMAGE_AVIF = "image/avif", MIMETYPE_TEXT_CEA_608 = "text/cea-608",
      MIMETYPE_TEXT_CEA_708 = "text/cea-708", MIMETYPE_TEXT_SUBRIP = "application/x-subrip",
      MIMETYPE_TEXT_VTT = "text/vtt", MIMETYPE_VIDEO_APV = "video/apv", MIMETYPE_VIDEO_AV1 = "video/av01",
      MIMETYPE_VIDEO_AVC = "video/avc", MIMETYPE_VIDEO_DOLBY_VISION = "video/dolby-vision",
      MIMETYPE_VIDEO_H263 = "video/3gpp", MIMETYPE_VIDEO_HEVC = "video/hevc", MIMETYPE_VIDEO_MPEG2 = "video/mpeg2",
      MIMETYPE_VIDEO_MPEG4 = "video/mp4v-es", MIMETYPE_VIDEO_RAW = "video/raw",
      MIMETYPE_VIDEO_SCRAMBLED = "video/scrambled", MIMETYPE_VIDEO_VP8 = "video/x-vnd.on2.vp8",
      MIMETYPE_VIDEO_VP9 = "video/x-vnd.on2.vp9", MIMETYPE_VIDEO_VVC = "video/vvc";
  private static final String FEATURE = "feature-";
  private final Map<String, Object> map;

  public MediaFormat() { map = new HashMap<>(); }
  public MediaFormat(MediaFormat other) { map = new HashMap<>(other.map); }

  public static MediaFormat createAudioFormat(String mime, int sampleRate, int channelCount) {
    MediaFormat f = new MediaFormat();
    f.setString(KEY_MIME, mime);
    f.setInteger(KEY_SAMPLE_RATE, sampleRate);
    f.setInteger(KEY_CHANNEL_COUNT, channelCount);
    return f;
  }
  public static MediaFormat createSubtitleFormat(String mime, String language) {
    MediaFormat f = new MediaFormat();
    f.setString(KEY_MIME, mime);
    f.setString(KEY_LANGUAGE, language);
    return f;
  }
  public static MediaFormat createVideoFormat(String mime, int width, int height) {
    MediaFormat f = new MediaFormat();
    f.setString(KEY_MIME, mime);
    f.setInteger(KEY_WIDTH, width);
    f.setInteger(KEY_HEIGHT, height);
    return f;
  }

  public boolean containsKey(String name) { return map.containsKey(name); }
  public boolean containsFeature(String name) { return map.containsKey(FEATURE + name); }
  public int getValueTypeForKey(String name) {
    if (!map.containsKey(name)) return TYPE_NULL;
    Object v = map.get(name);
    return v == null ? TYPE_NULL : v instanceof Integer ? TYPE_INTEGER : v instanceof Long ? TYPE_LONG : v instanceof Float ? TYPE_FLOAT : v instanceof String ? TYPE_STRING : TYPE_BYTE_BUFFER;
  }
  public int getInteger(String name) { return (Integer) map.get(name); }
  public int getInteger(String name, int defaultValue) { Object v = map.get(name); return v == null ? defaultValue : (Integer) v; }
  public long getLong(String name) { return (Long) map.get(name); }
  public long getLong(String name, long defaultValue) { Object v = map.get(name); return v == null ? defaultValue : (Long) v; }
  public float getFloat(String name) { return (Float) map.get(name); }
  public float getFloat(String name, float defaultValue) { Object v = map.get(name); return v == null ? defaultValue : (Float) v; }
  public Number getNumber(String name) { return (Number) map.get(name); }
  public Number getNumber(String name, Number defaultValue) { Number v = getNumber(name); return v == null ? defaultValue : v; }
  public String getString(String name) { return (String) map.get(name); }
  public String getString(String name, String defaultValue) { String v = getString(name); return v == null ? defaultValue : v; }
  public ByteBuffer getByteBuffer(String name) { return (ByteBuffer) map.get(name); }
  public ByteBuffer getByteBuffer(String name, ByteBuffer defaultValue) { ByteBuffer v = getByteBuffer(name); return v == null ? defaultValue : v; }
  public boolean getFeatureEnabled(String name) {
    Object v = map.get(FEATURE + name);
    if (v == null) throw new IllegalArgumentException("feature is not specified");
    return (Integer) v != 0;
  }
  public void setInteger(String name, int value) { map.put(name, value); }
  public void setLong(String name, long value) { map.put(name, value); }
  public void setFloat(String name, float value) { map.put(name, value); }
  public void setString(String name, String value) { map.put(name, value); }
  public void setByteBuffer(String name, ByteBuffer bytes) { map.put(name, bytes); }
  public void setFeatureEnabled(String name, boolean enabled) { setInteger(FEATURE + name, enabled ? 1 : 0); }
  public void removeKey(String name) { if (!name.startsWith(FEATURE)) map.remove(name); }
  public void removeFeature(String name) { map.remove(FEATURE + name); }

  public Set<String> getKeys() { return new Names(false); }
  public Set<String> getFeatures() { return new Names(true); }

  /** The names of one kind. Removing one removes its value. */
  private final class Names extends AbstractSet<String> {
    final boolean features;
    Names(boolean features) { this.features = features; }
    private Set<String> now() {
      Set<String> out = new HashSet<>();
      for (String k : map.keySet()) if (k.startsWith(FEATURE) == features) out.add(features ? k.substring(FEATURE.length()) : k);
      return out;
    }
    @Override public int size() { return now().size(); }
    @Override public Iterator<String> iterator() {
      Iterator<String> all = now().iterator();
      return new Iterator<>() {
        String last;
        @Override public boolean hasNext() { return all.hasNext(); }
        @Override public String next() { return last = all.next(); }
        @Override public void remove() { map.remove(features ? FEATURE + last : last); }
      };
    }
  }

  @Override public String toString() { return map.toString(); }

  /** A rectangle of a frame with its own quality. */
  public static final class QpOffsetRect {
    private final android.graphics.Rect contour;
    private final int offset;
    public QpOffsetRect(android.graphics.Rect contour, int qpOffset) { this.contour = new android.graphics.Rect(contour); offset = qpOffset; }
    public String flattenToString() { return contour.top + "," + contour.left + "-" + contour.bottom + "," + contour.right + "=" + offset + ";"; }
    public static String flattenToString(java.util.List<QpOffsetRect> rects) {
      StringBuilder out = new StringBuilder();
      for (QpOffsetRect r : rects) out.append(r.flattenToString());
      return out.toString();
    }
  }
}
