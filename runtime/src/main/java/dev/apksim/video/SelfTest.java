package dev.apksim.video;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.SurfaceTexture;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.view.Surface;
import android.view.TextureView;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Checks for the `selftest` control command: the video paths, without a server or a signed-in app. */
public final class SelfTest {
  private SelfTest() {}

  /** libwebrtc's JavaI420Buffer.cropAndScale, a native method with 19 arguments. */
  public static String scale() throws Exception {
    ClassLoader cl = SelfTest.class.getClassLoader();
    Class<?> buf = Class.forName("org.webrtc.JavaI420Buffer", true, cl);
    Object src = buf.getMethod("allocate", int.class, int.class).invoke(null, 64, 48);
    ByteBuffer y = (ByteBuffer) buf.getMethod("getDataY").invoke(src);
    for (int i = 0; i < 64 * 48; i++) y.put(i, (byte) (i % 64 * 4));
    Object out = buf.getMethod("cropAndScale", int.class, int.class, int.class, int.class, int.class, int.class)
        .invoke(src, 0, 0, 64, 48, 32, 24);
    Class<?> i420 = Class.forName("org.webrtc.VideoFrame$I420Buffer", true, cl);
    ByteBuffer oy = (ByteBuffer) i420.getMethod("getDataY").invoke(out);
    int w = (int) i420.getMethod("getWidth").invoke(out);
    int first = oy.get(0) & 255;
    int last = oy.get(31) & 255;
    return "scale " + w + "x" + i420.getMethod("getHeight").invoke(out) + " row0 " + first + ".." + last
        + (w == 32 && first < 10 && last > 240 ? " ok" : " WRONG");
  }

  /** Runs the MediaCodec check that fits the file's type. */
  public static String file(Context context, String file) throws Exception {
    String f = file.toLowerCase(java.util.Locale.ROOT);
    if (f.endsWith(".aac")) return audio(file, false);
    if (f.endsWith(".mp3")) return audio(file, true);
    if (f.endsWith(".ivf")) return codec(context, file, VideoToolbox.CODEC_VP9);
    return codec(context, file, f.endsWith(".h265") || f.endsWith(".hevc"));
  }

  public static String codec(Context context, String file, boolean hevc) throws Exception {
    return codec(context, file, hevc ? VideoToolbox.CODEC_HEVC : VideoToolbox.CODEC_AVC);
  }

