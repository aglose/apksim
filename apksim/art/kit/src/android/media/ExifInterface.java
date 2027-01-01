package android.media;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.text.ParsePosition;
import java.text.SimpleDateFormat;
import java.util.Arrays;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;

/** The camera's notes in a JPEG, PNG, WebP or TIFF file. Files are read; nothing is written back. */
public class ExifInterface {
  public static final int ORIENTATION_FLIP_HORIZONTAL = 2, ORIENTATION_FLIP_VERTICAL = 4, ORIENTATION_NORMAL = 1,
      ORIENTATION_ROTATE_180 = 3, ORIENTATION_ROTATE_270 = 8, ORIENTATION_ROTATE_90 = 6, ORIENTATION_TRANSPOSE = 5,
      ORIENTATION_TRANSVERSE = 7, ORIENTATION_UNDEFINED = 0, STREAM_TYPE_EXIF_DATA_ONLY = 1,
      STREAM_TYPE_FULL_IMAGE_DATA = 0, WHITEBALANCE_AUTO = 0, WHITEBALANCE_MANUAL = 1;
  public static final String TAG_APERTURE = "FNumber", TAG_APERTURE_VALUE = "ApertureValue", TAG_ARTIST = "Artist",
      TAG_BITS_PER_SAMPLE = "BitsPerSample", TAG_BRIGHTNESS_VALUE = "BrightnessValue", TAG_CFA_PATTERN = "CFAPattern",
      TAG_COLOR_SPACE = "ColorSpace", TAG_COMPONENTS_CONFIGURATION = "ComponentsConfiguration",
      TAG_COMPRESSED_BITS_PER_PIXEL = "CompressedBitsPerPixel", TAG_COMPRESSION = "Compression",
      TAG_CONTRAST = "Contrast", TAG_COPYRIGHT = "Copyright", TAG_CUSTOM_RENDERED = "CustomRendered",
      TAG_DATETIME = "DateTime", TAG_DATETIME_DIGITIZED = "DateTimeDigitized",
      TAG_DATETIME_ORIGINAL = "DateTimeOriginal", TAG_DEFAULT_CROP_SIZE = "DefaultCropSize",
      TAG_DEVICE_SETTING_DESCRIPTION = "DeviceSettingDescription", TAG_DIGITAL_ZOOM_RATIO = "DigitalZoomRatio",
      TAG_DNG_VERSION = "DNGVersion", TAG_EXIF_VERSION = "ExifVersion", TAG_EXPOSURE_BIAS_VALUE = "ExposureBiasValue",
      TAG_EXPOSURE_INDEX = "ExposureIndex", TAG_EXPOSURE_MODE = "ExposureMode",
      TAG_EXPOSURE_PROGRAM = "ExposureProgram", TAG_EXPOSURE_TIME = "ExposureTime", TAG_FILE_SOURCE = "FileSource",
      TAG_FLASH = "Flash", TAG_FLASHPIX_VERSION = "FlashpixVersion", TAG_FLASH_ENERGY = "FlashEnergy",
      TAG_FOCAL_LENGTH = "FocalLength", TAG_FOCAL_LENGTH_IN_35MM_FILM = "FocalLengthIn35mmFilm",
      TAG_FOCAL_PLANE_RESOLUTION_UNIT = "FocalPlaneResolutionUnit",
      TAG_FOCAL_PLANE_X_RESOLUTION = "FocalPlaneXResolution", TAG_FOCAL_PLANE_Y_RESOLUTION = "FocalPlaneYResolution",
      TAG_F_NUMBER = "FNumber", TAG_GAIN_CONTROL = "GainControl", TAG_GPS_ALTITUDE = "GPSAltitude",
      TAG_GPS_ALTITUDE_REF = "GPSAltitudeRef", TAG_GPS_AREA_INFORMATION = "GPSAreaInformation",
      TAG_GPS_DATESTAMP = "GPSDateStamp", TAG_GPS_DEST_BEARING = "GPSDestBearing",
      TAG_GPS_DEST_BEARING_REF = "GPSDestBearingRef", TAG_GPS_DEST_DISTANCE = "GPSDestDistance",
      TAG_GPS_DEST_DISTANCE_REF = "GPSDestDistanceRef", TAG_GPS_DEST_LATITUDE = "GPSDestLatitude",
      TAG_GPS_DEST_LATITUDE_REF = "GPSDestLatitudeRef", TAG_GPS_DEST_LONGITUDE = "GPSDestLongitude",
      TAG_GPS_DEST_LONGITUDE_REF = "GPSDestLongitudeRef", TAG_GPS_DIFFERENTIAL = "GPSDifferential",
      TAG_GPS_DOP = "GPSDOP", TAG_GPS_IMG_DIRECTION = "GPSImgDirection",
      TAG_GPS_IMG_DIRECTION_REF = "GPSImgDirectionRef", TAG_GPS_LATITUDE = "GPSLatitude",
      TAG_GPS_LATITUDE_REF = "GPSLatitudeRef", TAG_GPS_LONGITUDE = "GPSLongitude",
      TAG_GPS_LONGITUDE_REF = "GPSLongitudeRef", TAG_GPS_MAP_DATUM = "GPSMapDatum",
      TAG_GPS_MEASURE_MODE = "GPSMeasureMode", TAG_GPS_PROCESSING_METHOD = "GPSProcessingMethod",
      TAG_GPS_SATELLITES = "GPSSatellites", TAG_GPS_SPEED = "GPSSpeed", TAG_GPS_SPEED_REF = "GPSSpeedRef",
      TAG_GPS_STATUS = "GPSStatus", TAG_GPS_TIMESTAMP = "GPSTimeStamp", TAG_GPS_TRACK = "GPSTrack",
      TAG_GPS_TRACK_REF = "GPSTrackRef", TAG_GPS_VERSION_ID = "GPSVersionID",
      TAG_IMAGE_DESCRIPTION = "ImageDescription", TAG_IMAGE_LENGTH = "ImageLength",
      TAG_IMAGE_UNIQUE_ID = "ImageUniqueID", TAG_IMAGE_WIDTH = "ImageWidth",
      TAG_INTEROPERABILITY_INDEX = "InteroperabilityIndex", TAG_ISO = "ISOSpeedRatings",
      TAG_ISO_SPEED_RATINGS = "ISOSpeedRatings", TAG_JPEG_INTERCHANGE_FORMAT = "JPEGInterchangeFormat",
      TAG_JPEG_INTERCHANGE_FORMAT_LENGTH = "JPEGInterchangeFormatLength", TAG_LIGHT_SOURCE = "LightSource",
      TAG_MAKE = "Make", TAG_MAKER_NOTE = "MakerNote", TAG_MAX_APERTURE_VALUE = "MaxApertureValue",
      TAG_METERING_MODE = "MeteringMode", TAG_MODEL = "Model", TAG_NEW_SUBFILE_TYPE = "NewSubfileType",
      TAG_OECF = "OECF", TAG_OFFSET_TIME = "OffsetTime", TAG_OFFSET_TIME_DIGITIZED = "OffsetTimeDigitized",
      TAG_OFFSET_TIME_ORIGINAL = "OffsetTimeOriginal", TAG_ORF_ASPECT_FRAME = "AspectFrame",
      TAG_ORF_PREVIEW_IMAGE_LENGTH = "PreviewImageLength", TAG_ORF_PREVIEW_IMAGE_START = "PreviewImageStart",
      TAG_ORF_THUMBNAIL_IMAGE = "ThumbnailImage", TAG_ORIENTATION = "Orientation",
      TAG_PHOTOMETRIC_INTERPRETATION = "PhotometricInterpretation", TAG_PIXEL_X_DIMENSION = "PixelXDimension",
      TAG_PIXEL_Y_DIMENSION = "PixelYDimension", TAG_PLANAR_CONFIGURATION = "PlanarConfiguration",
      TAG_PRIMARY_CHROMATICITIES = "PrimaryChromaticities", TAG_REFERENCE_BLACK_WHITE = "ReferenceBlackWhite",
      TAG_RELATED_SOUND_FILE = "RelatedSoundFile", TAG_RESOLUTION_UNIT = "ResolutionUnit",
      TAG_ROWS_PER_STRIP = "RowsPerStrip", TAG_RW2_ISO = "ISO", TAG_RW2_JPG_FROM_RAW = "JpgFromRaw",
      TAG_RW2_SENSOR_BOTTOM_BORDER = "SensorBottomBorder", TAG_RW2_SENSOR_LEFT_BORDER = "SensorLeftBorder",
      TAG_RW2_SENSOR_RIGHT_BORDER = "SensorRightBorder", TAG_RW2_SENSOR_TOP_BORDER = "SensorTopBorder",
      TAG_SAMPLES_PER_PIXEL = "SamplesPerPixel", TAG_SATURATION = "Saturation",
      TAG_SCENE_CAPTURE_TYPE = "SceneCaptureType", TAG_SCENE_TYPE = "SceneType", TAG_SENSING_METHOD = "SensingMethod",
      TAG_SHARPNESS = "Sharpness", TAG_SHUTTER_SPEED_VALUE = "ShutterSpeedValue", TAG_SOFTWARE = "Software",
      TAG_SPATIAL_FREQUENCY_RESPONSE = "SpatialFrequencyResponse", TAG_SPECTRAL_SENSITIVITY = "SpectralSensitivity",
      TAG_STRIP_BYTE_COUNTS = "StripByteCounts", TAG_STRIP_OFFSETS = "StripOffsets", TAG_SUBFILE_TYPE = "SubfileType",
      TAG_SUBJECT_AREA = "SubjectArea", TAG_SUBJECT_DISTANCE = "SubjectDistance",
      TAG_SUBJECT_DISTANCE_RANGE = "SubjectDistanceRange", TAG_SUBJECT_LOCATION = "SubjectLocation",
      TAG_SUBSEC_TIME = "SubSecTime", TAG_SUBSEC_TIME_DIG = "SubSecTimeDigitized",
      TAG_SUBSEC_TIME_DIGITIZED = "SubSecTimeDigitized", TAG_SUBSEC_TIME_ORIG = "SubSecTimeOriginal",
      TAG_SUBSEC_TIME_ORIGINAL = "SubSecTimeOriginal", TAG_THUMBNAIL_IMAGE_LENGTH = "ThumbnailImageLength",
      TAG_THUMBNAIL_IMAGE_WIDTH = "ThumbnailImageWidth", TAG_THUMBNAIL_ORIENTATION = "ThumbnailOrientation",
      TAG_TRANSFER_FUNCTION = "TransferFunction", TAG_USER_COMMENT = "UserComment", TAG_WHITE_BALANCE = "WhiteBalance",
      TAG_WHITE_POINT = "WhitePoint", TAG_XMP = "Xmp", TAG_X_RESOLUTION = "XResolution",
      TAG_Y_CB_CR_COEFFICIENTS = "YCbCrCoefficients", TAG_Y_CB_CR_POSITIONING = "YCbCrPositioning",
      TAG_Y_CB_CR_SUB_SAMPLING = "YCbCrSubSampling", TAG_Y_RESOLUTION = "YResolution";

