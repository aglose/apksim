package android.media;

import android.content.Context;
import android.os.Handler;
import android.util.Log;
import java.nio.ByteBuffer;
import java.util.List;
import java.util.Objects;

/** Simulated PCM capture backed by the engine's Microphone source. */
public class AudioRecord implements AudioRouting {
  public static final int ERROR = -1, ERROR_BAD_VALUE = -2, ERROR_DEAD_OBJECT = -6, ERROR_INVALID_OPERATION = -3,
      READ_BLOCKING = 0, READ_NON_BLOCKING = 1, RECORDSTATE_RECORDING = 3, RECORDSTATE_STOPPED = 1,
      STATE_INITIALIZED = 1, STATE_UNINITIALIZED = 0, SUCCESS = 0;

  private static int sessions = 300001;

  private final int source, rate, mask, encoding, channels, frameBytes, bufferFrames, sessionId;
  private int state = STATE_UNINITIALIZED;
  private int recordingState = RECORDSTATE_STOPPED;
  private AudioDeviceInfo preferred;

  private native int nativeInit(int sampleRate, int channelCount, int audioFormat);
  private native void nativeStart();
  private native void nativeStop();
  private native void nativeRelease();
  private native long nativeFrames();
  private native int nativeReadBytes(byte[] out, int offset, int size, boolean blocking);
  private native int nativeReadShorts(short[] out, int offset, int size, boolean blocking);
  private native int nativeReadFloats(float[] out, int offset, int size, boolean blocking);
  private native int nativeReadBuffer(ByteBuffer out, int size, boolean blocking);

  public AudioRecord(int audioSource, int sampleRateInHz, int channelConfig, int audioFormat, int bufferSizeInBytes)
      throws IllegalArgumentException {
    if (audioSource < 0) throw new IllegalArgumentException("Invalid audio source " + audioSource);
    if (sampleRateInHz != 0 && (sampleRateInHz < 4000 || sampleRateInHz > 768000))
      throw new IllegalArgumentException(sampleRateInHz + "Hz is not a supported sample rate.");
    int sampleBytes = AudioFormat.bytes(audioFormat);
    if (sampleBytes == 0)
      throw new IllegalArgumentException("Unsupported sample encoding " + audioFormat
          + ". Should be ENCODING_PCM_8BIT, ENCODING_PCM_16BIT, ENCODING_PCM_24BIT_PACKED, ENCODING_PCM_32BIT, or ENCODING_PCM_FLOAT.");
    source = audioSource;
    rate = sampleRateInHz == 0 ? 48000 : sampleRateInHz;
    mask = in(channelConfig);
    channels = Integer.bitCount(mask);
    if (channels == 0) throw new IllegalArgumentException("Unsupported channel configuration " + channelConfig);
    encoding = audioFormat;
    frameBytes = sampleBytes * channels;
    if (bufferSizeInBytes < 1 || bufferSizeInBytes % frameBytes != 0)
      throw new IllegalArgumentException("Invalid audio buffer size " + bufferSizeInBytes + " (frame size " + frameBytes + ")");
    bufferFrames = bufferSizeInBytes / frameBytes;
    int init = nativeInit(rate, channels, encoding);
    if (init == SUCCESS) {
      state = STATE_INITIALIZED;
      synchronized (AudioRecord.class) { sessionId = sessions += 8; }
    } else {
      sessionId = 0;
      Log.e("AudioRecord", "Error code " + init + " when initializing native AudioRecord object.");
    }
  }

  private static int in(int config) {
    if (config == AudioFormat.CHANNEL_IN_DEFAULT || config == AudioFormat.CHANNEL_CONFIGURATION_MONO)
      return AudioFormat.CHANNEL_IN_MONO;
    if (config == AudioFormat.CHANNEL_CONFIGURATION_STEREO) return AudioFormat.CHANNEL_IN_STEREO;
    return config;
  }

  public static int getMinBufferSize(int sampleRateInHz, int channelConfig, int audioFormat) {
    int bytes = AudioFormat.bytes(audioFormat), ch = Integer.bitCount(in(channelConfig));
    if (bytes == 0 || ch == 0 || sampleRateInHz < 4000 || sampleRateInHz > 768000) return ERROR_BAD_VALUE;
    return (sampleRateInHz * 40 + 999) / 1000 * bytes * ch;
  }

