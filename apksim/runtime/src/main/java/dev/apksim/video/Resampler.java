package dev.apksim.video;

/**
 * Any sample rate to 48 kHz, for Opus ({@link OpusTap}): a windowed-sinc filter (Blackman, 64 taps at the input's rate
 * when upsampling, wider when downsampling), its cutoff at 90% of the lower rate's Nyquist frequency. Output sample j is
 * the input at position j * rate / 48000 exactly (the filter is centred on it), so a stream's timeline is the same at
 * both rates: no delay to take out of timestamps, only {@link #HALF} input samples held back until {@link #drain}.
 * Rational ratios with up to 4096 phases (44.1, 22.05, 11.025, 32, 16, 8 kHz...) use a table of each phase's taps,
 * made once per rate (a stream starts at each sound: {@link OpusTap}); others compute them per output sample.
 */
final class Resampler {
  static final int OUT = 48_000;
  /** Taps on each side of the centre, at the lower of the two rates. */
  static final int HALF = 32;
  /** Tables by input rate, read-only once made; a few rates at most in practice, and no more than {@link #TABLES} kept. */
  private static final java.util.concurrent.ConcurrentHashMap<Integer, float[]> TABLE_CACHE = new java.util.concurrent.ConcurrentHashMap<>();
  private static final int TABLES = 16;

  private final int rate;
  private final int channels;
  private final int half;  // taps on each side, in input samples
  private final double fc;  // cutoff, as a fraction of the input's Nyquist frequency
  private final int phases;  // L of the ratio L/M, or 0 when the taps are computed per output
  private final long step;  // M: input samples per L outputs (phases > 0)
  private final float[] table;  // phases x (2 * half) taps
  private final float[] taps;
  // Input not yet consumed, interleaved; buf[0] is input sample [base] (negative at the start: the zeros before it).
  private float[] buf;
  private int len;  // frames in buf
  private long base;
  private long produced;  // outputs so far
  private long pushed;  // input frames so far

  Resampler(int rate, int channels) {
    this.rate = rate;
    this.channels = channels;
    double ratio = Math.min(1.0, (double) OUT / rate);
    this.fc = 0.9 * ratio;
    this.half = (int) Math.ceil(HALF / ratio);
    this.taps = new float[2 * half];
    long g = gcd(OUT, rate);
    long l = OUT / g;
    if (l <= 4096) {
      phases = (int) l;
      step = rate / g;
      float[] cached = TABLE_CACHE.get(rate);
      if (cached == null) {
        cached = new float[phases * 2 * half];
        float[] t = new float[2 * half];
        for (int p = 0; p < phases; p++) {
          fill((double) p / phases, t);
          System.arraycopy(t, 0, cached, p * 2 * half, 2 * half);
        }
        if (TABLE_CACHE.size() < TABLES) TABLE_CACHE.putIfAbsent(rate, cached);
      }
      table = cached;
    } else {
      phases = 0;
      step = 0;
      table = null;
    }
    buf = new float[Math.max(4096, 4 * half) * channels];
    len = half - 1;  // zeros before the first sample, so output 0 is centred on input 0
    base = -(half - 1);
  }

  private static long gcd(long a, long b) {
    while (b != 0) {
      long t = a % b;
      a = b;
      b = t;
    }
    return a;
  }

  /** Taps k = 0 .. 2*half-1 for inputs (i - half + 1 + k), the output being at position i + frac. */
  private void fill(double frac, float[] out) {
    double sum = 0;
    for (int k = 0; k < 2 * half; k++) {
      double x = (k - half + 1) - frac;  // input position minus the output's
      double t = x / half;
      double w = Math.abs(t) >= 1 ? 0 : 0.42 + 0.5 * Math.cos(Math.PI * t) + 0.08 * Math.cos(2 * Math.PI * t);
      double s = x == 0 ? 1 : Math.sin(Math.PI * fc * x) / (Math.PI * fc * x);
      out[k] = (float) (fc * s * w);
      sum += out[k];
    }
    for (int k = 0; k < 2 * half; k++) out[k] /= (float) sum;  // unity gain at DC, whatever the phase
  }

  interface Sink {
    /** One output frame: [channels] samples from out[0]. */
    void frame(float[] out);
  }

  private final float[] frame = new float[2];

  /** [frames] interleaved 16-bit frames of [pcm] in; every output they complete goes to [sink]. */
  void push(short[] pcm, int frames, Sink sink) {
    ensure(frames);
    for (int i = 0, o = len * channels; i < frames * channels; i++) buf[o + i] = pcm[i];
    len += frames;
    pushed += frames;
    produce(sink);
  }

  /** The outputs the input so far still owes (its last {@link #HALF} samples' worth), zeros after it filling the taps. */
  void drain(Sink sink) {
    long owed = (pushed * OUT + rate - 1) / rate;  // outputs at positions before the end of the input
    while (produced < owed) {
      ensure(half);
      java.util.Arrays.fill(buf, len * channels, (len + half) * channels, 0f);
      len += half;
      produce(sink, owed);
    }
  }

  private void ensure(int frames) {
    if ((len + frames) * channels > buf.length) buf = java.util.Arrays.copyOf(buf, Math.max(buf.length * 2, (len + frames) * channels));
  }

  private void produce(Sink sink) {
    produce(sink, Long.MAX_VALUE);
  }

  private void produce(Sink sink, long limit) {
    while (produced < limit) {
      long num = produced * rate;  // the output's position times OUT
      long i = num / OUT;
      if (i + half >= base + len) break;  // the taps after it are not in yet
      float[] t;
      int off;
      if (phases > 0) {
        t = table;
        off = (int) ((produced * step) % phases) * 2 * half;
      } else {
        fill((double) (num % OUT) / OUT, taps);
        t = taps;
        off = 0;
      }
      int first = (int) (i - half + 1 - base);
      for (int c = 0; c < channels; c++) {
        float acc = 0;
        for (int k = 0, b = first * channels + c; k < 2 * half; k++, b += channels) acc += t[off + k] * buf[b];
        frame[c] = acc;
      }
      sink.frame(frame);
      produced++;
    }
    // Keep from the first input the next output's taps reach.
    long keep = produced * rate / OUT - half + 1;
    int drop = (int) Math.max(0, Math.min(len, keep - base));
    if (drop > 0) {
      System.arraycopy(buf, drop * channels, buf, 0, (len - drop) * channels);
      len -= drop;
      base += drop;
    }
  }
}
