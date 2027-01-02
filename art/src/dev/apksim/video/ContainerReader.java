package dev.apksim.video;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.LinkedHashMap;
import java.util.Map;

/** The standalone runtime uses the same demuxers as the default runtime. They only see guest reads. */
public final class ContainerReader {
  public interface Input extends MediaProbe.Source {}
  private final Mp4 file;
  private final WavTrack wav;
  private final String mime;
  private final boolean[] selected;
  private final int[] next;
  private final long length;

  private static final class WavTrack {
    final Input input;
    final int rate, channels, bits, blockAlign, encoding;
    final long dataOffset, dataSize, durationUs;
    final int sampleCount;
    final int chunk;
    final Flac flac; // or null: what it decodes to is read as a WAV's samples are, as Android's own extractor gives it

    WavTrack(Input input, int rate, int channels, int bits, int encoding, long dataOffset, long dataSize, Flac flac) {
      this.flac = flac;
      this.input = input;
      this.rate = rate;
      this.channels = channels;
      this.bits = bits;
      this.encoding = encoding;
      this.blockAlign = Math.max(1, channels * (bits / 8));
      this.dataOffset = dataOffset;
      this.dataSize = dataSize;
      chunk = Math.max(1, 4096 / blockAlign) * blockAlign;
      long frames = dataSize / blockAlign;
      this.durationUs = rate > 0 ? frames * 1_000_000L / rate : 0;
      this.sampleCount = (int) Math.max(1, (dataSize + chunk - 1) / chunk);
    }

    int read(int i, byte[] out) throws IOException {
      if (flac == null) return readFully(input, dataOffset + (long) i * chunk, out, out.length);
      flac.bytes((long) i * (chunk / blockAlign), out, 0, out.length);
      return out.length; // a file that was cut short ends in silence
    }

    int chunkSize(int i) {
      long pos = (long) i * chunk;
      return (int) Math.max(0, Math.min(chunk, dataSize - pos));
    }

    long chunkTimeUs(int i) {
      long frames = ((long) i * chunk) / blockAlign;
      return rate > 0 ? frames * 1_000_000L / rate : 0;
    }
  }

  private static WavTrack readWav(Input input) throws IOException {
    long len = input.length();
    if (len < 12) return null;
    byte[] head = new byte[12];
    if (readFully(input, 0, head, 12) < 12) return null;
    if (head[0] != 'R' || head[1] != 'I' || head[2] != 'F' || head[3] != 'F'
        || head[8] != 'W' || head[9] != 'A' || head[10] != 'V' || head[11] != 'E') return null;
    int rate = 0, channels = 0, bits = 16, encoding = 2;
    byte[] chunk = new byte[8];
    byte[] fmt = new byte[26];
    for (long at = 12; at + 8 <= len; ) {
      if (readFully(input, at, chunk, 8) < 8) break;
      long size = Integer.toUnsignedLong(ByteBuffer.wrap(chunk, 4, 4).order(java.nio.ByteOrder.LITTLE_ENDIAN).getInt());
      long start = at + 8;
      if (chunk[0] == 'f' && chunk[1] == 'm' && chunk[2] == 't' && chunk[3] == ' ' && size >= 16 && start + 16 <= len) {
        int got = readFully(input, start, fmt, (int) Math.min(size, 26));
        if (got < 16) break;
        ByteBuffer fb = ByteBuffer.wrap(fmt).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        channels = fb.getShort(2) & 0xffff;
        rate = fb.getInt(4);
        bits = fb.getShort(14) & 0xffff;
        int code = fb.getShort(0) & 0xffff;
        if (code == 0xfffe && got == 26) code = fb.getShort(24) & 0xffff; // extensible: the real one is in its GUID
        encoding = code == 3 && bits == 32 ? 4 : code != 1 ? 0 : switch (bits) {
          case 8 -> 3; case 16 -> 2; case 24 -> 21; case 32 -> 22; default -> 0;
        };
      } else if (chunk[0] == 'd' && chunk[1] == 'a' && chunk[2] == 't' && chunk[3] == 'a') {
        if (rate <= 0 || channels <= 0 || bits <= 0) return null;
        long avail = Math.min(size, len - start);
        return new WavTrack(input, rate, channels, bits, encoding, start, avail, null);
      }
      at = start + size + (size & 1);
    }
    return null;
  }

