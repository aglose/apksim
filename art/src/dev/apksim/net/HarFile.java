package dev.apksim.net;

import java.io.IOException;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.*;

/** HAR 1.2 reader, matcher and writer shared by isolated guest VMs. A cursor belongs to a guest, never to the recording. */
public final class HarFile {
  public static final String REDACTED = "REDACTED";
  public static final String CONNECT_FAILED = "connect failed: ";
  public static final Set<String> DEFAULT_REDACT = Set.of("authorization", "proxy-authorization", "cookie", "set-cookie");
  private static final Set<String> HOP_MATCH = Set.of("connection", "keep-alive", "proxy-connection", "transfer-encoding",
      "te", "trailer", "upgrade", "content-length", "host", "expect");
  /** What a JDK's connection asks for when the app does not say, before JDK 19 and since. */
  public static final String OLD_ACCEPT = "text/html, image/gif, image/jpeg, */*; q=0.2", ACCEPT = "*/*";
  private static final Set<String> HOP_REPLY = Set.of("connection", "transfer-encoding", "x-apksim-replay", "keep-alive", "trailer");

  public record Header(String name, String value) {}
  public record Reply(int status, String reason, List<Header> headers, byte[] body) {}

  public record MatchConfig(Set<String> fields, Set<String> ignoreQuery, Set<String> ignoreHeaders,
                            Set<String> redact, boolean loose, boolean replayMark, boolean recordedTiming) {
    public static final MatchConfig DEFAULT = new MatchConfig(
        Set.of("method", "url", "body"), Set.of(), Set.of(), DEFAULT_REDACT, false, true, false);

    public static Set<String> parseRedact(String spec) {
      Set<String> out = new LinkedHashSet<>(DEFAULT_REDACT);
      if (spec == null || spec.isBlank()) return Set.copyOf(out);
      for (String raw : spec.split(",")) {
        String s = raw.trim().toLowerCase(Locale.ROOT);
        if (s.isEmpty()) continue;
        if (s.startsWith("-")) out.remove(s.substring(1));
        else out.add(s);
      }
      return Set.copyOf(out);
    }

    public static Set<String> parseListLower(String spec) {
      Set<String> out = new LinkedHashSet<>();
      if (spec == null || spec.isBlank()) return Set.of();
      for (String raw : spec.split(",")) {
        String s = raw.trim().toLowerCase(Locale.ROOT);
        if (!s.isEmpty()) out.add(s);
      }
      return Set.copyOf(out);
    }

    public static Set<String> parseNames(String spec) {
      Set<String> out = new LinkedHashSet<>();
      if (spec == null || spec.isBlank()) return Set.of();
      for (String raw : spec.split(",")) {
        String s = raw.trim();
        if (!s.isEmpty()) out.add(s);
      }
      return Set.copyOf(out);
    }
  }

  public record MatchResult(Reply reply, long timeMs, boolean hadRedactedHeader, boolean hadSecretHeader,
                            String closest, String hint) {}

  /** One recorded HTTP exchange (or failed CONNECT). */
  public static final class Entry {
    public long wallMs = System.currentTimeMillis();
    public String started = Instant.ofEpochMilli(wallMs).toString();
    public long timeMs;
    public String method;
    public String url;
    public String httpVersion = "HTTP/1.1";
    public List<Header> reqHeaders = new ArrayList<>();
    public byte[] reqBody;
    public String reqSha;
    public boolean reqTruncated;
    public int status;
    public String statusText = "";
    public List<Header> respHeaders = new ArrayList<>();
    public byte[] respBody = new byte[0];
    public boolean gzip;
    public boolean truncated;
    public boolean redirectBodyTruncated;
    public long connect = -1, send, wait, receive;
    public String error;
    public boolean unfinished;
    public boolean redactedInput;
    public List<Header> secretResp;

    public boolean connectFailed() {
      return "CONNECT".equals(method) && status == 0 && error != null && error.startsWith(CONNECT_FAILED);
    }

    public boolean replayable() {
      return error == null && !unfinished && status >= 200 && !"CONNECT".equals(method) && !truncated;
    }

    public String header(List<Header> hs, String name) {
      for (Header h : hs) if (h.name.equalsIgnoreCase(name)) return h.value;
      return null;
    }
  }

