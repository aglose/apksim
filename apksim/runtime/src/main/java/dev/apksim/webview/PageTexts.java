package dev.apksim.webview;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * The app's texts (loadDataWithBaseURL), which may show its files whatever their base (AwContents.loadUrl). WebKit lets a page that is no file have
 * none, and can be told otherwise only for a whole process and for good. So what the tags and style sheets of a text ask of file: is asked of a scheme of ours,
 * to which WebKit holds the page's scripts as to another site: they can show it and not read it. webview.m says file: of it to everybody.
 */
public final class PageTexts {
  static final String SCHEME = "apksim-file";

  private static final Pattern ANY = Pattern.compile("(?i)file:/");
  private static final Pattern AT_FIRST = Pattern.compile("(?i)^(\\s*)file:(?=/)");
  private static final Pattern IN_SET = Pattern.compile("(?i)(^|[,\\s])file:(?=/)");
  private static final Set<String> MARKUP = Set.of("text/html", "application/xhtml+xml", "text/xml", "application/xml", "image/svg+xml");
  private static final String[] RAW = {"script", "textarea", "title", "xmp", "iframe", "noembed", "noframes"};  // no tags in them
  private static final Set<String> HTML_IN_DRAWINGS = Set.of("foreignobject", "desc", "mi", "mo", "mn", "ms", "mtext", "annotation-xml");
  private static final Pattern HTML_NOTE = Pattern.compile("(?i)\\sencoding\\s*=\\s*[\"']?(?:text/html|application/xhtml\\+xml)[\"'\\s>]");
  private static final int DEEP = 256;  // drawings in each other, past which they are not counted
  private static final Set<String> NAMED = Set.of("src", "href", "xlink:href", "poster", "data", "background");
  private static final Pattern STYLE = Pattern.compile("(?i)(url\\(\\s*(?:[\"']|&(?:quot|apos|#0*3[49]|#x0*2[27]);)?\\s*|@import\\s+[\"'])file:(?=/)");

  private PageTexts() {}

  /** Byte for byte the same but for those addresses, in any encoding that has ASCII in it. */
  public static byte[] withFiles(byte[] data, String mime) {
    if (!MARKUP.contains(mime.toLowerCase(Locale.ROOT))) return data;
    boolean html = mime.equalsIgnoreCase("text/html");  // where <script/> only begins one
    String text = new String(data, StandardCharsets.ISO_8859_1);
    if (!ANY.matcher(text).find()) return data;
    StringBuilder all = new StringBuilder(text.length() + 256);
    // In HTML, what is open of svg, math and the HTML inside them: only right in a drawing does "/>" end an element.
    ArrayDeque<String> drawings = new ArrayDeque<>();
    int at = 0;
    for (int open; (open = text.indexOf('<', at)) >= 0; ) {
      all.append(text, at, open);
      if (text.startsWith("<!--", open)) {
        at = html && text.startsWith(">", open + 4) ? open + 5 : html && text.startsWith("->", open + 4) ? open + 6 : past(text, "-->", open + 4);
        all.append(text, open, at);
      } else if (open + 1 < text.length() && Character.isLetter(text.charAt(open + 1))) {
        int end = end(text, open + 1);
        boolean closed = end < 0;
        at = closed ? ~end : end;
        all.append(tag(text.substring(open, at)));
        String name = html ? name(text, open + 1) : "";
        boolean drawn = !drawings.isEmpty() && !HTML_IN_DRAWINGS.contains(drawings.peek()), drawing = name.equals("svg") || name.equals("math");
        if ((!html || drawn || drawing) && closed) continue;  // it has nothing in it
        boolean holds = drawn && HTML_IN_DRAWINGS.contains(name) && (!name.equals("annotation-xml") || HTML_NOTE.matcher(text).region(open, at).find());
        if ((drawing || holds) && drawings.size() < DEEP) drawings.push(name);
        if (named(text, open, "style")) {
          int close = closing(text, "</style", at);
          all.append(STYLE.matcher(text.substring(at, close)).replaceAll("$1" + SCHEME + ":"));
          at = close;
        }
        for (String raw : RAW) if (named(text, open, raw)) {
          int close = closing(text, "</" + raw, at);
          all.append(text, at, close);
          at = close;
        }
      } else {
        if (!drawings.isEmpty() && text.startsWith("</", open)) {
          String name = name(text, open + 2);
          if (drawings.contains(name)) while (!drawings.pop().equals(name));
        }
        all.append('<');
        at = open + 1;
      }
    }
    return all.append(text, at, text.length()).toString().getBytes(StandardCharsets.ISO_8859_1);
  }

