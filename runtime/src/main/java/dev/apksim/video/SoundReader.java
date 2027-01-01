package dev.apksim.video;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * A sound file, or a movie's sound, as 16-bit PCM from any place in it, for MediaPlayer ({@link MediaSound}) and SoundPool
 * ({@link ShadowSimSoundPool}): WAV, MP3, ADTS, the AAC, MP3, Opus or FLAC of an MP4, M4A, 3GP or QuickTime file, Ogg Opus, a
 * WebM's Opus, Ogg Vorbis ({@link Vorbis}) and FLAC ({@link Flac}). The codecs are {@link SimAudio}'s, as MediaCodec's are. One thread at a time.
 */
abstract class SoundReader implements Closeable {
  int rate, channels;
  /** Set by SoundPool: packets follow one another whatever their times, with no silence for a late start or a hole. */
  boolean packed;

  /** The next samples, interleaved, or null at the end. */
  abstract short[] next() throws IOException;

  /** Goes to a place in the sound; {@link #next} goes on from there. */
  abstract void seek(long ms) throws IOException;

  @Override
  public void close() {}

  /** The sound in [in], or null when it has none that is read here. The caller keeps [in] open, and closes it. */
  static SoundReader open(MediaProbe.Source in) throws IOException {
    byte[] h = new byte[12];
    if (!Mp4.fill(in, 0, h, 12)) return null;
    String tag = new String(h, java.nio.charset.StandardCharsets.ISO_8859_1);
    if (tag.startsWith("RIFF") && tag.startsWith("WAVE", 8)) return Wav.of(in);
    if (tag.startsWith("OggS")) {
      Mp4 opus = OggOpus.read(in);
      return opus != null ? Coded.of(opus, opus.tracks.get(0), false) : OggVorbis.of(in);
    }
    if (tag.startsWith("fLaC")) {
      Flac f = Flac.of(in);
      return f == null ? null : new Lossless(f);
    }
    Mp4 file = Mp4.looksLike(in) ? Mp4.read(in) : WebM.looksLike(in) ? WebM.read(in) : null;
    if (file != null) {
      Mp4.Track t = file.first(false);
      return t == null ? new None() : Coded.of(file, t, true);
    }
    return Coded.frames(in);
  }

  /** Both of a file's first two channels, or its one, with the rest of a surround sound mixed into them. */
  static short[] stereo(short[] pcm, int channels) {
    if (channels <= 2) return pcm;
    int frames = pcm.length / channels;
    short[] out = new short[frames * 2];
    for (int i = 0; i < frames; i++) {
      int rest = 0;
      for (int c = 2; c < channels; c++) rest += pcm[i * channels + c];
      for (int c = 0; c < 2; c++) out[i * 2 + c] = clip((pcm[i * channels + c] + rest / 2) / 2);
    }
    return out;
  }

  static short clip(float v) {
    return (short) Math.max(-32768, Math.min(32767, Math.round(v)));
  }

  /** A movie without a sound. */
  private static final class None extends SoundReader {
    @Override short[] next() { return null; }
    @Override void seek(long ms) {}
  }

  private static final class Wav extends SoundReader {
    private final MediaProbe.Source in;
    private final int bytes;  // of one sample
    private final boolean floats;
    private final long from, to;
    private long at;

    private Wav(MediaProbe.Source in, int rate, int channels, int bytes, boolean floats, long from, long to) {
      this.in = in;
      this.rate = rate;
      this.channels = channels;
      this.bytes = bytes;
      this.floats = floats;
      this.from = at = from;
      this.to = to;
    }

    static Wav of(MediaProbe.Source in) throws IOException {
      long length = in.length();
      byte[] h = new byte[8], f = null;
      for (long p = 12; p + 8 <= length && Mp4.fill(in, p, h, 8); ) {
        long size = le(h, 4, 4);
        if (h[0] == 'f' && h[1] == 'm' && h[2] == 't') {
          f = new byte[(int) Math.min(size, 40)];
          if (f.length < 16 || !Mp4.fill(in, p + 8, f, f.length)) return null;
        } else if (h[0] == 'd' && h[1] == 'a' && h[2] == 't' && h[3] == 'a') {
          if (f == null) return null;
          int format = (int) le(f, 0, 2);
          if (format == 0xfffe && f.length >= 26) format = (int) le(f, 24, 2);  // extensible: the real one is in its GUID
          int channels = (int) le(f, 2, 2), rate = (int) le(f, 4, 4), bits = (int) le(f, 14, 2);
          boolean known = format == 1 && (bits == 8 || bits == 16 || bits == 24 || bits == 32) || format == 3 && bits == 32;
          if (!known || channels < 1 || channels > 8 || rate < 1000 || rate > 384000) return null;
          int frame = bits / 8 * channels;
          long end = size == 0 || size == 0xffffffffL ? length : Math.min(length, p + 8 + size);
          return new Wav(in, rate, channels, bits / 8, format == 3, p + 8, end - (end - p - 8) % frame);
        }
        p += 8 + size + (size & 1);
      }
      return null;
    }

