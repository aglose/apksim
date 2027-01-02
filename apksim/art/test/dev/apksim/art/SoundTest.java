package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.List;

/** AudioManager's volumes, devices and focus. */
public final class SoundTest {
  private static final String LISTENER = "Landroid/media/AudioManager$OnAudioFocusChangeListener;";

  private static void expect(Object expected, Object actual) {
    if (!expected.equals(actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj target(String type, String key, List<Object> seen) {
    Obj made = new Obj(type);
    made.data = new Dynamic.Target() {
      public boolean matches(String k) { return k.startsWith(key + "("); }
      public Object call(Vm vm, String k, Object[] words) { seen.add(words[1]); return null; }
    };
    return made;
  }

  private static void ports(Vm vm, Object audio) {
    String devices = "(I)[" + Sound.DEVICE;
    Object[] outputs = (Object[]) vm.call(audio, "getDevices", devices, 2);
    expect(2, outputs.length);
    Object speaker = outputs[0], earpiece = outputs[1];
    expect(2, vm.call(speaker, "getType", "()I"));
    expect(1, vm.call(earpiece, "getType", "()I"));
    expect(12, vm.call(speaker, "getSpeakerLayoutChannelMask", "()I"));
    expect(0, vm.call(earpiece, "getSpeakerLayoutChannelMask", "()I"));
    for (Object device : outputs) {
      for (String getter : List.of("getSampleRates", "getChannelCounts", "getChannelMasks", "getEncodings"))
        expect(0, ((int[]) vm.call(device, getter, "()[I")).length);
      expect(List.of(), vm.call(device, "getAudioProfiles", "()Ljava/util/List;"));
    }
    expect("48000", vm.call(audio, "getProperty", "(Ljava/lang/String;)Ljava/lang/String;", "android.media.property.OUTPUT_SAMPLE_RATE"));
    expect(48000, vm.callStatic(Sound.TRACK, "getNativeOutputSampleRate", "(I)I", 3));
    Object mic = ((Object[]) vm.call(audio, "getDevices", devices, 1))[0];
    expect(0, vm.call(audio, "setCommunicationDevice", "(" + Sound.DEVICE + ")Z", mic));
    var profiles = (List<?>) vm.call(mic, "getAudioProfiles", "()Ljava/util/List;");
    int[] formats = (int[]) vm.call(mic, "getEncodings", "()[I");
    expect(2, profiles.size());
    expect(formats.length, profiles.size());
    for (int i = 0; i < formats.length; i++) {
      Object profile = profiles.get(i);
      expect(formats[i], vm.call(profile, "getFormat", "()I"));
      for (String getter : List.of("getSampleRates", "getChannelMasks", "getChannelIndexMasks")) {
        int[] values = (int[]) vm.call(profile, getter, "()[I");
        int[] expected = (int[]) vm.call(mic, getter, "()[I");
        expect(true, Arrays.equals(expected, values));
        Arrays.fill(values, -1);
        expect(true, Arrays.equals(expected, (int[]) vm.call(profile, getter, "()[I")));
      }
    }

    var seen = new java.util.ArrayList<Object>();
    String listener = "Landroid/media/AudioManager$OnCommunicationDeviceChangedListener;";
    Obj changed = target(listener, "onCommunicationDeviceChanged", seen);
    vm.call(audio, "addOnCommunicationDeviceChangedListener", "(Ljava/util/concurrent/Executor;" + listener + ")V",
        vm.framework.loopers.mainExecutor(), changed);
    String attributes = "Landroid/media/AudioAttributes;";
    Object builder = vm.construct("Landroid/media/AudioAttributes$Builder;");
    vm.call(builder, "setUsage", "(I)Landroid/media/AudioAttributes$Builder;", 2);
    Object call = vm.call(builder, "build", "()" + attributes);
    String routes = "(" + attributes + ")Ljava/util/List;";
    expect(List.of(earpiece), vm.call(audio, "getAudioDevicesForAttributes", routes, call));
    vm.call(audio, "setSpeakerphoneOn", "(Z)V", 1);
    expect(1, vm.call(audio, "setCommunicationDevice", "(" + Sound.DEVICE + ")Z", speaker));
    expect(List.of(speaker), vm.call(audio, "getAudioDevicesForAttributes", routes, call));
    vm.call(audio, "clearCommunicationDevice", "()V");
    expect(List.of(), seen);
    vm.framework.tick();
    expect(List.of(speaker, earpiece), seen);
    vm.call(audio, "removeOnCommunicationDeviceChangedListener", "(" + listener + ")V", changed);
    reentrantRoutes(vm, audio, speaker, earpiece, listener);
    vm.framework.profile = dev.apksim.DeviceProfile.find("tablet");
    expect(List.of(speaker), vm.call(audio, "getAvailableCommunicationDevices", "()Ljava/util/List;"));
    expect(speaker, vm.call(audio, "getCommunicationDevice", "()" + Sound.DEVICE));
    expect(0, vm.call(audio, "setCommunicationDevice", "(" + Sound.DEVICE + ")Z", earpiece));
    vm.framework.profile = dev.apksim.DeviceProfile.find("phone");
    Sound host = vm.state(Sound.class, ignored -> null);
    host.outputs(List.of((Obj) earpiece));
    expect(List.of(earpiece), Arrays.asList((Object[]) vm.call(audio, "getDevices", devices, 2)));
    expect(List.of(earpiece), vm.call(audio, "getAvailableCommunicationDevices", "()Ljava/util/List;"));
    host.outputs(List.of());
    expect(0, ((Object[]) vm.call(audio, "getDevices", devices, 2)).length);
    expect(List.of(), vm.call(audio, "getAvailableCommunicationDevices", "()Ljava/util/List;"));
    expect(List.of(), vm.call(audio, "getAudioDevicesForAttributes", routes, call));
    expect(0, vm.call(audio, "setCommunicationDevice", "(" + Sound.DEVICE + ")Z", speaker));
    host.outputs(null);
    expect(2, ((Object[]) vm.call(audio, "getDevices", devices, 2)).length);
  }

  private static void reentrantRoutes(Vm vm, Object audio, Object speaker, Object earpiece, String listener) {
    Obj direct = new Obj("Ljava/util/concurrent/Executor;");
    direct.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("execute(Ljava/lang/Runnable;)V"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(false, Thread.holdsLock(guest.state(Sound.class, ignored -> null)));
        return guest.call(words[1], "run", "()V");
      }
    };
    var seen = new java.util.ArrayList<Object>();
    var failure = new IllegalStateException("listener failed");
    Obj first = new Obj(listener), second = target(listener, "onCommunicationDeviceChanged", seen);
    first.data = new Dynamic.Target() {
      private boolean fail;
      public boolean matches(String key) { return key.equals("onCommunicationDeviceChanged(" + Sound.DEVICE + ")V"); }
      public Object call(Vm guest, String key, Object[] words) {
        if (words[1] == speaker) {
          guest.call(audio, "clearCommunicationDevice", "()V");
          if (fail) throw new Vm.Thrown(failure);
          fail = true;
        }
        return null;
      }
    };
    String add = "(Ljava/util/concurrent/Executor;" + listener + ")V";
    vm.call(audio, "addOnCommunicationDeviceChangedListener", add, direct, first);
    vm.call(audio, "addOnCommunicationDeviceChangedListener", add, direct, second);
    vm.call(audio, "setSpeakerphoneOn", "(Z)V", 1);
    expect(List.of(speaker, earpiece), seen);
    expect(earpiece, vm.call(audio, "getCommunicationDevice", "()" + Sound.DEVICE));
    seen.clear();
    try {
      vm.call(audio, "setSpeakerphoneOn", "(Z)V", 1);
      throw new AssertionError("lost the inline listener's exception");
    } catch (Vm.Thrown e) {
      expect(failure, e.value);
    }
    expect(List.of(speaker, earpiece), seen);
    vm.call(audio, "removeOnCommunicationDeviceChangedListener", "(" + listener + ")V", first);
    vm.call(audio, "setSpeakerphoneOn", "(Z)V", 1);
    vm.call(audio, "clearCommunicationDevice", "()V");
    expect(List.of(speaker, earpiece, speaker, earpiece), seen);
    vm.call(audio, "removeOnCommunicationDeviceChangedListener", "(" + listener + ")V", second);
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Object audio = vm.framework.context.instance(Sound.MANAGER);
    ports(vm, audio);
    for (int stream : new int[]{0, 3, 4}) {
      vm.call(audio, "setStreamVolume", "(III)V", stream, 0, 0);
      vm.call(audio, "adjustStreamVolume", "(III)V", stream, -1, 0);
      expect(stream == 3 ? 0 : 1, vm.call(audio, "getStreamVolume", "(I)I", stream));
    }
    vm.call(audio, "setStreamVolume", "(III)V", 3, 99, 0);
    expect(15, vm.call(audio, "getStreamVolume", "(I)I", 3));
    vm.call(audio, "adjustStreamVolume", "(III)V", 3, -100, 0);
    expect(0, vm.call(audio, "getStreamVolume", "(I)I", 3));
    expect(1, vm.call(audio, "isStreamMute", "(I)Z", 3));

    var seen = new java.util.ArrayList<Object>();
    Obj callback = target(Sound.CALLBACK, "onAudioDevicesAdded", seen);
    String register = "(" + Sound.CALLBACK + "Landroid/os/Handler;)V";
    vm.call(audio, "registerAudioDeviceCallback", register, callback, null);
    vm.call(audio, "registerAudioDeviceCallback", register, callback, null);
    expect(0, seen.size());
    vm.framework.tick();
    expect(3, ((Object[]) seen.remove(0)).length);
    expect(0, seen.size());
    vm.call(audio, "unregisterAudioDeviceCallback", "(" + Sound.CALLBACK + ")V", callback);
    vm.call(audio, "registerAudioDeviceCallback", register, callback, null);
    vm.call(audio, "unregisterAudioDeviceCallback", "(" + Sound.CALLBACK + ")V", callback);
    vm.framework.tick();
    expect(0, seen.size());

    Obj first = target(LISTENER, "onAudioFocusChange", seen), second = target(LISTENER, "onAudioFocusChange", seen);
    String request = "(" + LISTENER + "II)I";
    expect(1, vm.call(audio, "requestAudioFocus", request, first, 3, 1));
    expect(1, vm.call(audio, "requestAudioFocus", request, second, 3, 1));
    expect(List.of(-1), seen); // the first one lost it

    System.out.println("sound checks passed");
  }
}
