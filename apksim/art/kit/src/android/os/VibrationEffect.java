package android.os;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Vibration effects and their fallback on a simple on/off motor. */
public abstract class VibrationEffect implements Parcelable {
  public static final int DEFAULT_AMPLITUDE = -1, EFFECT_CLICK = 0, EFFECT_DOUBLE_CLICK = 1, EFFECT_HEAVY_CLICK = 5,
      EFFECT_TICK = 2;
  private static final int ONCE = 1, WAVE = 2, PREDEFINED = 3, COMPOSED = 4, ENVELOPE = 5, REPEATING = 6;

  VibrationEffect() {}

  // The first word is the index to repeat in this array, or -1. Positive durations
  // drive the motor, negative ones pause it. A basic motor cannot play envelopes or primitives.
  final long[] motorPattern() {
    Made effect = (Made) this;
    switch (effect.kind) {
      case ONCE:
      case WAVE:
        long[] steps = new long[effect.times.length + 1];
        steps[0] = effect.repeat < 0 ? -1 : effect.repeat + 1;
        for (int i = 0; i < effect.times.length; i++)
          steps[i + 1] = effect.amplitudes[i] == 0 ? -effect.times[i] : effect.times[i];
        return steps;
      case PREDEFINED:
        // Approximate the framework's fallback pulses, without claiming hardware effect support.
        switch (effect.amplitudes[0]) {
          case EFFECT_CLICK: return new long[]{-1, 10};
          case EFFECT_DOUBLE_CLICK: return new long[]{-1, 10, -30, 10};
          case EFFECT_TICK: return new long[]{-1, 5};
          case EFFECT_HEAVY_CLICK: return new long[]{-1, 20};
          default: return null;
        }
      case REPEATING:
        long[] intro = effect.parts.length == 1 ? new long[]{-1} : effect.parts[0].motorPattern();
        long[] loop = effect.parts[effect.parts.length - 1].motorPattern();
        if (intro == null || loop == null) return null;
        long[] joined = Arrays.copyOf(intro, intro.length + loop.length - 1);
        joined[0] = intro.length;
        System.arraycopy(loop, 1, joined, intro.length, loop.length - 1);
        return joined;
      default: return null;
    }
  }

  /** Every kind of effect: what it is made of as plain numbers. */
  private static final class Made extends VibrationEffect {
    final int kind, repeat;
    final long[] times;
    final int[] amplitudes;
    final float[] shape;
    final VibrationEffect[] parts;
    Made(int kind, long[] times, int[] amplitudes, int repeat, float[] shape, VibrationEffect... parts) {
      this.kind = kind;
      this.times = times;
      this.amplitudes = amplitudes;
      this.repeat = repeat;
      this.shape = shape;
      this.parts = parts;
    }
    @Override public void writeToParcel(Parcel p, int f) {
      p.writeInt(kind);
      p.writeLongArray(times);
      p.writeIntArray(amplitudes);
      p.writeInt(repeat);
      p.writeFloatArray(shape);
      p.writeTypedArray(parts, f);
    }
    @Override public boolean equals(Object o) {
      if (!(o instanceof Made)) return false;
      Made m = (Made) o;
      return kind == m.kind && repeat == m.repeat && Arrays.equals(times, m.times) && Arrays.equals(amplitudes, m.amplitudes) && Arrays.equals(shape, m.shape)
          && Arrays.equals(parts, m.parts);
    }
    @Override public int hashCode() { return Arrays.hashCode(times) * 31 + Arrays.hashCode(amplitudes) + kind * 7 + repeat + Arrays.hashCode(shape) + Arrays.hashCode(parts); }
    @Override public String toString() {
      return "VibrationEffect{kind=" + new String[]{"", "OneShot", "Waveform", "Predefined", "Composition", "Envelope", "Repeating"}[kind]
          + (times == null ? "" : ", timings=" + Arrays.toString(times)) + (amplitudes == null ? "" : ", amplitudes=" + Arrays.toString(amplitudes))
          + (kind == WAVE ? ", repeat=" + repeat : "") + (shape == null ? "" : ", shape=" + Arrays.toString(shape)) + (parts.length == 0 ? "" : ", parts=" + Arrays.toString(parts)) + "}";
    }
  }

  public static final Creator<VibrationEffect> CREATOR = new Creator<VibrationEffect>() {
    @Override public VibrationEffect createFromParcel(Parcel p) {
      int kind = p.readInt();
      long[] times = p.createLongArray();
      int[] amplitudes = p.createIntArray();
      int repeat = p.readInt();
      return new Made(kind, times, amplitudes, repeat, p.createFloatArray(), p.createTypedArray(CREATOR));
    }
    @Override public VibrationEffect[] newArray(int size) { return new VibrationEffect[size]; }
  };
  @Override public int describeContents() { return 0; }

