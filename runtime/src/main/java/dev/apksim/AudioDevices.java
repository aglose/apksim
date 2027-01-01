package dev.apksim;

import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * The audio outputs the simulated device has, as AudioManager lists them: a built-in speaker, and on a phone an
 * earpiece, the one a call uses until the app asks for the speaker. An input only with `--mic` ({@link Microphone}):
 * without it android.hardware.microphone is false, and listing one would be a promise broken. Like a device's built-in ports
 * they have no address, no profiles of their own (empty sample rates and encodings: any), and the device's model as
 * their product name. Made at the first call that asks.
 */
final class AudioDevices {
  private AudioDevices() {}

  /** What SimAudio's CoreAudio output runs at, and the frames it asks for at a time (its default I/O buffer). */
  static final int SAMPLE_RATE = 48000;
  static final int FRAMES_PER_BUFFER = 512;
  /** AudioSystem's, which is hidden. */
  private static final int DEVICE_IN_BUILTIN_MIC = 0x80000004;

  private static AudioDeviceInfo earpiece;
  private static AudioDeviceInfo speaker;
  private static AudioDeviceInfo microphone;

  static synchronized AudioDeviceInfo speaker() {
    if (speaker == null) speaker = make(2, AudioManager.DEVICE_OUT_SPEAKER, AudioFormat.CHANNEL_OUT_STEREO, "", "");
    return speaker;
  }

  private static synchronized AudioDeviceInfo earpiece() {
    if (earpiece == null) earpiece = make(1, AudioManager.DEVICE_OUT_EARPIECE, AudioFormat.CHANNEL_INVALID, "", "");
    return earpiece;
  }

  static synchronized AudioDeviceInfo microphone() {
    if (microphone == null) microphone = make(3, DEVICE_IN_BUILTIN_MIC, AudioFormat.CHANNEL_INVALID, "", "");
    return microphone;
  }

  /** The device's own outputs now (`device` may have switched it): also what a call can be sent to. */
  static List<AudioDeviceInfo> outputs() {
    List<AudioDeviceInfo> out = new ArrayList<>();
    out.add(speaker());
    if (hasEarpiece()) out.add(earpiece());
    return out;
  }

  /** Where a call goes while the app asked for nothing. */
  static AudioDeviceInfo forCall() {
    return hasEarpiece() ? earpiece() : speaker();
  }

  private static boolean hasEarpiece() {
    String kind = Device.peek().kind();
    return kind.equals("phone") || kind.equals("foldable");
  }

  /** A Bluetooth device's output, with its name and address (ClassicBluetooth). */
  static AudioDeviceInfo make(int id, int type, String name, String address) {
    return make(id, type, AudioFormat.CHANNEL_INVALID, name, address);
  }

  private static AudioDeviceInfo make(int id, int type, int speakerLayout, String name, String address) {
    Class<?> handleClass = named("android.media.AudioHandle");
    Object handle = ReflectionHelpers.callConstructor(handleClass, ClassParameter.from(int.class, id));
    Class<?> portClass = named("android.media.AudioDevicePort");
    @SuppressWarnings({"unchecked", "rawtypes"})
    Object port = ReflectionHelpers.callConstructor((Class) portClass,
        new ClassParameter(handleClass, handle),
        ClassParameter.from(String.class, name),
        ClassParameter.from(List.class, new ArrayList<>()),
        new ClassParameter(named("[Landroid.media.AudioGain;"), null),
        ClassParameter.from(int.class, type),
        ClassParameter.from(String.class, address),
        ClassParameter.from(int.class, speakerLayout),
        ClassParameter.from(int[].class, null),
        ClassParameter.from(int[].class, null),
        ClassParameter.from(List.class, new ArrayList<>()));
    return ReflectionHelpers.callConstructor(AudioDeviceInfo.class, new ClassParameter(portClass, port));
  }

  private static Class<?> named(String name) {
    try {
      return Class.forName(name, false, AudioManager.class.getClassLoader());
    } catch (ClassNotFoundException e) {
      throw new IllegalStateException(e);
    }
  }
}
