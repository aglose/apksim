package dev.apksim.video;

import android.content.Context;
import android.graphics.Bitmap;
import android.media.MediaRecorder;
import android.os.SystemClock;
import android.view.Surface;
import dev.apksim.Descriptors;
import dev.apksim.DesktopIpc;
import dev.apksim.Microphone;
import dev.apksim.PermissionGuards;
import java.io.File;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowMediaRecorder;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * MP4 recording on the simulated device. Its sound is what the simulated microphone hears (`--mic`, {@link MicTrack}), and
 * without one silence; never the host's microphone.
 */
@Implements(MediaRecorder.class)
public class ShadowSimMediaRecorder extends ShadowMediaRecorder {
  /** Those between start() and stop(), whatever they record. One that the app forgot is not here any more once it is collected. */
  private static final Set<ShadowSimMediaRecorder> STARTED = Collections.synchronizedSet(Collections.newSetFromMap(new WeakHashMap<>()));

  /**
   * What {@link #STARTED} hear, and where it is written. A track's thread goes on without its recorder: until that one's
   * finalizer has run, {@link #appEnds} finds it only here. Nothing in it is the app's, which would be kept with it.
   */
  private record Sound(String app, MicTrack track, Mp4Writer writer) {}
  private static final Set<Sound> SOUNDS = ConcurrentHashMap.newKeySet();

  @RealObject private MediaRecorder real;
  private Sound heard;
  private boolean cut;
  private String app;
  private boolean sound, video, paused;
  private int rotation;
  private Boolean privacy;
  private FileDescriptor fd;
  private String path;
  private long started, elapsed;
  private Mp4Writer writer;
  private Mp4Writer.Track pictures, audio;
  private H264Encoder encoder;
  private volatile MicTrack mic;
  private InputSurface surface, persistent;
  /** The app's monotonic clock at start(), and at the last resume(): see {@link #timeUs(long)}. */
  private long startedNanos;
  private boolean toldEarly;
  private final InputSurface.Taker taker = this::frame;
  private IOException failure;

  /** Whose it is. Without a Context of its own the framework gives the first app's, also in a desktop's other one. */
  @Implementation
  protected void __constructor__(Context context) {
    String now = DesktopIpc.currentPackage();
    app = now != null && context == RuntimeEnvironment.getApplication() ? now : DesktopIpc.callerPackage(context);
    Shadow.invokeConstructor(MediaRecorder.class, real, ClassParameter.from(Context.class, context));
  }

  protected boolean hasAudio() { return sound; }

  @Implementation protected void setOutputFile(File file) { setOutputFile(file.getPath()); }
  @Implementation protected void setOutputFile(String name) { super.setOutputFile(name); path = name; fd = null; }
  @Implementation protected void setOutputFile(FileDescriptor f) { super.setOutputFile(f); fd = f; path = null; }
  @Implementation protected void setAudioSource(int source) {
    if (Microphone.present() && !PermissionGuards.granted(android.Manifest.permission.RECORD_AUDIO, app))
      throw new RuntimeException("setAudioSource failed.");  // as android_media_MediaRecorder says it
    super.setAudioSource(source);
    sound = true;
  }
  @Implementation protected void setVideoSource(int source) { super.setVideoSource(source); video = true; }
  @Implementation protected void setPrivacySensitive(boolean value) { privacy = value; }
  @Implementation protected boolean isPrivacySensitive() {
    return privacy != null ? privacy : getAudioSource() == MediaRecorder.AudioSource.CAMCORDER
        || getAudioSource() == MediaRecorder.AudioSource.VOICE_COMMUNICATION;
  }
  @Implementation protected int getMaxAmplitude() {
    MicTrack m = mic;
    return m == null ? 0 : m.maxAmplitude();
  }

  @Implementation
  protected void setOrientationHint(int degrees) {
    if (degrees < 0 || degrees >= 360 || degrees % 90 != 0) throw new IllegalArgumentException("orientation");
    rotation = degrees;
  }

