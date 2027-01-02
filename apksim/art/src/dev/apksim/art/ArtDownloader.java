package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;
import java.util.*;
import javax.net.ssl.*;

/**
 * HTTP(S) APK download helper for ART launches with --header, --header-file and --netrc.
 * Sends caller headers and .netrc Basic credentials only to the initial origin (stripped on cross-origin redirects).
 */
final class ArtDownloader {
  static final int MAX_HEADERS = 16;
  private static final int MAX_REDIRECTS = 8;
  private static final int CONNECT_TIMEOUT_MS = 15_000;
  private static final int READ_TIMEOUT_MS = 60_000;

  private ArtDownloader() {}

  static boolean isUrl(String arg) {
    return arg != null && (arg.startsWith("https://") || arg.startsWith("http://"));
  }

  static void parseHeader(String raw, Map<String, String> out) {
    if (raw == null || raw.indexOf('\r') >= 0 || raw.indexOf('\n') >= 0)
      throw new IllegalArgumentException("--header takes 'NAME: VALUE' with no line breaks");
    int colon = raw.indexOf(':');
    if (colon <= 0) throw new IllegalArgumentException("--header takes 'NAME: VALUE' with no line breaks");
    String name = raw.substring(0, colon).trim();
    String val = raw.substring(colon + 1).trim();
    if (name.isEmpty()) throw new IllegalArgumentException("--header takes 'NAME: VALUE'");
    if (out.size() >= MAX_HEADERS && !out.containsKey(name))
      throw new IllegalArgumentException("--header: at most " + MAX_HEADERS + " headers");
    out.put(name, val);
  }

  static void readHeaderFile(Path file, Map<String, String> out) throws IOException {
    for (String line : Files.readAllLines(file, StandardCharsets.UTF_8)) {
      if (line.isBlank()) continue;
      parseHeader(line, out);
    }
  }

  static String readNetrcBasicAuth(String host) {
    return readNetrcBasicAuth(host, null);
  }

  static String readNetrcBasicAuth(String host, Path explicitFile) {
    if (host == null || host.isEmpty()) return null;
    Path netrc = explicitFile;
    if (netrc == null) {
      String prop = System.getProperty("apksim.netrcFile");
      if (prop != null && !prop.isEmpty()) netrc = Path.of(prop);
      else {
        String home = System.getProperty("user.home");
        if (home == null || home.isEmpty()) return null;
        netrc = Path.of(home, ".netrc");
      }
    }
    if (!Files.isRegularFile(netrc)) return null;
    try {
      String text = Files.readString(netrc, StandardCharsets.UTF_8);
      List<String> tokens = new ArrayList<>();
      for (String line : text.split("\n")) {
        int hash = line.indexOf('#');
        String s = (hash >= 0 ? line.substring(0, hash) : line).trim();
        if (s.isEmpty()) continue;
        for (String tok : s.split("\\s+")) if (!tok.isEmpty()) tokens.add(tok);
      }
      String matchedLogin = null, matchedPass = null, defaultLogin = null, defaultPass = null;
      String curMachine = null, curLogin = null, curPass = null;
      boolean curDefault = false;
      for (int i = 0; i < tokens.size(); i++) {
        String t = tokens.get(i);
        if ("machine".equals(t) || "default".equals(t)) {
          if (curLogin != null && curPass != null) {
            if (curMachine != null && curMachine.equalsIgnoreCase(host)) { matchedLogin = curLogin; matchedPass = curPass; }
            else if (curDefault && defaultLogin == null) { defaultLogin = curLogin; defaultPass = curPass; }
          }
          curLogin = null; curPass = null;
          if ("machine".equals(t) && i + 1 < tokens.size()) { curMachine = tokens.get(++i); curDefault = false; }
          else { curMachine = null; curDefault = true; }
        } else if ("login".equals(t) && i + 1 < tokens.size()) curLogin = tokens.get(++i);
        else if ("password".equals(t) && i + 1 < tokens.size()) curPass = tokens.get(++i);
        else if ("macdef".equals(t)) break;
      }
      if (curLogin != null && curPass != null) {
        if (curMachine != null && curMachine.equalsIgnoreCase(host)) { matchedLogin = curLogin; matchedPass = curPass; }
        else if (curDefault && defaultLogin == null) { defaultLogin = curLogin; defaultPass = curPass; }
      }
      String user = matchedLogin != null ? matchedLogin : defaultLogin;
      String pass = matchedPass != null ? matchedPass : defaultPass;
      if (user == null || pass == null) return null;
      return "Basic " + Base64.getEncoder().encodeToString((user + ":" + pass).getBytes(StandardCharsets.UTF_8));
    } catch (IOException ignored) {
      return null;
    }
  }

  static boolean sameOrigin(URI a, URI b) {
    return a.getHost() != null && a.getHost().equalsIgnoreCase(b.getHost())
        && effectivePort(a) == effectivePort(b)
        && a.getScheme() != null && a.getScheme().equalsIgnoreCase(b.getScheme());
  }

  private static int effectivePort(URI u) {
    int p = u.getPort();
    if (p != -1) return p;
    return "https".equalsIgnoreCase(u.getScheme()) ? 443 : 80;
  }

  private static boolean hasHeaderIgnoreCase(Map<String, String> headers, String lower) {
    for (String k : headers.keySet()) if (lower.equals(k.toLowerCase(Locale.ROOT))) return true;
    return false;
  }

