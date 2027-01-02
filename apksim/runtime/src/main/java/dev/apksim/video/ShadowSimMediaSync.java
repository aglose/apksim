package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.SurfaceTexture;
import android.media.AudioTrack;
import android.media.MediaSync;
import android.media.MediaTimestamp;
import android.media.PlaybackParams;
import android.media.SyncParams;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.util.ArrayDeque;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.reflector.Accessor;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Reflector;

/**
 * MediaSync keeps Android's audio queue, AudioTrack writes and buffer callbacks. The playback head is the
 * presentation clock. Without an audio track the first picture anchors the clock to monotonic time.
 */
@Implements(MediaSync.class)
public class ShadowSimMediaSync {
  @RealObject private MediaSync real;
  private AudioTrack track;
  private SurfaceTarget.Producer output;
  private Input input;
  private float speed;
  private long originUs, startNs, queued, head;
  private boolean anchored, released;
  private SyncParams sync = new SyncParams().allowDefaults();
  private final Handler handler = new Handler(Looper.getMainLooper());
  private final Runnable render = this::render;
  private record Picture(long us, Bitmap bitmap) {}
  private final ArrayDeque<Picture> pictures = new ArrayDeque<>();

  @Implementation protected static void __staticInitializer__() {}
  @Implementation protected void native_setup() {}

  @Implementation
  protected synchronized void native_setAudioTrack(AudioTrack audio) {
    track = audio;
    resetClock();
  }

  @ForType(MediaSync.class)
  interface MediaSyncReflector {
    @Accessor("mAudioLock")
    Object getAudioLock();

    @Direct
    void createAudioThread();
  }

  /**
   * The framework starts its audio thread, then takes mAudioLock and waits for a notify with no condition: when the
   * thread is up first (a busy machine), the notify is lost and setAudioTrack never returns. With the lock held from
   * before the start, the thread cannot notify until the wait has let go of it.
   */
  @Implementation
  protected void createAudioThread() {
    MediaSyncReflector r = Reflector.reflector(MediaSyncReflector.class, real);
    synchronized (r.getAudioLock()) {
      r.createAudioThread();
    }
  }

  private void resetClock() {
    anchored = false;
    queued = 0;
    head = track == null ? 0 : Integer.toUnsignedLong(track.getPlaybackHeadPosition());
  }

  private long played() {
    return (Integer.toUnsignedLong(track.getPlaybackHeadPosition()) - head) & 0xffffffffL;
  }

  private long position() {
    return originUs + (track == null ? (long) ((System.nanoTime() - startNs) / 1000.0 * speed)
        : played() * 1000000L / track.getSampleRate());
  }

  @Implementation
  protected synchronized void native_updateQueuedAudioData(int bytes, long us) {
    if (track == null) return;
    originUs = us - queued * 1000000L / track.getSampleRate();
    queued += bytes / Math.max(1, track.getFormat().getFrameSizeInBytes());
    anchored = true;
    schedule();
  }

  @Implementation
  protected synchronized long native_getPlayTimeForPendingAudioFrames() {
    return track == null ? 0 : Math.max(2000, Math.min(40000, (queued - played()) * 1000000L / track.getSampleRate()));
  }

  @Implementation
  protected synchronized MediaTimestamp getTimestamp() {
    return anchored ? new MediaTimestamp(position(), System.nanoTime(), speed) : null;
  }

  @Implementation
  protected synchronized float native_setPlaybackParams(PlaybackParams params) {
    float next = params.allowDefaults().getSpeed();
    if (next != 0 && next != 1) throw new IllegalArgumentException("MediaSync supports pause and normal speed");
    if (track == null && anchored) {
      originUs = position();
      startNs = System.nanoTime();
    }
    if (track != null && anchored) {
      if (next == 0) track.pause();
      else track.play();
    }
    speed = next;
    schedule();
    return speed;
  }

  @Implementation protected synchronized PlaybackParams getPlaybackParams() {
    return new PlaybackParams().allowDefaults().setSpeed(speed);
  }
  @Implementation protected synchronized float native_setSyncParams(SyncParams params) {
    sync = params;
    return speed;
  }
  @Implementation protected synchronized SyncParams getSyncParams() { return sync; }

  @Implementation protected synchronized void native_setSurface(Surface surface) {
    output = surface == null ? null : new SurfaceTarget.Producer(surface);
  }

  @Implementation protected synchronized Surface createInputSurface() {
    if (output == null || input != null || released) throw new IllegalStateException();
    return input = new Input(this, new SurfaceTexture(false));
  }

  static final class Input extends Surface {
    final ShadowSimMediaSync owner;
    final SurfaceTexture texture;
    Input(ShadowSimMediaSync owner, SurfaceTexture texture) {
      super(texture);
      this.owner = owner;
      this.texture = texture;
    }
  }

  /** Whether a view shows what comes out: MediaSync hands each buffer on with its transform. */
  synchronized boolean shown() {
    SurfaceTarget t = output == null ? null : output.target();
    return t != null && t.view() != null;
  }

  /** The decoder reuses its buffers straight away. Keep at most four independent pending pictures. */
  synchronized void enqueue(Bitmap bitmap, long timestampNs) {
    if (released) return;
    long us = timestampNs / 1000;
    if (!anchored && track == null) {
      originUs = us;
      startNs = System.nanoTime();
      anchored = true;
    }
    if (pictures.size() == 4) pictures.removeFirst().bitmap.recycle();
    pictures.addLast(new Picture(us, bitmap.copy(Bitmap.Config.ARGB_8888, false)));
    schedule();
  }

  private void schedule() {
    handler.removeCallbacks(render);
    if (!pictures.isEmpty() && speed > 0 && anchored) handler.post(render);
  }

  private synchronized void render() {
    if (speed == 0 || !anchored || pictures.isEmpty()) return;
    long now = position();
    while (pictures.size() > 1 && pictures.peekFirst().us < now - 50000) pictures.removeFirst().bitmap.recycle();
    long delay = pictures.peekFirst().us - now;
    if (delay > 1000) {
      handler.postDelayed(render, Math.min(50, delay / 1000));
      return;
    }
    Bitmap b = pictures.removeFirst().bitmap;
    SurfaceTarget t = output == null ? null : output.target();
    if (t != null) t.post(b, InputSurface.NOW);
    if (t == null || !t.keeps()) b.recycle();
    schedule();
  }

  @Implementation protected synchronized void native_flush() {
    handler.removeCallbacks(render);
    while (!pictures.isEmpty()) pictures.removeFirst().bitmap.recycle();
    resetClock();
  }

  @Implementation protected synchronized void native_release() {
    released = true;
    track = null;
    output = null;
    native_flush();
    if (input != null) {
      input.release();
      input.texture.release();
      input = null;
    }
  }

  @Implementation protected void native_finalize() { native_release(); }
}
