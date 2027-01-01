package dev.apksim.serve;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * Deterministic check for B046-11: Beam restarts must preserve undownloaded recordings before
 * moving/discarding the outgoing instance's PID tree, while refusing symlinks and coordinating
 * with concurrent copiers. Uses disposable temp dirs and a fake launcher child process.
 */
public final class BeamRestartRecordingsCheck {
  private static final LinkOption NF = LinkOption.NOFOLLOW_LINKS;
  private static final String SITE = "https://example.test";

  private final Path root;
  private final Path state;
  private final Serve serve;
  private final Catalog.App app;
  private final Path secretFile;
  private final Path externalRecDir;
  private final Field instancePidField;
  private final Field restartCountField;
  private final Field recordingsField;
  private final Field crashRidField;
  private final Field crashRecField;
  private final Field copyingField;
  private final Method startMethod;
  private final Method onMessageMethod;
  private final Method recCommandMethod;
  private final Method keepBeamRecordingsMethod;
  private final Method sessionFileMethod;

  private BeamRestartRecordingsCheck(Path root, Path manifest) throws Exception {
    this.root = root.toAbsolutePath().normalize();
    this.state = this.root.resolve("state");
    Files.createDirectories(this.state.resolve("beam/logs"));
    this.secretFile = Files.writeString(this.root.resolve("secret.txt"), "TOP-SECRET-OUTSIDE-SANDBOX");
    this.externalRecDir = Files.createDirectories(this.root.resolve("external-rec"));

    writeFakeLauncher();

    var ctor = Serve.class.getDeclaredConstructor(Path.class, Path.class);
    ctor.setAccessible(true);
    this.serve = ctor.newInstance(this.root, this.state);
    this.serve.beam = true;
    this.serve.allowRec = true;
    this.serve.warmStandby = 0;
    this.serve.logs = this.state.resolve("beam/logs");
    this.serve.store = new BeamStore(this.state);
    this.serve.warmer = new Warmer(this.serve);

    Path apk = this.root.resolve("app.apk");
    try (var z = new ZipOutputStream(Files.newOutputStream(apk))) {
      z.putNextEntry(new ZipEntry("AndroidManifest.xml"));
      Files.copy(manifest, z);
    }
    this.serve.catalog = new Catalog(List.of(apk.toString()), this.state, "beam", 1 << 20);
    this.app = this.serve.catalog.listed().getFirst();

    this.instancePidField = field(Session.class, "instancePid");
    this.restartCountField = field(Session.class, "restartCount");
    this.recordingsField = field(Session.class, "recordings");
    this.crashRidField = field(Session.class, "crashRid");
    this.crashRecField = field(Session.class, "crashRec");
    this.copyingField = field(Session.class, "copying");

    this.startMethod = Session.class.getDeclaredMethod("start");
    this.startMethod.setAccessible(true);
    this.onMessageMethod = Session.class.getDeclaredMethod("onMessage", String.class);
    this.onMessageMethod.setAccessible(true);
    this.recCommandMethod = Session.class.getDeclaredMethod("recCommand", String.class);
    this.recCommandMethod.setAccessible(true);
    this.keepBeamRecordingsMethod = Session.class.getDeclaredMethod("keepBeamRecordings");
    this.keepBeamRecordingsMethod.setAccessible(true);
    this.sessionFileMethod = Serve.class.getDeclaredMethod("sessionFile",
        Http.Request.class, OutputStream.class, Session.class, String.class, String.class);
    this.sessionFileMethod.setAccessible(true);
  }

  private void writeFakeLauncher() throws IOException {
    String javaBin = ProcessHandle.current().info().command().orElse("java");
    String cp = System.getProperty("java.class.path");
    String script = "#!/bin/sh\n"
        + "exec " + shQuote(javaBin) + " -cp " + shQuote(cp) + " "
        + BeamRestartRecordingsCheck.class.getName() + " --fake-instance \"$@\"\n";
    Path launcher = root.resolve("apksim");
    Files.writeString(launcher, script);
    Files.setPosixFilePermissions(launcher, PosixFilePermissions.fromString("rwxr-xr-x"));
  }

  private static String shQuote(String s) {
    return "'" + s.replace("'", "'\"'\"'") + "'";
  }

  private static Field field(Class<?> c, String name) throws Exception {
    Field f = c.getDeclaredField(name);
    f.setAccessible(true);
    return f;
  }

  private static final class CapturingWs {
    final ByteArrayOutputStream raw = new ByteArrayOutputStream();
    final WebSocket ws = new WebSocket(new Socket(), InputStream.nullInputStream(), raw);