  @Implementation
  protected synchronized void prepare() {
    if (writer != null || cut) throw new IllegalStateException("already prepared");
    if (getOutputFormat() != MediaRecorder.OutputFormat.MPEG_4 && getOutputFormat() != MediaRecorder.OutputFormat.THREE_GPP)
      throw new UnsupportedOperationException("MediaRecorder needs MP4 or 3GP");
    if (!sound && !video) throw new IllegalStateException("no source");
    if (sound && getAudioEncoder() != 0 && getAudioEncoder() != MediaRecorder.AudioEncoder.AAC)
      throw new UnsupportedOperationException("MediaRecorder needs AAC");
    if (video && (getVideoSource() != MediaRecorder.VideoSource.SURFACE ||
        (getVideoEncoder() != 0 && getVideoEncoder() != MediaRecorder.VideoEncoder.H264)))
      throw new UnsupportedOperationException("MediaRecorder needs a Surface and H.264");
    try {
      if (fd == null && path == null) throw new IOException("no output file");
      writer = new Mp4Writer(fd == null ? path : Descriptors.path(fd), getOutputFormat() == MediaRecorder.OutputFormat.THREE_GPP);
      writer.rotation = rotation;
      if (video) {
        int w = getVideoWidth(), h = getVideoHeight();
        if (w < 16 || h < 16 || w > 4096 || h > 4096 || (w | h) % 2 != 0) throw new IllegalArgumentException("video size");
        encoder = openEncoder();
        if (encoder == null) throw new IOException("no H.264 encoder");
        pictures = new Mp4Writer.Track("video/avc", w, h, 0, 0, new byte[0][]);
        writer.tracks.add(pictures);
        if (persistent != null) (surface = persistent).take(taker, w, h);
      }
      if (sound) {
        int rate = getAudioSamplingRate() <= 0 ? 48000 : getAudioSamplingRate();
        int channels = getAudioChannels() <= 0 ? 1 : getAudioChannels();
        int index = java.util.List.of(96000,88200,64000,48000,44100,32000,24000,22050,16000,12000,11025,8000).indexOf(rate);
        if (index < 0 || channels > 2) throw new IllegalArgumentException("AAC sample rate or channel count");
        int config = 2 << 11 | index << 7 | channels << 3;
        audio = new Mp4Writer.Track("audio/mp4a-latm", 0, 0, rate, channels,
            new byte[][]{{(byte) (config >> 8), (byte) config}});
        writer.tracks.add(audio);
        if (hearsMicrophone(getAudioSource())) mic = MicTrack.open(writer, audio, getAudioEncodingBitRate());
      }
      writer.start();
      super.prepare();
    } catch (IOException | RuntimeException e) {
      clear();
      if (e instanceof IOException io) ShadowSimMediaRecorder.<RuntimeException>raise(io);
      else throw (RuntimeException) e;
    }
  }

  /** Not a call's sound, or what the device plays. As in art/kit's MediaRecorder. */
  private static boolean hearsMicrophone(int source) {
    return (source < MediaRecorder.AudioSource.VOICE_UPLINK || source > MediaRecorder.AudioSource.VOICE_CALL)
        && source != MediaRecorder.AudioSource.REMOTE_SUBMIX;
  }

  @SuppressWarnings("unchecked")
  private static <T extends Throwable> void raise(Throwable e) throws T { throw (T) e; }

  @Implementation
  protected synchronized Surface getSurface() {
    if (pictures == null) throw new IllegalStateException("no prepared video source");
    if (surface == null) surface = new InputSurface(taker, pictures.width, pictures.height);
    return surface.surface;
  }

  @Implementation
  protected synchronized void native_setInputSurface(Surface surface) {
    if (writer != null || cut) throw new IllegalStateException("already prepared");
    persistent = InputSurface.of(surface);
    if (persistent == null) throw new IllegalArgumentException("the Surface is released");
  }

