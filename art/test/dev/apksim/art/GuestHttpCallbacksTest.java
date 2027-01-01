package dev.apksim.art;

import com.sun.net.httpserver.HttpServer;
import dev.apksim.net.HarFile;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

/** Synthetic loopback challenges, cache reads and writes, and two guests in one JVM. */
public final class GuestHttpCallbacksTest {
  private static final String CACHE = "Ljava/net/ResponseCache;", AUTH = "Ljava/net/Authenticator;";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void set(Vm vm, String type, Object value) {
    vm.callStatic(type, "setDefault", "(" + type + ")V", value);
    expect(value, vm.callStatic(type, "getDefault", "()" + type));
  }

  private static Vm guest() {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Connectivity.Profile.ONLINE.initialize(vm);
    return vm;
  }

  private static HttpURLConnection open(Vm vm, String url) throws IOException {
    HttpURLConnection c = (HttpURLConnection) GuestNet.url(vm, null, url).openConnection();
    c.setReadTimeout(5000);
    c.setRequestProperty("X-Test", "sent");
    return c;
  }

  private static String read(HttpURLConnection c) throws IOException {
    try (InputStream in = c.getInputStream()) { return new String(in.readAllBytes(), StandardCharsets.UTF_8); }
  }

  private static final class Cache extends ResponseCache {
    int gets, puts, aborts;
    byte[] saved;
    @Override public CacheResponse get(URI uri, String method, Map<String, List<String>> headers) {
      gets++;
      expect("GET", method);
      expect(List.of("sent"), headers.get("X-Test"));
      if (saved == null) return null;
      return new CacheResponse() {
        @Override public Map<String, List<String>> getHeaders() {
          Map<String, List<String>> fields = new HashMap<>();
          fields.put(null, List.of("HTTP/1.1 200 Cached"));
          fields.put("X-Hit", List.of("yes"));
          return fields;
        }
        @Override public InputStream getBody() { return new ByteArrayInputStream(saved); }
      };
    }
    @Override public CacheRequest put(URI uri, URLConnection connection) throws IOException {
      puts++;
      expect(uri.toString(), connection.getURL().toString());
      expect(200, ((HttpURLConnection) connection).getResponseCode());
      expect("ok", connection.getHeaderField("X-Response"));
      return new CacheRequest() {
        @Override public OutputStream getBody() {
          return new ByteArrayOutputStream() {
            @Override public void close() { saved = toByteArray(); }
          };
        }
        @Override public void abort() { aborts++; }
      };
    }
  }