  public static VibrationEffect createOneShot(long ms, int amplitude) {
    if (amplitude == 0) throw new IllegalArgumentException("amplitude must either be DEFAULT_AMPLITUDE, or between 1 and 255 inclusive (amplitude=" + amplitude + ")");
    return check(new Made(ONCE, new long[]{ms}, new int[]{amplitude}, -1, null));
  }
  public static VibrationEffect createWaveform(long[] times, int repeat) {
    int[] amplitudes = new int[times.length];
    for (int i = 1; i < amplitudes.length; i += 2) amplitudes[i] = DEFAULT_AMPLITUDE;
    return createWaveform(times, amplitudes, repeat);
  }
  public static VibrationEffect createWaveform(long[] times, int[] amplitudes, int repeat) {
    if (times.length != amplitudes.length)
      throw new IllegalArgumentException("timing and amplitude arrays must be of equal length (timings.length=" + times.length + ", amplitudes.length=" + amplitudes.length + ")");
    return check(new Made(WAVE, times.clone(), amplitudes.clone(), repeat, null));
  }
  private static VibrationEffect check(Made m) {
    long sum = 0;
    for (long t : m.times) {
      if (t < 0) throw new IllegalArgumentException("Durations must all be >= 0, got " + t);
      sum += t;
    }
    if (sum == 0) throw new IllegalArgumentException("at least one timing must be non-zero (timings=" + Arrays.toString(m.times) + ")");
    for (int a : m.amplitudes) if (a < -1 || a > 255) throw new IllegalArgumentException("amplitude is out of range of [0.000000, 1.000000] (too " + (a < 0 ? "low)" : "high)"));
    if (m.repeat < -1 || m.repeat >= m.times.length) 
      throw new IllegalArgumentException("repeat index must be within the bounds of the segments (segments.length=" + m.times.length + ", index=" + m.repeat + ") is out of range of [0, "
          + (m.times.length - 1) + "] (too " + (m.repeat < 0 ? "low)" : "high)"));
    return m;
  }
  public static VibrationEffect createPredefined(int effect) {
    if (effect < 0 || effect > 21) throw new IllegalArgumentException("Unknown prebaked effect type (value=" + effect + ")");
    return new Made(PREDEFINED, null, new int[]{effect}, -1, null);
  }
  public static VibrationEffect createRepeatingEffect(VibrationEffect effect) { return new Made(REPEATING, null, null, 0, null, java.util.Objects.requireNonNull(effect)); }
  public static VibrationEffect createRepeatingEffect(VibrationEffect first, VibrationEffect effect) {
    return new Made(REPEATING, null, null, 1, null, java.util.Objects.requireNonNull(first), java.util.Objects.requireNonNull(effect));
  }
  public static Composition startComposition() { return new Composition(); }

  public static final class Composition {
    public static final int DELAY_TYPE_PAUSE = 0, DELAY_TYPE_RELATIVE_START_OFFSET = 1, PRIMITIVE_CLICK = 1,
        PRIMITIVE_LOW_TICK = 8, PRIMITIVE_QUICK_FALL = 6, PRIMITIVE_QUICK_RISE = 4, PRIMITIVE_SLOW_RISE = 5,
        PRIMITIVE_SPIN = 3, PRIMITIVE_THUD = 2, PRIMITIVE_TICK = 7;
    private final List<float[]> parts = new ArrayList<>();
    Composition() {}
    public Composition addPrimitive(int id) { return addPrimitive(id, 1, 0); }
    public Composition addPrimitive(int id, float scale) { return addPrimitive(id, scale, 0); }
    public Composition addPrimitive(int id, float scale, int delay) { return addPrimitive(id, scale, delay, DELAY_TYPE_PAUSE); }
    public Composition addPrimitive(int id, float scale, int delay, int type) {
      if (id < 0 || id > PRIMITIVE_LOW_TICK) throw new IllegalArgumentException("primitiveId must be within the range of supported primitives (value=" + id + ")");
      if (!(scale >= 0 && scale <= 1)) throw new IllegalArgumentException("scale must be between 0 and 1 inclusive (value=" + scale + ")");
      if (delay < 0) throw new IllegalArgumentException("primitive delay should be >= 0");
      parts.add(new float[]{id, scale, delay, type});
      return this;
    }
    public VibrationEffect compose() {
      if (parts.isEmpty()) throw new IllegalStateException("Composition must have at least one element to compose.");
      return new Made(COMPOSED, null, null, -1, flat(parts));
    }
  }
  static float[] flat(List<float[]> parts) {
    float[] out = new float[parts.size() * parts.get(0).length];
    for (int i = 0; i < out.length; i++) out[i] = parts.get(i / parts.get(0).length)[i % parts.get(0).length];
    return out;
  }
  private static void point(List<float[]> parts, float intensity, float at, long ms) {
    if (!(intensity >= 0 && intensity <= 1)) throw new IllegalArgumentException("intensity must be between 0 and 1 inclusive (value=" + intensity + ")");
    if (ms <= 0) throw new IllegalArgumentException("durationMillis must be > 0 (value=" + ms + ")");
    parts.add(new float[]{intensity, at, ms});
  }
  private static VibrationEffect envelope(List<float[]> parts, float first) {
    if (parts.isEmpty()) throw new IllegalStateException("Expected at least one control point to build an effect.");
    float[] shape = Arrays.copyOf(flat(parts), parts.size() * 3 + 1);
    shape[shape.length - 1] = first;
    return new Made(ENVELOPE, null, null, -1, shape);
  }
  public static final class WaveformEnvelopeBuilder {
    private final List<float[]> parts = new ArrayList<>();
    private float first;
    public WaveformEnvelopeBuilder() {}
    public WaveformEnvelopeBuilder setInitialFrequencyHz(float hz) { first = hz; return this; }
    public WaveformEnvelopeBuilder addControlPoint(float amplitude, float hz, long ms) { point(parts, amplitude, hz, ms); return this; }
    public VibrationEffect build() { return envelope(parts, first); }
  }
  public static final class BasicEnvelopeBuilder {
    private final List<float[]> parts = new ArrayList<>();
    private float first;
    public BasicEnvelopeBuilder() {}
    public BasicEnvelopeBuilder setInitialSharpness(float sharpness) { first = sharpness; return this; }
    public BasicEnvelopeBuilder addControlPoint(float intensity, float sharpness, long ms) { point(parts, intensity, sharpness, ms); return this; }
    public VibrationEffect build() {
      if (!parts.isEmpty() && parts.get(parts.size() - 1)[0] != 0) throw new IllegalStateException("Basic envelope effects must end at a zero intensity control point.");
      return envelope(parts, first);
    }
  }
}