  // Tag numbers of TIFF 6.0 and Exif 2.31.
  private static final String IMAGE = "254 NewSubfileType,255 SubfileType,256 ImageWidth,257 ImageLength,258 BitsPerSample,259 Compression,"
      + "262 PhotometricInterpretation,270 ImageDescription,271 Make,272 Model,273 StripOffsets,274 Orientation,277 SamplesPerPixel,278 RowsPerStrip,"
      + "279 StripByteCounts,282 XResolution,283 YResolution,284 PlanarConfiguration,296 ResolutionUnit,301 TransferFunction,305 Software,306 DateTime,"
      + "315 Artist,318 WhitePoint,319 PrimaryChromaticities,513 JPEGInterchangeFormat,514 JPEGInterchangeFormatLength,529 YCbCrCoefficients,"
      + "530 YCbCrSubSampling,531 YCbCrPositioning,532 ReferenceBlackWhite,700 Xmp,33432 Copyright";
  private static final String PHOTO = "33434 ExposureTime,33437 FNumber,34850 ExposureProgram,34852 SpectralSensitivity,34855 ISOSpeedRatings,34856 OECF,"
      + "36864 ExifVersion,36867 DateTimeOriginal,36868 DateTimeDigitized,36880 OffsetTime,36881 OffsetTimeOriginal,36882 OffsetTimeDigitized,"
      + "37121 ComponentsConfiguration,37122 CompressedBitsPerPixel,37377 ShutterSpeedValue,37378 ApertureValue,37379 BrightnessValue,37380 ExposureBiasValue,"
      + "37381 MaxApertureValue,37382 SubjectDistance,37383 MeteringMode,37384 LightSource,37385 Flash,37386 FocalLength,37396 SubjectArea,37500 MakerNote,"
      + "37510 UserComment,37520 SubSecTime,37521 SubSecTimeOriginal,37522 SubSecTimeDigitized,40960 FlashpixVersion,40961 ColorSpace,40962 PixelXDimension,"
      + "40963 PixelYDimension,40964 RelatedSoundFile,41483 FlashEnergy,41484 SpatialFrequencyResponse,41486 FocalPlaneXResolution,41487 FocalPlaneYResolution,"
      + "41488 FocalPlaneResolutionUnit,41492 SubjectLocation,41493 ExposureIndex,41495 SensingMethod,41728 FileSource,41729 SceneType,41730 CFAPattern,"
      + "41985 CustomRendered,41986 ExposureMode,41987 WhiteBalance,41988 DigitalZoomRatio,41989 FocalLengthIn35mmFilm,41990 SceneCaptureType,41991 GainControl,"
      + "41992 Contrast,41993 Saturation,41994 Sharpness,41995 DeviceSettingDescription,41996 SubjectDistanceRange,42016 ImageUniqueID,50706 DNGVersion,50720 DefaultCropSize";
  private static final String PLACE = "0 GPSVersionID,1 GPSLatitudeRef,2 GPSLatitude,3 GPSLongitudeRef,4 GPSLongitude,5 GPSAltitudeRef,6 GPSAltitude,7 GPSTimeStamp,"
      + "8 GPSSatellites,9 GPSStatus,10 GPSMeasureMode,11 GPSDOP,12 GPSSpeedRef,13 GPSSpeed,14 GPSTrackRef,15 GPSTrack,16 GPSImgDirectionRef,17 GPSImgDirection,"
      + "18 GPSMapDatum,19 GPSDestLatitudeRef,20 GPSDestLatitude,21 GPSDestLongitudeRef,22 GPSDestLongitude,23 GPSDestBearingRef,24 GPSDestBearing,"
      + "25 GPSDestDistanceRef,26 GPSDestDistance,27 GPSProcessingMethod,28 GPSAreaInformation,29 GPSDateStamp,30 GPSDifferential";
  private static final int[] SIZE = {0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8};
  // These have always been answered as decimals, though the file has fractions.
  private static final Set<String> DECIMAL = new HashSet<>(Arrays.asList("FNumber", "DigitalZoomRatio", "ExposureTime", "SubjectDistance"));