  private static int readFully(Input input, long pos, byte[] out, int len) throws IOException {
    int total = 0;
    while (total < len) {
      int n = input.read(pos + total, out, total, len - total);
      if (n <= 0) break;
      total += n;
    }
    return total;
  }

  public ContainerReader(Input input) throws IOException {
    length = input.length();
    WavTrack w = readWav(input);
    Flac flac = w == null ? Flac.of(input) : null;
    if (flac != null) w = new WavTrack(input, flac.rate, flac.channels, 16, 2, 0, flac.total * flac.channels * 2, flac);
    if (w != null) {
      wav = w;
      file = null;
      mime = flac == null ? "audio/wav" : "audio/flac";
      selected = new boolean[1];
      next = new int[1];
      return;
    }
    wav = null;
    if (Mp4.looksLike(input)) {
      file = Mp4.read(input);
      mime = file.first(true) == null ? "audio/mp4" : "video/mp4";
    } else if (WebM.looksLike(input)) {
      file = WebM.read(input);
      mime = file != null && file.first(true) != null ? "video/webm" : "audio/webm";
    } else {
      Mp4 ogg = OggOpus.read(input);
      file = ogg != null ? ogg : elementary(input);
      mime = ogg != null ? "audio/ogg" : file == null ? null :
          file.tracks.get(0).mime.equals("audio/mpeg") ? "audio/mpeg" : "audio/aac";
    }
    if (file == null) throw new IOException("Unsupported media container");
    selected = new boolean[file.tracks.size()];
    next = new int[selected.length];
  }

  public int pcmEncoding() { return wav == null ? 2 : wav.encoding; }

  /** Standalone Layer III and ADTS files. AudioToolbox takes whole MP3 frames but headerless AAC. */
  private static Mp4 elementary(Input in) throws IOException {
    byte[] h = new byte[10];
    long at = 0, frames = 0, end = in.length();
    if (Mp4.fill(in, 0, h, 10) && h[0] == 'I' && h[1] == 'D' && h[2] == '3')
      at = 10 + ((h[6] & 127L) << 21 | (h[7] & 127L) << 14 | (h[8] & 127L) << 7 | h[9] & 127L);
    Mp4.Track t = new Mp4.Track();
    t.id = 1;
    while (at + 7 <= end && Mp4.fill(in, at, h, 7)) {
      int rate, channels, length, samples, header = 0;
      if ((h[0] & 255) == 255 && (h[1] & 246) == 240) {
        int index = (h[2] >> 2) & 15;
        if (index >= MediaProbe.ADTS_RATES.length || (h[6] & 3) != 0) break;
        rate = MediaProbe.ADTS_RATES[index];
        channels = (h[2] & 1) << 2 | (h[3] >> 6) & 3;
        header = (h[1] & 1) == 0 ? 9 : 7;
        length = (h[3] & 3) << 11 | (h[4] & 255) << 3 | (h[5] >> 5) & 7;
        samples = 1024;
        if (t.count == 0) {
          int asc = (((h[2] >> 6) & 3) + 1) << 11 | index << 7 | channels << 3;
          t.csd.add(new byte[]{(byte) (asc >> 8), (byte) asc});
        }
      } else {
        int[] f = MediaProbe.frame(h, 0);
        if (f == null || f[4] != 3) break;
        rate = f[1];
        samples = f[2];
        length = f[3];
        channels = (h[3] & 192) == 192 ? 1 : 2;
      }
      if (length <= header || at + length > end || t.count >= Mp4.SAMPLES_MAX) break;
      String type = header == 0 ? "audio/mpeg" : "audio/mp4a-latm";
      if (t.count == 0) { t.mime = type; t.rate = rate; t.channels = channels; }
      if (!type.equals(t.mime) || t.rate != rate || t.channels != channels) break;
      t.add(at + header, length - header, frames * 1_000_000 / rate, true);
      frames += samples;
      at += length;
    }
    if (t.count == 0) return null;
    t.durationUs = frames * 1_000_000 / t.rate;
    return Mp4.of(in, t);
  }

