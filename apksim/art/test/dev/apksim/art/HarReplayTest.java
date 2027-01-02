package dev.apksim.art;

import com.sun.net.httpserver.HttpServer;
import dev.apksim.net.HarFile.MatchConfig;
import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.HttpsURLConnection;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Replay must work without a server and must never open the host network after a profile change. */
public final class HarReplayTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static HttpURLConnection open(Vm vm, String path) throws IOException {
    return (HttpURLConnection) GuestNet.url(vm, null, "https://sample.invalid" + path).openConnection();
  }

  private static Vm start(HarReplay replay, Connectivity.Profile profile) {
    Vm vm = new Vm(List.of(), "fixture");
    profile.initialize(vm);
    HarReplay.install(vm, replay);
    return vm;
  }

  private static void checkFetchRedirect(Path har, boolean manualFirst) throws IOException {
    Path out = Files.createTempFile("art-fetched-", ".har");
    AtomicInteger hits = new AtomicInteger();
    HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext("/again", exchange -> {
      try (exchange) {
        if (hits.incrementAndGet() == 1) {
          exchange.getResponseHeaders().set("Location", "/again?b=2&a=1");
          exchange.sendResponseHeaders(302, -1);
        } else {
          exchange.sendResponseHeaders(200, 2);
          exchange.getResponseBody().write("ok".getBytes(UTF_8));
        }
      }
    });
    server.start();
    try {
      Vm vm = start(HarReplay.load(har, MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FETCH, out),
          Connectivity.Profile.ONLINE);
      vm.net.map("sample.invalid=127.0.0.1:" + server.getAddress().getPort());
      String address = "http://sample.invalid/again?a=1&b=2";
      URL url = GuestNet.url(vm, null, address);
      if (manualFirst) for (String marker : List.of("fetched", "recorded")) {
        HttpURLConnection manual = (HttpURLConnection) url.openConnection();
        manual.setInstanceFollowRedirects(false);
        expect(302, manual.getResponseCode());
        expect(marker, manual.getHeaderField("X-Apksim-Replay"));
      }
      expect(manualFirst ? 1 : 0, hits.get());
      HttpURLConnection first = (HttpURLConnection) url.openConnection();
      expect(200, first.getResponseCode());
      expect("ok", new String(first.getInputStream().readAllBytes(), UTF_8));
      expect("fetched", first.getHeaderField("X-Apksim-Replay"));
      HttpURLConnection repeat = (HttpURLConnection) url.openConnection();
      expect(200, repeat.getResponseCode());
      expect("recorded", repeat.getHeaderField("X-Apksim-Replay"));
      expect(2, hits.get());
      HarReplay saved = HarReplay.load(out);
      expect(302, saved.request("GET", address, new byte[0]).status());
      expect(200, saved.request("GET", address, new byte[0]).status());
    } finally {
      server.stop(0);
      Files.deleteIfExists(out);
    }
  }

  private static void checkFailures(HarReplay template) throws IOException {
    Vm vm = start(template, Connectivity.Profile.parse("3g"));
    vm.state(Traffic.Delay.class, unused -> ms -> {});
    for (boolean atConnect : List.of(true, false)) {
      HttpURLConnection c = open(vm, "/");
      c.setDoOutput(true);
      if (atConnect) c.setConnectTimeout(1);
      else c.setReadTimeout(1);
      try {
        if (atConnect) c.connect();
        else c.getResponseCode();
        throw new AssertionError("missed timeout");
      } catch (SocketTimeoutException failure) {
        c.setConnectTimeout(0);
        c.setReadTimeout(0);
        try { c.connect(); throw new AssertionError("retried connect"); }
        catch (IOException again) { expect(failure, again); }
        try { c.getOutputStream(); throw new AssertionError("accepted output after failure"); }
        catch (IOException again) { expect(failure, again); }
        try { c.getResponseCode(); throw new AssertionError("retried request"); }
        catch (IOException again) { expect(failure, again); }
      }
    }
    expect(200, open(vm, "/").getResponseCode());
  }

  public static void main(String[] args) throws IOException {
    Path har = Files.createTempFile("art-replay-", ".har");
    try {
      Files.writeString(har, "{}");
      try { HarReplay.load(har); throw new AssertionError("accepted missing HAR log"); }
      catch (IOException expected) { }
      Files.writeString(har, """
          {"log":{"entries":[
          {"request":{"method":"POST","url":"http://sample.invalid/path","postData":{"text":"ping"}},
           "response":{"status":200,"statusText":"OK","content":{"text":"pong"}}},
          {"request":{"method":"POST","url":"https://SAMPLE.invalid:443/a?z=1&a=3&a=3","postData":{"text":"ping"}},
           "response":{"status":201,"statusText":"Created","headers":[{"name":"Set-Cookie","value":"REDACTED"},
            {"name":"Content-Length","value":"999"},{"name":"Content-Encoding","value":"gzip"}],
            "content":{"text":"hello","_apksimGzip":true}}},
          {"request":{"method":"GET","url":"https://sample.invalid/"},
           "response":{"status":200,"content":{"encoding":"base64","text":"AP8="}}},
          {"request":{"method":"GET","url":"https://sample.invalid/"},
           "response":{"status":204,"content":{}}},
          {"request":{"method":"GET","url":"https://sample.invalid/browser"},
           "response":{"status":200,"headers":[{"name":"Content-Encoding","value":"br"}],"content":{"text":"decoded"}}},
          {"request":{"method":"GET","url":"https://sample.invalid/missing"},
           "response":{"status":200,"content":{"_apksimTruncated":true,"text":"partial"}}}
          ]}}
          """);
      HarReplay template = HarReplay.load(har);
      Vm vm = start(template, Connectivity.Profile.ONLINE);
      expect(false, vm.network);
      expect(true, Connectivity.online(vm));
      HttpsURLConnection post = (HttpsURLConnection) open(vm, "/a?a=3&z=1&a=3");
      post.setDoOutput(true);
      try (var out = (OutputStream) vm.call(post, "getOutputStream", "()Ljava/io/OutputStream;")) {
        out.write("ping".getBytes(UTF_8));
      }
      expect(4L, vm.callStatic("Landroid/net/TrafficStats;", "getTotalTxBytes", "()J"));
      expect(201, post.getResponseCode());
      expect("Created", post.getResponseMessage());
      // A browser's HAR has the body decoded under the encoding it came with: that header would have the app decode it again.
      HttpsURLConnection browser = (HttpsURLConnection) open(vm, "/browser");
      expect("decoded", new String(browser.getInputStream().readAllBytes(), UTF_8));
      expect(null, browser.getHeaderField("Content-Encoding"));
      expect("hello", new String(post.getInputStream().readAllBytes(), UTF_8));
      expect(null, post.getHeaderField("set-cookie"));
      expect(null, post.getHeaderField("Content-Encoding"));
      expect("recorded", post.getHeaderField("X-Apksim-Replay"));
      expect(5, post.getContentLength());
      expect("00ff", HexFormat.of().formatHex(open(vm, "/").getInputStream().readAllBytes()));
      expect(204, open(vm, "/").getResponseCode());
      expect(204, open(vm, "/").getResponseCode());
      expect(200, open(start(template, Connectivity.Profile.ONLINE), "/").getResponseCode());
      expect(null, HarReplay.takeUnmatched(vm));
      HttpURLConnection bad = open(vm, "/missing");
      expect(599, bad.getResponseCode());
      expect("unmatched", bad.getHeaderField("x-apksim-replay"));
      expect(true, new String(bad.getErrorStream().readAllBytes(), UTF_8).contains("GET https://sample.invalid/missing"));
      expect(true, Connectivity.command(vm, "unmatched clear").contains("GET https://sample.invalid/missing"));
      expect(null, HarReplay.takeUnmatched(vm));
      HttpURLConnection changed = open(vm, "/a?a=3&z=1&a=3");
      changed.setDoOutput(true);
      changed.getOutputStream().write(1);
      expect(599, changed.getResponseCode());
      expect(true, HarReplay.takeUnmatched(vm).contains("POST https://sample.invalid/a"));
      InetAddress local = GuestNet.addresses(vm, "sample.invalid")[0];
      expect("sample.invalid", local.getHostName());
      try (GuestSocket socket = new GuestSocket(vm)) {
        socket.connect(new InetSocketAddress(local, 80));
        if (socket.wire == null) throw new AssertionError("escaped replay transport");
        try { socket.connect(new InetSocketAddress(local, 80)); throw new AssertionError("second connect"); }
        catch (SocketException expected) { }
        socket.getOutputStream().write(("POST /path HTTP/1.1\r\nHost: sample.invalid\r\nTransfer-Encoding: chunked\r\n\r\n"
            + "2\r\npi\r\n2\r\nng\r\n0\r\n\r\n").getBytes(UTF_8));
        String wire = new String(socket.getInputStream().readAllBytes(), UTF_8);
        expect(true, wire.startsWith("HTTP/1.1 200 OK"));
        expect(true, wire.endsWith("\r\n\r\npong"));
      }
      HttpURLConnection lazy = open(vm, "/");
      Connectivity.command(vm, "offline");
      try { lazy.getResponseCode(); throw new AssertionError("replayed in airplane mode"); }
      catch (UnknownHostException expected) { }
      Connectivity.command(vm, "online");
      expect(false, vm.network);
      try { lazy.connect(); throw new AssertionError("retried failed request after reconnect"); }
      catch (UnknownHostException expected) { }
      expect(204, open(vm, "/").getResponseCode());
      Vm locked = start(template, Connectivity.Profile.BLOCKED);
      expect(true, Connectivity.command(locked, "online").startsWith("error:"));
      try { open(locked, "/").getResponseCode(); throw new AssertionError("bypassed --no-network"); }
      catch (UnknownHostException expected) { }
      Vm visible = start(template, Connectivity.Profile.ONLINE.blockedLaunch());
      expect(true, Connectivity.active(visible) != null);
      expect(false, visible.network);
      try { open(visible, "/").getResponseCode(); throw new AssertionError("allowed replay on a blocked launch"); }
      catch (UnknownHostException expected) { }
      checkFetchRedirect(har, false);
      checkFetchRedirect(har, true);
      checkFailures(template);
      System.out.println("ART network replay passed");
    } finally {
      Files.deleteIfExists(har);
    }
  }
}