  private static Map<Integer, String> table(String text) {
    Map<Integer, String> names = new HashMap<>();
    for (String entry : text.split(",")) names.put(Integer.parseInt(entry.substring(0, entry.indexOf(' '))), entry.substring(entry.indexOf(' ') + 1));
    return names;
  }

  private static final class Value {
    final int type;
    final byte[] raw;
    final long at; // in the file, -1 for a value the app set
    final String text;
    Value(int type, byte[] raw, long at, String text) { this.type = type; this.raw = raw; this.at = at; this.text = text; }
  }

  private final Map<String, Value> values = new HashMap<>();
  private byte[] thumbnail;
  private long thumbnailAt = -1;
  private String filePath;

  public ExifInterface(File file) throws IOException {
    this(new FileInputStream(file), true);
    this.filePath = file.getPath();
  }
  public ExifInterface(String file) throws IOException {
    this(open(file), true);
    this.filePath = file;
  }
  public ExifInterface(FileDescriptor file) throws IOException { this(new FileInputStream(file), false); }
  public ExifInterface(InputStream in) throws IOException { this(in, false); }
  public ExifInterface(InputStream in, int type) throws IOException { this(in, type, false); }
  private ExifInterface(InputStream in, boolean close) throws IOException { this(in, STREAM_TYPE_FULL_IMAGE_DATA, close); }
  private ExifInterface(InputStream in, int type, boolean close) throws IOException {
    if (in == null) throw new NullPointerException("inputStream cannot be null");
    byte[] all;
    try { all = bytes(in); } finally { if (close) in.close(); }
    try {
      if (type == STREAM_TYPE_EXIF_DATA_ONLY) exif(all, 0, all.length); else container(all);
    } catch (IndexOutOfBoundsException | java.nio.BufferUnderflowException | IllegalArgumentException cut) { /* a damaged file keeps what was read before the damage */ }
    if (!values.containsKey(TAG_DATETIME) && values.containsKey(TAG_DATETIME_ORIGINAL)) values.put(TAG_DATETIME, values.get(TAG_DATETIME_ORIGINAL));
    for (String always : new String[]{TAG_IMAGE_WIDTH, TAG_IMAGE_LENGTH, TAG_ORIENTATION, TAG_LIGHT_SOURCE}) if (!values.containsKey(always)) number(always, 0);
  }

