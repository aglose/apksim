package dev.apksim;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/** An intent filter's tests, for a component of the manifest and for a filter the app builds itself. */
public final class ArtFilter {
  public static final int NO_TYPE = -1, NO_DATA = -2, NO_ACTION = -3, NO_CATEGORY = -4;
  private static final int EMPTY = 0x0100000, SCHEME = 0x0200000, HOST = 0x0300000, PORT = 0x0400000, PATH = 0x0500000,
      SSP = 0x0580000, TYPE = 0x0600000, NORMAL = 0x8000;

  /** PatternMatcher: literal 0, prefix 1, simple glob 2, advanced glob 3, suffix 4. */
  public record Path(String text, int kind) {
    public boolean matches(String value) {
      if (value == null) return false;
      return switch (kind) {
        case 0 -> value.equals(text);
        case 1 -> value.startsWith(text);
        case 4 -> value.endsWith(text);
        default -> Pattern.compile(regex()).matcher(value).matches();
      };
    }

    private String regex() {
      StringBuilder out = new StringBuilder();
      for (int i = 0; i < text.length(); i++) {
        char c = text.charAt(i);
        if (c == '\\' && i + 1 < text.length()) out.append(Pattern.quote(text.substring(++i, i + 1)));
        else if (c == '.' || c == '*' || kind == 3 && "[]{}+^-,".indexOf(c) >= 0) out.append(c);
        else out.append(Pattern.quote(String.valueOf(c)));
      }
      return out.toString();
    }
  }

  public record Authority(String host, int port) {
    public int match(String otherHost, int otherPort) {
      if (otherHost == null) return NO_DATA;
      if (host.startsWith("*")) {
        if (!otherHost.toLowerCase(java.util.Locale.ROOT).endsWith(host.substring(1).toLowerCase(java.util.Locale.ROOT))) return NO_DATA;
      } else if (!host.equalsIgnoreCase(otherHost)) return NO_DATA;
      if (port < 0) return HOST;
      return port == otherPort ? PORT : NO_DATA;
    }
  }

  /** The parts of the address a filter looks at. */
  public record Address(String scheme, String part, String host, int port, String path) {}

  public final List<String> actions = new ArrayList<>(), categories = new ArrayList<>(), schemes = new ArrayList<>(), types = new ArrayList<>();
  /** android:mimeGroup names, whose types the app sets at run time (PackageManager.setMimeGroup). */
  public final List<String> groups = new ArrayList<>();
  public final List<Authority> authorities = new ArrayList<>();
  public final List<Path> paths = new ArrayList<>(), parts = new ArrayList<>();
  public int priority;
  public boolean autoVerify;

  public static void add(List<String> list, String value) { if (!list.contains(value)) list.add(value); }

  /** Whether a MIME type is one of the filter's, with wildcards on either side. */
  public boolean type(String type) {
    if (type == null) return false;
    int slash = type.indexOf('/');
    for (String own : types) {
      if (own.equals(type) || own.equals("*/*") || type.equals("*/*")) return true;
      if (slash > 0 && own.endsWith("/*") && own.regionMatches(0, type, 0, slash + 1)) return true;
      if (slash > 0 && type.endsWith("/*") && own.startsWith(type.substring(0, slash + 1))) return true;
    }
    return false;
  }

  public int matchData(String type, String scheme, Address data) {
    int match = EMPTY;
    if (types.isEmpty() && schemes.isEmpty()) return type == null && data == null ? EMPTY + NORMAL : NO_DATA;
    if (!schemes.isEmpty()) {
      if (!schemes.contains(scheme == null ? "" : scheme)) return NO_DATA;
      match = SCHEME;
      if (!parts.isEmpty() && data != null) match = parts.stream().anyMatch(p -> p.matches(data.part)) ? SSP : NO_DATA;
      if (match != SSP && !authorities.isEmpty()) {
        int found = NO_DATA;
        if (data != null) for (Authority a : authorities) {
          found = a.match(data.host, data.port);
          if (found >= 0) break;
        }
        if (found < 0) return NO_DATA;
        if (paths.isEmpty()) match = found;
        else if (paths.stream().anyMatch(p -> p.matches(data.path))) match = PATH;
        else return NO_DATA;
      }
      if (match == NO_DATA) return NO_DATA;
    } else if (scheme != null && !scheme.isEmpty() && !scheme.equals("content") && !scheme.equals("file")) return NO_DATA;
    if (!types.isEmpty()) {
      if (!type(type)) return NO_TYPE;
      match = TYPE;
    } else if (type != null) return NO_TYPE;
    return match + NORMAL;
  }

  /** As IntentFilter.match: a negative reason, or how specific the match is. */
  public int match(String action, String type, String scheme, Address data, Iterable<String> wanted) {
    if (action != null && !actions.contains(action)) return NO_ACTION;
    int match = matchData(type, scheme, data);
    if (match >= 0 && wanted != null) for (String category : wanted) if (!categories.contains(category)) return NO_CATEGORY;
    return match;
  }
}
