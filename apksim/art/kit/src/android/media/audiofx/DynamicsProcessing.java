package android.media.audiofx;

/** A gain, equalizers before and after a compressor of several bands, and a limiter, for each channel. Kept as set: nothing plays through it. */
public final class DynamicsProcessing extends AudioEffect {
  public static final int VARIANT_FAVOR_FREQUENCY_RESOLUTION = 0, VARIANT_FAVOR_TIME_RESOLUTION = 1;
  private static final int CHANNELS = 2;

  public static class Stage {
    private final boolean inUse;
    private boolean enabled;
    public Stage(boolean inUse, boolean enabled) { this.inUse = inUse; this.enabled = enabled; }
    public boolean isEnabled() { return enabled; }
    public void setEnabled(boolean to) { enabled = to; }
    public boolean isInUse() { return inUse; }
    @Override public String toString() { return String.format(" Stage InUse: %b%n", inUse) + (inUse ? String.format(" Stage Enabled: %b%n", enabled) : ""); }
  }
  public static class BandStage extends Stage {
    private final int bandCount;
    public BandStage(boolean inUse, boolean enabled, int bandCount) { super(inUse, enabled); this.bandCount = isInUse() ? bandCount : 0; }
    public int getBandCount() { return bandCount; }
    @Override public String toString() { return super.toString() + (isInUse() ? String.format(" Band Count: %d%n", bandCount) : ""); }
    void check(int band) { if (band < 0 || band >= bandCount) throw new IllegalArgumentException("band index " + band + " out of bounds"); }
    /** Where band n of a stage ends: even steps of pitch from 220 Hz to 20 kHz. */
    float edge(int n) {
      double low = Math.log10(220), high = Math.log10(20000);
      return bandCount < 2 ? 20000 : (float) Math.pow(10, low + n * (high - low) / (bandCount - 1));
    }
  }
  public static class BandBase {
    private boolean enabled;
    private float cutoffFrequency;
    public BandBase(boolean enabled, float cutoff) { this.enabled = enabled; cutoffFrequency = cutoff; }
    public boolean isEnabled() { return enabled; }
    public void setEnabled(boolean to) { enabled = to; }
    public float getCutoffFrequency() { return cutoffFrequency; }
    public void setCutoffFrequency(float to) { cutoffFrequency = to; }
    @Override public String toString() { return String.format(" Enabled: %b%n CutoffFrequency: %f%n", enabled, cutoffFrequency); }
  }
  public static final class EqBand extends BandBase {
    private float gain;
    public EqBand(boolean enabled, float cutoff, float gain) { super(enabled, cutoff); this.gain = gain; }
    public EqBand(EqBand from) { this(from.isEnabled(), from.getCutoffFrequency(), from.gain); }
    public float getGain() { return gain; }
    public void setGain(float to) { gain = to; }
    @Override public String toString() { return super.toString() + String.format(" Gain: %f%n", gain); }
  }
  public static final class MbcBand extends BandBase {
    private float attackTime, releaseTime, ratio, threshold, kneeWidth, noiseGateThreshold, expanderRatio, preGain, postGain;
    public MbcBand(boolean enabled, float cutoff, float attackTime, float releaseTime, float ratio, float threshold, float kneeWidth, float noiseGateThreshold, float expanderRatio, float preGain, float postGain) {
      super(enabled, cutoff);
      this.attackTime = attackTime;
      this.releaseTime = releaseTime;
      this.ratio = ratio;
      this.threshold = threshold;
      this.kneeWidth = kneeWidth;
      this.noiseGateThreshold = noiseGateThreshold;
      this.expanderRatio = expanderRatio;
      this.preGain = preGain;
      this.postGain = postGain;
    }
    public MbcBand(MbcBand b) { this(b.isEnabled(), b.getCutoffFrequency(), b.attackTime, b.releaseTime, b.ratio, b.threshold, b.kneeWidth, b.noiseGateThreshold, b.expanderRatio, b.preGain, b.postGain); }
    public float getAttackTime() { return attackTime; }
    public void setAttackTime(float to) { attackTime = to; }
    public float getReleaseTime() { return releaseTime; }
    public void setReleaseTime(float to) { releaseTime = to; }
    public float getRatio() { return ratio; }
    public void setRatio(float to) { ratio = to; }
    public float getThreshold() { return threshold; }
    public void setThreshold(float to) { threshold = to; }
    public float getKneeWidth() { return kneeWidth; }
    public void setKneeWidth(float to) { kneeWidth = to; }
    public float getNoiseGateThreshold() { return noiseGateThreshold; }
    public void setNoiseGateThreshold(float to) { noiseGateThreshold = to; }
    public float getExpanderRatio() { return expanderRatio; }
    public void setExpanderRatio(float to) { expanderRatio = to; }
    public float getPreGain() { return preGain; }
    public void setPreGain(float to) { preGain = to; }
    public float getPostGain() { return postGain; }
    public void setPostGain(float to) { postGain = to; }
    @Override public String toString() {
      return super.toString() + String.format(" AttackTime: %f (ms)%n ReleaseTime: %f (ms)%n Ratio: 1:%f%n Threshold: %f (dB)%n NoiseGateThreshold: %f(dB)%n ExpanderRatio: %f:1%n PreGain: %f (dB)%n PostGain: %f (dB)%n",
          attackTime, releaseTime, ratio, threshold, noiseGateThreshold, expanderRatio, preGain, postGain);
    }
  }
  public static final class Eq extends BandStage {
    private final EqBand[] bands;
    public Eq(boolean inUse, boolean enabled, int bandCount) {
      super(inUse, enabled, bandCount);
      bands = new EqBand[getBandCount()];
      for (int i = 0; i < bands.length; i++) bands[i] = new EqBand(true, edge(i), 0);
    }
    public Eq(Eq from) {
      super(from.isInUse(), from.isEnabled(), from.getBandCount());
      bands = new EqBand[getBandCount()];
      for (int i = 0; i < bands.length; i++) bands[i] = new EqBand(from.bands[i]);
    }
    public void setBand(int band, EqBand to) { check(band); bands[band] = new EqBand(to); }
    public EqBand getBand(int band) { check(band); return bands[band]; }
    @Override public String toString() {
      StringBuilder s = new StringBuilder(super.toString());
      for (int i = 0; i < bands.length; i++) s.append(String.format(" Band %d%n", i)).append(bands[i]);
      return s.toString();
    }
  }
  public static final class Mbc extends BandStage {
    private final MbcBand[] bands;
    public Mbc(boolean inUse, boolean enabled, int bandCount) {
      super(inUse, enabled, bandCount);
      bands = new MbcBand[getBandCount()];
      for (int i = 0; i < bands.length; i++) bands[i] = new MbcBand(true, edge(i), 3, 80, 1, -45, 0, -90, 1, 0, 0);
    }
    public Mbc(Mbc from) {
      super(from.isInUse(), from.isEnabled(), from.getBandCount());
      bands = new MbcBand[getBandCount()];
      for (int i = 0; i < bands.length; i++) bands[i] = new MbcBand(from.bands[i]);
    }
    public void setBand(int band, MbcBand to) { check(band); bands[band] = new MbcBand(to); }
    public MbcBand getBand(int band) { check(band); return bands[band]; }
    @Override public String toString() {
      StringBuilder s = new StringBuilder(super.toString());
      for (int i = 0; i < bands.length; i++) s.append(String.format(" Band %d%n", i)).append(bands[i]);
      return s.toString();
    }
  }
  public static final class Limiter extends Stage {
    private int linkGroup;
    private float attackTime, releaseTime, ratio, threshold, postGain;
    public Limiter(boolean inUse, boolean enabled, int linkGroup, float attackTime, float releaseTime, float ratio, float threshold, float postGain) {
      super(inUse, enabled);
      this.linkGroup = linkGroup;
      this.attackTime = attackTime;
      this.releaseTime = releaseTime;
      this.ratio = ratio;
      this.threshold = threshold;
      this.postGain = postGain;
    }
    public Limiter(Limiter l) { this(l.isInUse(), l.isEnabled(), l.linkGroup, l.attackTime, l.releaseTime, l.ratio, l.threshold, l.postGain); }
    public int getLinkGroup() { return linkGroup; }
    public void setLinkGroup(int to) { linkGroup = to; }
    public float getAttackTime() { return attackTime; }
    public void setAttackTime(float to) { attackTime = to; }
    public float getReleaseTime() { return releaseTime; }
    public void setReleaseTime(float to) { releaseTime = to; }
    public float getRatio() { return ratio; }
    public void setRatio(float to) { ratio = to; }
    public float getThreshold() { return threshold; }
    public void setThreshold(float to) { threshold = to; }
    public float getPostGain() { return postGain; }
    public void setPostGain(float to) { postGain = to; }
    @Override public String toString() {
      return super.toString() + (isInUse() ? String.format(" LinkGroup: %d (group)%n AttackTime: %f (ms)%n ReleaseTime: %f (ms)%n Ratio: 1:%f%n Threshold: %f (dB)%n PostGain: %f (dB)%n",
          linkGroup, attackTime, releaseTime, ratio, threshold, postGain) : "");
    }
  }
  public static final class Channel {
    private float inputGain;
    private Eq preEq, postEq;
    private Mbc mbc;
    private Limiter limiter;
    public Channel(float gain, boolean preEq, int preEqBands, boolean mbc, int mbcBands, boolean postEq, int postEqBands, boolean limiter) {
      inputGain = gain;
      this.preEq = new Eq(preEq, true, preEqBands);
      this.mbc = new Mbc(mbc, true, mbcBands);
      this.postEq = new Eq(postEq, true, postEqBands);
      this.limiter = new Limiter(limiter, true, 0, 1, 60, 10, -2, 0);
    }
    public Channel(Channel c) {
      inputGain = c.inputGain;
      preEq = new Eq(c.preEq);
      mbc = new Mbc(c.mbc);
      postEq = new Eq(c.postEq);
      limiter = new Limiter(c.limiter);
    }
    public float getInputGain() { return inputGain; }
    public void setInputGain(float to) { inputGain = to; }
    public Eq getPreEq() { return preEq; }
    public void setPreEq(Eq to) { if (to.getBandCount() != preEq.getBandCount()) throw new IllegalArgumentException("PreEqBandCount changed from " + preEq.getBandCount() + " to " + to.getBandCount()); preEq = new Eq(to); }
    public EqBand getPreEqBand(int band) { return preEq.getBand(band); }
    public void setPreEqBand(int band, EqBand to) { preEq.setBand(band, to); }
    public Eq getPostEq() { return postEq; }
    public void setPostEq(Eq to) { if (to.getBandCount() != postEq.getBandCount()) throw new IllegalArgumentException("PostEqBandCount changed from " + postEq.getBandCount() + " to " + to.getBandCount()); postEq = new Eq(to); }
    public EqBand getPostEqBand(int band) { return postEq.getBand(band); }
    public void setPostEqBand(int band, EqBand to) { postEq.setBand(band, to); }
    public Mbc getMbc() { return mbc; }
    public void setMbc(Mbc to) { if (to.getBandCount() != mbc.getBandCount()) throw new IllegalArgumentException("MbcBandCount changed from " + mbc.getBandCount() + " to " + to.getBandCount()); mbc = new Mbc(to); }
    public MbcBand getMbcBand(int band) { return mbc.getBand(band); }
    public void setMbcBand(int band, MbcBand to) { mbc.setBand(band, to); }
    public Limiter getLimiter() { return limiter; }
    public void setLimiter(Limiter to) { limiter = new Limiter(to); }
    @Override public String toString() { return String.format(" InputGain: %f%n", inputGain) + "-->PreEq\n" + preEq + "-->MBC\n" + mbc + "-->PostEq\n" + postEq + "-->Limiter\n" + limiter; }
  }

