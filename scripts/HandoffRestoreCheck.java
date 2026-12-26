package dev.apksim.serve;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/** Exercise the actual /ws admission and restore with a cached URL and a local APK. No server or instance starts. */
public final class HandoffRestoreCheck {
  private static final String SUCCESS = "r its data is back";
  private int nextId;
  private String id;
  private Path zip;
  private final Serve serve;
  private final Path pkg;
  private final Catalog.App local, url;
  private final Map<String, Session> sessions;

  @SuppressWarnings("unchecked")
  private HandoffRestoreCheck(Path root, Path manifest) throws Exception {
    var ctor = Serve.class.getDeclaredConstructor(Path.class, Path.class);
    ctor.setAccessible(true);
    serve = ctor.newInstance(root, root);
    serve.allowBeam = true;
    serve.warmStandby = 0;
    serve.warmer = new Warmer(serve);
    var field = Serve.class.getDeclaredField("sessions");
    field.setAccessible(true);
    sessions = (Map<String, Session>) field.get(serve);
    Path apk = root.resolve("app.apk");
    try (var z = new ZipOutputStream(Files.newOutputStream(apk))) {
      z.putNextEntry(new ZipEntry("AndroidManifest.xml"));
      Files.copy(manifest, z);
    }
    serve.logs = apk;  // even if the tab's EOF comes late, creating the log directory fails before launch
    String source = "https://example.invalid/app.apk";
    Path apps = Files.writeString(root.resolve("apps"), source + " cached\n");
    serve.catalog = new Catalog(List.of(apk.toString(), apps.toString()), root, "serve", 1 << 20);
    local = serve.catalog.listed().getFirst();
    url = serve.catalog.listed().getLast();
    check(local.path() != null && url.path() == null, "expected a pathless URL entry");
    String hash = Catalog.hash(source.getBytes(StandardCharsets.UTF_8));
    Files.copy(apk, root.resolve("serve/downloads/" + hash.substring(0, 24) + ".apk"));
    Files.createDirectories(root.resolve("serve/handoff"));
    pkg = Files.createDirectories(root.resolve("cache/data/fixture.audit"));
  }

  private String pack(boolean broken) throws Exception {
    return pack("fixture.audit", broken);
  }

  private String pack(String name, boolean broken) throws Exception {
    id = "d%024x".formatted(++nextId);
    zip = serve.state.resolve("serve/handoff/" + id + ".zip");
    try (var z = new ZipOutputStream(Files.newOutputStream(zip))) {
      z.putNextEntry(new ZipEntry("package"));
      z.write(name.getBytes(StandardCharsets.UTF_8));
      z.putNextEntry(new ZipEntry("slot/file"));
      z.write(42);
      if (broken) z.putNextEntry(new ZipEntry("unexpected"));
    }
    return serve.tickets.mint(id, serve.catalog.sha256(zip));
  }

  private String open(Catalog.App app, String ticket) throws Exception {
    var request = new Http.Request("GET", "/ws", Map.of("app", app.id(), "restore", ticket),
        Map.of("upgrade", "websocket", "sec-websocket-key", "key"), InputStream.nullInputStream());
    var out = new ByteArrayOutputStream() {
      boolean checked, owned;
      @Override public void flush() throws IOException {
        if (checked || !toString(StandardCharsets.ISO_8859_1).contains(SUCCESS)) return;
        checked = true;
        check(!Files.exists(zip), "success before consuming the archive");
        for (Session s : sessions.values()) {
          if (s.seedSlot != null && Arrays.equals(Files.readAllBytes(pkg.resolve(s.seedSlot + "-0/file")), new byte[]{42})) {
            owned = true;
            return;
          }
        }
      }
    };
    var ws = Serve.class.getDeclaredMethod("websocket", Http.Request.class, Socket.class, InputStream.class,
        OutputStream.class, String.class, String.class, String.class);
    ws.setAccessible(true);
    try (Socket socket = new Socket()) {
      ws.invoke(serve, request, socket, request.body(), out, null, null, null);
    }
    String reply = out.toString(StandardCharsets.ISO_8859_1);
    check(!reply.contains(SUCCESS) || out.owned, "success without an admitted session holding the restored bytes");
    return reply;
  }

