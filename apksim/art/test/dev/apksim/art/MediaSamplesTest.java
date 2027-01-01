package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;

/** Exercise the DEX API and guest descriptor ownership without host file handles in guest code. */
public final class MediaSamplesTest {
  private static void expect(Object want, Object have) {
    if (!Objects.equals(want, have)) throw new AssertionError("expected " + want + ", got " + have);
  }

  private static final String CODEC = "Landroid/media/MediaCodec;", FORMAT = "Landroid/media/MediaFormat;",
      INFO = "Landroid/media/MediaCodec$BufferInfo;";

  private static void fails(Class<?> type, Runnable operation) {
    try { operation.run(); }
    catch (Vm.Thrown e) { if (type.isInstance(e.getCause())) return; throw e; }
    throw new AssertionError("Expected " + type.getName());
  }

  private static void discovery(Vm vm) {
    String list = "Landroid/media/MediaCodecList;", description = "Landroid/media/MediaCodecInfo;";
    String caps = "Landroid/media/MediaCodecInfo$CodecCapabilities;";
    Object codecs = vm.construct(list, "(I)V", 1);
    Object[] all = (Object[]) vm.call(codecs, "getCodecInfos", "()[" + description);
    String ffmpeg = System.getenv("APKSIM_ART_FFMPEG");
    int count = 0;
    for (String mime : List.of("video/avc", "video/hevc", "video/x-vnd.on2.vp9", "audio/mp4a-latm", "audio/opus", "audio/flac", "audio/raw")) {
      if (dev.apksim.video.MacCodecs.supported(mime, false)
          || (("video/avc".equals(mime) || "video/hevc".equals(mime)) && dev.apksim.video.FrameReader.available())) count++;
    }
    for (String mime : List.of("video/avc", "audio/mp4a-latm")) {
      if (dev.apksim.video.MacCodecs.supported(mime, true)) count++;
    }
    Object unsupported = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/av01", 320, 240);
    expect(null, vm.call(codecs, "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", unsupported));
    expect(count, all.length);
    expect(count, vm.callStatic(list, "getCodecCount", "()I"));
    for (int i = 0; i < count; i++) {
      Object info = vm.callStatic(list, "getCodecInfoAt", "(I)" + description, i);
      expect(all[i], info);
      boolean isEncoder = (int) vm.call(info, "isEncoder", "()Z") != 0;
      String type = ((String[]) vm.call(info, "getSupportedTypes", "()[Ljava/lang/String;"))[0];
      boolean nativeVideo = type.startsWith("video/") && (isEncoder
          ? dev.apksim.video.MacCodecs.nativeAvcEncoder() : dev.apksim.video.MacCodecs.supported(type, false));
      expect(nativeVideo ? 1 : 0, vm.call(info, "isHardwareAccelerated", "()Z"));
      expect(nativeVideo ? 0 : 1, vm.call(info, "isSoftwareOnly", "()Z"));
      String name = (String) vm.call(info, "getName", "()Ljava/lang/String;");
      Object format = type.startsWith("video/")
          ? vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, type, 1920, 1080)
          : vm.callStatic(FORMAT, "createAudioFormat", "(Ljava/lang/String;II)" + FORMAT, type, 48000, 2);
      if (isEncoder) {
        vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "bitrate", type.startsWith("video/") ? 2_000_000 : 128_000);
        if (type.startsWith("video/")) {
          vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
          vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);
          vm.call(format, "setInteger", "(Ljava/lang/String;I)V", "color-format", 0x7f420888);
        }
      }
      expect(name, vm.call(codecs, isEncoder ? "findEncoderForFormat" : "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", format));
      Object capabilities = vm.call(info, "getCapabilitiesForType", "(Ljava/lang/String;)" + caps, type);
      expect(1, vm.call(capabilities, "isFormatSupported", "(" + FORMAT + ")Z", format));
      if (!isEncoder && !dev.apksim.video.MacCodecs.supported(type, true))
        expect(null, vm.call(codecs, "findEncoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", format));
      if (type.startsWith("video/")) {
        Object oversized = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, type, 4096, 4096);
        expect(null, vm.call(codecs, isEncoder ? "findEncoderForFormat" : "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", oversized));
      }
      vm.call(format, "setFeatureEnabled", "(Ljava/lang/String;Z)V", "secure-playback", 1);
      expect(null, vm.call(codecs, isEncoder ? "findEncoderForFormat" : "findDecoderForFormat", "(" + FORMAT + ")Ljava/lang/String;", format));
      Object codec = vm.callStatic(CODEC, "createByCodecName", "(Ljava/lang/String;)" + CODEC, name);
      expect(name, vm.call(codec, "getCanonicalName", "()Ljava/lang/String;"));
      vm.call(codec, "release", "()V");
    }
  }

  private static void releaseToReader(Vm vm, Object codec, int out, long nanos) {
    String readerType = "Landroid/media/ImageReader;";
    Object reader = vm.callStatic(readerType, "newInstance", "(IIII)" + readerType, 16, 12, 1, 1);
    Object target = vm.call(reader, "getSurface", "()Landroid/view/Surface;");
    vm.call(codec, "setOutputSurface", "(Landroid/view/Surface;)V", target);
    vm.call(codec, "releaseOutputBuffer", "(IJ)V", out, nanos);
    Object image = vm.call(reader, "acquireNextImage", "()Landroid/media/Image;");
    expect(nanos, vm.call(image, "getTimestamp", "()J"));
    vm.call(image, "close", "()V");
    vm.call(reader, "close", "()V");
  }

  /** A standalone texture latches the posted timestamp only with a current GL context. */
  private static void releaseToTexture(Vm vm, Object codec, int out, long nanos) {
    SoftwareEgl egl = vm.framework.graphics.egl;
    String base = "Landroid/opengl/EGL";
    Object display = egl.call(vm, "eglGetDisplay", base + "Display;", new Object[]{0});
    expect(1, egl.call(vm, "eglInitialize", "Z", new Object[]{display, null, 0, null, 0}));
    Object[] configs = new Object[1];
    expect(1, egl.call(vm, "eglGetConfigs", "Z", new Object[]{display, configs, 0, 1, new int[1], 0}));
    Object context = egl.call(vm, "eglCreateContext", base + "Context;", new Object[]{display, configs[0],
        vm.framework.context.instance(base + "Context;"), new int[]{0x3098, 2, 0x3038}, 0});
    Object pbuffer = egl.call(vm, "eglCreatePbufferSurface", base + "Surface;",
        new Object[]{display, configs[0], new int[]{0x3057, 1, 0x3056, 1, 0x3038}, 0});
    expect(1, egl.call(vm, "eglMakeCurrent", "Z", new Object[]{display, pbuffer, pbuffer, context}));
    Object st = vm.construct(Textures.TYPE, "(I)V", 1);
    Object target = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", st);
    vm.call(codec, "setOutputSurface", "(Landroid/view/Surface;)V", target);
    vm.call(codec, "releaseOutputBuffer", "(IJ)V", out, nanos);
    vm.call(st, "updateTexImage", "()V");
    expect(nanos, vm.call(st, "getTimestamp", "()J"));
    vm.call(target, "release", "()V");
    vm.call(st, "release", "()V");
    expect(1, egl.call(vm, "eglReleaseThread", "Z", new Object[0]));
    expect(1, egl.call(vm, "eglTerminate", "Z", new Object[]{display}));
  }

  /** Flush invalidates even callbacks already posted. Only a fresh start may return input slots. */
  private static void asyncRestart(Vm vm, String mime, Object format, Object surface, long now) {
    Object codec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, mime);
    int[] inputs = {0}, index = {-1};
    Vm.Obj cb = Guest.callback("Landroid/media/MediaCodec$Callback;", (name, args) -> {
      if (name.startsWith("onError")) throw new AssertionError("async decoder error for " + mime);
      if (name.startsWith("onInputBufferAvailable")) {
        inputs[0]++;
        index[0] = (int) args[1];
        vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index[0]);
      }
      return null;
    });
    Object handler = vm.construct("Landroid/os/Handler;", "(Landroid/os/Looper;)V", vm.framework.loopers.mainLooper());
    try {
      vm.call(codec, "setCallback", "(Landroid/media/MediaCodec$Callback;Landroid/os/Handler;)V", cb, handler);
      vm.call(codec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V",
          format, surface, null, 0);
      vm.call(codec, "start", "()V");
      for (int cycle = 0; cycle < 2; cycle++) {
        int before = inputs[0];
        vm.call(codec, "flush", "()V");
        while (vm.framework.loopers.dispatch(now)) {}
        expect(before, inputs[0]);
        if (index[0] >= 0) fails(IllegalStateException.class,
            () -> vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index[0]));
        vm.call(codec, "start", "()V");
        fails(IllegalStateException.class, () -> vm.call(codec, "start", "()V"));
        while (vm.framework.loopers.dispatch(now)) {}
        if (inputs[0] <= before) throw new AssertionError("no input after restart for " + mime);
      }
      vm.call(codec, "stop", "()V");
    } finally {
      vm.call(codec, "release", "()V");
    }
  }

  /** Compare actual posted pixels against the retriever, including a seek beyond the first decode batch. */
  private static void playback(Vm vm, String name, Object player, Object retriever, Object extractor) {
    long[] now = {2000};
    vm.framework.clock = () -> now[0];
    int[] posts = new int[1], color = new int[1];
    int w = Integer.parseInt((String) vm.call(retriever, "extractMetadata", "(I)Ljava/lang/String;", 18));
    int h = Integer.parseInt((String) vm.call(retriever, "extractMetadata", "(I)Ljava/lang/String;", 19));
    long[] timestamp = new long[1];
    GuestSurface surface = new GuestSurface(vm, w, h, GuestSurface.ConsumerType.IMAGE_READER, (image, nanos) -> {
      timestamp[0] = nanos;
      posts[0]++;
      color[0] = image.getRGB(w / 2, h / 2);
    });
    vm.call(player, "setSurface", "(Landroid/view/Surface;)V", surface.surface);
    Object trackFormat = vm.call(extractor, "getTrackFormat", "(I)" + FORMAT, 0);
    String trackMime = (String) vm.call(trackFormat, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "mime");
    if (!dev.apksim.video.FrameReader.available(trackMime)) {
      fails(java.io.IOException.class, () -> vm.call(player, "prepare", "()V"));
      fails(IllegalArgumentException.class, () -> vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, trackMime));
      expect(0, posts[0]);
      vm.call(player, "release", "()V");
      return;
    }
    vm.call(player, "prepareAsync", "()V");
    while (vm.framework.loopers.dispatch(now[0])) {}
    expect(w, vm.call(player, "getVideoWidth", "()I"));
    int duration = (int) vm.call(player, "getDuration", "()I");
    Object first = vm.call(retriever, "getFrameAtIndex", "(I)Landroid/graphics/Bitmap;", 0);
    int expected = (int) vm.call(first, "getPixel", "(II)I", w / 2, h / 2);
    vm.call(player, "start", "()V");
    expect(1, posts[0]);
    expect(now[0] * 1_000_000L, timestamp[0]);
    expect(expected, color[0]);
    now[0] += 100;
    while (vm.framework.loopers.dispatch(now[0])) {}
    expect(2, posts[0]);
    vm.call(player, "pause", "()V");
    now[0] += 100;
    expect(100, vm.call(player, "getCurrentPosition", "()I"));
    vm.call(player, "seekTo", "(JI)V", (long) duration / 2, 3);
    Object middle = vm.call(retriever, "getFrameAtTime", "(JI)Landroid/graphics/Bitmap;", duration / 2 * 1000L, 3);
    expect(vm.call(middle, "getPixel", "(II)I", w / 2, h / 2), color[0]);
    vm.call(player, "start", "()V");
    now[0] += duration;
    while (vm.framework.loopers.dispatch(now[0])) {}
    expect(0, vm.call(player, "isPlaying", "()Z"));
    expect(duration, vm.call(player, "getCurrentPosition", "()I"));
    vm.call(player, "stop", "()V");
    vm.call(player, "prepare", "()V");
    vm.call(player, "start", "()V");
    vm.call(player, "release", "()V");
    int end = posts[0];
    now[0] += duration;
    while (vm.framework.loopers.dispatch(now[0])) {}
    expect(end, posts[0]);
    if (!name.endsWith(".mp4")) return;
    asyncRestart(vm, trackMime, trackFormat, surface.surface, now[0]);
    vm.call(extractor, "selectTrack", "(I)V", 0);
    Object format = vm.call(extractor, "getTrackFormat", "(I)" + FORMAT, 0);
    String mime = (String) vm.call(format, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "mime");
    Object codec = vm.callStatic(CODEC, "createDecoderByType", "(Ljava/lang/String;)" + CODEC, mime);
    vm.call(codec, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V",
        format, surface.surface, null, 0);
    vm.call(codec, "start", "()V");
    Object info = vm.construct(INFO);
    String dequeue = "(" + INFO + "J)I";
    expect(-2, vm.call(codec, "dequeueOutputBuffer", dequeue, info, 0L));
    int inputCount = 0, outputCount = 0;
    boolean done = false, sawEnd = false;
    long previous = Long.MIN_VALUE;
    while (!done) {
      int index = (int) vm.call(codec, "dequeueInputBuffer", "(J)I", 0L);
      if (index < 0) throw new AssertionError("input stalled");
      ByteBuffer buffer = (ByteBuffer) vm.call(codec, "getInputBuffer", "(I)Ljava/nio/ByteBuffer;", index);
      int size = (int) vm.call(extractor, "readSampleData", "(Ljava/nio/ByteBuffer;I)I", buffer, 0);
      long pts = (long) vm.call(extractor, "getSampleTime", "()J");
      int flags = size < 0 ? 4 : (int) vm.call(extractor, "getSampleFlags", "()I");
      vm.call(codec, "queueInputBuffer", "(IIIJI)V", index, 0, Math.max(0, size), pts, flags);
      if (size >= 0) { inputCount++; vm.call(extractor, "advance", "()Z"); }
      else done = true;
      for (;;) {
        int out = (int) vm.call(codec, "dequeueOutputBuffer", dequeue, info, 0L);
        if (out < 0) break;
        int outFlags = (int) vm.get(new dev.apksim.dex.DexFile.FieldRef(INFO, "I", "flags"), info);
        long time = (long) vm.get(new dev.apksim.dex.DexFile.FieldRef(INFO, "J", "presentationTimeUs"), info);
        // The override need not be a whole number of microseconds or match the sample or clock.
        if (outputCount == 1) releaseToReader(vm, codec, out, 9_876_543_211L);
        else if (outputCount == 2) {
          releaseToTexture(vm, codec, out, 7_654_321_987L);
          vm.call(codec, "setOutputSurface", "(Landroid/view/Surface;)V", surface.surface);
        } else if (outputCount == 3) {
          vm.call(codec, "releaseOutputBuffer", "(IZ)V", out, 0);
          expect(end + 1, posts[0]);
        } else {
          vm.call(codec, "releaseOutputBuffer", "(IZ)V", out, 1);
          if ((outFlags & 4) == 0) expect(time * 1000L, timestamp[0]);
        }
        fails(IllegalStateException.class, () -> vm.call(codec, "releaseOutputBuffer", "(IZ)V", out, 1));
        if ((outFlags & 4) != 0) { expect(true, done); sawEnd = true; break; }
        if (time < previous) throw new AssertionError("decode order leaked to output");
        previous = time;
        if (outputCount++ == 0) expect(expected, color[0]);
      }
    }
    expect(true, sawEnd);
    expect(-1, vm.call(codec, "dequeueOutputBuffer", dequeue, info, 0L));
    expect(inputCount, outputCount);
    expect(end + outputCount - 3, posts[0]); // Two went to other surfaces, one was dropped, none at EOS.
    expect(-1, vm.call(codec, "dequeueInputBuffer", "(J)I", 0L));
    vm.call(codec, "flush", "()V");
    fails(IllegalStateException.class, () -> vm.call(codec, "start", "()V"));
    expect(0, vm.call(codec, "dequeueInputBuffer", "(J)I", 0L));
    vm.call(codec, "release", "()V");
    vm.call(extractor, "unselectTrack", "(I)V", 0);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "media");
    vm.networkAllowed = vm.network = false;
    discovery(vm);
    Object retriever = vm.construct("Landroid/media/MediaMetadataRetriever;");
    String metadata = "(I)Ljava/lang/String;";
    expect(null, vm.call(retriever, "extractMetadata", metadata, 12));
    for (String name : List.of("h264-high-bframes.mp4", "hevc-main.mp4", "vp8.webm", "vp9.webm", "aac-lc.m4a", "opus.webm", "opus.ogg")) {
      byte[] bytes = Files.readAllBytes(Path.of("testapks/composeapp/app/src/main/assets/media", name));
      String path = vm.storage.tempDir() + "/movie";
      Object extractor = vm.construct("Landroid/media/MediaExtractor;");
      Object player = vm.construct("Landroid/media/MediaPlayer;");
      try (var original = vm.storage.new Cursor(path, true, false, true)) {
        original.write(41, bytes, 0, bytes.length);
        original.place[0] = 7;
        Vm.Obj fd = new Vm.Obj("Ljava/io/FileDescriptor;");
        fd.data = original;
        vm.call(extractor, "setDataSource", "(Ljava/io/FileDescriptor;JJ)V", fd, 41L, (long) bytes.length);
        vm.call(retriever, "setDataSource", "(Ljava/io/FileDescriptor;JJ)V", fd, 41L, (long) bytes.length);
        vm.call(player, "setDataSource", "(Ljava/io/FileDescriptor;JJ)V", fd, 41L, (long) bytes.length);
        expect(7L, original.place[0]);
      }
      // The caller closed its descriptor. Replacing the input clears the previous file's facts.
      boolean video = name.endsWith(".mp4") || name.startsWith("vp");
      String mime = video ? (name.endsWith(".webm") ? "video/webm" : "video/mp4") : name.endsWith(".webm") ? "audio/webm"
          : name.endsWith(".ogg") ? "audio/ogg" : "audio/mp4";
      expect(mime, vm.call(retriever, "extractMetadata", metadata, 12));
      expect("1", vm.call(retriever, "extractMetadata", metadata, 10));
      expect(video ? "yes" : null, vm.call(retriever, "extractMetadata", metadata, 17));
      expect(video ? null : "yes", vm.call(retriever, "extractMetadata", metadata, 16));
      expect(null, vm.call(retriever, "extractMetadata", metadata, -1));
      if (!video) {
        vm.call(player, "prepare", "()V");
        vm.call(player, "start", "()V");
        expect(1, vm.call(player, "isPlaying", "()Z"));
        vm.call(player, "release", "()V");
      } else {
        playback(vm, name, player, retriever, extractor);
        Object trackFormat = vm.call(extractor, "getTrackFormat", "(I)" + FORMAT, 0);
        String trackMime = (String) vm.call(trackFormat, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "mime");
        if (!dev.apksim.video.FrameReader.available(trackMime)) {
          expect(null, vm.call(retriever, "getFrameAtTime", "()Landroid/graphics/Bitmap;"));
        } else {
          Object pic = vm.call(retriever, "getScaledFrameAtTime", "(JIII)Landroid/graphics/Bitmap;", 0L, 2, 80, 80);
          if (pic == null) throw new AssertionError("No decoded picture for " + name);
          int w = (int) vm.call(pic, "getWidth", "()I"), h = (int) vm.call(pic, "getHeight", "()I");
          expect(80, Math.max(w, h));
          // A second request must preserve the exact frame count with either FFmpeg option.
          Object frames = vm.call(retriever, "getFramesAtIndex", "(II)Ljava/util/List;", 1, 3);
          expect(3, vm.call(frames, "size", "()I"));
          int width = Integer.parseInt((String) vm.call(retriever, "extractMetadata", metadata, 18));
          for (int i = 0; i < 3; i++) {
            Object frame = vm.call(frames, "get", "(I)Ljava/lang/Object;", i);
            expect(width, vm.call(frame, "getWidth", "()I"));
          }
        }
      }
      if (name.startsWith("h264")) {
        expect("320", vm.call(retriever, "extractMetadata", metadata, 18));
        expect("240", vm.call(retriever, "extractMetadata", metadata, 19));
        expect("30", vm.call(retriever, "extractMetadata", metadata, 32));
        expect(2, vm.call(extractor, "frameIndex", "(JI)I", 67_000L, 3));
        expect(-1, vm.call(extractor, "frameIndex", "(JI)I", 2_000_000L, 1));
      }
      expect(1, vm.call(extractor, "getTrackCount", "()I"));
      expect(-1, vm.call(extractor, "getSampleTrackIndex", "()I"));
      vm.call(extractor, "selectTrack", "(I)V", 0);
      long pts = (long) vm.call(extractor, "getSampleTime", "()J");
      ByteBuffer buf = ByteBuffer.allocate(1 << 20);
      int n = (int) vm.call(extractor, "readSampleData", "(Ljava/nio/ByteBuffer;I)I", buf, 11);
      if (n <= 0) throw new AssertionError(name);
      expect(11, buf.position());
      expect(11 + n, buf.limit());
      expect((long) n, vm.call(extractor, "getSampleSize", "()J"));
      if (name.equals("aac-lc.m4a")) {
        Object format = vm.call(extractor, "getTrackFormat", "(I)Landroid/media/MediaFormat;", 0);
        try (var original = vm.storage.new Cursor(path + ".mp4", true, false, true)) {
          original.resize(4096);
          original.place[0] = 77;
          Vm.Obj fd = new Vm.Obj("Ljava/io/FileDescriptor;");
          fd.data = original;
          Object muxer = vm.construct("Landroid/media/MediaMuxer;", "(Ljava/io/FileDescriptor;I)V", fd, 0);
          expect(0, vm.call(muxer, "addTrack", "(Landroid/media/MediaFormat;)I", format));
          vm.call(muxer, "start", "()V");
          expect(77L, original.place[0]);
          Object info = vm.construct("Landroid/media/MediaCodec$BufferInfo;");
          vm.call(info, "set", "(IIJI)V", 11, n, pts, 1);
          vm.call(muxer, "writeSampleData", "(ILjava/nio/ByteBuffer;Landroid/media/MediaCodec$BufferInfo;)V", 0, buf, info);
          vm.call(muxer, "stop", "()V");
          vm.call(muxer, "release", "()V");
          expect(true, original.open());
          expect(77L, original.place[0]);
          if (original.size() <= n || original.size() >= 4096) throw new AssertionError("wrong MP4 size");
        }
      }
      vm.call(extractor, "advance", "()Z");
      vm.call(extractor, "seekTo", "(JI)V", pts, 2);
      expect(pts, vm.call(extractor, "getSampleTime", "()J"));
      vm.call(extractor, "release", "()V");
      expect(0, vm.call(extractor, "getTrackCount", "()I"));
      vm.call(extractor, "release", "()V");
    }
    vm.call(retriever, "release", "()V");
    vm.call(retriever, "release", "()V");
    expect(null, vm.call(retriever, "extractMetadata", metadata, 12));
    System.out.println("Guest media containers and range checks passed");
  }
}