    @Override
    short[] next() throws IOException {
      int n = (int) Math.min(to - at, (long) Math.max(1, rate / 50) * bytes * channels);
      if (n <= 0) return null;
      byte[] b = new byte[n];
      if (!Mp4.fill(in, at, b, n)) return null;
      at += n;
      short[] out = new short[n / bytes];
      for (int i = 0; i < out.length; i++) {
        int p = i * bytes;
        out[i] = floats ? clip(Float.intBitsToFloat((int) le(b, p, 4)) * 32767f)
            : bytes == 1 ? (short) ((b[p] & 0xff) - 128 << 8)
            : (short) (b[p + bytes - 2] & 0xff | b[p + bytes - 1] << 8);
      }
      return out;
    }

    @Override
    void seek(long ms) {
      at = Math.min(to, from + ms * rate / 1000 * bytes * channels);
    }
  }

  private static long le(byte[] b, int off, int n) {
    long v = 0;
    for (int i = n - 1; i >= 0; i--) v = v << 8 | b[off + i] & 0xff;
    return v;
  }

  private static final class Lossless extends SoundReader {
    private final Flac file;

    Lossless(Flac file) {
      this.file = file;
      rate = file.rate;
      channels = file.channels;
    }

    @Override short[] next() throws IOException { return file.next(Math.max(1, rate / 50)); }
    @Override void seek(long ms) throws IOException { file.seek(ms * rate / 1000); }
  }

  /** Packets of a codec of {@link SimAudio}, or of FLAC. */
  private static final class Coded extends SoundReader {
    private final Mp4 file;
    private final Mp4.Track track;
    private final int codec;
    private final long lead;  // samples a channel in front that are not heard: the encoder's, or what an edit list leaves out
    private long leadUs;
    private long decoder;
    private Flac flac;  // in place of [decoder]
    private ByteBuffer input = ByteBuffer.allocateDirect(1 << 14);
    private ByteBuffer output = ByteBuffer.allocateDirect(1 << 16).order(ByteOrder.nativeOrder());
    private int at;
    private long skip;
    private boolean sniff;
    private boolean counted = true;
    private float gain = 1;
    private int from;  // the packet decoding began at
    private boolean fresh = true;  // the decoder has decoded nothing yet
    private static final long HOLE_US = 50_000;
    private short[] first;
    private long gapUs;  // silence before [first]: a track that begins later than its file, or a hole in it
    private boolean begun;  // a packet has been decoded since [place]
    private long base;  // its time, and the samples decoded since: what the next one's time should be, with nothing rounded off
    private long passed;
    private long after;  // where the packet before ended

    private Coded(Mp4 file, Mp4.Track track, int codec, long lead) {
      this.file = file;
      this.track = track;
      this.codec = codec;
      this.lead = lead;
    }

    /** [counted]: the packets' times count what [lead] leaves out; Ogg's reader has taken it off. */
    static SoundReader of(Mp4 file, Mp4.Track t, boolean counted) throws IOException {
      if (t.count == 0) return null;
      byte[] csd = t.csd.isEmpty() ? null : t.csd.get(0);
      if (t.mime.equals("audio/opus")) {
        if (!SimAudio.opusAvailable() || t.channels > 2 || t.severalStreams()) return null;
        long lead = csd != null && csd.length >= 12 && csd[0] == 'O' ? MediaProbe.opusLead(t) : t.leadUs * 48 / 1000;
        Coded c = new Coded(file, t, SimAudio.OPUS, lead);
        c.counted = counted;
        c.gain = (float) Math.pow(10, (csd != null && csd.length >= 18 ? (short) le(csd, 16, 2) : t.gain) / 5120.0);
        return c.start(48000, null);
      }
      if (t.mime.equals("audio/flac")) return new Coded(file, t, ShadowSimMediaCodec.AudioDecoder.LOSSLESS, t.leadUs * t.rate / 1_000_000).start(t.rate, csd);
      if (!SimAudio.decodersAvailable()) return null;
      if (t.mime.equals("audio/mpeg")) return new Coded(file, t, SimAudio.MP3, t.leadUs * t.rate / 1_000_000).start(t.rate, null);
      if (!t.mime.equals("audio/mp4a-latm") || csd == null) return null;
      return new Coded(file, t, SimAudio.AAC, t.leadUs * t.rate / 1_000_000).start(t.rate, csd);
    }

