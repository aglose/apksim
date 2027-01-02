package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Per-VM network inspector (`--network-inspect`, `--network-inspect-rules`, `network rule`, `network detail`).
 * Mirrors Robolectric's dev.apksim.net.Inspector command protocol, JSON schemas, and rule matching semantics.
 */
final class GuestInspector {
  static final int KEEP = 300;
  static final int BODY_MAX = 256 * 1024;
  static final int RULE_BODY_MAX = 512 * 1024;
  static final long DETAILS_BYTES = 32L << 20;
  static final int URL_SHOWN = 1500;
  static final int MAX_RULES = 32;
  static final int MAX_RULES_LIMIT = 256;
  static final long RULE_BODIES_MAX = 16L << 20;
  static final int RULE_HEADERS_MAX = 20, RULE_HEADER_BYTES = 2048;
  static final int FORWARD_URL_MAX = 2000;
  private static final Set<String> FRAMING_HEADERS = Set.of("content-length", "transfer-encoding", "content-type",
      "connection", "keep-alive", "upgrade", "trailer", "te", "x-apksim-rule");

  volatile boolean on;
  volatile int maxRules = MAX_RULES;

  private final AtomicLong ids = new AtomicLong();
  private final AtomicInteger ruleIds = new AtomicInteger();
  private final ArrayDeque<String> events = new ArrayDeque<>();
  private final Map<Long, Detail> details = new LinkedHashMap<>();
  private long detailBytes;
  private Set<Viewer> viewers = java.util.concurrent.ConcurrentHashMap.newKeySet();
  private volatile List<Rule> rules = List.of();
  private final Object rulesLock = new Object();

  private record Detail(String method, String url, int status, List<Header> reqHeaders, List<Header> respHeaders,
                        byte[] reqBody, boolean reqCut, byte[] respBody, boolean respCut, String version, String error) {
    long size() { return reqBody.length + respBody.length + 1024L; }
  }

  static final class Rule {
    final int id;
    final String method, pattern, type, forward;
    /** How a fail rule ends the request in place of an answer: a key of {@link #FAILURES}, or null. */
    final String fail;
    final boolean rebase, patching;
    final Object patch;
    final int status, latencyMs;
    final byte[] body;
    final List<Header> headers;
    final String[] parts;
    final String host;
    final AtomicInteger hits = new AtomicInteger();

    Rule(int id, String method, String pattern, int status, int latencyMs, String type, byte[] body,
         List<Header> headers, String forward, boolean patching, Object patch, boolean rebase) {
      this(id, method, pattern, status, latencyMs, type, body, headers, forward, patching, patch, rebase, null);
    }

    Rule(int id, String method, String pattern, int status, int latencyMs, String type, byte[] body,
         List<Header> headers, String forward, boolean patching, Object patch, boolean rebase, String fail) {
      this.fail = fail;
      this.id = id;
      this.method = method;
      this.pattern = pattern;
      this.status = status;
      this.latencyMs = latencyMs;
      this.type = type;
      this.body = body;
      this.headers = headers;
      this.forward = forward;
      this.patching = patching;
      this.patch = patch;
      this.rebase = rebase;
      this.parts = pattern.split("\\*", -1);
      this.host = hostOf(pattern);
    }

    static String hostOf(String pattern) {
      int star = pattern.indexOf('*');
      String fixed = star < 0 ? pattern : pattern.substring(0, star);
      int at = fixed.indexOf("://");
      if (at < 0 || star >= 0 && !(fixed.startsWith("http://") || fixed.startsWith("https://"))) return null;
      String rest = fixed.substring(at + 3);
      int slash = rest.indexOf('/');
      if (slash <= 0) return null;
      String authority = rest.substring(0, slash);
      if (authority.indexOf('@') >= 0) authority = authority.substring(authority.lastIndexOf('@') + 1);
      if (authority.startsWith("[")) {
        int close = authority.indexOf(']');
        return close < 0 ? null : authority.substring(1, close).toLowerCase(Locale.ROOT);
      }
      int colon = authority.indexOf(':');
      if (colon >= 0) authority = authority.substring(0, colon);
      return authority.matches("[A-Za-z0-9._-]+") ? authority.toLowerCase(Locale.ROOT) : null;
    }

