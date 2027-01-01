package android.hardware.input;

import android.os.Handler;
import android.view.InputDevice;

/** The input devices, which never change: no keyboard, mouse or controller can be connected. */
public final class InputManager {
  public static final String ACTION_QUERY_KEYBOARD_LAYOUTS = "android.hardware.input.action.QUERY_KEYBOARD_LAYOUTS",
      META_DATA_KEYBOARD_LAYOUTS = "android.hardware.input.metadata.KEYBOARD_LAYOUTS";
  public native boolean injectInputEvent(android.view.InputEvent event, int mode);
  public InputDevice getInputDevice(int id) { return InputDevice.getDevice(id); }
  public int[] getInputDeviceIds() { return InputDevice.getDeviceIds(); }
  public void registerInputDeviceListener(InputDeviceListener listener, Handler handler) {
    if (listener == null) throw new IllegalArgumentException("listener must not be null");
  }
  public void unregisterInputDeviceListener(InputDeviceListener listener) {
    if (listener == null) throw new IllegalArgumentException("listener must not be null");
  }
  public float getMaximumObscuringOpacityForTouch() { return 0.8f; }
  public boolean isStylusPointerIconEnabled() { return true; }

  public interface InputDeviceListener {
    void onInputDeviceAdded(int id);
    void onInputDeviceRemoved(int id);
    void onInputDeviceChanged(int id);
  }
}