    /** An MP3 or an ADTS file: its frames one after another. */
    static SoundReader frames(MediaProbe.Source in) throws IOException {
      if (!SimAudio.decodersAvailable()) return null;
      int[] lead = {0, 0};
      byte[][] config = {null};
      Mp4.Track t = MediaProbe.frames(in, lead, config);
      if (t == null) return null;
      boolean aac = config[0] != null;
      Mp4 file = Mp4.of(in, t);
      return new Coded(file, t, aac ? SimAudio.AAC : SimAudio.MP3, lead[0]).start(t.rate, config[0]);
    }

    /** Decodes up to the first sound: an HE-AAC stream says its real rate and channels only there. */
    private SoundReader start(int rate, byte[] config) throws IOException {
      if (codec == ShadowSimMediaCodec.AudioDecoder.LOSSLESS) {
        flac = Flac.codec(config);
        if (flac == null) return null;
        rate = flac.rate;
        channels = flac.channels;
        if (flac.most(false) > output.capacity()) output = ByteBuffer.allocateDirect(flac.most(false)).order(ByteOrder.nativeOrder());
      } else {
        decoder = SimAudio.nativeDecoderCreate(codec, rate, track.channels, config);
        if (decoder == 0) return null;
      }
      this.rate = rate;
      try {
        leadUs = Math.round(lead * 1e6 / rate);
        if (codec == SimAudio.AAC && config != null && config.length == 2 && dev.apksim.HostOs.MAC) sniff(config);
        place(0);
        first = decode();
      } catch (IOException | RuntimeException e) {
        close();
        throw e;
      }
      if (first == null) {
        close();
        return null;
      }
      return this;
    }

    /** What ShadowSimMediaCodec does for a plain AAC config whose frames carry SBR: AudioToolbox has to be told. */
    private void sniff(byte[] config) throws IOException {
      for (int i = 0; i < Math.min(8, track.count); i++) {
        int kind = SimAudio.nativeSniffSbr(config, packet(i), 0, track.size[i]);
        byte[] explicit = kind == 0 ? null : ShadowSimMediaCodec.AudioDecoder.explicitHe(config, kind == 2);
        if (kind == 0) continue;
        long better = explicit == null ? 0 : SimAudio.nativeDecoderCreate(codec, track.rate, track.channels, explicit);
        if (better == 0) return;
        SimAudio.nativeDecoderRelease(decoder);
        decoder = better;
        return;
      }
    }

    private ByteBuffer packet(int i) throws IOException {
      byte[] b = file.sample(track, i);
      if (input.capacity() < b.length) input = ByteBuffer.allocateDirect(b.length * 2);
      input.clear();
      input.put(b).flip();
      return input;
    }

    /** The silence between a place in the file and its first packet. */
    private long gap(long us) {
      return Math.max(0, track.pts[0] - us);
    }

    @Override
    short[] next() throws IOException {
      if (first == null) first = decode();
      if (packed) gapUs = 0;
      if (first != null && gapUs > 0) {
        long us = Math.min(gapUs, 100_000);
        gapUs -= us;
        int frames = (int) (us * rate / 1_000_000);
        if (frames > 0) return new short[frames * channels];
      }
      short[] f = first;
      first = null;
      return f;
    }

    /** What an MP3's first packet lacks: AudioToolbox leaves out the decoder's own delay, which [skip] and the times count. */
    private int missing(int i, int frames) {
      boolean begins = fresh;
      fresh = false;
      return begins && codec == SimAudio.MP3 ? Math.max(0, mp3Frame() - frames) : 0;
    }

    private int mp3Frame() {
      return rate >= 32000 ? 1152 : 576;
    }

    /** The samples of a FLAC frame in [output], in bytes. A damaged one is silent up to the next one's time. */
    private int lossless(int i) throws IOException {
      short[] pcm = flac.frame(file.sample(track, i));
      if (pcm == null) {
        long n = i + 1 < track.count ? Math.round((track.pts[i + 1] - track.pts[i]) * (double) rate / 1_000_000) : 0;
        pcm = new short[(int) Math.max(0, Math.min(n * channels, flac.most(false) / 2))];
      }
      output.asShortBuffer().put(pcm);
      return pcm.length * 2;
    }

