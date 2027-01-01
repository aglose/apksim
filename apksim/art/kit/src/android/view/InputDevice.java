package android.view;

import android.hardware.input.InputManager;
import android.os.Parcel;
import android.os.Parcelable;
import android.util.DisplayMetrics;
import java.util.ArrayList;
import java.util.List;

/** The phone's touch screen, and the virtual keyboard that key events without a real one come from. */
public final class InputDevice implements Parcelable {
  public static final int KEYBOARD_TYPE_ALPHABETIC = 2, KEYBOARD_TYPE_NONE = 0, KEYBOARD_TYPE_NON_ALPHABETIC = 1,
      MOTION_RANGE_ORIENTATION = 8, MOTION_RANGE_PRESSURE = 2, MOTION_RANGE_SIZE = 3, MOTION_RANGE_TOOL_MAJOR = 6,
      MOTION_RANGE_TOOL_MINOR = 7, MOTION_RANGE_TOUCH_MAJOR = 4, MOTION_RANGE_TOUCH_MINOR = 5, MOTION_RANGE_X = 0,
      MOTION_RANGE_Y = 1, SOURCE_ANY = -256, SOURCE_BLUETOOTH_STYLUS = 49154, SOURCE_CLASS_BUTTON = 1,
      SOURCE_CLASS_JOYSTICK = 16, SOURCE_CLASS_MASK = 255, SOURCE_CLASS_NONE = 0, SOURCE_CLASS_POINTER = 2,
      SOURCE_CLASS_POSITION = 8, SOURCE_CLASS_TRACKBALL = 4, SOURCE_DPAD = 513, SOURCE_GAMEPAD = 1025,
      SOURCE_HDMI = 33554433, SOURCE_JOYSTICK = 16777232, SOURCE_KEYBOARD = 257, SOURCE_MOUSE = 8194,
      SOURCE_MOUSE_RELATIVE = 131076, SOURCE_ROTARY_ENCODER = 4194304, SOURCE_SENSOR = 67108864, SOURCE_STYLUS = 16386,
      SOURCE_TOUCHPAD = 1048584, SOURCE_TOUCHSCREEN = 4098, SOURCE_TOUCH_NAVIGATION = 2097152,
      SOURCE_TRACKBALL = 65540, SOURCE_UNKNOWN = 0;
  private static final InputDevice KEYBOARD = new InputDevice(-1, "Virtual", "a718a782d34bc767f4689c232d64d527998ea7fd", SOURCE_KEYBOARD, KEYBOARD_TYPE_ALPHABETIC);
  private static final InputDevice SCREEN = new InputDevice(1, "touchscreen", "b2f8a7c1e02b8a6b6bcf6c1c1d5f0f1b1a2d3c4e", SOURCE_TOUCHSCREEN, KEYBOARD_TYPE_NONE);

  private final int id, sources, keyboard;
  private final String name, descriptor;

  private InputDevice(int id, String name, String descriptor, int sources, int keyboard) {
    this.id = id;
    this.name = name;
    this.descriptor = descriptor;
    this.sources = sources;
    this.keyboard = keyboard;
  }

  public static InputDevice getDevice(int id) { return id == KEYBOARD.id ? KEYBOARD : id == SCREEN.id ? SCREEN : null; }
  public static int[] getDeviceIds() { return new int[]{KEYBOARD.id, SCREEN.id}; }
  public int getId() { return id; }
  public String getName() { return name; }
  public String getDescriptor() { return descriptor; }
  public int getSources() { return sources; }
  public boolean supportsSource(int source) { return (sources & source) == source; }
  public int getKeyboardType() { return keyboard; }
  public KeyCharacterMap getKeyCharacterMap() { return KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD); }
  public int getKeyCodeForKeyLocation(int code) { return code; }
  public boolean isVirtual() { return id < 0; }
  public boolean isExternal() { return false; }
  public boolean isEnabled() { return true; }
  public boolean hasMicrophone() { return false; }
  public int getControllerNumber() { return 0; }
  public int getVendorId() { return 0; }
  public int getProductId() { return 0; }
  public int getAssociatedDisplayId() { return id < 0 ? Display.INVALID_DISPLAY : Display.DEFAULT_DISPLAY; }
  public boolean[] hasKeys(int... codes) {
    boolean[] has = new boolean[codes.length];
    if (keyboard == KEYBOARD_TYPE_ALPHABETIC) for (int i = 0; i < codes.length; i++) has[i] = KeyCharacterMap.deviceHasKey(codes[i]);
    return has;
  }

  public List<MotionRange> getMotionRanges() {
    List<MotionRange> all = new ArrayList<>();
    if (this != SCREEN) return all;
    DisplayMetrics screen = android.content.res.Resources.getSystem().getDisplayMetrics();
    all.add(new MotionRange(MotionEvent.AXIS_X, screen.widthPixels - 1));
    all.add(new MotionRange(MotionEvent.AXIS_Y, screen.heightPixels - 1));
    all.add(new MotionRange(MotionEvent.AXIS_PRESSURE, 1));
    all.add(new MotionRange(MotionEvent.AXIS_SIZE, 1));
    return all;
  }
  public MotionRange getMotionRange(int axis) {
    for (MotionRange r : getMotionRanges()) if (r.axis == axis) return r;
    return null;
  }
  public MotionRange getMotionRange(int axis, int source) { return source == SOURCE_TOUCHSCREEN ? getMotionRange(axis) : null; }

  public android.hardware.BatteryState getBatteryState() { return android.hardware.NoParts.BATTERY; }
  public android.hardware.lights.LightsManager getLightsManager() { return android.hardware.NoParts.LIGHTS; }
  public native android.hardware.SensorManager getSensorManager();
  public native android.os.VibratorManager getVibratorManager();
  @Deprecated public android.os.Vibrator getVibrator() { return getVibratorManager().getDefaultVibrator(); }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeInt(id); }
  public static final Parcelable.Creator<InputDevice> CREATOR = new Parcelable.Creator<InputDevice>() {
    @Override public InputDevice createFromParcel(Parcel in) { return getDevice(in.readInt()); }
    @Override public InputDevice[] newArray(int size) { return new InputDevice[size]; }
  };
  @Override public String toString() {
    return "Input Device " + id + ": " + name + "\n  Descriptor: " + descriptor + "\n  Sources: 0x" + Integer.toHexString(sources) + "\n";
  }

  public static final class MotionRange {
    private final int axis;
    private final float max;
    MotionRange(int axis, float max) { this.axis = axis; this.max = max; }
    public int getAxis() { return axis; }
    public int getSource() { return SOURCE_TOUCHSCREEN; }
    public boolean isFromSource(int source) { return (SOURCE_TOUCHSCREEN & source) == source; }
    public float getMin() { return 0; }
    public float getMax() { return max; }
    public float getRange() { return max; }
    public float getFlat() { return 0; }
    public float getFuzz() { return 0; }
    public float getResolution() { return 0; }
  }
}