  private static final class Recorded {
    final String method, url, reqSha, key, redactedKey;
    final List<Header> reqHeaders;
    final Reply reply;
    final long timeMs;
    final boolean redactedInput, hadRedactedHeader, hadSecretHeader;

    Recorded(String method, String url, String reqSha, List<Header> reqHeaders, String key, String redactedKey,
             Reply reply, long timeMs, boolean redactedInput, boolean hadRedactedHeader, boolean hadSecretHeader) {
      this.method = method;
      this.url = url;
      this.reqSha = reqSha;
      this.reqHeaders = reqHeaders;
      this.key = key;
      this.redactedKey = redactedKey;
      this.reply = reply;
      this.timeMs = timeMs;
      this.redactedInput = redactedInput;
      this.hadRedactedHeader = hadRedactedHeader;
      this.hadSecretHeader = hadSecretHeader;
    }
  }

  private final MatchConfig config;
  private final Set<String> recordedRedactions = new HashSet<>();
  private final List<Recorded> allEntries = new ArrayList<>();
  private final Map<String, List<Recorded>> byKey = new HashMap<>();
  private final Map<String, List<Recorded>> byRedacted = new HashMap<>();
  private final Map<String, List<String>> failedConnects = new HashMap<>();
  private final Set<String> answeredHosts = new HashSet<>();
  private final Map<String, List<byte[]>> certificates = new HashMap<>();

  public MatchConfig config() { return config; }
  public int entryCount() { return allEntries.size(); }

  /** Match the default engine's method, URL and body policy, including repeated query parameters. */
  static String normalize(String url) { return normalize(url, Set.of()); }

  public static String normalize(String url, Set<String> ignoreQuery) {
    URI u;
    try { u = URI.create(url); } catch (IllegalArgumentException e) { return url; }
    if (u.getHost() == null || u.getScheme() == null) return url;
    String scheme = u.getScheme().toLowerCase(Locale.ROOT);
    int port = u.getPort();
    String result = scheme + "://" + u.getHost().toLowerCase(Locale.ROOT);
    if (port >= 0 && port != (scheme.equals("https") ? 443 : 80)) result += ":" + port;
    result += u.getRawPath() == null || u.getRawPath().isEmpty() ? "/" : u.getRawPath();
    String query = u.getRawQuery();
    if (query == null || query.isEmpty()) return result;
    List<String> fields = new ArrayList<>();
    for (String p : query.split("&")) {
      int eq = p.indexOf('=');
      String rawName = eq < 0 ? p : p.substring(0, eq);
      String decoded;
      try { decoded = URLDecoder.decode(rawName, StandardCharsets.UTF_8); }
      catch (IllegalArgumentException e) { decoded = rawName; }
      if (ignoreQuery != null && ignoreQuery.contains(decoded)) continue;
      fields.add(p);
    }
    Collections.sort(fields);
    return fields.isEmpty() ? result : result + "?" + String.join("&", fields);
  }

  private static String withoutQuery(String url) {
    int q = url.indexOf('?');
    return q < 0 ? url : url.substring(0, q);
  }

