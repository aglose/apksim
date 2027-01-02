package dev.apksim;

import android.media.AudioFormat;
import android.media.AudioRecord;
import android.os.Parcel;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.concurrent.atomic.AtomicReference;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowAudioRecord;
import org.robolectric.shadows.ShadowAudioRecord.AudioRecordSource;
import org.robolectric.shadows.ShadowAudioRecord.AudioRecordSourceProvider;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * AudioRecord on the simulated microphone ({@link Microphone}, `--mic`). It needs RECORD_AUDIO, as on a device, takes 16-bit
 * and float PCM, and a blocking read lasts as long as what it reads. Without `--mic` it is what Robolectric's shadow made
 * it: it initializes, and a read answers the length it was asked for and leaves the buffer alone. That class is final, so
 * this one stands in its place and asks it for its source: one a test set with ShadowAudioRecord.setSource wins.
 */
@Implements(AudioRecord.class)
public class ShadowSimAudioRecord {
  // AudioRecord's own codes for a native_setup that failed; it says so and stays STATE_UNINITIALIZED.
  private static final int SETUP_INVALID_FORMAT = -18;
  private static final int SETUP_NATIVE_INIT_FAILED = -20;

  @RealObject private AudioRecord real;
  private volatile Microphone.Capture capture;

  @Implementation
  protected static int native_get_min_buff_size(int rate, int channels, int encoding) {
    return ReflectionHelpers.callStaticMethod(ShadowAudioRecord.class, "native_get_min_buff_size",
        ClassParameter.from(int.class, rate), ClassParameter.from(int.class, channels), ClassParameter.from(int.class, encoding));
  }

  @Implementation
  protected int native_setup(Object weakThis, Object attributes, int[] rate, Object channelMasks, int encoding, int bufferBytes,
      int[] session, Parcel attribution, long record, int sharedHistoryMs, int halFlags) {
    if (!Microphone.present()) return AudioRecord.SUCCESS;
    if (!PermissionGuards.granted(android.Manifest.permission.RECORD_AUDIO, DesktopIpc.callerPackage(null))) {
      return SETUP_NATIVE_INIT_FAILED;
    }
    if (encoding != AudioFormat.ENCODING_PCM_16BIT && encoding != AudioFormat.ENCODING_PCM_FLOAT) return SETUP_INVALID_FORMAT;
    if (rate[0] == AudioFormat.SAMPLE_RATE_UNSPECIFIED) rate[0] = AudioDevices.SAMPLE_RATE;
    return AudioRecord.SUCCESS;
  }

  @Implementation
  protected int native_get_buffer_size_in_frames() {
    if (!Microphone.present()) return 0;
    int bytes = ReflectionHelpers.getField(real, "mNativeBufferSizeInBytes");
    return bytes / (real.getChannelCount() * sampleBytes());
  }

  @Implementation
  protected int native_start(int syncEvent, int sessionId) {
    if (Microphone.present()) {
      if (capture == null) capture = new Microphone.Capture(real.getSampleRate(), real.getChannelCount(), real.getAudioFormat());
      capture.start();
    }
    return AudioRecord.SUCCESS;
  }

  @Implementation
  protected void native_stop() {
    Microphone.Capture c = capture;
    if (c != null) c.stop();
  }

  @Implementation
  protected void native_release() {
    native_stop();
  }

  @Implementation
  protected boolean native_setInputDevice(int id) {
    return true;
  }

  @Implementation
  protected int native_read_in_byte_array(byte[] out, int offset, int size, boolean blocking) {
    AudioRecordSource set = set();
    if (set != null) return set.readInByteArray(out, offset, size, blocking);
    return hear(ByteBuffer.wrap(out, offset, size).slice(), size, blocking);
  }

  @Implementation
  protected int native_read_in_short_array(short[] out, int offset, int size, boolean blocking) {
    AudioRecordSource set = set();
    if (set != null) return set.readInShortArray(out, offset, size, blocking);
    ByteBuffer b = ByteBuffer.allocate(size * 2).order(ByteOrder.LITTLE_ENDIAN);
    int n = hear(b, size * 2, blocking) / 2;
    b.asShortBuffer().get(out, offset, n);
    return n;
  }

  @Implementation
  protected int native_read_in_float_array(float[] out, int offset, int size, boolean blocking) {
    AudioRecordSource set = set();
    if (set != null) return set.readInFloatArray(out, offset, size, blocking);
    ByteBuffer b = ByteBuffer.allocate(size * 4).order(ByteOrder.LITTLE_ENDIAN);
    int n = hear(b, size * 4, blocking) / 4;
    b.asFloatBuffer().get(out, offset, n);
    return n;
  }

  /** As AudioRecord documents: written from the buffer's first byte whatever its position, which stays, and 0 for one that is not direct. */
  @Implementation
  protected int native_read_in_direct_buffer(Object out, int size, boolean blocking) {
    ByteBuffer b = ((ByteBuffer) out).duplicate();
    AudioRecordSource set = set();
    if (set != null) return set.readInDirectBuffer(b, size, blocking);
    if (!b.isDirect()) return 0;
    b.clear();
    return hear(b, Math.min(size, b.capacity()), blocking);
  }

  private int hear(ByteBuffer out, int bytes, boolean blocking) {
    Microphone.Capture c = capture;
    return c == null ? 0 : c.read(out.order(ByteOrder.LITTLE_ENDIAN), bytes, blocking);  // null: never started
  }

  private int sampleBytes() {
    return real.getAudioFormat() == AudioFormat.ENCODING_PCM_FLOAT ? 4 : 2;
  }

  /** Robolectric's source: the one a test set, or without a microphone its default. Null when the microphone answers. */
  private AudioRecordSource set() {
    AtomicReference<AudioRecordSourceProvider> provider = ReflectionHelpers.getStaticField(ShadowAudioRecord.class, "audioRecordSourceProvider");
    AudioRecordSource source = provider.get().get(real);
    boolean unset = source == ReflectionHelpers.<AudioRecordSource>getStaticField(ShadowAudioRecord.class, "DEFAULT_SOURCE");
    return unset && Microphone.present() ? null : source;
  }
}
