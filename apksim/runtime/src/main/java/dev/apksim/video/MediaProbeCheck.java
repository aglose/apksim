package dev.apksim.video;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.lang.reflect.Method;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.HexFormat;
import java.util.Random;

/**
 * scripts/check-media-probe.sh: {@link MediaProbe} on synthetic files of known durations (none 1000 ms, the fallback),
 * a non-MP3 that holds MP3-like bytes, and {@link ShadowSimMediaPlayer}'s descriptor probe on an interrupted thread,
 * which must leave the app's descriptor open and the flag set; {@link OggOpus} and {@link WebM} on files put together piece by piece; {@link Vorbis} and {@link Flac} on the sound fixture's files.
 * Exits 1 on any failure.
 */
public final class MediaProbeCheck {
  private static int failures;

  public static void main(String[] args) throws Exception {
    expect("wav 2.5 s", wav(2500), 2500);
    expect("flac 0.6 s", java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/files/stereo.flac")), 600);
    expect("a flac of 3.2 s with no sound in it falls back", flac(44100, 141120), MediaProbe.UNKNOWN_MS);
    expect("mp4 2.75 s, moov after 400 KB of mdat", mp4(2750, 400_000), 2750);
    expect("ogg vorbis 1.5 s", ogg(48000, 72000), 1500);
    expect("mp3 CBR, 60 frames at 128 kbps", mp3(60), 60 * 417 * 8 / 128);
    expect("adts, 43 frames at 44.1 kHz", adts(43), 43 * 1024 * 1000 / 44100);
    expect("mp3-like bytes in noise fall back", noise(), MediaProbe.UNKNOWN_MS);
    expect("garbage falls back", new byte[] {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}, MediaProbe.UNKNOWN_MS);
    opusPages();
    webm();
    interruptedProbe();
    vorbisTransform();
    vorbisSound();
    flacSound();
    extracted();
    loops();
    decoded();
    if (failures > 0) {
      System.out.println(failures + " media probe check(s) failed");
      System.exit(1);
    }
    System.out.println("media probe checks passed");
  }

  /** {@link Vorbis}'s fast transform against the sum that defines it. */
  private static void vorbisTransform() {
    double worst = 0;
    for (int n = 64; n <= 2048; n *= 2) {
      float[] x = new float[n / 2];
      Random random = new Random(n);
      for (int i = 0; i < x.length; i++) x[i] = random.nextFloat() - 0.5f;
      float[] fast = new Vorbis.Mdct(n).inverse(x);
      for (int i = 0; i < n; i += 7) {
        double sum = 0;
        for (int k = 0; k < n / 2; k++) sum += x[k] * Math.cos(Math.PI / (2 * n) * (2 * i + 1 + n / 2) * (2 * k + 1));
        worst = Math.max(worst, Math.abs(sum - fast[i]));
      }
    }
    check("the inverse MDCT is as defined", worst < 1e-3, "off by " + worst);
  }

  /** What is left of a track, piece by piece. */
  private static byte[] rest(Pcm p) throws java.io.IOException {
    java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
    for (; p.more(); p.advance()) out.write(p.read());
    return out.toByteArray();
  }

  private static short[] shorts(byte[] b) {
    short[] s = new short[b.length / 2];
    ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(s);
    return s;
  }

  /** What MediaExtractor gives for a WAV of each kind, an MP3 and an ADTS file, on both engines. */
  private static void extracted() throws Exception {
    short[] want = new short[40_000];
    for (int i = 0; i < want.length; i++) want[i] = (short) ((i * 37 & 0xff) - 128 << 8);  // 8 bits hold it
    for (int[] k : new int[][] {{1, 8, 0}, {1, 16, 0}, {1, 24, 0}, {1, 32, 0}, {3, 32, 0}, {3, 32, 1}}) {
      int width = k[1] / 8, fmt = k[2] == 0 ? 16 : 40, bytes = want.length * width;
      ByteBuffer b = le(28 + fmt + bytes);
      b.put(ascii("RIFF")).putInt(20 + fmt + bytes).put(ascii("WAVEfmt ")).putInt(fmt).putShort((short) (k[2] == 0 ? k[0] : 0xfffe)).putShort((short) 2)
          .putInt(48000).putInt(96000 * width).putShort((short) (2 * width)).putShort((short) k[1]);
      if (k[2] != 0) b.putShort((short) 22).putShort((short) k[1]).putInt(3).putShort((short) k[0]).put(new byte[14]);
      b.put(ascii("data")).putInt(bytes);
      for (short s : want) {
        if (k[0] == 3) b.putFloat(s / 32768f);
        else if (width == 1) b.put((byte) ((s >> 8) + 128));
        else for (int i = 0; i < width; i++) b.put((byte) (i < width - 2 ? 0x55 : s >> (i - width + 2) * 8));
      }
      Pcm p = Pcm.of(source(b.array()));
      String what = "wav of " + k[1] + (k[0] == 3 ? " bits, floats" : " bits") + (k[2] == 0 ? "" : ", extensible");
      boolean good = p.raw() && p.rate == 48000 && p.channels == 2 && p.durationUs() == 20_000 * 1000L / 48 && java.util.Arrays.equals(shorts(rest(p)), want);
      p.seek(100_000);
      check(what + ": 16 bits to an app, and from a sample on", good && p.timeUs() == 100_000
          && java.util.Arrays.equals(shorts(rest(p)), java.util.Arrays.copyOfRange(want, 9600, want.length)), p.most);
      byte[] cut = java.util.Arrays.copyOf(b.array(), b.capacity() / 2);
      check(what + ": cut short", rest(Pcm.of(source(cut))).length == (cut.length - 28 - fmt) / (2 * width) * 4, "");
    }
    byte[] wav = wav(100);
    wav[20] = 6;
    wav[34] = 8;
    Pcm law = Pcm.of(source(wav));
    check("wav: A-law is not called PCM", !law.raw() && law.mime.equals("audio/g711-alaw") && java.util.Arrays.equals(rest(law), java.util.Arrays.copyOfRange(wav, 44, wav.length)), law.mime);
    wav[20] = 2;
    check("wav: ADPCM has no track", Pcm.of(source(wav)) == null && MediaProbe.extracted(source(wav)) == null, "");
    wav = wav(100);
    for (int i = 40; i < 44; i++) wav[i] = 0;
    check("wav: one whose length was never written has no sound to an extractor, and does to a player", !Pcm.of(source(wav)).more()
        && pcm(wav, 0).length == 4410, "");
    java.nio.file.Path media = java.nio.file.Path.of("testapks/composeapp/app/src/main/assets/media");
    byte[] file = java.nio.file.Files.readAllBytes(media.resolve("mp3.mp3"));
    Mp4 mp3 = MediaProbe.extracted(source(file));
    Mp4.Track t = mp3.tracks.get(0);
    boolean whole = t.offset[0] > 0 && t.offset[t.count - 1] + t.size[t.count - 1] == file.length;
    for (int i = 0; i < t.count; i++) whole &= MediaProbe.frame(mp3.sample(t, i), 0) != null && (i == 0 || t.offset[i] == t.offset[i - 1] + t.size[i - 1]);
    String tag = new String(file, 0, (int) t.offset[0], StandardCharsets.ISO_8859_1);
    byte[] three = java.util.Arrays.copyOfRange(file, (int) t.offset[4], (int) t.offset[7] + 40);
    java.util.Arrays.fill(three, three.length - 40, three.length, (byte) 0);
    check("mp3: three frames in a row are no MP3 yet", MediaProbe.extracted(source(three)) == null, "");
    byte[] apart = new byte[(int) (t.offset[12] - t.offset[4]) + 300];
    for (int i = 4, to = 0; i < 12; i += 2, to += 100) for (int k = (int) t.offset[i]; k < t.offset[i + 2]; k++) apart[to++] = file[k];
    check("mp3: nor are pairs of them", MediaProbe.extracted(source(apart)) == null, "");
    byte[] tiny = java.util.Arrays.copyOf(new byte[] {(byte) 0xff, (byte) 0xf3, 0x10, 0}, 26);
    System.arraycopy(ascii("Xing"), 0, tiny, 21, 4);
    check("mp3: a tag that its frame has no room for", MediaProbe.extracted(source(tiny)) == null, "");
    check("mp3: its frames, without the tag in front", whole && (tag.contains("Info") || tag.contains("Xing")) && t.mime.equals("audio/mpeg"), t.count + " of " + t.durationUs + " us");
    file = java.nio.file.Files.readAllBytes(media.resolve("aac-lc.adts"));
    Mp4 adts = MediaProbe.extracted(source(file));
    t = adts.tracks.get(0);
    whole = t.offset[t.count - 1] + t.size[t.count - 1] == file.length;
    for (int i = 1; i < t.count; i++) whole &= t.offset[i] == t.offset[i - 1] + t.size[i - 1] + 7;
    check("adts: its frames, without their headers", whole && t.offset[0] == 7 && t.mime.equals("audio/mp4a-latm") && t.csd.get(0).length == 2 && t.aacProfile() == 2
        && t.durationUs == t.count * 1_024_000_000L / t.rate, t.count + " of " + t.durationUs + " us");
    check("noise is neither", MediaProbe.extracted(source(noise())) == null, "");
  }

  /** FLAC is lossless, and a file has the MD5 of its samples. */
  private static void flacSound() throws Exception {
    java.nio.file.Path dir = java.nio.file.Path.of("testapks/sound-fixture");
    byte[] file = java.nio.file.Files.readAllBytes(dir.resolve("files/stereo.flac"));
    byte[] tone = java.nio.file.Files.readAllBytes(dir.resolve("res/raw/flac.flac"));
    short[] all = pcm(file, 0);
    check("flac: the samples that were put in", java.util.Arrays.equals(md5(all), java.util.Arrays.copyOfRange(file, 26, 42)), all.length);
    check("flac: of one channel too", java.util.Arrays.equals(md5(pcm(tone, 0)), java.util.Arrays.copyOfRange(tone, 26, 42)), "");
    check("flac: of 24 bits", java.util.Arrays.equals(all, pcm(java.nio.file.Files.readAllBytes(dir.resolve("files/deep.flac")), 0)), "");
    for (String way : new String[] {"left_side", "right_side", "mid_side"}) {
      byte[] joined = java.nio.file.Files.readAllBytes(dir.resolve("files/" + way + ".flac"));
      int at = 42;
      if (joined[4] >= 0) for (boolean last = false; !last; ) {
        last = joined[at] < 0;
        at += 4 + ((joined[at + 1] & 255) << 16 | (joined[at + 2] & 255) << 8 | joined[at + 3] & 255);
      }
      int kept = (joined[at + 3] & 255) >> 4;
      check("flac: " + way, kept == (way.startsWith("l") ? 8 : way.startsWith("r") ? 9 : 10)
          && java.util.Arrays.equals(md5(pcm(joined, 0)), java.util.Arrays.copyOfRange(joined, 26, 42)), "kept as " + kept);
    }
    byte[] movie = java.nio.file.Files.readAllBytes(dir.resolve("files/flac.mp4"));
    Mp4.Track track = Mp4.read(source(movie)).tracks.get(0);
    Flac frames = track.csd.isEmpty() ? null : Flac.codec(track.csd.get(0));
    java.security.MessageDigest digest = java.security.MessageDigest.getInstance("MD5");
    for (int i = 0; frames != null && i < track.count; i++) {
      short[] s = frames.frame(java.util.Arrays.copyOfRange(movie, (int) track.offset[i], (int) track.offset[i] + track.size[i]));
      java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(s.length * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      b.asShortBuffer().put(s);
      digest.update(b.array());
    }
    check("flac: a frame at a time, out of an MP4", java.util.Arrays.equals(digest.digest(), java.util.Arrays.copyOfRange(file, 26, 42)), track.count);
    check("flac: a player's, out of an MP4", java.util.Arrays.equals(all, pcm(movie, 0)), "");
    boolean there = true;
    for (int ms : new int[] {599, 100, 333, 0}) {
      short[] rest = pcm(movie, ms);
      int off = all.length - ms * 44100 / 1000 * 2 - rest.length;
      there &= Math.abs(off) <= 2 && java.util.Arrays.equals(rest, java.util.Arrays.copyOfRange(all, all.length - rest.length, all.length));
    }
    check("flac: and its seeks, to a sample", there, "");
    byte[] hurt = movie.clone();
    for (int i = 0; i < 20; i++) hurt[(int) track.offset[2] + track.size[2] / 2 + i] ^= 0x55;
    short[] got = pcm(hurt, 0);
    int differ = 0, still = 0;
    for (int i = 0; i < Math.min(all.length, got.length); i++) if (got[i] != all[i]) { differ++; if (got[i] == 0) still++; }
    check("flac: a damaged frame of an MP4 is silent, and the rest in its place", got.length == all.length && differ > 1000 && differ == still && differ <= 2 * 4608,
        got.length + " samples, " + differ + " wrong, " + still + " silent");
    byte[] boast = java.util.Arrays.copyOf(file, 4096);
    boast[21] |= 1;  // 2^32 samples in 4 KB
    check("flac: no length is believed that the file has no room for", Flac.of(source(boast)) == null && MediaProbe.readMs(source(boast)) < 0, MediaProbe.readMs(source(boast)));
    byte[] longer = java.util.Arrays.copyOf(file, 12 << 20);  // as long as a song, where ten bytes a frame are no limit
    longer[21] |= 1;
    check("flac: nor in a longer file", MediaProbe.readMs(source(longer)) < 0, MediaProbe.readMs(source(longer)));
    byte[] high = java.nio.file.Files.readAllBytes(dir.resolve("files/high.mp4"));
    Mp4.Track above = Mp4.read(source(high)).tracks.get(0);
    check("flac: an MP4's of 96 kHz", above.rate == 96000
        && java.util.Arrays.equals(md5(pcm(high, 0)), java.util.Arrays.copyOfRange(above.csd.get(0), 26, 42)), above.rate);
    Pcm raw = Pcm.of(source(file));
    check("flac: an extractor's PCM", java.util.Arrays.equals(java.security.MessageDigest.getInstance("MD5").digest(rest(raw)),
        java.util.Arrays.copyOfRange(file, 26, 42)), "");
    raw.seek(333_000);
    check("flac: and after a seek, from the sample itself", raw.timeUs() == 14685 * 1_000_000L / 44100
        && raw.size() == (4 * 4608 - 14685) * 4 && java.util.Arrays.equals(shorts(rest(raw)), java.util.Arrays.copyOfRange(all, 14685 * 2, all.length)), raw.timeUs());
    boolean same = true;
    for (int ms : new int[] {1, 599, 100, 333, 95, 0, 450, 600}) {
      same &= java.util.Arrays.equals(pcm(file, ms), java.util.Arrays.copyOfRange(all, ms * 44100 / 1000 * 2, all.length));
    }
    check("flac: a seek goes to the sample", same, "");
    byte[] pipe = file.clone();  // as an encoder leaves it that could not go back
    pipe[21] &= (byte) 0xf0;
    java.util.Arrays.fill(pipe, 22, 42, (byte) 0);
    check("flac: no length said", java.util.Arrays.equals(all, pcm(pipe, 0)) && MediaProbe.durationMs(source(pipe)) == 600, MediaProbe.durationMs(source(pipe)));
    byte[] bad = file.clone();
    for (int i = 0; i < 20; i++) bad[bad.length / 2 + i] ^= 0x55;
    short[] heard = pcm(bad, 0);
    int silent = 0, wrong = 0;
    for (int i = 0; i < Math.min(all.length, heard.length); i++) {
      if (heard[i] != all[i]) {
        wrong++;
        if (heard[i] == 0) silent++;
      }
    }
    check("flac: a damaged frame is silent, and the rest in its place", heard.length == all.length && wrong > 1000 && wrong == silent && wrong <= 2 * 4608,
        heard.length + " samples, " + wrong + " wrong, " + silent + " silent");
    heard = pcm(java.util.Arrays.copyOf(file, file.length / 2), 0);
    check("flac: one that was cut short ends there", heard.length > 1000 && heard.length < all.length
        && java.util.Arrays.equals(heard, java.util.Arrays.copyOf(all, heard.length)), heard.length);
    // Without its first frame, as a copy from the middle of a longer file is.
    int head = 42;
    if (file[4] >= 0) for (boolean last = false; !last; ) {
      last = file[head] < 0;
      head += 4 + ((file[head + 1] & 255) << 16 | (file[head + 2] & 255) << 8 | file[head + 3] & 255);
    }
    int second = head + 2;
    while (file[second] != -1 || file[second + 1] != file[head + 1] || file[second + 4] != 1) second++;
    byte[] middle = java.util.Arrays.copyOf(file, head + file.length - second);
    System.arraycopy(file, second, middle, head, file.length - second);
    int frame = (file[10] & 255) << 8 | file[11] & 255;
    check("flac: one cut out of a longer one begins at once", java.util.Arrays.equals(pcm(middle, 0), java.util.Arrays.copyOfRange(all, frame * 2, all.length)), frame);
    // What looks like a frame of 65535 samples, again and again, and never is one.
    byte[] trap = java.util.Arrays.copyOf(file, 1 << 20);
    trap[4] |= (byte) 0x80;
    trap[8] = trap[9] = trap[10] = trap[11] = -1;
    byte[] bait = {-1, -8, 0x79, 0x10, 0, -1, -2, 0, 2};
    for (int i = 0, sum = 0; i < 7; i++) {
      sum ^= bait[i] & 255;
      for (int k = 0; k < 8; k++) sum = sum << 1 ^ ((sum & 128) != 0 ? 0x107 : 0);
      bait[7] = (byte) sum;
    }
    for (int i = 42; i < trap.length; i++) trap[i] = bait[(i - 42) % 9];
    long began = System.nanoTime();
    boolean none = pcm(trap, 0).length == 0;
    long took = (System.nanoTime() - began) / 1_000_000;
    check("flac: a file of false frames ends soon", none && took < 5000, took + " ms");
    // And what is a frame but for its checksum, whose few bytes make two channels of 65535 equal samples.
    byte[] cheap = {-1, -8, 0x79, 0x10, 0, -1, -2, 0, 0, 0, 1, 0, 0, 1, 0x55, 0x55};
    for (int i = 0, sum = 0; i < 7; i++) {
      sum ^= cheap[i] & 255;
      for (int k = 0; k < 8; k++) sum = sum << 1 ^ ((sum & 128) != 0 ? 0x107 : 0);
      cheap[7] = (byte) sum;
    }
    for (int i = 42; i < trap.length; i++) trap[i] = cheap[(i - 42) % 16];
    began = System.nanoTime();
    none = pcm(trap, 0).length == 0;
    took = (System.nanoTime() - began) / 1_000_000;
    check("flac: and one of false frames that are short and make much", none && took < 500, took + " ms");
  }

  private static short[] pcm(byte[] file, int ms) throws Exception {
    SoundReader r = SoundReader.open(source(file));
    if (ms > 0) r.seek(ms);
    java.nio.ShortBuffer all = java.nio.ShortBuffer.allocate(1 << 18);
    for (short[] pcm; (pcm = r.next()) != null; ) all.put(pcm);
    return java.util.Arrays.copyOf(all.array(), all.position());
  }

  private static byte[] md5(short[] pcm) throws Exception {
    ByteBuffer b = ByteBuffer.allocate(pcm.length * 2).order(ByteOrder.LITTLE_ENDIAN);
    b.asShortBuffer().put(pcm);
    return java.security.MessageDigest.getInstance("MD5").digest(b.array());
  }

  /** The sound fixture's Ogg Vorbis: 3 s of 700 Hz, the same samples after a seek. */
  private static void vorbisSound() throws Exception {
    byte[] file = java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/res/raw/vorbis.ogg"));
    SoundReader r = SoundReader.open(source(file));
    java.nio.ShortBuffer all = java.nio.ShortBuffer.allocate(44100 * 2 * 4);
    for (short[] pcm; (pcm = r.next()) != null; ) all.put(pcm);
    int frames = all.position() / 2, rises = 0;
    for (int i = 1; i < frames; i++) if (all.get(i * 2 - 2) < 0 && all.get(i * 2) >= 0) rises++;
    check("ogg vorbis: 3 s at 700 Hz", frames == 3 * 44100 && Math.abs(rises - 2100) <= 1, frames + " samples, " + rises + " waves");
    r.seek(1234);
    short[] pcm = r.next();
    boolean same = pcm != null;
    for (int i = 0; same && i < pcm.length; i++) same = pcm[i] == all.get(1234 * 44100 / 1000 * 2 + i);
    check("ogg vorbis: a seek goes to the sample", same, "");
    // Cropped: its first page of sound says that it has fewer samples than its packets make. Or cut from a longer one.
    for (int by : new int[] {-448, 100_000}) {
      byte[] cut = file.clone();
      for (int p = 0; p < cut.length; ) {
        int size = 27 + (cut[p + 26] & 0xff);
        for (int i = 27, segments = size; i < segments; i++) size += cut[p + i] & 0xff;
        ByteBuffer granule = ByteBuffer.wrap(cut, p + 6, 8).slice().order(ByteOrder.LITTLE_ENDIAN);
        if (granule.getLong(0) > 0) granule.putLong(0, granule.getLong(0) + by);
        p += size;
      }
      int lead = Math.max(0, -by) * 2;
      SoundReader c = SoundReader.open(source(cut));
      short[] heard = all(c), want = java.util.Arrays.copyOfRange(all.array(), lead, all.position());
      check("ogg vorbis: its samples numbered from " + by, java.util.Arrays.equals(heard, want), heard.length / 2 + " samples of " + want.length / 2);
      c.seek(1234);
      short[] there = c.next();
      check("ogg vorbis: a seek in it", there != null && there[0] == heard[1234 * 44100 / 1000 * 2] && there[1] == heard[1234 * 44100 / 1000 * 2 + 1], "");
    }
  }

  /** A loop's sound is as far ahead of the player as its output holds, which at a high speed is several turns. */
  private static void loops() {
    int apart = 0;
    for (int queued = 60; queued <= 70; queued++) if (!MediaSound.near((queued * 20) % 500 - queued * 20, 0, 500)) apart++;
    check("a loop of 500 ms at 20 times the speed keeps its place", apart == 0, apart + " of 11 judged apart");
    check("a seek in a loop does not", !MediaSound.near(250, 0, 500) && !MediaSound.near(400, 0, 0) && MediaSound.near(490, 10, 500), "");
  }

  /** What {@link SoundReader} makes of a codec's packets, where this computer has the decoders. */
  private static void decoded() throws Exception {
    if (!SimAudio.opusAvailable()) {
      System.out.println("skip decoded sound: no decoders in work/runtime");
      return;
    }
    java.nio.file.Path dir = java.nio.file.Path.of("testapks/sound-fixture");
    seeks("mp3 at 8 kbit/s", java.nio.file.Files.readAllBytes(dir.resolve("files/low.mp3")), 1500, 3 * 22050, 300);
    seeks("opus in an mp4", java.nio.file.Files.readAllBytes(dir.resolve("files/opus.mp4")), 510, 48000, 2000);
    seeks("aac that begins 0.6 s in", java.nio.file.Files.readAllBytes(dir.resolve("res/raw/late.m4a")), 300, 71481, 300);
    int late = all(SoundReader.open(source(thirteenHours(java.nio.file.Files.readAllBytes(dir.resolve("files/opus.mp4")))))).length;
    check("an mp4 cut to begin 13 hours in", Math.abs(late - 49 * 960) <= 10, late + " samples of " + 49 * 960);
    byte[] ogg = java.nio.file.Files.readAllBytes(dir.resolve("res/raw/opus.opus"));
    short[] loud = all(SoundReader.open(source(ogg)));
    byte[] quiet = ogg.clone();
    int head = 28;  // the first page's only packet
    quiet[head + 16] = 0;
    quiet[head + 17] = -6;
    double ratio = peak(all(SoundReader.open(source(quiet)))) / (double) peak(loud);
    check("an opus header's gain of -6 dB", Math.abs(ratio - 0.501) < 0.01, ratio);

    Mp4 packets = OggOpus.read(source(ogg));
    byte[] laced = opusWebm(packets, 4, 80);
    int ms = 100 * 20 - 6;
    check("a webm of no stated length", Math.abs(MediaProbe.durationMs(source(laced)) - ms) <= 1, MediaProbe.durationMs(source(laced)));
    seeks("opus laced in a webm", laced, 150, 100 * 960 - 312, 300);
    int samples = all(SoundReader.open(source(opusWebm(packets, 1, 50)))).length;
    check("holes of 30 ms add up", Math.abs(samples - (99 * 2400 + 960 - 312)) < 2400, samples + " samples of " + (99 * 2400 + 960 - 312));
    int frames = all(SoundReader.open(source(java.nio.file.Files.readAllBytes(dir.resolve("res/raw/webm.webm"))))).length;
    check("a webm's last packet ends where the file says", Math.abs(frames - 144_000) <= 1, frames);
    byte[][] two = {packets.sample(packets.tracks.get(0), 20), packets.sample(packets.tracks.get(0), 21)};
    // 27.5 ms left out of the last block's 40.
    frames = all(SoundReader.open(source(webmOf(packets, new int[] {0, 40}, xiph(two), xiph(two), 27_500_000)))).length;
    check("one laced too", Math.abs(frames - (40 * 48 + 600 - 312)) <= 1, frames);
    int stated = MediaProbe.durationMs(source(webmOf(packets, new int[] {0, 40}, xiph(two), xiph(two), 27_500_000)));
    check("and its length", stated == 46, stated);
    // 27.5 ms left out of the first block's two frames, and the next block goes on 12.5 ms after it began.
    ByteArrayOutputStream f = webmHead(packets.tracks.get(0).csd.get(0), 0);
    for (int at : new int[] {0, 40}) {
      f.writeBytes(element(0xa0, element(0xa1, block(1, at, 2, xiph(two))),
          element(0x75a2, ByteBuffer.allocate(4).putInt(at == 0 ? 0 : 27_500_000).array())));
    }
    f.writeBytes(element(0xa3, block(1, 53, 0x82, xiph(two))));
    frames = all(SoundReader.open(source(f.toByteArray()))).length;
    check("a block in the middle leaves out what it says", Math.abs(frames - (40 * 48 + 600 + 1920 - 312)) <= 48, frames);
    byte[] several = java.util.Arrays.copyOf(packets.tracks.get(0).csd.get(0), 22);
    several[18] = several[19] = 1;  // one stream of one channel, as family 0 has it
    check("opus of one stream, whatever its mapping's family", opens(webmOf(webmHead(several, 0), new int[] {0, 20}, two[0], two[1], 0)), "refused");
    several[19] = 2;
    check("opus of several streams is not played", opens(webmOf(packets, new int[] {0, 20}, two[0], two[1], 0))
        && !opens(webmOf(webmHead(several, 0), new int[] {0, 20}, two[0], two[1], 0)), "played");
    byte[] mapped = java.nio.file.Files.readAllBytes(dir.resolve("files/opus.mp4"));
    int box = new String(mapped, StandardCharsets.ISO_8859_1).indexOf("dOps") + 4;
    boolean plain = opens(mapped) && mapped[box + 10] == 0;
    mapped[box + 10] = 1;
    check("nor in an mp4", plain && !opens(mapped), "played");
    // A track that begins 1 s in, whose first packet (5 ms) is all lead, then a hole.
    frames = all(SoundReader.open(source(webmOf(packets, new int[] {1000, 1100}, new byte[] {(byte) 0x88}, two[0], 0)))).length;
    check("a hole after a late start adds to its silence", Math.abs(frames - (1120 * 48 - 312)) <= 2, frames + " samples of " + (1120 * 48 - 312));
    // A CodecDelay of 6.5 ms, where the codec's header has none.
    byte[] none = packets.tracks.get(0).csd.get(0).clone();
    none[10] = none[11] = 0;
    frames = all(SoundReader.open(source(webmOf(webmHead(none, 6_500_000), new int[] {0, 20}, two[0], two[1], 0)))).length;
    check("a webm's own lead-in", frames == 2 * 960 - 312, frames);
    for (int n : new int[] {240, 480, 640}) {
      int heard = all(SoundReader.open(source(shortOpus(packets, n)))).length;
      check("an ogg opus effect of " + n + " samples", Math.abs(heard - n) <= 1, heard);
    }
    if (SimAudio.decodersAvailable()) longAac(java.nio.file.Files.readAllBytes(dir.resolve("res/raw/aac.m4a")));
  }

  /** The file of 51 packets with 13 hours between its first and its second, played from the third on. */
  private static byte[] thirteenHours(byte[] mp4) {
    ByteBuffer b = ByteBuffer.wrap(mp4.clone());
    String all = new String(mp4, StandardCharsets.ISO_8859_1);
    int jump = 13 * 3600 * 4800, packet = 96, mdhd = all.indexOf("mdhd") + 4, stts = all.indexOf("stts") + 4;
    b.putInt(mdhd + 12, 4800).putInt(mdhd + 16, jump + 50 * packet);
    b.putInt(stts + 8, 1).putInt(stts + 12, jump).putInt(stts + 16, 50).putInt(stts + 20, packet);
    b.putInt(all.indexOf("elst") + 4 + 12, jump + packet);
    return b.array();
  }

  /** A block's contents after its flags: how its frames are laced, then the frames. */
  private static byte[] xiph(byte[][] of) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    b.write(of.length - 1);
    for (int k = 0; k < of.length - 1; k++) {
      for (int n = of[k].length; ; n -= 255) {
        b.write(Math.min(n, 255));
        if (n < 255) break;
      }
    }
    for (byte[] one : of) b.writeBytes(one);
    return b.toByteArray();
  }

  /** A WebM of two blocks at [ms], laced when they are the same, the second with [padNs] left out at its end. */
  private static byte[] webmOf(Mp4 from, int[] ms, byte[] first, byte[] second, int padNs) {
    return webmOf(webmHead(from.tracks.get(0).csd.get(0), 0), ms, first, second, padNs);
  }

  private static byte[] webmOf(ByteArrayOutputStream f, int[] ms, byte[] first, byte[] second, int padNs) {
    int flags = java.util.Arrays.equals(first, second) ? 2 : 0;
    f.writeBytes(element(0xa3, block(1, ms[0], 0x80 | flags, first)));
    byte[] last = element(0xa1, block(1, ms[1], flags, second));
    f.writeBytes(padNs == 0 ? element(0xa0, last) : element(0xa0, last, element(0x75a2, ByteBuffer.allocate(4).putInt(padNs).array())));
    return f.toByteArray();
  }

  private static ByteArrayOutputStream webmHead(byte[] opusHead, int delayNs) {
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    f.writeBytes(element(0x1a45dfa3, element(0x4282, ascii("webm"))));
    f.writeBytes(HexFormat.of().parseHex("1853806701ffffffffffffff"));
    f.writeBytes(element(0x1654ae6b, element(0xae, element(0xd7, new byte[] {1}), element(0x86, ascii("A_OPUS")), element(0x63a2, opusHead),
        delayNs == 0 ? new byte[0] : element(0x56aa, ByteBuffer.allocate(4).putInt(delayNs).array()),
        element(0xe1, element(0xb5, ByteBuffer.allocate(8).putDouble(48000).array()), element(0x9f, new byte[] {1})))));
    f.writeBytes(HexFormat.of().parseHex("1f43b67501ffffffffffffff"));
    f.writeBytes(element(0xe7, new byte[] {0}));
    return f;
  }

  /** An Ogg of one packet of 20 ms, whose last page says that [samples] of it are heard. */
  private static byte[] shortOpus(Mp4 from, int samples) throws Exception {
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    page(f, 9, 2, 0, from.tracks.get(0).csd.get(0), true);
    page(f, 9, 0, 0, ascii("OpusTags\0\0\0\0\0\0\0\0"), true);
    page(f, 9, 4, 312 + samples, from.sample(from.tracks.get(0), 20), true);
    return f.toByteArray();
  }

  /** 25 minutes without a hole: a packet of 1024 samples at 44.1 kHz is no whole number of microseconds. */
  private static void longAac(byte[] m4a) throws Exception {
    Mp4 from = Mp4.read(source(m4a));
    Mp4.Track t = from.tracks.get(0);
    byte[] least = from.sample(t, 0);
    for (int i = 1; i < t.count; i++) if (t.size[i] < least.length) least = from.sample(t, i);
    int length = least.length + 7, count = 65_000;
    byte[] file = new byte[count * length];
    for (int i = 0; i < count; i++) {
      int at = i * length;
      byte[] h = {(byte) 0xff, (byte) 0xf1, 0x50, (byte) (0x80 | length >> 11), (byte) (length >> 3), (byte) ((length & 7) << 5 | 0x1f), (byte) 0xfc};
      System.arraycopy(h, 0, file, at, 7);
      System.arraycopy(least, 0, file, at + 7, least.length);
    }
    long samples = 0;
    SoundReader r = SoundReader.open(source(file));
    for (short[] pcm; (pcm = r.next()) != null; ) samples += pcm.length / r.channels;
    r.close();
    check("no hole in 25 minutes of aac", samples <= count * 1024L && samples >= (count - 3) * 1024L, samples + " samples of " + count * 1024L);
  }

  /** A WebM of 100 packets of 20 ms, [lace] in a block, a block every [every] ms. */
  private static byte[] opusWebm(Mp4 from, int lace, int every) throws Exception {
    ByteArrayOutputStream f = webmHead(from.tracks.get(0).csd.get(0), 0);
    for (int i = 0; i + lace <= 100; i += lace) {
      byte[][] of = new byte[lace][];
      for (int k = 0; k < lace; k++) of[k] = from.sample(from.tracks.get(0), i + k);
      f.writeBytes(element(0xa3, block(1, i / lace * every, lace > 1 ? 0x82 : 0x80, lace > 1 ? xiph(of) : of[0])));
    }
    return f.toByteArray();
  }

  /** The length of a sound, and that a seek goes to the sample it would have come to. */
  private static void seeks(String name, byte[] file, int ms, int samples, int near) throws Exception {
    SoundReader r = SoundReader.open(source(file));
    short[] whole = all(r);
    int frames = whole.length / r.channels;
    check(name + ": its length", Math.abs(frames - samples) <= 1, frames + " samples of " + samples);
    r.seek(ms);
    short[] rest = all(r);
    int at = (int) ((long) ms * r.rate / 1000) * r.channels, worst = 0;
    for (int i = 0; i < rest.length && at + i < whole.length; i++) worst = Math.max(worst, Math.abs(rest[i] - whole[at + i]));
    check(name + ": a seek goes to the sample", Math.abs(rest.length - (whole.length - at)) <= r.channels && worst < near, rest.length + " samples of " + (whole.length - at) + ", off by " + worst);
    r.close();
  }

  private static boolean opens(byte[] file) throws Exception {
    SoundReader r = SoundReader.open(source(file));
    if (r != null) r.close();
    return r != null;
  }

  private static short[] all(SoundReader r) throws Exception {
    if (r == null) return new short[0];  // it has no sound
    java.nio.ShortBuffer b = java.nio.ShortBuffer.allocate(1 << 20);
    for (short[] pcm; (pcm = r.next()) != null; ) b.put(pcm);
    return java.util.Arrays.copyOf(b.array(), b.position());
  }

  private static int peak(short[] pcm) {
    int peak = 0;
    for (short s : pcm) peak = Math.max(peak, Math.abs(s));
    return peak;
  }

  private static void expect(String name, byte[] file, int ms) {
    int got = MediaProbe.durationMs(source(file));
    System.out.println((got == ms ? "ok   " : "FAIL ") + name + ": " + got + " ms (expected " + ms + ")");
    if (got != ms) failures++;
  }

  private static MediaProbe.Source source(byte[] file) {
    return new MediaProbe.Source() {
      @Override public long length() { return file.length; }
      @Override public int read(long pos, byte[] b, int off, int len) {
        if (pos >= file.length) return -1;
        int n = (int) Math.min(len, file.length - pos);
        System.arraycopy(file, (int) pos, b, off, n);
        return n;
      }
    };
  }

  private static void check(String name, boolean ok, Object got) {
    System.out.println((ok ? "ok   " : "FAIL ") + name + ": " + got);
    if (!ok) failures++;
  }

  /** The packets come back whole and at their times however the file's pages cut them, and a broken file is no more than a short one. */
  private static void opusPages() throws Exception {
    byte[] head = {'O', 'p', 'u', 's', 'H', 'e', 'a', 'd', 1, 2, 0x38, 1, (byte) 0x80, (byte) 0xbb, 0, 0, 0, 0, 0}, tags = ascii("OpusTags12345678");
    byte[][] packets = new byte[6][];
    int[] sizes = {200, 255, 70_000, 510, 3, 40};
    Random random = new Random(3);
    for (int i = 0; i < packets.length; i++) {
      random.nextBytes(packets[i] = new byte[sizes[i]]);
      packets[i][0] = (byte) (19 << 3);  // CELT, 20 ms, one frame
    }
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    page(f, 7, 2, 0, head, true);
    page(f, 9, 2, 0, ascii("another stream"), true);
    page(f, 7, 0, 0, tags, true);
    page(f, 7, 0, 960, packets[0], true);
    page(f, 9, 0, 5, ascii("in between"), true);
    page(f, 7, 0, 1920, packets[1], true);
    page(f, 7, 0, -1, java.util.Arrays.copyOf(packets[2], 65025), false);  // the first of a packet's two pages
    page(f, 7, 1, 2880, java.util.Arrays.copyOfRange(packets[2], 65025, 70_000), true);
    page(f, 7, 0, 3840, packets[3], true);
    page(f, 7, 0, 4800, packets[4], true);
    page(f, 7, 4, 5000, packets[5], true);  // the end, 200 samples into the last packet
    byte[] file = f.toByteArray();
    Mp4 ogg = OggOpus.read(source(file));
    Mp4.Track t = ogg.tracks.get(0);
    boolean whole = t.count == packets.length;
    for (int i = 0; whole && i < packets.length; i++) whole = java.util.Arrays.equals(packets[i], ogg.sample(t, i));
    check("ogg opus, 6 packets over pages", whole, t.count);
    long[] times = java.util.Arrays.copyOf(t.pts, t.count);
    long[] want = {0, 13_500, 33_500, 53_500, 73_500, 93_500};
    check("their times", java.util.Arrays.equals(times, want), java.util.Arrays.toString(times));
    check("its length", t.durationUs == (5000 - 312) * 1_000_000L / 48_000, t.durationUs);
    check("its channels", t.channels == 2, t.channels);
    Mp4.Track cut = OggOpus.read(source(java.util.Arrays.copyOf(file, 60_000))).tracks.get(0);
    check("cut short in its third packet", cut.count == 2, cut.count);
    check("ogg vorbis is not opus", OggOpus.read(source(ogg(48000, 72000))) == null, "no track");
    for (int i = 0; i < 2000; i++) {
      byte[] broken = file.clone();
      for (int k = 0; k < 4; k++) broken[random.nextInt(k < 2 ? 700 : broken.length)] = (byte) random.nextInt();
      try {
        Mp4 m = OggOpus.read(source(broken));
        if (m != null) for (int s = 0; s < m.tracks.get(0).count; s++) m.sample(m.tracks.get(0), s);
      } catch (java.io.IOException refused) {
        // an answer too
      } catch (RuntimeException e) {
        check("a broken ogg file", false, e);
        break;
      }
    }
  }

  /** A WebM as it is streamed (segment and clusters of unknown length), with each way a block's frames may be laced. */
  private static void webm() throws Exception {
    byte[] head = {'O', 'p', 'u', 's', 'H', 'e', 'a', 'd', 1, 2, 0x38, 1, (byte) 0x80, (byte) 0xbb, 0, 0, 0, 0, 0};
    Random random = new Random(5);
    byte[][] frames = new byte[13][];
    int[] sizes = {300, 40, 600, 7, 100, 90, 400, 64, 64, 64, 5, 5000, 20};
    for (int i = 0; i < frames.length; i++) random.nextBytes(frames[i] = new byte[sizes[i]]);
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    f.writeBytes(element(0x1a45dfa3, element(0x4282, ascii("webm"))));
    f.writeBytes(HexFormat.of().parseHex("1853806701ffffffffffffff"));  // the segment, for as long as it lasts
    f.writeBytes(element(0x1549a966, element(0x2ad7b1, new byte[] {0x0f, 0x42, 0x40}), element(0x4489, ByteBuffer.allocate(4).putFloat(1234).array())));
    f.writeBytes(element(0x1654ae6b,
        element(0xae, element(0xd7, new byte[] {1}), element(0x86, ascii("S_TEXT/UTF8"))),
        element(0xae, element(0xd7, new byte[] {2}), element(0x86, ascii("A_OPUS")), element(0x63a2, head), element(0x56aa, new byte[] {0x63, 0x2e, (byte) 0xa0}),
            element(0x56bb, new byte[] {4, (byte) 0xc4, (byte) 0xb4, 0}), element(0xe1, element(0xb5, ByteBuffer.allocate(8).putDouble(48000).array()), element(0x9f, new byte[] {2}))),
        element(0xae, element(0xd7, new byte[] {3}), element(0x86, ascii("V_VP9")), element(0xe0, element(0xb0, new byte[] {1, 64}), element(0xba, new byte[] {(byte) 240})))));
    f.writeBytes(HexFormat.of().parseHex("1f43b675ff"));  // a cluster, until the next
    f.writeBytes(element(0xe7, new byte[] {0}));
    f.writeBytes(element(0xa3, block(2, 0, 0x80, frames[0])));
    f.writeBytes(element(0xa3, block(1, 5, 0x80, ascii("a subtitle"))));
    f.writeBytes(element(0xa3, block(2, 20, 0x82, new byte[] {2, 40, (byte) 255, (byte) 255, 90}, frames[1], frames[2], frames[3])));  // Xiph
    f.writeBytes(element(0xa0, element(0xa1, block(3, 33, 0, frames[11]))));  // a key frame: it refers to no other
    f.writeBytes(HexFormat.of().parseHex("1f43b67501ffffffffffffff"));
    f.writeBytes(element(0xe7, new byte[] {1, 0}));
    f.writeBytes(element(0xa3, block(2, -16, 0x86, new byte[] {2, 0x41, (byte) 0x90, 0x5e, (byte) 0xc9}, frames[6], frames[5], frames[4])));  // EBML: 400, 310 less
    f.writeBytes(element(0xa3, block(2, 4, 0x84, new byte[] {2}, frames[7], frames[8], frames[9])));  // all the same
    f.writeBytes(element(0xa0, element(0xa1, block(3, 10, 0, frames[12])), element(0xfb, new byte[] {-33})));
    f.writeBytes(element(0x1c53bb6b, ascii("cues")));
    f.writeBytes(element(0xa3, block(2, 24, 0x80, frames[10])));
    byte[] file = f.toByteArray();
    check("a webm", WebM.looksLike(source(file)) && !Mp4.looksLike(source(file)), "known by its first bytes");
    Mp4 m = WebM.read(source(file));
    check("its tracks, but for the subtitles", m.tracks.size() == 2 && m.tracks.get(0).mime.equals("audio/opus") && m.tracks.get(1).mime.equals("video/x-vnd.on2.vp9"), m.tracks.size());
    Mp4.Track sound = m.tracks.get(0), video = m.tracks.get(1);
    int[] heard = {0, 1, 2, 3, 6, 5, 4, 7, 8, 9, 10};
    boolean whole = sound.count == heard.length;
    for (int i = 0; whole && i < heard.length; i++) whole = java.util.Arrays.equals(frames[heard[i]], m.sample(sound, i));
    check("its opus frames, laced and not", whole, sound.count);
    long[] times = java.util.Arrays.copyOf(sound.pts, sound.count), want = {0, 20_000, 20_000, 20_000, 240_000, 240_000, 240_000, 260_000, 260_000, 260_000, 280_000};
    check("their times", java.util.Arrays.equals(times, want), java.util.Arrays.toString(times));
    check("what the decoder is told", sound.rate == 48000 && sound.channels == 2 && java.util.Arrays.equals(sound.csd.get(0), head)
        && ByteBuffer.wrap(sound.csd.get(1)).order(ByteOrder.nativeOrder()).getLong() == 6_500_000 && ByteBuffer.wrap(sound.csd.get(2)).order(ByteOrder.nativeOrder()).getLong() == 80_000_000, sound.csd.size());
    check("its length", sound.durationUs == 1_234_000 && video.durationUs == 1_234_000, sound.durationUs);
    check("its pictures", video.width == 320 && video.height == 240 && video.count == 2 && java.util.Arrays.equals(frames[11], m.sample(video, 0)) && java.util.Arrays.equals(frames[12], m.sample(video, 1)), video.count);
    check("which are key frames", video.sync[0] && !video.sync[1], video.sync[0] + " " + video.sync[1]);
    long[] furthest = {0};
    int clusters = java.util.HexFormat.of().formatHex(file).indexOf("1f43b675") / 2;
    MediaProbe.Source counted = new MediaProbe.Source() {
      @Override public long length() { return file.length; }
      @Override public int read(long pos, byte[] b, int off, int len) throws java.io.IOException {
        furthest[0] = Math.max(furthest[0], pos);
        return source(file).read(pos, b, off, len);
      }
    };
    check("its length without reading its sound", MediaProbe.durationMs(counted) == 1234 && furthest[0] <= clusters, furthest[0] + " of " + file.length);
    Mp4.Track cut = WebM.read(source(java.util.Arrays.copyOf(file, file.length - 400))).tracks.get(0);
    check("cut short in a block", cut.count == 4, cut.count);
    // What a small file may ask for: 256 empty frames in 8 bytes, for a few tracks at once; and tracks of 2 bytes each.
    ByteArrayOutputStream many = new ByteArrayOutputStream(), blocks = new ByteArrayOutputStream();
    many.writeBytes(element(0x1a45dfa3, element(0x4282, ascii("webm"))));
    for (int t = 1; t <= 8; t++) {
      many.writeBytes(element(0xae, element(0xd7, new byte[] {(byte) t})));
      byte[] laced = element(0xa3, block(t, 0, 0x84, new byte[] {(byte) 255}));
      for (int i = 0; i < Mp4.SAMPLES_MAX / 256 / 4; i++) blocks.writeBytes(laced);
    }
    many.writeBytes(blocks.toByteArray());
    refused("a webm of more frames in all than any file has", many.toByteArray(), "frames");
    many.reset();
    many.writeBytes(element(0x1a45dfa3, element(0x4282, ascii("webm"))));
    for (int i = 0; i < 1000; i++) many.writeBytes(element(0xae));
    refused("a webm of a thousand tracks", many.toByteArray(), "tracks");
    referredTo();
    for (int i = 0; i < 4000; i++) {
      byte[] broken = file.clone();
      for (int k = 0; k < 4; k++) broken[random.nextInt(k < 2 ? 700 : broken.length)] = (byte) random.nextInt();
      try {
        Mp4 b = WebM.read(source(broken));
        if (b != null) for (Mp4.Track t : b.tracks) for (int s = 0; s < t.count; s++) b.sample(t, s);
      } catch (java.io.IOException refused) {
        // an answer too
      } catch (RuntimeException e) {
        check("a broken webm file", false, e);
        break;
      }
    }
  }

  /** A file of a megabyte that says of one block, again and again, that it refers to another. */
  private static void referredTo() throws Exception {
    ByteArrayOutputStream f = new ByteArrayOutputStream();
    f.writeBytes(element(0x1a45dfa3, element(0x4282, ascii("webm"))));
    f.writeBytes(element(0xae, element(0xd7, new byte[] {1}), element(0x86, ascii("V_VP8")), element(0xe0, element(0xb0, new byte[] {64}), element(0xba, new byte[] {64}))));
    f.writeBytes(HexFormat.of().parseHex("a001ffffffffffffff"));  // a block group, as long as the file
    f.writeBytes(element(0xa1, block(1, 0, 0, new byte[] {1})));
    byte[] laced = element(0xa3, block(1, 1, 0x84, new byte[] {(byte) 255}));
    for (int i = 0; i < 12_000; i++) f.writeBytes(laced);
    for (int i = 0; i < 500_000; i++) f.writeBytes(element(0xfb));
    java.util.concurrent.FutureTask<Mp4> read = new java.util.concurrent.FutureTask<>(() -> WebM.read(source(f.toByteArray())));
    Thread t = new Thread(read, "read");
    t.setDaemon(true);
    t.start();
    try {
      Mp4.Track v = read.get(20, java.util.concurrent.TimeUnit.SECONDS).tracks.get(0);
      check("a block referred from half a million times", v.count == 1 + 12_000 * 256 && !v.sync[0], v.count);
    } catch (java.util.concurrent.TimeoutException e) {
      check("a block referred from half a million times", false, "still reading after 20 s");
    }
  }

  private static void refused(String name, byte[] file, String why) {
    try {
      WebM.read(source(file));
      check(name, false, "read");
    } catch (java.io.IOException e) {
      check(name, e.getMessage().contains(why), e.getMessage());
    }
  }

  /** An EBML element, its length in as few bytes as it takes. */
  private static byte[] element(int id, byte[]... contents) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    int n = 0, width = 1;
    for (byte[] c : contents) n += c.length;
    for (int i = 3; i >= 0; i--) if (id >>> 8 * i != 0) b.write(id >>> 8 * i);
    while (n >= (1 << 7 * width) - 1) width++;
    for (int i = width - 1; i >= 0; i--) b.write((n | 1 << 7 * width) >>> 8 * i);
    for (byte[] c : contents) b.writeBytes(c);
    return b.toByteArray();
  }

