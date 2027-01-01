package android.media;

import android.app.PendingIntent;
import android.graphics.Bitmap;
import android.media.session.MediaSession;
import android.os.Looper;

/** What the lock screen of old Android versions showed about a player. This phone's lock screen shows none. */
@Deprecated public class RemoteControlClient {
  public static final int FLAG_KEY_MEDIA_FAST_FORWARD = 64, FLAG_KEY_MEDIA_NEXT = 128, FLAG_KEY_MEDIA_PAUSE = 16,
      FLAG_KEY_MEDIA_PLAY = 4, FLAG_KEY_MEDIA_PLAY_PAUSE = 8, FLAG_KEY_MEDIA_POSITION_UPDATE = 256,
      FLAG_KEY_MEDIA_PREVIOUS = 1, FLAG_KEY_MEDIA_RATING = 512, FLAG_KEY_MEDIA_REWIND = 2, FLAG_KEY_MEDIA_STOP = 32,
      PLAYSTATE_BUFFERING = 8, PLAYSTATE_ERROR = 9, PLAYSTATE_FAST_FORWARDING = 4, PLAYSTATE_PAUSED = 2,
      PLAYSTATE_PLAYING = 3, PLAYSTATE_REWINDING = 5, PLAYSTATE_SKIPPING_BACKWARDS = 7,
      PLAYSTATE_SKIPPING_FORWARDS = 6, PLAYSTATE_STOPPED = 1;
  private final MediaMetadata.Builder shown = new MediaMetadata.Builder();
  public RemoteControlClient(PendingIntent button) { this(button, null); }
  public RemoteControlClient(PendingIntent button, Looper looper) {}
  public MediaSession getMediaSession() { return null; } // it has one only while a media button receiver is registered
  public void setPlaybackState(int state) {}
  public void setPlaybackState(int state, long position, float speed) {}
  public void setTransportControlFlags(int flags) {}
  public void setMetadataUpdateListener(OnMetadataUpdateListener listener) {}
  public void setPlaybackPositionUpdateListener(OnPlaybackPositionUpdateListener listener) {}
  public void setOnGetPlaybackPositionListener(OnGetPlaybackPositionListener listener) {}
  public MetadataEditor editMetadata(boolean empty) {
    MetadataEditor editor = new MetadataEditor();
    editor.mMetadataBuilder = empty ? new MediaMetadata.Builder() : new MediaMetadata.Builder(shown.build());
    return editor;
  }
  public interface OnPlaybackPositionUpdateListener { void onPlaybackPositionUpdate(long position); }
  public interface OnGetPlaybackPositionListener { long onGetPlaybackPosition(); }
  public interface OnMetadataUpdateListener { void onMetadataUpdate(int key, Object value); }

  @Deprecated public class MetadataEditor extends MediaMetadataEditor {
    public static final int BITMAP_KEY_ARTWORK = 100;
    MetadataEditor() {}
    @Override public Object clone() throws CloneNotSupportedException { throw new CloneNotSupportedException(); }
    @Override public synchronized MetadataEditor putString(int key, String value) { super.putString(key, value); return this; }
    @Override public synchronized MetadataEditor putLong(int key, long value) { super.putLong(key, value); return this; }
    @Override public synchronized MetadataEditor putBitmap(int key, Bitmap value) { super.putBitmap(key, value); return this; }
    @Override public synchronized MetadataEditor putObject(int key, Object value) { super.putObject(key, value); return this; }
    @Override public synchronized void clear() { super.clear(); }
    @Override public synchronized void apply() {
      if (mApplied) throw new IllegalStateException("Can't apply a previously applied MetadataEditor");
      mApplied = true;
    }
  }
}
