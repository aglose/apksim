package dev.apksim.art;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** Chromium's localized WebView error page titles and Android error codes/descriptions, mirroring ErrorPage & PageErrors. */
record WebErrors(int code, String text) {
  static final String FILE_DOMAIN = "apksim.file";
  static final int FILE_DENIED = 1, FILE_NOT_FOUND = 2, FILE_BROKEN = 3;

  static final WebErrors OFFLINE = new WebErrors(-2, "net::ERR_INTERNET_DISCONNECTED");
  static final WebErrors BLOCKED = new WebErrors(-1, "net::ERR_CACHE_MISS");
  static final WebErrors FAILED = new WebErrors(-1, "net::ERR_FAILED");

  private static Map<String, String> titles;

  static synchronized String title(Locale l) {
    if (titles == null) titles = read();
    if (l == null) l = Locale.US;
    String name = name(l), of = titles.get(name);
    if (of == null) of = titles.get(l.getLanguage());
    return of != null ? of : titles.getOrDefault("en", "Webpage not available");
  }

  private static String name(Locale l) {
    String language = l.getLanguage(), country = l.getCountry(), script = l.getScript();
    return switch (language) {
      case "en" -> country.isEmpty() || country.equals("US") || country.equals("LR") || country.equals("PH") ? "en" : "en-GB";
      case "es" -> country.isEmpty() || country.equals("ES") ? "es" : "es-419";
      case "fr" -> country.equals("CA") ? "fr-CA" : "fr";
      case "pt" -> country.isEmpty() || country.equals("BR") ? "pt-BR" : "pt-PT";
      case "sr" -> script.equals("Latn") ? "sr-Latn" : "sr";
      case "zh" -> country.equals("HK") || country.equals("MO") ? "zh-HK" : country.equals("TW") || script.equals("Hant") ? "zh-TW" : "zh-CN";
      case "he" -> "iw";
      case "nb" -> "no";
      case "tl" -> "fil";
      default -> language;
    };
  }

  private static Map<String, String> read() {
    Map<String, String> out = new HashMap<>();
    try (InputStream in = WebErrors.class.getResourceAsStream("/dev/apksim/art/webview-error-titles.tsv")) {
      if (in == null) return Map.of("en", "Webpage not available");
      try (BufferedReader lines = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8))) {
        for (String line; (line = lines.readLine()) != null; ) {
          int tab = line.indexOf('\t');
          if (tab > 0 && line.charAt(0) != '#') out.put(line.substring(0, tab), line.substring(tab + 1));
        }
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
    return out;
  }

  static WebErrors of(String domain, long code, String url, WebTransport transport, long since) {
    if ("WebKitErrorDomain".equals(domain) && code == 104) return OFFLINE;
    if (FILE_DOMAIN.equals(domain)) {
      return code == FILE_DENIED ? new WebErrors(-1, "net::ERR_ACCESS_DENIED")
          : code == FILE_NOT_FOUND ? new WebErrors(-1, "net::ERR_FILE_NOT_FOUND") : FAILED;
    }
    if (!"NSURLErrorDomain".equals(domain)) return FAILED;
    switch ((int) code) {
      case -1000, -1002 -> { return new WebErrors(-12, "net::ERR_INVALID_URL"); }
      case -1007 -> { return new WebErrors(-9, "net::ERR_TOO_MANY_REDIRECTS"); }
      default -> {}
    }
    if (transport != null && url != null) {
      WebTransport.Failure f = transport.failure(url, since);
      if (f != null) {
        return switch (f.reason()) {
          case UNKNOWN_HOST -> new WebErrors(-2, "net::ERR_NAME_NOT_RESOLVED");
          case UNREACHABLE -> new WebErrors(-2, "net::ERR_ADDRESS_UNREACHABLE");
          case OFFLINE, BLOCKED -> OFFLINE;
          case REFUSED -> new WebErrors(-6, "net::ERR_CONNECTION_REFUSED");
          case RESET -> new WebErrors(-6, "net::ERR_CONNECTION_RESET");
          case TIMED_OUT -> new WebErrors(-8, "net::ERR_CONNECTION_TIMED_OUT");
          case BAD_CERTIFICATE -> new WebErrors(-11, certificate(String.valueOf(f.message())));
          case TLS -> new WebErrors(-11, "net::ERR_SSL_PROTOCOL_ERROR");
          case OTHER -> FAILED;
        };
      }
    }
    return switch ((int) code) {
      case -1001 -> new WebErrors(-8, "net::ERR_TIMED_OUT");
      case -1003, -1006 -> new WebErrors(-2, "net::ERR_NAME_NOT_RESOLVED");
      case -1004 -> new WebErrors(-6, "net::ERR_CONNECTION_REFUSED");
      case -1005 -> new WebErrors(-6, "net::ERR_CONNECTION_CLOSED");
      case -1009 -> OFFLINE;
      case -1200, -1205, -1206 -> new WebErrors(-11, "net::ERR_SSL_PROTOCOL_ERROR");
      case -1201, -1204 -> new WebErrors(-11, "net::ERR_CERT_DATE_INVALID");
      case -1202, -1203 -> new WebErrors(-11, "net::ERR_CERT_AUTHORITY_INVALID");
      default -> FAILED;
    };
  }

  private static String certificate(String message) {
    if (message.contains("subject alternative") || message.contains("No name matching")) return "net::ERR_CERT_COMMON_NAME_INVALID";
    return message.contains("validity check failed") || message.contains("NotAfter") || message.contains("NotBefore")
        ? "net::ERR_CERT_DATE_INVALID" : "net::ERR_CERT_AUTHORITY_INVALID";
  }
}