  public int getState() { return state; }
  public int getRecordingState() { return recordingState; }
  public int getAudioSource() { return source; }
  public int getSampleRate() { return rate; }
  public int getAudioFormat() { return encoding; }
  public int getChannelConfiguration() { return mask; }
  public int getChannelCount() { return channels; }
  public AudioFormat getFormat() { return new AudioFormat(encoding, rate, mask); }
  public int getAudioSessionId() { return sessionId; }

  public int getBufferSizeInFrames() {
    if (state != STATE_INITIALIZED) return 0;
    return bufferFrames;
  }

  public synchronized void startRecording() throws IllegalStateException {
    if (state != STATE_INITIALIZED)
      throw new IllegalStateException("startRecording() called on an uninitialized AudioRecord.");
    nativeStart();
    recordingState = RECORDSTATE_RECORDING;
  }

  public synchronized void stop() throws IllegalStateException {
    if (state != STATE_INITIALIZED)
      throw new IllegalStateException("stop() called on an uninitialized AudioRecord.");
    nativeStop();
    recordingState = RECORDSTATE_STOPPED;
  }

  public synchronized void release() {
    if (state == STATE_INITIALIZED) {
      nativeRelease();
      state = STATE_UNINITIALIZED;
      recordingState = RECORDSTATE_STOPPED;
    }
  }

  public int read(byte[] audioData, int offsetInBytes, int sizeInBytes) {
    return read(audioData, offsetInBytes, sizeInBytes, READ_BLOCKING);
  }

