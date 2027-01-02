package dev.apksim.art;

import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.video.FrameReader;
import dev.apksim.video.MacCodecs;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.FutureTask;

/** Verifies MediaCodec discovery, real video/audio encode-decode round trips, HEVC/VP9/Opus decode, and error paths. */
public final class MediaCodecParityTest {
  private static final String CODEC = "Landroid/media/MediaCodec;",
      FORMAT = "Landroid/media/MediaFormat;",
      INFO = "Landroid/media/MediaCodec$BufferInfo;",
      LIST = "Landroid/media/MediaCodecList;",
      CODEC_INFO = "Landroid/media/MediaCodecInfo;",
      CAPS = "Landroid/media/MediaCodecInfo$CodecCapabilities;",
      BUNDLE = "Landroid/os/Bundle;";

  private static final FieldRef INFO_OFFSET = new FieldRef(INFO, "I", "offset"),
      INFO_SIZE = new FieldRef(INFO, "I", "size"),
      INFO_PTS = new FieldRef(INFO, "J", "presentationTimeUs"),
      INFO_FLAGS = new FieldRef(INFO, "I", "flags");

  private record Packet(byte[] bytes, long ptsUs, int flags) {}
  private record Extracted(Object format, List<Packet> packets) {}

  private static void expect(Object want, Object have) {
    if (!Objects.equals(want, have)) throw new AssertionError("expected " + want + ", got " + have);
  }

  private static void check(boolean cond, String detail) {
    if (!cond) throw new AssertionError(detail);
  }

  private static void fails(Class<?> type, Runnable operation) {
    try { operation.run(); }
    catch (Vm.Thrown e) { if (type.isInstance(e.getCause())) return; throw e; }
    throw new AssertionError("Expected " + type.getName());
  }

  private static byte[] bytes(ByteBuffer b) {
    ByteBuffer dup = b.duplicate();
    byte[] out = new byte[dup.remaining()];
    dup.get(out);
    return out;
  }

  private static Extracted extract(Vm vm, String assetName) throws Exception {
    byte[] data = Files.readAllBytes(Path.of("testapks/composeapp/app/src/main/assets/media", assetName));
    String path = vm.storage.tempDir() + "/" + assetName;
    Object extractor = vm.construct("Landroid/media/MediaExtractor;");
    try (var cursor = vm.storage.new Cursor(path, true, false, true)) {
      cursor.write(0, data, 0, data.length);
      Vm.Obj fd = new Vm.Obj("Ljava/io/FileDescriptor;");
      fd.data = cursor;
      vm.call(extractor, "setDataSource", "(Ljava/io/FileDescriptor;JJ)V", fd, 0L, (long) data.length);
    }
    try {
      vm.call(extractor, "selectTrack", "(I)V", 0);
      Object fmt = vm.call(extractor, "getTrackFormat", "(I)" + FORMAT, 0);
      ByteBuffer buf = ByteBuffer.allocate(1 << 20);
      List<Packet> packets = new ArrayList<>();
      for (;;) {
        buf.clear();
        int n = (int) vm.call(extractor, "readSampleData", "(Ljava/nio/ByteBuffer;I)I", buf, 0);
        if (n < 0) break;
        byte[] sample = new byte[n];
        buf.position(0);
        buf.get(sample);
        long pts = (long) vm.call(extractor, "getSampleTime", "()J");
        int flags = (int) vm.call(extractor, "getSampleFlags", "()I");
        packets.add(new Packet(sample, pts, flags));
        vm.call(extractor, "advance", "()Z");
      }
      return new Extracted(fmt, packets);
    } finally {
      vm.call(extractor, "release", "()V");
    }
  }

  private static void checkTone(String what, byte[] pcm, int channels, int ch, int rate, double hz,
                                int fromSample, int toSample, double minAmp, double minShare) {
    ShortBuffer sb = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer();
    int total = sb.remaining() / channels;
    int end = Math.min(total, toSample);
    check(end - fromSample >= 2048, what + ": too few samples (" + total + ")");
    double re = 0, im = 0, power = 0;
    int count = end - fromSample;
    for (int i = 0; i < count; i++) {
      double s = sb.get((fromSample + i) * channels + ch);
      double angle = 2 * Math.PI * hz * i / rate;
      re += s * Math.cos(angle);
      im += s * Math.sin(angle);
      power += s * s;
    }
    double amp = 2 * Math.hypot(re, im) / count;
    double share = (amp * amp / 2) / (power / count + 1e-9);
    check(amp >= minAmp, what + ": " + hz + " Hz amplitude " + amp + " < " + minAmp);
    check(share >= minShare, what + ": " + hz + " Hz energy share " + share + " < " + minShare);
  }