  private static String archiveSuffix(URI uri) {
    String path = uri.getPath().toLowerCase(Locale.ROOT);
    for (String suffix : List.of(".apks", ".apkm", ".xapk"))
      if (path.endsWith(suffix)) return suffix;
    return ".apk";
  }

  static Path download(String url, Map<String, String> headers, boolean netrc, String networkTrust) throws IOException {
    return download(url, headers, netrc, null, networkTrust, null);
  }

  static Path download(String url, Map<String, String> headers, boolean netrc, Path netrcFile,
                       String networkTrust, Path targetDir) throws IOException {
    URI cur;
    try { cur = URI.create(url); } catch (IllegalArgumentException e) { throw new IOException("invalid URL: " + url, e); }
    if ((!"https".equalsIgnoreCase(cur.getScheme()) && !"http".equalsIgnoreCase(cur.getScheme())) || cur.getHost() == null)
      throw new IOException("only http(s) URLs are supported: " + url);
    String suffix = archiveSuffix(cur);
    Map<String, String> curHeaders = headers == null ? Map.of() : new LinkedHashMap<>(headers);
    if (netrc && !hasHeaderIgnoreCase(curHeaders, "authorization")) {
      String basic = readNetrcBasicAuth(cur.getHost(), netrcFile);
      if (basic != null) {
        Map<String, String> withAuth = new LinkedHashMap<>(curHeaders);
        withAuth.put("Authorization", basic);
        curHeaders = withAuth;
      }
    }
    SSLSocketFactory trustFactory = networkTrust == null ? null : trustFactory(networkTrust);
    for (int hop = 0; hop <= MAX_REDIRECTS; hop++) {
      HttpURLConnection c = (HttpURLConnection) cur.toURL().openConnection();
      c.setInstanceFollowRedirects(false);
      c.setConnectTimeout(CONNECT_TIMEOUT_MS);
      c.setReadTimeout(READ_TIMEOUT_MS);
      c.setRequestProperty("User-Agent", "apksim/1");
      c.setRequestProperty("Accept-Encoding", "identity");
      for (var e : curHeaders.entrySet()) c.setRequestProperty(e.getKey(), e.getValue());
      if (trustFactory != null && c instanceof HttpsURLConnection https) https.setSSLSocketFactory(trustFactory);
      int code;
      try { code = c.getResponseCode(); }
      catch (IOException e) { c.disconnect(); throw e; }
      if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
        String loc = c.getHeaderField("Location");
        c.disconnect();
        if (loc == null || loc.isEmpty()) throw new IOException("HTTP " + code + " without Location header");
        URI next = cur.resolve(loc);
        String scheme = next.getScheme();
        if (!"https".equalsIgnoreCase(scheme) && !"http".equalsIgnoreCase(scheme))
          throw new IOException("refusing redirect to non-http(s) scheme: " + scheme);
        if (!sameOrigin(cur, next)) curHeaders = Map.of();
        cur = next;
        continue;
      }
      if (code != 200) {
        c.disconnect();
        throw new IOException("HTTP " + code + " from " + cur.getHost());
      }
      Path dir = targetDir != null ? targetDir : Path.of(System.getProperty("java.io.tmpdir"));
      Files.createDirectories(dir);
      Path out = Files.createTempFile(dir, "apksim-dl-", suffix.equals(".apk") ? archiveSuffix(cur) : suffix);
      out.toFile().deleteOnExit();
      boolean ok = false;
      try (InputStream in = c.getInputStream(); OutputStream os = Files.newOutputStream(out)) {
        byte[] buf = new byte[64 * 1024];
        int total = 0;
        byte[] magic = new byte[4];
        int magicRead = 0;
        for (int n; (n = in.read(buf)) >= 0; ) {
          if (magicRead < 4) {
            int copy = Math.min(4 - magicRead, n);
            System.arraycopy(buf, 0, magic, magicRead, copy);
            magicRead += copy;
          }
          os.write(buf, 0, n);
          total += n;
        }
        if (total < 4 || magic[0] != 'P' || magic[1] != 'K' || magic[2] != 3 || magic[3] != 4)
          throw new IOException("not an APK (not a ZIP file)");
        ok = true;
        return out;
      } finally {
        c.disconnect();
        if (!ok) try { Files.deleteIfExists(out); } catch (IOException ignored) {}
      }
    }
    throw new IOException("too many redirects (" + MAX_REDIRECTS + ") for " + url);
  }

  private static SSLSocketFactory trustFactory(String spec) throws IOException {
    try {
      byte[] pem = spec.startsWith("inline:")
          ? Base64.getDecoder().decode(spec.substring(7))
          : Files.readAllBytes(Path.of(spec));
      KeyStore ks = KeyStore.getInstance(KeyStore.getDefaultType());
      ks.load(null, null);
      try (InputStream in = new ByteArrayInputStream(pem)) {
        for (var cert : CertificateFactory.getInstance("X.509").generateCertificates(in))
          ks.setCertificateEntry("trust-" + ks.size(), cert);
      }
      TrustManagerFactory tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
      tmf.init(ks);
      SSLContext ctx = SSLContext.getInstance("TLS");
      ctx.init(null, tmf.getTrustManagers(), null);
      return ctx.getSocketFactory();
    } catch (GeneralSecurityException e) {
      throw new IOException("invalid --network-trust: " + e.getMessage(), e);
    }
  }
}
