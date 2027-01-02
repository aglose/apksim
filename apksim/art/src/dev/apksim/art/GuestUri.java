package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;

/** android.net.Uri splits its text and never rejects it, unlike java.net.URI. Equality is by text. */
record GuestUri(String text) implements Vm.Data {
  static final String TYPE = "Landroid/net/Uri;";
  static final String BUILDER = "Landroid/net/Uri$Builder;";
  static final String MATCHER = "Landroid/content/UriMatcher;";
  static final String IDS = "Landroid/content/ContentUris;";
  private static final String S = "Ljava/lang/String;";
  static final GuestUri EMPTY = new GuestUri("");

  GuestUri { Objects.requireNonNull(text, "uriString"); }

  static Obj peer(GuestUri uri) {
    if (uri == null) return null;
    Obj obj = new Obj(TYPE);
    obj.data = uri;
    return obj;
  }

  static Obj parse(String text) { return peer(new GuestUri(text)); }
  static GuestUri of(Object peer) { return Vm.ref(peer) instanceof Obj o ? (GuestUri) o.data : null; }

  @Override public String toString() { return text; }

  private int colon() {
    int at = text.indexOf(':');
    for (int i = 0; i < at; i++) if ("/?#".indexOf(text.charAt(i)) >= 0) return -1;
    return at;
  }

  private int fragmentAt() { return text.indexOf('#', colon() + 1); }
  String scheme() { int at = colon(); return at < 0 ? null : text.substring(0, at); }
  String encodedFragment() { int at = fragmentAt(); return at < 0 ? null : text.substring(at + 1); }
  String encodedPart() {
    int end = fragmentAt();
    return text.substring(colon() + 1, end < 0 ? text.length() : end);
  }
  boolean relative() { return colon() < 0; }
  boolean opaque() { return !relative() && !encodedPart().startsWith("/"); }

  private static int until(String text, int from, String stops) {
    while (from < text.length() && stops.indexOf(text.charAt(from)) < 0) from++;
    return from;
  }

  String encodedAuthority() {
    String part = encodedPart();
    return part.startsWith("//") ? part.substring(2, until(part, 2, "/\\?")) : null;
  }

  String encodedPath() {
    if (opaque()) return null;
    String part = encodedPart();
    int start = part.startsWith("//") ? until(part, 2, "/\\?") : 0;
    return part.substring(start, until(part, start, "?"));
  }

  String encodedQuery() {
    String part = encodedPart();
    int at = part.indexOf('?');
    return opaque() || at < 0 ? null : part.substring(at + 1);
  }

  String authority() { return decode(encodedAuthority()); }
  String path() { return decode(encodedPath()); }
  String query() { return decode(encodedQuery()); }

  String userInfo() {
    String authority = encodedAuthority();
    int at = authority == null ? -1 : authority.lastIndexOf('@');
    return at < 0 ? null : decode(authority.substring(0, at));
  }

  private static int portAt(String authority) {
    for (int i = authority.length() - 1; i >= 0; i--) {
      char c = authority.charAt(i);
      if (c == ':') return i;
      if (c < '0' || c > '9') return -1;
    }
    return -1;
  }

  String host() {
    String authority = encodedAuthority();
    if (authority == null) return null;
    int port = portAt(authority);
    return decode(authority.substring(authority.lastIndexOf('@') + 1, port < 0 ? authority.length() : port));
  }

  int port() {
    String authority = encodedAuthority();
    int at = authority == null ? -1 : portAt(authority);
    try { return at < 0 ? -1 : Integer.parseInt(decode(authority.substring(at + 1))); }
    catch (NumberFormatException e) { return -1; }
  }

  List<String> segments() {
    List<String> parts = new ArrayList<>();
    String path = encodedPath();
    if (path != null) for (String part : path.split("/")) if (!part.isEmpty()) parts.add(decode(part));
    return Collections.unmodifiableList(parts);
  }

  private List<String[]> pairs() {
    List<String[]> pairs = new ArrayList<>();
    String query = encodedQuery();
    if (query != null) for (String pair : query.split("&", -1)) {
      int at = pair.indexOf('=');
      pairs.add(new String[]{decode(at < 0 ? pair : pair.substring(0, at)), at < 0 ? "" : pair.substring(at + 1)});
    }
    return pairs;
  }

  /** The first value of a key, where + stands for a space. */
  String parameter(String key) {
    for (String[] pair : pairs()) if (pair[0].equals(key)) return decode(pair[1].replace('+', ' '));
    return null;
  }

  GuestUri append(String segment, boolean encoded) {
    Builder b = new Builder(this);
    b.append(encoded ? segment : encode(segment, null));
    return b.build();
  }

