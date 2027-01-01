package android.media;

import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;

/** Synchronizes audio playback on an AudioTrack and optional video output to a Surface. */
public final class MediaSync {
  public static final int MEDIASYNC_ERROR_AUDIOTRACK_FAIL = 1, MEDIASYNC_ERROR_SURFACE_FAIL = 2;

  public abstract static class Callback {
    public abstract void onAudioBufferConsumed(MediaSync sync, ByteBuffer audioBuffer, int bufferId);
  }

  public interface OnErrorListener {
    void onError(MediaSync sync, int what, int extra);
  }

  private static final class AudioItem {
    final ByteBuffer buffer;
    final int id;
    final long presentationTimeUs;

    AudioItem(ByteBuffer buffer, int id, long presentationTimeUs) {
      this.buffer = buffer;
      this.id = id;
      this.presentationTimeUs = presentationTimeUs;
    }
  }

  private final Object lock = new Object();
  private final ArrayDeque<AudioItem> audioQueue = new ArrayDeque<>();
  private AudioTrack track;
  private Surface outputSurface;
  private Callback callback;
  private Handler callbackHandler;
  private OnErrorListener errorListener;
  private Handler errorHandler;
  private float speed = 0.0f;
  private SyncParams syncParams = new SyncParams().allowDefaults();
  private long originUs, startNs, queuedFrames, baseHead;
  private boolean anchored, released;
  private Thread audioThread;

  public MediaSync() {}

  public void setCallback(Callback cb, Handler handler) {
    synchronized (lock) {
      callback = cb;
      if (cb == null) {
        callbackHandler = null;
      } else if (handler != null) {
        callbackHandler = handler;
      } else {
        Looper looper = Looper.myLooper();
        if (looper == null) looper = Looper.getMainLooper();
        callbackHandler = looper != null ? new Handler(looper) : null;
      }
    }
  }

  public void setOnErrorListener(OnErrorListener listener, Handler handler) {
    synchronized (lock) {
      errorListener = listener;
      if (listener == null) {
        errorHandler = null;
      } else if (handler != null) {
        errorHandler = handler;
      } else {
        Looper looper = Looper.myLooper();
        if (looper == null) looper = Looper.getMainLooper();
        errorHandler = looper != null ? new Handler(looper) : null;
      }
    }
  }

  public void setSurface(Surface surface) {
    synchronized (lock) {
      outputSurface = ImageWriter.producer(surface);
    }
  }

  public Surface createInputSurface() {
    synchronized (lock) {
      if (released || outputSurface == null) throw new IllegalStateException("Surface not set");
      return outputSurface;
    }
  }

  public void setAudioTrack(AudioTrack audioTrack) {
    synchronized (lock) {
      if (released) throw new IllegalStateException("MediaSync released");
      track = audioTrack;
      resetClockLocked();
      if (audioTrack != null && audioThread == null) {
        audioThread = new Thread(this::audioLoop, "apksim-mediasync-audio");
        audioThread.setDaemon(true);
        audioThread.start();
      }
      lock.notifyAll();
    }
  }

  private void resetClockLocked() {
    anchored = false;
    queuedFrames = 0L;
    baseHead = track == null ? 0L : Integer.toUnsignedLong(track.getPlaybackHeadPosition());
    startNs = System.nanoTime();
  }

  private long playedLocked() {
    if (track == null) return 0L;
    return (Integer.toUnsignedLong(track.getPlaybackHeadPosition()) - baseHead) & 0xffffffffL;
  }

  private long positionUsLocked() {
    if (track == null) {
      return originUs + (long) ((System.nanoTime() - startNs) / 1000.0 * speed);
    }
    int sr = Math.max(1, track.getSampleRate());
    return originUs + playedLocked() * 1_000_000L / sr;
  }

  public void queueAudio(ByteBuffer audioData, int bufferId, long presentationTimeUs) {
    if (audioData == null) throw new IllegalArgumentException("audioData is null");
    synchronized (lock) {
      if (released) throw new IllegalStateException("MediaSync released");
      if (track == null) throw new IllegalStateException("AudioTrack is NOT set");
      audioQueue.addLast(new AudioItem(audioData, bufferId, presentationTimeUs));
      lock.notifyAll();
    }
  }