  public static void main(String[] args) throws Exception {
    ResponseCache hostCache = ResponseCache.getDefault();
    Authenticator hostAuth = Authenticator.getDefault();
    AtomicInteger calls = new AtomicInteger();
    String token = Base64.getEncoder().encodeToString("fixture:synthetic".getBytes(StandardCharsets.US_ASCII));
    HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext("/", exchange -> {
      try (exchange) {
        calls.incrementAndGet();
        if (exchange.getRequestURI().getPath().equals("/jump")) {
          exchange.getResponseHeaders().add("Location", "/mock");
          exchange.sendResponseHeaders(302, 0);
          exchange.getResponseBody().write(42);
          return;
        }
        if (exchange.getRequestURI().getPath().equals("/auth") &&
            !("Basic " + token).equals(exchange.getRequestHeaders().getFirst("Authorization"))) {
          exchange.getResponseHeaders().add("WWW-Authenticate", "Basic realm=\"fixture\"");
          exchange.sendResponseHeaders(401, -1);
          return;
        }
        byte[] body = "loopback".getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().add("X-Response", "ok");
        exchange.sendResponseHeaders(200, body.length);
        exchange.getResponseBody().write(body);
      }
    });
    server.start();
    Path har = Files.createTempFile("guest-callbacks", ".har");
    try {
      String url = "http://127.0.0.1:" + server.getAddress().getPort();
      Vm vm = guest(), other = guest();
      vm.net.inspector.configure(true, 16);
      vm.net.startRecord(har, HarFile.MatchConfig.DEFAULT);
      Cache cache = new Cache();
      set(vm, CACHE, cache);
      expect(null, other.callStatic(CACHE, "getDefault", "()" + CACHE));
      HttpURLConnection partial = open(vm, url + "/cache");
      expect((int) 'l', partial.getInputStream().read());
      partial.disconnect();
      expect(1, cache.aborts);
      expect(null, cache.saved);
      try (InputStream exact = open(vm, url + "/cache").getInputStream()) {
        expect("loopback", new String(exact.readNBytes(8), StandardCharsets.UTF_8));
      }
      expect(1, cache.aborts);
      HttpURLConnection hit = open(vm, url + "/cache");
      expect("loopback", read(hit));
      expect("Cached", hit.getResponseMessage());
      expect("yes", hit.getHeaderField("X-Hit"));
      expect(2, calls.get());
      HttpURLConnection bypass = open(vm, url + "/cache");
      bypass.setUseCaches(false);
      expect("loopback", read(bypass));
      expect(3, calls.get());
      Connectivity.command(vm, "rule add GET *mock* 418 0 text/plain dGVhcG90");
      expect(418, open(vm, url + "/mock").getResponseCode());
      expect(3, cache.gets);
      expect(2, cache.puts);
      set(vm, CACHE, null);

      AtomicInteger prompts = new AtomicInteger();
      Authenticator app = new Authenticator() {
        @Override protected PasswordAuthentication getPasswordAuthentication() {
          expect("fixture", getRequestingPrompt());
          expect("127.0.0.1", getRequestingHost());
          expect(RequestorType.SERVER, getRequestorType());
          prompts.incrementAndGet();
          return new PasswordAuthentication("fixture", "synthetic".toCharArray());
        }
      };
      set(vm, AUTH, app);
      expect(null, other.callStatic(AUTH, "getDefault", "()" + AUTH));
      expect("loopback", read(open(vm, url + "/auth")));
      expect(1, prompts.get());
      expect(418, open(vm, url + "/jump").getResponseCode());
      vm.net.map("mapped.example.test=127.0.0.1:" + server.getAddress().getPort());
      expect(401, open(vm, "http://mapped.example.test/auth").getResponseCode());
      expect(1, prompts.get());
      expect(401, open(other, url + "/auth").getResponseCode());
      AtomicInteger declined = new AtomicInteger();
      set(other, AUTH, new Authenticator() {
        @Override protected PasswordAuthentication getPasswordAuthentication() {
          declined.incrementAndGet();
          return null;
        }
      });
      expect(401, open(other, url + "/auth").getResponseCode());
      expect(1, declined.get());
      other.net.inspector.configure(true, 16);
      expect(401, open(other, url + "/auth").getResponseCode());
      expect(2, declined.get());
      set(vm, AUTH, null);
      expect(401, open(vm, url + "/auth").getResponseCode());
      expect(1, prompts.get());
      Vm plain = guest();
      set(plain, CACHE, cache);
      expect("Cached", open(plain, url + "/cache").getResponseMessage());
      set(plain, CACHE, null);
      set(plain, AUTH, app);
      expect("loopback", read(open(plain, url + "/auth")));
      expect(2, prompts.get()); // same callback object, separate JDK auth cache
      expect(hostAuth, Authenticator.getDefault());
      expect(hostCache, ResponseCache.getDefault());
      set(vm, AUTH, app);
      server.stop(0);
      try {
        open(vm, url + "/refused").getResponseCode();
        throw new AssertionError("expected a refused connection");
      } catch (ConnectException expected) {}
      Connectivity.command(vm, "save");
      String text = Files.readString(har);
      expect(true, text.contains("ConnectException"));
      Vm replay = guest();
      HarReplay.install(replay, HarReplay.load(har, HarFile.MatchConfig.DEFAULT, HarReplay.UnmatchedPolicy.FAIL, null));
      HttpURLConnection jump = open(replay, url + "/jump");
      jump.setInstanceFollowRedirects(false);
      expect(302, jump.getResponseCode());
      expect("/mock", jump.getHeaderField("Location"));
      expect(true, text.contains("/auth"));
      expect(false, text.contains(token) || text.contains("synthetic"));
      System.out.println("GuestHttpCallbacksTest passed");
    } finally {
      server.stop(0);
      Files.deleteIfExists(har);
    }
  }
}