  static String decode(String value) {
    if (value == null || value.indexOf('%') < 0) return value;
    byte[] utf8 = value.getBytes(StandardCharsets.UTF_8);
    ByteBuffer out = ByteBuffer.allocate(utf8.length * 3);
    for (int i = 0; i < utf8.length; i++) {
      if (utf8[i] != '%') { out.put(utf8[i]); continue; }
      int high = i + 2 < utf8.length ? Character.digit(utf8[i + 1], 16) : -1;
      int low = i + 2 < utf8.length ? Character.digit(utf8[i + 2], 16) : -1;
      if (high < 0 || low < 0) out.put("\ufffd".getBytes(StandardCharsets.UTF_8)); // keeps going after a bad escape
      else {
        out.put((byte) (high << 4 | low));
        i += 2;
      }
    }
    return new String(out.array(), 0, out.position(), StandardCharsets.UTF_8);
  }

  // Percent-escapes UTF-8, unlike form encoding where a space becomes '+'.
  static String encode(String value, String allow) {
    if (value == null) return null;
    StringBuilder out = new StringBuilder();
    String hex = "0123456789ABCDEF";
    for (byte b : value.getBytes(StandardCharsets.UTF_8)) {
      int c = b & 255;
      if (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9'
          || "_-!.~'()*".indexOf(c) >= 0 || c < 128 && allow != null && allow.indexOf(c) >= 0)
        out.append((char) c);
      else out.append('%').append(hex.charAt(c >> 4)).append(hex.charAt(c & 15));
    }
    return out.toString();
  }

  /** Extension of the last path segment of a URL, as MimeTypeMap reads it. */
  static String extension(String url) {
    if (url == null || url.isEmpty()) return "";
    for (char stop : new char[]{'#', '?'}) if (url.lastIndexOf(stop) > 0) url = url.substring(0, url.lastIndexOf(stop));
    String name = url.substring(url.lastIndexOf('/') + 1);
    return name.matches("[a-zA-Z_0-9.\\-()%]+") && name.lastIndexOf('.') >= 0 ? name.substring(name.lastIndexOf('.') + 1) : "";
  }

  private static final class Builder {
    String scheme, part, authority, path, query, fragment;
    Builder() {}
    Builder(GuestUri uri) {
      scheme = uri.scheme();
      fragment = uri.encodedFragment();
      if (uri.opaque()) part = uri.encodedPart();
      authority = uri.encodedAuthority();
      path = uri.encodedPath();
      query = uri.encodedQuery();
    }
    void append(String segment) {
      part = null;
      if (path == null) path = "";
      path += (path.endsWith("/") ? "" : "/") + segment;
    }
    GuestUri build() {
      StringBuilder out = new StringBuilder();
      if (scheme != null) out.append(scheme).append(':');
      if (part != null) out.append(part);
      else {
        if (authority != null) out.append("//").append(authority);
        if (path != null && !path.isEmpty()) {
          if ((scheme != null || authority != null) && !path.startsWith("/")) out.append('/');
          out.append(path);
        }
        if (query != null) out.append('?').append(query);
      }
      if (fragment != null) out.append('#').append(fragment);
      return new GuestUri(out.toString());
    }
  }

  /** UriMatcher tests child patterns in registration order, one path segment at a time. */
  private static final class Matcher {
    final Map<String, Matcher> children = new LinkedHashMap<>();
    int code = -1;

    Matcher next(String token) {
      for (var child : children.entrySet()) {
        String pattern = child.getKey();
        if (pattern.equals("*") || (pattern.equals("#") ? token.chars().allMatch(c -> c >= '0' && c <= '9')
            : pattern.equals(token))) return child.getValue();
      }
      return null;
    }

    int match(GuestUri uri) {
      Matcher node = this;
      if (uri.authority() != null) node = node.next(uri.authority());
      for (String part : uri.segments()) {
        if (node == null) return -1;
        node = node.next(part);
      }
      return node == null ? -1 : node.code;
    }
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (method.equals("writeToParcel(" + Parcels.TYPE + TYPE + ")V")) {
      Parcels.of(a[0]).writeInt(a[1] == null ? 0 : 1);
      if (a[1] != null) Parcels.of(a[0]).writeString(of(a[1]).toString());
      return null;
    }
    return switch (owner) {
      case BUILDER -> builder(vm, method, self, a);
      case MATCHER -> matcher(method, self, a);
      case IDS -> ids(vm, method, a);
      default -> uri(vm, method, self, a);
    };
  }