    synchronized String text() {
      return raw.toString(StandardCharsets.ISO_8859_1);
    }
  }

  private Session startBeamSession(String sid, CapturingWs cap) throws Exception {
    Session s = new Session(serve, sid, app, Map.of("codec", "jpeg"), cap.ws);
    s.site = SITE;
    s.launchApk = app.path();
    Thread.ofVirtual().name("check-session-" + sid).start(() -> {
      try {
        startMethod.invoke(s);
      } catch (Exception e) {
        e.printStackTrace(System.err);
      }
    });
    waitUntil(() -> pidOf(s) > 0 && cap.text().contains("f " + s.fileKey), 15_000,
        "session " + sid + " never reached live beam instance (pid=" + pidOf(s) + ")");
    return s;
  }

  private long pidOf(Session s) {
    try {
      return instancePidField.getLong(s);
    } catch (IllegalAccessException e) {
      throw new RuntimeException(e);
    }
  }

  private int restartCountOf(Session s) {
    try {
      return restartCountField.getInt(s);
    } catch (IllegalAccessException e) {
      throw new RuntimeException(e);
    }
  }

  @SuppressWarnings("unchecked")
  private Set<String> recordingsOf(Session s) throws Exception {
    return (Set<String>) recordingsField.get(s);
  }

  @SuppressWarnings("unchecked")
  private Map<String, CompletableFuture<Boolean>> copyingOf(Session s) throws Exception {
    return (Map<String, CompletableFuture<Boolean>>) copyingField.get(s);
  }

  private Path beamOut(long pid) {
    return state.resolve("beam/out/" + pid);
  }

  private Path keptFile(String sid, String rid) {
    return serve.logs.resolve("rec-" + sid).resolve(rid + ".apkrec");
  }

  private String saveRecording(Session s, CapturingWs cap) throws Exception {
    int before = cap.text().length();
    recCommandMethod.invoke(s, "rec save 10");
    Pattern savedPat = Pattern.compile("r rec: saved ([0-9a-f]{12})");
    String[] found = new String[1];
    waitUntil(() -> {
      String tail = cap.text().substring(before);
      Matcher m = savedPat.matcher(tail);
      if (m.find()) {
        found[0] = m.group(1);
        return true;
      }
      return false;
    }, 10_000, "rec save never answered with saved id; tail=" + cap.text().substring(before));
    return found[0];
  }

  private void triggerRestart(Session s) throws Exception {
    // Fake instance treats `back` as an app-initiated process restart.
    onMessageMethod.invoke(s, "back");
  }

