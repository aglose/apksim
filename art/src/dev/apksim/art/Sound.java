package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;

/** AudioManager of a phone with its speaker, earpiece and microphone, and the Bluetooth headphones that are connected. */
final class Sound {
  static final String MANAGER = "Landroid/media/AudioManager;", DEVICE = "Landroid/media/AudioDeviceInfo;", CALLBACK = "Landroid/media/AudioDeviceCallback;";
  private static final String FOCUS = "Landroid/media/AudioManager$OnAudioFocusChangeListener;", REQUEST = "Landroid/media/AudioFocusRequest;";
  static final String TRACK = "Landroid/media/AudioTrack;", PROFILE = "Landroid/media/AudioProfile;";
  static final String ROUTER = "Landroid/media/MediaRouter;", ROUTER2 = "Landroid/media/MediaRouter2;";
  private static final int SAMPLE_RATE = 48000;
  static final String BUILDER = "Landroid/media/AudioFocusRequest$Builder;";
  // Highest volume of each stream: voice call, system, ring, music, alarm, notification, Bluetooth, enforced, DTMF, TTS, accessibility.
  private static final int[] HIGHEST = {5, 7, 7, 15, 7, 7, 15, 7, 15, 15, 15};

  private record Device(int id, int type, boolean sink, String name, String address) {} // no name: the phone's own
  private record InputProfile(int format) implements Vm.Data {}
  /** An AudioDeviceCallback, with the handler it is called on. */
  private static final class Registered {
    final Object handler;
    Registered(Object handler) { this.handler = handler; }
  }
  private record Listener(Object callback, Object executor) {}

  private final int[] volume = {4, 5, 5, 5, 6, 5, 7, 5, 11, 5, 5};
  private final boolean[] muted = new boolean[HIGHEST.length];
  private final Obj speakerPort, earpiece, microphone;
  // A host-provided route snapshot takes precedence over the profile, including no outputs.
  private volatile List<Obj> outputSnapshot;
  void outputs(List<Obj> ports) { outputSnapshot = ports == null ? null : List.copyOf(ports); }
  private final Map<Integer, Obj> bluetooth = new java.util.HashMap<>(); // the guest's object for each of ClassicDevices' outputs
  private Obj headset; // what a call was sent to
  private final Map<Object, Registered> callbacks = new IdentityHashMap<>();
  private final List<Listener> listeners = new ArrayList<>();
  private final ArrayDeque<Runnable> routeChanges = new ArrayDeque<>();
  private boolean drainingRoutes;
  private volatile boolean mediaRouter, mediaRouter2;
  private int capture = 1, ringer = 2, mode, sessions = 16;
  private boolean speaker, micMuted;
  private Obj focus, handler;

  private Sound(Vm vm) {
    speakerPort = port(vm, 2, 2, true);
    earpiece = port(vm, 1, 1, true);
    microphone = port(vm, 3, 15, false);
  }

  static Sound of(Vm vm) { return vm.state(Sound.class, Sound::new); }

  private static Obj port(Vm vm, int id, int type, boolean sink) { return port(vm, new Device(id, type, sink, null, null)); }

  private static Obj port(Vm vm, Device device) {
    Obj peer = vm.allocate(DEVICE);
    peer.data = device;
    return peer;
  }

  private synchronized Obj port(Vm vm, dev.apksim.ClassicDevices.Output o) {
    return bluetooth.computeIfAbsent(o.id(), id -> port(vm, new Device(id, o.profile() == dev.apksim.ClassicDevices.A2DP ? 8 : 7, true, o.name(), o.address())));
  }

  /** The Bluetooth outputs there are for calls, and with MEDIA those for media. */
  private List<Obj> bluetooth(Vm vm, boolean media) {
    if (outputSnapshot != null) return List.of();
    List<Obj> found = new ArrayList<>();
    for (var o : Bluetooth.classic(vm).devices.outputs(media)) found.add(port(vm, o));
    return found;
  }

  private static List<Obj> with(List<Obj> own, List<Obj> more) {
    if (more.isEmpty()) return own;
    List<Obj> all = new ArrayList<>(own);
    all.addAll(more);
    return all;
  }

  private dev.apksim.ClassicDevices.Output media(Vm vm) {
    return outputSnapshot == null ? Bluetooth.classic(vm).devices.media() : null;
  }

  /** Initial Bluetooth route for MediaRouter, and marks it used so later route changes reach it. */
  String routerBluetooth(Vm vm) {
    mediaRouter = true;
    var o = media(vm);
    return o == null ? null : o.name();
  }

