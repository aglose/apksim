package android.media;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** The rate, encoding and channels of a stream of sound. */
public final class AudioFormat implements Parcelable {
  public static final int CHANNEL_ACN_HORIZONTAL = 512, CHANNEL_ACN_ORDER_0 = 1, CHANNEL_ACN_ORDER_0_HRZ = 513,
      CHANNEL_ACN_ORDER_1 = 4, CHANNEL_ACN_ORDER_10 = 121, CHANNEL_ACN_ORDER_10_HRZ = 533, CHANNEL_ACN_ORDER_11 = 144,
      CHANNEL_ACN_ORDER_11_HRZ = 535, CHANNEL_ACN_ORDER_12 = 169, CHANNEL_ACN_ORDER_12_HRZ = 537,
      CHANNEL_ACN_ORDER_13 = 196, CHANNEL_ACN_ORDER_13_HRZ = 539, CHANNEL_ACN_ORDER_14 = 225,
      CHANNEL_ACN_ORDER_14_HRZ = 541, CHANNEL_ACN_ORDER_1_HRZ = 515, CHANNEL_ACN_ORDER_2 = 9,
      CHANNEL_ACN_ORDER_2_HRZ = 517, CHANNEL_ACN_ORDER_3 = 16, CHANNEL_ACN_ORDER_3_HRZ = 519, CHANNEL_ACN_ORDER_4 = 25,
      CHANNEL_ACN_ORDER_4_HRZ = 521, CHANNEL_ACN_ORDER_5 = 36, CHANNEL_ACN_ORDER_5_HRZ = 523, CHANNEL_ACN_ORDER_6 = 49,
      CHANNEL_ACN_ORDER_6_HRZ = 525, CHANNEL_ACN_ORDER_7 = 64, CHANNEL_ACN_ORDER_7_HRZ = 527, CHANNEL_ACN_ORDER_8 = 81,
      CHANNEL_ACN_ORDER_8_HRZ = 529, CHANNEL_ACN_ORDER_9 = 100, CHANNEL_ACN_ORDER_9_HRZ = 531,
      CHANNEL_CONFIGURATION_DEFAULT = 1, CHANNEL_CONFIGURATION_INVALID = 0, CHANNEL_CONFIGURATION_MONO = 2,
      CHANNEL_CONFIGURATION_STEREO = 3, CHANNEL_INVALID = 0, CHANNEL_IN_BACK = 32, CHANNEL_IN_BACK_PROCESSED = 512,
      CHANNEL_IN_DEFAULT = 1, CHANNEL_IN_FRONT = 16, CHANNEL_IN_FRONT_PROCESSED = 256, CHANNEL_IN_LEFT = 4,
      CHANNEL_IN_LEFT_PROCESSED = 64, CHANNEL_IN_MONO = 16, CHANNEL_IN_PRESSURE = 1024, CHANNEL_IN_RIGHT = 8,
      CHANNEL_IN_RIGHT_PROCESSED = 128, CHANNEL_IN_STEREO = 12, CHANNEL_IN_VOICE_DNLINK = 32768,
      CHANNEL_IN_VOICE_UPLINK = 16384, CHANNEL_IN_X_AXIS = 2048, CHANNEL_IN_Y_AXIS = 4096, CHANNEL_IN_Z_AXIS = 8192,
      CHANNEL_OUT_13POINT0 = 30136348, CHANNEL_OUT_5POINT1 = 252, CHANNEL_OUT_5POINT1POINT2 = 3145980,
      CHANNEL_OUT_5POINT1POINT4 = 737532, CHANNEL_OUT_6POINT1 = 1276, CHANNEL_OUT_7POINT1 = 1020,
      CHANNEL_OUT_7POINT1POINT2 = 3152124, CHANNEL_OUT_7POINT1POINT4 = 743676, CHANNEL_OUT_7POINT1_SURROUND = 6396,
      CHANNEL_OUT_9POINT1POINT4 = 202070268, CHANNEL_OUT_9POINT1POINT6 = 205215996, CHANNEL_OUT_BACK_CENTER = 1024,
      CHANNEL_OUT_BACK_LEFT = 64, CHANNEL_OUT_BACK_RIGHT = 128, CHANNEL_OUT_BOTTOM_FRONT_CENTER = 8388608,
      CHANNEL_OUT_BOTTOM_FRONT_LEFT = 4194304, CHANNEL_OUT_BOTTOM_FRONT_RIGHT = 16777216, CHANNEL_OUT_DEFAULT = 1,
      CHANNEL_OUT_FRONT_CENTER = 16, CHANNEL_OUT_FRONT_LEFT = 4, CHANNEL_OUT_FRONT_LEFT_OF_CENTER = 256,
      CHANNEL_OUT_FRONT_RIGHT = 8, CHANNEL_OUT_FRONT_RIGHT_OF_CENTER = 512, CHANNEL_OUT_FRONT_WIDE_LEFT = 67108864,
      CHANNEL_OUT_FRONT_WIDE_RIGHT = 134217728, CHANNEL_OUT_LOW_FREQUENCY = 32, CHANNEL_OUT_LOW_FREQUENCY_2 = 33554432,
      CHANNEL_OUT_MONO = 4, CHANNEL_OUT_QUAD = 204, CHANNEL_OUT_SIDE_LEFT = 2048, CHANNEL_OUT_SIDE_RIGHT = 4096,
      CHANNEL_OUT_STEREO = 12, CHANNEL_OUT_SURROUND = 1052, CHANNEL_OUT_TOP_BACK_CENTER = 262144,
      CHANNEL_OUT_TOP_BACK_LEFT = 131072, CHANNEL_OUT_TOP_BACK_RIGHT = 524288, CHANNEL_OUT_TOP_CENTER = 8192,
      CHANNEL_OUT_TOP_FRONT_CENTER = 32768, CHANNEL_OUT_TOP_FRONT_LEFT = 16384, CHANNEL_OUT_TOP_FRONT_RIGHT = 65536,
      CHANNEL_OUT_TOP_SIDE_LEFT = 1048576, CHANNEL_OUT_TOP_SIDE_RIGHT = 2097152, ENCODING_AAC_ELD = 15,
      ENCODING_AAC_HE_V1 = 11, ENCODING_AAC_HE_V2 = 12, ENCODING_AAC_LC = 10, ENCODING_AAC_XHE = 16, ENCODING_AC3 = 5,
      ENCODING_AC4 = 17, ENCODING_DEFAULT = 1, ENCODING_DOLBY_MAT = 19, ENCODING_DOLBY_TRUEHD = 14, ENCODING_DRA = 28,
      ENCODING_DSD = 31, ENCODING_DTS = 7, ENCODING_DTS_HD = 8, ENCODING_DTS_HD_MA = 29, ENCODING_DTS_UHD = 27,
      ENCODING_DTS_UHD_P1 = 27, ENCODING_DTS_UHD_P2 = 30, ENCODING_E_AC3 = 6, ENCODING_E_AC3_JOC = 18,
      ENCODING_IAMF_BASE_ENHANCED_PROFILE_AAC = 42, ENCODING_IAMF_BASE_ENHANCED_PROFILE_FLAC = 43,
      ENCODING_IAMF_BASE_ENHANCED_PROFILE_OPUS = 41, ENCODING_IAMF_BASE_ENHANCED_PROFILE_PCM = 44,
      ENCODING_IAMF_BASE_PROFILE_AAC = 38, ENCODING_IAMF_BASE_PROFILE_FLAC = 39, ENCODING_IAMF_BASE_PROFILE_OPUS = 37,
      ENCODING_IAMF_BASE_PROFILE_PCM = 40, ENCODING_IAMF_SIMPLE_PROFILE_AAC = 34,
      ENCODING_IAMF_SIMPLE_PROFILE_FLAC = 35, ENCODING_IAMF_SIMPLE_PROFILE_OPUS = 33,
      ENCODING_IAMF_SIMPLE_PROFILE_PCM = 36, ENCODING_IEC61937 = 13, ENCODING_INVALID = 0, ENCODING_MP3 = 9,
      ENCODING_MPEGH_BL_L3 = 23, ENCODING_MPEGH_BL_L4 = 24, ENCODING_MPEGH_LC_L3 = 25, ENCODING_MPEGH_LC_L4 = 26,
      ENCODING_OPUS = 20, ENCODING_PCM_16BIT = 2, ENCODING_PCM_24BIT_PACKED = 21, ENCODING_PCM_32BIT = 22,
      ENCODING_PCM_8BIT = 3, ENCODING_PCM_FLOAT = 4, SAMPLE_RATE_UNSPECIFIED = 0;
  private static final int HAS_ENCODING = 1, HAS_RATE = 2, HAS_MASK = 4, HAS_INDEX = 8;
  private final int set, encoding, rate, mask, index;