  public static final class Config {
    private final int variant;
    private final float frame;
    private final Channel[] channels;
    private final boolean preEq, mbc, postEq, limiter;
    private final int preEqBands, mbcBands, postEqBands;
    private Config(Builder b) {
      variant = b.variant;
      frame = b.frame;
      preEq = b.preEq;
      mbc = b.mbc;
      postEq = b.postEq;
      limiter = b.limiter;
      preEqBands = b.preEqBands;
      mbcBands = b.mbcBands;
      postEqBands = b.postEqBands;
      channels = copy(b.channels);
    }
    Config(Config c, int count) {
      variant = c.variant;
      frame = c.frame;
      preEq = c.preEq;
      mbc = c.mbc;
      postEq = c.postEq;
      limiter = c.limiter;
      preEqBands = c.preEqBands;
      mbcBands = c.mbcBands;
      postEqBands = c.postEqBands;
      channels = new Channel[count];
      for (int i = 0; i < count; i++) channels[i] = new Channel(c.channels[Math.min(i, c.channels.length - 1)]);
    }
    private static Channel[] copy(Channel[] from) {
      Channel[] out = new Channel[from.length];
      for (int i = 0; i < out.length; i++) out[i] = new Channel(from[i]);
      return out;
    }
    public int getVariant() { return variant; }
    public float getPreferredFrameDuration() { return frame; }
    public boolean isPreEqInUse() { return preEq; }
    public int getPreEqBandCount() { return preEqBands; }
    public boolean isMbcInUse() { return mbc; }
    public int getMbcBandCount() { return mbcBands; }
    public boolean isPostEqInUse() { return postEq; }
    public int getPostEqBandCount() { return postEqBands; }
    public boolean isLimiterInUse() { return limiter; }
    public Channel getChannelByChannelIndex(int channel) {
      if (channel < 0 || channel >= channels.length) throw new IllegalArgumentException("ChannelIndex out of bounds");
      return channels[channel];
    }
    public void setChannelTo(int channel, Channel to) {
      getChannelByChannelIndex(channel);
      if (to.mbc.getBandCount() != mbcBands || to.preEq.getBandCount() != preEqBands || to.postEq.getBandCount() != postEqBands) throw new IllegalArgumentException("BandCount changed");
      channels[channel] = new Channel(to);
    }
    public void setAllChannelsTo(Channel to) { for (int i = 0; i < channels.length; i++) setChannelTo(i, to); }
    public float getInputGainByChannelIndex(int channel) { return getChannelByChannelIndex(channel).getInputGain(); }
    public void setInputGainByChannelIndex(int channel, float gain) { getChannelByChannelIndex(channel).setInputGain(gain); }
    public void setInputGainAllChannelsTo(float gain) { for (Channel c : channels) c.setInputGain(gain); }
    public Eq getPreEqByChannelIndex(int channel) { return getChannelByChannelIndex(channel).getPreEq(); }
    public void setPreEqByChannelIndex(int channel, Eq to) { getChannelByChannelIndex(channel).setPreEq(to); }
    public void setPreEqAllChannelsTo(Eq to) { for (Channel c : channels) c.setPreEq(to); }
    public EqBand getPreEqBandByChannelIndex(int channel, int band) { return getChannelByChannelIndex(channel).getPreEqBand(band); }
    public void setPreEqBandByChannelIndex(int channel, int band, EqBand to) { getChannelByChannelIndex(channel).setPreEqBand(band, to); }
    public void setPreEqBandAllChannelsTo(int band, EqBand to) { for (Channel c : channels) c.setPreEqBand(band, to); }
    public Mbc getMbcByChannelIndex(int channel) { return getChannelByChannelIndex(channel).getMbc(); }
    public void setMbcByChannelIndex(int channel, Mbc to) { getChannelByChannelIndex(channel).setMbc(to); }
    public void setMbcAllChannelsTo(Mbc to) { for (Channel c : channels) c.setMbc(to); }
    public MbcBand getMbcBandByChannelIndex(int channel, int band) { return getChannelByChannelIndex(channel).getMbcBand(band); }
    public void setMbcBandByChannelIndex(int channel, int band, MbcBand to) { getChannelByChannelIndex(channel).setMbcBand(band, to); }
    public void setMbcBandAllChannelsTo(int band, MbcBand to) { for (Channel c : channels) c.setMbcBand(band, to); }
    public Eq getPostEqByChannelIndex(int channel) { return getChannelByChannelIndex(channel).getPostEq(); }
    public void setPostEqByChannelIndex(int channel, Eq to) { getChannelByChannelIndex(channel).setPostEq(to); }
    public void setPostEqAllChannelsTo(Eq to) { for (Channel c : channels) c.setPostEq(to); }
    public EqBand getPostEqBandByChannelIndex(int channel, int band) { return getChannelByChannelIndex(channel).getPostEqBand(band); }
    public void setPostEqBandByChannelIndex(int channel, int band, EqBand to) { getChannelByChannelIndex(channel).setPostEqBand(band, to); }
    public void setPostEqBandAllChannelsTo(int band, EqBand to) { for (Channel c : channels) c.setPostEqBand(band, to); }
    public Limiter getLimiterByChannelIndex(int channel) { return getChannelByChannelIndex(channel).getLimiter(); }
    public void setLimiterByChannelIndex(int channel, Limiter to) { getChannelByChannelIndex(channel).setLimiter(to); }
    public void setLimiterAllChannelsTo(Limiter to) { for (Channel c : channels) c.setLimiter(to); }
    @Override public String toString() {
      StringBuilder s = new StringBuilder(String.format("Variant: %d%nPreferredFrameDuration: %f%nChannelCount: %d%nPreEq inUse: %b, bands: %d%nMbc inUse: %b, bands: %d%nPostEq inUse: %b, bands: %d%nLimiter inUse: %b%n",
          variant, frame, channels.length, preEq, preEqBands, mbc, mbcBands, postEq, postEqBands, limiter));
      for (int i = 0; i < channels.length; i++) s.append(String.format("==Channel %d%n", i)).append(channels[i]);
      return s.toString();
    }

