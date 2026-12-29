package android.media.audiofx;

import java.util.Arrays;

/** Waveform and FFT capture API matching AOSP defaults (128..1024 samples, 20000 mHz, 44.1 kHz). */
public class Visualizer {
  public static final int SUCCESS = 0, ERROR = -1, ALREADY_EXISTS = -2, ERROR_NO_INIT = -3,
      ERROR_BAD_VALUE = -4, ERROR_INVALID_OPERATION = -5, ERROR_NO_MEMORY = -6, ERROR_DEAD_OBJECT = -7;
  public static final int SCALING_MODE_NORMALIZED = 0, SCALING_MODE_AS_PLAYED = 1;
  public static final int MEASUREMENT_MODE_NONE = 0, MEASUREMENT_MODE_PEAK_RMS = 1;
  public static final int STATE_UNINITIALIZED = 0, STATE_INITIALIZED = 1, STATE_ENABLED = 2;

  private int state = STATE_INITIALIZED;
  private int captureSize = 1024;
  private int scalingMode = SCALING_MODE_NORMALIZED;
  private int measurementMode = MEASUREMENT_MODE_NONE;
  private OnDataCaptureListener listener;

  public interface OnDataCaptureListener {
    void onWaveFormDataCapture(Visualizer visualizer, byte[] waveform, int samplingRate);
    void onFftDataCapture(Visualizer visualizer, byte[] fft, int samplingRate);
  }

  public static final class MeasurementPeakRms {
    public int mPeak;
    public int mRms;
  }

  public Visualizer(int audioSession) throws UnsupportedOperationException, RuntimeException {}

  public static int[] getCaptureSizeRange() { return new int[]{128, 1024}; }
  public static int getMaxCaptureRate() { return 20000; }

  private void checkState(String op) {
    if (state == STATE_UNINITIALIZED) throw new IllegalStateException(op + " called on uninitialized Visualizer.");
  }

  public synchronized void release() {
    state = STATE_UNINITIALIZED;
    listener = null;
  }

  public synchronized int setEnabled(boolean enabled) throws IllegalStateException {
    checkState("setEnabled()");
    state = enabled ? STATE_ENABLED : STATE_INITIALIZED;
    return SUCCESS;
  }

  public synchronized boolean getEnabled() {
    checkState("getEnabled()");
    return state == STATE_ENABLED;
  }

  public synchronized int setCaptureSize(int size) throws IllegalStateException {
    checkState("setCaptureSize()");
    if (state == STATE_ENABLED) throw new IllegalStateException("setCaptureSize() called while enabled");
    if (size < 128 || size > 1024 || (size & (size - 1)) != 0)
      throw new IllegalArgumentException("Invalid capture size " + size);
    captureSize = size;
    return SUCCESS;
  }

  public synchronized int getCaptureSize() throws IllegalStateException {
    checkState("getCaptureSize()");
    return captureSize;
  }

  public synchronized int setScalingMode(int mode) throws IllegalStateException {
    checkState("setScalingMode()");
    if (mode != SCALING_MODE_NORMALIZED && mode != SCALING_MODE_AS_PLAYED) return ERROR_BAD_VALUE;
    scalingMode = mode;
    return SUCCESS;
  }

  public synchronized int getScalingMode() throws IllegalStateException {
    checkState("getScalingMode()");
    return scalingMode;
  }

  public synchronized int setMeasurementMode(int mode) throws IllegalStateException {
    checkState("setMeasurementMode()");
    if (mode != MEASUREMENT_MODE_NONE && mode != MEASUREMENT_MODE_PEAK_RMS) return ERROR_BAD_VALUE;
    measurementMode = mode;
    return SUCCESS;
  }

  public synchronized int getMeasurementMode() throws IllegalStateException {
    checkState("getMeasurementMode()");
    return measurementMode;
  }

  public synchronized int getSamplingRate() throws IllegalStateException {
    checkState("getSamplingRate()");
    return 44100000;
  }

  public synchronized int getWaveForm(byte[] waveform) throws IllegalStateException {
    if (state != STATE_ENABLED) throw new IllegalStateException("getWaveForm() called in wrong state: " + state);
    if (waveform == null || waveform.length < captureSize) return ERROR_BAD_VALUE;
    Arrays.fill(waveform, 0, captureSize, (byte) 0x80);
    return SUCCESS;
  }

  public synchronized int getFft(byte[] fft) throws IllegalStateException {
    if (state != STATE_ENABLED) throw new IllegalStateException("getFft() called in wrong state: " + state);
    if (fft == null || fft.length < captureSize) return ERROR_BAD_VALUE;
    Arrays.fill(fft, 0, captureSize, (byte) 0);
    return SUCCESS;
  }

  public synchronized int getMeasurementPeakRms(MeasurementPeakRms measurement) {
    if (measurement == null) return ERROR_BAD_VALUE;
    if (state != STATE_ENABLED) throw new IllegalStateException("getMeasurementPeakRms() called in wrong state: " + state);
    measurement.mPeak = -9600;
    measurement.mRms = -9600;
    return SUCCESS;
  }

  public synchronized int setDataCaptureListener(OnDataCaptureListener listener, int rate, boolean waveform, boolean fft) {
    checkState("setDataCaptureListener()");
    if (listener != null && (rate <= 0 || rate > getMaxCaptureRate())) return ERROR_BAD_VALUE;
    this.listener = listener;
    return SUCCESS;
  }
}