    boolean test(String url) {
      if (parts.length == 1) return url.contains(pattern);
      String first = parts[0], last = parts[parts.length - 1];
      if (!url.startsWith(first) || url.length() < first.length() + last.length() || !url.endsWith(last)) return false;
      int at = first.length(), end = url.length() - last.length();
      for (int i = 1; i < parts.length - 1; i++) {
        int found = parts[i].isEmpty() ? at : url.indexOf(parts[i], at);
        if (found < 0 || found + parts[i].length() > end) return false;
        at = found + parts[i].length();
      }
      return true;
    }

    boolean answers() { return status > 0 || forward != null || fail != null; }

    String json() {
      return "{\"id\":" + id + ",\"method\":" + q(method) + ",\"pattern\":" + q(pattern) + ",\"status\":" + status
          + ",\"latencyMs\":" + latencyMs + ",\"type\":" + q(type) + ",\"bytes\":" + body.length
          + (forward == null ? "" : ",\"forward\":" + q(forward) + (rebase ? ",\"rebase\":true" : ""))
          + (patching ? ",\"patch\":true" : "")
          + (fail == null ? "" : ",\"fail\":" + q(fail))
          + (headers.isEmpty() ? "" : ",\"headers\":" + headersJson(headers))
          + ",\"hits\":" + hits.get() + "}";
    }
  }

  /** What a fail rule can do to a request, and what its row says became of it. */
  static final Map<String, String> FAILURES = Map.of(
      "reset", "a rule reset the connection",
      "eof", "a rule closed the connection without an answer",
      "timeout", "a rule left the request without an answer until the app gave up");

  void configure(boolean enable, int limit) {
    on = enable;
    maxRules = Math.max(1, Math.min(MAX_RULES_LIMIT, limit));
  }

  boolean hasRules() { return on && !rules.isEmpty(); }

  boolean concerns(String host) {
    if (!on || host == null) return false;
    String h = host.toLowerCase(Locale.ROOT);
    for (Rule r : rules) if (r.host == null || r.host.equals(h)) return true;
    return false;
  }

  boolean answers(String host) {
    if (!on || host == null) return false;
    String h = host.toLowerCase(Locale.ROOT);
    for (Rule r : rules) if (r.answers() && (r.host == null || r.host.equals(h))) return true;
    return false;
  }

  boolean answers(String method, String url) {
    Rule rule = find(method, url);
    return rule != null && rule.answers();
  }

  Rule match(String method, String url) {
    Rule rule = find(method, url);
    if (rule != null) rule.hits.incrementAndGet();
    return rule;
  }

  /** The rule that a request would have. {@link #match} is for one that is made, and a hit of it. */
  Rule find(String method, String url) {
    if (!on) return null;
    for (Rule r : rules) {
      if ((r.method.equals("*") || r.method.equalsIgnoreCase(method)) && r.test(url)) {
        return r;
      }
    }
    return null;
  }

