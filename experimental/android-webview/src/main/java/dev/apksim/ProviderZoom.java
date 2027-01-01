package dev.apksim;

import android.widget.ZoomButtonsController;
import org.robolectric.annotation.Implements;

/**
 * Lets Android construct zoom controls and dispatch their listener under the experimental Android WebView provider.
 * Robolectric's default shadow consumes the constructor and leaves {@code getZoomControls()} null.
 */
@Implements(ZoomButtonsController.class)
public final class ProviderZoom {}