    private short[] decode() throws IOException {
      if (decoder == 0 && flac == null) return null;
      while (at < track.count) {
        int i = at++;
        if (track.size[i] <= 0) continue;
        if (track.endUs > 0 && track.pts[i] >= track.endUs) return null;
        int bytes = flac != null ? lossless(i) : SimAudio.nativeDecode(decoder, packet(i), 0, track.size[i], output, output.capacity());
        if (bytes <= 0) {  // nothing yet, or a damaged packet
          if (codec == SimAudio.MP3 && fresh && from > 0) skip = Math.max(0, skip - mp3Frame());  // what it needs came before [from]
          continue;
        }
        int real = flac != null ? rate : SimAudio.nativeDecoderRate(decoder);
        if (real != rate && rate > 0) {  // HE-AAC's: what was counted at the rate the file says
          skip = skip * real / rate;
          base += passed * 1_000_000 / rate;
          passed = 0;
        }
        rate = real;
        if (flac == null) channels = Math.max(1, SimAudio.nativeDecoderChannels(decoder));
        int frames = bytes / 2 / channels, missing = missing(i, frames);
        frames += missing;
        if (track.trims != null) frames -= Math.min(frames, track.trims.getOrDefault(i, 0));  // the times go on from what is kept
        long time = track.pts[i], expected = base + passed * 1_000_000 / rate;
        if (begun && time == track.pts[i - 1]) time = after;  // laced in a WebM: all have their block's time
        else if (!counted && time == 0) time = -leadUs;  // Ogg's reader has no times before 0
        if (!begun) {
          begun = true;
          base = time;
        } else if (time - expected > HOLE_US) {
          long hole = (time - expected) * rate / 1_000_000, inside = Math.min(skip, hole);  // a seek into it
          skip -= inside;
          gapUs += (hole - inside) * 1_000_000 / rate;
          base = time;
          passed = 0;
        }
        after = time + frames * 1_000_000L / rate;
        // Counted on rather than taken from each packet: small holes add up to one worth filling, and a WebM's laced frames
        // all have their block's time.
        passed += frames;
        int drop = (int) Math.min(skip, frames);
        skip -= drop;
        if (track.endUs > 0 && after > track.endUs) frames -= (int) Math.round((after - track.endUs) * (double) rate / 1_000_000);
        if (drop >= frames) continue;
        short[] out = new short[(frames - drop) * channels];
        int silent = Math.min(frames - drop, Math.max(0, missing - drop));
        output.asShortBuffer().position(Math.max(0, drop - missing) * channels).get(out, silent * channels, out.length - silent * channels);
        if (gain != 1) for (int k = 0; k < out.length; k++) out[k] = clip(out[k] * gain);
        return out;
      }
      return null;
    }

    @Override
    void seek(long ms) throws IOException {
      if (decoder == 0 && flac == null) return;
      first = null;
      fresh = true;
      if (flac == null) SimAudio.nativeDecoderReset(decoder);
      place(Math.max(0, ms));
    }

    /** Where decoding begins for a place in the sound, and what is thrown away up to there. */
    private void place(long ms) {
      gapUs = gap(ms * 1000);
      // Decoded from 80 ms before, for the codecs whose packets lean on the ones before them.
      long us = Math.max(ms * 1000, track.pts[0]) + (counted ? leadUs : 0);
      int i = us - track.pts[0] < 1_000_000 && ms == 0 ? 0 : track.syncBefore(us - 80_000);
      while (i > 0 && track.pts[i - 1] == track.pts[i]) i--;  // the first of a WebM's laced frames
      // An MP3 frame's data begins up to 511 bytes before it, in frames that hold less the lower the bit rate is.
      if (codec == SimAudio.MP3) for (int bytes = 0; i > 0 && bytes < 511; ) bytes += Math.max(1, track.size[--i] - 38);
      at = from = i;
      begun = false;
      passed = 0;
      skip = Math.max(0, Math.round((us - track.pts[i]) * (double) rate / 1_000_000));
      if (i == 0 && !counted) skip += lead;
    }

    @Override
    public void close() {
      if (decoder != 0) SimAudio.nativeDecoderRelease(decoder);
      decoder = 0;
      flac = null;
    }
  }

  /** An Ogg file's Vorbis, held whole: music of an hour is about 60 MB. */
  private static final class OggVorbis extends SoundReader {
    private static final int LIMIT = 128 << 20;
    private final Vorbis codec;
    private final List<byte[]> packets;
    private final long[] start;  // where each packet's samples begin
    private final long total;
    private final long lead;  // samples at the beginning that are not heard: a file that was cropped
    private int at;
    private long place;
    private int skip;