  /** Initial Bluetooth route (address, name) for MediaRouter2, and marks it used so later changes reach it. */
  String[] router2Bluetooth(Vm vm) {
    mediaRouter2 = true;
    var o = media(vm);
    return o == null ? null : new String[]{o.address(), o.name()};
  }

  /** Media plays on another Bluetooth device, or back on the speaker: update MediaRouter and MediaRouter2 on the main thread. */
  void routed(Vm vm) {
    boolean tell1 = mediaRouter, tell2 = mediaRouter2;
    if (!tell1 && !tell2) return;
    var o = media(vm);
    String address = o == null ? null : o.address();
    String name = o == null ? null : o.name();
    vm.framework.loopers.postMain(() -> {
      if (tell1) vm.callStatic(ROUTER, "updateBluetooth", "(Ljava/lang/String;)V", (Object) name);
      if (tell2) vm.callStatic(ROUTER2, "updateBluetooth", "(Ljava/lang/String;Ljava/lang/String;)V", address, name);
    });
  }

  /** At a test's end: no Bluetooth output is left. */
  void forget(Vm vm) {
    synchronized (this) {
      bluetooth.clear();
      headset = null;
    }
    routed(vm);
  }

  /** A Bluetooth output came or went, by now: the callbacks hear of it, and a call no longer goes to one that went. */
  void changed(Vm vm, dev.apksim.ClassicDevices.Output o, boolean added) {
    Obj port = port(vm, o);
    boolean used;
    synchronized (this) {
      used = !added && headset == port;
      if (!added) bluetooth.remove(o.id());
    }
    if (used) route(vm, false, null);
    Object one = Interpreter.newArray(vm, "[" + DEVICE, 1);
    Interpreter.arrayPut(vm, one, 0, port);
    Map<Object, Registered> told;
    synchronized (this) { told = new IdentityHashMap<>(callbacks); }
    told.forEach((callback, r) -> Tasks.post(vm, r.handler, () -> {
      synchronized (this) { if (callbacks.get(callback) != r) return; }
      vm.call(callback, added ? "onAudioDevicesAdded" : "onAudioDevicesRemoved", "([" + DEVICE + ")V", one);
    }));
  }

  private static boolean hasEarpiece(Vm vm) {
    String kind = vm.framework.profile.kind();
    return kind.equals("phone") || kind.equals("foldable");
  }

  private List<Obj> outputs(Vm vm) {
    List<Obj> snapshot = outputSnapshot;
    if (snapshot != null) return snapshot;
    return hasEarpiece(vm) ? List.of(speakerPort, earpiece) : List.of(speakerPort);
  }