    public static final class Builder {
      private final int variant, preEqBands, mbcBands, postEqBands;
      private final boolean preEq, mbc, postEq, limiter;
      private float frame = 10;
      private final Channel[] channels;
      public Builder(int variant, int channelCount, boolean preEq, int preEqBands, boolean mbc, int mbcBands, boolean postEq, int postEqBands, boolean limiter) {
        this.variant = variant;
        this.preEq = preEq;
        this.preEqBands = preEq ? preEqBands : 0;
        this.mbc = mbc;
        this.mbcBands = mbc ? mbcBands : 0;
        this.postEq = postEq;
        this.postEqBands = postEq ? postEqBands : 0;
        this.limiter = limiter;
        channels = new Channel[channelCount];
        for (int i = 0; i < channelCount; i++) channels[i] = new Channel(0, preEq, preEqBands, mbc, mbcBands, postEq, postEqBands, limiter);
      }
      private Channel at(int channel) {
        if (channel < 0 || channel >= channels.length) throw new IllegalArgumentException("ChannelIndex out of bounds");
        return channels[channel];
      }
      public Builder setPreferredFrameDuration(float ms) {
        if (ms < 0) throw new IllegalArgumentException("Expected positive frameDuration");
        frame = ms;
        return this;
      }
      public Builder setInputGainByChannelIndex(int channel, float gain) { at(channel).setInputGain(gain); return this; }
      public Builder setInputGainAllChannelsTo(float gain) { for (Channel c : channels) c.setInputGain(gain); return this; }
      public Builder setChannelTo(int channel, Channel to) { at(channel); channels[channel] = new Channel(to); return this; }
      public Builder setAllChannelsTo(Channel to) { for (int i = 0; i < channels.length; i++) setChannelTo(i, to); return this; }
      public Builder setPreEqByChannelIndex(int channel, Eq to) { at(channel).setPreEq(to); return this; }
      public Builder setPreEqAllChannelsTo(Eq to) { for (Channel c : channels) c.setPreEq(to); return this; }
      public Builder setMbcByChannelIndex(int channel, Mbc to) { at(channel).setMbc(to); return this; }
      public Builder setMbcAllChannelsTo(Mbc to) { for (Channel c : channels) c.setMbc(to); return this; }
      public Builder setPostEqByChannelIndex(int channel, Eq to) { at(channel).setPostEq(to); return this; }
      public Builder setPostEqAllChannelsTo(Eq to) { for (Channel c : channels) c.setPostEq(to); return this; }
      public Builder setLimiterByChannelIndex(int channel, Limiter to) { at(channel).setLimiter(to); return this; }
      public Builder setLimiterAllChannelsTo(Limiter to) { for (Channel c : channels) c.setLimiter(to); return this; }
      public Config build() { return new Config(this); }
    }
  }