  /**
   * Decodes an Annex B H.264 or HEVC file (access units split at AUDs), or an IVF file of VP9 frames, through
   * MediaCodec onto a Surface.
   */
  public static String codec(Context context, String file, int kind) throws Exception {
    boolean hevc = kind == VideoToolbox.CODEC_HEVC, vp9 = kind == VideoToolbox.CODEC_VP9;
    byte[] all = Files.readAllBytes(Path.of(file));
    List<int[]> units = new ArrayList<>();
    int start = -1;
    if (vp9) {
      // IVF: a 32-byte header (its length at 6), then per frame 4 bytes of size and 8 of pts.
      int at = (all[6] & 255) | (all[7] & 255) << 8;
      while (at + 12 <= all.length) {
        int size = (all[at] & 255) | (all[at + 1] & 255) << 8 | (all[at + 2] & 255) << 16 | (all[at + 3] & 255) << 24;
        if (size <= 0 || at + 12 + size > all.length) break;
        units.add(new int[] {at + 12, at + 12 + size});
        at += 12 + size;
      }
    }
    for (int i = 0; !vp9 && i + 4 < all.length; i++) {
      boolean aud = hevc ? (all[i + 4] >> 1 & 0x3f) == 35 : (all[i + 4] & 0x1f) == 9;
      if (all[i] == 0 && all[i + 1] == 0 && all[i + 2] == 0 && all[i + 3] == 1 && aud) {
        if (start >= 0) units.add(new int[] {start, i});
        start = i;
      }
    }
    if (start >= 0 && !vp9) units.add(new int[] {start, all.length});
    SurfaceTexture texture = new SurfaceTexture(false);
    VideoSurfaces.attach(texture, new TextureView(context));
    Surface surface = new Surface(texture);
    // By name, as media players create codecs (and the lookup that once fell back to Robolectric's 512-byte default).
    MediaCodec codec = MediaCodec.createByCodecName(vp9 ? ShadowSimMediaCodec.VP9_DECODER
        : hevc ? ShadowSimMediaCodec.HEVC_DECODER : ShadowSimMediaCodec.AVC_DECODER);
    codec.configure(MediaFormat.createVideoFormat(vp9 ? ShadowSimMediaCodec.VP9_MIME
        : hevc ? MediaFormat.MIMETYPE_VIDEO_HEVC : MediaFormat.MIMETYPE_VIDEO_AVC, vp9 ? 1280 : 640, vp9 ? 720 : 360), surface, null, 0);
    codec.start();
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    int rendered = 0;
    long pts = 0;
    long lastOut = Long.MIN_VALUE;
    boolean ordered = true;
    // pts here rise in decode order. VideoToolbox gives each input's picture back with its pts, so they must leave in
    // that order. libavcodec puts pictures in presentation order and labels each with the pts of the input that
    // carried it, so those labels leave shuffled: there every pts must leave once (the player check is apksim://video).
    java.util.Set<Long> seen = new java.util.HashSet<>();
    for (int[] u : units) {
      int in = codec.dequeueInputBuffer(10_000);
      if (in < 0) continue;
      ByteBuffer b = codec.getInputBuffer(in);
      b.clear();
      b.put(all, u[0], u[1] - u[0]);
      codec.queueInputBuffer(in, 0, u[1] - u[0], pts, 0);
      pts += 66_666;
      int out = codec.dequeueOutputBuffer(info, 10_000);
      if (out >= 0) {
        ordered &= VideoToolbox.REORDERS ? seen.add(info.presentationTimeUs) : info.presentationTimeUs >= lastOut;
        lastOut = info.presentationTimeUs;
        codec.releaseOutputBuffer(out, true);
        if (VideoSurfaces.picture(texture) != null) rendered++;
      }
    }
    // End of stream: the pictures the decoder held back to put them in presentation order come out now, the
    // end-of-stream buffer last.
    int in = codec.dequeueInputBuffer(10_000);
    if (in >= 0) codec.queueInputBuffer(in, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
    for (int tries = 0; tries < 10; tries++) {
      int last = codec.dequeueOutputBuffer(info, 10_000);
      if (last < 0) break;
      boolean end = (info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
      if (info.size > 0) {
        rendered++;
        ordered &= VideoToolbox.REORDERS ? seen.add(info.presentationTimeUs) : info.presentationTimeUs >= lastOut;
        lastOut = info.presentationTimeUs;
      }
      codec.releaseOutputBuffer(last, info.size > 0);
      if (end) break;
    }
    String name = codec.getName();
    codec.stop();
    codec.release();
    Bitmap p = VideoSurfaces.picture(texture);
    VideoSurfaces.detach(texture);
    if (p == null) return "codec " + name + ": nothing drawn from " + units.size() + " units";
    int c = p.getPixel(p.getWidth() / 16, p.getHeight() / 2);  // testsrc2's leftmost bar, red.
    boolean red = (c >> 16 & 255) > 200 && (c & 255) < 60;
    return String.format("codec %s: %d of %d units drawn%s, %dx%d, left bar #%06x%s", name, rendered, units.size(),
        ordered ? "" : " OUT OF ORDER", p.getWidth(), p.getHeight(), c & 0xffffff,
        units.size() > 0 && rendered == units.size() && ordered && red ? " ok" : " WRONG");
  }

  /**
   * Decodes an ADTS AAC or MP3 file through MediaCodec and plays the PCM through AudioTrack, as a media player does,
   * then checks the sound is not silence and that the playback head took real time to get through it.
   */
  public static String audio(String file, boolean mp3) throws Exception {
    byte[] all = Files.readAllBytes(Path.of(file));
    List<int[]> frames = new ArrayList<>();
    int rate = 0, channels = 0;
    byte[] asc = null;
    for (int i = 0; i + 7 <= all.length;) {
      int b1 = all[i + 1] & 255, b2 = all[i + 2] & 255, b3 = all[i + 3] & 255;
      if ((all[i] & 255) != 0xff || (b1 & 0xe0) != 0xe0) {
        i++;
        continue;
      }
      int len;
      if (mp3) {
        // MPEG-1 Layer III only: 144 * bitrate / rate + padding.
        int[] kbps = {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0};
        int[] rates = {44100, 48000, 32000, 0};
        int bitrate = kbps[b2 >> 4] * 1000, r = rates[b2 >> 2 & 3];
        if (bitrate == 0 || r == 0) {
          i++;
          continue;
        }
        rate = r;
        channels = (b3 >> 6) == 3 ? 1 : 2;
        len = 144 * bitrate / r + (b2 >> 1 & 1);
        frames.add(new int[] {i, len});
      } else {
        int[] rates = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
        int object = (b2 >> 6) + 1, index = b2 >> 2 & 15, config = (b2 & 1) << 2 | b3 >> 6;
        len = (b3 & 3) << 11 | (all[i + 4] & 255) << 3 | (all[i + 5] & 255) >> 5;
        int header = (b1 & 1) == 0 ? 9 : 7;  // with or without CRC
        rate = rates[Math.min(index, 12)];
        channels = config;
        asc = new byte[] {(byte) (object << 3 | index >> 1), (byte) ((index & 1) << 7 | config << 3)};
        frames.add(new int[] {i + header, len - header});
      }
      i += Math.max(len, 1);
    }
    if (frames.isEmpty()) return "audio: no frames in " + file;
    MediaFormat format = MediaFormat.createAudioFormat(mp3 ? MediaFormat.MIMETYPE_AUDIO_MPEG : MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels);
    if (asc != null) format.setByteBuffer("csd-0", ByteBuffer.wrap(asc));
    MediaCodec codec = MediaCodec.createByCodecName(mp3 ? ShadowSimMediaCodec.MP3_DECODER : ShadowSimMediaCodec.AAC_DECODER);
    codec.configure(format, null, null, 0);
    codec.start();
    java.io.ByteArrayOutputStream pcm = new java.io.ByteArrayOutputStream();
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    for (int[] f : frames) {
      int in = codec.dequeueInputBuffer(10_000);
      if (in < 0) continue;
      ByteBuffer b = codec.getInputBuffer(in);
      b.clear();
      b.put(all, f[0], Math.min(f[1], all.length - f[0]));
      codec.queueInputBuffer(in, 0, b.position(), 0, 0);
      int out = codec.dequeueOutputBuffer(info, 10_000);
      if (out >= 0) {
        ByteBuffer o = codec.getOutputBuffer(out);
        byte[] chunk = new byte[info.size];
        o.position(info.offset);
        o.get(chunk);
        pcm.write(chunk);
        codec.releaseOutputBuffer(out, false);
      }
    }
    String name = codec.getName();
    codec.stop();
    codec.release();
    byte[] samples = pcm.toByteArray();
    double sum = 0;
    ByteBuffer le = ByteBuffer.wrap(samples).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i + 1 < samples.length; i += 2) sum += Math.pow(le.getShort(i) / 32768.0, 2);
    double rms = samples.length > 1 ? Math.sqrt(sum / (samples.length / 2)) : 0;
    int frameBytes = 2 * channels;
    int total = samples.length / frameBytes;
    android.media.AudioTrack track = new android.media.AudioTrack.Builder()
        .setAudioFormat(new android.media.AudioFormat.Builder().setSampleRate(rate)
            .setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(channels == 1 ? android.media.AudioFormat.CHANNEL_OUT_MONO : android.media.AudioFormat.CHANNEL_OUT_STEREO).build())
        .setBufferSizeInBytes(rate / 4 * frameBytes)
        .build();
    long t0 = System.nanoTime();
    track.play();
    // As ExoPlayer does: non-blocking writes, topping the buffer up as the head moves.
    ByteBuffer src = ByteBuffer.wrap(samples);
    while (src.hasRemaining() && System.nanoTime() - t0 < 30_000_000_000L) {
      if (track.write(src, src.remaining(), android.media.AudioTrack.WRITE_NON_BLOCKING) == 0) Thread.sleep(5);
    }
    while (track.getPlaybackHeadPosition() < total && System.nanoTime() - t0 < 30_000_000_000L) Thread.sleep(5);
    double took = (System.nanoTime() - t0) / 1e9, expected = total / (double) rate;
    int head = track.getPlaybackHeadPosition();
    track.stop();
    track.release();
    boolean ok = rms > 0.05 && head >= total && Math.abs(took - expected) < 0.15 * expected + 0.1;
    return String.format("audio %s: %d frames in, %.2f s of PCM (%d Hz, %d ch, rms %.2f), played in %.2f s%s", name, frames.size(),
        expected, rate, channels, rms, took, ok ? " ok" : " WRONG") + " | " + releaseWhileWriting(rate, channels);
  }

  /**
   * Releases a playing track while another thread is blocked in a write waiting for room, which a device allows: the
   * write must return what it took, and the release must not free the stream under it.
   */
  private static String releaseWhileWriting(int rate, int channels) throws Exception {
    if (!SimAudio.available()) return "release during a blocked write: no CoreAudio here";
    long underWrite = SimAudio.nativeReleasedUnderWrite();
    int frameBytes = 2 * channels;
    android.media.AudioTrack track = new android.media.AudioTrack.Builder()
        .setAudioFormat(new android.media.AudioFormat.Builder().setSampleRate(rate)
            .setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(channels == 1 ? android.media.AudioFormat.CHANNEL_OUT_MONO : android.media.AudioFormat.CHANNEL_OUT_STEREO).build())
        .setBufferSizeInBytes(rate / 10 * frameBytes)
        .build();
    track.play();
    byte[] silence = new byte[rate * 2 * frameBytes]; // 2 s: the write blocks for room long before taking it all
    int[] wrote = {-1};
    long[] returned = {0};
    Thread writer = new Thread(() -> {
      wrote[0] = track.write(silence, 0, silence.length, android.media.AudioTrack.WRITE_BLOCKING);
      returned[0] = System.nanoTime();
    }, "apksim-selftest-audio-writer");
    writer.start();
    Thread.sleep(300);
    long released = System.nanoTime();
    track.release();
    writer.join(2000);
    double after = returned[0] == 0 ? -1 : (returned[0] - released) / 1e6;
    // The native stream counts writers inside it: one still there when the stream is freed is the bug this checks for.
    boolean freedUnderWrite = SimAudio.nativeReleasedUnderWrite() != underWrite;
    boolean ok = !writer.isAlive() && wrote[0] > 0 && wrote[0] < silence.length && after >= 0 && after < 500 && !freedUnderWrite;
    return String.format("release during a blocked write: wrote %d of %d bytes, returned %.0f ms after release, %s%s",
        wrote[0], silence.length, after, freedUnderWrite ? "stream freed while the write was in it" : "write left before the free",
        ok ? " ok" : " WRONG");
  }

  /**
   * Writes 1.2 s of 48 kHz mono in one blocking call to a track whose buffer holds 0.1 s, while a listener of
   * `audiowatch` is there: it must get the samples as they play, all of them and in order, not once the call returned.
   */
  public static String longWrite() throws Exception {
    if (!ShadowSimAudioTrack.virtualOutput() && !SimAudio.available()) return "long write: no audio output here";
    int rate = 48000, frames = rate * 6 / 5;
    android.media.AudioTrack track = new android.media.AudioTrack.Builder()
        .setAudioFormat(new android.media.AudioFormat.Builder().setSampleRate(rate)
            .setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(android.media.AudioFormat.CHANNEL_OUT_MONO).build())
        .setBufferSizeInBytes(rate / 10 * 2)
        .build();
    ShadowSimAudioTrack shadow = org.robolectric.shadow.api.Shadow.extract(track);
    String id = "" + shadow.trackId;  // the app may be playing too
    short[] ramp = new short[frames];  // quiet, and nowhere falling, at any volume: out of order shows
    for (int i = 0; i < frames; i++) ramp[i] = (short) (i / 50);
    long[] first = {0};
    int[] heard = {0}, last = {0};
    boolean[] ordered = {true};
    java.util.concurrent.atomic.AtomicBoolean listening = new java.util.concurrent.atomic.AtomicBoolean();
    java.io.Writer lines = new java.io.Writer() {
      private final StringBuilder line = new StringBuilder();

      @Override public void write(char[] chars, int off, int len) {
        for (int i = off; i < off + len; i++) {
          if (chars[i] == '\n') {
            line(line.toString());
            line.setLength(0);
          } else line.append(chars[i]);
        }
      }

      private void line(String text) {
        String[] words = text.trim().split(" ");
        if (words[0].equals("ok")) listening.set(true);
        if (!words[0].equals("u") || !words[2].equals(id)) return;
        synchronized (heard) {
          if (first[0] == 0) first[0] = System.nanoTime();
          ByteBuffer pcm = ByteBuffer.wrap(java.util.Base64.getDecoder().decode(words[5])).order(java.nio.ByteOrder.LITTLE_ENDIAN);
          for (; pcm.remaining() >= 2; heard[0]++) {
            int sample = pcm.getShort();
            ordered[0] &= sample >= last[0];
            last[0] = sample;
          }
        }
      }

      @Override public void flush() {}

      @Override public void close() {}
    };
    java.io.PipedWriter hangUp = new java.io.PipedWriter();
    java.io.BufferedReader asks = new java.io.BufferedReader(new java.io.PipedReader(hangUp));
    Thread listener = new Thread(() -> AudioTap.serve(new String[] {"audiowatch"}, asks, new java.io.PrintWriter(lines, true)), "apksim-selftest-audiowatch");
    listener.start();
    try {
      for (int i = 0; i < 200 && !(listening.get() && AudioTap.wanted()); i++) Thread.sleep(5);
      track.play();
      long t0 = System.nanoTime();
      int wrote = track.write(ramp, 0, frames, android.media.AudioTrack.WRITE_BLOCKING);
      double took = (System.nanoTime() - t0) / 1e6;
      for (int i = 0; i < 100; i++) {  // the listener has a thread of its own
        synchronized (heard) {
          if (heard[0] >= frames) break;
        }
        Thread.sleep(5);
      }
      synchronized (heard) {
        double after = first[0] == 0 ? -1 : (first[0] - t0) / 1e6;
        boolean ok = wrote == frames && took > 500 && after >= 0 && after < took / 2 && heard[0] == frames && ordered[0];
        return String.format("long write: %d of %d samples in %.0f ms, the listener's first after %.0f ms, %d in all, %s%s",
            wrote, frames, took, after, heard[0], ordered[0] ? "in order" : "out of order", ok ? " ok" : " WRONG");
      }
    } finally {
      track.release();
      hangUp.close();
      listener.join(2000);
    }
  }

  /** The live-video path's colour conversion: a solid red I420 picture must be red in a Bitmap. */
  public static String colour() {
    if (!VideoToolbox.available()) return "colour: no I420 converter on this host";
    int w = 16;
    ByteBuffer y = ByteBuffer.allocateDirect(w * w), u = ByteBuffer.allocateDirect(w * w / 4), v = ByteBuffer.allocateDirect(w * w / 4);
    for (int i = 0; i < w * w; i++) y.put(i, (byte) 63);
    for (int i = 0; i < w * w / 4; i++) {
      u.put(i, (byte) 102);
      v.put(i, (byte) 240);
    }
    ByteBuffer out = ByteBuffer.allocateDirect(w * w * 4);
    VideoToolbox.i420ToRgba(y, w, u, w / 2, v, w / 2, w, w, out, VideoToolbox.BITMAP_BGRA);
    Bitmap b = Bitmap.createBitmap(w, w, Bitmap.Config.ARGB_8888);
    out.limit(w * w * 4);
    b.copyPixelsFromBuffer(out);
    int c = b.getPixel(8, 8);
    boolean red = (c >> 16 & 255) > 200 && (c & 255) < 60;
    return String.format("colour #%06x (bitmap %s)%s", c & 0xffffff, VideoToolbox.BITMAP_BGRA ? "BGRA" : "RGBA", red ? " ok" : " WRONG");
  }
}