  public static String hash(byte[] bytes) {
    try { return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes == null ? new byte[0] : bytes)); }
    catch (NoSuchAlgorithmException e) { throw new AssertionError(e); }
  }

  private static final String EMPTY_SHA = hash(new byte[0]);

  private String key(String method, String url, List<Header> headers, String sha, boolean query, boolean body) {
    StringBuilder k = new StringBuilder();
    if (config.fields.contains("method")) k.append(method.toUpperCase(Locale.ROOT)).append(' ');
    if (config.fields.contains("url")) {
      String norm = normalize(url, config.ignoreQuery);
      k.append(query ? norm : withoutQuery(norm)).append(' ');
    }
    if (body && config.fields.contains("body")) k.append(sha == null ? EMPTY_SHA : sha).append(' ');
    if (config.fields.contains("headers")) {
      List<String> hs = new ArrayList<>();
      for (Header h : headers) {
        String n = h.name.toLowerCase(Locale.ROOT);
        if (HOP_MATCH.contains(n) || config.ignoreHeaders.contains(n)
            || config.redact.contains(n) || recordedRedactions.contains(n)) continue;
        String v = h.value.trim();
        if (n.equals("accept") && (v.equals(ACCEPT) || v.equals(OLD_ACCEPT))) continue; // as good as none, and a connection's own to add
        hs.add(n.length() + ":" + n + v.length() + ":" + v);
      }
      Collections.sort(hs);
      for (String h : hs) k.append(h).append(';');
    }
    return k.toString();
  }

  private List<String> queryDiff(String recorded, String now) {
    Map<String, List<String>> a = parseQuery(recorded), b = parseQuery(now);
    if (a == null || b == null || !a.keySet().equals(b.keySet())) return null;
    List<String> out = new ArrayList<>();
    for (var entry : a.entrySet()) {
      List<String> other = b.get(entry.getKey());
      if (other.size() != entry.getValue().size()) return null;
      if (!other.equals(entry.getValue())) out.add(entry.getKey());
    }
    return out;
  }

  private Map<String, List<String>> parseQuery(String url) {
    String q;
    try { q = URI.create(url).getRawQuery(); }
    catch (IllegalArgumentException e) { return null; }
    Map<String, List<String>> out = new TreeMap<>();
    if (q == null || q.isEmpty()) return out;
    for (String p : q.split("&")) {
      int eq = p.indexOf('=');
      String name;
      try { name = URLDecoder.decode(eq < 0 ? p : p.substring(0, eq), StandardCharsets.UTF_8); }
      catch (IllegalArgumentException e) { name = eq < 0 ? p : p.substring(0, eq); }
      if (config.ignoreQuery.contains(name)) continue;
      out.computeIfAbsent(name, k -> new ArrayList<>()).add(eq < 0 ? "" : p.substring(eq + 1));
    }
    for (List<String> v : out.values()) Collections.sort(v);
    return out;
  }

  private static String hostPort(String url) {
    try {
      URI u = URI.create(url);
      if (u.getHost() == null || u.getScheme() == null) return null;
      int port = u.getPort() > 0 ? u.getPort() : u.getScheme().equalsIgnoreCase("https") ? 443 : 80;
      return u.getHost().toLowerCase(Locale.ROOT) + ":" + port;
    } catch (IllegalArgumentException e) {
      return null;
    }
  }

  public final class Cursor {
    private final Map<Recorded, Integer> served = new IdentityHashMap<>();
    private final Map<String, Integer> failedIndex = new HashMap<>();

    public synchronized Reply request(String method, String url, byte[] body) {
      return match(method, url, List.of(), body).reply();
    }

    public synchronized String connectFailure(String host, int port) {
      String hp = host.toLowerCase(Locale.ROOT) + ":" + port;
      if (answeredHosts.contains(hp)) return null;
      List<String> list = failedConnects.get(hp);
      if (list == null || list.isEmpty()) return null;
      int i = failedIndex.getOrDefault(hp, 0);
      if (i + 1 < list.size()) failedIndex.put(hp, i + 1);
      return list.get(i);
    }

    private Recorded nextOf(List<Recorded> list) {
      if (list == null || list.isEmpty()) return null;
      for (Recorded r : list) if (served.getOrDefault(r, 0) == 0) return r;
      return list.get(list.size() - 1);
    }

    private MatchResult serve(Recorded r) {
      served.merge(r, 1, Integer::sum);
      return new MatchResult(r.reply, r.timeMs, r.hadRedactedHeader, r.hadSecretHeader, null, null);
    }

    public synchronized MatchResult match(String method, String url, List<Header> reqHeaders, byte[] body) {
      List<Header> hs = reqHeaders == null ? List.of() : reqHeaders;
      String sha = hash(body);
      String k = key(method, url, hs, sha, true, true);
      Recorded found = nextOf(byKey.get(k));
      if (found != null) return serve(found);
      if (config.fields.contains("body")) {
        found = nextOf(byRedacted.get(key(method, url, hs, null, true, false)));
        if (found != null) return serve(found);
      }
      if (config.loose && config.fields.contains("url")) {
        found = loose(method, url, hs, sha);
        if (found != null) return serve(found);
      }
      String[] detail = closest(method, url, sha);
      return new MatchResult(null, 0, false, false, detail[0], detail[1]);
    }

    private Recorded loose(String method, String url, List<Header> hs, String sha) {
      String want = key(method, url, hs, sha, false, true);
      String wantNoBody = key(method, url, hs, null, false, false);
      Recorded best = null;
      int bestDiff = Integer.MAX_VALUE;
      for (Recorded r : allEntries) {
        boolean same = r.redactedInput
            ? key(r.method, r.url, r.reqHeaders, null, false, false).equals(wantNoBody)
            : key(r.method, r.url, r.reqHeaders, r.reqSha, false, true).equals(want);
        if (!same) continue;
        List<String> d = queryDiff(r.url, url);
        if (d == null || d.isEmpty()) continue;
        if (best == null || d.size() < bestDiff
            || d.size() == bestDiff && served.getOrDefault(best, 0) > 0 && served.getOrDefault(r, 0) == 0) {
          best = r;
          bestDiff = d.size();
        }
      }
      return best;
    }

    private String[] closest(String method, String url, String sha) {
      URI want;
      try { want = URI.create(url); } catch (IllegalArgumentException e) { return new String[]{null, null}; }
      if (want.getHost() == null) return new String[]{null, null};
      Recorded best = null;
      int bestScore = -1;
      for (Recorded r : allEntries) {
        URI u;
        try { u = URI.create(r.url); } catch (IllegalArgumentException e) { continue; }
        if (u.getHost() == null || !u.getHost().equalsIgnoreCase(want.getHost())) continue;
        int score = 8 + (r.method.equalsIgnoreCase(method) ? 16 : 0);
        if (Objects.equals(u.getRawPath(), want.getRawPath())) {
          score += 32;
          if (queryDiff(r.url, url) != null) score += 4;
          if (r.reqSha.equals(sha)) score += 2;
        }
        if (score > bestScore) { bestScore = score; best = r; }
      }
      if (best == null) return new String[]{null, null};
      List<String> diffs = new ArrayList<>();
      boolean methodSame = best.method.equalsIgnoreCase(method);
      if (!methodSame) diffs.add("method " + best.method + " recorded");
      String a = normalize(best.url, config.ignoreQuery), b = normalize(url, config.ignoreQuery);
      boolean urlSame = a.equals(b);
      List<String> names = null;
      if (!urlSame) {
        boolean samePath = withoutQuery(a).equals(withoutQuery(b));
        names = samePath ? queryDiff(best.url, url) : null;
        if (names != null && names.isEmpty()) names = null;
        diffs.add(!samePath ? "path differs" : "query differs: " + (a.indexOf('?') < 0 ? "none" : a.substring(a.indexOf('?') + 1)) + " recorded"
            + (names == null ? "" : " (only the value" + (names.size() == 1 ? "" : "s") + " of " + String.join(", ", names) + ")"));
      }
      boolean bodySame = !config.fields.contains("body") || best.reqSha.equals(sha) || best.redactedInput;
      if (!bodySame) diffs.add("body differs: " + best.reqSha.substring(0, 8) + ".. recorded, " + sha.substring(0, 8) + ".. now");
      if (diffs.isEmpty() && config.fields.contains("headers")) diffs.add("headers differ");
      String summary = best.method + " " + best.url + (diffs.isEmpty() ? "" : " (" + String.join("; ", diffs) + ")");
      String hint = methodSame && !config.fields.contains("headers") && bodySame && names != null
          ? "--network-ignore-query " + String.join(",", names) + " matches it" : null;
      return new String[]{summary, hint};
    }
  }

  public List<byte[]> certificates(String host) {
    return certificates.getOrDefault(host.toLowerCase(Locale.ROOT), List.of());
  }

  /**
   * Whether another tool's HAR holds a body decoded although its headers name an encoding, as a browser's does. Some keep
   * gzip as it came, which its first bytes tell. The default engine's Recording.decoded is the same.
   */
  private static boolean decoded(String encoding, byte[] body) {
    String e = encoding.strip();
    if (e.isEmpty() || e.equalsIgnoreCase("identity") || body.length == 0) return false;
    return !e.equalsIgnoreCase("gzip") || body.length < 2 || body[0] != 0x1f || body[1] != (byte) 0x8b;
  }

  private static byte[] body(Map<?, ?> part, String encoding) {
    if (part == null || part.get("text") == null) return new byte[0];
    String text = (String) part.get("text");
    return "base64".equals(part.get(encoding)) ? Base64.getDecoder().decode(text) : text.getBytes(StandardCharsets.UTF_8);
  }

  private static String field(Object value) {
    String s = (String) Objects.requireNonNull(value);
    if (s.contains("\r") || s.contains("\n")) throw new IllegalArgumentException("newline in HAR field");
    return s;
  }

  public static Path secretsPath(Path har) {
    return har.resolveSibling(har.getFileName() + ".secrets");
  }

  private static String secretKey(String method, String url, String started) {
    return method + " " + url + " " + (started == null ? "" : started);
  }

  @SuppressWarnings("unchecked")
  private static Map<String, List<Header>> loadSecrets(Path har) {
    Path file = secretsPath(har);
    if (!Files.isRegularFile(file)) return Map.of();
    try {
      Map<String, Object> root = (Map<String, Object>) Json.parse(Files.readString(file));
      Map<String, List<Header>> out = new HashMap<>();
      Object list = root.get("entries");
      if (list instanceof List<?> entries) {
        for (Object item : entries) {
          Map<?, ?> m = (Map<?, ?>) item;
          String k = secretKey(String.valueOf(m.get("method")), String.valueOf(m.get("url")), String.valueOf(m.get("startedDateTime")));
          List<Header> hs = new ArrayList<>();
          if (m.get("responseHeaders") instanceof List<?> rh) {
            for (Object h : rh) {
              Map<?, ?> hm = (Map<?, ?>) h;
              hs.add(new Header(field(hm.get("name")), field(hm.get("value"))));
            }
          }
          if (!hs.isEmpty()) out.put(k, List.copyOf(hs));
        }
      }
      return out;
    } catch (Exception bad) {
      System.err.println("[apksim] network replay: cannot read " + file + " (" + bad + "): answers are replayed without their redacted headers");
      return Map.of();
    }
  }

  private HarFile(Map<?, ?> log, MatchConfig config, Map<String, List<Header>> secrets) {
    this.config = config;
    // Ours says which bodies it decoded (_apksimGzip) and keeps the rest as they came.
    boolean ours = log.get("creator") instanceof Map<?, ?> by && "apksim".equals(by.get("name"));
    if (log.get("_apksimRedacted") instanceof List<?> list) {
      for (Object o : list) if (o instanceof String s) recordedRedactions.add(s.toLowerCase(Locale.ROOT));
    }
    if (log.get("_apksimCertificates") instanceof Map<?, ?> hosts) {
      hosts.forEach((host, chain) -> {
        List<byte[]> bytes = new ArrayList<>();
        for (Object data : (List<?>) chain) bytes.add(Base64.getDecoder().decode((String) data));
        certificates.put(field(host).toLowerCase(Locale.ROOT), List.copyOf(bytes));
      });
    }
    for (Object item : (List<?>) log.get("entries")) {
      Map<?, ?> entry = (Map<?, ?>) item;
      Map<?, ?> req = (Map<?, ?>) entry.get("request"), resp = (Map<?, ?>) entry.get("response");
      String method = field(req.get("method")), rawUrl = field(req.get("url"));
      Object err = entry.get("_apksimError");
      if (method.equals("CONNECT") && err instanceof String msg && msg.startsWith(CONNECT_FAILED)) {
        failedConnects.computeIfAbsent(rawUrl.toLowerCase(Locale.ROOT), k -> new ArrayList<>())
            .add(msg.substring(CONNECT_FAILED.length()));
        continue;
      }
      String hp = hostPort(rawUrl);
      if (hp != null) answeredHosts.add(hp);
      if (err != null || Boolean.TRUE.equals(entry.get("_apksimUnfinished")) || method.equals("CONNECT")) continue;
      int status = ((Number) resp.get("status")).intValue();
      if (status < 200) continue;
      Map<?, ?> content = (Map<?, ?>) resp.get("content"), post = (Map<?, ?>) req.get("postData");
      if (content != null && Boolean.TRUE.equals(content.get("_apksimTruncated"))) continue;
      List<Header> reqHeaders = new ArrayList<>();
      if (req.get("headers") instanceof List<?> fields) {
        for (Object h : fields) {
          Map<?, ?> header = (Map<?, ?>) h;
          String name = field(header.get("name")), value = field(header.get("value"));
          if (REDACTED.equals(value)) recordedRedactions.add(name.toLowerCase(Locale.ROOT));
          reqHeaders.add(new Header(name, value));
        }
      }
      String sha = post != null && Boolean.TRUE.equals(post.get("_apksimTruncated"))
          ? field(req.get("_bodySha256")) : hash(body(post, "_encoding"));
      byte[] answer = body(content, "encoding");
      String started = entry.get("startedDateTime") instanceof String s ? s : "";
      List<Header> secretHeaders = secrets.getOrDefault(secretKey(method, rawUrl, started), List.of());
      boolean hadRedacted = false;
      boolean hadSecret = !secretHeaders.isEmpty();
      List<Header> headers = new ArrayList<>();
      if (resp.get("headers") instanceof List<?> fields) for (Object h : fields) {
        Map<?, ?> header = (Map<?, ?>) h;
        String name = field(header.get("name")), value = field(header.get("value"));
        if (REDACTED.equals(value)) { hadRedacted = true; continue; }
        String lower = name.toLowerCase(Locale.ROOT);
        if (HOP_REPLY.contains(lower)) continue;
        if (lower.equals("content-length") && !method.equals("HEAD")) continue;
        // Decoded by the recorder. Serve identity bytes with the new length.
        if (lower.equals("content-encoding") && content != null &&
            (Boolean.TRUE.equals(content.get("_apksimGzip")) || Boolean.TRUE.equals(content.get("_apksimRedirectBodyTruncated")) || !ours && decoded(value, answer))) continue;
        headers.add(new Header(name, value));
      }
      headers.addAll(secretHeaders);
      if (!method.equals("HEAD")) headers.add(new Header("Content-Length", String.valueOf(answer.length)));
      if (config.replayMark) headers.add(new Header("X-Apksim-Replay", "recorded"));
      String reason = resp.get("statusText") == null ? "" : field(resp.get("statusText"));
      long timeMs = entry.get("time") instanceof Number n ? Math.max(0L, n.longValue()) : 0L;
      Reply reply = new Reply(status, reason, List.copyOf(headers), method.equals("HEAD") ? new byte[0] : answer);
      boolean redactedInput = Boolean.TRUE.equals(entry.get("_apksimRedactedInput"));
      String k = key(method, rawUrl, reqHeaders, sha, true, true);
      String rk = redactedInput ? key(method, rawUrl, reqHeaders, null, true, false) : null;
      Recorded rec = new Recorded(method, rawUrl, sha, List.copyOf(reqHeaders), k, rk, reply, timeMs, redactedInput, hadRedacted, hadSecret);
      allEntries.add(rec);
      byKey.computeIfAbsent(k, ignored -> new ArrayList<>()).add(rec);
      if (rk != null) byRedacted.computeIfAbsent(rk, ignored -> new ArrayList<>()).add(rec);
    }
  }

  public static HarFile read(Path path) throws IOException {
    return read(path, MatchConfig.DEFAULT);
  }

  public static HarFile read(Path path, MatchConfig config) throws IOException {
    try {
      Map<?, ?> root = (Map<?, ?>) Json.parse(Files.readString(path));
      return new HarFile((Map<?, ?>) root.get("log"), config == null ? MatchConfig.DEFAULT : config, loadSecrets(path));
    } catch (IllegalArgumentException | IllegalStateException | ClassCastException | NullPointerException | IndexOutOfBoundsException e) {
      throw new IOException("Invalid network replay HAR " + path.getFileName(), e);
    }
  }

  // ---- Writing HAR 1.2 ----

  public static String toHarJson(List<Entry> entries, Map<String, List<byte[]>> certificates,
                                 Set<String> redact, List<Map<String, Object>> notKept) {
    Set<String> red = redact == null ? DEFAULT_REDACT : redact;
    List<Object> list = new ArrayList<>(entries.size());
    for (Entry e : entries) list.add(entryToHar(e, red));
    Map<String, Object> log = new LinkedHashMap<>();
    log.put("version", "1.2");
    log.put("creator", Map.of("name", "apksim", "version", "1"));
    log.put("entries", list);
    if (certificates != null && !certificates.isEmpty()) {
      Map<String, Object> certs = new LinkedHashMap<>();
      certificates.forEach((host, chain) -> {
        List<String> encoded = new ArrayList<>(chain.size());
        for (byte[] der : chain) encoded.add(Base64.getEncoder().encodeToString(der));
        certs.put(host, encoded);
      });
      log.put("_apksimCertificates", certs);
    }
    log.put("_apksimRedacted", new ArrayList<>(new TreeSet<>(red)));
    if (notKept != null && !notKept.isEmpty()) {
      Map<String, Object> nk = new LinkedHashMap<>();
      nk.put("count", notKept.size());
      nk.put("requests", notKept);
      log.put("_apksimNotKept", nk);
    }
    Map<String, Object> root = new LinkedHashMap<>();
    root.put("log", log);
    return Json.write(root);
  }

  public static int write(Path path, List<Entry> entries, Map<String, List<byte[]>> certificates,
                          Set<String> redact, List<Map<String, Object>> notKept, boolean writeSecrets) throws IOException {
    if (writeSecrets) saveSecrets(path, entries);
    String json = toHarJson(entries, certificates, redact, notKept);
    Path tmp = path.resolveSibling(path.getFileName() + ".apksim-tmp");
    Files.writeString(tmp, json, StandardCharsets.UTF_8);
    try {
      Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (AtomicMoveNotSupportedException e) {
      Files.move(tmp, path, StandardCopyOption.REPLACE_EXISTING);
    }
    return entries.size();
  }

  private static void saveSecrets(Path har, List<Entry> entries) throws IOException {
    List<Object> list = new ArrayList<>();
    for (Entry e : entries) {
      if (e.secretResp == null || e.secretResp.isEmpty()) continue;
      Map<String, Object> m = new LinkedHashMap<>();
      m.put("method", e.method);
      m.put("url", e.url);
      m.put("startedDateTime", e.started);
      List<Object> hs = new ArrayList<>(e.secretResp.size());
      for (Header h : e.secretResp) hs.add(nv(h.name, h.value));
      m.put("responseHeaders", hs);
      list.add(m);
    }
    Path file = secretsPath(har);
    if (list.isEmpty()) {
      Files.deleteIfExists(file);
      return;
    }
    Map<String, Object> root = new LinkedHashMap<>();
    root.put("comment", "apksim: the values of the headers redacted in " + har.getFileName()
        + ", so a replay can sign the app in again. Private: do not share or commit this file.");
    root.put("entries", list);
    Path tmp = file.resolveSibling(file.getFileName() + ".apksim-tmp");
    Files.deleteIfExists(tmp);
    try {
      Files.createFile(tmp, PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------")));
    } catch (UnsupportedOperationException noPosix) {
      Files.createFile(tmp);
    }
    Files.writeString(tmp, Json.write(root), StandardCharsets.UTF_8);
    try {
      Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (AtomicMoveNotSupportedException e) {
      Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING);
    }
  }

  private static Map<String, Object> nv(String name, String value) {
    Map<String, Object> m = new LinkedHashMap<>();
    m.put("name", name);
    m.put("value", value);
    return m;
  }

  private static List<Object> redactedHeaders(List<Header> hs, Set<String> redact) {
    List<Object> out = new ArrayList<>(hs.size());
    for (Header h : hs) {
      boolean hide = redact.contains(h.name.toLowerCase(Locale.ROOT));
      out.add(nv(h.name, hide ? REDACTED : h.value));
    }
    return out;
  }

  private static String utf8Text(byte[] bytes) {
    if (bytes == null || bytes.length == 0) return "";
    for (byte b : bytes) if (b == 0) return null;
    try {
      return StandardCharsets.UTF_8.newDecoder()
          .onMalformedInput(CodingErrorAction.REPORT)
          .onUnmappableCharacter(CodingErrorAction.REPORT)
          .decode(ByteBuffer.wrap(bytes)).toString();
    } catch (CharacterCodingException e) {
      return null;
    }
  }

  private static Map<String, Object> entryToHar(Entry e, Set<String> redact) {
    Map<String, Object> req = new LinkedHashMap<>();
    req.put("method", e.method);
    req.put("url", e.url);
    req.put("httpVersion", e.httpVersion);
    req.put("cookies", List.of());
    req.put("headers", redactedHeaders(e.reqHeaders, redact));
    List<Object> qs = new ArrayList<>();
    int mark = e.url.indexOf('?');
    int frag = e.url.indexOf('#', Math.max(mark, 0));
    String q = mark < 0 ? null : e.url.substring(mark + 1, frag < 0 ? e.url.length() : frag);
    if (q != null && !q.isEmpty()) {
      for (String p : q.split("&")) {
        int eq = p.indexOf('=');
        try {
          qs.add(nv(URLDecoder.decode(eq < 0 ? p : p.substring(0, eq), StandardCharsets.UTF_8),
              eq < 0 ? "" : URLDecoder.decode(p.substring(eq + 1), StandardCharsets.UTF_8)));
        } catch (IllegalArgumentException bad) {
          qs.add(nv(eq < 0 ? p : p.substring(0, eq), eq < 0 ? "" : p.substring(eq + 1)));
        }
      }
    }
    req.put("queryString", qs);
    if (e.reqBody != null && e.reqBody.length > 0) {
      Map<String, Object> post = new LinkedHashMap<>();
      String mime = e.header(e.reqHeaders, "Content-Type");
      post.put("mimeType", mime == null ? "" : mime);
      String text = e.reqTruncated ? null : utf8Text(e.reqBody);
      if (e.reqTruncated) {
        post.put("text", "");
        post.put("_apksimTruncated", true);
      } else if (text != null) {
        post.put("text", text);
      } else {
        post.put("text", Base64.getEncoder().encodeToString(e.reqBody));
        post.put("_encoding", "base64");
      }
      req.put("postData", post);
      req.put("_bodySha256", e.reqSha != null ? e.reqSha : hash(e.reqBody));
    }
    req.put("headersSize", -1);
    req.put("bodySize", e.reqBody == null ? 0 : e.reqBody.length);

    Map<String, Object> resp = new LinkedHashMap<>();
    resp.put("status", e.status);
    resp.put("statusText", e.statusText == null ? "" : e.statusText);
    resp.put("httpVersion", e.httpVersion);
    resp.put("cookies", List.of());
    resp.put("headers", redactedHeaders(e.respHeaders, redact));
    Map<String, Object> content = new LinkedHashMap<>();
    byte[] rb = e.respBody == null ? new byte[0] : e.respBody;
    content.put("size", rb.length);
    String mime = e.header(e.respHeaders, "Content-Type");
    content.put("mimeType", mime == null ? "" : mime);
    String text = utf8Text(rb);
    if (text != null) {
      content.put("text", text);
    } else {
      content.put("text", Base64.getEncoder().encodeToString(rb));
      content.put("encoding", "base64");
    }
    if (e.gzip) content.put("_apksimGzip", true);
    if (e.redirectBodyTruncated) content.put("_apksimRedirectBodyTruncated", true);
    if (e.truncated) content.put("_apksimTruncated", true);
    resp.put("content", content);
    resp.put("redirectURL", "");
    resp.put("headersSize", -1);
    resp.put("bodySize", rb.length);

    Map<String, Object> timings = new LinkedHashMap<>();
    timings.put("connect", e.connect);
    timings.put("send", e.send);
    timings.put("wait", e.wait);
    timings.put("receive", e.receive);

    Map<String, Object> out = new LinkedHashMap<>();
    out.put("startedDateTime", e.started);
    out.put("time", e.timeMs);
    out.put("request", req);
    out.put("response", resp);
    out.put("cache", Map.of());
    out.put("timings", timings);
    if (e.error != null) out.put("_apksimError", e.error);
    if (e.unfinished) out.put("_apksimUnfinished", true);
    if (e.redactedInput) out.put("_apksimRedactedInput", true);
    return out;
  }
}