  private static InputStream open(String file) throws IOException {
    if (file == null) throw new NullPointerException("filename cannot be null");
    return new FileInputStream(file);
  }
  private static byte[] bytes(InputStream in) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    byte[] part = new byte[8192];
    for (int n; (n = in.read(part)) > 0;) out.write(part, 0, n);
    return out.toByteArray();
  }

  private static boolean starts(byte[] b, int at, String what) {
    if (at + what.length() > b.length) return false;
    for (int i = 0; i < what.length(); i++) if ((b[at + i] & 255) != what.charAt(i)) return false;
    return true;
  }
  private void container(byte[] b) {
    if (starts(b, 0, "\u00ff\u00d8")) jpeg(b);
    else if (starts(b, 0, "\u0089PNG")) {
      for (int at = 8; at + 8 <= b.length;) {
        int size = ByteBuffer.wrap(b, at, 4).getInt();
        if (starts(b, at + 4, "eXIf")) { tiff(b, at + 8); return; }
        at += size + 12;
      }
    } else if (starts(b, 0, "RIFF") && starts(b, 8, "WEBP")) {
      for (int at = 12; at + 8 <= b.length;) {
        int size = ByteBuffer.wrap(b, at + 4, 4).order(ByteOrder.LITTLE_ENDIAN).getInt();
        if (starts(b, at, "EXIF")) { exif(b, at + 8, size); return; }
        at += 8 + size + (size & 1);
      }
    } else if (starts(b, 0, "II*\0") || starts(b, 0, "MM\0*")) tiff(b, 0);
  }
  private void exif(byte[] b, int at, int size) { tiff(b, starts(b, at, "Exif\0\0") ? at + 6 : at); }

  private void jpeg(byte[] b) {
    for (int at = 2; at + 4 <= b.length && b[at] == (byte) 0xff;) {
      int marker = b[at + 1] & 255, size = (b[at + 2] & 255) << 8 | b[at + 3] & 255;
      if (marker == 0xda || marker == 0xd9) return;
      if (marker == 0xe1 && starts(b, at + 4, "Exif\0\0")) tiff(b, at + 10);
      if (marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc) {
        number(TAG_IMAGE_LENGTH, (b[at + 5] & 255) << 8 | b[at + 6] & 255);
        number(TAG_IMAGE_WIDTH, (b[at + 7] & 255) << 8 | b[at + 8] & 255);
      }
      at += 2 + size;
    }
  }
  private void number(String name, int value) { values.put(name, new Value(4, null, -1, Integer.toString(value))); }

  private void tiff(byte[] b, int start) {
    ByteBuffer in = ByteBuffer.wrap(b);
    in.order(b[start] == 'I' ? ByteOrder.LITTLE_ENDIAN : ByteOrder.BIG_ENDIAN);
    if (in.getShort(start + 2) != 42) return;
    int next = directory(in, start, in.getInt(start + 4), table(IMAGE), values);
    if (next <= 0) return;
    Map<String, Value> small = new HashMap<>();
    directory(in, start, next, table(IMAGE), small);
    Value from = small.get("JPEGInterchangeFormat"), size = small.get("JPEGInterchangeFormatLength");
    if (from != null && size != null) {
      int at = start + Integer.parseInt(from.text), n = Integer.parseInt(size.text);
      thumbnail = Arrays.copyOfRange(b, at, at + n);
      thumbnailAt = at;
    }
    rename(small, "ImageWidth", TAG_THUMBNAIL_IMAGE_WIDTH);
    rename(small, "ImageLength", TAG_THUMBNAIL_IMAGE_LENGTH);
    rename(small, "Orientation", TAG_THUMBNAIL_ORIENTATION);
    for (Map.Entry<String, Value> e : small.entrySet()) if (!values.containsKey(e.getKey())) values.put(e.getKey(), e.getValue());
  }
  private static void rename(Map<String, Value> all, String from, String to) { Value v = all.remove(from); if (v != null) all.put(to, v); }

  private int directory(ByteBuffer in, int start, int offset, Map<Integer, String> names, Map<String, Value> into) {
    int at = start + offset, count = in.getShort(at) & 0xffff;
    for (int i = 0; i < count; i++) {
      int entry = at + 2 + i * 12, tag = in.getShort(entry) & 0xffff, type = in.getShort(entry + 2) & 0xffff, n = in.getInt(entry + 4);
      if (type == 0 || type >= SIZE.length || n < 0) continue;
      long size = (long) n * SIZE[type];
      int from = size <= 4 ? entry + 8 : start + in.getInt(entry + 8);
      if (from < 0 || from + size > in.capacity()) continue;
      if (tag == 34665) { directory(in, start, in.getInt(from), table(PHOTO), into); continue; }
      if (tag == 34853) { directory(in, start, in.getInt(from), table(PLACE), into); continue; }
      if (tag == 40965) { directory(in, start, in.getInt(from), table("1 InteroperabilityIndex"), into); continue; }
      String name = names.get(tag);
      if (name == null) continue;
      byte[] raw = new byte[(int) size];
      for (int k = 0; k < raw.length; k++) raw[k] = in.get(from + k);
      into.put(name, new Value(type, raw, from, text(name, in, from, type, n, raw)));
    }
    return in.getInt(at + 2 + count * 12);
  }

  private static String text(String name, ByteBuffer in, int at, int type, int n, byte[] raw) {
    if (type == 2 || type == 7 || type == 1 && n > 1 && name.startsWith("GPS") == false) {
      int from = 0, end = raw.length;
      if (type == 7 && starts(raw, 0, "ASCII\0\0\0")) from = 8;
      StringBuilder out = new StringBuilder();
      for (int i = from; i < end && raw[i] != 0; i++) out.append(raw[i] >= 32 ? (char) raw[i] : '?');
      return out.toString();
    }
    if (type == 1 && n == 1 && raw[0] >= 0 && raw[0] <= 1) return String.valueOf((char) (raw[0] + '0'));
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < n; i++) {
      if (i > 0) out.append(',');
      int p = at + i * SIZE[type];
      switch (type) {
        case 1: out.append(in.get(p) & 255); break;
        case 3: out.append(in.getShort(p) & 0xffff); break;
        case 4: out.append(in.getInt(p) & 0xffffffffL); break;
        case 5: out.append(in.getInt(p) & 0xffffffffL).append('/').append(in.getInt(p + 4) & 0xffffffffL); break;
        case 6: out.append(in.get(p)); break;
        case 8: out.append(in.getShort(p)); break;
        case 9: out.append(in.getInt(p)); break;
        case 10: out.append(in.getInt(p)).append('/').append(in.getInt(p + 4)); break;
        case 11: out.append((double) in.getFloat(p)); break;
        default: out.append(in.getDouble(p));
      }
    }
    return out.toString();
  }

  private Value find(String tag) {
    if (tag == null) throw new NullPointerException("tag shouldn't be null");
    return values.get(tag.equals("ISO") ? TAG_ISO_SPEED_RATINGS : tag);
  }
  private static double fraction(String text) {
    int slash = text.indexOf('/');
    return slash < 0 ? Double.parseDouble(text) : Double.parseDouble(text.substring(0, slash)) / Double.parseDouble(text.substring(slash + 1));
  }

  public String getAttribute(String tag) {
    Value v = find(tag);
    if (v == null) return null;
    if (tag.equals(TAG_GPS_TIMESTAMP) && v.text.indexOf('/') > 0) {
      String[] part = v.text.split(",");
      if (part.length != 3) return null;
      return String.format(Locale.ROOT, "%02d:%02d:%02d", (int) fraction(part[0]), (int) fraction(part[1]), (int) fraction(part[2]));
    }
    if (!DECIMAL.contains(tag)) return v.text;
    try { return Double.toString(getAttributeDouble(tag)); } catch (NumberFormatException e) { return null; }
  }
  private double getAttributeDouble(String tag) {
    String text = find(tag).text;
    if (text.indexOf(',') >= 0) throw new NumberFormatException("There are more than one component");
    return fraction(text);
  }
  public int getAttributeInt(String tag, int otherwise) {
    Value v = find(tag);
    if (v == null) return otherwise;
    try { return Integer.parseInt(v.text); } catch (NumberFormatException e) { return otherwise; }
  }
  public double getAttributeDouble(String tag, double otherwise) {
    if (find(tag) == null) return otherwise;
    try { return getAttributeDouble(tag); } catch (NumberFormatException e) { return otherwise; }
  }
  public byte[] getAttributeBytes(String tag) { Value v = find(tag); return v == null ? null : v.raw != null ? v.raw : v.text.getBytes(StandardCharsets.US_ASCII); }
  public long[] getAttributeRange(String tag) { Value v = find(tag); return v == null || v.at < 0 ? null : new long[]{v.at, v.raw.length}; }
  public boolean hasAttribute(String tag) { return find(tag) != null; }
  public void setAttribute(String tag, String value) {
    if (tag == null) throw new NullPointerException("tag shouldn't be null");
    if (value == null) values.remove(tag); else values.put(tag, new Value(2, null, -1, value));
  }
  public void saveAttributes() throws IOException {
    if (filePath == null) throw new IOException("ExifInterface only supports saving attributes for file inputs");
    byte[] orig;
    try (FileInputStream in = new FileInputStream(filePath)) { orig = bytes(in); }
    if (!starts(orig, 0, "\u00ff\u00d8")) throw new IOException("ExifInterface.saveAttributes only supports JPEG files");
    byte[] app1 = buildApp1();
    ByteArrayOutputStream out = new ByteArrayOutputStream(orig.length + app1.length + 16);
    out.write(0xff);
    out.write(0xd8);
    // Write new APP1 Exif segment immediately after SOI.
    out.write(0xff);
    out.write(0xe1);
    int len = app1.length + 2;
    out.write((len >> 8) & 0xff);
    out.write(len & 0xff);
    out.write(app1);
    // Copy remaining JPEG segments, skipping any previous Exif APP1 segment.
    int at = 2;
    while (at + 1 < orig.length && orig[at] == (byte) 0xff) {
      int marker = orig[at + 1] & 0xff;
      if (marker == 0xda || marker == 0xd9) {
        out.write(orig, at, orig.length - at);
        at = orig.length;
        break;
      }
      if (at + 4 > orig.length) {
        out.write(orig, at, orig.length - at);
        at = orig.length;
        break;
      }
      int segLen = ((orig[at + 2] & 0xff) << 8) | (orig[at + 3] & 0xff);
      int next = Math.min(orig.length, at + 2 + segLen);
      if (!(marker == 0xe1 && starts(orig, at + 4, "Exif\0\0"))) {
        out.write(orig, at, next - at);
      }
      at = next;
    }
    if (at < orig.length) out.write(orig, at, orig.length - at);
    try (FileOutputStream fos = new FileOutputStream(filePath)) { fos.write(out.toByteArray()); }
  }

  private static Map<String, Integer> reverseTable(String text) {
    Map<String, Integer> out = new HashMap<>();
    for (String entry : text.split(",")) {
      int sp = entry.indexOf(' ');
      out.put(entry.substring(sp + 1), Integer.parseInt(entry.substring(0, sp)));
    }
    return out;
  }

  private static int preferredType(String tag) {
    if (TAG_ORIENTATION.equals(tag) || TAG_IMAGE_WIDTH.equals(tag) || TAG_IMAGE_LENGTH.equals(tag)
        || TAG_FLASH.equals(tag) || TAG_WHITE_BALANCE.equals(tag) || TAG_COLOR_SPACE.equals(tag)
        || TAG_ISO_SPEED_RATINGS.equals(tag) || TAG_LIGHT_SOURCE.equals(tag) || TAG_COMPRESSION.equals(tag)
        || TAG_EXPOSURE_PROGRAM.equals(tag) || TAG_METERING_MODE.equals(tag) || TAG_RESOLUTION_UNIT.equals(tag)) {
      return 3; // SHORT
    }
    return 2; // ASCII
  }

  private byte[] buildApp1() throws IOException {
    Map<String, Integer> imageTags = reverseTable(IMAGE);
    Map<String, Integer> photoTags = reverseTable(PHOTO);
    java.util.TreeMap<Integer, byte[][]> ifd0 = new java.util.TreeMap<>();
    java.util.TreeMap<Integer, byte[][]> exifIfd = new java.util.TreeMap<>();
    for (Map.Entry<String, Value> e : values.entrySet()) {
      String name = e.getKey();
      Value v = e.getValue();
      if (v == null || v.text == null) continue;
      // Skip default 0 placeholders that were never explicitly set.
      if (v.at < 0 && v.type == 4 && "0".equals(v.text) && (TAG_ORIENTATION.equals(name) || TAG_LIGHT_SOURCE.equals(name)
          || TAG_IMAGE_WIDTH.equals(name) || TAG_IMAGE_LENGTH.equals(name))) continue;
      Integer tag = imageTags.get(name);
      java.util.TreeMap<Integer, byte[][]> target = ifd0;
      if (tag == null) {
        tag = photoTags.get(name);
        target = exifIfd;
      }
      if (tag == null) continue;
      int type = preferredType(name);
      byte[] encoded;
      int count;
      if (type == 3) {
        int num;
        try { num = Integer.parseInt(v.text.trim()); } catch (NumberFormatException ignored) { continue; }
        encoded = new byte[]{(byte) (num & 0xff), (byte) ((num >> 8) & 0xff)};
        count = 1;
      } else {
        byte[] ascii = v.text.getBytes(StandardCharsets.US_ASCII);
        encoded = Arrays.copyOf(ascii, ascii.length + 1); // NUL-terminated
        count = encoded.length;
      }
      target.put(tag, new byte[][]{new byte[]{(byte) type}, new byte[]{(byte) (count & 0xff), (byte) ((count >> 8) & 0xff),
          (byte) ((count >> 16) & 0xff), (byte) ((count >> 24) & 0xff)}, encoded});
    }
    boolean hasExif = !exifIfd.isEmpty();
    int ifd0Count = ifd0.size() + (hasExif ? 1 : 0);
    int ifd0Size = 2 + ifd0Count * 12 + 4;
    int ifd0DataStart = 8 + ifd0Size;
    ByteArrayOutputStream ifd0Data = new ByteArrayOutputStream();
    ByteArrayOutputStream ifd0Entries = new ByteArrayOutputStream();
    writeShortLE(ifd0Entries, ifd0Count);
    for (Map.Entry<Integer, byte[][]> e : ifd0.entrySet()) {
      writeEntryLE(ifd0Entries, e.getKey(), e.getValue()[0][0] & 0xff, readIntLE(e.getValue()[1]), e.getValue()[2], ifd0DataStart, ifd0Data);
    }
    int exifIfdOffset = ifd0DataStart + ifd0Data.size();
    if (hasExif) {
      writeShortLE(ifd0Entries, 34665);
      writeShortLE(ifd0Entries, 4);
      writeIntLE(ifd0Entries, 1);
      writeIntLE(ifd0Entries, exifIfdOffset);
    }
    writeIntLE(ifd0Entries, 0); // next IFD offset = 0

    ByteArrayOutputStream tiff = new ByteArrayOutputStream();
    tiff.write('I'); tiff.write('I');
    writeShortLE(tiff, 42);
    writeIntLE(tiff, 8);
    tiff.write(ifd0Entries.toByteArray());
    tiff.write(ifd0Data.toByteArray());
    if (hasExif) {
      int exifSize = 2 + exifIfd.size() * 12 + 4;
      int exifDataStart = exifIfdOffset + exifSize;
      ByteArrayOutputStream exifEntries = new ByteArrayOutputStream();
      ByteArrayOutputStream exifData = new ByteArrayOutputStream();
      writeShortLE(exifEntries, exifIfd.size());
      for (Map.Entry<Integer, byte[][]> e : exifIfd.entrySet()) {
        writeEntryLE(exifEntries, e.getKey(), e.getValue()[0][0] & 0xff, readIntLE(e.getValue()[1]), e.getValue()[2], exifDataStart, exifData);
      }
      writeIntLE(exifEntries, 0);
      tiff.write(exifEntries.toByteArray());
      tiff.write(exifData.toByteArray());
    }
    ByteArrayOutputStream app1 = new ByteArrayOutputStream();
    app1.write(new byte[]{'E', 'x', 'i', 'f', 0, 0});
    app1.write(tiff.toByteArray());
    return app1.toByteArray();
  }

  private static void writeEntryLE(ByteArrayOutputStream entries, int tag, int type, int count, byte[] raw, int dataBase, ByteArrayOutputStream data) throws IOException {
    writeShortLE(entries, tag);
    writeShortLE(entries, type);
    writeIntLE(entries, count);
    if (raw.length <= 4) {
      entries.write(raw);
      for (int i = raw.length; i < 4; i++) entries.write(0);
    } else {
      writeIntLE(entries, dataBase + data.size());
      data.write(raw);
    }
  }
  private static void writeShortLE(ByteArrayOutputStream out, int v) { out.write(v & 0xff); out.write((v >> 8) & 0xff); }
  private static void writeIntLE(ByteArrayOutputStream out, int v) {
    out.write(v & 0xff); out.write((v >> 8) & 0xff); out.write((v >> 16) & 0xff); out.write((v >> 24) & 0xff);
  }
  private static int readIntLE(byte[] b) { return (b[0] & 0xff) | ((b[1] & 0xff) << 8) | ((b[2] & 0xff) << 16) | ((b[3] & 0xff) << 24); }

  public boolean hasThumbnail() { return thumbnail != null; }
  public byte[] getThumbnail() { return isThumbnailCompressed() ? thumbnail : null; }
  public byte[] getThumbnailBytes() { return thumbnail; }
  public Bitmap getThumbnailBitmap() { return thumbnail == null ? null : BitmapFactory.decodeByteArray(thumbnail, 0, thumbnail.length); }
  public boolean isThumbnailCompressed() { return thumbnail != null; }
  public long[] getThumbnailRange() { return thumbnail == null ? null : new long[]{thumbnailAt, thumbnail.length}; }
  public static boolean isSupportedMimeType(String type) {
    if (type == null) throw new NullPointerException("mimeType shouldn't be null");
    return Arrays.asList("image/jpeg", "image/x-adobe-dng", "image/x-canon-cr2", "image/x-nikon-nef", "image/x-nikon-nrw", "image/x-sony-arw",
        "image/x-panasonic-rw2", "image/x-olympus-orf", "image/x-pentax-pef", "image/x-samsung-srw", "image/x-fuji-raf", "image/heic", "image/heif",
        "image/png", "image/webp").contains(type.toLowerCase(Locale.ROOT));
  }

  private static double degrees(String value, String ref) {
    String[] part = value.split(",");
    double d = fraction(part[0].trim()) + fraction(part[1].trim()) / 60 + fraction(part[2].trim()) / 3600;
    return ref.equals("S") || ref.equals("W") ? -d : d;
  }
  public boolean getLatLong(float[] into) {
    String lat = getAttribute(TAG_GPS_LATITUDE), north = getAttribute(TAG_GPS_LATITUDE_REF), lon = getAttribute(TAG_GPS_LONGITUDE), east = getAttribute(TAG_GPS_LONGITUDE_REF);
    if (lat == null || north == null || lon == null || east == null) return false;
    try {
      float a = (float) degrees(lat, north), b = (float) degrees(lon, east);
      into[0] = a;
      into[1] = b;
      return true;
    } catch (NumberFormatException | ArrayIndexOutOfBoundsException wrong) { return false; }
  }
  public double getAltitude(double otherwise) {
    double altitude = getAttributeDouble(TAG_GPS_ALTITUDE, -1);
    int ref = getAttributeInt(TAG_GPS_ALTITUDE_REF, -1);
    return altitude >= 0 && ref >= 0 ? ref == 1 ? -altitude : altitude : otherwise;
  }

  private static long time(String when, String fraction, String offset) {
    if (when == null || !when.matches(".*[1-9].*")) return -1;
    SimpleDateFormat f = new SimpleDateFormat(offset == null ? "yyyy:MM:dd HH:mm:ss" : "yyyy:MM:dd HH:mm:ss XXX", Locale.US);
    f.setTimeZone(TimeZone.getTimeZone("UTC"));
    Date date = f.parse(offset == null ? when : when + " " + offset, new ParsePosition(0));
    if (date == null) return -1;
    long ms = date.getTime();
    if (fraction != null && fraction.matches("[0-9]+")) ms += (long) (Double.parseDouble("0." + fraction) * 1000);
    return ms;
  }
  public long getDateTime() { return time(getAttribute(TAG_DATETIME), getAttribute(TAG_SUBSEC_TIME), getAttribute(TAG_OFFSET_TIME)); }
  public long getDateTimeDigitized() { return time(getAttribute(TAG_DATETIME_DIGITIZED), getAttribute(TAG_SUBSEC_TIME_DIGITIZED), getAttribute(TAG_OFFSET_TIME_DIGITIZED)); }
  public long getDateTimeOriginal() { return time(getAttribute(TAG_DATETIME_ORIGINAL), getAttribute(TAG_SUBSEC_TIME_ORIGINAL), getAttribute(TAG_OFFSET_TIME_ORIGINAL)); }
  public long getGpsDateTime() {
    String day = getAttribute(TAG_GPS_DATESTAMP), hour = getAttribute(TAG_GPS_TIMESTAMP);
    return day == null || hour == null ? -1 : time(day + " " + hour, null, null);
  }
}