  private final Config config;
  public DynamicsProcessing(int audioSession) { this(0, audioSession, null); }
  public DynamicsProcessing(int priority, int audioSession, Config wanted) {
    super(EFFECT_TYPE_DYNAMICS_PROCESSING, priority, audioSession);
    if (audioSession == 0) android.util.Log.w("DynamicsProcessing", "WARNING: attaching a DynamicsProcessing to global output mix is deprecated!");
    config = wanted == null ? new Config.Builder(VARIANT_FAVOR_FREQUENCY_RESOLUTION, CHANNELS, true, 6, true, 6, true, 6, true).build() : new Config(wanted, CHANNELS);
  }
  private Config open() { getEnabled(); return config; }
  private Config edit() { change(); return config; }

  public Config getConfig() { return new Config(open(), CHANNELS); }
  public int getChannelCount() { open(); return CHANNELS; }
  public Channel getChannelByChannelIndex(int channel) { return new Channel(open().getChannelByChannelIndex(channel)); }
  public void setChannelTo(int channel, Channel to) { edit().setChannelTo(channel, to); }
  public void setAllChannelsTo(Channel to) { edit().setAllChannelsTo(to); }
  public float getInputGainByChannelIndex(int channel) { return open().getInputGainByChannelIndex(channel); }
  public void setInputGainbyChannel(int channel, float gain) { edit().setInputGainByChannelIndex(channel, gain); }
  public void setInputGainAllChannelsTo(float gain) { edit().setInputGainAllChannelsTo(gain); }
  public Eq getPreEqByChannelIndex(int channel) { return new Eq(open().getPreEqByChannelIndex(channel)); }
  public void setPreEqByChannelIndex(int channel, Eq to) { edit().setPreEqByChannelIndex(channel, to); }
  public void setPreEqAllChannelsTo(Eq to) { edit().setPreEqAllChannelsTo(to); }
  public EqBand getPreEqBandByChannelIndex(int channel, int band) { return new EqBand(open().getPreEqBandByChannelIndex(channel, band)); }
  public void setPreEqBandByChannelIndex(int channel, int band, EqBand to) { edit().setPreEqBandByChannelIndex(channel, band, to); }
  public void setPreEqBandAllChannelsTo(int band, EqBand to) { edit().setPreEqBandAllChannelsTo(band, to); }
  public Mbc getMbcByChannelIndex(int channel) { return new Mbc(open().getMbcByChannelIndex(channel)); }
  public void setMbcByChannelIndex(int channel, Mbc to) { edit().setMbcByChannelIndex(channel, to); }
  public void setMbcAllChannelsTo(Mbc to) { edit().setMbcAllChannelsTo(to); }
  public MbcBand getMbcBandByChannelIndex(int channel, int band) { return new MbcBand(open().getMbcBandByChannelIndex(channel, band)); }
  public void setMbcBandByChannelIndex(int channel, int band, MbcBand to) { edit().setMbcBandByChannelIndex(channel, band, to); }
  public void setMbcBandAllChannelsTo(int band, MbcBand to) { edit().setMbcBandAllChannelsTo(band, to); }
  public Eq getPostEqByChannelIndex(int channel) { return new Eq(open().getPostEqByChannelIndex(channel)); }
  public void setPostEqByChannelIndex(int channel, Eq to) { edit().setPostEqByChannelIndex(channel, to); }
  public void setPostEqAllChannelsTo(Eq to) { edit().setPostEqAllChannelsTo(to); }
  public EqBand getPostEqBandByChannelIndex(int channel, int band) { return new EqBand(open().getPostEqBandByChannelIndex(channel, band)); }
  public void setPostEqBandByChannelIndex(int channel, int band, EqBand to) { edit().setPostEqBandByChannelIndex(channel, band, to); }
  public void setPostEqBandAllChannelsTo(int band, EqBand to) { edit().setPostEqBandAllChannelsTo(band, to); }
  public Limiter getLimiterByChannelIndex(int channel) { return new Limiter(open().getLimiterByChannelIndex(channel)); }
  public void setLimiterByChannelIndex(int channel, Limiter to) { edit().setLimiterByChannelIndex(channel, to); }
  public void setLimiterAllChannelsTo(Limiter to) { edit().setLimiterAllChannelsTo(to); }
}
