package dev.apksim.webview;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** What WebView's own page for a load that failed is called, in the app's language: Chromium's translations, read when the first load fails. */
final class ErrorPage {
  private static Map<String, String> titles;

  private ErrorPage() {}

  static String title() {
    return title(Locale.getDefault());
  }

  static synchronized String title(Locale l) {
    if (titles == null) titles = read();
    String name = name(l), of = titles.get(name);
    if (of == null) of = titles.get(l.getLanguage());
    return of != null ? of : titles.get("en");
  }

  /** Chromium's name for the translation a language gets (l10n_util's CheckAndResolveLocale). */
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
    try (InputStream in = ErrorPage.class.getResourceAsStream("/dev/apksim/webview-error-titles.tsv");
        BufferedReader lines = new BufferedReader(new InputStreamReader(in, StandardCharsets.UTF_8))) {
      for (String line; (line = lines.readLine()) != null; ) {
        int tab = line.indexOf('\t');
        if (tab > 0 && line.charAt(0) != '#') out.put(line.substring(0, tab), line.substring(tab + 1));
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
    return out;
  }
}