  void exchange(HarFile.Entry e, Set<String> redact, int ruleId, long addedMs, boolean forwarded, String patch) {
    if (!on) return;
    String type = e.header(e.respHeaders, "Content-Type");
    byte[] shown = e.status == 0 && e.error != null && (e.respBody == null || e.respBody.length == 0)
        ? e.error.getBytes(StandardCharsets.UTF_8) : (e.respBody == null ? new byte[0] : e.respBody);
    long reqBytes = e.reqBody == null ? 0 : e.reqBody.length;
    // A body too big to keep has only its Content-Length to say how big; without one the size is unknown (-1).
    long respBytes = e.respBody == null ? 0 : e.respBody.length;
    if (e.truncated || e.redirectBodyTruncated) {
      String length = e.header(e.respHeaders, "Content-Length");
      respBytes = length != null && length.strip().matches("[0-9]{1,18}") ? Long.parseLong(length.strip()) : -1;
    }
    boolean longUrl = e.url.length() > URL_SHOWN;
    String url = longUrl ? e.url.substring(0, URL_SHOWN) + "\u2026" : e.url;
    String rest = ",\"t\":" + e.wallMs + ",\"method\":" + q(e.method) + ",\"url\":" + q(url)
        + (longUrl ? ",\"urlCut\":true" : "") + ",\"status\":" + e.status + ",\"ms\":" + (e.timeMs + addedMs)
        + ",\"reqBytes\":" + reqBytes + ",\"respBytes\":" + respBytes
        + (type == null ? "" : ",\"type\":" + q(type))
        + (ruleId > 0 ? ",\"rule\":" + ruleId : "")
        + (forwarded ? ",\"forwarded\":true" : "")
        + ("HTTP/1.1".equals(e.httpVersion) ? "" : ",\"http\":" + q(e.httpVersion))
        + (e.error == null ? "" : ",\"error\":" + q(e.error))
        + (patch == null ? "" : patch.isEmpty() ? ",\"patched\":true" : ",\"patchSkipped\":" + q(patch))
        + (addedMs > 0 ? ",\"addedMs\":" + addedMs : "") + "}";
    Detail d = new Detail(e.method, e.url, e.status, redactHeaders(e.reqHeaders, redact), redactHeaders(e.respHeaders, redact),
        cut(e.reqBody), e.reqTruncated || big(e.reqBody), cut(shown), e.truncated || e.redirectBodyTruncated || big(shown), e.httpVersion, e.error);
    synchronized (events) {
      long id = ids.incrementAndGet(); // here, so they are numbered in the order they are told in
      String line = "{\"id\":" + id + rest;
      events.addLast(line);
      while (events.size() > KEEP) events.removeFirst();
      synchronized (details) {
        details.put(id, d);
        detailBytes += d.size();
        while (details.size() > KEEP || (detailBytes > DETAILS_BYTES && details.size() > 1)) {
          var it = details.entrySet().iterator();
          detailBytes -= it.next().getValue().size();
          it.remove();
        }
      }
      for (Viewer v : viewers) v.offer(line);
    }
  }

  /** `network exchanges [AFTER_ID]`: the remembered exchanges as `netwatch` tells them, those after that one, as a JSON array. */
  String exchangesCommand(String[] a) {
    if (!on) return "error: the network inspector is off (--network-inspect)";
    if (a.length > 2 || a.length == 2 && !a[1].matches("[0-9]{1,18}")) return "error: network exchanges [AFTER_ID]";
    long after = a.length == 2 ? Long.parseLong(a[1]) : 0;
    StringBuilder b = new StringBuilder("[");
    synchronized (events) {
      long id = ids.get() - events.size(); // the last of them has the last number
      for (String line : events) if (++id > after) b.append(b.length() > 1 ? "," : "").append(line);
    }
    return b.append(']').toString();
  }

  /** One `netwatch` connection: a bounded queue its own thread writes out. One that stops reading is closed, never waited for. */
  private static final class Viewer {
    final java.util.concurrent.ArrayBlockingQueue<String> queue = new java.util.concurrent.ArrayBlockingQueue<>(KEEP * 2);
    final java.net.Socket socket;
    volatile boolean dead;

    Viewer(java.net.Socket socket) { this.socket = socket; }

    void offer(String line) {
      if (dead || queue.offer(line)) return;
      dead = true;
      try { socket.close(); } catch (IOException ignored) {}
    }
  }

  /** `netwatch`: this connection hears of each exchange, the remembered ones first, until its other end closes it. */
  void watch(java.net.Socket s, java.io.BufferedReader in, java.io.PrintWriter out) {
    if (!on) {
      out.println("error: the network inspector is off (--network-inspect)");
      return;
    }
    out.println("ok netwatch");
    Viewer v = new Viewer(s);
    synchronized (events) {
      for (String line : events) v.queue.offer(line);
      viewers.add(v);
    }
    Thread writer = new Thread(() -> {
      try {
        while (!v.dead) {
          out.println(v.queue.take());
          if (out.checkError()) v.dead = true;
        }
      } catch (InterruptedException closed) {
        // its reader ended
      }
    }, "apksim-art-netwatch");
    writer.setDaemon(true);
    writer.start();
    try {
      while (in.readLine() != null) {
        // nothing is expected
      }
    } catch (IOException e) {
      // the watcher went away
    } finally {
      v.dead = true;
      viewers.remove(v);
      writer.interrupt();
    }
  }