  /** Android's MediaMetadataRetriever keys, independent of track selection and decoder availability. */
  public String metadata(int key) {
    if (wav != null) {
      return switch (key) {
        case 9 -> Long.toString(wav.durationUs / 1000);
        case 10 -> "1";
        case 12 -> mime;
        case 16 -> "yes";
        case 20 -> wav.durationUs <= 0 ? null : Long.toString((wav.flac == null ? wav.dataSize : length) * 8_000_000L / wav.durationUs);
        case 38 -> Integer.toString(wav.rate);
        default -> null;
      };
    }
    Mp4.Track video = file.first(true), audio = file.first(false);
    long us = file.durationUs();
    return switch (key) {
      case 1 -> file.album;
      case 2 -> file.artist;
      case 4 -> file.composer;
      case 6 -> file.genre;
      case 7 -> file.title;
      case 8 -> file.year;
      case 9 -> us < 0 ? null : Long.toString(us / 1000);
      case 10 -> Integer.toString(count());
      case 12 -> mime;
      case 13 -> file.albumArtist;
      case 16 -> audio == null ? null : "yes";
      case 17 -> video == null ? null : "yes";
      case 18 -> video == null ? null : Integer.toString(video.width);
      case 19 -> video == null ? null : Integer.toString(video.height);
      case 20 -> us <= 0 ? null : Long.toString(file.length * 8_000_000L / us);
      case 24 -> video == null ? null : Integer.toString(video.rotation);
      case 32 -> video == null ? null : Integer.toString(video.count);
      case 38 -> audio == null ? null : Integer.toString(audio.rate);
      default -> null;
    };
  }

  public int frameIndex(long time, int option) {
    if (wav != null) return -1;
    Mp4.Track t = file.first(true);
    if (t == null || t.count == 0) return -1;
    if (time < 0) return 0;
    int before = t.syncBefore(time), after = t.syncAfter(time);
    int sample = switch (option) {
      case 0 -> before;
      case 1 -> after;
      case 2 -> after < 0 || time <= t.pts[before] || time - t.pts[before] <= t.pts[after] - time ? before : after;
      case 3 -> {
        int nearest = 0;
        for (int i = 1; i < t.count; i++)
          if (Math.abs((double) t.pts[i] - time) < Math.abs((double) t.pts[nearest] - time)) nearest = i;
        yield nearest;
      }
      default -> throw new IllegalArgumentException("Invalid frame option");
    };
    if (sample < 0) return -1;
    int index = 0;
    for (int i = 0; i < t.count; i++)
      if (t.pts[i] < t.pts[sample] || t.pts[i] == t.pts[sample] && i < sample) index++;
    return index;
  }

  public int[][] frames(int index, int count, int[] dimensions) {
    if (wav != null) throw new IllegalStateException("No video track");
    try { return FrameReader.read(file, index, count, dimensions); }
    catch (IOException e) { throw new IllegalStateException("Cannot decode frame " + index, e); }
  }

  public int count() { return selected.length; }

  private Mp4.Track track(int i) {
    if (i < 0 || i >= count()) throw new IllegalArgumentException("track " + i + " of " + count());
    return file.tracks.get(i);
  }

  public Map<String, Object> format(int index) {
    if (wav != null) {
      if (index != 0) throw new IllegalArgumentException("track " + index + " of 1");
      var fields = new LinkedHashMap<String, Object>();
      boolean pcm = wav.encoding != 0; // not A-law or ADPCM, which a WAV can hold too
      fields.put("mime", pcm ? "audio/raw" : "application/octet-stream");
      if (pcm) fields.put("pcm-encoding", wav.encoding);
      fields.put("track-id", 1);
      fields.put("durationUs", wav.durationUs);
      fields.put("sample-rate", wav.rate);
      fields.put("channel-count", wav.channels);
      fields.put("max-input-size", wav.chunk);
      return fields;
    }
    Mp4.Track t = track(index);
    var fields = new LinkedHashMap<String, Object>();
    fields.put("mime", t.mime == null ? "application/octet-stream" : t.mime);
    fields.put("track-id", t.id);
    fields.put("language", t.language);
    if (t.durationUs >= 0) fields.put("durationUs", t.durationUs);
    if (t.count > 0) fields.put("max-input-size", (int) Math.min(t.maxSize(), file.length) + (t.nalLength == 4 ? 20 : 1024));
    if (t.video()) {
      fields.put("width", t.width);
      fields.put("height", t.height);
      if (t.rotation != 0) fields.put("rotation-degrees", t.rotation);
      if (t.durationUs > 0 && t.count > 0) fields.put("frame-rate", (int) Math.round(t.count * 1e6 / t.durationUs));
    } else if (t.audio()) {
      fields.put("sample-rate", t.rate);
      fields.put("channel-count", t.channels);
    }
    for (int i = 0; i < t.csd.size(); i++) fields.put("csd-" + i, ByteBuffer.wrap(t.csd.get(i).clone()));
    return fields;
  }