  private void clean() throws IOException {
    for (Path dir : List.of(pkg, serve.state.resolve("serve/seeds"))) {
      if (Files.exists(dir)) try (var files = Files.list(dir)) {
        check(files.findAny().isEmpty(), "slot or hold leaked in " + dir);
      }
    }
  }

  private void refused(String ticket, String reason) throws Exception {
    byte[] before = Files.readAllBytes(zip);
    String reply = open(local, ticket);
    check(reply.contains(reason) && !reply.contains(SUCCESS), "expected refusal: " + reason);
    check(Files.exists(zip) && Arrays.equals(before, Files.readAllBytes(zip)), "lost archive after " + reason);
    clean();
  }

  private void once(Catalog.App app, String ticket) throws Exception {
    check(open(app, ticket).contains(SUCCESS), "retry did not restore");
    check(open(app, ticket).contains("restored already"), "reused ticket");
    check(sessions.isEmpty(), "session leaked");
    clean();
  }

  // Fail first at slot creation, then after unpack when consuming the archive. A privileged user can bypass modes.
  private void readOnly(Path dir, String ticket) throws Exception {
    var mode = Files.getPosixFilePermissions(dir);
    try {
      Files.setPosixFilePermissions(dir, PosixFilePermissions.fromString("r-x------"));
      if (!Files.isWritable(dir)) refused(ticket, "could not restore");
    } finally {
      Files.setPosixFilePermissions(dir, mode);
    }
  }

  private void race(String ticket) throws Exception {
    serve.max = 2;
    var gate = new CyclicBarrier(2);
    try (var pool = Executors.newVirtualThreadPerTaskExecutor()) {
      var attempts = pool.<String>invokeAll(java.util.Collections.nCopies(2, () -> {
        gate.await(5, TimeUnit.SECONDS);
        return open(local, ticket);
      }), 10, TimeUnit.SECONDS);
      int successes = 0;
      for (var attempt : attempts) {
        String reply = attempt.get();
        if (reply.contains(SUCCESS)) successes++;
        else check(reply.contains("could not restore"), "second restore did not fail");
      }
      check(successes == 1 && sessions.isEmpty(), "expected one winner and no leaked sessions");
    }
    clean();
  }

  private void run() throws Exception {
    refused(pack("fixture.other", false), "not this app");
    String broken = pack(true);
    refused(broken, "unexpected entry");
    refused(broken, "unexpected entry");
    String ticket = pack(false);
    refused(ticket + "x", "ticket has expired");
    refused(serve.tickets.mint(id, "0".repeat(64)), "data is gone");
    serve.max = 1;
    sessions.put("occupied", new Session(serve, "occupied", local, Map.of(),
        new WebSocket(null, InputStream.nullInputStream(), OutputStream.nullOutputStream())));
    refused(ticket, "sessions are in use");
    sessions.remove("occupied");
    var switching = Serve.class.getDeclaredField("switching");
    switching.setAccessible(true);
    switching.setBoolean(serve, true);
    refused(ticket, "switching to another version");
    switching.setBoolean(serve, false);
    readOnly(pkg, ticket);
    readOnly(zip.getParent(), ticket);
    once(local, ticket);
    once(url, pack(false));
    race(pack(false));
  }

  private static void check(boolean condition, String why) {
    if (!condition) throw new AssertionError(why);
  }

  public static void main(String[] args) throws Exception {
    new HandoffRestoreCheck(Path.of(args[0]), Path.of(args[1])).run();
    System.out.println("handoff restore: ok");
  }
}
