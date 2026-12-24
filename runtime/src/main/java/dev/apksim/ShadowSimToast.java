package dev.apksim;

import android.view.accessibility.AccessibilityEvent;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowToast;

/**
 * A shown toast also reaches what listens for accessibility events, as a device's does: the system announces it as a
 * TYPE_NOTIFICATION_STATE_CHANGED event of class {@code android.widget.Toast} with the toast's text. UiAutomator
 * listeners (Maestro's driver finds a toast that way, since a toast has no window of the app's) and the screen reader
 * see it; Robolectric's {@code show} only records it.
 */
@Implements(android.widget.Toast.class)
public class ShadowSimToast extends ShadowToast {
  @org.robolectric.annotation.RealObject private android.widget.Toast real;

  @Implementation
  @Override
  protected void show() {
    super.show();
    try {
      android.app.Application app = RuntimeEnvironment.getApplication();
      if (app == null) return;
      AccessibilityEvent event = new AccessibilityEvent();
      event.setEventType(AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED);
      event.setClassName(android.widget.Toast.class.getName());
      event.setPackageName(app.getPackageName());
      event.setEventTime(android.os.SystemClock.uptimeMillis());
      android.view.View view = real.getView();
      if (view != null) {
        // A toast with its own view (setView) has no text of its own: the view says what it shows, as the system asks it.
        view.dispatchPopulateAccessibilityEvent(event);
      } else {
        CharSequence text = ShadowToast.getTextOfLatestToast();
        if (text != null) event.getText().add(text);
      }
      if (event.getText().isEmpty()) return;
      if (Uia.connected()) Uia.onEvent(event);
      else Uia.announce(event);
      ScreenReader.onEvent(event);
    } catch (RuntimeException e) {
      // The toast was shown; only its announcement failed.
    }
  }
}
