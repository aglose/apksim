package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.video.MacCodecs;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Verifies MediaRecorder, persistent MediaCodec input surfaces, AudioRecord/--mic, Visualizer, MediaSync, MediaPlayer params, and writable MediaStore. */
public final class AudioMediaParityTest {
  private static final String CODEC = "Landroid/media/MediaCodec;",
      FORMAT = "Landroid/media/MediaFormat;",
      INFO = "Landroid/media/MediaCodec$BufferInfo;",
      RECORDER = "Landroid/media/MediaRecorder;",
      AUDIO_RECORD = "Landroid/media/AudioRecord;",
      VISUALIZER = "Landroid/media/audiofx/Visualizer;",
      PLAYER = "Landroid/media/MediaPlayer;",
      SYNC = "Landroid/media/MediaSync;";

  private static final FieldRef INFO_SIZE = new FieldRef(INFO, "I", "size"),
      INFO_FLAGS = new FieldRef(INFO, "I", "flags");

  private static void expect(Object want, Object have) {
    if (!Objects.equals(want, have)) throw new AssertionError("expected " + want + ", got " + have);
  }

  private static void check(boolean cond, String detail) {
    if (!cond) throw new AssertionError(detail);
  }

  private static void fails(Class<?> type, Runnable op) {
    try { op.run(); }
    catch (Vm.Thrown e) { if (type.isInstance(e.getCause())) return; throw e; }
    throw new AssertionError("Expected " + type.getName());
  }

