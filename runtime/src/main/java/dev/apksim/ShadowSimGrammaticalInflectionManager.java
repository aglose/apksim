package dev.apksim;

import android.app.GrammaticalInflectionManager;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowGrammaticalInflectionManager;
import org.robolectric.shadows.ShadowSimDisplayManagerGlobal;

/**
 * The app's grammatical gender without a change of its display. Robolectric applies it with RuntimeEnvironment.setQualifiers,
 * which also makes the display again: a tablet's came out portrait, and one turned by 180 degrees upright.
 */
@Implements(GrammaticalInflectionManager.class)
public class ShadowSimGrammaticalInflectionManager extends ShadowGrammaticalInflectionManager {
  @Implementation
  @Override
  protected void setRequestedApplicationGrammaticalGender(int grammaticalGender) {
    ShadowSimDisplayManagerGlobal.keepingDisplay(() -> super.setRequestedApplicationGrammaticalGender(grammaticalGender));
  }
}