  public void setPlaybackParams(PlaybackParams params) {
    if (params == null) throw new IllegalArgumentException("params is null");
    float next = params.allowDefaults().getSpeed();
    if (next != 0.0f && next != 1.0f)
      throw new IllegalArgumentException("MediaSync supports pause and normal speed");
    synchronized (lock) {
      if (released) throw new IllegalStateException("MediaSync released");
      if (track == null && anchored) {
        originUs = positionUsLocked();
        startNs = System.nanoTime();
      }
      speed = next;
      if (track != null) {
        if (next == 0.0f) {
          if (track.getPlayState() == AudioTrack.PLAYSTATE_PLAYING) track.pause();
        } else {
          if (track.getState() == AudioTrack.STATE_INITIALIZED && track.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) {
            track.play();
          }
        }
      }
      lock.notifyAll();
    }
  }

  public PlaybackParams getPlaybackParams() {
    synchronized (lock) {
      return new PlaybackParams().setSpeed(speed).setPitch(1.0f)
          .setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL);
    }
  }

  public void setSyncParams(SyncParams params) {
    if (params == null) throw new IllegalArgumentException("params is null");
    synchronized (lock) {
      syncParams = params;
    }
  }

  public SyncParams getSyncParams() {
    synchronized (lock) {
      return syncParams;
    }
  }

  public MediaTimestamp getTimestamp() {
    synchronized (lock) {
      if (!anchored) return null;
      return new MediaTimestamp(positionUsLocked(), System.nanoTime(), speed);
    }
  }

  public void flush() {
    synchronized (lock) {
      audioQueue.clear();
      if (track != null && track.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) track.flush();
      resetClockLocked();
      lock.notifyAll();
    }
  }

  public void release() {
    Thread t;
    synchronized (lock) {
      if (released) return;
      released = true;
      audioQueue.clear();
      track = null;
      outputSurface = null;
      callback = null;
      callbackHandler = null;
      errorListener = null;
      errorHandler = null;
      t = audioThread;
      audioThread = null;
      lock.notifyAll();
    }
    if (t != null && t != Thread.currentThread()) {
      t.interrupt();
      try { t.join(1000); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    }
  }

  private void audioLoop() {
    while (true) {
      AudioItem item;
      AudioTrack target;
      synchronized (lock) {
        while (!released && (speed <= 0.0f || track == null || audioQueue.isEmpty())) {
          try { lock.wait(25); }
          catch (InterruptedException e) {
            if (released) return;
          }
        }
        if (released) return;
        item = audioQueue.peekFirst();
        target = track;
        if (target.getState() == AudioTrack.STATE_INITIALIZED && target.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) {
          target.play();
        }
      }
      int remaining = item.buffer.remaining();
      int written = remaining > 0 ? target.write(item.buffer, remaining, AudioTrack.WRITE_NON_BLOCKING) : 0;
      if (written < 0) {
        synchronized (lock) {
          audioQueue.pollFirst();
        }
        notifyError(MEDIASYNC_ERROR_AUDIOTRACK_FAIL, written);
        continue;
      }
      boolean consumed = false;
      Callback cb = null;
      Handler h = null;
      synchronized (lock) {
        if (released || track != target) continue;
        if (written > 0 || remaining == 0) {
          int frameSize = Math.max(1, target.getChannelCount() * AudioFormat.bytes(target.getAudioFormat()));
          int sr = Math.max(1, target.getSampleRate());
          if (!anchored) {
            originUs = item.presentationTimeUs - queuedFrames * 1_000_000L / sr;
            anchored = true;
          }
          queuedFrames += written / frameSize;
        }
        if (!item.buffer.hasRemaining()) {
          if (audioQueue.peekFirst() == item) audioQueue.pollFirst();
          consumed = true;
          cb = callback;
          h = callbackHandler;
        } else {
          try { lock.wait(5); } catch (InterruptedException e) { if (released) return; }
        }
      }
      if (consumed && cb != null) {
        final Callback finalCb = cb;
        final AudioItem finalItem = item;
        Runnable task = () -> finalCb.onAudioBufferConsumed(this, finalItem.buffer, finalItem.id);
        if (h != null) h.post(task);
        else task.run();
      }
    }
  }

  private void notifyError(int what, int extra) {
    OnErrorListener l;
    Handler h;
    synchronized (lock) {
      l = errorListener;
      h = errorHandler;
    }
    if (l != null) {
      Runnable task = () -> l.onError(this, what, extra);
      if (h != null) h.post(task);
      else task.run();
    }
  }
}