  private AudioFormat(int set, int encoding, int rate, int mask, int index) { this.set = set; this.encoding = encoding; this.rate = rate; this.mask = mask; this.index = index; }
  AudioFormat(int encoding, int rate, int mask) { this(HAS_ENCODING | HAS_RATE | HAS_MASK, encoding, rate, mask, 0); }

  /** Bytes of one sample, or 0 for an encoding that is not made of samples. */
  static int bytes(int encoding) {
    switch (encoding) {
      case ENCODING_PCM_8BIT: return 1;
      case ENCODING_PCM_16BIT: case ENCODING_DEFAULT: return 2;
      case ENCODING_PCM_24BIT_PACKED: return 3;
      case ENCODING_PCM_FLOAT: case ENCODING_PCM_32BIT: return 4;
      default: return 0;
    }
  }
  public int getEncoding() { return encoding; }
  public int getSampleRate() { return rate; }
  public int getChannelMask() { return mask; }
  public int getChannelIndexMask() { return index; }
  public int getChannelAcnMask() { return 0; }
  public int getChannelCount() { int byIndex = Integer.bitCount(index), byMask = Integer.bitCount(mask); return byMask == 0 ? byIndex : byMask; }
  public int getFrameSizeInBytes() { return bytes(encoding) == 0 ? 1 : bytes(encoding) * getChannelCount(); }

