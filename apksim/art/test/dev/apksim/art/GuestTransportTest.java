package dev.apksim.art;

import com.sun.net.httpserver.HttpServer;
import dev.apksim.net.HarFile.MatchConfig;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.List;
import java.util.concurrent.*;

/** The first live socket, a followed body and a request cut short before its status line. */
public final class GuestTransportTest {
  private static void check(boolean ok, String detail) {
    if (!ok) throw new AssertionError(detail);
  }

  private static Vm online() {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    return vm;
  }

  private static HttpURLConnection open(Vm vm, String url) throws IOException {
    return (HttpURLConnection) GuestNet.url(vm, null, url).openConnection();
  }

  private static void connect() throws Exception {
    Vm vm = online();
    vm.net.inspector.configure(true, 16);
    String site;
    try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))) {
      site = "http://127.0.0.1:" + server.getLocalPort();
      server.setSoTimeout(3000);
      HttpURLConnection c = open(vm, site + "/upload");
      c.setDoOutput(true);
      c.connect();
      try (Socket peer = server.accept()) {
        server.close(); // no second connection can succeed
        peer.setSoTimeout(3000);
        c.connect();
        c.getOutputStream().write('x');
        peer.getOutputStream().write("HTTP/1.1 204 No Content\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
        check(c.getResponseCode() == 204, "did not reuse connected socket");
        String sent = new String(peer.getInputStream().readAllBytes(), StandardCharsets.US_ASCII);
        check(sent.startsWith("POST /upload HTTP/1.1\r\n") && sent.endsWith("\r\n\r\nx"), sent);
      }
    }
    Connectivity.command(vm, "rule add POST */mock 200 0 text/plain - -");
    for (boolean output : List.of(false, true)) {
      HttpURLConnection c = open(vm, site + "/closed");
      c.setDoOutput(output);
      try {
        if (output) c.getOutputStream(); else c.connect();
        throw new AssertionError("connection refusal deferred");
      } catch (ConnectException first) {
        try {
          c.getResponseCode();
          throw new AssertionError("retried failed request");
        } catch (ConnectException again) { check(first == again, "retried connect"); }
      }
    }
    HttpURLConnection mock = open(vm, site + "/mock");
    mock.setDoOutput(true);
    mock.connect();
    mock.getOutputStream().write('y');
    check(mock.getResponseCode() == 200, "mock tried closed server");
  }

  private static void record(Path har) throws Exception {
    HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    CountDownLatch waiting = new CountDownLatch(1), release = new CountDownLatch(1);
    server.createContext("/redirect", ex -> {
      try (ex) {
        ex.getResponseHeaders().add("Location", "/end");
        ex.sendResponseHeaders(302, 0);
        ex.getResponseBody().write("redirect body".getBytes(StandardCharsets.UTF_8));
      }
    });
    // The app's next hop must not wait for the rest of an unfinished redirect body.
    ExecutorService workers = Executors.newFixedThreadPool(3, r -> new Thread(r, "apksim-test-transport"));
    server.setExecutor(workers);
    server.createContext("/stall", ex -> {
      try (ex) {
        ex.getResponseHeaders().add("Location", "/end");
        ex.sendResponseHeaders(302, 100);
        ex.getResponseBody().write('a');
        ex.getResponseBody().flush();
        release.await(10, TimeUnit.SECONDS);
      } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    });
    server.createContext("/end", ex -> { try (ex) { ex.sendResponseHeaders(204, -1); } });
    server.createContext("/wait", ex -> {
      try (ex) {
        waiting.countDown();
        release.await(10, TimeUnit.SECONDS);
      } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    });
    String site = "http://127.0.0.1:" + server.getAddress().getPort();
    server.start();
    try {
      Vm vm = online();
      vm.net.startRecord(har, MatchConfig.DEFAULT);
      check(open(vm, site + "/redirect").getResponseCode() == 204, "redirect failed");
      Future<Integer> follow = workers.submit(() -> open(vm, site + "/stall").getResponseCode());
      check(follow.get(5, TimeUnit.SECONDS) == 204, "stalled body blocked redirect");
      HttpURLConnection c = open(vm, site + "/wait");
      FutureTask<Integer> read = new FutureTask<>(c::getResponseCode);
      new Thread(read, "apksim-test-cancel").start();
      check(waiting.await(5, TimeUnit.SECONDS), "request never arrived");
      c.disconnect();
      try {
        throw new AssertionError("cancelled request returned " + read.get(5, TimeUnit.SECONDS));
      } catch (ExecutionException e) {
        if (!(e.getCause() instanceof IOException)) throw e;
      }
      c.disconnect();
      String saved = Connectivity.command(vm, "save");
      check(saved.startsWith("saved 5 entries"), saved);
      String text = Files.readString(har);
      check(text.contains("redirect body"), "missing followed body");
      check(text.contains("_apksimRedirectBodyTruncated"), "unfinished redirect marked complete");
      check(text.contains("/wait") && text.contains("_apksimError") && text.contains("closed by the app"),
          "missing cancellation");
    } finally {
      release.countDown();
      server.stop(0);
      workers.shutdownNow();
    }
    Vm replay = online();
    HarReplay.install(replay, HarReplay.load(har, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FAIL, null));
    check(open(replay, site + "/stall").getResponseCode() == 204, "stalled redirect did not replay");
    HttpURLConnection c = open(replay, site + "/redirect");
    c.setInstanceFollowRedirects(false);
    c.connect();
    check("redirect body".equals(new String(c.getInputStream().readAllBytes(), StandardCharsets.UTF_8)),
        "redirect body did not replay");
  }

  public static void main(String[] args) throws Exception {
    connect();
    Path har = Files.createTempFile("art-transport-", ".har");
    try { record(har); }
    finally { Files.deleteIfExists(har); }
    System.out.println("ART guest transport passed");
  }
}
