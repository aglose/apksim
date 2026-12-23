package dev.apksim.webrtc;

import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.webrtc.EncodedImage;
import org.webrtc.VideoCodecInfo;
import org.webrtc.VideoCodecStatus;
import org.webrtc.VideoEncoder;
import org.webrtc.VideoEncoderFactory;
import org.webrtc.VideoFrame;

/**
 * An H.264 "encoder" for the sending side: libwebrtc has none in software, so each frame it is given becomes the next
 * access unit of a clip encoded beforehand (res/raw/pattern.h264, make-clip.sh), from its start when a key frame is asked for.
 */
final class ClipEncoder implements VideoEncoder {
  static final int WIDTH = 640, HEIGHT = 360, FPS = 15;

  private final List<byte[]> units;
  private Callback callback;
  private int next;

  private ClipEncoder(List<byte[]> units) {
    this.units = units;
  }

  static VideoEncoderFactory factory(byte[] clip) {
    List<byte[]> units = split(clip);
    VideoCodecInfo h264 = new VideoCodecInfo("H264", Map.of("level-asymmetry-allowed", "1", "packetization-mode", "1",
        "profile-level-id", "42e01f"), List.of());
    return new VideoEncoderFactory() {
      @Override
      public VideoEncoder createEncoder(VideoCodecInfo info) {
        return new ClipEncoder(units);
      }

      @Override
      public VideoCodecInfo[] getSupportedCodecs() {
        return new VideoCodecInfo[] {h264};
      }
    };
  }

  /** Access units: the clip has an access unit delimiter before each. */
  private static List<byte[]> split(byte[] all) {
    List<byte[]> units = new ArrayList<>();
    int start = -1;
    for (int i = 0; i <= all.length; i++) {
      boolean end = i == all.length;
      if (!end && !(i + 4 < all.length && all[i] == 0 && all[i + 1] == 0 && all[i + 2] == 0 && all[i + 3] == 1 && (all[i + 4] & 31) == 9)) continue;
      if (start >= 0) units.add(java.util.Arrays.copyOfRange(all, start, i));
      start = i;
    }
    return units;
  }

  @Override
  public VideoCodecStatus initEncode(Settings settings, Callback encodeCallback) {
    callback = encodeCallback;
    next = 0;
    return VideoCodecStatus.OK;
  }

  @Override
  public VideoCodecStatus encode(VideoFrame frame, EncodeInfo info) {
    for (EncodedImage.FrameType t : info.frameTypes) if (t == EncodedImage.FrameType.VideoFrameKey) next = 0;
    byte[] unit = units.get(next);
    boolean key = isKey(unit);
    next = (next + 1) % units.size();
    ByteBuffer data = ByteBuffer.allocateDirect(unit.length);
    data.put(unit).flip();
    EncodedImage image = EncodedImage.builder().setBuffer(data, null).setEncodedWidth(WIDTH).setEncodedHeight(HEIGHT)
        .setCaptureTimeNs(frame.getTimestampNs()).setRotation(frame.getRotation())
        .setFrameType(key ? EncodedImage.FrameType.VideoFrameKey : EncodedImage.FrameType.VideoFrameDelta).createEncodedImage();
    callback.onEncodedFrame(image, new CodecSpecificInfoH264());
    image.release();
    return VideoCodecStatus.OK;
  }

  private static boolean isKey(byte[] unit) {
    for (int i = 0; i + 3 < unit.length; i++) {
      if (unit[i] == 0 && unit[i + 1] == 0 && unit[i + 2] == 1 && (unit[i + 3] & 31) == 5) return true;
    }
    return false;
  }

  @Override
  public VideoCodecStatus release() {
    return VideoCodecStatus.OK;
  }

  @Override
  public VideoCodecStatus setRateAllocation(BitrateAllocation allocation, int framerate) {
    return VideoCodecStatus.OK;
  }

  @Override
  public ScalingSettings getScalingSettings() {
    return ScalingSettings.OFF;
  }

  @Override
  public String getImplementationName() {
    return "clip";
  }
}