  @Implementation
  protected synchronized void start() {
    if (writer == null || getState() == STATE_RECORDING) throw new IllegalStateException("not prepared");
    started = SystemClock.elapsedRealtimeNanos();
    startedNanos = System.nanoTime();
    super.start();
    STARTED.add(this);
    if (mic == null) return;
    mic.start();
    SOUNDS.add(heard = new Sound(app, mic, writer));  // not before: appEnds doesn't wait for this start()
  }

  /**
   * Ends the recordings that [pkg] (null: any app) has not stopped, as the end of its process does: a test is over, or it
   * crashed on a desktop or had its `process-death`. Their files are finished on return, as the app may open them again.
   */
  public static void appEnds(String pkg) {
    List<ShadowSimMediaRecorder> left;
    synchronized (STARTED) { left = new ArrayList<>(STARTED); }
    for (ShadowSimMediaRecorder r : left) if (pkg == null || pkg.equals(r.app)) r.cut();
    for (Sound s : SOUNDS) {  // of those that are collected
      if (pkg != null && !pkg.equals(s.app)) continue;
      try { s.track.stop(); } catch (IOException ignored) {}
      try { s.writer.close(); } catch (IOException ignored) {}
      SOUNDS.remove(s);
    }
  }

  /** For the app it goes on until its own stop(), which a service may still call: only nothing is written any more. */
  private synchronized void cut() {
    if (getState() != STATE_RECORDING || writer == null) return;
    cut = true;
    try { finishFile(); } catch (IOException ignored) {}  // nothing recorded yet
    closeFile();
  }

  private long timeUs() {
    return (elapsed + (paused ? 0 : SystemClock.elapsedRealtimeNanos() - started)) / 1000;
  }

  @Implementation protected synchronized void pause() {
    if (getState() != STATE_RECORDING) throw new IllegalStateException("not recording");
    if (!paused) {
      elapsed += SystemClock.elapsedRealtimeNanos() - started;
      if (mic != null) mic.turn();
    }
    paused = true;
  }

  @Implementation protected synchronized void resume() {
    if (getState() != STATE_RECORDING) throw new IllegalStateException("not recording");
    if (paused) {
      started = SystemClock.elapsedRealtimeNanos();
      startedNanos = System.nanoTime();
      if (mic != null) mic.turn();
    }
    paused = false;
  }

  private H264Encoder openEncoder() {
    int rate = getVideoEncodingBitRate();
    if (rate <= 0) rate = getVideoWidth() * getVideoHeight() * 6;
    return H264Encoder.open(getVideoWidth(), getVideoHeight(), Math.max(128, rate / 1000));
  }

  /**
   * Where in the movie a picture its producer gave a time belongs: how long after start() (or resume()) that is, less than 0 for one
   * from before. An app may read either of two clocks here, System.nanoTime() or the device's (SystemClock),
   * where a device has one: the picture's is the one it is nearer to.
   */
  private long timeUs(long ns) {
    if (ns == InputSurface.NOW) return timeUs();
    boolean nanos = Math.abs(ns - System.nanoTime()) < Math.abs(ns - SystemClock.elapsedRealtimeNanos());
    long since = ns - (nanos ? startedNanos : started);
    return since < 0 ? -1 : (elapsed + since) / 1000;
  }