  private static Object ids(Vm vm, String method, Object[] a) {
    return switch (method) {
      case "withAppendedId(" + TYPE + "J)" + TYPE -> peer(of(a[0]).append(Long.toString((long) a[1]), true));
      case "appendId(Landroid/net/Uri$Builder;J)Landroid/net/Uri$Builder;" -> vm.call(a[0], "appendEncodedPath", "(Ljava/lang/String;)Landroid/net/Uri$Builder;", Long.toString((long) a[1]));
      case "parseId(" + TYPE + ")J" -> {
        List<String> parts = of(a[0]).segments();
        if (parts.isEmpty()) yield -1L;
        try { yield Long.parseLong(parts.get(parts.size() - 1)); }
        catch (NumberFormatException e) { throw new Vm.Thrown(e); }
      }
      case "removeId(" + TYPE + ")" + TYPE -> {
        GuestUri uri = of(a[0]);
        List<String> parts = uri.segments();
        if (parts.isEmpty() || !parts.get(parts.size() - 1).matches("-?\\d+"))
          throw new Vm.Thrown(new IllegalArgumentException("No path segments to remove"));
        Builder b = new Builder(uri);
        b.path = b.path.replaceFirst("/[^/]*/*$", "");
        yield peer(b.build());
      }
      default -> Platform.MISSING;
    };
  }