  /** A block's contents: the track's number, its time in the cluster, flags, then the lacing and the frames. */
  private static byte[] block(int track, int time, int flags, byte[]... rest) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    b.write(0x80 | track);
    b.write(time >> 8);
    b.write(time);
    b.write(flags);
    for (byte[] r : rest) b.writeBytes(r);
    return b.toByteArray();
  }

  /** One page of one packet, or of the beginning of one (whole segments of 255 bytes). */
  private static void page(ByteArrayOutputStream out, int serial, int flags, long granule, byte[] data, boolean last) {
    int segments = data.length / 255 + (last ? 1 : 0);
    ByteBuffer h = le(27 + segments);
    h.put(ascii("OggS")).put((byte) 0).put((byte) flags).putLong(granule).putInt(serial).putInt(0).putInt(0).put((byte) segments);
    for (int i = 0; i < segments; i++) h.put((byte) (i < data.length / 255 ? 255 : data.length % 255));
    out.writeBytes(h.array());
    out.writeBytes(data);
  }

  private static void interruptedProbe() throws Exception {
    File f = File.createTempFile("apksim-probe", ".wav");
    f.deleteOnExit();
    byte[] data = wav(2500);
    try (FileOutputStream out = new FileOutputStream(f)) { out.write(data); }
    try (FileInputStream app = new FileInputStream(f)) {
      FileDescriptor fd = app.getFD();
      Method m = ShadowSimMediaPlayer.class.getDeclaredMethod("fdDuration", FileDescriptor.class, long.class, long.class);
      m.setAccessible(true);
      Thread.currentThread().interrupt();
      int ms = (int) m.invoke(null, fd, 0L, (long) data.length);
      boolean flag = Thread.interrupted();
      boolean open = fd.valid() && app.read() == 'R';
      boolean ok = ms == 2500 && flag && open;
      System.out.println((ok ? "ok   " : "FAIL ") + "probe on an interrupted thread: " + ms + " ms, flag kept " + flag + ", app's descriptor open " + open);
      if (!ok) failures++;
    }
  }

  private static ByteBuffer le(int n) { return ByteBuffer.allocate(n).order(ByteOrder.LITTLE_ENDIAN); }

  private static byte[] ascii(String s) { return s.getBytes(StandardCharsets.ISO_8859_1); }

  static byte[] wav(int ms) {
    int rate = 44100, bytes = rate * 2 * ms / 1000;
    ByteBuffer b = le(44 + bytes);
    b.put(ascii("RIFF")).putInt(36 + bytes).put(ascii("WAVE"));
    b.put(ascii("fmt ")).putInt(16).putShort((short) 1).putShort((short) 1).putInt(rate).putInt(rate * 2)
        .putShort((short) 2).putShort((short) 16);
    b.put(ascii("data")).putInt(bytes);
    return b.array();
  }

  private static byte[] flac(int rate, long samples) {
    byte[] b = new byte[42 + 100];
    System.arraycopy(ascii("fLaC"), 0, b, 0, 4);
    b[4] = (byte) 0x80; b[7] = 34;  // last metadata block, STREAMINFO, 34 bytes
    // bytes 18..21: sample rate (20 bits), channels-1 (3), bits-1 (5), total samples' top 4 bits; 22..25 the rest.
    long packed = ((long) rate << 44) | (1L << 41) | (15L << 36) | samples;
    for (int i = 0; i < 8; i++) b[18 + i] = (byte) (packed >>> (56 - 8 * i));
    return b;
  }

  private static byte[] box(String type, byte[] body) {
    ByteBuffer b = ByteBuffer.allocate(8 + body.length);
    b.putInt(8 + body.length).put(ascii(type)).put(body);
    return b.array();
  }

  private static byte[] mp4(int ms, int mdat) throws Exception {
    ByteBuffer mvhd = ByteBuffer.allocate(100);
    mvhd.putInt(0).putInt(0).putInt(0).putInt(1000).putInt(ms);  // version/flags, created, modified, timescale, duration
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    out.write(box("ftyp", ascii("M4A \0\0\0\0isomM4A ")));
    out.write(box("mdat", new byte[mdat]));
    out.write(box("moov", box("mvhd", mvhd.array())));
    return out.toByteArray();
  }

  private static byte[] ogg(int rate, long samples) {
    ByteBuffer ident = le(30);
    ident.put((byte) 1).put(ascii("vorbis")).putInt(0).put((byte) 2).putInt(rate);
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    page(out, 1, 0, 0, ident.array(), true);
    page(out, 1, 0, samples / 2, new byte[200], true);
    page(out, 1, 0, samples, new byte[200], true);
    return out.toByteArray();
  }

  private static byte[] mp3(int frames) {
    byte[] b = new byte[frames * 417];  // MPEG-1 Layer III, 128 kbps, 44.1 kHz, no padding: 417 bytes a frame
    for (int f = 0; f < frames; f++) {
      b[f * 417] = (byte) 0xff; b[f * 417 + 1] = (byte) 0xfb; b[f * 417 + 2] = (byte) 0x90; b[f * 417 + 3] = 0x40;
    }
    return b;
  }

  private static byte[] adts(int frames) {
    int length = 200;
    byte[] b = new byte[frames * length];
    new Random(488).nextBytes(b);
    for (int f = 0; f < frames; f++) {
      int i = f * length;  // AAC-LC, 44.1 kHz (index 4), stereo, one raw data block
      b[i] = (byte) 0xff; b[i + 1] = (byte) 0xf1; b[i + 2] = (byte) (0x40 | (4 << 2)); b[i + 3] = (byte) 0x80;
      b[i + 4] = (byte) (length >> 3); b[i + 5] = (byte) ((length & 7) << 5 | 0x1f); b[i + 6] = (byte) 0xfc;
    }
    return b;
  }

  private static byte[] noise() {
    byte[] b = new byte[6000];
    new Random(488).nextBytes(b);
    b[0] = 0x12;  // no container's magic
    b[1500] = (byte) 0xff; b[1501] = (byte) 0xfb; b[1502] = (byte) 0x90; b[1503] = 0x40;  // one MP3-looking header
    return b;
  }
}
