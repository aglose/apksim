package dev.apksim.webview;

import org.robolectric.fakes.RoboWebSettings;

/** Robolectric's settings, which leave algorithmic darkening to the framework's empty methods, with that kept too. */
public class KeptWebSettings extends RoboWebSettings {
  private boolean algorithmicDarkening;

  /** For the app to read back: WebKit has nothing that darkens a page without a dark theme of its own. */
  @Override
  public synchronized void setAlgorithmicDarkeningAllowed(boolean allow) {
    algorithmicDarkening = allow;
  }

  @Override
  public synchronized boolean isAlgorithmicDarkeningAllowed() {
    return algorithmicDarkening;
  }
}