  private static Object matcher(String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(I)V" -> {
        Matcher node = new Matcher();
        node.code = (int) a[0];
        self.data = node;
        return null;
      }
      case "addURI(" + S + S + "I)V" -> {
        if ((int) a[2] < 0) throw new Vm.Thrown(new IllegalArgumentException("negative code"));
        Matcher node = ((Matcher) self.data).children.computeIfAbsent((String) a[0], k -> new Matcher());
        if (a[1] instanceof String path) for (String part : path.split("/"))
          if (!part.isEmpty()) node = node.children.computeIfAbsent(part, k -> new Matcher());
        node.code = (int) a[2];
        return null;
      }
      case "match(" + TYPE + ")I" -> { return ((Matcher) self.data).match(of(a[0])); }
    }
    return Platform.MISSING;
  }

  private static Object builder(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("<init>()V")) { self.data = new Builder(); return null; }
    Builder b = (Builder) self.data;
    String text = a.length > 0 && a[0] instanceof String s ? s : null;
    switch (method) {
      case "scheme(" + S + ")" + BUILDER -> b.scheme = text;
      case "authority(" + S + ")" + BUILDER -> { b.part = null; b.authority = encode(text, null); }
      case "encodedAuthority(" + S + ")" + BUILDER -> { b.part = null; b.authority = text; }
      case "path(" + S + ")" + BUILDER -> { b.part = null; b.path = encode(text, "/"); }
      case "encodedPath(" + S + ")" + BUILDER -> { b.part = null; b.path = text; }
      case "opaquePart(" + S + ")" + BUILDER -> b.part = encode(text, null);
      case "encodedOpaquePart(" + S + ")" + BUILDER -> b.part = text;
      case "appendPath(" + S + ")" + BUILDER -> b.append(encode(text, null));
      case "appendEncodedPath(" + S + ")" + BUILDER -> b.append(text);
      case "query(" + S + ")" + BUILDER -> { b.part = null; b.query = encode(text, null); }
      case "encodedQuery(" + S + ")" + BUILDER -> { b.part = null; b.query = text; }
      case "clearQuery()" + BUILDER -> b.query = null;
      case "appendQueryParameter(" + S + S + ")" + BUILDER -> {
        b.part = null;
        String pair = encode(text, null) + "=" + encode((String) a[1], null);
        b.query = b.query == null || b.query.isEmpty() ? pair : b.query + "&" + pair;
      }
      case "fragment(" + S + ")" + BUILDER -> b.fragment = encode(text, null);
      case "encodedFragment(" + S + ")" + BUILDER -> b.fragment = text;
      case "build()" + TYPE -> {
        if (b.part != null && b.scheme == null)
          throw new Vm.Thrown(new UnsupportedOperationException("An opaque URI must have a scheme."));
        return peer(b.build());
      }
      case "toString()" + S -> { return b.build().text; }
      default -> { return Platform.MISSING; }
    }
    return self;
  }

  private static Object uri(Vm vm, String method, Obj self, Object[] a) {
    if (self == null) {
      return switch (method) {
        case "encode(" + S + ")" + S -> encode((String) a[0], null);
        case "encode(" + S + S + ")" + S -> encode((String) a[0], (String) a[1]);
        case "decode(" + S + ")" + S -> decode((String) a[0]);
        case "parse(" + S + ")" + TYPE -> {
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException("uriString"));
          yield parse((String) a[0]);
        }
        case "fromFile(Ljava/io/File;)" + TYPE -> {
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException("file"));
          yield parse("file://" + encode((String) vm.call(a[0], "getAbsolutePath", "()" + S), "/"));
        }
        case "fromParts(" + S + S + S + ")" + TYPE -> parse(a[0] + ":" + encode((String) a[1], null)
            + (a[2] == null ? "" : "#" + encode((String) a[2], null)));
        case "withAppendedPath(" + TYPE + S + ")" + TYPE -> peer(of(a[0]).append((String) a[1], true));
        default -> Platform.MISSING;
      };
    }
    if (!(self.data instanceof GuestUri uri)) return method.equals("<init>()V") ? null : Platform.MISSING;
    String key = a.length > 0 && a[0] instanceof String s ? s : null;
    return switch (method) {
      case "buildUpon()" + BUILDER -> {
        Obj result = new Obj(BUILDER);
        result.data = new Builder(uri);
        yield result;
      }
      case "toString()" + S -> uri.text;
      case "toSafeString()" + S -> {
        String scheme = uri.scheme();
        yield scheme != null && scheme.matches("(?i)tel|sip|sms|smsto|mailto|nfc")
            ? scheme + ":" + uri.encodedPart().replaceAll("[^\\-@.]", "x") : uri.text;
      }
      case "hashCode()I" -> uri.text.hashCode();
      case "equals(Ljava/lang/Object;)Z" -> uri.equals(a[0] instanceof Obj o ? o.data : null) ? 1 : 0;
      case "compareTo(" + TYPE + ")I", "compareTo(Ljava/lang/Object;)I" -> uri.text.compareTo(of(a[0]).text);
      case "getScheme()" + S -> uri.scheme();
      case "getSchemeSpecificPart()" + S -> decode(uri.encodedPart());
      case "getEncodedSchemeSpecificPart()" + S -> uri.encodedPart();
      case "getHost()" + S -> uri.host();
      case "getPort()I" -> uri.port();
      case "getUserInfo()" + S -> uri.userInfo();
      case "getAuthority()" + S -> uri.authority();
      case "getEncodedAuthority()" + S -> uri.encodedAuthority();
      case "getPathSegments()Ljava/util/List;" -> uri.segments();
      case "getLastPathSegment()" + S -> {
        List<String> parts = uri.segments();
        yield parts.isEmpty() ? null : parts.get(parts.size() - 1);
      }
      case "getPath()" + S -> uri.path();
      case "getEncodedPath()" + S -> uri.encodedPath();
      case "getQuery()" + S -> uri.query();
      case "getEncodedQuery()" + S -> uri.encodedQuery();
      case "getFragment()" + S -> decode(uri.encodedFragment());
      case "getEncodedFragment()" + S -> uri.encodedFragment();
      case "isAbsolute()Z" -> uri.relative() ? 0 : 1;
      case "isRelative()Z" -> uri.relative() ? 1 : 0;
      case "isOpaque()Z" -> uri.opaque() ? 1 : 0;
      case "isHierarchical()Z" -> uri.opaque() ? 0 : 1;
      case "describeContents()I" -> 0;
      case "normalizeScheme()" + TYPE -> {
        String scheme = uri.scheme();
        yield scheme == null || scheme.equals(scheme.toLowerCase(Locale.ROOT)) ? self
            : parse(scheme.toLowerCase(Locale.ROOT) + uri.text.substring(scheme.length()));
      }
      case "getQueryParameter(" + S + ")" + S, "getQueryParameters(" + S + ")Ljava/util/List;",
           "getQueryParameterNames()Ljava/util/Set;", "getBooleanQueryParameter(" + S + "Z)Z" -> {
        if (uri.opaque()) throw new Vm.Thrown(new UnsupportedOperationException("This isn't a hierarchical URI."));
        if (method.startsWith("getQueryParameter(")) yield uri.parameter(key);
        if (method.startsWith("getBoolean")) {
          String value = uri.parameter(key);
          yield value == null ? a[1] : value.equals("0") || value.equalsIgnoreCase("false") ? 0 : 1;
        }
        if (method.startsWith("getQueryParameterNames")) {
          LinkedHashSet<String> names = new LinkedHashSet<>();
          for (String[] pair : uri.pairs()) names.add(pair[0]);
          yield Collections.unmodifiableSet(names);
        }
        List<String> values = new ArrayList<>();
        for (String[] pair : uri.pairs()) if (pair[0].equals(key)) values.add(decode(pair[1]));
        yield Collections.unmodifiableList(values);
      }
      default -> Platform.MISSING;
    };
  }
}
