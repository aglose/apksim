package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.util.*;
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
      System.out.println("ART network replay passed");
    } finally {
      Files.deleteIfExists(har);
    }
  }
}
