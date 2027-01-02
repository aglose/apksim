package android.media.audiofx;

import java.util.Objects;
import java.util.UUID;

/**
 * The effects that every phone has in software. The device plays in silence, so nobody can hear one: what an app
 * can tell is the settings, who controls an effect, and which effects there are. Echo cancelling and its like need a
 * microphone and are absent.
 */
public class AudioEffect {
  public static final String
      ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION = "android.media.action.CLOSE_AUDIO_EFFECT_CONTROL_SESSION",
      ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL = "android.media.action.DISPLAY_AUDIO_EFFECT_CONTROL_PANEL",
      ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION = "android.media.action.OPEN_AUDIO_EFFECT_CONTROL_SESSION",
      EFFECT_AUXILIARY = "Auxiliary", EFFECT_INSERT = "Insert", EFFECT_POST_PROCESSING = "Post Processing",
      EFFECT_PRE_PROCESSING = "Pre Processing", EXTRA_AUDIO_SESSION = "android.media.extra.AUDIO_SESSION",
      EXTRA_CONTENT_TYPE = "android.media.extra.CONTENT_TYPE", EXTRA_PACKAGE_NAME = "android.media.extra.PACKAGE_NAME";
  public static final int ALREADY_EXISTS = -2, CONTENT_TYPE_GAME = 2, CONTENT_TYPE_MOVIE = 1, CONTENT_TYPE_MUSIC = 0,
      CONTENT_TYPE_VOICE = 3, ERROR = -1, ERROR_BAD_VALUE = -4, ERROR_DEAD_OBJECT = -7, ERROR_INVALID_OPERATION = -5,
      ERROR_NO_INIT = -3, ERROR_NO_MEMORY = -6, SUCCESS = 0;
  public static final UUID EFFECT_TYPE_ENV_REVERB = UUID.fromString("c2e5d5f0-94bd-4763-9cac-4e234d06839e");
  public static final UUID EFFECT_TYPE_PRESET_REVERB = UUID.fromString("47382d60-ddd8-11db-bf3a-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_EQUALIZER = UUID.fromString("0bed4300-ddd6-11db-8f34-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_BASS_BOOST = UUID.fromString("0634f220-ddd4-11db-a0fc-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_VIRTUALIZER = UUID.fromString("37cc2c00-dddd-11db-8577-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_AGC = UUID.fromString("0a8abfe0-654c-11e0-ba26-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_AEC = UUID.fromString("7b491460-8d4d-11e0-bd61-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_NS = UUID.fromString("58b4b260-8e06-11e0-aa8e-0002a5d5c51b");
  public static final UUID EFFECT_TYPE_LOUDNESS_ENHANCER = UUID.fromString("fe3199be-aed0-413f-87bb-11260eb63cf1");
  public static final UUID EFFECT_TYPE_DYNAMICS_PROCESSING = UUID.fromString("7261676f-6d75-7369-6364-28e2fd3ac39e");
  public static final UUID EFFECT_TYPE_HAPTIC_GENERATOR = UUID.fromString("1411e6d6-aecd-4021-a1cf-a6aceb0d71e5");

  public interface OnEnableStatusChangeListener { void onEnableStatusChange(AudioEffect effect, boolean enabled); }
  public interface OnControlStatusChangeListener { void onControlStatusChange(AudioEffect effect, boolean controlGranted); }

  public static class Descriptor {
    public UUID type, uuid;
    public String connectMode, name, implementor;
    public Descriptor() {}
    public Descriptor(String type, String uuid, String connectMode, String name, String implementor) {
      this.type = UUID.fromString(type);
      this.uuid = UUID.fromString(uuid);
      this.connectMode = connectMode;
      this.name = name;
      this.implementor = implementor;
    }
    @Override public int hashCode() { return Objects.hash(type, uuid, connectMode, name, implementor); }
    @Override public boolean equals(Object o) {
      return o instanceof Descriptor d && d.type.equals(type) && d.uuid.equals(uuid) && d.connectMode.equals(connectMode) && d.name.equals(name) && d.implementor.equals(implementor);
    }
  }

  private static final String BY = "NXP Software Ltd.", ENHANCER = "The Android Open Source Project";
  private static Descriptor[] all() {
    return new Descriptor[]{
        new Descriptor(EFFECT_TYPE_ENV_REVERB.toString(), "c7a511a0-a3bb-11df-860e-0002a5d5c51b", EFFECT_INSERT, "Insert Environmental Reverb", BY),
        new Descriptor(EFFECT_TYPE_PRESET_REVERB.toString(), "172cdf00-a3bc-11df-a72f-0002a5d5c51b", EFFECT_INSERT, "Insert Preset Reverb", BY),
        new Descriptor(EFFECT_TYPE_BASS_BOOST.toString(), "8631f300-72e2-11df-b57e-0002a5d5c51b", EFFECT_INSERT, "Dynamic Bass Boost", BY),
        new Descriptor(EFFECT_TYPE_VIRTUALIZER.toString(), "1d4033c0-8557-11df-9f2d-0002a5d5c51b", EFFECT_INSERT, "Virtualizer", BY),
        new Descriptor(EFFECT_TYPE_EQUALIZER.toString(), "ce772f20-847d-11df-bb17-0002a5d5c51b", EFFECT_INSERT, "Equalizer", BY),
        new Descriptor(EFFECT_TYPE_DYNAMICS_PROCESSING.toString(), "e0e6539b-1781-7261-676f-6d7573696340", EFFECT_INSERT, "Dynamics Processing", ENHANCER),
        new Descriptor(EFFECT_TYPE_LOUDNESS_ENHANCER.toString(), "fa415329-2034-4bea-b5dc-5b381c8d1e2c", EFFECT_INSERT, "Loudness Enhancer", ENHANCER)};
  }
  public static Descriptor[] queryEffects() { return all(); }
  public static boolean isEffectTypeAvailable(UUID type) {
    for (Descriptor d : all()) if (d.type.equals(type)) return true;
    return false;
  }

  private static int next = 9;
  private static final java.util.Map<String, AudioEffect> CONTROL = new java.util.HashMap<>(); // the newest of the highest priority
  private final int id, priority;
  private final String key;
  private final Descriptor descriptor;
  private boolean enabled, released;
  private OnEnableStatusChangeListener enableListener;
  private OnControlStatusChangeListener controlListener;

  AudioEffect(UUID type, int priority, int session) {
    Descriptor found = null;
    for (Descriptor d : all()) if (d.type.equals(type)) found = d;
    descriptor = found;
    this.priority = priority;
    synchronized (CONTROL) {
      id = next += 8;
      key = type + "/" + session;
      AudioEffect holder = CONTROL.get(key);
      if (holder != null && holder.priority > priority) return;
      CONTROL.put(key, this);
      if (holder != null) holder.control(false);
    }
  }
  private void control(boolean granted) {
    OnControlStatusChangeListener l = controlListener;
    if (l != null) new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> l.onControlStatusChange(this, granted));
  }

  /** Refuses a change as the native side does. */
  void change() {
    if (released) throw new IllegalStateException("AudioEffect: bad parameter value");
    if (!hasControl()) throw new UnsupportedOperationException("AudioEffect: invalid parameter operation");
  }
  static void valid(boolean ok) { if (!ok) throw new IllegalArgumentException("AudioEffect: bad parameter value"); }

  public void release() {
    synchronized (CONTROL) {
      if (CONTROL.get(key) == this) CONTROL.remove(key);
      released = true;
    }
  }
  @Override protected void finalize() { release(); }
  private void open(String what) { if (released) throw new IllegalStateException(what + " called on uninitialized AudioEffect."); }
  public Descriptor getDescriptor() throws IllegalStateException {
    open("getDescriptor()");
    return descriptor;
  }
  public int setEnabled(boolean enabled) throws IllegalStateException {
    open("setEnabled()");
    if (!hasControl()) return ERROR_INVALID_OPERATION;
    boolean was = this.enabled;
    this.enabled = enabled;
    OnEnableStatusChangeListener l = enableListener;
    if (was != enabled && l != null) new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> l.onEnableStatusChange(this, enabled));
    return SUCCESS;
  }
  public int getId() throws IllegalStateException { open("getId()"); return id; }
  public boolean getEnabled() throws IllegalStateException { open("getEnabled()"); return enabled; }
  public boolean hasControl() throws IllegalStateException {
    open("hasControl()");
    synchronized (CONTROL) { return CONTROL.get(key) == this; }
  }
  public void setEnableStatusListener(OnEnableStatusChangeListener listener) { enableListener = listener; }
  public void setControlStatusListener(OnControlStatusChangeListener listener) { controlListener = listener; }

  /** Reads "Name;key=value;..." as the Settings classes write it. */
  static int[] settings(String text, String name, String... keys) {
    java.util.StringTokenizer st = new java.util.StringTokenizer(text, "=;");
    String first = st.hasMoreTokens() ? st.nextToken() : "";
    if (!first.equals(name)) throw new IllegalArgumentException("invalid settings for " + name + ": " + first);
    int[] out = new int[keys.length];
    for (int i = 0; i < keys.length; i++) {
      String key = st.hasMoreTokens() ? st.nextToken() : "";
      if (!key.equals(keys[i])) throw new IllegalArgumentException("invalid key name: " + key);
      out[i] = Integer.parseInt(st.nextToken());
    }
    return out;
  }
}
