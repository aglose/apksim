package dev.apksim;

import android.media.CamcorderProfile;
import android.media.EncoderProfiles;
import android.media.MediaRecorder;
import dev.apksim.camera.FakeCamera;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowCamcorderProfile;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/** Both profile APIs describe the streams which --camera fake actually offers. */
@Implements(CamcorderProfile.class)
public class ShadowSimCamcorderProfile extends ShadowCamcorderProfile {
  @Implementation protected static CamcorderProfile get(int quality) { return get(0, quality); }
  @Implementation protected static boolean hasProfile(int quality) { return hasProfile(0, quality); }
  @Implementation protected static boolean hasProfile(int id, int quality) { return get(id, quality) != null; }

  @Implementation
  protected static CamcorderProfile get(int id, int quality) {
    CamcorderProfile registered = ShadowCamcorderProfile.get(id, quality);
    if (registered != null) return registered;
    if (!Cameras.fake() || id < 0 || id > 1) return null;
    int[] best = null;
    for (int[] s : FakeCamera.sizes()) {
      int w = s[0], h = s[1];
      if ((w | h) % 2 != 0 || w > 1920 || h > 1080) continue;
      boolean take =
          quality == CamcorderProfile.QUALITY_HIGH && (best == null || w * h > best[0] * best[1])
          || quality == CamcorderProfile.QUALITY_LOW && (best == null || w * h < best[0] * best[1])
          || quality == CamcorderProfile.QUALITY_1080P && (w == 1920 && h == 1080)
          || quality == CamcorderProfile.QUALITY_720P && (w == 1280 && h == 720)
          || quality == CamcorderProfile.QUALITY_480P && ((w == 720 || w == 640) && h == 480)
          || quality == CamcorderProfile.QUALITY_VGA && (w == 640 && h == 480)
          || quality == CamcorderProfile.QUALITY_QVGA && (w == 320 && h == 240);
      if (take) best = s;
    }
    if (best == null) return null;
    return createProfile(30, quality, MediaRecorder.OutputFormat.MPEG_4, MediaRecorder.VideoEncoder.H264,
        Math.max(256000, best[0] * best[1] * 5), 30, best[0], best[1],
        MediaRecorder.AudioEncoder.AAC, 128000, 48000, 2);
  }

  private static ClassParameter<Integer> num(int n) { return ClassParameter.from(int.class, n); }

  @Implementation
  protected static EncoderProfiles getAll(String id, int quality) {
    int camera;
    try { camera = Integer.parseInt(id); } catch (NumberFormatException e) { return null; }
    CamcorderProfile p = get(camera, quality);
    if (p == null) return null;
    var video = ReflectionHelpers.callConstructor(EncoderProfiles.VideoProfile.class, num(p.videoCodec),
        num(p.videoFrameWidth), num(p.videoFrameHeight), num(p.videoFrameRate), num(p.videoBitRate), num(-1));
    var audio = ReflectionHelpers.callConstructor(EncoderProfiles.AudioProfile.class, num(p.audioCodec),
        num(p.audioChannels), num(p.audioSampleRate), num(p.audioBitRate), num(-1));
    return ReflectionHelpers.callConstructor(EncoderProfiles.class, num(p.duration), num(p.fileFormat),
        ClassParameter.from(EncoderProfiles.VideoProfile[].class, new EncoderProfiles.VideoProfile[]{video}),
        ClassParameter.from(EncoderProfiles.AudioProfile[].class, new EncoderProfiles.AudioProfile[]{audio}));
  }
}