  private synchronized void frame(Bitmap b, long timeNs) {
    if (surface == null || getState() != STATE_RECORDING || paused || cut || failure != null) return;
    long us = timeUs(timeNs);
    if (us < 0) {
      // As Android's recorder does ("skip-frames-before", MediaCodecSource): times that count from 0 record nothing.
      if (!toldEarly) System.err.println("[apksim] MediaRecorder: a picture with a time from before start() is left out, as on a device");
      toldEarly = true;
      return;
    }
    if (pictures.count > 0 && us <= pictures.pts[pictures.count - 1]) return;
    byte[] unit = encoder.encode(b, us, pictures.count == 0);
    // A real-time encoder can skip a frame to stay within its bit rate (an empty unit) or fail. A recording keeps every
    // picture, unlike FrameStream, so a new encoder starts at this one with a keyframe, over the bit rate if need be.
    if (unit == null || unit.length == 0) {
      encoder.close();
      encoder = openEncoder();
      if (encoder != null) unit = encoder.encode(b, us, true);
    }
    if (unit == null || unit.length < 2) { failure = new IOException("H.264 encode failed"); return; }
    byte[] data = Arrays.copyOfRange(unit, 1, unit.length);
    if (pictures.count == 0) pictures.csd = new byte[][]{data};
    try {
      synchronized (writer) {
        writer.write(pictures, data, us, unit[0] == 1);
      }
    } catch (IOException e) {
      failure = e;
    }
  }

  @Implementation
  protected void stop() {
    Surface own = ownSurface();
    try {
      finish();
    } finally {
      dropFrames(own);
    }
  }

  private synchronized void finish() {
    if (getState() != STATE_RECORDING) throw new IllegalStateException("not recording");
    try {
      if (!cut) finishFile();
    } catch (IOException e) {
      throw new RuntimeException("MediaRecorder.stop failed", e);
    } finally {
      clear();
      super.stop();
    }
  }

  private void finishFile() throws IOException {
    if (failure != null) throw failure;
    long us = Math.max(1, timeUs());
    if (pictures != null) {
      if (pictures.count == 0) throw new IOException("no video frames");
      pictures.endUs = Math.max(us, pictures.pts[pictures.count - 1] + 1);
    }
    if (audio != null) {
      MicTrack m = mic;
      mic = null;
      if (m != null) m.stop();
      long heardUs = audio.count * 1024000000L / audio.rate;
      // Silence after it, or all through without a microphone: an AAC-LC raw_data_block of 1024 samples, one single or
      // channel-pair element.
      byte[] silence = audio.channels == 1 ? new byte[]{1, 24, 32, 7} : new byte[]{33, 16, 4, 96, -116, 28};
      for (long i = audio.count; i * 1024000000L / audio.rate < us; i++)
        writer.write(audio, silence, i * 1024000000L / audio.rate, true);
      audio.endUs = Math.max(us, heardUs);
    }
    writer.stop();
  }

  @Implementation
  protected void reset() {
    Surface own = ownSurface();
    synchronized (this) {
      clear();
      super.reset();
    }
    dropFrames(own);
  }

  @Implementation
  protected void release() {
    Surface own = ownSurface();
    synchronized (this) {
      clear();
      super.release();
    }
    dropFrames(own);
  }

  /** The Surface made here (getSurface), or null. */
  private synchronized Surface ownSurface() {
    return surface == null || surface == persistent ? null : surface.surface;
  }

  /** Once [own] is closed: the pictures a Canvas drew into it. Without this object's lock, which a posted Canvas waits for. */
  private void dropFrames(Surface own) {
    if (own != null && ownSurface() != own) ShadowSimSurface.dropFrames(own);
  }

  /** An app that forgot it: the framework's finalize(). */
  @Implementation protected synchronized void native_finalize() { clear(); }

  private void closeFile() {
    if (mic != null) try { mic.stop(); } catch (IOException ignored) {}
    mic = null;
    if (encoder != null) encoder.close();
    encoder = null;
    if (writer != null) try { writer.close(); } catch (IOException ignored) {}
    writer = null;
    if (heard != null) SOUNDS.remove(heard);
    heard = null;
  }

  private void clear() {
    STARTED.remove(this);
    closeFile();
    if (surface != null && surface == persistent) surface.leave(taker);
    else if (surface != null) surface.close();
    surface = persistent = null;
    pictures = audio = null;
    fd = null;
    path = null;
    failure = null;
    privacy = null;
    elapsed = rotation = 0;
    paused = sound = video = toldEarly = cut = false;
  }
}
