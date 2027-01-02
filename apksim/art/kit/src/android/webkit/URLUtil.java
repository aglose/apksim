package android.webkit;

import android.net.Uri;
import java.io.ByteArrayOutputStream;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** What kind of address a text is. */
public final class URLUtil {
  private static final Pattern NAME = Pattern.compile("attachment;\\s*filename\\s*=\\s*(\"?)([^\"]*)\\1\\s*$", Pattern.CASE_INSENSITIVE);

  public URLUtil() {}

  private static boolean starts(String url, String prefix) { return url != null && url.regionMatches(true, 0, prefix, 0, prefix.length()); }

  public static String guessUrl(String typed) {
    if (typed.isEmpty() || typed.startsWith("about:") || typed.startsWith("data:") || typed.startsWith("file:") || typed.startsWith("javascript:")) return typed;
    if (typed.endsWith(".")) typed = typed.substring(0, typed.length() - 1);
    Matcher m = Pattern.compile("(?:(https?|file)://)?(?:([-A-Za-z0-9$_.+!*'(),;?&=]+(?::[-A-Za-z0-9$_.+!*'(),;?&=]+)?)@)?([^:/\\s]*)(?::([0-9]*))?(/?[^#]*)(#.*)?", Pattern.CASE_INSENSITIVE).matcher(typed);
    if (!m.matches()) return typed;
    String host = m.group(3), port = m.group(4), path = m.group(5), scheme = m.group(1) == null ? "443".equals(port) ? "https" : "http" : m.group(1).toLowerCase(Locale.ROOT);
    if (host.indexOf('.') < 0) host = "www." + host + ".com";
    if (path.isEmpty() || path.charAt(0) != '/') path = "/" + path;
    boolean usual = port == null || port.isEmpty() || port.equals(scheme.equals("https") ? "443" : "80");
    return scheme + "://" + (m.group(2) == null ? "" : m.group(2) + "@") + host + (usual ? "" : ":" + port) + path;
  }
  public static String composeSearchUrl(String query, String template, String place) {
    int at = template.indexOf(place);
    return at < 0 ? null : template.substring(0, at) + Uri.encode(query).replace("%20", "+") + template.substring(at + place.length());
  }
  public static byte[] decode(byte[] url) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (int i = 0; i < url.length; i++) {
      if (url[i] != '%') { out.write(url[i]); continue; }
      if (url.length - i <= 2) throw new IllegalArgumentException("Invalid format");
      out.write(Character.digit(url[i + 1], 16) * 16 + Character.digit(url[i + 2], 16));
      i += 2;
    }
    return out.toByteArray();
  }

  public static boolean isAssetUrl(String url) { return url != null && url.startsWith("file:///android_asset/"); }
  public static boolean isCookielessProxyUrl(String url) { return url != null && url.startsWith("file:///cookieless_proxy/"); }
  public static boolean isFileUrl(String url) { return url != null && url.startsWith("file:") && !isAssetUrl(url) && !isCookielessProxyUrl(url); }
  public static boolean isAboutUrl(String url) { return url != null && url.startsWith("about:"); }
  public static boolean isDataUrl(String url) { return url != null && url.startsWith("data:"); }
  public static boolean isJavaScriptUrl(String url) { return url != null && url.startsWith("javascript:"); }
  public static boolean isHttpUrl(String url) { return starts(url, "http://"); }
  public static boolean isHttpsUrl(String url) { return starts(url, "https://"); }
  public static boolean isNetworkUrl(String url) { return url != null && !url.isEmpty() && (isHttpUrl(url) || isHttpsUrl(url)); }
  public static boolean isContentUrl(String url) { return url != null && url.startsWith("content:"); }
  public static boolean isValidUrl(String url) {
    return url != null && !url.isEmpty() && (isAssetUrl(url) || url.startsWith("resource:") || isFileUrl(url) || isAboutUrl(url) || isHttpUrl(url)
        || isHttpsUrl(url) || isJavaScriptUrl(url) || isContentUrl(url));
  }
  public static String stripAnchor(String url) {
    int at = url.indexOf('#');
    return at < 0 ? url : url.substring(0, at);
  }

  /** A file name for a download: what the server says, else the end of the address, with the extension its type asks for. */
  public static String guessFileName(String url, String disposition, String mime) {
    String name = null;
    if (disposition != null) {
      Matcher m = NAME.matcher(disposition);
      if (m.find()) name = m.group(2);
      if (name != null) name = name.substring(name.lastIndexOf('/') + 1);
    }
    if (name == null && url != null) {
      String path = Uri.decode(url);
      int query = path.indexOf('?');
      if (query > 0) path = path.substring(0, query);
      if (!path.endsWith("/")) name = path.substring(path.lastIndexOf('/') + 1);
    }
    if (name == null || name.isEmpty()) name = "downloadfile";
    MimeTypeMap types = MimeTypeMap.getSingleton();
    int dot = name.indexOf('.');
    if (dot < 0) return name + extension(types, mime);
    if (mime == null) return name;
    int last = name.lastIndexOf('.');
    String known = types.getMimeTypeFromExtension(name.substring(last + 1));
    if (known == null || known.equalsIgnoreCase(mime)) return name;
    String better = types.getExtensionFromMimeType(mime);
    return better == null ? name : name.substring(0, dot) + "." + better;
  }
  private static String extension(MimeTypeMap types, String mime) {
    String known = mime == null ? null : types.getExtensionFromMimeType(mime);
    if (known != null) return "." + known;
    if (mime != null && mime.toLowerCase(Locale.ROOT).startsWith("text/")) return mime.equalsIgnoreCase("text/html") ? ".html" : ".txt";
    return ".bin";
  }
}
