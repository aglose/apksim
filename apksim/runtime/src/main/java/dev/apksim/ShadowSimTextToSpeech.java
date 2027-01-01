package dev.apksim;

import android.speech.tts.TextToSpeech;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowTextToSpeech;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * A device without a speech engine: the app is told ERROR, as the framework tells it when it finds none to bind to. Robolectric's leaves
 * the listener to a test, so an app that waits for the answer waited for ever.
 */
@Implements(TextToSpeech.class)
public class ShadowSimTextToSpeech extends ShadowTextToSpeech {
  @RealObject private TextToSpeech real;

  @Implementation
  @Override
  protected int initTts() {
    ReflectionHelpers.callInstanceMethod(real, "dispatchOnInit", ClassParameter.from(int.class, TextToSpeech.ERROR));
    return TextToSpeech.ERROR;
  }
}