  private static void persistentSurface(Vm vm) {
    if (!MacCodecs.supported("video/avc", true)) return;
    Object persistent = vm.callStatic(CODEC, "createPersistentInputSurface", "()Landroid/view/Surface;");
    check((int) vm.call(persistent, "isValid", "()Z") != 0, "persistent surface should be valid");

    for (int pass = 0; pass < 2; pass++) {
      Object enc = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
      Object fmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 64, 64);
      vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 400_000);
      vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
      vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);
      vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", 0x7f000789);
      vm.call(enc, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", fmt, null, null, 1);
      vm.call(enc, "setInputSurface", "(Landroid/view/Surface;)V", persistent);
      vm.call(enc, "start", "()V");
      for (int i = 0; i < 4; i++) {
        Object canvas = vm.call(persistent, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null);
        vm.call(canvas, "drawColor", "(I)V", pass == 0 ? 0xffff0000 : 0xff00ff00);
        vm.call(persistent, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", canvas);
      }
      vm.call(enc, "signalEndOfInputStream", "()V");
      Object info = vm.construct(INFO);
      int frames = 0;
      long deadline = System.nanoTime() + 5_000_000_000L;
      while (System.nanoTime() < deadline) {
        int out = (int) vm.call(enc, "dequeueOutputBuffer", "(" + INFO + "J)I", info, 10_000L);
        if (out >= 0) {
          int sz = (int) vm.get(INFO_SIZE, info);
          int fl = (int) vm.get(INFO_FLAGS, info);
          if (sz > 0 && (fl & 2) == 0) frames++;
          vm.call(enc, "releaseOutputBuffer", "(IZ)V", out, 0);
          if ((fl & 4) != 0) break;
        }
      }
      check(frames >= 4, "pass " + pass + ": expected >=4 frames, got " + frames);
      vm.call(enc, "release", "()V");
      check((int) vm.call(persistent, "isValid", "()Z") != 0, "persistent surface stays valid after release");
    }

    // Non-persistent surface must be rejected by setInputSurface with IllegalArgumentException.
    Object enc1 = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
    Object enc2 = vm.callStatic(CODEC, "createEncoderByType", "(Ljava/lang/String;)" + CODEC, "video/avc");
    Object fmt = vm.callStatic(FORMAT, "createVideoFormat", "(Ljava/lang/String;II)" + FORMAT, "video/avc", 64, 64);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "bitrate", 400_000);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "frame-rate", 30);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "i-frame-interval", 1);
    vm.call(fmt, "setInteger", "(Ljava/lang/String;I)V", "color-format", 0x7f000789);
    vm.call(enc1, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", fmt, null, null, 1);
    Object nonPersistent = vm.call(enc1, "createInputSurface", "()Landroid/view/Surface;");
    vm.call(enc2, "configure", "(" + FORMAT + "Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", fmt, null, null, 1);
    fails(IllegalArgumentException.class, () -> vm.call(enc2, "setInputSurface", "(Landroid/view/Surface;)V", nonPersistent));
    vm.call(enc1, "release", "()V");
    vm.call(enc2, "release", "()V");
    vm.call(persistent, "release", "()V");
    check((int) vm.call(persistent, "isValid", "()Z") == 0, "persistent surface invalid after release");
  }

  private static void mediaRecorder(Vm vm) throws Exception {
    if (!MacCodecs.supported("video/avc", true)) return;
    String outPath = vm.storage.tempDir() + "/recorded.mp4";
    Object mr = vm.construct(RECORDER);
    vm.call(mr, "setVideoSource", "(I)V", 2); // SURFACE
    vm.call(mr, "setAudioSource", "(I)V", 1); // MIC
    vm.call(mr, "setOutputFormat", "(I)V", 2); // MPEG_4
    vm.call(mr, "setVideoEncoder", "(I)V", 2); // H264
    vm.call(mr, "setAudioEncoder", "(I)V", 3); // AAC
    vm.call(mr, "setVideoSize", "(II)V", 64, 64);
    vm.call(mr, "setVideoFrameRate", "(I)V", 30);
    vm.call(mr, "setVideoEncodingBitRate", "(I)V", 400_000);
    vm.call(mr, "setAudioSamplingRate", "(I)V", 44100);
    vm.call(mr, "setAudioChannels", "(I)V", 1);
    vm.call(mr, "setOutputFile", "(Ljava/lang/String;)V", outPath);
    vm.call(mr, "prepare", "()V");
    Object surface = vm.call(mr, "getSurface", "()Landroid/view/Surface;");
    check((int) vm.call(surface, "isValid", "()Z") != 0, "recorder surface valid");
    vm.call(mr, "start", "()V");
    for (int i = 0; i < 6; i++) {
      Object canvas = vm.call(surface, "lockCanvas", "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", (Object) null);
      vm.call(canvas, "drawColor", "(I)V", 0xff102030 + i * 0x101010);
      vm.call(surface, "unlockCanvasAndPost", "(Landroid/graphics/Canvas;)V", canvas);
      Thread.sleep(25);
    }
    vm.call(mr, "stop", "()V");
    vm.call(mr, "release", "()V");

    Object extractor = vm.construct("Landroid/media/MediaExtractor;");
    vm.call(extractor, "setDataSource", "(Ljava/lang/String;)V", outPath);
    int tracks = (int) vm.call(extractor, "getTrackCount", "()I");
    check(tracks == 2, "expected 2 tracks (video+audio), got " + tracks);
    boolean sawVideo = false, sawAudio = false;
    for (int i = 0; i < tracks; i++) {
      Object f = vm.call(extractor, "getTrackFormat", "(I)" + FORMAT, i);
      String mime = (String) vm.call(f, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "mime");
      if ("video/avc".equals(mime)) sawVideo = true;
      if ("audio/mp4a-latm".equals(mime)) sawAudio = true;
    }
    check(sawVideo && sawAudio, "expected both video/avc and audio/mp4a-latm");
    vm.call(extractor, "release", "()V");
  }

  private static byte[] wavOf(int rate, int channels, short[] samples) {
    int dataLen = samples.length * 2;
    ByteBuffer b = ByteBuffer.allocate(44 + dataLen).order(ByteOrder.LITTLE_ENDIAN);
    b.put(new byte[]{'R', 'I', 'F', 'F'}).putInt(36 + dataLen).put(new byte[]{'W', 'A', 'V', 'E'});
    b.put(new byte[]{'f', 'm', 't', ' '}).putInt(16).putShort((short) 1).putShort((short) channels)
        .putInt(rate).putInt(rate * channels * 2).putShort((short) (channels * 2)).putShort((short) 16);
    b.put(new byte[]{'d', 'a', 't', 'a'}).putInt(dataLen);
    for (short s : samples) b.putShort(s);
    return b.array();
  }

  private static void microphoneAndAudioRecord(Vm vm) throws Exception {
    Object pm = vm.call(vm.framework.context.instance("Landroid/content/Context;"),
        "getPackageManager", "()Landroid/content/pm/PackageManager;");
    check((int) vm.call(pm, "hasSystemFeature", "(Ljava/lang/String;)Z", "android.hardware.microphone") != 0,
        "phone should report android.hardware.microphone");

    // Without RECORD_AUDIO, AudioRecord constructor leaves STATE_UNINITIALIZED (0) and startRecording() throws.
    int minBuf = (int) vm.callStatic(AUDIO_RECORD, "getMinBufferSize", "(III)I", 16000, 16, 2);
    check(minBuf > 0, "minBufferSize should be positive");
    Object unauth = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf);
    expect(0, vm.call(unauth, "getState", "()I"));
    fails(IllegalStateException.class, () -> vm.call(unauth, "startRecording", "()V"));
    vm.call(unauth, "release", "()V");

    // Grant RECORD_AUDIO and switch to synthetic source via mic command.
    var manifest = Apk.read(java.nio.file.Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    manifest.startTag("uses-permission", Map.of("android:name", "android.permission.RECORD_AUDIO"));
    manifest.endTag("uses-permission");
    vm.framework.manifest = manifest;
    vm.framework.context.permissions.setGranted(List.of("android.permission.RECORD_AUDIO"));
    expect("mic: synthetic", Microphone.of(vm).command("synthetic"));
    Object ar = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    expect(1, vm.call(ar, "getState", "()I"));
    vm.call(ar, "startRecording", "()V");
    expect(3, vm.call(ar, "getRecordingState", "()I"));
    short[] buf = new short[320];
    int n = (int) vm.call(ar, "read", "([SII)I", buf, 0, buf.length);
    check(n == buf.length, "expected full synthetic read, got " + n);
    boolean nonZero = false;
    for (short s : buf) if (s != 0) { nonZero = true; break; }
    check(nonZero, "synthetic mic must produce non-zero PCM");
    vm.call(ar, "stop", "()V");
    vm.call(ar, "release", "()V");

    // Switch to a WAV stream and verify constant amplitude comes back.
    short[] tone = new short[400];
    java.util.Arrays.fill(tone, (short) 4321);
    byte[] wav = wavOf(16000, 1, tone);
    expect(null, Microphone.of(vm).file("const.wav", new java.io.ByteArrayInputStream(wav)));
    Object ar2 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    vm.call(ar2, "startRecording", "()V");
    short[] buf2 = new short[160];
    expect(160, vm.call(ar2, "read", "([SII)I", buf2, 0, buf2.length));
    expect((short) 4321, buf2[10]);
    vm.call(ar2, "stop", "()V");
    vm.call(ar2, "release", "()V");

    // Switch off and verify silence.
    expect("mic: off", Microphone.of(vm).command("off"));
    Object ar3 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    vm.call(ar3, "startRecording", "()V");
    short[] buf3 = new short[160];
    expect(160, vm.call(ar3, "read", "([SII)I", buf3, 0, buf3.length));
    for (short s : buf3) expect((short) 0, s);
    vm.call(ar3, "stop", "()V");
    vm.call(ar3, "release", "()V");
  }

  private static void visualizer(Vm vm) {
    int[] range = (int[]) vm.callStatic(VISUALIZER, "getCaptureSizeRange", "()[I");
    expect(2, range.length);
    check(range[0] > 0 && range[1] >= range[0], "valid capture size range");
    check((int) vm.callStatic(VISUALIZER, "getMaxCaptureRate", "()I") > 0, "positive max rate");
    Object viz = vm.construct(VISUALIZER, "(I)V", 0);
    expect(0, vm.call(viz, "setCaptureSize", "(I)I", range[0]));
    expect(range[0], vm.call(viz, "getCaptureSize", "()I"));
    fails(IllegalArgumentException.class, () -> vm.call(viz, "setCaptureSize", "(I)I", range[0] - 1));
    expect(0, vm.call(viz, "setEnabled", "(Z)I", 1));
    byte[] wave = new byte[range[0]];
    expect(0, vm.call(viz, "getWaveForm", "([B)I", wave));
    vm.call(viz, "release", "()V");
  }

  private static void mediaPlayerAndSync(Vm vm) throws Exception {
    // WAV playback + PlaybackParams speed/pitch/pause.
    short[] samples = new short[16000];
    String wavPath = vm.storage.tempDir() + "/one-sec.wav";
    byte[] wav = wavOf(16000, 1, samples);
    try (var c = vm.storage.new Cursor(wavPath, true, false, true)) {
      c.write(0, wav, 0, wav.length);
    }
    Object mp = vm.construct(PLAYER);
    vm.call(mp, "setDataSource", "(Ljava/lang/String;)V", wavPath);
    vm.call(mp, "prepare", "()V");
    expect(1000, vm.call(mp, "getDuration", "()I"));
    Object pp = vm.construct("Landroid/media/PlaybackParams;");
    vm.call(pp, "setSpeed", "(F)Landroid/media/PlaybackParams;", Float.floatToRawIntBits(1.5f));
    vm.call(mp, "setPlaybackParams", "(Landroid/media/PlaybackParams;)V", pp);
    check((int) vm.call(mp, "isPlaying", "()Z") != 0, "non-zero setPlaybackParams starts prepared player");
    Object got = vm.call(mp, "getPlaybackParams", "()Landroid/media/PlaybackParams;");
    expect(1.5f, Float.intBitsToFloat((int) vm.call(got, "getSpeed", "()F")));
    vm.call(mp, "release", "()V");

    // MediaSync params round trip (supports 0.0f and 1.0f; other speeds rejected).
    Object sync = vm.construct(SYNC);
    Object sp = vm.construct("Landroid/media/PlaybackParams;");
    vm.call(sp, "setSpeed", "(F)Landroid/media/PlaybackParams;", Float.floatToRawIntBits(1.0f));
    vm.call(sync, "setPlaybackParams", "(Landroid/media/PlaybackParams;)V", sp);
    Object gotSync = vm.call(sync, "getPlaybackParams", "()Landroid/media/PlaybackParams;");
    expect(1.0f, Float.intBitsToFloat((int) vm.call(gotSync, "getSpeed", "()F")));
    Object badSp = vm.construct("Landroid/media/PlaybackParams;");
    vm.call(badSp, "setSpeed", "(F)Landroid/media/PlaybackParams;", Float.floatToRawIntBits(2.0f));
    fails(IllegalArgumentException.class, () -> vm.call(sync, "setPlaybackParams", "(Landroid/media/PlaybackParams;)V", badSp));
    vm.call(sync, "release", "()V");
  }

  private static void mediaStore(Vm vm) {
    Object ctx = vm.framework.context.instance("Landroid/content/Context;");
    Object resolver = vm.call(ctx, "getContentResolver", "()Landroid/content/ContentResolver;");
    Obj downloads = (Obj) vm.callStatic("Landroid/provider/MediaStore$Downloads;",
        "getContentUri", "(Ljava/lang/String;)Landroid/net/Uri;", "external_primary");
    long genBefore = (long) vm.callStatic("Landroid/provider/MediaStore;",
        "getGeneration", "(Landroid/content/Context;Ljava/lang/String;)J", ctx, "external_primary");
    Obj values = GuestValues.make(vm, Map.of(
        "_display_name", "hello.txt",
        "mime_type", "text/plain",
        "relative_path", "Download/UnitTest/"));
    Obj item = (Obj) vm.call(resolver, "insert", "(Landroid/net/Uri;Landroid/content/ContentValues;)Landroid/net/Uri;", downloads, values);
    check(item != null, "insert returned uri");
    Object out = vm.call(resolver, "openOutputStream", "(Landroid/net/Uri;)Ljava/io/OutputStream;", item);
    vm.call(out, "write", "([B)V", (Object) "hello world".getBytes(java.nio.charset.StandardCharsets.UTF_8));
    vm.call(out, "close", "()V");
    long genAfter = (long) vm.callStatic("Landroid/provider/MediaStore;",
        "getGeneration", "(Landroid/content/Context;Ljava/lang/String;)J", ctx, "external_primary");
    check(genAfter > genBefore, "generation advances after write");
    expect(1, vm.call(resolver, "delete", "(Landroid/net/Uri;Ljava/lang/String;[Ljava/lang/String;)I", item, null, null));
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "audio-media-parity");
    vm.networkAllowed = vm.network = false;
    persistentSurface(vm);
    mediaRecorder(vm);
    microphoneAndAudioRecord(vm);
    visualizer(vm);
    mediaPlayerAndSync(vm);
    mediaStore(vm);
    System.out.println("Audio/Media parity checks passed");
  }
}