  /** The app started again in this process: its watchers go on watching, with the rules and the exchanges they know. */
  void adopt(GuestInspector before) {
    if (before == this || !on) return;
    rules = before.rules;
    ruleIds.set(before.ruleIds.get());
    synchronized (before.events) {
      ids.set(before.ids.get());
      events.addAll(before.events);
      viewers = before.viewers;
      synchronized (before.details) {
        details.putAll(before.details);
        detailBytes = before.detailBytes;
      }
    }
  }

  List<String> eventsSnapshot() {
    synchronized (events) { return List.copyOf(events); }
  }

  private static List<Header> redactHeaders(List<Header> hs, Set<String> redact) {
    if (hs == null || hs.isEmpty()) return List.of();
    List<Header> out = new ArrayList<>(hs.size());
    for (Header h : hs) {
      boolean hide = redact != null && redact.contains(h.name().toLowerCase(Locale.ROOT));
      out.add(hide ? new Header(h.name(), HarFile.REDACTED) : h);
    }
    return List.copyOf(out);
  }

  private static boolean big(byte[] b) { return b != null && b.length > BODY_MAX; }
  private static byte[] cut(byte[] b) { return b == null ? new byte[0] : b.length > BODY_MAX ? Arrays.copyOf(b, BODY_MAX) : b; }

  /** RFC 7386 JSON Merge Patch. */
  @SuppressWarnings("unchecked")
  static byte[] applyPatch(byte[] targetBytes, Object patch) {
    if (targetBytes == null || targetBytes.length == 0) return null;
    try {
      Object target = BrowserJson.parse(new String(targetBytes, StandardCharsets.UTF_8));
      Object merged = merge(target, patch);
      return BrowserJson.write(merged).getBytes(StandardCharsets.UTF_8);
    } catch (RuntimeException e) {
      return null;
    }
  }

  @SuppressWarnings("unchecked")
  private static Object merge(Object target, Object patch) {
    if (!(patch instanceof Map<?, ?> pMap)) return patch;
    Map<String, Object> result = new LinkedHashMap<>();
    if (target instanceof Map<?, ?> tMap) {
      tMap.forEach((k, v) -> result.put(String.valueOf(k), v));
    }
    pMap.forEach((k, v) -> {
      String key = String.valueOf(k);
      if (v == null) result.remove(key);
      else result.put(key, merge(result.get(key), v));
    });
    return result;
  }

  static String rebaseUrl(String target, String appUrl) {
    URI t, a;
    try { t = new URI(target); a = new URI(appUrl); }
    catch (URISyntaxException e) { return null; }
    String path = a.getRawPath() == null || a.getRawPath().isEmpty() ? "/" : a.getRawPath();
    String lower = path.toLowerCase(Locale.ROOT);
    if (!path.startsWith("/") || path.contains("\\") || path.contains(";") || path.contains("//")
        || lower.contains("%2e") || lower.contains("%2f") || lower.contains("%5c")) return null;
    if (!path.matches("[\\x21-\\x7e]+")) return null;
    for (String seg : path.split("/", -1)) if (seg.equals(".") || seg.equals("..")) return null;
    String base = t.getRawPath() == null ? "" : t.getRawPath();
    while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
    String q = a.getRawQuery();
    if (q != null && !q.matches("[\\x21-\\x7e]*")) return null;
    String head = target.substring(0, target.length() - (t.getRawPath() == null ? 0 : t.getRawPath().length()));
    return head + base + path + (q == null ? "" : "?" + q);
  }