  private static void discovery(Vm vm) {
    Object list = vm.construct(LIST, "(I)V", 1);
    Object[] infos = (Object[]) vm.call(list, "getCodecInfos", "()[" + CODEC_INFO);
    expect(infos.length, vm.callStatic(LIST, "getCodecCount", "()I"));
    fails(IllegalArgumentException.class, () -> vm.callStatic(LIST, "getCodecInfoAt", "(I)" + CODEC_INFO, -1));
    fails(IllegalArgumentException.class, () -> vm.callStatic(LIST, "getCodecInfoAt", "(I)" + CODEC_INFO, infos.length));
    fails(IllegalArgumentException.class, () -> vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "video/av01"));
    fails(IllegalArgumentException.class, () -> vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "audio/unsupported"));
    // Unlisted types with an identity can be named and released. They cannot be configured or found by name.
    for (String mime : List.of("audio/flac", "video/x-vnd.on2.vp8")) {
      Object format = mime.startsWith("audio/")
          ? vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, mime, 44100, 2)
          : vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, mime, 320, 240);
      for (boolean enc : List.of(true)) {
        String name = "apksim." + mime.substring(mime.indexOf('/') + 1) + (enc ? ".encoder" : ".decoder");
        Object codec = vm.callStatic(CODEC, enc ? "createEncoderByType" : "createDecoderByType", "(Ljava/lang/String;)" + CODEC, mime);
        try {
          expect(name, vm.call(codec, "getName", "()Ljava/lang/String;"));
          expect(name, vm.call(codec, "getCanonicalName", "()Ljava/lang/String;"));
          expect(null, vm.call(codec, "getCodecInfo", "()" + CODEC_INFO));
          expect(null, vm.call(list, enc ? "findEncoderForFormat" : "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", format));
          fails(IllegalArgumentException.class, () -> vm.callStatic(CODEC, "createByCodecName", "(Ljava/lang/String;)" + CODEC, name));
          fails(IllegalArgumentException.class, () -> vm.call(codec, "configure",
              "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, enc ? 1 : 0));
        } finally { vm.call(codec, "release", "()V"); }
      }
    }
    fails(IllegalArgumentException.class, () -> vm.callStatic(CODEC, "createByCodecName", "(Ljava/lang/String;)" + CODEC, "c2.apksim.missing"));

    Object flac = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/flac", 44100, 2);
    expect("c2.apksim.flac.decoder", vm.call(list, "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", flac));

    if (!MacCodecs.supported("video/avc", false)) return;

    check(infos.length >= 7, "expected at least 7 native codecs on macOS, got " + infos.length);
    for (String[] want : new String[][]{
        {"video/avc", "0"}, {"video/avc", "1"}, {"video/hevc", "0"}, {"video/x-vnd.on2.vp9", "0"},
        {"audio/mp4a-latm", "0"}, {"audio/mp4a-latm", "1"}, {"audio/opus", "0"}}) {
      String mime = want[0];
      boolean enc = want[1].equals("1");
      boolean found = false;
      for (Object info : infos) {
        boolean isEnc = (int) vm.call(info, "isEncoder", "()Z") != 0;
        String[] types = (String[]) vm.call(info, "getSupportedTypes", "()[Ljava/lang/String;");
        if (isEnc == enc && Arrays.asList(types).contains(mime)) {
          found = true;
          String name = (String) vm.call(info, "getName", "()Ljava/lang/String;");
          Object c = vm.callStatic(CODEC, enc ? "createEncoderByType" : "createDecoderByType",
              "(Ljava/lang/String;)" + CODEC, mime);
          expect(name, vm.call(c, "getName", "()Ljava/lang/String;"));
          expect(name, vm.call(c, "getCanonicalName", "()Ljava/lang/String;"));
          expect(name, vm.call(vm.call(c, "getCodecInfo", "()" + CODEC_INFO), "getName", "()Ljava/lang/String;"));
          expect(enc ? 1 : 0, vm.call(vm.call(c, "getCodecInfo", "()" + CODEC_INFO), "isEncoder", "()Z"));
          vm.call(c, "release", "()V");
        }
      }
      check(found, "missing codec " + mime + " encoder=" + enc);
    }
  }

  // Four quadrants in BT.601 YUV and expected RGB (Red, Green, Blue, Gray).
  private static final int[][] QUADRANTS = {
      {81, 90, 240, 254, 0, 0},
      {145, 54, 34, 0, 255, 1},
      {41, 240, 110, 0, 0, 255},
      {180, 128, 128, 191, 191, 191}
  };

  private static int[] quad(int frame, boolean right, boolean below) {
    return QUADRANTS[((right ? 1 : 0) + (below ? 2 : 0) + frame / 5) % 4];
  }

  private static void fillYuvFrame(Vm vm, Object codec, int index, int w, int h, int frame, int colorFormat) {
    if (colorFormat == 0x7f420888) {
      Object image = vm.call(codec, "getInputImage", "(I)Landroid/media/Image;", index);
      expect(w, vm.call(image, "getWidth", "()I"));
      expect(h, vm.call(image, "getHeight", "()I"));
      Object[] planes = (Object[]) vm.call(image, "getPlanes", "()[Landroid/media/Image$Plane;");
      expect(3, planes.length);
      for (int p = 0; p < 3; p++) {
        ByteBuffer buf = (ByteBuffer) vm.call(planes[p], "getBuffer", "()Ljava/nio/ByteBuffer;");
        int rowStride = (int) vm.call(planes[p], "getRowStride", "()I");
        int pixelStride = (int) vm.call(planes[p], "getPixelStride", "()I");
        int pw = p == 0 ? w : w / 2, ph = p == 0 ? h : h / 2;
        for (int y = 0; y < ph; y++) {
          for (int x = 0; x < pw; x++) {
            int val = quad(frame, x >= pw / 2, y >= ph / 2)[p];
            buf.put(y * rowStride + x * pixelStride, (byte) val);
          }
        }
      }
      vm.call(image, "close", "()V");
      return;
    }
    ByteBuffer buf = (ByteBuffer) vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        buf.put(y * w + x, (byte) quad(frame, x >= w / 2, y >= h / 2)[0]);
      }
    }
    for (int y = 0; y < h / 2; y++) {
      for (int x = 0; x < w / 2; x++) {
        int[] q = quad(frame, x >= w / 4, y >= h / 4);
        if (colorFormat == 19) {
          buf.put(w * h + y * (w / 2) + x, (byte) q[1]);
          buf.put(w * h + (w * h / 4) + y * (w / 2) + x, (byte) q[2]);
        } else {
          buf.put(w * h + y * w + x * 2, (byte) q[1]);
          buf.put(w * h + y * w + x * 2 + 1, (byte) q[2]);
        }
      }
    }
  }

  private static void h264RoundTrip(Vm vm) {
    if (!MacCodecs.supported("video/avc", true) || !FrameReader.available("video/avc")) return;
    int w = 160, h = 120, frames = 15;
    for (int colorFormat : new int[]{19, 21, 0x7f420888, 0x7f000789}) {
      Object encFmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", w, h);
      vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", colorFormat);
      vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 1_000_000);
      vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
      vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);

      Object encoder = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
      Object details = vm.call(encoder, "getCodecInfo", "()Landroid/media/MediaCodecInfo;");
      expect(MacCodecs.nativeAvcEncoder() ? 1 : 0, vm.call(details, "isHardwareAccelerated", "()Z"));
      expect(MacCodecs.nativeAvcEncoder() ? 0 : 1, vm.call(details, "isSoftwareOnly", "()Z"));
      vm.call(encoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", encFmt, null, null, 1);
      Object inSurface = colorFormat == 0x7f000789 ? vm.call(encoder, "createInputSurface", "()Landroid/view/Surface;") : null;
      vm.call(encoder, "start", "()V");

      Object info = vm.construct(INFO);
      List<Packet> encoded = new ArrayList<>();
      Object outFmt = null;
      boolean sawEnd = false;

      if (inSurface != null) {
        fails(IllegalStateException.class, () -> vm.call(encoder, "dequeueInputBuffer", "(J)I", 0L));
        for (int f = 0; f < frames; f++) {
          Object canvas = vm.call(inSurface, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null);
          Object paint = vm.construct("Landroid/graphics/Paint;");
          for (int qy = 0; qy < 2; qy++) {
            for (int qx = 0; qx < 2; qx++) {
              int[] q = quad(f, qx == 1, qy == 1);
              int rgb = 0xff000000 | (q[3] << 16) | (q[4] << 8) | q[5];
              vm.call(paint, "setColor", "(I)V", rgb);
              vm.call(canvas, "drawRect", "(FFFFLandroid/graphics/Paint;)V",
                  Float.floatToRawIntBits(qx * w / 2f), Float.floatToRawIntBits(qy * h / 2f),
                  Float.floatToRawIntBits((qx + 1) * w / 2f), Float.floatToRawIntBits((qy + 1) * h / 2f), paint);
            }
          }
          vm.call(inSurface, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", canvas);
          outFmt = drainPackets(vm, encoder, info, encoded, outFmt);
        }
        vm.call(encoder, "signalEndOfInputStream", "()V");
        fails(IllegalStateException.class, () -> vm.call(encoder, "signalEndOfInputStream", "()V"));
        for (int tries = 0; tries < 100 && !sawEnd; tries++) {
          int o = (int) vm.call(encoder, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 10_000L);
          if (o == -2) outFmt = vm.call(encoder, "getOutputFormat", "()" + FORMAT);
          else if (o >= 0) {
            int sz = (int) vm.get(INFO_SIZE, info);
            int fl = (int) vm.get(INFO_FLAGS, info);
            long pts = (long) vm.get(INFO_PTS, info);
            if (sz > 0) encoded.add(new Packet(readOut(vm, encoder, o, sz), pts, fl));
            vm.call(encoder, "releaseOutputBuffer", "(IZ)V", o, 0);
            if ((fl & 4) != 0) sawEnd = true;
          }
        }
        vm.call(inSurface, "release", "()V");
      } else {
        int sent = 0;
        boolean eosSent = false;
        while (!sawEnd) {
          if (!eosSent) {
            int i = (int) vm.call(encoder, "dequeueInputBuffer", "(J)I", 0L);
            if (i >= 0) {
              if (sent < frames) {
                if (sent == 7) {
                  Object params = vm.construct(BUNDLE);
                  vm.call(params, "putInt", "(Ljava/lang/String;I)V", "request-sync", 0);
                  vm.call(params, "putInt", "(Ljava/lang/String;I)V", "video-bitrate", 500_000);
                  vm.call(encoder, "setParameters", "(" + BUNDLE + ")V", params);
                }
                fillYuvFrame(vm, encoder, i, w, h, sent, colorFormat);
                vm.call(encoder, "queueInputBuffer", "(IIIJI)V", i, 0, w * h * 3 / 2, sent * 33_333L, 0);
                sent++;
              } else {
                vm.call(encoder, "queueInputBuffer", "(IIIJI)V", i, 0, 0, frames * 33_333L, 4);
                eosSent = true;
              }
            }
          }
          int o = (int) vm.call(encoder, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 0L);
          if (o == -2) outFmt = vm.call(encoder, "getOutputFormat", "()" + FORMAT);
          else if (o >= 0) {
            int sz = (int) vm.get(INFO_SIZE, info);
            int fl = (int) vm.get(INFO_FLAGS, info);
            long pts = (long) vm.get(INFO_PTS, info);
            if (sz > 0) encoded.add(new Packet(readOut(vm, encoder, o, sz), pts, fl));
            vm.call(encoder, "releaseOutputBuffer", "(IZ)V", o, 0);
            if ((fl & 4) != 0) sawEnd = true;
          }
        }
      }
      vm.call(encoder, "release", "()V");
      check(sawEnd && outFmt != null, "H.264 encoder color=" + colorFormat + " missing format or EOS");
      ByteBuffer sps = (ByteBuffer) vm.call(outFmt, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-0");
      ByteBuffer pps = (ByteBuffer) vm.call(outFmt, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-1");
      check(sps != null && pps != null, "missing SPS/PPS");
      byte[] spsBytes = bytes(sps), ppsBytes = bytes(pps);
      expect(7, spsBytes[4] & 31);
      expect(8, ppsBytes[4] & 31);
      check((encoded.get(0).flags & 2) != 0, "first H.264 packet must be CODEC_CONFIG");
      List<Packet> framesOut = encoded.stream().filter(p -> (p.flags & 2) == 0).toList();
      expect(frames, framesOut.size());
      check((framesOut.get(0).flags & 1) != 0, "first frame must be key frame");
      if (inSurface == null) check((framesOut.get(7).flags & 1) != 0, "requested sync frame at index 7");

      // Decode back to Surface and verify actual pixels in all 4 quadrants.
      List<int[]> decodedRgb = new ArrayList<>();
      GuestSurface surf = new GuestSurface(vm, w, h, GuestSurface.ConsumerType.IMAGE_READER, (img, ts) -> {
        int[] px = new int[w * h];
        img.getRGB(0, 0, w, h, px, 0, w);
        decodedRgb.add(px);
      });
      Object decoder = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
      vm.call(decoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", outFmt, surf.surface, null, 0);
      vm.call(decoder, "start", "()V");
      feedAndDrain(vm, decoder, framesOut, true);
      vm.call(decoder, "release", "()V");
      expect(frames, decodedRgb.size());
      for (int f : new int[]{0, 6, 12}) {
        int[] px = decodedRgb.get(f);
        for (int qy = 0; qy < 2; qy++) {
          for (int qx = 0; qx < 2; qx++) {
            int cx = qx == 0 ? w / 4 : w * 3 / 4;
            int cy = qy == 0 ? h / 4 : h * 3 / 4;
            int c = px[cy * w + cx];
            int r = (c >> 16) & 255, g = (c >> 8) & 255, b = c & 255;
            int[] want = quad(f, qx == 1, qy == 1);
            check(Math.abs(r - want[3]) <= 24 && Math.abs(g - want[4]) <= 24 && Math.abs(b - want[5]) <= 24,
                "H.264 pixel mismatch color=" + colorFormat + " frame=" + f + " q=(" + qx + "," + qy + ") got=["
                    + r + "," + g + "," + b + "] want=[" + want[3] + "," + want[4] + "," + want[5] + "]");
          }
        }
      }

      // Also verify raw ByteBuffer + getOutputImage decode on the first colorFormat.
      if (colorFormat == 19 && MacCodecs.supported("video/avc", false)) {
        Object rawDec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
        vm.call(rawDec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", outFmt, null, null, 0);
        vm.call(rawDec, "start", "()V");
        List<byte[]> yuvFrames = decodeRawVideo(vm, rawDec, framesOut, w, h);
        vm.call(rawDec, "release", "()V");
        expect(frames, yuvFrames.size());
        byte[] f0 = yuvFrames.get(0);
        expect(w * h * 3 / 2, f0.length);
        for (int qy = 0; qy < 2; qy++) {
          for (int qx = 0; qx < 2; qx++) {
            int cx = qx == 0 ? w / 4 : w * 3 / 4;
            int cy = qy == 0 ? h / 4 : h * 3 / 4;
            int gotY = f0[cy * w + cx] & 255;
            int wantY = quad(0, qx == 1, qy == 1)[0];
            check(Math.abs(gotY - wantY) <= 18, "raw YUV luma mismatch got=" + gotY + " want=" + wantY);
          }
        }
      }
    }
  }

  private static Object drainPackets(Vm vm, Object codec, Object info, List<Packet> out, Object outFmt) {
    for (;;) {
      int o = (int) vm.call(codec, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 0L);
      if (o == -2) outFmt = vm.call(codec, "getOutputFormat", "()" + FORMAT);
      else if (o >= 0) {
        int sz = (int) vm.get(INFO_SIZE, info);
        int fl = (int) vm.get(INFO_FLAGS, info);
        long pts = (long) vm.get(INFO_PTS, info);
        if (sz > 0) out.add(new Packet(readOut(vm, codec, o, sz), pts, fl));
        vm.call(codec, "releaseOutputBuffer", "(IZ)V", o, 0);
      } else break;
    }
    return outFmt;
  }

  private static byte[] readOut(Vm vm, Object codec, int index, int size) {
    ByteBuffer b = (ByteBuffer) vm.call(codec, "getOutputBuffer", "(I)Ljava/nio/ByteBuffer;", index);
    byte[] out = new byte[size];
    b.duplicate().get(out);
    return out;
  }

  private static List<Packet> feedAndDrain(Vm vm, Object codec, List<Packet> inputs, boolean render) {
    Object info = vm.construct(INFO);
    List<Packet> out = new ArrayList<>();
    int sent = 0;
    boolean eosSent = false, sawEnd = false;
    while (!sawEnd) {
      if (!eosSent) {
        int i = (int) vm.call(codec, "dequeueInputBuffer", "(J)I", 0L);
        if (i >= 0) {
          if (sent < inputs.size()) {
            Packet p = inputs.get(sent++);
            ByteBuffer in = (ByteBuffer) vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", i);
            in.put(p.bytes);
            vm.call(codec, "queueInputBuffer", "(IIIJI)V", i, 0, p.bytes.length, p.ptsUs, p.flags);
          } else {
            vm.call(codec, "queueInputBuffer", "(IIIJI)V", i, 0, 0, 0L, 4);
            eosSent = true;
          }
        }
      }
      int o = (int) vm.call(codec, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 0L);
      if (o >= 0) {
        int sz = (int) vm.get(INFO_SIZE, info);
        int fl = (int) vm.get(INFO_FLAGS, info);
        long pts = (long) vm.get(INFO_PTS, info);
        if (!render && sz > 0) out.add(new Packet(readOut(vm, codec, o, sz), pts, fl));
        vm.call(codec, "releaseOutputBuffer", "(IZ)V", o, render ? 1 : 0);
        if ((fl & 4) != 0) sawEnd = true;
      }
    }
    return out;
  }

  private static List<byte[]> decodeRawVideo(Vm vm, Object codec, List<Packet> inputs, int w, int h) {
    Object info = vm.construct(INFO);
    List<byte[]> frames = new ArrayList<>();
    int sent = 0;
    boolean eosSent = false, sawEnd = false;
    while (!sawEnd) {
      if (!eosSent) {
        int i = (int) vm.call(codec, "dequeueInputBuffer", "(J)I", 0L);
        if (i >= 0) {
          if (sent < inputs.size()) {
            Packet p = inputs.get(sent++);
            ByteBuffer in = (ByteBuffer) vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", i);
            in.put(p.bytes);
            vm.call(codec, "queueInputBuffer", "(IIIJI)V", i, 0, p.bytes.length, p.ptsUs, p.flags);
          } else {
            vm.call(codec, "queueInputBuffer", "(IIIJI)V", i, 0, 0, 0L, 4);
            eosSent = true;
          }
        }
      }
      int o = (int) vm.call(codec, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 0L);
      if (o >= 0) {
        int sz = (int) vm.get(INFO_SIZE, info);
        int fl = (int) vm.get(INFO_FLAGS, info);
        if (sz > 0) {
          Object img = vm.call(codec, "getOutputImage", "(I)Landroid/media/Image;", o);
          expect(w, vm.call(img, "getWidth", "()I"));
          expect(h, vm.call(img, "getHeight", "()I"));
          expect(35, vm.call(img, "getFormat", "()I"));
          vm.call(img, "close", "()V");
          frames.add(readOut(vm, codec, o, sz));
        }
        vm.call(codec, "releaseOutputBuffer", "(IZ)V", o, 0);
        if ((fl & 4) != 0) sawEnd = true;
      }
    }
    return frames;
  }

  private static void aacRoundTrip(Vm vm) throws Exception {
    if (!MacCodecs.supported("audio/mp4a-latm", true) || !MacCodecs.supported("audio/mp4a-latm", false)) return;
    int rate = 44_100, channels = 2;
    byte[] pcm = new byte[rate * channels * 2];
    ByteBuffer pb = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i < rate; i++) {
      pb.putShort((short) Math.round(Math.sin(2 * Math.PI * 440.0 * i / rate) * 12_000));
      pb.putShort((short) Math.round(Math.sin(2 * Math.PI * 1500.0 * i / rate) * 12_000));
    }

    Object encFmt = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", rate, channels);
    vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "aac-profile", 2);
    vm.call(encFmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 128_000);
    Object encoder = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "audio/mp4a-latm");
    vm.call(encoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", encFmt, null, null, 1);
    vm.call(encoder, "start", "()V");

    Object info = vm.construct(INFO);
    Object outFmt = null;
    List<Packet> encoded = new ArrayList<>();
    int at = 0;
    boolean eosSent = false, sawEnd = false;
    while (!sawEnd) {
      if (!eosSent) {
        int i = (int) vm.call(encoder, "dequeueInputBuffer", "(J)I", 0L);
        if (i >= 0) {
          ByteBuffer in = (ByteBuffer) vm.call(encoder, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", i);
          int n = Math.min(Math.min(in.remaining(), 4096), pcm.length - at);
          if (n > 0) {
            in.put(pcm, at, n);
            long pts = (at / (channels * 2L)) * 1_000_000L / rate;
            vm.call(encoder, "queueInputBuffer", "(IIIJI)V", i, 0, n, pts, 0);
            at += n;
          } else {
            vm.call(encoder, "queueInputBuffer", "(IIIJI)V", i, 0, 0, 1_000_000L, 4);
            eosSent = true;
          }
        }
      }
      int o = (int) vm.call(encoder, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 0L);
      if (o == -2) outFmt = vm.call(encoder, "getOutputFormat", "()" + FORMAT);
      else if (o >= 0) {
        int sz = (int) vm.get(INFO_SIZE, info);
        int fl = (int) vm.get(INFO_FLAGS, info);
        long pts = (long) vm.get(INFO_PTS, info);
        if (sz > 0) encoded.add(new Packet(readOut(vm, encoder, o, sz), pts, fl));
        vm.call(encoder, "releaseOutputBuffer", "(IZ)V", o, 0);
        if ((fl & 4) != 0) sawEnd = true;
      }
    }
    // Verify defensive copy of csd-0 in getOutputFormat().
    ByteBuffer csdA = (ByteBuffer) vm.call(outFmt, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-0");
    byte[] csdBytes = new byte[csdA.remaining()];
    csdA.get(csdBytes);
    ByteBuffer csdB = (ByteBuffer) vm.call(vm.call(encoder, "getOutputFormat", "()" + FORMAT),
        "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-0");
    check(Arrays.equals(csdBytes, bytes(csdB)), "getOutputFormat() csd-0 must not share buffer position");
    expect(2, csdBytes.length);
    check((encoded.get(0).flags & 2) != 0, "first AAC packet must be CODEC_CONFIG");
    check(Arrays.equals(csdBytes, encoded.get(0).bytes), "config packet must match csd-0");
    List<Packet> aacFrames = encoded.stream().filter(p -> (p.flags & 2) == 0).toList();
    check(aacFrames.size() >= 43, "expected >=43 AAC frames for 1s audio, got " + aacFrames.size());

    // Stop and reuse encoder with float PCM input.
    vm.call(encoder, "stop", "()V");
    fails(IllegalStateException.class, () -> vm.call(encoder, "dequeueInputBuffer", "(J)I", 0L));
    Object floatFmt = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", rate, 1);
    vm.call(floatFmt, "setInteger", "(Ljava/lang/String;I)V", "aac-profile", 2);
    vm.call(floatFmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 96_000);
    vm.call(floatFmt, "setInteger", "(Ljava/lang/String;I)V", "pcm-encoding", 4);
    vm.call(encoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", floatFmt, null, null, 1);
    vm.call(encoder, "start", "()V");
    ByteBuffer fbuf = ByteBuffer.allocate(rate * 4).order(ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i < rate; i++) fbuf.putFloat((float) (Math.sin(2 * Math.PI * 660.0 * i / rate) * 12_000 / 32_768));
    byte[] fpcm = fbuf.array();
    List<Packet> floatInputs = new ArrayList<>();
    for (int pos = 0; pos < fpcm.length; pos += 4096) {
      int len = Math.min(4096, fpcm.length - pos);
      floatInputs.add(new Packet(Arrays.copyOfRange(fpcm, pos, pos + len), (pos / 4L) * 1_000_000L / rate, 0));
    }
    List<Packet> floatEncoded = feedAndDrain(vm, encoder, floatInputs, false).stream().filter(p -> (p.flags & 2) == 0).toList();
    Object floatOutFmt = vm.call(encoder, "getOutputFormat", "()" + FORMAT);
    vm.call(encoder, "release", "()V");

    // Decode stereo AAC back to PCM and verify both tones.
    Object decoder = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/mp4a-latm");
    vm.call(decoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", outFmt, null, null, 0);
    vm.call(decoder, "start", "()V");
    ByteArrayOutputStream decodedPcm = new ByteArrayOutputStream();
    for (Packet p : feedAndDrain(vm, decoder, aacFrames, false)) decodedPcm.write(p.bytes);
    vm.call(decoder, "release", "()V");
    checkTone("AAC ch0", decodedPcm.toByteArray(), 2, 0, rate, 440.0, 4096, rate - 1024, 9_500, 0.95);
    checkTone("AAC ch1", decodedPcm.toByteArray(), 2, 1, rate, 1500.0, 4096, rate - 1024, 9_500, 0.95);

    // Decode float-encoded mono AAC and verify 660 Hz tone.
    Object fdec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/mp4a-latm");
    vm.call(fdec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", floatOutFmt, null, null, 0);
    vm.call(fdec, "start", "()V");
    ByteArrayOutputStream fDecoded = new ByteArrayOutputStream();
    for (Packet p : feedAndDrain(vm, fdec, floatEncoded, false)) fDecoded.write(p.bytes);
    vm.call(fdec, "release", "()V");
    checkTone("AAC float mono", fDecoded.toByteArray(), 1, 0, rate, 660.0, 4096, rate - 1024, 9_500, 0.95);

    // HE-AAC v2 dynamic CODEC_CONFIG updates output format to 44100 Hz stereo.
    Extracted he = extract(vm, "aac-he-v2.m4a");
    byte[] heCsd = bytes((ByteBuffer) vm.call(he.format, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-0"));
    Object heDec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/mp4a-latm");
    Object baseFmt = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", 22_050, 1);
    vm.call(heDec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", baseFmt, null, null, 0);
    vm.call(heDec, "start", "()V");
    List<Packet> heInputs = new ArrayList<>();
    heInputs.add(new Packet(heCsd, 0L, 2));
    heInputs.addAll(he.packets);
    ByteArrayOutputStream hePcm = new ByteArrayOutputStream();
    for (Packet p : feedAndDrain(vm, heDec, heInputs, false)) hePcm.write(p.bytes);
    Object heOutFmt = vm.call(heDec, "getOutputFormat", "()" + FORMAT);
    expect(44_100, vm.call(heOutFmt, "getInteger", "(Ljava/lang/String;)I", "sample-rate"));
    expect(2, vm.call(heOutFmt, "getInteger", "(Ljava/lang/String;)I", "channel-count"));
    vm.call(heDec, "release", "()V");
    checkTone("HE-AAC v2", hePcm.toByteArray(), 2, 0, 44_100, 1000.0, 8192, 40_000, 1_000, 0.90);
  }

  private static void hevcVp9OpusDecode(Vm vm) throws Exception {
    if (MacCodecs.supported("video/hevc", false)) {
      Extracted hevc = extract(vm, "hevc-main.mp4");
      int w = (int) vm.call(hevc.format, "getInteger", "(Ljava/lang/String;)I", "width");
      int h = (int) vm.call(hevc.format, "getInteger", "(Ljava/lang/String;)I", "height");
      Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "video/hevc");
      vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", hevc.format, null, null, 0);
      vm.call(dec, "start", "()V");
      List<byte[]> frames = decodeRawVideo(vm, dec, hevc.packets, w, h);
      vm.call(dec, "release", "()V");
      expect(hevc.packets.size(), frames.size());
      check(nonZeroBytes(frames.get(0)), "HEVC decoded frame must contain real pixels");
    }

    if (MacCodecs.supported("video/x-vnd.on2.vp9", false)) {
      Extracted vp9 = extract(vm, "vp9.webm");
      int w = (int) vm.call(vp9.format, "getInteger", "(Ljava/lang/String;)I", "width");
      int h = (int) vm.call(vp9.format, "getInteger", "(Ljava/lang/String;)I", "height");
      Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "video/x-vnd.on2.vp9");
      vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", vp9.format, null, null, 0);
      vm.call(dec, "start", "()V");
      List<byte[]> frames = decodeRawVideo(vm, dec, vp9.packets, w, h);
      vm.call(dec, "release", "()V");
      expect(vp9.packets.size(), frames.size());
      check(nonZeroBytes(frames.get(0)), "VP9 decoded frame must contain real pixels");
    }

    if (MacCodecs.supported("audio/opus", false)) {
      restartInCallback(vm);
      releaseDuringReset(vm);
      for (String file : List.of("opus.ogg", "opus.webm")) {
        Extracted opus = extract(vm, file);
        int ch = (int) vm.call(opus.format, "getInteger", "(Ljava/lang/String;)I", "channel-count");
        ByteBuffer csd1 = (ByteBuffer) vm.call(opus.format, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", "csd-1");
        long preSkip = csd1.duplicate().order(ByteOrder.LITTLE_ENDIAN).getLong(0) * 48 / 1_000_000;
        Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/opus");
        vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", opus.format, null, null, 0);
        vm.call(dec, "start", "()V");
        ByteArrayOutputStream pcm = new ByteArrayOutputStream();
        for (Packet p : feedAndDrain(vm, dec, opus.packets, false)) pcm.write(p.bytes);
        byte[] all = pcm.toByteArray();
        expect((long) opus.packets.size() * 960 - preSkip, (long) (all.length / (2 * ch)));
        checkTone("Opus " + file, all, ch, 0, 48_000, 1000.0, 960, 47_000, 1_000, 0.95);

        // Flush applies seek pre-roll (80 ms = 3840 samples = 4 packets).
        if (file.equals("opus.ogg")) {
          vm.call(dec, "flush", "()V");
          List<Packet> rest = opus.packets.subList(25, opus.packets.size());
          ByteArrayOutputStream afterSeek = new ByteArrayOutputStream();
          for (Packet p : feedAndDrain(vm, dec, rest, false)) afterSeek.write(p.bytes);
          byte[] seekPcm = afterSeek.toByteArray();
          expect((rest.size() - 4) * 960, seekPcm.length / (2 * ch));
          checkTone("Opus after seek", seekPcm, ch, 0, 48_000, 1000.0, 0, 9_600, 1_000, 0.95);
        }
        vm.call(dec, "release", "()V");
      }
    }
  }

  /** A player's FLAC: the file's header, then a frame at a time. Lossless, and the header has the MD5 of the sound. */
  private static void flac(Vm vm) throws Exception {
    byte[] file = java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/files/stereo.flac"));
    int first = 4;
    for (boolean last = false; !last; ) {
      last = file[first] < 0;
      first += 4 + ((file[first + 1] & 255) << 16 | (file[first + 2] & 255) << 8 | file[first + 3] & 255);
    }
    List<Integer> starts = new ArrayList<>();
    for (int at = first; at < file.length - 5; at++)
      if (file[at] == file[first] && file[at + 1] == file[first + 1] && file[at + 4] == starts.size()) starts.add(at);
    byte[] header = Arrays.copyOf(file, 42), sum = Arrays.copyOfRange(file, 26, 42);
    header[4] |= (byte) 128;
    List<Packet> packets = new ArrayList<>();
    for (int i = 0; i < starts.size(); i++)
      packets.add(new Packet(Arrays.copyOfRange(file, starts.get(i), i + 1 < starts.size() ? starts.get(i + 1) : file.length), i * 100_000L, 1));
    for (boolean queued : new boolean[]{false, true}) { // in the format, or in a buffer before the sound
      Object format = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/flac", queued ? 48000 : 44100, 2);
      if (queued) vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "pcm-encoding", 4); // floats, which it has none of
      else vm.call(format, "setByteBuffer", "(Ljava/lang/String;Ljava/nio/ByteBuffer;)V", "csd-0", ByteBuffer.wrap(header));
      Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/flac");
      vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 0);
      vm.call(dec, "start", "()V");
      List<Packet> in = new ArrayList<>(packets);
      if (queued) in.add(0, new Packet(header, 0, 2));
      ByteArrayOutputStream pcm = new ByteArrayOutputStream();
      for (Packet p : feedAndDrain(vm, dec, in, false)) pcm.write(p.bytes);
      check(Arrays.equals(sum, java.security.MessageDigest.getInstance("MD5").digest(pcm.toByteArray())), "FLAC samples, header queued=" + queued);
      Object out = vm.call(dec, "getOutputFormat", "()" + FORMAT);
      expect(44100, vm.call(out, "getInteger", "(Ljava/lang/String;)I", "sample-rate"));
      expect(2, vm.call(out, "getInteger", "(Ljava/lang/String;)I", "pcm-encoding"));
      vm.call(dec, "release", "()V");
    }
    System.out.println("FLAC frames: the samples that were put in");
  }

  private static void aacPipe(Vm vm) throws Exception {
    boolean required = Boolean.getBoolean("apksim.test.requirePipeAac");
    String mime = "audio/mp4a-latm";
    for (boolean encode : new boolean[]{true, false}) {
      if (!MacCodecs.supported(mime, encode)) {
        check(!required, "the configured FFmpeg did not pass the AAC probe, encoder=" + encode);
        return;
      }
      try (var codec = MacCodecs.open(mime, encode, 0, 0, 64000, 0, 0, 0, 0, 48000, 1, false, null, null, 0, false)) {
        if (!codec.helper()) {
          check(!required, "expected the portable AAC backend");
          return;
        }
      }
    }
    byte[] silence = {1, 24, 32, 7};
    var sessions = new ArrayList<MacCodecs>();
    try {
      for (int i = 0; i <= 8; i++) {
        var codec = MacCodecs.open(mime, false, 0, 0, 0, 0, 0, 0, 0, 96000, 1, false, null, null, 0, false);
        sessions.add(codec);
        if (i == 8) {
          try {
            codec.queue(silence, 0, 0);
            throw new AssertionError("Opened a ninth AAC process");
          } catch (IllegalStateException expected) {}
          sessions.get(0).close();
        }
        codec.queue(silence, i, 0);
        expect(2048, codec.poll().bytes().length);
      }
      try (var mic = MacCodecs.open(mime, true, 0, 0, 64000, 0, 0, 0, 0, 48000, 1, true, null, null, 0, false)) {
        mic.poll(); // configuration
        byte[] samples = new byte[4096];
        try {
          mic.queue(samples, 10, 0);
          throw new AssertionError("Accepted PCM at the AAC session limit");
        } catch (IllegalStateException expected) {}
        sessions.get(1).close();
        mic.queue(samples, 20, 0);
        expect(null, mic.poll());
        // A recorder waiting for video can queue more than 2048 packets before draining.
        for (int i = 0; i < 2050; i++) mic.queue(samples, 0, 0);
        expect(20L, mic.poll().time());
        for (int i = 1; i < 2050; i++) check(mic.poll() != null, "lost queued AAC packet");
        expect(null, mic.poll());
      }
      var codec = sessions.get(8);
      try {
        codec.queue(new byte[8185], 0, 0);
        throw new AssertionError("Accepted oversized AAC");
      } catch (IllegalArgumentException expected) {}
      // Replace a live stream at the process limit. No PCM for the configuration.
      codec.queue(new byte[]{0x11, (byte) 0x88}, 0, 2);
      expect(48000, codec.rate);
      expect(null, codec.poll());
      codec.queue(silence, 1234, 4);
      expect(1234L, codec.poll().time());
      expect(4, codec.poll().flags());
      expect(null, codec.poll(-1));
    } finally { for (var codec : sessions) codec.close(); }

    // ADTS only advertises the core. Consume the initial format before the first packet
    // and require the new rate and channel count to arrive before its PCM.
    for (String asset : List.of("aac-he-v2.adts", "aac-he-24k.adts", "aac-lc-22k.adts")) {
      Extracted track = extract(vm, asset);
      boolean he = asset.contains("-he");
      Object decoder = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, mime);
      try {
        vm.call(decoder, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", track.format, null, null, 0);
        vm.call(decoder, "start", "()V");
        expect(-2, vm.call(decoder, "dequeueOutputBuffer", "(" + INFO + "J)I", vm.construct(INFO), 0L));
        for (int start : new int[]{0, 6}) {
          if (start != 0) vm.call(decoder, "flush", "()V");
          var out = feedAndDrain(vm, decoder, track.packets.subList(start, track.packets.size()), false);
          Object fmt = vm.call(decoder, "getOutputFormat", "()" + FORMAT);
          expect(he ? 44100 : 22050, vm.call(fmt, "getInteger", "(Ljava/lang/String;)I", "sample-rate"));
          expect(2, vm.call(fmt, "getInteger", "(Ljava/lang/String;)I", "channel-count"));
          expect(track.packets.size() - start, out.size());
          for (int j = 0; j < out.size(); j++) {
            expect(track.packets.get(start + j).ptsUs, out.get(j).ptsUs);
            expect(he ? 8192 : 4096, out.get(j).bytes.length);
          }
        }
      } finally { vm.call(decoder, "release", "()V"); }
    }
  }

  /** The first callback restarts the decoder while its original pump is still on the stack. */
  private static void restartInCallback(Vm vm) {
    Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/opus");
    try {
      Object lock = vm.get(new FieldRef(CODEC, "Ljava/lang/Object;", "pumpLock"), dec);
      var scheduled = new FieldRef(CODEC, "Z", "pumpScheduled");
      var slots = new ArrayList<Integer>();
      Vm.Obj cb = Guest.callback("Landroid/media/MediaCodec$Callback;", (name, a) -> {
        check(!vm.monitors.holds(lock), "codec held the pump lock across a callback");
        if (name.startsWith("onError")) throw new AssertionError("error restarting from a callback");
        if (name.startsWith("onInputBufferAvailable")) {
          int index = (int) a[1];
          vm.call(dec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index);
          slots.add(index);
          if (slots.size() == 1) {
            vm.call(dec, "flush", "()V");
            fails(IllegalStateException.class, () -> vm.call(dec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index));
            vm.call(dec, "start", "()V");
          }
        }
        return null;
      });
      Object handler = vm.construct("Landroid/os/Handler;", "(Landroid/os/Looper;)V", vm.framework.loopers.mainLooper());
      vm.call(dec, "setCallback", "(Landroid/media/MediaCodec$Callback;Landroid/os/Handler;)V", cb, handler);
      Object format = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/opus", 48000, 1);
      vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 0);
      vm.call(dec, "start", "()V");
      while (slots.isEmpty()) check(vm.framework.loopers.dispatch(vm.framework.now()), "no initial callback");
      // The original pump has returned through finally. Only the new pump may clear this flag.
      expect(List.of(0), slots);
      expect(1, vm.get(scheduled, dec));
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      expect(List.of(0, 0, 1, 2, 3), slots);
      expect(0, vm.get(scheduled, dec));
    } finally {
      vm.call(dec, "release", "()V");
    }
  }

  private static void awaitContention(Thread caller, Thread owner, Object lock) {
    var threads = java.lang.management.ManagementFactory.getThreadMXBean();
    long deadline = System.nanoTime() + 5_000_000_000L;
    while (caller.isAlive()) {
      var info = threads.getThreadInfo(caller.getId());
      if (info != null && info.getLockOwnerId() == owner.getId()
          && (lock == null || info.getLockInfo().getIdentityHashCode() == System.identityHashCode(lock))) return;
      check(System.nanoTime() < deadline, caller.getName() + " never blocked on " + owner.getName());
      Thread.yield();
    }
    // A caller that already returned or threw is checked through its FutureTask.
  }

  /** Stop reset inside the session's synchronized close, then release the same guest codec. */
  private static void releaseDuringReset(Vm vm) throws Exception {
    Vm.Obj dec = (Vm.Obj) vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/opus");
    var slots = new ArrayList<Integer>();
    watchInputs(vm, dec, slots);
    Object format = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/opus", 48000, 1);
    vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 0);
    vm.call(dec, "start", "()V"); // The pending callback must not run after teardown.
    var field = MediaCodecPeer.class.getDeclaredField("session");
    field.setAccessible(true);
    Object session = field.get(dec.data);
    var reset = new FutureTask<>(() -> vm.call(dec, "reset", "()V"));
    var release = new FutureTask<>(() -> vm.call(dec, "release", "()V"));
    Thread first = new Thread(reset, "apksim-test-codec-reset");
    Thread second = new Thread(release, "apksim-test-codec-release");
    first.setDaemon(true);
    second.setDaemon(true);
    try {
      synchronized (session) {
        first.start();
        awaitContention(first, Thread.currentThread(), session);
        check(!reset.isDone(), "reset missed the session lock");
        second.start();
        awaitContention(second, first, null);
      }
    } finally {
      first.join(5000);
      second.join(5000);
      check(!first.isAlive() && !second.isAlive(), "codec teardown stalled");
    }
    reset.get();
    release.get();
    fails(IllegalStateException.class, () -> vm.call(dec, "reset", "()V"));
    vm.call(dec, "release", "()V");
    while (vm.framework.loopers.dispatch(vm.framework.now())) {}
    check(slots.isEmpty(), "input callback after concurrent reset and release");
    expect(0, vm.get(new FieldRef(CODEC, "Z", "pumpScheduled"), dec));
    expect(null, dec.data);
  }

  private static MacCodecs occupyDrainedSlot() throws InterruptedException {
    // EOS stops the process. Its slot becomes available when the OS reports the exit.
    long until = System.nanoTime() + 5_000_000_000L;
    for (;;) {
      try {
        return MacCodecs.open("audio/opus", false, 0, 0, 0, 0, 0, 0, 0, 48000, 1, false, null, null, 0, false);
      } catch (IllegalStateException busy) {
        if (System.nanoTime() >= until) throw busy;
        Thread.sleep(10);
      }
    }
  }

  private static void watchInputs(Vm vm, Object decoder, List<Integer> slots) {
    Object handler = vm.construct("Landroid/os/Handler;", "(Landroid/os/Looper;)V", vm.framework.loopers.mainLooper());
    Vm.Obj cb = Guest.callback("Landroid/media/MediaCodec$Callback;", (name, a) -> {
      if (name.startsWith("onError")) throw new AssertionError("unexpected error during Opus flush");
      if (name.startsWith("onInputBufferAvailable")) {
        slots.add((int) a[1]);
        vm.call(decoder, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", a[1]);
      } else if (name.startsWith("onOutputBufferAvailable")) {
        throw new AssertionError("output survived Opus flush");
      }
      return null;
    });
    vm.call(decoder, "setCallback", "(Landroid/media/MediaCodec$Callback;Landroid/os/Handler;)V", cb, handler);
  }

  private static void opusPipe(Vm vm) throws InterruptedException {
    boolean required = Boolean.getBoolean("apksim.test.requirePipeOpus");
    if (!MacCodecs.supported("audio/opus", false)) {
      check(!required, "the configured FFmpeg did not pass the libopus probe");
      return;
    }
    try (MacCodecs decoder = MacCodecs.open("audio/opus", false, 0, 0, 0, 0, 0, 0, 0, 48000, 1, false, null, null, 960, false)) {
      if (!decoder.getClass().getSimpleName().equals("PipeOpus")) {
        check(!required, "expected the portable Opus backend");
        return;
      }
      // A rejected packet must neither stall the pipe nor consume the first frame's pre-skip.
      for (byte[] bad : new byte[][]{
          new byte[255 * 255], {3}, {3, 0}, {3, 63}, {1, 0}, {2, 1}, {2, -1}, {3, 65, -1}, {3, -126, 2, 1}}) {
        try {
          decoder.queue(bad, 0, 0);
          throw new AssertionError("Accepted a malformed Opus packet of size " + bad.length);
        } catch (IllegalArgumentException expected) {}
      }
      byte[] silence = {(byte) 0xf8, -1, -2};
      decoder.queue(silence, 1000, 0);
      expect(null, decoder.poll());
      long pts = 21000;
      // Two 20 ms frames with equal sizes, a length field, padding or variable lengths.
      for (byte[] pair : new byte[][]{
          {(byte) 0xf9, -1, -2, -1, -2}, {(byte) 0xfa, 2, -1, -2, -1, -2},
          {(byte) 0xfb, 0x42, 1, -1, -2, -1, -2, 0}, {(byte) 0xfb, (byte) 0x82, 2, -1, -2, -1, -2}}) {
        decoder.queue(pair, pts, 0);
        expect(3840, decoder.poll().bytes().length);
        pts += 40000;
      }
      decoder.queue(silence, pts, 4);
      MacCodecs.Packet block = decoder.poll();
      expect(pts, block.time());
      expect(1920, block.bytes().length);
      expect(0, block.flags());
      MacCodecs.Packet eos = decoder.poll();
      expect(4, eos.flags());
      expect(0, eos.bytes().length);
      expect(null, decoder.poll(-1));
      check(!decoder.room(), "Opus decoder accepted input after EOS");
      try {
        decoder.queue(silence, pts + 20000, 0);
        throw new AssertionError("Queued an Opus packet after EOS");
      } catch (IllegalStateException expected) {}
    }

    // Flush at the session limit must replace the old decoder without asking for a ninth slot.
    var decoders = new ArrayList<Object>();
    var inputs = new ArrayList<Integer>();
    var retained = new ArrayList<Integer>();
    try {
      for (int i = 0; i < 8; i++) {
        Object format = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/opus", 48000, 1);
        // Only a seek reads csd-2. A bad preroll buffer fails before the old decoder closes.
        if (i >= 6) vm.call(format, "setByteBuffer", "(Ljava/lang/String;Ljava/nio/ByteBuffer;)V",
            "csd-2", ByteBuffer.allocate((2 << 20) + 1));
        Object dec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, "audio/opus");
        decoders.add(dec);
        if (i == 1) watchInputs(vm, dec, inputs);
        if (i == 6) watchInputs(vm, dec, retained);
        vm.call(dec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 0);
        vm.call(dec, "start", "()V");
      }
      Object dec = decoders.get(0);
      for (int i = 0; i < 3; i++) vm.call(dec, "flush", "()V");
      // 20 ms of silence encoded at 8 kHz (SILK) and at 48 kHz (CELT). Both must produce
      // 960 samples immediately, even when the preceding packet used the other mode.
      byte[] silk = {8, 11, (byte) 0xe4, (byte) 0xb9, (byte) 0xa0, (byte) 0xbc, (byte) 0x84};
      byte[] celt = {(byte) 0xf8, -1, -2};
      var packets = new ArrayList<Packet>();
      for (int i = 0; i < 7; i++) packets.add(new Packet(i % 2 == 0 ? silk : celt, i * 20000L, 0));
      var out = feedAndDrain(vm, dec, packets, false);
      expect(3, out.size()); // The first 80 ms were seek preroll.
      for (int i = 0; i < 3; i++) {
        expect(80000L + i * 20000L, out.get(i).ptsUs);
        expect(1920, out.get(i).bytes.length);
      }
      // Another codec has taken the drained slot. A failed replacement must stop buffer
      // traffic until flush succeeds again, without losing the configuration for the retry.
      try (var busy = occupyDrainedSlot()) {
        fails(IllegalStateException.class, () -> vm.call(dec, "flush", "()V"));
        fails(IllegalStateException.class, () -> vm.call(dec, "dequeueInputBuffer", "(J)I", 0L));
        fails(IllegalStateException.class, () -> vm.call(dec, "dequeueOutputBuffer", "(" + INFO + "J)I", vm.construct(INFO), 0L));
      }
      vm.call(dec, "flush", "()V");
      expect(3, feedAndDrain(vm, dec, packets, false).size());
      vm.call(dec, "flush", "()V"); // Hold the first slot throughout the async checks.
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      Object async = decoders.get(1);
      int before = inputs.size();
      check(before > 0, "no initial Opus input callbacks");
      vm.call(async, "queueInputBuffer", "(IIIJI)V", inputs.get(0), 0, 0, 0L, 4);
      try (var busy = occupyDrainedSlot()) {
        fails(IllegalStateException.class, () -> vm.call(async, "flush", "()V"));
        fails(IllegalStateException.class, () -> vm.call(async, "start", "()V"));
        while (vm.framework.loopers.dispatch(vm.framework.now())) {}
        expect(before, inputs.size());
      }
      vm.call(async, "flush", "()V");
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      expect(before, inputs.size());
      vm.call(async, "start", "()V");
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      expect(2 * before, inputs.size());

      // A pre-close failure must preserve issued slots and resume the suspended pump.
      Object active = decoders.get(6);
      int issued = retained.size();
      check(issued > 1, "expected two live input slots");
      vm.call(active, "queueInputBuffer", "(IIIJI)V", retained.get(0), 0, 0, 0L, 0);
      fails(IllegalArgumentException.class, () -> vm.call(active, "flush", "()V"));
      vm.call(active, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", retained.get(1));
      while (vm.framework.loopers.dispatch(vm.framework.now())) {}
      expect(issued + 1, retained.size());
      expect(retained.get(0), retained.get(issued));
      Object usable = decoders.get(7);
      fails(IllegalArgumentException.class, () -> vm.call(usable, "flush", "()V"));
      expect(7, feedAndDrain(vm, usable, packets, false).size());
    } finally {
      for (Object dec : decoders) vm.call(dec, "release", "()V");
    }
  }

  private static MacCodecs avc(int bitrate, int interval, int profile, int color) {
    return MacCodecs.open("video/avc", true, 176, 144, bitrate, 30, interval, profile, color, 0, 0, false, null, null, 0, false);
  }

  private static byte[] noise(java.util.Random random) {
    byte[] picture = new byte[176 * 144 * 3 / 2];
    Arrays.fill(picture, (byte) 128);
    for (int i = 0; i < 176 * 144; i++) picture[i] = (byte) (88 + random.nextInt(80));
    return picture;
  }

  private static List<Integer> nalTypes(byte[] unit) {
    List<Integer> types = new ArrayList<>();
    for (int i = 0; i + 4 < unit.length; i++)
      if (unit[i] == 0 && unit[i + 1] == 0 && unit[i + 2] == 0 && unit[i + 3] == 1) types.add(unit[i + 4] & 31);
    return types;
  }

  /** One packet a picture, at once. [sync] asks for a key frame, [rates] sets a bit rate before each picture. */
  private static List<MacCodecs.Packet> encodeNoise(MacCodecs encoder, int pictures, int sync, java.util.function.IntUnaryOperator rates) {
    var random = new java.util.Random(7);
    List<MacCodecs.Packet> out = new ArrayList<>();
    for (int i = 0; i < pictures; i++) {
      if (i == sync) encoder.parameters(true, 0);
      if (rates != null) encoder.parameters(false, rates.applyAsInt(i));
      encoder.queue(noise(random), i * 33_333L, 0);
      if (i == 0) {
        MacCodecs.Packet config = encoder.poll();
        expect(2, config.flags());
        expect(List.of(7, 8), nalTypes(config.bytes()));
      }
      MacCodecs.Packet packet = encoder.poll();
      check(packet != null, "picture " + i + " was held back");
      expect(i * 33_333L, packet.time());
      expect(List.of((packet.flags() & 1) != 0 ? 5 : 1), nalTypes(packet.bytes()));
      expect(null, encoder.poll());
      out.add(packet);
    }
    return out;
  }

  private static List<Integer> keys(List<MacCodecs.Packet> packets) {
    return java.util.stream.IntStream.range(0, packets.size()).filter(i -> (packets.get(i).flags() & 1) != 0).boxed().toList();
  }

  private static int bytes(List<MacCodecs.Packet> packets) { return packets.stream().mapToInt(p -> p.bytes().length).sum(); }

  private static void avcPipe(Vm vm) throws Exception {
    boolean required = Boolean.getBoolean("apksim.test.requirePipeAvc");
    if (!MacCodecs.supported("video/avc", true)) {
      check(!required, "the configured FFmpeg did not pass the libx264 probe");
      return;
    }
    byte[] first, sets;
    try (MacCodecs encoder = avc(1_000_000, 30, 1, 19)) {
      if (!encoder.helper()) {
        check(!required, "expected the portable H.264 backend");
        return;
      }
      try {
        encoder.queue(new byte[100], 0, 0);
        throw new AssertionError("Accepted part of a picture");
      } catch (IllegalArgumentException expected) {}
      List<MacCodecs.Packet> packets = encodeNoise(encoder, 75, 45, null);
      expect(List.of(0, 30, 45), keys(packets)); // One a second, and a second after the one asked for.
      ByteArrayOutputStream all = new ByteArrayOutputStream();
      for (var p : packets) all.writeBytes(p.bytes());
      first = all.toByteArray();
      all.reset();
      all.writeBytes(encoder.config(0));
      all.writeBytes(encoder.config(1));
      sets = all.toByteArray();
      encoder.queue(new byte[0], 75 * 33_333L, 4);
      MacCodecs.Packet eos = encoder.poll();
      expect(4, eos.flags());
      expect(75 * 33_333L, eos.time());
      expect(null, encoder.poll(-1));
      check(!encoder.room(), "H.264 encoder accepted input after EOS");
      try {
        encoder.queue(new byte[176 * 144 * 3 / 2], 0, 0);
        throw new AssertionError("Queued a picture after EOS");
      } catch (IllegalStateException expected) {}
    }
    // The same pictures give the same packets, and a decoder takes all of them.
    try (MacCodecs encoder = avc(1_000_000, 30, 1, 19)) {
      ByteArrayOutputStream all = new ByteArrayOutputStream();
      for (var p : encodeNoise(encoder, 75, 45, null)) all.writeBytes(p.bytes());
      check(Arrays.equals(first, all.toByteArray()), "two runs differ");
      ByteArrayOutputStream stream = new ByteArrayOutputStream();
      stream.writeBytes(sets);
      stream.writeBytes(first);
      expect(75, FrameReader.group(false, stream.toByteArray(), 176, 144, 0, 75).length);
    }
    // No key frames but the first and those asked for.
    try (MacCodecs encoder = avc(1_000_000, -1, 8, 21)) {
      expect(List.of(0, 40), keys(encodeNoise(encoder, 70, 40, null)));
      expect(100, encoder.config(0)[5] & 255);
    }
    int low, high;
    try (MacCodecs encoder = avc(400_000, 30, 1, 19)) { low = bytes(encodeNoise(encoder, 60, -1, null)) * 4; }
    try (MacCodecs encoder = avc(4_000_000, 30, 1, 19)) { high = bytes(encodeNoise(encoder, 60, -1, null)) * 4; }
    check(high > low * 5 / 2 && high < 6_500_000, low + " and " + high + " bits a second for 400,000 and 4,000,000");
    // The last rate set holds, and setting it for each picture does not start a process for each.
    try (MacCodecs encoder = avc(4_000_000, 1000, 1, 19)) {
      List<MacCodecs.Packet> packets = encodeNoise(encoder, 90, -1, i -> 4_000_000 - i * 40_000);
      expect(List.of(0, 15, 30, 45, 60, 75), keys(packets));
      check(bytes(packets.subList(75, 90)) * 2 < bytes(packets.subList(0, 15)), "the bit rate did not go down");
    }

    // Flush at the session limit must replace the old encoder without asking for a ninth slot.
    var encoders = new ArrayList<MacCodecs>();
    try {
      for (int i = 0; i < 7; i++) encoders.add(avc(500_000, 30, 1, 19));
      Object format = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 64, 64);
      vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 500_000);
      vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "color-format", 19);
      Object codec = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
      vm.call(codec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 1);
      vm.call(codec, "start", "()V");
      try {
        avc(500_000, 30, 1, 19).close();
        throw new AssertionError("Opened a ninth encoder");
      } catch (IllegalStateException expected) {}
      Object info = vm.construct(INFO);
      for (int run = 0; run < 3; run++) {
        int index = (int) vm.call(codec, "dequeueInputBuffer", "(J)I", 0L);
        vm.call(codec, "queueInputBuffer", "(IIIJI)V", index, 0, 64 * 64 * 3 / 2, 1000L, 0);
        List<Packet> out = new ArrayList<>();
        drainPackets(vm, codec, info, out, null);
        expect(List.of(2, 1), out.stream().map(p -> p.flags).toList());
        vm.call(codec, "flush", "()V");
      }
      vm.call(codec, "release", "()V");
    } finally { for (MacCodecs encoder : encoders) encoder.close(); }
    check(ProcessHandle.current().children().noneMatch(ProcessHandle::isAlive), "an encoder process is left");
  }

  private static boolean nonZeroBytes(byte[] data) {
    int min = 255, max = 0;
    for (int i = 0; i < data.length; i += 17) {
      int v = data[i] & 255;
      if (v < min) min = v;
      if (v > max) max = v;
    }
    return max - min > 16;
  }

  private static void errorPaths(Vm vm) {
    if (!MacCodecs.supported("video/avc", true) || !MacCodecs.supported("audio/mp4a-latm", true)) return;

    // Encoder without CONFIGURE_FLAG_ENCODE fails; decoder with CONFIGURE_FLAG_ENCODE fails.
    Object avcEnc = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
    Object avcFmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 64, 64);
    vm.call(avcFmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 500_000);
    vm.call(avcFmt, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
    vm.call(avcFmt, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);
    vm.call(avcFmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", 19);
    fails(IllegalArgumentException.class, () -> vm.call(avcEnc, "configure",
        "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", avcFmt, null, null, 0));
    fails(IllegalStateException.class, () -> vm.call(avcEnc, "start", "()V"));
    // Odd dimensions rejected for 4:2:0 encoder.
    Object oddFmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 63, 64);
    vm.call(oddFmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 500_000);
    vm.call(oddFmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", 19);
    fails(IllegalArgumentException.class, () -> vm.call(avcEnc, "configure",
        "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", oddFmt, null, null, 1));
    // Buffer-mode encoder rejects createInputSurface() and signalEndOfInputStream().
    vm.call(avcEnc, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", avcFmt, null, null, 1);
    fails(IllegalStateException.class, () -> vm.call(avcEnc, "createInputSurface", "()Landroid/view/Surface;"));
    vm.call(avcEnc, "start", "()V");
    fails(IllegalStateException.class, () -> vm.call(avcEnc, "signalEndOfInputStream", "()V"));
    vm.call(avcEnc, "release", "()V");
    fails(IllegalStateException.class, () -> vm.call(avcEnc, "dequeueInputBuffer", "(J)I", 0L));

    // Invalid AAC encoder formats: unsupported sample rate, 3 channels, HE-AAC profile.
    Object aacEnc = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "audio/mp4a-latm");
    Object badRate = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", 13_000, 1);
    vm.call(badRate, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 64_000);
    fails(IllegalArgumentException.class, () -> vm.call(aacEnc, "configure",
        "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", badRate, null, null, 1));
    Object badChannels = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", 48_000, 3);
    vm.call(badChannels, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 64_000);
    fails(IllegalArgumentException.class, () -> vm.call(aacEnc, "configure",
        "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", badChannels, null, null, 1));
    Object badProfile = vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, "audio/mp4a-latm", 44_100, 2);
    vm.call(badProfile, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 64_000);
    vm.call(badProfile, "setInteger", "(Ljava/lang/String;I)V", "aac-profile", 5);
    fails(IllegalArgumentException.class, () -> vm.call(aacEnc, "configure",
        "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", badProfile, null, null, 1));
    vm.call(aacEnc, "release", "()V");
  }

  private static void asyncSurfaceEncode(Vm vm) throws Exception {
    if (!MacCodecs.supported("video/avc", true)) return;
    Object enc = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
    Object fmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 64, 64);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 500_000);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", 0x7f000789);
    int[] frames = {0};
    boolean[] sawEos = {false};
    boolean[] sawFmt = {false};
    var done = new java.util.concurrent.CountDownLatch(1);
    Vm.Obj ht = vm.construct("Landroid/os/HandlerThread;", "(Ljava/lang/String;)V", "apksim-codec-cb");
    vm.call(ht, "start", "()V");
    Object looper = vm.call(ht, "getLooper", "()Landroid/os/Looper;");
    Vm.Obj handler = vm.construct("Landroid/os/Handler;", "(Landroid/os/Looper;)V", looper);
    Vm.Obj cb = Guest.callback("Landroid/media/MediaCodec$Callback;", (name, a) -> {
      if (name.startsWith("onOutputFormatChanged")) sawFmt[0] = true;
      else if (name.startsWith("onOutputBufferAvailable")) {
        int idx = (int) a[1];
        Object info = a[2];
        int sz = (int) vm.get(INFO_SIZE, info);
        int fl = (int) vm.get(INFO_FLAGS, info);
        if (sz > 0 && (fl & 2) == 0) frames[0]++;
        vm.call(enc, "releaseOutputBuffer", "(IZ)V", idx, 0);
        if ((fl & 4) != 0) { sawEos[0] = true; done.countDown(); }
      }
      return null;
    });
    vm.call(enc, "setCallback", "(Landroid/media/MediaCodec$Callback;Landroid/os/Handler;)V", cb, handler);
    vm.call(enc, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", fmt, null, null, 1);
    Object surface = vm.call(enc, "createInputSurface", "()Landroid/view/Surface;");
    vm.call(enc, "start", "()V");
    // Draw 20 frames (exceeding the 16-packet surface queue cap) to verify async draining never stalls.
    for (int i = 0; i < 20; i++) {
      Object canvas = vm.call(surface, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null);
      vm.call(canvas, "drawColor", "(I)V", 0xff000000 | (i * 12 << 16) | 0x4080);
      vm.call(surface, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", canvas);
    }
    vm.call(enc, "signalEndOfInputStream", "()V");
    check(done.await(5, java.util.concurrent.TimeUnit.SECONDS), "async surface encoder timed out before EOS");
    check(sawFmt[0], "async surface encoder must report output format");
    check(sawEos[0] && frames[0] >= 20, "expected >=20 async surface frames, got " + frames[0]);
    vm.call(enc, "release", "()V");
    vm.call(surface, "release", "()V");
    vm.call(ht, "quit", "()Z");
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "media-parity");
    vm.networkAllowed = vm.network = false;
    discovery(vm);
    h264RoundTrip(vm);
    asyncSurfaceEncode(vm);
    flac(vm);
    aacPipe(vm);
    aacRoundTrip(vm);
    hevcVp9OpusDecode(vm);
    opusPipe(vm);
    avcPipe(vm);
    errorPaths(vm);
    System.out.println("MediaCodec parity checks passed");
  }
}
