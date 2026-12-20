package dev.apksim;

import android.media.AudioManager;
import android.media.Session2Token;
import android.media.session.MediaSession;
import android.media.session.MediaSessionManager;
import android.view.KeyEvent;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.Executor;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowMediaSessionManager;

/**
 * A device's default handling of volume keys the app does not consume (issue 755): PhoneWindow hands them to the media
 * session service, which Robolectric does not have, so they did nothing. Up and down step the activity's volume control
 * stream (STREAM_MUSIC when it set none) and mute toggles it, on the press. A window with a MediaController set adjusts
 * STREAM_MUSIC too: a remote session's VolumeProvider is not called. No volume panel is drawn. Running instances
 * only: in test runs the keys do nothing, as before.
 */
public final class VolumeKeys {
  private VolumeKeys() {}

  @Implements(MediaSessionManager.class)
  public static class ShadowSimMediaSessionManager extends ShadowMediaSessionManager {
    @Implementation
    protected void dispatchVolumeKeyEvent(KeyEvent event, int stream, boolean musicOnly) {
      press(event, musicOnly ? AudioManager.STREAM_MUSIC : stream);
    }

    @Implementation
    protected void dispatchVolumeKeyEventAsSystemService(KeyEvent event, int stream) {
      press(event, stream);
    }

    @Implementation
    protected void dispatchVolumeKeyEventToSessionAsSystemService(KeyEvent event, MediaSession.Token token) {
      press(event, AudioManager.USE_DEFAULT_STREAM_TYPE);
    }

    /** Robolectric's constructor leaves out the manager these ask. No session of MediaSession2 is ever listed. */
    @Implementation
    protected List<Session2Token> getSession2Tokens() {
      return Collections.emptyList();
    }

    @Implementation
    protected void addOnSession2TokensChangedListener(int user, MediaSessionManager.OnSession2TokensChangedListener listener,
        Executor executor) {}

    @Implementation
    protected void removeOnSession2TokensChangedListener(MediaSessionManager.OnSession2TokensChangedListener listener) {}

    private static void press(KeyEvent event, int stream) {
      if (event.getAction() != KeyEvent.ACTION_DOWN || !SystemBroadcasts.ShadowSimAudioManager.running()) return;
      int code = event.getKeyCode();
      int direction;
      if (code == KeyEvent.KEYCODE_VOLUME_UP) direction = AudioManager.ADJUST_RAISE;
      else if (code == KeyEvent.KEYCODE_VOLUME_DOWN) direction = AudioManager.ADJUST_LOWER;
      else if (code == KeyEvent.KEYCODE_VOLUME_MUTE && event.getRepeatCount() == 0) direction = AudioManager.ADJUST_TOGGLE_MUTE;
      else return;
      AudioManager audio = org.robolectric.RuntimeEnvironment.getApplication().getSystemService(AudioManager.class);
      audio.adjustSuggestedStreamVolume(direction, stream, AudioManager.FLAG_SHOW_UI);
    }
  }
}