  String ruleCommand(Vm vm, String[] a) {
    if (!on) return "error: the network inspector is off";
    String sub = a.length > 1 ? a[1] : "list";
    switch (sub) {
      case "list" -> { return listJson(rules); }
      case "max" -> { return String.valueOf(maxRules); }
      case "clear" -> {
        synchronized (rulesLock) { rules = List.of(); }
        Connectivity.reconnect(vm);
        return "ok";
      }
      case "remove" -> {
        if (a.length != 3 || !a[2].matches("[0-9]{1,9}")) return "error: network rule remove ID";
        int id = Integer.parseInt(a[2]);
        synchronized (rulesLock) {
          List<Rule> next = new ArrayList<>(rules);
          if (!next.removeIf(r -> r.id == id)) return "error: no rule " + id;
          rules = List.copyOf(next);
        }
        Connectivity.reconnect(vm);
        return "ok";
      }
      case "add" -> {
        if (a.length != 8 && a.length != 9)
          return "error: network rule add METHOD PATTERN STATUS|forward|patch|fail LATENCY_MS TYPE BODY64|URL64 [HEADERS64]";
        try {
          Rule r;
          synchronized (rulesLock) {
            if (rules.size() >= maxRules) return "error: at most " + maxRules + " rules";
            r = parseRule(a, 2, a.length == 9);
            List<Rule> next = new ArrayList<>(rules);
            next.add(r);
            if (bodies(next) > RULE_BODIES_MAX) return "error: the rules' bodies are at most " + RULE_BODIES_MAX + " bytes together";
            rules = List.copyOf(next);
          }
          Connectivity.reconnect(vm);
          return r.json();
        } catch (IllegalArgumentException e) {
          return "error: " + e.getMessage();
        }
      }
      case "set" -> {
        if (a.length < 3 || !a[2].matches("[0-9]{1,4}"))
          return "error: network rule set COUNT (METHOD PATTERN STATUS LATENCY_MS TYPE BODY64 HEADERS64)...";
        int n = Integer.parseInt(a[2]);
        if (a.length != 3 + 7 * n) return "error: network rule set: " + n + " rules are " + 7 * n + " words, got " + (a.length - 3);
        if (n > maxRules) return "error: at most " + maxRules + " rules";
        List<Rule> next = new ArrayList<>(n);
        for (int i = 0; i < n; i++) {
          try { next.add(parseRule(a, 3 + 7 * i, true)); }
          catch (IllegalArgumentException e) { return "error: rule " + (i + 1) + ": " + e.getMessage(); }
        }
        if (bodies(next) > RULE_BODIES_MAX) return "error: the rules' bodies are at most " + RULE_BODIES_MAX + " bytes together";
        List<Rule> now = List.copyOf(next);
        synchronized (rulesLock) { rules = now; }
        Connectivity.reconnect(vm);
        return listJson(now);
      }
      default -> { return "error: network rule add|set|remove|clear|list|max"; }
    }
  }

  String detailCommand(String[] a) {
    if (!on) return "error: the network inspector is off";
    if (a.length != 2 || !a[1].matches("[0-9]{1,18}")) return "error: network detail ID";
    Detail e;
    synchronized (details) { e = details.get(Long.parseLong(a[1])); }
    if (e == null) return "error: no exchange " + a[1];
    StringBuilder b = new StringBuilder("{\"id\":").append(a[1]).append(",\"method\":").append(q(e.method))
        .append(",\"url\":").append(q(e.url)).append(",\"status\":").append(e.status)
        .append(",\"reqHeaders\":").append(headersJson(e.reqHeaders))
        .append(",\"respHeaders\":").append(headersJson(e.respHeaders));
    if (e.version != null && !e.version.equals("HTTP/1.1")) b.append(",\"http\":").append(q(e.version));
    if (e.error != null) b.append(",\"error\":").append(q(e.error));
    b.append(",\"reqBody\":\"").append(Base64.getEncoder().encodeToString(e.reqBody)).append("\",\"reqCut\":").append(e.reqCut);
    b.append(",\"respBody\":\"").append(Base64.getEncoder().encodeToString(e.respBody)).append("\",\"respCut\":").append(e.respCut);
    return b.append('}').toString();
  }