  public int current() {
    if (wav != null) return selected[0] && next[0] < wav.sampleCount ? 0 : -1;
    int best = -1;
    for (int i = 0; i < count(); i++) {
      if (!selected[i] || next[i] >= track(i).count) continue;
      if (best == -1 || track(i).pts[next[i]] < track(best).pts[next[best]]) best = i;
    }
    return best;
  }

  public void select(int i, boolean enable) {
    if (wav != null) {
      if (i != 0) throw new IllegalArgumentException("track " + i + " of 1");
      if (enable && !selected[0]) next[0] = 0;
      selected[0] = enable;
      return;
    }
    Mp4.Track t = track(i);
    if (enable && !selected[i]) {
      int at = current();
      next[i] = at == -1 || next[at] == 0 ? 0 : t.syncBefore(track(at).pts[next[at]]);
    }
    selected[i] = enable;
  }

  public void seek(long time, int mode) {
    if (mode < 0 || mode > 2) throw new IllegalArgumentException("seek mode " + mode);
    if (wav != null) {
      long bytePos = Math.max(0, Math.min(wav.dataSize, (time * wav.rate / 1_000_000L) * wav.blockAlign));
      next[0] = (int) Math.min(wav.sampleCount, bytePos / wav.chunk);
      return;
    }
    for (int i = 0; i < count(); i++) {
      Mp4.Track t = track(i);
      if (t.count == 0) continue;
      int prev = t.syncBefore(time), after = t.syncAfter(time);
      next[i] = switch (mode) {
        case 1 -> after < 0 ? t.count : after;
        case 2 -> after < 0 || time <= t.pts[prev] || time - t.pts[prev] <= t.pts[after] - time ? prev : after;
        default -> prev;
      };
    }
  }

  public long time() {
    int i = current();
    if (i < 0) return -1;
    return wav != null ? wav.chunkTimeUs(next[0]) : track(i).pts[next[i]];
  }
  /** Whether track [i] is Opus of several streams, for which there is no decoder here. */
  public boolean severalStreams(int i) { return wav == null && track(i).severalStreams(); }

  /** How many samples, at 48 kHz, the file leaves out at the end of the current packet (a WebM's DiscardPadding). */
  public int trim() {
    int i = current();
    return wav != null || i < 0 || track(i).trims == null ? 0 : track(i).trims.getOrDefault(next[i], 0);
  }

  public int flags() {
    int i = current();
    if (i < 0) return -1;
    return wav != null ? 1 : (track(i).sync[next[i]] ? 1 : 0);
  }
  public boolean advance() {
    int i = current();
    if (i < 0) return false;
    next[i]++;
    return current() >= 0;
  }

  public long size() throws IOException {
    int i = current();
    if (i < 0) return -1;
    return wav != null ? wav.chunkSize(next[0]) : file.sampleSize(track(i), next[i]);
  }

  public int read(ByteBuffer out, int offset) throws IOException {
    int i = current();
    if (i < 0) return -1;
    if (wav != null) {
      int bytes = wav.chunkSize(next[0]);
      if (offset < 0 || offset > out.capacity() || bytes > out.capacity() - offset)
        throw new IllegalArgumentException("Not enough room for the sample");
      byte[] buf = new byte[bytes];
      int n = wav.read(next[0], buf);
      if (n <= 0) return -1;
      out.clear().position(offset).put(buf, 0, n).limit(offset + n).position(offset);
      return n;
    }
    int bytes = track(i).size[next[i]];
    if (offset < 0 || offset > out.capacity() || bytes > out.capacity() - offset)
      throw new IllegalArgumentException("Not enough room for the sample");
    byte[] sample = file.sample(track(i), next[i]);
    if (sample.length > out.capacity() - offset) throw new IllegalArgumentException("Not enough room for the sample");
    out.clear().position(offset).put(sample).limit(offset + sample.length).position(offset);
    return sample.length;
  }
}