  private HttpResponse httpGetRecording(Session s, String sid, String rid) throws Exception {
    Http.Request req = new Http.Request("GET", "/beam/sessions/" + sid + "/recordings/" + rid,
        Map.of(), Map.of(), InputStream.nullInputStream());
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    sessionFileMethod.invoke(serve, req, out, s, "recordings/" + rid, sid);
    byte[] all = out.toByteArray();
    int sep = indexOf(all, "\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1));
    check(sep > 0, "malformed HTTP response for " + rid);
    String head = new String(all, 0, sep, StandardCharsets.ISO_8859_1);
    int status = Integer.parseInt(head.split(" ")[1]);
    byte[] body = Arrays.copyOfRange(all, sep + 4, all.length);
    return new HttpResponse(status, body);
  }

  private record HttpResponse(int status, byte[] body) {}

  private static int indexOf(byte[] hay, byte[] needle) {
    outer:
    for (int i = 0; i <= hay.length - needle.length; i++) {
      for (int j = 0; j < needle.length; j++) {
        if (hay[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  private void run() throws Exception {
    testRestartPreservesAndRefusesSymlinks();
    testConcurrentCopierAndParentSymlink();
    System.out.println("ok   beam restart recordings check passed");
  }

  private void testRestartPreservesAndRefusesSymlinks() throws Exception {
    String sid = "aa0000000001";
    CapturingWs cap = new CapturingWs();
    Session s = startBeamSession(sid, cap);
    try {
      long pid1 = pidOf(s);
      check(pid1 > 0, "initial instancePid must be positive");

      // 1. Save a recording on instance 1 without downloading it before restart.
      String rid1 = saveRecording(s, cap);
      Path raw1 = beamOut(pid1).resolve("rec/" + rid1 + ".apkrec");
      check(Files.isRegularFile(raw1, NF), "recording written in outgoing beam/out/<pid1>/rec");
      check(!Files.exists(keptFile(sid, rid1), NF), "recording not copied to keptRecDir before restart");
      byte[] expected1 = Files.readAllBytes(raw1);
      check(new String(expected1, StandardCharsets.UTF_8).contains(Long.toString(pid1)),
          "recording content should identify pid1");

      // 2. Plant a symlinked recording file in outgoing rec/ (must be refused on restart).
      String ridLink = "111111111111";
      recordingsOf(s).add(ridLink);
      Files.createSymbolicLink(beamOut(pid1).resolve("rec/" + ridLink + ".apkrec"), secretFile);

      // 3. Plant a decoy crash bundle in outgoing rec/ (must NOT be claimed on a clean restart).
      String crashRid = (String) crashRidField.get(s);
      Files.writeString(beamOut(pid1).resolve("rec/" + crashRid + ".apkrec"), "DECOY-CRASH");

      // Trigger restart 1: pid1 -> pid2.
      triggerRestart(s);
      waitUntil(() -> restartCountOf(s) == 1 && pidOf(s) > 0 && pidOf(s) != pid1, 15_000,
          "restart 1 did not reach a new PID (restarts=" + restartCountOf(s) + ", pid=" + pidOf(s) + ")");
      long pid2 = pidOf(s);

      check(!Files.exists(beamOut(pid1), NF), "old PID tree beam/out/<pid1> must be moved and discarded");
      check(Files.isRegularFile(keptFile(sid, rid1), NF), "undownloaded recording must be preserved in keptRecDir");
      Path resolved1 = s.recording(rid1);
      check(keptFile(sid, rid1).equals(resolved1), "session.recording(rid1) must return kept file after restart");
      check(Arrays.equals(expected1, Files.readAllBytes(resolved1)), "preserved recording bytes must match original");

      HttpResponse http1 = httpGetRecording(s, sid, rid1);
      check(http1.status == 200 && Arrays.equals(expected1, http1.body),
          "HTTP GET recording after restart must return 200 with exact bytes (status=" + http1.status + ")");

      // Symlinked file must be refused and not copied.
      check(!Files.exists(keptFile(sid, ridLink), NF), "symlinked recording file must not be copied to keptRecDir");
      check(s.recording(ridLink) == null, "session.recording must return null for symlinked recording");
      check(httpGetRecording(s, sid, ridLink).status == 404, "HTTP GET for symlinked recording must be 404");

      // Clean restart must not claim a decoy crash bundle.
      check(crashRecField.get(s) == null, "clean restart must not set crashRec");
      check(!Files.exists(keptFile(sid, crashRid), NF), "clean restart must not copy decoy crash bundle");

      // 4. Instance 2: save a second recording AND plant a tampered file with rid1's name.
      String rid2 = saveRecording(s, cap);
      Path raw2 = beamOut(pid2).resolve("rec/" + rid2 + ".apkrec");
      byte[] expected2 = Files.readAllBytes(raw2);
      Files.writeString(beamOut(pid2).resolve("rec/" + rid1 + ".apkrec"), "TAMPERED-BY-PID2");

      // Trigger restart 2: pid2 -> pid3.
      triggerRestart(s);
      waitUntil(() -> restartCountOf(s) == 2 && pidOf(s) > 0 && pidOf(s) != pid2, 15_000,
          "restart 2 did not reach a new PID");
      long pid3 = pidOf(s);

      check(!Files.exists(beamOut(pid2), NF), "old PID tree beam/out/<pid2> must be discarded");
      check(Arrays.equals(expected1, Files.readAllBytes(s.recording(rid1))),
          "already-kept rid1 must not be overwritten by later instance");
      Path resolved2 = s.recording(rid2);
      check(resolved2 != null && Arrays.equals(expected2, Files.readAllBytes(resolved2)),
          "second undownloaded recording must be preserved across restart 2");

      // 5. Instance 3: replace outgoing rec/ directory itself with a symlink to externalRecDir.
      String ridDirLink = "222222222222";
      Path externalTarget = Files.writeString(externalRecDir.resolve(ridDirLink + ".apkrec"), "EXTERNAL-DIR-SECRET");
      recordingsOf(s).add(ridDirLink);
      Files.createDirectories(beamOut(pid3));
      Path rec3 = beamOut(pid3).resolve("rec");
      if (Files.exists(rec3, NF)) SlotPack.deleteTree(rec3);
      Files.createSymbolicLink(rec3, externalRecDir);

      // Trigger restart 3: pid3 -> pid4.
      triggerRestart(s);
      waitUntil(() -> restartCountOf(s) == 3 && pidOf(s) > 0 && pidOf(s) != pid3, 15_000,
          "restart 3 did not reach a new PID");

      check(!Files.exists(beamOut(pid3), NF), "old PID tree beam/out/<pid3> must be discarded");
      check(!Files.exists(keptFile(sid, ridDirLink), NF), "symlinked rec/ directory must be refused");
      check(s.recording(ridDirLink) == null, "session.recording must return null for symlinked rec/ directory");
      check(Files.isRegularFile(externalTarget, NF), "external symlink target must remain untouched");

      // 6. Stop session and verify post-session downloads still work via Serve.
      s.stop("exit", "done");
      check(httpGetRecording(null, sid, rid1).status == 200
          && Arrays.equals(expected1, httpGetRecording(null, sid, rid1).body),
          "post-session download of rid1 must still succeed");
      check(httpGetRecording(null, sid, rid2).status == 200
          && Arrays.equals(expected2, httpGetRecording(null, sid, rid2).body),
          "post-session download of rid2 must still succeed");
      check(httpGetRecording(null, sid, ridLink).status == 404, "post-session download of ridLink must be 404");
      check(httpGetRecording(null, sid, ridDirLink).status == 404, "post-session download of ridDirLink must be 404");
    } finally {
      s.stop("exit", "cleanup");
    }
  }

  private void testConcurrentCopierAndParentSymlink() throws Exception {
    String sid = "aa0000000002";
    CapturingWs cap = new CapturingWs();
    Session s = startBeamSession(sid, cap);
    try {
      long pid1 = pidOf(s);
      String ridRace = saveRecording(s, cap);
      Path raw = beamOut(pid1).resolve("rec/" + ridRace + ".apkrec");
      byte[] expected = Files.readAllBytes(raw);

      // Simulate an HTTP GET copier currently in flight for ridRace.apkrec when restart runs.
      CompletableFuture<Boolean> gate = new CompletableFuture<>();
      copyingOf(s).put(ridRace + ".apkrec", gate);

      triggerRestart(s);

      // Wait until the old process has exited, then confirm restart is blocked waiting on `gate`
      // and has NOT moved/deleted beam/out/<pid1> yet.
      ProcessHandle.of(pid1).ifPresent(h -> {
        try {
          h.onExit().get(10, TimeUnit.SECONDS);
        } catch (Exception ignored) {}
      });
      Thread.sleep(300);
      check(Files.isRegularFile(raw, NF),
          "beam/out/<pid1> must not be discarded while a concurrent copier is in flight");
      check(pidOf(s) == pid1,
          "instancePid must not switch before concurrent copier finishes");

      // Complete the concurrent copy into keptRecDir() and release the gate.
      Files.createDirectories(keptFile(sid, ridRace).getParent());
      Files.copy(raw, keptFile(sid, ridRace));
      copyingOf(s).remove(ridRace + ".apkrec", gate);
      gate.complete(true);

      waitUntil(() -> restartCountOf(s) == 1 && pidOf(s) > 0 && pidOf(s) != pid1, 15_000,
          "restart did not finish after concurrent copier completed");
      check(!Files.exists(beamOut(pid1), NF), "beam/out/<pid1> must be discarded once copier completes");
      Path resolved = s.recording(ridRace);
      check(resolved != null && Arrays.equals(expected, Files.readAllBytes(resolved)),
          "recording copied by concurrent copier must remain downloadable after restart");

      // Also verify a symlinked beam/out/<fakePid> parent directory is refused.
      long fakePid = 99999991L;
      Path extParent = Files.createDirectories(root.resolve("external-parent"));
      Path extParentRec = Files.createDirectories(extParent.resolve("rec"));
      String ridParentLink = "333333333333";
      Files.writeString(extParentRec.resolve(ridParentLink + ".apkrec"), "PARENT-SYMLINK-SECRET");
      Files.createDirectories(state.resolve("beam/out"));
      Files.createSymbolicLink(beamOut(fakePid), extParent);
      recordingsOf(s).add(ridParentLink);
      long savedPid = pidOf(s);
      instancePidField.setLong(s, fakePid);
      try {
        keepBeamRecordingsMethod.invoke(s);
        check(!Files.exists(keptFile(sid, ridParentLink), NF), "symlinked beam/out/<pid> parent must be refused");
        check(s.recording(ridParentLink) == null, "session.recording must refuse symlinked beam/out/<pid> parent");
      } finally {
        instancePidField.setLong(s, savedPid);
        Files.deleteIfExists(beamOut(fakePid));
      }

      // Verify pre-interrupted thread calling keepBeamRecordings() still copies multiple recordings
      // and restores the caller's interrupt flag on return.
      long pid2 = pidOf(s);
      String ridInt1 = "444444444441";
      String ridInt2 = "444444444442";
      Path rec2 = Files.createDirectories(beamOut(pid2).resolve("rec"));
      Files.writeString(rec2.resolve(ridInt1 + ".apkrec"), "INT-REC-1");
      Files.writeString(rec2.resolve(ridInt2 + ".apkrec"), "INT-REC-2");
      recordingsOf(s).add(ridInt1);
      recordingsOf(s).add(ridInt2);
      Thread.currentThread().interrupt();
      try {
        keepBeamRecordingsMethod.invoke(s);
        check(Thread.currentThread().isInterrupted(), "keepBeamRecordings must restore pre-existing interrupt flag");
      } finally {
        Thread.interrupted();  // clear before remaining assertions
      }
      check("INT-REC-1".equals(Files.readString(keptFile(sid, ridInt1))), "first recording copied despite pre-interrupted thread");
      check("INT-REC-2".equals(Files.readString(keptFile(sid, ridInt2))), "second recording copied despite pre-interrupted thread");

      // Verify saturated COPIERS slots: keepBeamRecordings waits briefly for a slot to free up.
      Semaphore copiers = (Semaphore) field(Session.class, "COPIERS").get(null);
      String ridSat = "555555555555";
      Files.writeString(rec2.resolve(ridSat + ".apkrec"), "SATURATED-SLOT-REC");
      recordingsOf(s).add(ridSat);
      copiers.acquire(4);
      Thread releaser = Thread.ofVirtual().start(() -> {
        try {
          Thread.sleep(150);
        } catch (InterruptedException ignored) {}
        copiers.release();
      });
      try {
        keepBeamRecordingsMethod.invoke(s);
        check("SATURATED-SLOT-REC".equals(Files.readString(keptFile(sid, ridSat))),
            "keepBeamRecordings must wait for a busy COPIERS slot and copy the recording");
      } finally {
        releaser.join();
        copiers.release(3);
      }
    } finally {
      s.stop("exit", "cleanup");
    }
  }

  private interface Condition {
    boolean ok() throws Exception;
  }

  private static void waitUntil(Condition cond, long timeoutMs, String why) throws Exception {
    long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
    while (System.nanoTime() < deadline) {
      if (cond.ok()) return;
      Thread.sleep(25);
    }
    throw new AssertionError(why);
  }

  private static void check(boolean ok, String why) {
    if (!ok) throw new AssertionError("FAIL: " + why);
  }

  // ---------------------------------------------------------------- fake apksim instance subprocess

  private static void runFakeInstance() throws Exception {
    try (ServerSocket server = new ServerSocket(0, 16, InetAddress.getLoopbackAddress())) {
      int port = server.getLocalPort();
      System.err.println("[apksim] control port " + port);
      System.err.flush();
      while (true) {
        Socket client;
        try {
          client = server.accept();
        } catch (IOException e) {
          break;
        }
        Thread.ofVirtual().start(() -> handleFakeClient(server, client));
      }
    }
  }

  private static void handleFakeClient(ServerSocket server, Socket client) {
    try (Socket s = client;
         BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
         PrintWriter w = new PrintWriter(s.getOutputStream(), true, StandardCharsets.UTF_8)) {
      String line;
      while ((line = r.readLine()) != null) {
        if (line.startsWith("stream ")) {
          w.println("ok stream jpeg");
          // Hold stream open until peer closes or process exits.
          while (s.getInputStream().read() >= 0) {}
          return;
        }
        if (line.equals("hostwatch")) {
          w.println("ok hostwatch");
          while (r.readLine() != null) {}
          return;
        }
        if (line.equals("stats")) {
          w.println("ok heap=10 rss=20");
        } else if (line.startsWith("rec save ")) {
          String[] parts = line.split(" ");
          Path target = Path.of(parts[parts.length - 1]);
          Files.createDirectories(target.getParent());
          String payload = "APKREC-" + ProcessHandle.current().pid() + "-" + target.getFileName();
          Files.writeString(target, payload);
          w.println("ok saved");
        } else if (line.equals("back")) {
          w.println("ok");
          System.err.println("[apksim] restart: app requested; the session launches it again");
          System.err.flush();
          try {
            server.close();
          } catch (IOException ignored) {}
          System.exit(0);
        } else if (line.equals("quit")) {
          w.println("ok");
          try {
            server.close();
          } catch (IOException ignored) {}
          System.exit(0);
        } else {
          w.println("ok");
        }
      }
    } catch (IOException ignored) {
      // client closed
    }
  }

  public static void main(String[] args) throws Exception {
    if (args.length > 0 && args[0].equals("--fake-instance")) {
      runFakeInstance();
      return;
    }
    new BeamRestartRecordingsCheck(Path.of(args[0]), Path.of(args[1])).run();
  }
}