  private Rule parseRule(String[] a, int at, boolean hasHeaders) {
    if (a[at + 2].equals("forward")) return parseForward(a, at, hasHeaders);
    if (a[at + 2].equals("patch")) return parsePatch(a, at, hasHeaders);
    if (a[at + 2].equals("fail")) return parseFail(a, at, hasHeaders);
    int status, latency;
    try {
      status = Integer.parseInt(a[at + 2]);
      latency = Integer.parseInt(a[at + 3]);
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException("a status and a latency are numbers");
    }
    if (status != 0 && (status < 200 || status > 599)) throw new IllegalArgumentException("a status is 200-599, or 0 to keep the server's answer");
    if (latency < 0 || latency > 60_000) throw new IllegalArgumentException("latency is 0-60000 ms");
    if (status == 0 && latency == 0) throw new IllegalArgumentException("a rule needs a status or a latency");
    if (a[at + 1].isEmpty() || a[at + 1].length() > 300) throw new IllegalArgumentException("the pattern is 1-300 characters");
    String type = a[at + 4].equals("-") ? "application/octet-stream" : a[at + 4];
    if (!type.matches("[A-Za-z0-9.+/;=_-]{1,100}")) throw new IllegalArgumentException("invalid content type");
    byte[] body = a[at + 5].equals("-") ? new byte[0] : Base64.getDecoder().decode(a[at + 5]);
    if (body.length > RULE_BODY_MAX) throw new IllegalArgumentException("a body is at most " + RULE_BODY_MAX + " bytes");
    if (!(a[at].equals("*") || a[at].matches("[A-Za-z]{3,10}"))) throw new IllegalArgumentException("invalid method");
    List<Header> hs = hasHeaders ? parseHeaders(a[at + 6]) : List.of();
    return new Rule(ruleIds.incrementAndGet(), a[at].toUpperCase(Locale.ROOT), a[at + 1], status, latency, type, body, hs, null, false, null, false);
  }

  private Rule parseForward(String[] a, int at, boolean hasHeaders) {
    int latency;
    try { latency = Integer.parseInt(a[at + 3]); }
    catch (NumberFormatException e) { throw new IllegalArgumentException("a latency is a number"); }
    if (latency < 0 || latency > 60_000) throw new IllegalArgumentException("latency is 0-60000 ms");
    if (a[at + 1].isEmpty() || a[at + 1].length() > 300) throw new IllegalArgumentException("the pattern is 1-300 characters");
    if (!(a[at].equals("*") || a[at].matches("[A-Za-z]{3,10}"))) throw new IllegalArgumentException("invalid method");
    boolean rebase = a[at + 4].equals("rebase");
    if (!(a[at + 4].equals("-") || rebase) || hasHeaders && !a[at + 6].equals("-"))
      throw new IllegalArgumentException("a forward rule has no content type or headers (- or rebase)");
    String url = a[at + 5].equals("-") ? "" : new String(Base64.getDecoder().decode(a[at + 5]), StandardCharsets.UTF_8);
    if (url.isEmpty() || url.length() > FORWARD_URL_MAX || !url.matches("[\\x21-\\x7e]+"))
      throw new IllegalArgumentException("invalid forward target URL");
    URI u;
    try { u = new URI(url); } catch (URISyntaxException e) { throw new IllegalArgumentException("a forward target is an http(s) URL"); }
    String scheme = u.getScheme() == null ? "" : u.getScheme().toLowerCase(Locale.ROOT);
    if (!(scheme.equals("http") || scheme.equals("https")) || u.getHost() == null || u.getHost().isEmpty()
        || u.getRawUserInfo() != null || u.getRawFragment() != null)
      throw new IllegalArgumentException("a forward target is an http(s) URL without user info or fragment");
    if (rebase && url.indexOf('?') >= 0) throw new IllegalArgumentException("a rebase target has no query");
    return new Rule(ruleIds.incrementAndGet(), a[at].toUpperCase(Locale.ROOT), a[at + 1], 0, latency, "-", new byte[0], List.of(), url, false, null, rebase);
  }

  private Rule parseFail(String[] a, int at, boolean hasHeaders) {
    int latency;
    try { latency = Integer.parseInt(a[at + 3]); }
    catch (NumberFormatException e) { throw new IllegalArgumentException("a latency is a number"); }
    if (latency < 0 || latency > 60_000) throw new IllegalArgumentException("latency is 0-60000 ms");
    if (a[at + 1].isEmpty() || a[at + 1].length() > 300) throw new IllegalArgumentException("the pattern is 1-300 characters");
    if (!(a[at].equals("*") || a[at].matches("[A-Za-z]{3,10}"))) throw new IllegalArgumentException("invalid method");
    String how = a[at + 4];
    if (!FAILURES.containsKey(how)) throw new IllegalArgumentException("a request fails by reset, eof or timeout");
    if (!a[at + 5].equals("-") || hasHeaders && !a[at + 6].equals("-")) throw new IllegalArgumentException("a fail rule has no body or headers (-)");
    return new Rule(ruleIds.incrementAndGet(), a[at].toUpperCase(Locale.ROOT), a[at + 1], 0, latency, "-", new byte[0], List.of(), null, false, null, false, how);
  }