  /** Past the '>' of the tag whose name starts at [at], which is none in a quoted value. A quote anywhere else is a letter like others. ~ of it where the tag ends in "/>". */
  private static int end(String text, int at) {
    int all = text.length();
    while (at < all && !space(text.charAt(at)) && text.charAt(at) != '/' && text.charAt(at) != '>') at++;
    while (true) {
      boolean slash = false;  // one at the end of a value without quotes is the value's
      for (; at < all && (space(text.charAt(at)) || text.charAt(at) == '/'); at++) slash = text.charAt(at) == '/';
      if (at >= all) return all;
      if (text.charAt(at) == '>') return slash ? ~(at + 1) : at + 1;
      at++;  // a '=' here is of the name
      while (at < all && !space(text.charAt(at)) && "/>=".indexOf(text.charAt(at)) < 0) at++;
      while (at < all && space(text.charAt(at))) at++;
      if (at >= all || text.charAt(at) != '=') continue;
      at++;
      while (at < all && space(text.charAt(at))) at++;
      if (at < all && (text.charAt(at) == '"' || text.charAt(at) == '\'')) at = past(text, text.substring(at, at + 1), at + 1);
      else while (at < all && !space(text.charAt(at)) && text.charAt(at) != '>') at++;
    }
  }

  private static int past(String text, String what, int from) {
    int at = text.indexOf(what, from);
    return at < 0 ? text.length() : at + what.length();
  }

  private static String name(String text, int from) {
    int at = from;
    while (at < text.length() && !space(text.charAt(at)) && text.charAt(at) != '/' && text.charAt(at) != '>') at++;
    return text.substring(from, at).toLowerCase(Locale.ROOT);
  }

  private static boolean named(String text, int open, String name) {
    int after = open + 1 + name.length();
    return text.regionMatches(true, open + 1, name, 0, name.length()) && (after >= text.length() || !Character.isLetterOrDigit(text.charAt(after)) && text.charAt(after) != '-');
  }

  private static int closing(String text, String what, int from) {
    for (int at = from; (at = text.indexOf("</", at)) >= 0; at += 2) if (text.regionMatches(true, at, what, 0, what.length())) return at;
    return text.length();
  }

  private static String tag(String tag) {
    if (!ANY.matcher(tag).find()) return tag;
    StringBuilder to = new StringBuilder(tag.length() + 32);
    int at = 1, copied = 0, all = tag.length();
    while (at < all && !space(tag.charAt(at)) && tag.charAt(at) != '/' && tag.charAt(at) != '>') at++;
    while (at < all) {
      while (at < all && (space(tag.charAt(at)) || tag.charAt(at) == '/' || tag.charAt(at) == '>')) at++;
      int name = at;
      if (at < all) at++;  // a '=' here is of the name
      while (at < all && !space(tag.charAt(at)) && "/>=".indexOf(tag.charAt(at)) < 0) at++;
      String named = tag.substring(name, at).toLowerCase(Locale.ROOT);
      while (at < all && space(tag.charAt(at))) at++;
      if (at >= all || tag.charAt(at) != '=') continue;
      at++;
      while (at < all && space(tag.charAt(at))) at++;
      char quote = at < all && (tag.charAt(at) == '"' || tag.charAt(at) == '\'') ? tag.charAt(at++) : 0;
      int value = at;
      while (at < all && (quote != 0 ? tag.charAt(at) != quote : !space(tag.charAt(at)) && tag.charAt(at) != '>')) at++;
      Pattern where = NAMED.contains(named) ? AT_FIRST : named.equals("srcset") ? IN_SET : named.equals("style") ? STYLE : null;
      if (where != null) {
        to.append(tag, copied, value).append(where.matcher(tag.substring(value, at)).replaceAll("$1" + SCHEME + ":"));
        copied = at;
      }
      if (quote != 0 && at < all) at++;
    }
    return to.append(tag, copied, all).toString();
  }

  private static boolean space(char c) {
    return c == ' ' || c >= '\t' && c <= '\r';
  }
}
