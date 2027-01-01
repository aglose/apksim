package dev.apksim;

import android.app.Application;
import android.hardware.input.InputManagerGlobal;
import android.util.DisplayMetrics;
import android.util.SparseArray;
import android.view.Display;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.MotionEvent;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowInputManagerGlobal;
import org.robolectric.util.ReflectionHelpers;

/**
 * Populates a virtual keyboard ({@link KeyCharacterMap#VIRTUAL_KEYBOARD}) and a touch screen ({@link #TOUCHSCREEN_ID})
 * lazily on the first InputDevice/InputManager query (off the launch path), so {@code InputDevice.getDeviceIds()} and
 * {@code InputManager.getInputDeviceIds()} are never empty and touch/key events reference listed devices.
 */
@Implements(value = InputManagerGlobal.class, isInAndroidSdk = false)
public class ShadowSimInputManagerGlobal extends ShadowInputManagerGlobal {
  public static final int TOUCHSCREEN_ID = 1;

  public static final int ROTARY_ENCODER_ID = 2;

  @Implementation
  @Override
  protected void populateInputDevicesLocked() throws ClassNotFoundException {
    super.populateInputDevicesLocked();
    InputManagerGlobal real = ReflectionHelpers.getField(this, "realInputManager");
    SparseArray<InputDevice> devices = ReflectionHelpers.getField(real, "mInputDevices");
    if (devices == null) return;

    // A live device switch keeps InputManagerGlobal. Reconcile the crown even if the keyboard and screen
    // were already queried on a phone (or the watch has since been switched back to a phone).
    if (Device.peek().watch()) {
      if (devices.get(ROTARY_ENCODER_ID) == null) {
        devices.put(ROTARY_ENCODER_ID, new InputDevice.Builder()
            .setId(ROTARY_ENCODER_ID)
            .setName("apksim-rotary-encoder")
            .setDescriptor("apksim-rotary-encoder")
            .setExternal(false)
            .setSources(InputDevice.SOURCE_ROTARY_ENCODER)
            .setKeyCharacterMap(KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD))
            .setAssociatedDisplayId(Display.DEFAULT_DISPLAY)
            .setEnabled(true)
            .addMotionRange(MotionEvent.AXIS_SCROLL, InputDevice.SOURCE_ROTARY_ENCODER, -1f, 1f, 0f, 0f, 1f)
            .build());
      }
    } else if (devices.get(ROTARY_ENCODER_ID) != null
        && devices.get(ROTARY_ENCODER_ID).supportsSource(InputDevice.SOURCE_ROTARY_ENCODER)) {
      devices.remove(ROTARY_ENCODER_ID);
    }
    if (devices.get(TOUCHSCREEN_ID) != null) return;

    int width = 822;
    int height = 1782;
    Application app = RuntimeEnvironment.getApplication();
    if (app != null && app.getResources() != null) {
      DisplayMetrics dm = app.getResources().getDisplayMetrics();
      if (dm != null && dm.widthPixels > 0 && dm.heightPixels > 0) {
        width = dm.widthPixels;
        height = dm.heightPixels;
      }
    }

    KeyCharacterMap kcm = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD);
    InputDevice virtualKeyboard = new InputDevice.Builder()
        .setId(KeyCharacterMap.VIRTUAL_KEYBOARD)
        .setName("Virtual")
        .setDescriptor("virtual")
        .setExternal(false)
        .setSources(InputDevice.SOURCE_KEYBOARD | InputDevice.SOURCE_DPAD | InputDevice.SOURCE_CLASS_BUTTON)
        .setKeyboardType(InputDevice.KEYBOARD_TYPE_ALPHABETIC)
        .setKeyCharacterMap(kcm)
        .setEnabled(true)
        .build();

    InputDevice touchscreen = new InputDevice.Builder()
        .setId(TOUCHSCREEN_ID)
        .setName("apksim-touchscreen")
        .setDescriptor("apksim-touchscreen")
        .setExternal(false)
        .setSources(InputDevice.SOURCE_TOUCHSCREEN)
        .setKeyCharacterMap(kcm)
        .setAssociatedDisplayId(Display.DEFAULT_DISPLAY)
        .setEnabled(true)
        .addMotionRange(MotionEvent.AXIS_X, InputDevice.SOURCE_TOUCHSCREEN, 0f, width - 1f, 0f, 0f, 0f)
        .addMotionRange(MotionEvent.AXIS_Y, InputDevice.SOURCE_TOUCHSCREEN, 0f, height - 1f, 0f, 0f, 0f)
        .addMotionRange(MotionEvent.AXIS_PRESSURE, InputDevice.SOURCE_TOUCHSCREEN, 0f, 1f, 0f, 0f, 0f)
        .addMotionRange(MotionEvent.AXIS_SIZE, InputDevice.SOURCE_TOUCHSCREEN, 0f, 1f, 0f, 0f, 0f)
        .build();

    devices.put(virtualKeyboard.getId(), virtualKeyboard);
    devices.put(touchscreen.getId(), touchscreen);
  }

  @Implementation
  protected android.os.VibratorManager getInputDeviceVibratorManager(int deviceId) {
    Application app = RuntimeEnvironment.getApplication();
    return app != null ? app.getSystemService(android.os.VibratorManager.class) : null;
  }
}
