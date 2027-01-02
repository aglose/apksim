package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.video.ContainerReader;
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
    catch (RuntimeException e) { if (type.isInstance(e)) return; throw e; } // thrown by the engine's own code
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
    // FFmpeg can give a host the H.264 encoder alone.
    if (!MacCodecs.supported("video/avc", true) || !MacCodecs.supported("audio/mp4a-latm", true)) return;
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

    // A program's own sound, over the connection it gave `micwatch` on, instead of the source.
    Object ar4 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    feeding(vm, (program, lines) -> {
      expect("mic idle", lines.readLine());
      long began = System.nanoTime();
      vm.call(ar4, "startRecording", "()V");
      expect("mic recording", lines.readLine());
      program.println("pcm 16000 " + pcmOf((short) 1234, 16000));
      awaitProgram(vm); // heard from when it comes
      short[] sound = new short[framesSince(began, 16000) + 1600];
      expect(sound.length, vm.call(ar4, "read", "([SII)I", sound, 0, sound.length));
      expect((short) 1234, sound[sound.length - 1]);
      expect("mic: off, but hears what a program sends (micwatch)", Microphone.of(vm).command(""));
      vm.call(ar4, "stop", "()V");
      expect("mic idle", lines.readLine());
    });
    vm.call(ar4, "release", "()V");

    // A source that comes while the program is behind goes on under what is awaited.
    Object ar5 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    short[] steps = new short[32000]; // 2 s, each sample its own number
    for (int i = 0; i < steps.length; i++) steps[i] = (short) (i + 1);
    long beforeFeed = System.nanoTime();
    feeding(vm, (program, lines) -> {
      vm.call(ar5, "startRecording", "()V");
      program.println("pcm 16000 " + pcmOf((short) 0, 1600)); // 100 ms
      Thread.sleep(300);
      expect(null, Microphone.of(vm).file("steps.wav", new java.io.ByteArrayInputStream(wavOf(16000, 1, steps))));
      Thread.sleep(100);
    });
    // Read through the disconnect plus 100 ms. On a busy runner the program can still own the first 500 ms.
    long elapsedMs = (System.nanoTime() - beforeFeed) / 1_000_000;
    short[] after = new short[Math.toIntExact((elapsedMs + 100) * 16)];
    expect(after.length, vm.call(ar5, "read", "([SII)I", after, 0, after.length));
    int first = 1600; // before it, what the last program sent ahead may still be heard
    while (first < after.length && after[first] == 0) first++;
    check(first < after.length && after[first] > 1000, "the file began when the program ended, at frame " + first);
    check(first - after[first] >= 4700, "the file is taken for older than it is: at frame " + first + " its sample " + after[first]);
    vm.call(ar5, "stop", "()V");
    vm.call(ar5, "release", "()V");
    Microphone.of(vm).command("off");

    Object ar7 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    feeding(vm, (program, lines) -> {
      expect("mic idle", lines.readLine());
      long began = System.nanoTime();
      vm.call(ar7, "startRecording", "()V");
      expect("mic recording", lines.readLine());
      // Every third sample at 48 kHz, each in a piece of its own: the mean of three at 16 kHz.
      program.print(("pcm 48000 " + pcmOf((short) 0, 1) + "\n").repeat(2).concat("pcm 48000 " + pcmOf((short) 9000, 1) + "\n").repeat(1600));
      program.flush();
      awaitProgram(vm);
      short[] sound = new short[framesSince(began, 16000) + 1600];
      expect(sound.length, vm.call(ar7, "read", "([SII)I", sound, 0, sound.length));
      int at = 0;
      while (at < sound.length - 1000 && sound[at] == 0) at++;
      for (int i = at + 2; i < at + 1000; i++) check(Math.abs(sound[i] - 3000) <= 1, "one-sample pieces: " + sound[i] + " at " + i);
      vm.call(ar7, "stop", "()V");
      expect("mic idle", lines.readLine());

      // The silence of a program that is behind, but still there, is in a recording that is over.
      vm.call(ar7, "startRecording", "()V");
      program.println("pcm 16000 " + pcmOf((short) 1234, 1600)); // 100 ms
      Thread.sleep(300);
      vm.call(ar7, "stop", "()V");
      int got = (int) vm.call(ar7, "read", "([SII)I", new short[16000], 0, 16000);
      check(got >= 4700, "a stopped recording of 300 ms has " + got + " frames");
    });
    vm.call(ar7, "release", "()V");

    // What lies more than 10 s ahead is dropped, of one piece and of one that begins within them. Also when it ends at once.
    String ofTwelve = "pcm 8000 " + pcmOf((short) 1234, 96000), ofEight = "pcm 8000 " + pcmOf((short) 1234, 64000);
    for (var sent : List.of(List.of(ofTwelve, "end"), List.of(ofEight, ofEight, "end"))) {
      var feed = new dev.apksim.MicFeed();
      var lines = sent.iterator();
      long from = System.nanoTime();
      feed.serve(() -> lines.hasNext() ? lines.next() : null, new java.io.PrintWriter(java.io.Writer.nullWriter()));
      long late = (System.nanoTime() - from) / 1_000_000 + 1;
      short[] heard = {7};
      feed.over(heard, 1, from, 9_900 * 8, 8000);
      expect((short) 1234, heard[0]);
      heard[0] = 7;
      feed.over(heard, 1, from, (10_000 + late) * 8, 8000);
      expect((short) 7, heard[0]);
    }

    // Of a piece that another program cuts short, only what was heard is kept.
    var taken = new dev.apksim.MicFeed();
    for (String piece : List.of(ofEight, "pcm 8000 " + pcmOf((short) 1, 1))) {
      var lines = List.of(piece).iterator();
      taken.serve(() -> lines.hasNext() ? lines.next() : null, new java.io.PrintWriter(java.io.Writer.nullWriter()));
    }
    var pieces = dev.apksim.MicFeed.class.getDeclaredField("pieces");
    pieces.setAccessible(true);
    long kept = 0;
    for (Object piece : (List<?>) pieces.get(taken)) {
      var samples = piece.getClass().getDeclaredField("samples");
      samples.setAccessible(true);
      kept += ((short[]) samples.get(piece)).length;
    }
    check(kept < 32000, "a takeover keeps " + kept + " samples of 8 s at 8 kHz");

    // The rate changes within one sample of a recorder at 8 kHz: it is the mean over their time, here a sixth of 9000.
    Object ar8 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 8000, 16, 2, minBuf * 2);
    feeding(vm, (program, lines) -> {
      expect("mic idle", lines.readLine());
      long began = System.nanoTime();
      vm.call(ar8, "startRecording", "()V");
      expect("mic recording", lines.readLine());
      String fast = java.util.Base64.getEncoder().encodeToString(ByteBuffer.allocate(6).order(ByteOrder.LITTLE_ENDIAN).putShort(4, (short) 9000).array());
      String slow = "pcm 16000 " + pcmOf((short) 0, 1) + "\n", both = (slow + "pcm 48000 " + fast + "\n").repeat(600);
      program.print(both + slow + both); // the one between moves the recorder's samples by half of one, from one piece to the other
      program.flush();
      awaitProgram(vm);
      short[] sound = new short[framesSince(began, 8000) + 1200];
      expect(sound.length, vm.call(ar8, "read", "([SII)I", sound, 0, sound.length));
      int at = 0;
      while (at < sound.length - 1190 && sound[at] == 0) at++;
      for (int i = at + 2; i < at + 1190; i++) if (i < at + 590 || i > at + 610) check(Math.abs(sound[i] - 1500) <= 1, "pieces of two rates: " + sound[i] + " at " + i);
      vm.call(ar8, "stop", "()V");
    });
    vm.call(ar8, "release", "()V");

    // Two switches before the app reads as far as the first.
    Object ar6 = vm.construct(AUDIO_RECORD, "(IIIII)V", 1, 16000, 16, 2, minBuf * 2);
    long beforeStart = System.nanoTime();
    vm.call(ar6, "startRecording", "()V");
    Thread.sleep(150);
    Microphone.of(vm).command("synthetic");
    short[] some = new short[1600];
    expect(1600, vm.call(ar6, "read", "([SII)I", some, 0, some.length));
    for (short s : some) expect((short) 0, s);
    Thread.sleep(150);
    Microphone.of(vm).command("off");
    int off = framesSince(beforeStart, 16000); // the latest frame it can be at
    Thread.sleep(50);
    int heard = 0, last = -1;
    short[] rest = new short[off]; // up to 100 ms after it, as some was read
    expect(rest.length, vm.call(ar6, "read", "([SII)I", rest, 0, rest.length));
    for (int i = 0; i < rest.length; i++) if (rest[i] != 0) { heard++; last = i; }
    last += some.length;
    check(heard >= 2000 && last <= off, "between two switches: " + heard + " frames heard, the last at " + last + ", off by " + off);
    vm.call(ar6, "stop", "()V");
    // Stopped and kept, it does not hold on to what the microphone hears later.
    laterFileGoes(vm, "a stopped AudioRecord");
    vm.call(ar6, "release", "()V");
  }

  /** Switches to a WAV file and away from it, which [who] never hears and must not keep. */
  private static void laterFileGoes(Vm vm, String who) throws Exception {
    expect(null, Microphone.of(vm).file("later.wav", new java.io.ByteArrayInputStream(wavOf(16000, 1, new short[1600]))));
    var field = Microphone.class.getDeclaredField("source");
    field.setAccessible(true);
    Object source = field.get(Microphone.of(vm));
    var input = source.getClass().getDeclaredField("input");
    input.setAccessible(true);
    var later = new java.lang.ref.WeakReference<>(input.get(source));
    source = null;
    Microphone.of(vm).command("off");
    for (int i = 0; i < 50 && later.get() != null; i++) { System.gc(); Thread.sleep(20); }
    check(later.get() == null, who + " keeps a later WAV file");
  }

  private interface Program { void run(java.io.PrintWriter out, java.io.BufferedReader in) throws Exception; }

  private static String pcmOf(short value, int count) {
    ByteBuffer b = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN);
    for (int i = 0; i < count; i++) b.putShort(value);
    return java.util.Base64.getEncoder().encodeToString(b.array());
  }

  /** Runs [program] with a real `micwatch` connection, whose end ends its sound. */
  private static void feeding(Vm vm, Program program) throws Exception {
    try (var server = new java.net.ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress());
         var client = new java.net.Socket(server.getInetAddress(), server.getLocalPort());
         var socket = server.accept()) {
      client.setSoTimeout(5000);
      Thread served = new Thread(() -> {
        try {
          Microphone.of(vm).serve(socket, new java.io.InputStreamReader(socket.getInputStream()),
              new java.io.PrintWriter(socket.getOutputStream(), true));
        } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
      }, "apksim-test-micwatch");
      served.start();
      var lines = new java.io.BufferedReader(new java.io.InputStreamReader(client.getInputStream()));
      expect("ok micwatch", lines.readLine());
      program.run(new java.io.PrintWriter(client.getOutputStream(), true), lines);
      client.shutdownOutput();
      served.join(3000);
      check(!served.isAlive(), "micwatch outlived its connection");
    }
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

  private static void expectSound(Vm vm, Runnable play) throws Exception { expectSound(vm, 2, play); }

  private static void expectSound(Vm vm, int seconds, Runnable play) throws Exception {
    var audible = new java.util.concurrent.CountDownLatch(1);
    AudioMixer.of(vm).tap = pcm -> {
      for (short sample : pcm) if (Math.abs((int) sample) > 500) { audible.countDown(); break; }
    };
    try {
      play.run();
      check(audible.await(seconds, java.util.concurrent.TimeUnit.SECONDS), "no non-silent stereo PCM within " + seconds + " s");
    } finally { AudioMixer.of(vm).tap = null; }
  }

  private static void longWrite(Vm vm) throws Exception {
    short[] ramp = new short[57600];
    for (int i = 0; i < ramp.length; i++) ramp[i] = (short) (i - 28800);
    Object track = vm.construct(Sound.TRACK, "(IIIIII)V", 3, 48000, 4, 2, 9600, 1);
    // A real connection, including disconnect while the guest is idle.
    try (var server = new java.net.ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress());
         var client = new java.net.Socket(server.getInetAddress(), server.getLocalPort());
         var socket = server.accept()) {
      client.setSoTimeout(5000);
      var watcher = new java.util.concurrent.FutureTask<Void>(() -> {
        dev.apksim.video.AudioTap.serve(new String[] {"audiowatch"}, new java.io.BufferedReader(new java.io.InputStreamReader(socket.getInputStream())),
            new java.io.PrintWriter(socket.getOutputStream(), true));
        return null;
      });
      new Thread(watcher, "apksim-test-audiowatch").start();
      var lines = new java.io.BufferedReader(new java.io.InputStreamReader(client.getInputStream()));
      expect("ok audiowatch", lines.readLine());
      vm.call(track, "play", "()V");
      var write = new java.util.concurrent.FutureTask<Object>(() -> vm.call(track, "write", "([SII)I", ramp, 0, ramp.length));
      new Thread(write, "apksim-test-long-write").start();
      int heard = 0;
      String id = null;
      while (heard < ramp.length) {
        String[] fields = lines.readLine().split(" ");
        if (heard == 0) {
          check(!write.isDone(), "the first audio arrived only after the blocking write");
          id = fields[2];
        }
        expect("u", fields[0]);
        expect(id, fields[2]);
        expect("48000", fields[3]);
        expect("1", fields[4]);
        ByteBuffer pcm = ByteBuffer.wrap(java.util.Base64.getDecoder().decode(fields[5])).order(ByteOrder.LITTLE_ENDIAN);
        check(pcm.remaining() > 0 && pcm.remaining() <= 1920, "expected at most 20 ms");
        while (pcm.hasRemaining()) expect(ramp[heard++], pcm.getShort());
      }
      expect(ramp.length, write.get(3, java.util.concurrent.TimeUnit.SECONDS));
      client.shutdownOutput();
      watcher.get(3, java.util.concurrent.TimeUnit.SECONDS);
      check(!dev.apksim.video.AudioTap.wanted(), "leaked audio listener");
    } finally { vm.call(track, "release", "()V"); }
  }

  private static void syncLock(Vm vm) throws Exception {
    Object sync = vm.construct(SYNC);
    Object track = vm.construct(Sound.TRACK, "(IIIIII)V", 3, 48000, 4, 2, 9600, 1);
    Object lock = vm.get(new FieldRef(SYNC, "Ljava/lang/Object;", "lock"), sync);
    var worker = new FieldRef(SYNC, "Ljava/lang/Thread;", "audioThread");
    var caller = new java.util.concurrent.FutureTask<Object>(() -> vm.call(sync, "setAudioTrack", "(" + Sound.TRACK + ")V", track));
    Thread thread = new Thread(caller, "apksim-test-sync-lock");
    vm.monitors.enter(lock);
    try {
      thread.start();
      long deadline = System.nanoTime() + 5_000_000_000L;
      while (!((Obj) lock).monitor.hasQueuedThread(thread)) {
        check(System.nanoTime() < deadline, "setAudioTrack never reached the guest lock");
        Thread.sleep(1);
      }
      expect(null, vm.get(worker, sync));
    } finally { vm.monitors.exit(lock); }
    caller.get(5, java.util.concurrent.TimeUnit.SECONDS);
    Object audioThread = vm.get(worker, sync);
    check(audioThread != null, "no MediaSync worker");
    vm.call(sync, "setAudioTrack", "(" + Sound.TRACK + ")V", track);
    expect(audioThread, vm.get(worker, sync));
    vm.call(sync, "release", "()V");
    vm.call(track, "release", "()V");
  }

  private static void overdueEvent(Vm vm, String path) {
    var clock = vm.framework.clock;
    long[] now = {clock.getAsLong()};
    vm.framework.clock = () -> now[0];
    Object player = vm.construct(PLAYER);
    try {
      var events = new java.util.ArrayList<String>();
      for (String name : List.of("SeekComplete", "Completion")) {
        String type = "Landroid/media/MediaPlayer$On" + name + "Listener;";
        Obj listener = new Obj(type);
        listener.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("on" + name + "("); }
          public Object call(Vm guest, String key, Object[] words) { events.add(name); return null; }
        };
        vm.call(player, "setOn" + name + "Listener", "(" + type + ")V", listener);
      }
      vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
      vm.call(player, "prepare", "()V");
      vm.call(player, "seekTo", "(I)V", 100);
      now[0] += 200; // Leave the seek notification overdue while start schedules completion.
      vm.call(player, "start", "()V");
      now[0] += 1200;
      while (vm.framework.loopers.dispatch(now[0])) {}
      expect(List.of("SeekComplete", "Completion"), events);
    } finally {
      vm.call(player, "release", "()V");
      vm.framework.clock = clock;
    }
  }

  private static void playback(Vm vm) throws Exception {
    short[] tone = new short[2400];
    for (int i = 0; i < tone.length; i++) tone[i] = Microphone.synthetic(i);
    Object track = vm.construct("Landroid/media/AudioTrack;", "(IIIIII)V", 3, 48000, 4, 2, 4800, 1);
    expectSound(vm, () -> {
      expect(tone.length, vm.call(track, "write", "([SII)I", tone, 0, tone.length));
      vm.call(track, "play", "()V");
    });
    vm.call(track, "release", "()V");

    String path = vm.storage.tempDir() + "/short.wav";
    byte[] wav = wavOf(48000, 1, tone);
    try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, wav, 0, wav.length); }
    Object builder = vm.construct("Landroid/media/SoundPool$Builder;");
    Object pool = vm.call(builder, "build", "()Landroid/media/SoundPool;");
    String listener = "Landroid/media/SoundPool$OnLoadCompleteListener;";
    Obj callback = new Obj(listener);
    int[] loaded = new int[2];
    callback.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onLoadComplete("); }
      public Object call(Vm ignored, String key, Object[] words) {
        expect(pool, words[1]);
        loaded[0] = (int) words[2];
        loaded[1] = (int) words[3];
        return null;
      }
    };
    vm.call(pool, "setOnLoadCompleteListener", "(" + listener + ")V", callback);
    int id = (int) vm.call(pool, "load", "(Ljava/lang/String;I)I", path, 1);
    check(id > 0, "sample ID");
    expect(0, loaded[0]);
    while (vm.framework.loopers.dispatch(vm.framework.clock.getAsLong())) {}
    expect(id, loaded[0]);
    expect(0, loaded[1]);
    int one = Float.floatToIntBits(1);
    int[] stream = new int[1];
    expectSound(vm, () -> {
      stream[0] = (int) vm.call(pool, "play", "(IFFIIF)I", id, one, one, 2, -1, one);
      check(stream[0] > 0, "stream ID");
    });
    expect(0, vm.call(pool, "play", "(IFFIIF)I", id, one, one, 1, 0, one));
    vm.call(pool, "pause", "(I)V", stream[0]);
    vm.call(pool, "setVolume", "(IFF)V", stream[0], one, 0);
    vm.call(pool, "setRate", "(IF)V", stream[0], Float.floatToIntBits(.5f));
    vm.call(pool, "setLoop", "(II)V", stream[0], 1);
    expectSound(vm, () -> vm.call(pool, "resume", "(I)V", stream[0]));
    vm.call(pool, "stop", "(I)V", stream[0]);
    expect(1, vm.call(pool, "unload", "(I)Z", id));
    expect(0, vm.call(pool, "play", "(IFFIIF)I", id, one, one, 1, 0, one));
    vm.call(pool, "release", "()V");
  }

  // Explicit APK mode exercises Android's own descriptors, including an uncompressed raw resource.
  private static void decodedPool(java.nio.file.Path apk) throws Exception {
    for (String mime : List.of("audio/mp4a-latm", "audio/mpeg", "audio/opus"))
      check(MacCodecs.supported(mime, false), "missing decoder " + mime);
    check(MacCodecs.supported("audio/mp4a-latm", true), "missing microphone encoder");
    Vm vm = new Vm(List.of(), "dev.apksim.composeapp");
    vm.resources.configure(apk, "en-US");
    Object context = vm.framework.context.instance("Landroid/content/Context;");
    Object assets = vm.call(context, "getAssets", "()Landroid/content/res/AssetManager;");
    Object pool = vm.construct("Landroid/media/SoundPool;", "(III)V", 2, 3, 0);
    int one = Float.floatToIntBits(1);
    for (String name : List.of("mp3.mp3", "aac-lc.adts", "aac-lc.m4a", "opus.ogg", "clip")) {
      int id;
      if (name.equals("clip")) {
        int resource = vm.resources.identifier(name, "raw", null);
        check(resource != 0, "raw resource missing");
        id = (int) vm.call(pool, "load", "(Landroid/content/Context;II)I", context, resource, 1);
      } else if (name.endsWith(".adts")) {
        // The APK compresses this asset. Like an app, extract it before loading by path.
        String path = vm.storage.tempDir() + "/" + name;
        try (var zip = new java.util.zip.ZipFile(apk.toFile());
             var in = zip.getInputStream(zip.getEntry("assets/media/" + name));
             var file = vm.storage.new Cursor(path, true, false, true)) {
          byte[] data = in.readAllBytes();
          file.write(0, data, 0, data.length);
        }
        id = (int) vm.call(pool, "load", "(Ljava/lang/String;I)I", path, 1);
      } else {
        String descriptor = "Landroid/content/res/AssetFileDescriptor;";
        Object fd = vm.call(assets, "openFd", "(Ljava/lang/String;)" + descriptor, "media/" + name);
        try { id = (int) vm.call(pool, "load", "(" + descriptor + "I)I", fd, 1); }
        finally { vm.call(fd, "close", "()V"); }
      }
      int[] stream = new int[1];
      expectSound(vm, () -> {
        stream[0] = (int) vm.call(pool, "play", "(IFFIIF)I", id, one, one, 1, 0, one);
        check(stream[0] > 0, "unplayable sample " + name);
      });
      vm.call(pool, "stop", "(I)V", stream[0]);
      expect(1, vm.call(pool, "unload", "(I)Z", id));
      System.out.println("SoundPool played " + name);
    }
    vm.call(pool, "release", "()V");
  }

  /** FLAC is raw PCM to an app, as Android's own extractor has it. The file has the MD5 of its samples. */
  private static void flac(Vm vm) throws Exception {
    byte[] file = java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/files/stereo.flac"));
    var reader = new ContainerReader(input(file));
    expect("audio/raw", reader.format(0).get("mime"));
    expect(2, reader.format(0).get("pcm-encoding"));
    expect("audio/flac", reader.metadata(12));
    expect("600", reader.metadata(9));
    reader.select(0, true);
    var all = new java.io.ByteArrayOutputStream();
    do {
      byte[] b = new byte[(int) reader.size()];
      reader.read(ByteBuffer.wrap(b), 0);
      all.write(b);
    } while (reader.advance());
    byte[] pcm = all.toByteArray();
    check(java.util.Arrays.equals(java.security.MessageDigest.getInstance("MD5").digest(pcm), java.util.Arrays.copyOfRange(file, 26, 42)), "FLAC samples");
    for (int ms : new int[] {400, 90, 550}) {
      reader.seek(ms * 1000L, 0);
      byte[] b = new byte[(int) reader.size()];
      reader.read(ByteBuffer.wrap(b), 0);
      int from = (int) Math.round(reader.time() * 44100 / 1e6) * 4;
      check(reader.time() <= ms * 1000L && reader.time() > ms * 1000L - 24_000, "FLAC seek to " + ms + ": " + reader.time());
      check(java.util.Arrays.equals(b, java.util.Arrays.copyOfRange(pcm, from, from + b.length)), "FLAC after a seek to " + ms);
    }
    expect(pcm.length / 2, decoded(vm, file));
    expect(66150, decoded(vm, java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/res/raw/flac.flac"))));
    expect(pcm.length / 2, decoded(vm, java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/files/flac.mp4"))));
    byte[] high = java.nio.file.Files.readAllBytes(java.nio.file.Path.of("testapks/sound-fixture/files/high.mp4")); // 96 kHz, which only the FLAC header says
    expect(96000, new ContainerReader(input(high)).format(0).get("sample-rate"));
    check(decoded(vm, high) > 0, "FLAC of 96 kHz in an MP4");
    byte[] cut = java.util.Arrays.copyOf(file, file.length / 2);
    var lost = new int[1];
    reader = new ContainerReader(new ContainerReader.Input() {
      public long length() { return cut.length; }
      public int read(long pos, byte[] b, int off, int len) throws java.io.IOException {
        lost[0]++;
        return input(cut).read(pos, b, off, len);
      }
    });
    reader.select(0, true);
    int reads = 0, chunks = 0;
    do {
      byte[] b = new byte[(int) reader.size()];
      expect(b.length, reader.read(ByteBuffer.wrap(b), 0));
      if (++chunks == 4) reads = lost[0]; // the file ends in the third or fourth
    } while (reader.advance());
    check(chunks == 6 && lost[0] == reads, "a shortened FLAC is searched again for each piece of its silence");
    byte[] boast = java.util.Arrays.copyOf(file, 4096);
    boast[21] |= 1; // 2^32 samples in 4 KB
    try {
      new ContainerReader(input(boast));
      throw new AssertionError("a length that the file has no room for is believed");
    } catch (java.io.IOException expected) {
      // not a file it reads
    }
    System.out.println("FLAC: the samples that were put in");
  }

  /** What a WebM's blocks leave out is not heard, and Opus of several streams is not played. */
  private static void opusBlocks(Vm vm) throws Exception {
    var files = java.nio.file.Path.of("testapks/sound-fixture");
    byte[] webm = java.nio.file.Files.readAllBytes(files.resolve("res/raw/webm.webm"));
    var source = new ContainerReader(input(webm));
    byte[] head = ((ByteBuffer) source.format(0).get("csd-0")).array();
    int lead = (head[10] & 255) | (head[11] & 255) << 8;
    source.select(0, true);
    byte[][] packets = new byte[22][];
    for (int i = 0; i < packets.length; i++, source.advance()) {
      packets[i] = new byte[(int) source.size()];
      source.read(ByteBuffer.wrap(packets[i]), 0);
    }
    byte[] cut = opusWebm(head, packets[20], packets[21]);
    var reader = new ContainerReader(input(cut));
    reader.select(0, true);
    expect(480, reader.trim());
    reader.advance();
    expect(0, reader.trim());
    byte[] one = java.util.Arrays.copyOf(head, 22), two = one.clone();
    one[18] = one[19] = two[18] = 1;  // a mapping of another family: of one stream, and of two
    two[19] = 2;
    byte[] mp4 = java.nio.file.Files.readAllBytes(files.resolve("files/opus.mp4")), mapped = mp4.clone();
    int box = new String(mp4, java.nio.charset.StandardCharsets.ISO_8859_1).indexOf("dOps") + 4;
    mapped[box + 10] = 1;
    expect(false, new ContainerReader(input(mp4)).severalStreams(0));
    expect(true, new ContainerReader(input(mapped)).severalStreams(0));
    if (!MacCodecs.supported("audio/opus", false)) {
      System.out.println("skip Opus blocks: no decoder");
      return;
    }
    expect(144_000, decoded(vm, webm));  // 3 s: its last block leaves some out too
    expect(480 + 960 - lead, decoded(vm, cut));
    expect(480 + 960 - lead, decoded(vm, opusWebm(one, packets[20], packets[21])));
    expect(0, decoded(vm, opusWebm(two, packets[20], packets[21])));
    check(decoded(vm, mp4) > 0, "Opus in an MP4");
    expect(0, decoded(vm, mapped));
    fails(IllegalArgumentException.class, () -> opus(head[9], two));
    opus(head[9], one).close();
    opus(head[9], head).close();
    // 2.5 ms of silence first, which the Mac's converter keeps to itself, and then an ordinary packet.
    MacCodecs decoder = opus(head[9], null);
    decoder.queue(new byte[] {(byte) (head[9] == 2 ? 0xe4 : 0xe0), (byte) 0xff, (byte) 0xfe}, 0, 0);
    decoder.queue(packets[20], 2500, 0);
    int bytes = 0;
    for (MacCodecs.Packet p; (p = decoder.poll()) != null;) bytes += p.bytes().length;
    decoder.close();
    expect((120 + 960) * 2 * head[9], bytes);
    System.out.println("Opus blocks: what they leave out, and several streams");
  }

  private static MacCodecs opus(int channels, byte[] header) {
    return MacCodecs.open("audio/opus", false, 0, 0, 0, 0, 0, 0, 0, 48000, channels, false, header, null, 0, false);
  }

  /** The samples that SoundPool has of a file, 0 when it does not load. */
  private static int decoded(Vm vm, byte[] data) throws Exception {
    String path = vm.storage.tempDir() + "/blocks";
    try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, data, 0, data.length); }
    return clip(vm, path).length;
  }

  private static short[] clip(Vm vm, String path) {
    Object extractor = vm.construct("Landroid/media/MediaExtractor;");
    vm.call(extractor, "setDataSource", "(Ljava/lang/String;)V", path);
    Obj output = (Obj) vm.construct("Landroid/media/AudioOutput;");
    int loaded = (int) vm.call(output, "load", "(Landroid/media/MediaExtractor;)Z", extractor);
    vm.call(extractor, "release", "()V");
    return loaded == 0 ? new short[0] : ((AudioMixer.Voice) output.data).clip;
  }

  /** A WAV's samples are of 16 bits to MediaCodec, whatever the file's are, as on a device: code, bits, encoding, extensible. */
  private static void wavEncodings(Vm vm) throws Exception {
    for (int[] k : new int[][] {{1, 8, 2, 0}, {1, 16, 2, 0}, {1, 24, 2, 0}, {1, 32, 2, 0}, {3, 32, 2, 0}, {3, 32, 2, 1}, {1, 24, 2, 1}, {6, 8, 0, 0}}) {
      String what = java.util.Arrays.toString(k);
      int fmt = k[3] == 0 ? 16 : 40, frame = Math.max(1, k[1] / 8), n = 960 * frame;
      ByteBuffer b = ByteBuffer.allocate(28 + fmt + n).order(ByteOrder.LITTLE_ENDIAN);
      b.put("RIFF".getBytes()).putInt(20 + fmt + n).put("WAVEfmt ".getBytes()).putInt(fmt).putShort((short) (k[3] == 0 ? k[0] : 0xfffe))
          .putShort((short) 1).putInt(48000).putInt(48000 * frame).putShort((short) frame).putShort((short) k[1]);
      if (k[3] != 0) b.putShort((short) 22).putShort((short) k[1]).putInt(4).putShort((short) k[0]).put(new byte[14]);
      b.put("data".getBytes()).putInt(n);
      String path = vm.storage.tempDir() + "/kinds.wav";
      try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, b.array(), 0, b.capacity()); }
      Object extractor = vm.construct("Landroid/media/MediaExtractor;");
      vm.call(extractor, "setDataSource", "(Ljava/lang/String;)V", path);
      Object format = vm.call(extractor, "getTrackFormat", "(I)Landroid/media/MediaFormat;", 0);
      Object mime = vm.call(format, "getString", "(Ljava/lang/String;)Ljava/lang/String;", "mime");
      if (k[2] == 0) {
        check(!"audio/raw".equals(mime), what + " is called PCM");
      } else {
        expect("audio/raw", mime);
        Object codec = vm.callStatic("Landroid/media/MediaCodec;", "createDecoderByType", "(Ljava/lang/String;)Landroid/media/MediaCodec;", mime);
        vm.call(codec, "configure", "(Landroid/media/MediaFormat;Landroid/view/Surface;Landroid/media/MediaCrypto;I)V", format, null, null, 0);
        Object out = vm.call(codec, "getOutputFormat", "()Landroid/media/MediaFormat;");
        int encoding = (int) vm.call(out, "getInteger", "(Ljava/lang/String;)I", "pcm-encoding");
        check(encoding == k[2], what + " comes out as " + encoding);
        vm.call(codec, "release", "()V");
      }
      vm.call(extractor, "release", "()V");
    }
    System.out.println("WAV: 8, 16, 24 and 32 bits and floats are PCM of 16 bits, and A-law is not PCM");
  }

  private static ContainerReader.Input input(byte[] data) {
    return new ContainerReader.Input() {
      @Override public long length() { return data.length; }
      @Override public int read(long at, byte[] out, int offset, int n) {
        n = (int) Math.min(n, data.length - at);
        if (n > 0) System.arraycopy(data, (int) at, out, offset, n);
        return Math.max(-1, n);
      }
    };
  }

  /** Two blocks of 20 ms, the first of which leaves out its last 10. */
  private static byte[] opusWebm(byte[] head, byte[] first, byte[] second) {
    byte[] entry = element(0xae, element(0xd7, new byte[] {1}), element(0x86, "A_OPUS".getBytes()), element(0x63a2, head),
        element(0xe1, element(0xb5, ByteBuffer.allocate(8).putDouble(48000).array()), element(0x9f, new byte[] {1})));
    byte[] cluster = element(0x1f43b675, element(0xe7, new byte[] {0}),
        element(0xa0, element(0xa1, new byte[] {(byte) 0x81, 0, 0, 0}, first), element(0x75a2, ByteBuffer.allocate(4).putInt(10_000_000).array())),
        element(0xa3, new byte[] {(byte) 0x81, 0, 10, (byte) 0x80}, second));
    var file = new ByteArrayOutputStream();
    file.writeBytes(element(0x1a45dfa3, element(0x4282, "webm".getBytes())));
    file.writeBytes(element(0x18538067, element(0x1654ae6b, entry), cluster));
    return file.toByteArray();
  }

  private static byte[] element(int id, byte[]... parts) {
    var out = new ByteArrayOutputStream();
    int size = 0;
    for (byte[] part : parts) size += part.length;
    for (int shift = 24; shift >= 0; shift -= 8) if (id >>> shift != 0) out.write(id >>> shift);
    out.writeBytes(ByteBuffer.allocate(4).putInt(size | 1 << 28).array());
    for (byte[] part : parts) out.writeBytes(part);
    return out.toByteArray();
  }

  /** Hold the guest looper beyond the end of a clip. The mixer continues on its own thread. */
  private static void stalledPlayer(Vm vm, String path, int minimumFrames, int stallMs) throws Exception {
    Object player = vm.construct(PLAYER);
    var frames = new java.util.concurrent.atomic.AtomicInteger();
    var peak = new java.util.concurrent.atomic.AtomicInteger();
    var mismatch = new java.util.concurrent.atomic.AtomicInteger(-1);
    var gaps = new java.util.concurrent.atomic.AtomicInteger();
    AudioMixer.of(vm).tap = pcm -> {
      int max = 0, heard = pcm.length / 2;
      for (short s : pcm) max = Math.max(max, Math.abs((int) s));
      peak.accumulateAndGet(max, Math::max);
      if (path.endsWith(".wav")) {
        // Where the read-ahead runs out within a block, the rest of it is silent, and the next one goes on from there.
        int last = pcm.length;
        while (last > 0 && pcm[last - 1] == 0) last--;
        for (int i = 0; i < pcm.length; i++) {
          int frame = frames.get() + i / 2;
          if (pcm[i] == Microphone.synthetic(frame)) continue;
          if (i >= last && i % 2 == 0) {
            heard = i / 2;
            gaps.incrementAndGet();
          } else {
            mismatch.compareAndSet(-1, frame);
          }
          break;
        }
      }
      frames.addAndGet(heard);
    };
    try {
      vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
      vm.call(player, "prepare", "()V");
      vm.call(player, "start", "()V");
      Thread.sleep(stallMs);
      long deadline = System.nanoTime() + 5_000_000_000L;
      while ((int) vm.call(player, "isPlaying", "()Z") != 0) {
        check(System.nanoTime() < deadline, "stalled player never completed");
        while (vm.framework.loopers.dispatch(vm.framework.clock.getAsLong())) {}
        Thread.sleep(5);
      }
      System.out.println("stalled playback " + path + " mixed frames=" + frames + " peak=" + peak);
      check(frames.get() >= minimumFrames && peak.get() > 500, "lost buffered audio after delayed callback");
      check(mismatch.get() == -1, "WAV sample out of order at " + mismatch);
      check(gaps.get() <= 2, gaps + " gaps: one where the read-ahead ran out, and one after the end");
    } finally {
      vm.call(player, "release", "()V");
      AudioMixer.of(vm).tap = null;
    }
  }

  private static void delayedCallbacks(Vm vm) throws Exception {
    var media = java.nio.file.Path.of("testapks/composeapp/app/src/main/assets/media/aac-lc.m4a");
    String path = vm.storage.tempDir() + "/delayed.m4a";
    byte[] data = java.nio.file.Files.readAllBytes(media);
    try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, data, 0, data.length); }
    stalledPlayer(vm, path, 48000, 1300);
    // Longer than the read-ahead window. The late refill must retain its entire tail.
    short[] tone = new short[96000];
    for (int i = 0; i < tone.length; i++) tone[i] = Microphone.synthetic(i);
    data = wavOf(48000, 1, tone);
    path = vm.storage.tempDir() + "/delayed.wav";
    try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, data, 0, data.length); }
    stalledPlayer(vm, path, tone.length, 2100);
    lateMixer(vm, path);
    lateStart(vm);
  }

  /** A clip that begins while the mixer is behind has no sound in the blocks that the mixer makes up for. */
  private static void lateStart(Vm vm) throws Exception {
    Object[] players = new Object[2];
    for (int i = 0; i < 2; i++) {
      short[] pcm = new short[i == 0 ? 96000 : 24000];
      if (i == 1) for (int j = 0; j < pcm.length; j++) pcm[j] = Microphone.synthetic(j);
      byte[] data = wavOf(48000, 1, pcm);
      String path = vm.storage.tempDir() + "/start" + i + ".wav";
      try (var file = vm.storage.new Cursor(path, true, false, true)) { file.write(0, data, 0, data.length); }
      players[i] = vm.construct(PLAYER);
      vm.call(players[i], "setDataSource", "(Ljava/lang/String;)V", path);
      vm.call(players[i], "prepare", "()V");
    }
    int[] blocks = {0};
    var held = new java.util.concurrent.CountDownLatch(1);
    var release = new java.util.concurrent.CountDownLatch(1);
    var silent = new java.util.concurrent.atomic.AtomicInteger();
    var audible = new java.util.concurrent.atomic.AtomicInteger();
    // Counts blocks, not time: a busy machine wakes the mixer late, which changes when blocks arrive but not which
    // of them hold the clip.
    AudioMixer.of(vm).tap = pcm -> {
      boolean sound = false;
      for (short sample : pcm) if (sample != 0) { sound = true; break; }
      if (sound) audible.incrementAndGet();
      else if (blocks[0] >= 10 && audible.get() == 0) silent.incrementAndGet();
      if (++blocks[0] == 10) {
        held.countDown();
        try { release.await(5, java.util.concurrent.TimeUnit.SECONDS); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      }
    };
    try {
      vm.call(players[0], "start", "()V");
      check(held.await(5, java.util.concurrent.TimeUnit.SECONDS), "no silence was mixed");
      Thread.sleep(300);
      vm.call(players[1], "start", "()V");
      release.countDown();
      long deadline = System.nanoTime() + 5_000_000_000L;
      while (audible.get() < 50 && System.nanoTime() < deadline) Thread.sleep(10);
      Thread.sleep(100);
      System.out.println("a clip begun behind a late mixer: " + silent + " blocks before it, " + audible + " of it");
      // The mixer makes up time from before the start without the clip (300 ms headless, 90 ms when audible),
      // then mixes all 500 ms of it.
      check(silent.get() >= 5 && audible.get() >= 49 && audible.get() <= 51,
          "a clip begun behind a late mixer: " + silent + " blocks before it, " + audible + " of it");
    } finally {
      for (Object player : players) vm.call(player, "release", "()V");
      AudioMixer.of(vm).tap = null;
    }
  }

  /** A busy machine wakes the mixer's thread late again and again. The clip must still end on time. */
  private static void lateMixer(Vm vm, String path) throws Exception {
    Object player = vm.construct(PLAYER);
    int[] blocks = {0};
    AudioMixer.of(vm).tap = pcm -> {
      if (++blocks[0] % 20 == 0) java.util.concurrent.locks.LockSupport.parkNanos(150_000_000);
    };
    try {
      vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
      vm.call(player, "prepare", "()V");
      long start = System.nanoTime();
      vm.call(player, "start", "()V");
      while ((int) vm.call(player, "isPlaying", "()Z") != 0) {
        check(System.nanoTime() - start < 10_000_000_000L, "a player with a late mixer never completed");
        while (vm.framework.loopers.dispatch(vm.framework.clock.getAsLong())) {}
        Thread.sleep(5);
      }
      long took = (System.nanoTime() - start) / 1_000_000;
      System.out.println("2 s with a late mixer took " + took + " ms");
      check(took >= 1900 && took < 2800, "2 s with a late mixer took " + took + " ms");
    } finally {
      vm.call(player, "release", "()V");
      AudioMixer.of(vm).tap = null;
    }
  }

  private static void liveMic(Vm vm) throws Exception {
    if (!MacCodecs.supported("audio/mp4a-latm", true)) return;
    for (int source : new int[]{1, 5}) {
      if (source == 1) Microphone.of(vm).command("synthetic");
      else {
        short[] tone = new short[160000]; // 10 s: a recording hears it from its start, and it must go on after the first getMaxAmplitude
        for (int i = 0; i < tone.length; i++) tone[i] = (short) (9000 * Math.sin(i * .25));
        expect(null, Microphone.of(vm).file("tone.wav", new java.io.ByteArrayInputStream(wavOf(16000, 1, tone))));
      }
      recordAndPlay(vm, source);
    }
    // A program's own sound, over a source that is off.
    feeding(vm, (program, lines) -> {
      short[] tone = new short[16000];
      for (int i = 0; i < tone.length; i++) tone[i] = (short) (9000 * Math.sin(i * .25));
      ByteBuffer pcm = ByteBuffer.allocate(tone.length * 2).order(ByteOrder.LITTLE_ENDIAN);
      for (short sample : tone) pcm.putShort(sample);
      program.println("pcm 16000 " + java.util.Base64.getEncoder().encodeToString(pcm.array()));
      awaitProgram(vm);
      recordAndPlay(vm, 6); // VOICE_RECOGNITION
    });
    sourceWhileBehind(vm);
    clockSkips(vm);
    processDeath(vm, 1);
  }

  /** How many frames a recording has at the most that was started after [began]. */
  private static int framesSince(long began, int rate) {
    return Math.toIntExact((System.nanoTime() - began) * rate / 1_000_000_000);
  }

  private static void awaitProgram(Vm vm) throws Exception {
    long until = System.nanoTime() + 3_000_000_000L;
    while (!Microphone.of(vm).command("").contains("micwatch")) {
      check(System.nanoTime() < until, "the program's sound never came");
      Thread.sleep(1);
    }
  }

  private static void awaitProgramsEnd(Vm vm) throws Exception {
    long until = System.nanoTime() + 5_000_000_000L;
    while (Microphone.of(vm).command("").contains("micwatch")) { // what the last program sent ahead
      check(System.nanoTime() < until, "the last program's sound never ended");
      Thread.sleep(1);
    }
  }

  /** What a program sent stays where it was heard when Android's clock then skips ahead: at the start, not before the end. */
  private static void clockSkips(Vm vm) throws Exception {
    String path = vm.storage.tempDir() + "/skips.mp4";
    Object recorder = vm.construct(RECORDER);
    vm.call(recorder, "setAudioSource", "(I)V", 1);
    vm.call(recorder, "setOutputFormat", "(I)V", 2);
    vm.call(recorder, "setAudioEncoder", "(I)V", 3);
    vm.call(recorder, "setOutputFile", "(Ljava/lang/String;)V", path);
    vm.call(recorder, "prepare", "()V");
    short[] tone = new short[4800]; // 300 ms
    for (int i = 0; i < tone.length; i++) tone[i] = (short) (9000 * Math.sin(i * .25));
    ByteBuffer pcm = ByteBuffer.allocate(tone.length * 2).order(ByteOrder.LITTLE_ENDIAN);
    for (short sample : tone) pcm.putShort(sample);
    awaitProgramsEnd(vm);
    var clock = vm.framework.clock;
    feeding(vm, (program, lines) -> {
      vm.call(recorder, "start", "()V");
      program.println("pcm 16000 " + java.util.Base64.getEncoder().encodeToString(pcm.array()));
      Thread.sleep(400);
      try {
        vm.framework.clock = () -> clock.getAsLong() + 4000;
        vm.call(recorder, "stop", "()V");
      } finally {
        vm.framework.clock = clock;
      }
    });
    vm.call(recorder, "release", "()V");
    Object player = vm.construct(PLAYER);
    vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
    vm.call(player, "prepare", "()V");
    int length = (int) vm.call(player, "getDuration", "()I");
    check(length >= 4300, "a recording over a skip of 4 s lasts " + length + " ms");
    expectSound(vm, 1, () -> vm.call(player, "start", "()V"));
    vm.call(player, "release", "()V");
  }

  /** `mic file` while the program is behind: the file goes on under what is awaited, and is not taken for older than it is. */
  private static void sourceWhileBehind(Vm vm) throws Exception {
    String path = vm.storage.tempDir() + "/behind.mp4";
    awaitProgramsEnd(vm);
    Object recorder = vm.construct(RECORDER);
    vm.call(recorder, "setAudioSource", "(I)V", 1);
    vm.call(recorder, "setOutputFormat", "(I)V", 2);
    vm.call(recorder, "setAudioEncoder", "(I)V", 3);
    vm.call(recorder, "setOutputFile", "(Ljava/lang/String;)V", path);
    vm.call(recorder, "prepare", "()V");
    // Louder by 3 each ms, so that the recording shows how far into the file it was heard. It lasts 10 s, as the
    // program's end, before which the file is not heard, can come late on a busy machine.
    short[] tone = new short[160000];
    for (int i = 0; i < tone.length; i++) tone[i] = (short) ((1000 + 3 * i / 16.) * Math.sin(i * .25));
    long[] began = new long[2]; // the earliest and the latest that the file can have, in ms of the recording
    feeding(vm, (program, lines) -> {
      long before = System.nanoTime();
      vm.call(recorder, "start", "()V");
      long started = System.nanoTime();
      program.println("pcm 16000 " + pcmOf((short) 0, 1600)); // 100 ms
      awaitProgram(vm);
      Thread.sleep(350);
      began[0] = (System.nanoTime() - started) / 1_000_000;
      expect(null, Microphone.of(vm).file("tone.wav", new java.io.ByteArrayInputStream(wavOf(16000, 1, tone))));
      began[1] = (System.nanoTime() - before) / 1_000_000;
      Thread.sleep(50);
    });
    Thread.sleep(200);
    vm.call(recorder, "pause", "()V");
    laterFileGoes(vm, "a paused MediaRecorder");
    vm.call(recorder, "resume", "()V");
    vm.call(recorder, "stop", "()V");
    vm.call(recorder, "release", "()V");
    Microphone.of(vm).command("off");
    short[] recorded = clip(vm, path); // at 48 kHz
    int at = 0, loud = 0;
    for (int i = 0; i < recorded.length; i++) if (Math.abs((int) recorded[i]) > 900) at = i;
    check(at > 0, "the recording has nothing of the file");
    at -= 4800; // 100 ms before its end, where the encoder's answer to the sudden end does not reach
    for (int i = at; i > at - 480; i--) loud = Math.max(loud, Math.abs((int) recorded[i]));
    long from = at / 48 - (loud - 1000) / 3;
    check(from > began[0] - 100 && from < began[1] + 100, "the file, put in at " + began[0] + " to " + began[1] + " ms, was heard as if it began at " + from);
    Object player = vm.construct(PLAYER);
    vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
    vm.call(player, "prepare", "()V");
    vm.call(player, "seekTo", "(I)V", at / 48); // the first second and a quarter is all that plays without the looper
    expectSound(vm, () -> vm.call(player, "start", "()V"));
    vm.call(player, "release", "()V");
  }

  private static Object memoTo(Vm vm, int source, String path) {
    Object recorder = vm.construct(RECORDER);
    vm.call(recorder, "setAudioSource", "(I)V", source);
    vm.call(recorder, "setOutputFormat", "(I)V", 2);
    vm.call(recorder, "setAudioEncoder", "(I)V", 3);
    vm.call(recorder, "setOutputFile", "(Ljava/lang/String;)V", path);
    vm.call(recorder, "prepare", "()V");
    return recorder;
  }

  /** A recorder that `process-death` ended writes no more: not to the file of the one that takes its place either. */
  private static void processDeath(Vm vm, int source) throws Exception {
    String path = vm.storage.tempDir() + "/again.mp4";
    Microphone.of(vm).command("synthetic");
    Object forgotten = memoTo(vm, source, path);
    vm.call(forgotten, "start", "()V");
    Thread.sleep(300);
    vm.call(forgotten, "getMaxAmplitude", "()I"); // hands the encoder what was heard, and no turn has written any of it
    vm.callStatic(RECORDER, "processDied", "()V");
    Object next = memoTo(vm, 1, path);
    byte[] before = vm.storage.read(path);
    Thread.sleep(200);
    while (vm.framework.loopers.dispatch(vm.framework.clock.getAsLong())) {}
    byte[] after = vm.storage.read(path);
    check(java.util.Arrays.equals(before, after), "after process-death the old recorder wrote " + (after.length - before.length) + " bytes");
    vm.call(next, "start", "()V");
    Thread.sleep(200);
    vm.call(next, "stop", "()V");
    vm.call(next, "release", "()V");
    before = vm.storage.read(path);
    // The app may still use it, from an onDestroy that runs late.
    vm.call(forgotten, "pause", "()V");
    vm.call(forgotten, "resume", "()V");
    expect(0, vm.call(forgotten, "getMaxAmplitude", "()I"));
    vm.call(forgotten, "stop", "()V");
    vm.call(forgotten, "release", "()V");
    check(java.util.Arrays.equals(before, vm.storage.read(path)), "the old recorder's stop() wrote to the new one's file");
    Microphone.of(vm).command("off");
    if (!MacCodecs.supported("audio/mp4a-latm", true)) return;
    Object player = vm.construct(PLAYER);
    vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
    vm.call(player, "prepare", "()V");
    expectSound(vm, () -> vm.call(player, "start", "()V"));
    vm.call(player, "release", "()V");
  }

  private static void recordAndPlay(Vm vm, int source) throws Exception {
    String path = vm.storage.tempDir() + "/mic" + source + ".mp4";
    Object recorder = vm.construct(RECORDER);
    vm.call(recorder, "setAudioSource", "(I)V", source);
    vm.call(recorder, "setOutputFormat", "(I)V", source == 1 ? 2 : 1);
    vm.call(recorder, "setAudioEncoder", "(I)V", 3);
    vm.call(recorder, "setOutputFile", "(Ljava/lang/String;)V", path);
    vm.call(recorder, "prepare", "()V");
    vm.call(recorder, "start", "()V");
    expect(0, vm.call(recorder, "getMaxAmplitude", "()I")); // the first call begins to measure
    Thread.sleep(130);
    while (vm.framework.loopers.dispatch(vm.framework.clock.getAsLong())) {}
    vm.call(recorder, "pause", "()V");
    Thread.sleep(20);
    vm.call(recorder, "resume", "()V");
    Thread.sleep(50);
    int loudest = (int) vm.call(recorder, "getMaxAmplitude", "()I");
    check(loudest > 8000, "the loudest sample was " + loudest);
    Microphone.of(vm).command("off"); // PCM captured before this switch must survive stop.
    Thread.sleep(30);
    vm.call(recorder, "stop", "()V");
    vm.call(recorder, "release", "()V");
    Object player = vm.construct(PLAYER);
    vm.call(player, "setDataSource", "(Ljava/lang/String;)V", path);
    vm.call(player, "prepare", "()V");
    expectSound(vm, () -> vm.call(player, "start", "()V"));
    vm.call(player, "release", "()V");
  }

  private static void mediaPlayerAndSync(Vm vm) throws Exception {
    // WAV playback + PlaybackParams speed/pitch/pause.
    short[] samples = new short[16000];
    String wavPath = vm.storage.tempDir() + "/one-sec.wav";
    byte[] wav = wavOf(16000, 1, samples);
    try (var c = vm.storage.new Cursor(wavPath, true, false, true)) {
      c.write(0, wav, 0, wav.length);
    }
    overdueEvent(vm, wavPath);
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
    dev.apksim.video.SpeakerTest.check();
    Vm vm = new Vm(List.of(), "audio-media-parity");
    vm.networkAllowed = vm.network = false;
    opusBlocks(vm);
    flac(vm);
    wavEncodings(vm);
    if (MacCodecs.supported("audio/mp4a-latm", false)) delayedCallbacks(vm);
    if (args.length > 0) decodedPool(java.nio.file.Path.of(args[0]));
    persistentSurface(vm);
    mediaRecorder(vm);
    microphoneAndAudioRecord(vm);
    longWrite(vm);
    syncLock(vm);
    playback(vm);
    liveMic(vm);
    processDeath(vm, 4); // VOICE_CALL: the microphone is not its source, and no encoder is needed
    visualizer(vm);
    mediaPlayerAndSync(vm);
    mediaStore(vm);
    System.out.println("Audio/Media parity checks passed");
  }
}