  public int read(byte[] audioData, int offsetInBytes, int sizeInBytes, int readMode) {
    if (state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    if ((readMode != READ_BLOCKING && readMode != READ_NON_BLOCKING) || audioData == null || offsetInBytes < 0
        || sizeInBytes < 0 || offsetInBytes + sizeInBytes < 0 || offsetInBytes + sizeInBytes > audioData.length)
      return ERROR_BAD_VALUE;
    if (sizeInBytes == 0) return 0;
    return nativeReadBytes(audioData, offsetInBytes, sizeInBytes, readMode == READ_BLOCKING);
  }

  public int read(short[] audioData, int offsetInShorts, int sizeInShorts) {
    return read(audioData, offsetInShorts, sizeInShorts, READ_BLOCKING);
  }

  public int read(short[] audioData, int offsetInShorts, int sizeInShorts, int readMode) {
    if (state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    if (encoding == AudioFormat.ENCODING_PCM_FLOAT) return ERROR_INVALID_OPERATION;
    if ((readMode != READ_BLOCKING && readMode != READ_NON_BLOCKING) || audioData == null || offsetInShorts < 0
        || sizeInShorts < 0 || offsetInShorts + sizeInShorts < 0 || offsetInShorts + sizeInShorts > audioData.length)
      return ERROR_BAD_VALUE;
    if (sizeInShorts == 0) return 0;
    return nativeReadShorts(audioData, offsetInShorts, sizeInShorts, readMode == READ_BLOCKING);
  }

  public int read(float[] audioData, int offsetInFloats, int sizeInFloats, int readMode) {
    if (state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    if (encoding != AudioFormat.ENCODING_PCM_FLOAT) return ERROR_INVALID_OPERATION;
    if ((readMode != READ_BLOCKING && readMode != READ_NON_BLOCKING) || audioData == null || offsetInFloats < 0
        || sizeInFloats < 0 || offsetInFloats + sizeInFloats < 0 || offsetInFloats + sizeInFloats > audioData.length)
      return ERROR_BAD_VALUE;
    if (sizeInFloats == 0) return 0;
    return nativeReadFloats(audioData, offsetInFloats, sizeInFloats, readMode == READ_BLOCKING);
  }

  public int read(ByteBuffer audioBuffer, int sizeInBytes) {
    return read(audioBuffer, sizeInBytes, READ_BLOCKING);
  }

  public int read(ByteBuffer audioBuffer, int sizeInBytes, int readMode) {
    if (state != STATE_INITIALIZED) return ERROR_INVALID_OPERATION;
    if ((readMode != READ_BLOCKING && readMode != READ_NON_BLOCKING) || audioBuffer == null || sizeInBytes < 0)
      return ERROR_BAD_VALUE;
    if (sizeInBytes == 0) return 0;
    return nativeReadBuffer(audioBuffer, sizeInBytes, readMode == READ_BLOCKING);
  }

  public int getTimestamp(AudioTimestamp outTimestamp, int timebase) {
    if (outTimestamp == null || (timebase != AudioTimestamp.TIMEBASE_MONOTONIC && timebase != AudioTimestamp.TIMEBASE_BOOTTIME))
      throw new IllegalArgumentException();
    if (state != STATE_INITIALIZED || recordingState != RECORDSTATE_RECORDING) return ERROR_INVALID_OPERATION;
    outTimestamp.framePosition = nativeFrames();
    outTimestamp.nanoTime = System.nanoTime();
    return SUCCESS;
  }

  @Override public boolean setPreferredDevice(AudioDeviceInfo deviceInfo) {
    if (deviceInfo != null && !deviceInfo.isSource()) return false;
    preferred = deviceInfo;
    return true;
  }
  @Override public AudioDeviceInfo getPreferredDevice() { return preferred; }
  @Override public AudioDeviceInfo getRoutedDevice() { return null; }
  @Override public List<AudioDeviceInfo> getRoutedDevices() { return List.of(); }
  @Override public void addOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener, Handler handler) {}
  @Override public void removeOnRoutingChangedListener(AudioRouting.OnRoutingChangedListener listener) {}
  public AudioRecordingConfiguration getActiveRecordingConfiguration() { return null; }
  public void setRecordPositionUpdateListener(OnRecordPositionUpdateListener listener) {}
  public void setRecordPositionUpdateListener(OnRecordPositionUpdateListener listener, Handler handler) {}
  public int setNotificationMarkerPosition(int markerInFrames) { return state == STATE_INITIALIZED ? SUCCESS : ERROR_INVALID_OPERATION; }
  public int setPositionNotificationPeriod(int periodInFrames) { return state == STATE_INITIALIZED ? SUCCESS : ERROR_INVALID_OPERATION; }

  public interface OnRecordPositionUpdateListener {
    void onMarkerReached(AudioRecord recorder);
    void onPeriodicNotification(AudioRecord recorder);
  }

  public static class Builder {
    private AudioFormat format;
    private AudioAttributes attributes;
    private int source = MediaRecorder.AudioSource.DEFAULT;
    private int bufferSize;

    public Builder setAudioSource(int source) throws IllegalArgumentException {
      if (source < 0) throw new IllegalArgumentException("Invalid audio source " + source);
      this.source = source;
      return this;
    }

    public Builder setAudioAttributes(AudioAttributes attributes) throws IllegalArgumentException {
      if (attributes == null) throw new IllegalArgumentException("Illegal null AudioAttributes argument");
      this.attributes = attributes;
      return this;
    }

    public Builder setAudioFormat(AudioFormat format) throws IllegalArgumentException {
      if (format == null) throw new IllegalArgumentException("Illegal null AudioFormat argument");
      this.format = format;
      return this;
    }

    public Builder setBufferSizeInBytes(int bufferSizeInBytes) throws IllegalArgumentException {
      if (bufferSizeInBytes <= 0) throw new IllegalArgumentException("Invalid buffer size " + bufferSizeInBytes);
      this.bufferSize = bufferSizeInBytes;
      return this;
    }

    public Builder setContext(Context context) { Objects.requireNonNull(context); return this; }
    public Builder setPrivacySensitive(boolean privacySensitive) { return this; }

    public AudioRecord build() throws UnsupportedOperationException {
      AudioFormat fmt = format != null ? format
          : new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
              .setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_IN_MONO).build();
      int enc = fmt.getEncoding() == AudioFormat.ENCODING_DEFAULT ? AudioFormat.ENCODING_PCM_16BIT : fmt.getEncoding();
      int sr = fmt.getSampleRate() == 0 ? 48000 : fmt.getSampleRate();
      int chMask = fmt.getChannelMask() == AudioFormat.CHANNEL_INVALID ? AudioFormat.CHANNEL_IN_MONO : fmt.getChannelMask();
      int min = getMinBufferSize(sr, chMask, enc);
      if (min <= 0) throw new UnsupportedOperationException("Cannot create AudioRecord: invalid format");
      int bytes = bufferSize > 0 ? bufferSize : min;
      AudioRecord record;
      try {
        record = new AudioRecord(source, sr, chMask, enc, bytes);
      } catch (IllegalArgumentException e) {
        throw new UnsupportedOperationException(e.getMessage());
      }
      if (record.getState() != STATE_INITIALIZED)
        throw new UnsupportedOperationException("Cannot create AudioRecord");
      return record;
    }
  }
}