  private Object devices(Vm vm, int flags) {
    List<Obj> found = new ArrayList<>();
    if ((flags & 2) != 0) found.addAll(with(outputs(vm), bluetooth(vm, true)));
    if ((flags & 1) != 0) found.add(microphone);
    Object array = Interpreter.newArray(vm, "[" + DEVICE, found.size());
    for (int i = 0; i < found.size(); i++) Interpreter.arrayPut(vm, array, i, found.get(i));
    return array;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(BUILDER)) {
      if (a.length != 2 || !method.startsWith("setOnAudioFocusChangeListener(")) return Platform.MISSING;
      if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException(a[0] == null ? "Illegal null focus listener" : "Illegal null handler"));
      Beans.set(self, "onAudioFocusChangeListener", a[0]);
      Beans.set(self, "handler", a[1]);
      return self;
    }
    if (owner.equals(TRACK)) return method.equals("getNativeOutputSampleRate(I)I") ? SAMPLE_RATE : Platform.MISSING;
    if (owner.equals(PROFILE) && self != null && self.data instanceof InputProfile p) {
      return switch (method) {
        case "getFormat()I" -> p.format;
        case "getSampleRates()[I" -> new int[]{SAMPLE_RATE};
        case "getChannelMasks()[I" -> new int[]{16}; // CHANNEL_IN_MONO
        case "getChannelIndexMasks()[I" -> new int[0];
        case "getEncapsulationType()I", "describeContents()I" -> 0;
        case "equals(Ljava/lang/Object;)Z" -> self.equals(a[0]) ? 1 : 0;
        case "hashCode()I" -> self.hashCode();
        default -> Platform.MISSING;
      };
    }
    if (owner.equals(DEVICE)) return device(vm, method, (Device) self.data);
    if (owner.equals(CALLBACK)) return method.equals("<init>()V") || method.startsWith("onAudioDevices") ? null : Platform.MISSING; // empty in the base class too
    if (!owner.equals(MANAGER)) return Platform.MISSING;
    Sound sound = vm.state(Sound.class, Sound::new);
    return switch (method) {
      case "setCommunicationDevice(" + DEVICE + ")Z" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("device"));
        boolean away = sound.bluetooth(vm, false).contains(a[0]);
        if (!away && !sound.outputs(vm).contains(a[0])) yield 0;
        sound.route(vm, a[0] == sound.speakerPort, away ? (Obj) a[0] : null);
        yield 1;
      }
      case "setSpeakerphoneOn(Z)V", "clearCommunicationDevice()V" -> {
        boolean loud = a.length != 0 && (int) a[0] != 0;
        sound.route(vm, loud, loud || a.length == 0 ? null : sound.headset); // off ends the speaker's choice only
        yield null;
      }
      default -> sound.manager(vm, method, a);
    };
  }

  private static Object device(Vm vm, String method, Device d) {
    return switch (method) {
      case "getId()I" -> d.id;
      case "getType()I" -> d.type;
      case "isSink()Z" -> d.sink ? 1 : 0;
      case "isSource()Z" -> d.sink ? 0 : 1;
      case "getProductName()Ljava/lang/CharSequence;" -> d.name != null ? d.name : vm.callField("Landroid/os/Build;", "MODEL", "Ljava/lang/String;");
      case "getAddress()Ljava/lang/String;" -> d.address != null ? d.address : d.sink ? "" : "bottom";
      // No fixed profiles on the built-in outputs. The mixer's rate and speaker
      // layout are separate from the list of formats a client may request.
      case "getSampleRates()[I" -> d.sink ? new int[0] : new int[]{SAMPLE_RATE};
      case "getChannelCounts()[I" -> d.sink ? new int[0] : new int[]{1};
      case "getChannelMasks()[I" -> d.sink ? new int[0] : new int[]{16};
      case "getSpeakerLayoutChannelMask()I" -> !d.sink ? 16 : d.type == 2 ? 12 : 0;
      case "getChannelIndexMasks()[I", "getEncapsulationModes()[I", "getEncapsulationMetadataTypes()[I" -> new int[0];
      case "getEncodings()[I" -> d.sink ? new int[0] : new int[]{2, 4};
      case "getAudioProfiles()Ljava/util/List;" -> {
        List<Obj> profiles = new ArrayList<>();
        if (!d.sink) for (int format : new int[]{2, 4}) { // PCM 16-bit and float
          Obj peer = vm.allocate(PROFILE);
          peer.data = new InputProfile(format);
          profiles.add(peer);
        }
        yield profiles;
      }
      case "getAudioDescriptors()Ljava/util/List;" -> new ArrayList<>();
      default -> Platform.MISSING;
    };
  }

  private Obj communicationDevice(Vm vm) {
    if (headset != null && outputSnapshot == null) return headset;
    List<Obj> devices = outputs(vm);
    if (devices.isEmpty()) return null;
    Obj preferred = speaker ? speakerPort : earpiece;
    return devices.contains(preferred) ? preferred : devices.get(0);
  }

  private void route(Vm vm, boolean loudspeaker, Obj away) {
    synchronized (this) {
      Obj before = communicationDevice(vm);
      speaker = loudspeaker;
      headset = away;
      Obj after = communicationDevice(vm);
      if (before == after || listeners.isEmpty()) return;
      // Queue the entire change before any inline listener can select another route.
      for (Listener listener : listeners) routeChanges.add(() -> Tasks.execute(vm, listener.executor,
          () -> vm.call(listener.callback, "onCommunicationDeviceChanged", "(" + DEVICE + ")V", after)));
      if (drainingRoutes) return;
      drainingRoutes = true;
    }
    // Submit outside the lock. Finish queued notifications even if an executor or listener throws.
    Throwable failure = null;
    while (true) {
      Runnable next;
      synchronized (this) {
        next = routeChanges.poll();
        if (next == null) {
          drainingRoutes = false;
          break;
        }
      }
      try { next.run(); }
      catch (RuntimeException | Error e) { if (failure == null) failure = e; }
    }
    if (failure instanceof RuntimeException e) throw e;
    if (failure instanceof Error e) throw e;
  }

  private static int minimum(int stream) { return stream == 0 || stream == 4 ? 1 : 0; }

  private static int stream(Object value) {
    int stream = (int) value;
    if (stream < 0 || stream >= HIGHEST.length) throw new Vm.Thrown(new IllegalArgumentException("Bad stream type " + stream));
    return stream;
  }

  private void adjust(Vm vm, int stream, int direction) {
    int before = muted[stream] ? 0 : volume[stream];
    switch (direction) {
      case -100 -> muted[stream] = true;
      case 100 -> muted[stream] = false;
      case 101 -> muted[stream] = !muted[stream];
      default -> {
        volume[stream] = Math.max(minimum(stream), Math.min(HIGHEST[stream], volume[stream] + Integer.signum(direction)));
        if (direction > 0) muted[stream] = false;
      }
    }
    int after = muted[stream] ? 0 : volume[stream];
    if (after != before) Broadcasts.of(vm).volume(stream, after, before);
  }

  private synchronized Object manager(Vm vm, String method, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    switch (name) {
      case "getStreamVolume" -> { return muted[stream(a[0])] ? 0 : volume[stream(a[0])]; }
      case "getStreamMaxVolume" -> { return HIGHEST[stream(a[0])]; }
      case "getStreamMinVolume" -> { return minimum(stream(a[0])); }
      case "isStreamMute" -> { return muted[stream(a[0])] ? 1 : 0; }
      case "setStreamVolume" -> {
        int stream = stream(a[0]);
        int before = muted[stream] ? 0 : volume[stream];
        int after = Math.max(minimum(stream), Math.min(HIGHEST[stream], (int) a[1]));
        volume[stream] = after;
        muted[stream] = false;
        if (after != before) Broadcasts.of(vm).volume(stream, after, before);
        return null;
      }
      case "adjustStreamVolume" -> { adjust(vm, stream(a[0]), (int) a[1]); return null; }
      case "adjustVolume" -> { adjust(vm, 3, (int) a[0]); return null; }
      case "adjustSuggestedStreamVolume" -> { adjust(vm, (int) a[1] == Integer.MIN_VALUE ? 3 : stream(a[1]), (int) a[0]); return null; }
      // In decibels, as the volume curves of the platform: about 3 dB a step, and silence at 0.
      case "getStreamVolumeDb" -> { return Float.floatToRawIntBits((int) a[1] == 0 ? -758f : 3f * ((int) a[1] - HIGHEST[stream(a[0])])); }
      case "getRingerMode" -> { return ringer; }
      case "setRingerMode" -> {
        int next = (int) a[0];
        if (next >= 0 && next <= 2 && next != ringer) Broadcasts.of(vm).ringer(ringer = next);
        return null;
      }
      case "getAllowedCapturePolicy" -> { return capture; }
      case "setAllowedCapturePolicy" -> { capture = (int) a[0]; return null; }
      case "getMode" -> { return mode; }
      case "setMode" -> { mode = (int) a[0]; return null; }
      case "isSpeakerphoneOn" -> { return speaker ? 1 : 0; }
      case "isMicrophoneMute" -> { return micMuted ? 1 : 0; }
      case "setMicrophoneMute" -> { micMuted = (int) a[0] != 0; return null; }
      case "generateAudioSessionId" -> { return sessions += 8; }
      case "isBluetoothScoAvailableOffCall" -> { return 1; }
      case "isMusicActive", "isWiredHeadsetOn", "isBluetoothScoOn", "isVolumeFixed",
           "isCallScreeningModeSupported", "isHapticPlaybackSupported", "isRampingRingerEnabled", "isSurroundFormatEnabled" -> { return 0; }
      case "isBluetoothA2dpOn" -> { return Bluetooth.classic(vm).devices.media() != null ? 1 : 0; }
      case "getProperty" -> {
        return switch ((String) a[0]) {
          case "android.media.property.OUTPUT_SAMPLE_RATE" -> Integer.toString(SAMPLE_RATE);
          case "android.media.property.OUTPUT_FRAMES_PER_BUFFER" -> "512";
          case "android.media.property.SUPPORT_MIC_NEAR_ULTRASOUND", "android.media.property.SUPPORT_SPEAKER_NEAR_ULTRASOUND",
               "android.media.property.SUPPORT_AUDIO_SOURCE_UNPROCESSED" -> "false";
          default -> null;
        };
      }
      case "getDevices" -> { return devices(vm, (int) a[0]); }
      case "getAvailableCommunicationDevices" -> { return new ArrayList<>(with(outputs(vm), bluetooth(vm, false))); }
      case "getCommunicationDevice" -> { return communicationDevice(vm); }
      case "addOnCommunicationDeviceChangedListener" -> {
        if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException("executor and listener required"));
        if (listeners.stream().anyMatch(l -> l.callback == a[1]))
          throw new Vm.Thrown(new IllegalArgumentException("listener already registered"));
        listeners.add(new Listener(a[1], a[0]));
        return null;
      }
      case "removeOnCommunicationDeviceChangedListener" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("listener"));
        if (!listeners.removeIf(l -> l.callback == a[0])) throw new Vm.Thrown(new IllegalArgumentException("listener not registered"));
        return null;
      }
      // The mixer takes PCM only: nothing is offloaded or passed on to the output as it is.
      case "isOffloadedPlaybackSupported", "getPlaybackOffloadSupport", "getDirectPlaybackSupport" -> { return 0; }
      case "getDirectProfilesForAttributes" -> { return new ArrayList<>(); }
      case "getAudioDevicesForAttributes" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("attributes"));
        int usage = (int) Beans.value((Obj) a[0], "usage", "I");
        List<Obj> devices = outputs(vm);
        if (devices.isEmpty()) return List.of();
        var headphones = media(vm);
        if (usage != 2 && headphones != null) return List.of(port(vm, headphones));
        return List.of(usage == 2 ? communicationDevice(vm) : devices.get(0));
      }
      case "getSpatializer" -> { return vm.framework.context.instance("Landroid/media/Spatializer;"); }
      case "getParameters" -> { return ""; }
      case "setParameters", "startBluetoothSco", "stopBluetoothSco", "setBluetoothScoOn" -> { return null; } // no Bluetooth headset to talk to
      case "getActivePlaybackConfigurations", "getActiveRecordingConfigurations" -> { return new ArrayList<>(); }
      case "getMicrophones" -> {
        Obj mic = Beans.make(vm, "Landroid/media/MicrophoneInfo;", "id", 2, "type", 15, "address", "bottom",
            "description", "Built-in Microphone", "location", 1, "group", 0, "indexInTheGroup", 0);
        return new ArrayList<>(List.of(mic));
      }
      case "registerAudioDeviceCallback" -> {
        Object callback = a[0];
        Registered token = new Registered(a[1]);
        if (callback == null || callbacks.putIfAbsent(callback, token) != null) return null;
        Object snapshot = devices(vm, 3);
        Tasks.post(vm, a[1], () -> {
          synchronized (this) { if (callbacks.get(callback) != token) return; }
          vm.call(callback, "onAudioDevicesAdded", "([" + DEVICE + ")V", snapshot);
        });
        return null;
      }
      case "unregisterAudioDeviceCallback" -> { callbacks.remove(a[0]); return null; }
      // Nothing changes these on their own, so that a listener is never told of anything.
      case "registerAudioPlaybackCallback", "unregisterAudioPlaybackCallback", "registerAudioRecordingCallback",
           "unregisterAudioRecordingCallback", "addOnModeChangedListener", "removeOnModeChangedListener", "registerMediaButtonEventReceiver", "unregisterMediaButtonEventReceiver" -> { return null; }
      case "playSoundEffect", "loadSoundEffects", "unloadSoundEffects" -> { return null; } // a click that makes no sound here
      case "registerRemoteControlClient", "unregisterRemoteControlClient" -> { return null; } // no lock screen player shows it
      case "requestAudioFocus", "abandonAudioFocus", "abandonAudioFocusRequest" -> { return focus(vm, name, a); }
    }
    return Platform.MISSING;
  }

  /** One app plays at a time: a new request takes the focus from the app's own earlier one. */
  private Object focus(Vm vm, String name, Object[] a) {
    Obj listener = (Obj) (((Obj) a[0]) != null && ((Obj) a[0]).type.equals(REQUEST)
        ? vm.call(a[0], "getOnAudioFocusChangeListener", "()" + FOCUS) : a[0]);
    if (name.startsWith("abandon")) {
      if (focus == listener) focus = null;
      return 1;
    }
    Obj last = focus;
    if (last != null && last != listener) {
      Runnable lost = () -> vm.call(last, "onAudioFocusChange", "(I)V", -1);
      if (handler == null) lost.run(); else Tasks.post(vm, handler, lost);
    }
    focus = listener;
    handler = listener == null || !((Obj) a[0]).type.equals(REQUEST) ? null : (Obj) Beans.value((Obj) a[0], "handler", "Landroid/os/Handler;");
    return 1;
  }
}