  private Rule parsePatch(String[] a, int at, boolean hasHeaders) {
    int latency;
    try { latency = Integer.parseInt(a[at + 3]); }
    catch (NumberFormatException e) { throw new IllegalArgumentException("a latency is a number"); }
    if (latency < 0 || latency > 60_000) throw new IllegalArgumentException("latency is 0-60000 ms");
    if (a[at + 1].isEmpty() || a[at + 1].length() > 300) throw new IllegalArgumentException("the pattern is 1-300 characters");
    if (!(a[at].equals("*") || a[at].matches("[A-Za-z]{3,10}"))) throw new IllegalArgumentException("invalid method");
    if (!a[at + 4].equals("-") && !a[at + 4].matches("[A-Za-z0-9.+/;=_-]{1,100}")) throw new IllegalArgumentException("invalid content type");
    if (hasHeaders && !a[at + 6].equals("-")) throw new IllegalArgumentException("a patch rule has no headers (-)");
    if (a[at + 5].equals("-")) throw new IllegalArgumentException("a patch rule needs a patch (BODY64)");
    byte[] body = Base64.getDecoder().decode(a[at + 5]);
    if (body.length > RULE_BODY_MAX) throw new IllegalArgumentException("a body is at most " + RULE_BODY_MAX + " bytes");
    Object doc = BrowserJson.parse(new String(body, StandardCharsets.UTF_8));
    return new Rule(ruleIds.incrementAndGet(), a[at].toUpperCase(Locale.ROOT), a[at + 1], 0, latency,
        "application/merge-patch+json", body, List.of(), null, true, doc, false);
  }

  private static List<Header> parseHeaders(String token) {
    if (token.equals("-")) return List.of();
    String text = new String(Base64.getDecoder().decode(token), StandardCharsets.ISO_8859_1);
    List<Header> out = new ArrayList<>();
    int bytes = 0;
    for (String line : text.split("\n")) {
      if (line.isBlank()) continue;
      int colon = line.indexOf(':');
      if (colon < 1) throw new IllegalArgumentException("a header is Name: value");
      String name = line.substring(0, colon), value = line.substring(colon + 1).strip();
      if (!name.matches("[A-Za-z0-9!#$%&'*+.^_`|~-]{1,64}")) throw new IllegalArgumentException("invalid header name: " + name);
      String lower = name.toLowerCase(Locale.ROOT);
      if (FRAMING_HEADERS.contains(lower) || lower.startsWith("proxy-")) throw new IllegalArgumentException("a rule cannot set " + name);
      if (!value.matches("[\\t\\x20-\\x7e]{0,1024}")) throw new IllegalArgumentException("invalid header value");
      bytes += name.length() + value.length();
      out.add(new Header(name, value));
    }
    if (out.size() > RULE_HEADERS_MAX) throw new IllegalArgumentException("at most " + RULE_HEADERS_MAX + " headers");
    if (bytes > RULE_HEADER_BYTES) throw new IllegalArgumentException("headers exceed " + RULE_HEADER_BYTES + " bytes");
    return List.copyOf(out);
  }

  private static long bodies(List<Rule> rs) {
    long n = 0;
    for (Rule r : rs) n += r.body.length;
    return n;
  }

  private static String listJson(List<Rule> rs) {
    StringBuilder b = new StringBuilder("[");
    for (Rule r : rs) b.append(b.length() > 1 ? "," : "").append(r.json());
    return b.append(']').toString();
  }

  private static String headersJson(List<Header> hs) {
    StringBuilder b = new StringBuilder("[");
    for (Header h : hs) b.append(b.length() > 1 ? "," : "").append('[').append(q(h.name())).append(',').append(q(h.value())).append(']');
    return b.append(']').toString();
  }

  static String q(String s) {
    StringBuilder b = new StringBuilder("\"");
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c == '"' || c == '\\') b.append('\\').append(c);
      else if (c < 0x20 || c > 0x7e) b.append(String.format("\\u%04x", (int) c));
      else b.append(c);
    }
    return b.append('"').toString();
  }
}