    /** [first]: what the first page of sound that is not the last says, after [counted] packets of sound; 0 when there is none. */
    private OggVorbis(List<byte[]> packets, long granule, long first, int counted) throws IOException {
      codec = new Vorbis(packets.get(0), packets.get(2));
      rate = codec.rate;
      channels = codec.channels;
      this.packets = packets.subList(3, packets.size());
      start = new long[this.packets.size() + 1];
      int before = 0;
      for (int i = 0; i < this.packets.size(); i++) {
        int n = codec.size(this.packets.get(i));
        start[i + 1] = start[i] + (before == 0 || n == 0 ? 0 : before / 4 + n / 4);
        if (n != 0) before = n;
      }
      long all = start[start.length - 1];
      long offset = first > 0 ? first - start[Math.min(counted, start.length - 1)] : 0;  // above 0: cut from a longer file
      lead = Math.min(all, Math.max(0, -offset));
      granule -= offset;
      skip = (int) lead;
      total = granule > 0 && granule < all ? granule : all;  // the last page says where the sound ends in its last block
    }

    static OggVorbis of(MediaProbe.Source in) throws IOException {
      if (in.length() > LIMIT) return null;
      byte[] b = new byte[(int) in.length()];
      if (!Mp4.fill(in, 0, b, b.length)) return null;
      List<byte[]> packets = new ArrayList<>();
      ByteArrayOutputStream part = new ByteArrayOutputStream();
      long serial = -1, granule = 0, first = 0;
      int counted = 0;
      for (int p = 0; p + 27 <= b.length && b[p] == 'O' && b[p + 1] == 'g' && b[p + 2] == 'g' && b[p + 3] == 'S'; ) {
        int segments = b[p + 26] & 0xff, at = p + 27 + segments;
        if (at > b.length) break;
        long of = le(b, p + 14, 4);
        if (serial < 0) serial = of;
        boolean mine = of == serial;
        if (mine && (b[p + 5] & 1) == 0) part.reset();
        int from = at;
        for (int i = 0; i < segments; i++) {
          int lace = b[p + 27 + i] & 0xff;
          at += lace;
          if (at > b.length) break;
          if (lace == 255 && i < segments - 1) continue;
          if (mine) {
            part.write(b, from, at - from);
            if (lace < 255) {
              packets.add(part.toByteArray());
              part.reset();
            }
          }
          from = at;
        }
        if (at > b.length) break;
        long g = le(b, p + 6, 8);
        if (mine && g > 0) granule = g;
        if (mine && g > 0 && counted == 0 && packets.size() > 3) {
          counted = packets.size() - 3;
          if ((b[p + 5] & 4) == 0) first = g;  // of the last page it says where the sound ends
        }
        p = at;
      }
      if (packets.size() < 4 || packets.get(0).length < 30 || packets.get(0)[0] != 1) return null;
      return new OggVorbis(packets, granule, first, counted);
    }

    @Override
    short[] next() {
      while (at < packets.size() && place < total) {
        float[][] pcm = codec.decode(packets.get(at++));
        if (pcm == null) continue;
        int frames = (int) Math.min(pcm[0].length, total - place);
        place += frames;
        int drop = Math.min(skip, frames);
        skip -= drop;
        if (drop == frames) continue;
        short[] out = new short[(frames - drop) * channels];
        for (int c = 0; c < channels; c++) {
          float[] v = pcm[surround(c)];
          for (int i = drop; i < frames; i++) out[(i - drop) * channels + c] = clip(v[i] * 32767f);
        }
        return out;
      }
      return null;
    }

    /** Vorbis has the centre second of three channels, of five and of more; here the first two are left and right. */
    private int surround(int c) {
      return channels < 3 || channels == 4 || c > 2 ? c : new int[] {0, 2, 1}[c];
    }

    @Override
    void seek(long ms) {
      long sample = Math.min(total, ms * rate / 1000 + lead);
      int i = Arrays.binarySearch(start, sample);
      if (i < 0) i = -i - 2;
      while (i > 0 && start[i] == start[i - 1]) i--;  // the sound of packet i begins at start[i], and needs the one before it
      at = Math.max(0, Math.min(i, packets.size()) - 1);
      place = start[at + (at < packets.size() ? 1 : 0)];
      if (at == 0) place = 0;
      skip = (int) Math.max(0, sample - place);
      codec.reset();
    }
  }
}