  @Override public boolean equals(Object o) { return o instanceof AudioFormat f && set == f.set && encoding == f.encoding && rate == f.rate && mask == f.mask && index == f.index; }
  @Override public int hashCode() { return Objects.hash(set, rate, encoding, mask, index); }
  @Override public String toString() { return "AudioFormat: props=" + set + " enc=" + encoding + " chan=0x" + Integer.toHexString(mask).toUpperCase() + " chan_index=0x" + Integer.toHexString(index).toUpperCase() + " rate=" + rate; }

  public static final Parcelable.Creator<AudioFormat> CREATOR = new Parcelable.Creator<>() {
    @Override public AudioFormat createFromParcel(Parcel in) { return new AudioFormat(in.readInt(), in.readInt(), in.readInt(), in.readInt(), in.readInt()); }
    @Override public AudioFormat[] newArray(int size) { return new AudioFormat[size]; }
  };
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel dest, int flags) { dest.writeInt(set); dest.writeInt(encoding); dest.writeInt(rate); dest.writeInt(mask); dest.writeInt(index); }

  public static class Builder {
    private int set, encoding, rate, mask, index;
    public Builder() {}
    public Builder(AudioFormat af) { set = af.set; encoding = af.encoding; rate = af.rate; mask = af.mask; index = af.index; }
    public AudioFormat build() { return new AudioFormat(set, encoding, rate, mask, index); }
    public Builder setEncoding(int encoding) throws IllegalArgumentException {
      if (encoding < 0 || encoding > 0x7fffffff) throw new IllegalArgumentException("Invalid encoding " + encoding);
      this.encoding = encoding == ENCODING_DEFAULT ? ENCODING_PCM_16BIT : encoding;
      set |= HAS_ENCODING;
      return this;
    }
    public Builder setChannelMask(int channelMask) {
      if (channelMask == 0) throw new IllegalArgumentException("Invalid zero channel mask");
      if (index != 0 && Integer.bitCount(index) != Integer.bitCount(channelMask)) throw new IllegalArgumentException("Mismatched channel count for mask " + Integer.toHexString(channelMask).toUpperCase());
      mask = channelMask;
      set |= HAS_MASK;
      return this;
    }
    public Builder setChannelIndexMask(int channelIndexMask) {
      if (channelIndexMask == 0) throw new IllegalArgumentException("Invalid zero channel index mask");
      if (mask != 0 && Integer.bitCount(channelIndexMask) != Integer.bitCount(mask)) throw new IllegalArgumentException("Mismatched channel count for index mask " + Integer.toHexString(channelIndexMask).toUpperCase());
      index = channelIndexMask;
      set |= HAS_INDEX;
      return this;
    }
    public Builder setSampleRate(int sampleRate) throws IllegalArgumentException {
      if (sampleRate != 0 && (sampleRate < 4000 || sampleRate > 768000)) throw new IllegalArgumentException("Invalid sample rate " + sampleRate);
      rate = sampleRate;
      set |= HAS_RATE;
      return this;
    }
  }
}
