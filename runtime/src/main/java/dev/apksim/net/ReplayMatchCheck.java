package dev.apksim.net;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Checks what a replay does with requests that cannot match their recorded ones byte for byte (docs/replay.md "A
 * session with a sign-in"), on a plain JVM, with a recording written and loaded as a flight recorder's HAR is:
 * left-out input (a typed password) is taken out of the requests that carried it, as written, form-encoded and
 * JSON-escaped, and such an entry answers a request whose body differs; a request that differs from an entry only in
 * query values is unmatched with the option that matches it named, and answered with the loose match on; a failed
 * connect is an entry, fails again in a replay, and not for a host the recording has answers from; and the report
 * counts every entry and every unmatched request. Run by scripts/check-replay-match.sh; exits 1 on any failure.
 */
public final class ReplayMatchCheck {
  private static int failures;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static Recording.Entry entry(long wall, String method, String url, String body, int status) {
    Recording.Entry e = new Recording.Entry();
    e.wallMs = wall;
    e.method = method;
    e.url = url;
    e.reqHeaders = new ArrayList<>();
    e.reqHeaders.add(new String[] {"Content-Length", body == null ? "0" : String.valueOf(body.length())});
    e.reqBody = body == null ? null : body.getBytes(StandardCharsets.UTF_8);
    e.status = status;
    e.respBody = "an answer".getBytes(StandardCharsets.UTF_8);  // answers are kept as they came: only requests are searched
    return e;
  }

  private static String sha(String body) {
    return Recording.sha256(body.getBytes(StandardCharsets.UTF_8));
  }

  private static String text(byte[] b) {
    return b == null ? null : new String(b, StandardCharsets.UTF_8);
  }

  @SuppressWarnings("unchecked")
  public static void main(String[] args) throws Exception {
    byte[] text = "{}".getBytes(StandardCharsets.UTF_8), zipped = {0x1f, (byte) 0x8b, 8};
    check(Recording.decoded("gzip", text) && Recording.decoded("br", text), "a browser's HAR: a decoded body under its Content-Encoding");
    check(!Recording.decoded("gzip", zipped), "a gzip body another tool kept as it was sent stays so");
    check(!Recording.decoded(null, text) && !Recording.decoded("identity", text), "no encoding, nothing to undo");
    for (String by : new String[] {"apksim", "WebInspector"}) {
      Path har = Files.createTempFile("browser", ".har");
      Files.writeString(har, "{\"log\":{\"creator\":{\"name\":\"" + by + "\"},\"entries\":[{\"request\":{\"method\":\"GET\",\"url\":\"https://h.test/p\",\"headers\":[]},"
          + "\"response\":{\"status\":200,\"headers\":[{\"name\":\"Content-Encoding\",\"value\":\"br\"}],\"content\":{\"text\":\"AAEC\",\"encoding\":\"base64\"}}}]}}");
      boolean gzip = Recording.load(har, new Recording.Match(Set.of("method", "url"), Set.of(), Set.of(), Set.of())).entries.get(0).gzip;
      check(gzip == !by.equals("apksim"), by + "'s HAR: a binary body is " + (gzip ? "decoded" : "as it was sent"));
      Files.delete(har);
    }
    Recording.Match match = new Recording.Match(Set.of("method", "url", "body"), Set.of("t"), Set.of(), Set.of());

    // ---- a replay's own password, blanked in what the app sends with the recorded one's length (Net.blank)
    NetEngine.Request sent = new NetEngine.Request();
    sent.method = "POST";
    sent.url = "https://h/v1?p=another%20pass";
    sent.headers.add(new String[] {"Content-Length", "25"});
    sent.body = "{\"password\":\"another pass\"}".getBytes(StandardCharsets.UTF_8);
    sent.bodySha = Recording.sha256(sent.body);
    check(sent.blanked() == sent, "with no kept password a request is itself");
    Net.blank(java.util.List.of(new Net.Blank("another pass", 5)));
    NetEngine.Request bl = sent.blanked();
    check(bl.url.equals("https://h/v1?p=xxxxx") && text(bl.body).equals("{\"password\":\"xxxxx\"}")
        && bl.bodySha.equals(Recording.sha256(bl.body)) && bl.headers.get(0)[1].equals(String.valueOf(bl.body.length)), "a kept password is blanked in URL and body");
    check(text(sent.body).contains("another pass") && sent.url.contains("another"), "and the request itself is as it was");
    Net.blank(java.util.List.of());

    // ---- scrub: every form the text can take in a request
    String secret = "p@ss \"w\" 1+1";
    String x = "x".repeat(secret.length());
    check(("{\"password\":\"" + x + "\"}").equals(text(Recording.scrub("{\"password\":\"p@ss \\\"w\\\" 1+1\"}".getBytes(StandardCharsets.UTF_8), secret))),
        "scrub: JSON-escaped");
    check(("user=ada&password=" + x).equals(text(Recording.scrub("user=ada&password=p%40ss+%22w%22+1%2B1".getBytes(StandardCharsets.UTF_8), secret))),
        "scrub: form-encoded (+ for a space)");
    check(("/login?p=" + x + "&u=1").equals(text(Recording.scrub("/login?p=p%40ss%20%22w%22%201%2B1&u=1".getBytes(StandardCharsets.UTF_8), secret))),
        "scrub: percent-encoded (%20 for a space)");
    check((x + " and " + x).equals(text(Recording.scrub((secret + " and " + secret).getBytes(StandardCharsets.UTF_8), secret))), "scrub: as written, each time");
    check(("{\"p\":\"" + "x".repeat(9) + "\"}").equals(text(Recording.scrub("{\"p\":\"p\\u0026ss\\u003d123\\u00e9\"}".getBytes(StandardCharsets.UTF_8), "p&ss=123\u00e9"))),
        "scrub: \\uXXXX escapes (Gson's & and =, a non-ASCII letter)");
    check("p=xxxxxxxx&u=1".equals(text(Recording.scrub("p=my%20pass!&u=1".getBytes(StandardCharsets.UTF_8), "my pass!"))), "scrub: Uri.encode's form (%20, ! as itself)");
    check("p=xxxxxxxx".equals(text(Recording.scrub("p=p%c3%a9%2fw%40rd1".getBytes(StandardCharsets.UTF_8), "p\u00e9/w@rd1"))), "scrub: lower-case percent hex");
    check(Recording.scrub("{\"q\":\"passport\",\"n\":\"compass\"}".getBytes(StandardCharsets.UTF_8), "pass") == null, "scrub: not inside a longer word");
    check("{\"q\":\"xxxx\"}".equals(text(Recording.scrub("{\"q\":\"pass\"}".getBytes(StandardCharsets.UTF_8), "pass"))), "scrub: a whole word is found");
    check(Recording.scrub("nothing here".getBytes(StandardCharsets.UTF_8), secret) == null, "scrub: null when the text is not there");
    check(Recording.scrub("abc abc".getBytes(StandardCharsets.UTF_8), "abc") == null, "scrub: text under " + Recording.TYPED_MIN + " characters is not looked for");
    byte[] binary = {0, (byte) 0xff, 'h', 'u', 'n', 't', 'e', 'r', (byte) 0xfe};
    byte[] cleaned = Recording.scrub(binary, "hunter");
    check(cleaned != null && cleaned.length == binary.length && cleaned[1] == (byte) 0xff && cleaned[2] == 'x' && cleaned[8] == (byte) 0xfe,
        "scrub: a body that is not text keeps its other bytes");

    for (String[] c : new String[][] {
        {"t=%3Dhunter2&u=1", "t=%3Dxxxxxxx&u=1"},
        {"{\"a\":\"\\u0022hunter2\\u0022\"}", "{\"a\":\"\\u0022xxxxxxx\\u0022\"}"},
        {"a\\nhunter2", "a\\nxxxxxxx"}, {"a\\rhunter2", "a\\rxxxxxxx"}, {"a\\thunter2", "a\\txxxxxxx"},
        {"a\\bhunter2", "a\\bxxxxxxx"}, {"a\\fhunter2", "a\\fxxxxxxx"},
        {"{\"v\":\"{\\\"note\\\":\\\"a\\\\nhunter2\\\"}\"}", "{\"v\":\"{\\\"note\\\":\\\"a\\\\nxxxxxxx\\\"}\"}"},
        {"{\"v\":\"{\\\"q\\\":\\\"p\\\\u003dhunter2\\\"}\"}", "{\"v\":\"{\\\"q\\\":\\\"p\\\\u003dxxxxxxx\\\"}\"}"},
        {"{\"v\":\"{\\\"q\\\":\\\"\\\\u0022hunter2\\\\u0022\\\"}\"}", "{\"v\":\"{\\\"q\\\":\\\"\\\\u0022xxxxxxx\\\\u0022\\\"}\"}"},
        {"{\"v\":\"{\\\"p\\\":\\\"a\\\\thunter2\\\"}\"}", "{\"v\":\"{\\\"p\\\":\\\"a\\\\txxxxxxx\\\"}\"}"}}) {
      check(c[1].equals(text(Recording.scrub(c[0].getBytes(StandardCharsets.UTF_8), "hunter2"))), "scrub: found right after an escape: " + c[0]);
    }
    check(Recording.scrub("3Dhunter2 nhunter2".getBytes(StandardCharsets.UTF_8), "hunter2") == null,
        "scrub: the same letters without % or a backslash are a longer word");
    check("{\"v\":\"{\\\"p\\\":\\\"\\xxxxxxxx\\\"}\"}".equals(
        text(Recording.scrub("{\"v\":\"{\\\"p\\\":\\\"\\\\u0026hunter2\\\"}\"}".getBytes(StandardCharsets.UTF_8), "&hunter2"))),
        "scrub: nested JSON \\uXXXX escape at start of secret is still redacted");
    check("p=xxxx&u=1".equals(text(Recording.scrub("p=abc%25&u=1".getBytes(StandardCharsets.UTF_8), "abc%"))), "scrub: a last % that was encoded leaves nothing behind");

    // ---- scrub: secrets with internal control characters (JSON short escapes, u00xx, percent-encoding)
    for (String[] c : new String[][] {
        {"ab\tcd", "{\"p\":\"ab\\tcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\ncd", "{\"p\":\"ab\\ncd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\rcd", "{\"p\":\"ab\\rcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\bcd", "{\"p\":\"ab\\bcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\fcd", "{\"p\":\"ab\\fcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\u001fcd", "{\"p\":\"ab\\u001fcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\u001fcd", "{\"p\":\"ab\\u001Fcd\"}", "{\"p\":\"xxxxx\"}"},
        {"ab\u0000cd", "{\"p\":\"ab\\u0000cd\"}", "{\"p\":\"xxxxx\"}"},
        {"a\tb\nc\rd\be\ff\u001fg", "{\"p\":\"a\\tb\\nc\\rd\\be\\ff\\u001fg\"}", "{\"p\":\"" + "x".repeat(13) + "\"}"},
        {"a\tb\nc\rd\be\ff\u001fg", "{\"p\":\"a\\u0009b\\u000ac\\rd\\be\\ff\\u001Fg\"}", "{\"p\":\"" + "x".repeat(13) + "\"}"},
        {"\tabcd", "{\"p\":\"\\tabcd\"}", "{\"p\":\"xxxxx\"}"},
        {"\tabcd", "{\"p\":\"\\\\\\tabcd\"}", "{\"p\":\"\\\\xxxxx\"}"},
        {"\\\tabcd", "{\"p\":\"\\\\\\tabcd\"}", "{\"p\":\"xxxxxx\"}"},
        {"ab\tcd", "p=ab%09cd&u=1", "p=xxxxx&u=1"}}) {
      check(c[2].equals(text(Recording.scrub(c[1].getBytes(StandardCharsets.UTF_8), c[0]))),
          "scrub: control escape in " + c[1]);
    }
    check(Recording.scrub("{\"p\":\"ab\\\\tcd\"}".getBytes(StandardCharsets.UTF_8), "ab\tcd") == null,
        "scrub: literal \\\\t in JSON does not match a tab");
    check(Recording.scrub("{\"p\":\"ab\\\\ncd\"}".getBytes(StandardCharsets.UTF_8), "ab\ncd") == null,
        "scrub: literal \\\\n in JSON does not match a newline");
    check(Recording.scrub("{\"p\":\"\\\\tabcd\"}".getBytes(StandardCharsets.UTF_8), "\tabcd") == null,
        "scrub: escaped backslash before tabcd does not match leading tab");
    check(Recording.scrub("{\"p\":\"\\\\tabcd\"}".getBytes(StandardCharsets.UTF_8), "\\\tabcd") == null,
        "scrub: JSON \\\\t does not match backslash plus tab");
    check(Recording.scrub("{\"p\":\"ab\\uZ009cd\"}".getBytes(StandardCharsets.UTF_8), "ab\tcd") == null,
        "scrub: invalid hex in \\uXXXX does not match a control character");
    check(Recording.scrub("{\"p\":\"xab\\tcd\"}".getBytes(StandardCharsets.UTF_8), "ab\tcd") == null
        && Recording.scrub("{\"p\":\"ab\\tcdx\"}".getBytes(StandardCharsets.UTF_8), "ab\tcd") == null,
        "scrub: word boundaries still hold around control-character secrets");
    check(Recording.scrub("{\"p\":\"abcd\"}".getBytes(StandardCharsets.UTF_8), "ab\r\ncd") == null,
        "scrub: CR/LF-stripped payload does not match secret with CR/LF");
    check(Recording.scrub("{\"note\":\"hello\\tworld\\n\\u001f\"}".getBytes(StandardCharsets.UTF_8), "ab\tcd") == null,
        "scrub: ordinary JSON control escapes without the secret are untouched");

    // ---- NetEngine.Request.blanked with internal control characters
    String ctrlReplay = "re\tplay\n\u001f";
    NetEngine.Request ctrlReq = new NetEngine.Request();
    ctrlReq.method = "POST";
    ctrlReq.url = "https://h/v1?p=re%09play%0A%1F";
    ctrlReq.body = "{\"password\":\"re\\tplay\\n\\u001f\"}".getBytes(StandardCharsets.UTF_8);
    ctrlReq.headers.add(new String[] {"Content-Length", String.valueOf(ctrlReq.body.length)});
    ctrlReq.bodySha = Recording.sha256(ctrlReq.body);
    NetEngine.Request ctrlLiteral = new NetEngine.Request();
    ctrlLiteral.method = "POST";
    ctrlLiteral.url = "https://h/v1?p=other";
    ctrlLiteral.body = "{\"password\":\"re\\\\tplay\\\\n\\\\u001f\"}".getBytes(StandardCharsets.UTF_8);
    ctrlLiteral.headers.add(new String[] {"Content-Length", String.valueOf(ctrlLiteral.body.length)});
    ctrlLiteral.bodySha = Recording.sha256(ctrlLiteral.body);
    Net.blank(java.util.List.of(new Net.Blank(ctrlReplay, 12)));
    try {
      NetEngine.Request cbl = ctrlReq.blanked();
      check(cbl.url.equals("https://h/v1?p=xxxxxxxxxxxx")
          && text(cbl.body).equals("{\"password\":\"xxxxxxxxxxxx\"}")
          && cbl.bodySha.equals(Recording.sha256(cbl.body))
          && cbl.headers.get(0)[1].equals(String.valueOf(cbl.body.length)),
          "NetEngine.blanked redacts JSON-escaped and percent-encoded control characters");
      check(text(ctrlReq.body).contains("\\tplay\\n\\u001f"), "and leaves the original request untouched");
      check(ctrlLiteral.blanked() == ctrlLiteral, "NetEngine.blanked ignores literal escaped backslashes");
    } finally {
      Net.blank(java.util.List.of());
    }

    String pasted = "long pasted text ".repeat(4000);
    check(("a=" + "x".repeat(pasted.length())).equals(text(Recording.scrub(("a=" + pasted).getBytes(StandardCharsets.UTF_8), pasted))),
        "scrub: a long pasted text does not overflow the stack");

    // ---- HAR export & replay matching for a secret with internal control characters
    String ctrlSecret = "pw\t1\r\n2\b3\f4\u001f5";
    String ctrlPlaceholder = "x".repeat(ctrlSecret.length());
    String ctrlJsonBody = "{\"user\":\"ada\",\"password\":\"pw\\t1\\r\\n2\\b3\\f4\\u001f5\"}";
    String ctrlLiteralBody = "{\"user\":\"ada\",\"note\":\"pw\\\\t1\\\\r\\\\n2\\\\b3\\\\f4\\\\u001f5\"}";
    String ctrlOrdinaryBody = "{\"user\":\"ada\",\"note\":\"line1\\nline2\\tend\\u001f\"}";
    Recording ctrlRec = new Recording(null, match);
    ctrlRec.add(entry(2000, "POST", "https://api.example.test/v1/ctrl-signin", ctrlJsonBody, 200));
    ctrlRec.add(entry(2100, "POST", "https://api.example.test/v1/ctrl-literal", ctrlLiteralBody, 200));
    ctrlRec.add(entry(2200, "POST", "https://api.example.test/v1/ctrl-note", ctrlOrdinaryBody, 200));
    int[] ctrlScrubbed = {0};
    String ctrlHar = ctrlRec.harLater(w -> true, List.of(), null, List.of(new Recording.Typed(1500, ctrlSecret)), ctrlScrubbed).get();
    Map<String, Object> ctrlRoot = (Map<String, Object>) Json.parse(ctrlHar);
    List<Object> ctrlEntries = (List<Object>) ((Map<String, Object>) ctrlRoot.get("log")).get("entries");
    check(ctrlScrubbed[0] == 1, "control-char HAR marks only the matching request (" + ctrlScrubbed[0] + ")");
    Map<String, Object> ctrlSign = (Map<String, Object>) ctrlEntries.get(0);
    Map<String, Object> ctrlSignReq = (Map<String, Object>) ctrlSign.get("request");
    String expectedCtrlBody = "{\"user\":\"ada\",\"password\":\"" + ctrlPlaceholder + "\"}";
    check(Boolean.TRUE.equals(ctrlSign.get("_apksimRedactedInput"))
        && expectedCtrlBody.equals(((Map<String, Object>) ctrlSignReq.get("postData")).get("text"))
        && sha(expectedCtrlBody).equals(ctrlSignReq.get("_bodySha256")),
        "control-char HAR redacts the JSON body and updates its hash");
    List<Object> ctrlSignHdrs = (List<Object>) ctrlSignReq.get("headers");
    check(String.valueOf(expectedCtrlBody.length()).equals(((Map<String, Object>) ctrlSignHdrs.get(0)).get("value")),
        "control-char HAR updates Content-Length to the redacted body length");
    Map<String, Object> ctrlLitEntry = (Map<String, Object>) ctrlEntries.get(1);
    Map<String, Object> ctrlOrdEntry = (Map<String, Object>) ctrlEntries.get(2);
    check(ctrlLitEntry.get("_apksimRedactedInput") == null
        && ctrlLiteralBody.equals(((Map<String, Object>) ((Map<String, Object>) ctrlLitEntry.get("request")).get("postData")).get("text")),
        "control-char HAR leaves literal-backslash non-secret payload unmarked and untouched");
    check(ctrlOrdEntry.get("_apksimRedactedInput") == null
        && ctrlOrdinaryBody.equals(((Map<String, Object>) ((Map<String, Object>) ctrlOrdEntry.get("request")).get("postData")).get("text")),
        "control-char HAR leaves ordinary JSON control-escape payload unmarked and untouched");
    check(ctrlJsonBody.equals(text(ctrlRec.entries.get(0).reqBody)) && !ctrlRec.entries.get(0).redactedInput,
        "control-char HAR export does not mutate the entry in memory");
    Path ctrlFile = Files.createTempFile("apksim-replay-ctrl", ".har");
    try {
      Files.writeString(ctrlFile, ctrlHar);
      Recording loadedCtrl = Recording.load(ctrlFile, match);
      Recording.Entry ce = loadedCtrl.find("POST", "https://api.example.test/v1/ctrl-signin", List.of(), sha(expectedCtrlBody));
      check(ce != null && ce.how.contains("exact"), "control-char replay matches placeholder body exactly");
      NetEngine.Request replayedCtrl = new NetEngine.Request();
      replayedCtrl.method = "POST";
      replayedCtrl.url = "https://api.example.test/v1/ctrl-signin";
      replayedCtrl.body = ctrlJsonBody.getBytes(StandardCharsets.UTF_8);
      replayedCtrl.headers.add(new String[] {"Content-Length", String.valueOf(replayedCtrl.body.length)});
      replayedCtrl.bodySha = Recording.sha256(replayedCtrl.body);
      Net.blank(java.util.List.of(new Net.Blank(ctrlSecret, ctrlSecret.length())));
      try {
        NetEngine.Request blankedCtrl = replayedCtrl.blanked();
        ce = loadedCtrl.find(blankedCtrl.method, blankedCtrl.url, List.of(), blankedCtrl.bodySha);
        check(ce != null && ce.how.contains("exact"), "control-char replay matches blanked JSON-escaped request exactly");
      } finally {
        Net.blank(java.util.List.of());
      }
      ce = loadedCtrl.find("POST", "https://api.example.test/v1/ctrl-signin", List.of(), sha("{\"user\":\"ada\",\"password\":\"other\"}"));
      check(ce != null && ce.how.contains("redacted-input"), "control-char replay falls back to redacted-input when body differs");
      check(loadedCtrl.find("POST", "https://api.example.test/v1/ctrl-literal", List.of(), sha("{\"user\":\"ada\",\"note\":\"other\"}")) == null,
          "unmarked literal-backslash entry still requires its exact body");
    } finally {
      Files.deleteIfExists(ctrlFile);
    }

    // ---- a recording as the flight recorder saves it
    Recording rec = new Recording(null, match);
    rec.add(entry(1000, "POST", "https://api.example.test/v1/early", "{\"note\":\"hunter2!\"}", 200));  // before it was typed
    rec.add(entry(2000, "POST", "https://api.example.test/v1/signin", "{\"user\":\"ada\",\"password\":\"hunter2!\"}", 200));
    rec.add(entry(2100, "GET", "https://api.example.test/v1/profile?device=abc123&lang=en&t=1", null, 200));
    rec.add(entry(2200, "GET", "https://api.example.test/v1/profile?device=abc123&lang=de&t=2", null, 200));
    rec.add(entry(2300, "GET", "https://api.example.test/v1/token?hunter2!", null, 200));
    Recording.Entry down = new Recording.Entry();
    down.wallMs = 2400;
    down.method = "CONNECT";
    down.url = "down.example.test:9";
    down.error = Recording.CONNECT_FAILED + "java.net.ConnectException: Connection refused";
    rec.add(down);
    Recording.Entry flaky = new Recording.Entry();
    flaky.wallMs = 2500;
    flaky.method = "CONNECT";
    flaky.url = "api.example.test:443";
    flaky.error = Recording.CONNECT_FAILED + "java.net.SocketTimeoutException: Connect timed out";
    rec.add(flaky);
    int[] scrubbed = {0};
    String har = rec.harLater(w -> true, List.of(), null, List.of(new Recording.Typed(1500, "hunter2!")), scrubbed).get();
    Map<String, Object> root = (Map<String, Object>) Json.parse(har);
    List<Object> entries = (List<Object>) ((Map<String, Object>) root.get("log")).get("entries");
    check(scrubbed[0] == 2, "the HAR marks the two requests that carried the text (" + scrubbed[0] + ")");
    check(har.indexOf("hunter2!") == har.lastIndexOf("hunter2!") && har.indexOf("hunter2!") > 0 && har.indexOf("hunter2!") < har.indexOf("/v1/signin"),
        "the text is left only in the request from before it was typed");
    Map<String, Object> signin = (Map<String, Object>) entries.get(1);
    Map<String, Object> req = (Map<String, Object>) signin.get("request");
    check(Boolean.TRUE.equals(signin.get("_apksimRedactedInput"))
        && "{\"user\":\"ada\",\"password\":\"xxxxxxxx\"}".equals(((Map<String, Object>) req.get("postData")).get("text")),
        "the sign-in's body holds the placeholder a replay types");
    check(sha("{\"user\":\"ada\",\"password\":\"xxxxxxxx\"}").equals(req.get("_bodySha256")), "and its hash is the placeholder body's");
    check("https://api.example.test/v1/token?xxxxxxxx".equals(((Map<String, Object>) ((Map<String, Object>) entries.get(4)).get("request")).get("url")),
        "a URL that carried the text holds the placeholder");
    check(rec.entries.get(1).reqBody.length == "{\"user\":\"ada\",\"password\":\"hunter2!\"}".length() && !rec.entries.get(1).redactedInput,
        "the entry in memory is not changed");
    Map<String, Object> failed = (Map<String, Object>) entries.get(5);
    check("CONNECT".equals(((Map<String, Object>) failed.get("request")).get("method")) && String.valueOf(failed.get("_apksimError")).startsWith("connect failed: "),
        "a failed connect is an entry with _apksimError");

    // ---- replayed
    Path file = Files.createTempFile("apksim-replay-match", ".har");
    try {
      Files.writeString(file, har);
      Recording r = Recording.load(file, match);
      List<String[]> none = List.of();
      Recording.Entry e = r.find("POST", "https://api.example.test/v1/signin", none, sha("{\"user\":\"ada\",\"password\":\"xxxxxxxx\"}"));
      check(e != null && e.how.contains("exact"), "the replay's placeholder body matches the sign-in exactly");
      e = r.find("POST", "https://api.example.test/v1/signin", none, sha("{\"user\":\"ada\",\"password\":\"sha256:0f3a\"}"));
      check(e != null && e.how.contains("redacted-input"), "a body that differs still matches an entry marked as carrying left-out input");
      check(r.find("POST", "https://api.example.test/v1/early", none, sha("{\"note\":\"other\"}")) == null, "an entry not marked so still needs its body");
      Recording.Closest c = r.closest("POST", "https://api.example.test/v1/early", none, sha("{\"note\":\"other\"}"));
      check(c != null && c.bodyOnly() && c.ignoreQuery() == null && c.text().contains("body differs"), "its closest entry differs in the body only");
      r.missed("POST", "https://api.example.test/v1/early", c, null);

      String now = "https://api.example.test/v1/profile?device=zzz999&lang=en&t=77";
      check(r.find("GET", now, none, null) == null, "a query value made at run time does not match");
      check(!r.has("GET", now, none) && !r.has("GET", "https://api.example.test/favicon.ico", none), "a page's icon the recording lacks is known without a miss");
      Recording.Entry there = r.closest("GET", now, none, null).entry();
      int served = there.served;
      check(r.has("GET", there.url, there.reqHeaders) && there.served == served, "and one it has, without being served");
      c = r.closest("GET", now, none, null);
      check(c != null && List.of("device").equals(c.ignoreQuery()) && !c.bodyOnly() && c.entry().url.contains("lang=en"),
          "the closest entry differs only in device's value: " + (c == null ? null : c.text()));
      check(c != null && c.hint().contains("--network-ignore-query device"), "and the line names --network-ignore-query device");
      r.missed("GET", now, c, null);
      c = r.closest("GET", "https://api.example.test/v1/profile?device=zzz999&extra=1", none, null);
      check(c != null && c.ignoreQuery() == null, "other parameter names are not a value made at run time");
      r.looseQuery = true;
      e = r.find("GET", now, none, null);
      check(e != null && e.url.contains("lang=en") && e.how.contains("loose-query: device"), "loose: answered by the entry that differs in device alone");
      e = r.find("GET", "https://api.example.test/v1/profile?device=zzz999&lang=de&t=78", none, null);
      check(e != null && e.url.contains("lang=de"), "loose: the fewest differing values win (lang=de)");
      check(r.find("GET", "https://api.example.test/v1/profile?device=zzz999&extra=1", none, null) == null, "loose: other parameter names still do not match");
      check(r.find("POST", "https://api.example.test/v1/profile?device=zzz999&lang=en", none, null) == null, "loose: another method does not match");

      Recording.Entry f = r.connectFailure("down.example.test", 9);
      check(f != null && "ERR ConnectException Connection refused\r\n".equals(Recording.connectReply(f)), "a recorded failed connect fails again, the same way");
      check(Net.exception(Recording.connectReply(f).substring(4).trim(), false) instanceof java.net.ConnectException, "as the exception the app got");
      check(r.connectFailure("down.example.test", 10) == null, "another port of that host is not failed");
      check(r.connectFailure("api.example.test", 443) == null, "a host with recorded answers is connected, whatever failed once");

      Map<String, Object> report = r.report();
      List<Object> es = (List<Object>) report.get("entries");
      List<Object> un = (List<Object>) report.get("unmatchedRequests");
      // early (never answered), signin, two profiles, token (not asked), down, flaky (not asked): 7 a replay can ask for
      check(Integer.valueOf(7).equals(report.get("recorded")) && Integer.valueOf(4).equals(report.get("asked")) && Integer.valueOf(2).equals(report.get("unmatched")),
          "the report counts 4 of 7 asked again, 2 unmatched: " + report.get("asked") + " of " + report.get("recorded") + ", " + report.get("unmatched"));
      Map<String, Object> s = (Map<String, Object>) es.get(1);
      check(Integer.valueOf(2).equals(s.get("asked")) && List.of("exact", "redacted-input").equals(s.get("matched")) && Integer.valueOf(1).equals(s.get("first")),
          "the sign-in entry: asked twice, how each matched, first in order");
      check(Integer.valueOf(0).equals(((Map<String, Object>) es.get(4)).get("asked")), "an entry never asked for says so");
      Map<String, Object> u = (Map<String, Object>) un.get(1);
      check(List.of("device").equals(u.get("ignoreQuery")) && Integer.valueOf(2).equals(((Map<String, Object>) u.get("closest")).get("entry")),
          "an unmatched request names its closest entry and the parameter that differs");
      check(Boolean.TRUE.equals(((Map<String, Object>) un.get(0)).get("bodyOnly")), "and one that differs in its body only says so");
    } finally {
      Files.deleteIfExists(file);
    }
    System.out.println(failures == 0 ? "replay match check: all good" : "replay match check: " + failures + " failure(s)");
    System.exit(failures == 0 ? 0 : 1);
  }
}
