package android.text;

import android.content.res.Resources;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.AlignmentSpan;
import android.text.style.BackgroundColorSpan;
import android.text.style.BulletSpan;
import android.text.style.CharacterStyle;
import android.text.style.ForegroundColorSpan;
import android.text.style.ImageSpan;
import android.text.style.ParagraphStyle;
import android.text.style.QuoteSpan;
import android.text.style.RelativeSizeSpan;
import android.text.style.StrikethroughSpan;
import android.text.style.StyleSpan;
import android.text.style.SubscriptSpan;
import android.text.style.SuperscriptSpan;
import android.text.style.TypefaceSpan;
import android.text.style.URLSpan;
import android.text.style.UnderlineSpan;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.xml.sax.XMLReader;

/** Styled text from HTML, however badly written, and HTML from styled text. */
public class Html {
  public static final int FROM_HTML_MODE_COMPACT = 63, FROM_HTML_MODE_LEGACY = 0,
      FROM_HTML_OPTION_USE_CSS_COLORS = 256, FROM_HTML_SEPARATOR_LINE_BREAK_BLOCKQUOTE = 32,
      FROM_HTML_SEPARATOR_LINE_BREAK_DIV = 16, FROM_HTML_SEPARATOR_LINE_BREAK_HEADING = 2,
      FROM_HTML_SEPARATOR_LINE_BREAK_LIST = 8, FROM_HTML_SEPARATOR_LINE_BREAK_LIST_ITEM = 4,
      FROM_HTML_SEPARATOR_LINE_BREAK_PARAGRAPH = 1, TO_HTML_PARAGRAPH_LINES_CONSECUTIVE = 0,
      TO_HTML_PARAGRAPH_LINES_INDIVIDUAL = 1;
  public interface ImageGetter { Drawable getDrawable(String source); }
  public interface TagHandler { void handleTag(boolean opening, String tag, Editable output, XMLReader reader); }

  private Html() {}

  public static Spanned fromHtml(String source) { return fromHtml(source, FROM_HTML_MODE_LEGACY, null, null); }
  public static Spanned fromHtml(String source, int flags) { return fromHtml(source, flags, null, null); }
  public static Spanned fromHtml(String source, ImageGetter images, TagHandler tags) { return fromHtml(source, FROM_HTML_MODE_LEGACY, images, tags); }
  public static Spanned fromHtml(String source, int flags, ImageGetter images, TagHandler tags) { return new Reader(flags, images, tags).read(source); }

  // ---- From HTML ----

  private static final Set<String> VOID = set("area base basefont br col frame hr img input isindex link meta param embed wbr");
  private static final Set<String> INLINE = set("a b big code em font i s small strike strong sub sup tt u cite dfn del ins kbd samp var"); // reopened after a block ends them
  private static final Set<String> BLOCK = set("address blockquote center dir div dl fieldset form h1 h2 h3 h4 h5 h6 hr menu ol p pre table ul");
  private static final Set<String> RAW = set("script style");
  private static Set<String> set(String names) { return new HashSet<>(Arrays.asList(names.split(" "))); }

  private static final class Mark {
    final String kind, text;
    final int number;
    Mark(String kind, String text, int number) { this.kind = kind; this.text = text; this.number = number; }
  }
  private static final class Element {
    final String name;
    final Map<String, String> attributes;
    Element(String name, Map<String, String> attributes) { this.name = name; this.attributes = attributes; }
  }

  private static final class Reader {
    private static final float[] SIZES = {1.5f, 1.4f, 1.3f, 1.2f, 1.1f, 1f};
    private final int flags;
    private final ImageGetter images;
    private final TagHandler tags;
    private final SpannableStringBuilder out = new SpannableStringBuilder();
    private final List<Element> open = new ArrayList<>();

    Reader(int flags, ImageGetter images, TagHandler tags) { this.flags = flags; this.images = images; this.tags = tags; }

    Spanned read(String s) {
      int n = s.length(), i = 0;
      StringBuilder text = new StringBuilder();
      while (i < n) {
        int at = s.indexOf('<', i);
        if (at < 0) at = n;
        text.append(s, i, at);
        i = at;
        if (i == n) break;
        char next = i + 1 < n ? s.charAt(i + 1) : ' ';
        if (s.startsWith("<!--", i)) {
          flush(text);
          int end = s.indexOf("-->", i + 4);
          i = end < 0 ? n : end + 3;
        } else if (next == '!' || next == '?') {
          flush(text);
          int end = s.indexOf('>', i);
          i = end < 0 ? n : end + 1;
        } else if (next == '/' && i + 2 < n && Character.isLetter(s.charAt(i + 2))) {
          flush(text);
          int end = s.indexOf('>', i);
          String name = s.substring(i + 2, end < 0 ? n : end).trim().toLowerCase(Locale.ROOT);
          i = end < 0 ? n : end + 1;
          close(name);
        } else if (Character.isLetter(next)) {
          flush(text);
          if (s.indexOf('>', i) < 0) break; // a tag that never ends is no tag
          i = tag(s, i + 1);
        } else {
          text.append('<');
          i++;
        }
      }
      flush(text);
      while (!open.isEmpty()) end(open.remove(open.size() - 1).name);
      for (ParagraphStyle span : out.getSpans(0, out.length(), ParagraphStyle.class)) {
        int start = out.getSpanStart(span), end = out.getSpanEnd(span);
        if (end - 2 >= 0 && out.charAt(end - 1) == '\n' && out.charAt(end - 2) == '\n') end--; // not the blank line that follows
        if (end == start) out.removeSpan(span);
        else out.setSpan(span, start, end, Spannable.SPAN_PARAGRAPH);
      }
      return out;
    }

    private int tag(String s, int i) {
      int n = s.length(), from = i;
      while (i < n && " \t\r\n/>".indexOf(s.charAt(i)) < 0) i++;
      String name = s.substring(from, i).toLowerCase(Locale.ROOT);
      Map<String, String> attributes = new HashMap<>();
      boolean empty = false;
      while (i < n && s.charAt(i) != '>') {
        char c = s.charAt(i);
        if (c == '/' || c <= ' ') { empty = c == '/' || empty; i++; continue; }
        empty = false;
        from = i;
        while (i < n && " \t\r\n/>=".indexOf(s.charAt(i)) < 0) i++;
        String key = s.substring(from, i).toLowerCase(Locale.ROOT), value = key;
        while (i < n && s.charAt(i) <= ' ') i++;
        if (i < n && s.charAt(i) == '=') {
          i++;
          while (i < n && s.charAt(i) <= ' ') i++;
          if (i < n && (s.charAt(i) == '"' || s.charAt(i) == '\'')) {
            int end = s.indexOf(s.charAt(i), i + 1);
            if (end < 0) end = n;
            value = s.substring(i + 1, end);
            i = Math.min(n, end + 1);
          } else {
            from = i;
            while (i < n && s.charAt(i) > ' ' && s.charAt(i) != '>') i++;
            value = s.substring(from, i);
          }
        } else if (i == from) i++;
        if (!key.isEmpty()) attributes.putIfAbsent(key, decode(value));
      }
      i = Math.min(n, i + 1);
      begin(name, attributes);
      if (empty || VOID.contains(name)) close(name);
      else if (RAW.contains(name)) { // up to its end tag this is no HTML, but the text is kept
        int end = s.toLowerCase(Locale.ROOT).indexOf("</" + name, i);
        if (end < 0) end = n;
        characters(s.substring(i, end));
        i = end;
      }
      return i;
    }

    private int find(String... names) {
      for (int i = open.size() - 1; i >= 0; i--) for (String name : names) if (open.get(i).name.equals(name)) return i;
      return -1;
    }

    /** The document that every fragment belongs to. */
    private void document() {
      if (find("html") < 0) push(new Element("html", new HashMap<>()));
      if (find("body", "head") < 0) push(new Element("body", new HashMap<>()));
    }
    private void push(Element e) { open.add(e); start(e); }

    private void begin(String name, Map<String, String> attributes) {
      if (name.equals("html") || name.equals("body") || name.equals("head")) {
        if (find(name) >= 0) return;
        if (!name.equals("html") && find("html") < 0) push(new Element("html", new HashMap<>()));
        if (name.equals("body")) close("head");
        push(new Element(name, attributes));
        return;
      }
      document();
      List<Element> again = new ArrayList<>();
      if (BLOCK.contains(name)) again = closeTo(find("p"));
      else if (name.equals("li")) {
        int item = find("li");
        if (item >= 0 && item > find("ul", "ol", "menu", "dir")) again = closeTo(item);
      } else if (name.equals("a")) again = closeTo(find("a"));
      push(new Element(name, attributes));
      for (Element e : again) if (!e.name.equals(name)) push(e);
    }

    /** Ends everything down to this one and returns what has to go on after it. */
    private List<Element> closeTo(int index) {
      List<Element> again = new ArrayList<>();
      if (index < 0) return again;
      for (int i = open.size() - 1; i >= index; i--) {
        Element e = open.remove(i);
        end(e.name);
        if (i > index && INLINE.contains(e.name)) again.add(0, e);
      }
      return again;
    }

    private void close(String name) {
      if (name.equals("html") || name.equals("body")) return; // what follows still belongs to it
      int index = find(name);
      if (index >= 0) for (Element e : closeTo(index)) push(e);
    }

    private void flush(StringBuilder text) {
      if (text.length() == 0) return;
      String all = decode(text.toString());
      text.setLength(0);
      if (find("body") < 0 && find("head") < 0 && all.trim().isEmpty()) return;
      document();
      characters(all);
    }

    private void characters(String s) {
      StringBuilder add = new StringBuilder();
      for (int i = 0; i < s.length(); i++) {
        char c = s.charAt(i);
        if (c == '\r' || c == '\t') c = ' ';
        if (c != ' ' && c != '\n') { add.append(c); continue; }
        char before = add.length() > 0 ? add.charAt(add.length() - 1) : out.length() > 0 ? out.charAt(out.length() - 1) : '\n';
        if (before != ' ' && before != '\n') add.append(' ');
      }
      out.append(add);
    }

    // What each element means

    private void mark(String kind, String text, int number) { out.setSpan(new Mark(kind, text, number), out.length(), out.length(), Spannable.SPAN_INCLUSIVE_EXCLUSIVE); }
    private Mark last(String kind) {
      Mark[] all = out.getSpans(0, out.length(), Mark.class);
      for (int i = all.length - 1; i >= 0; i--) if (all[i].kind.equals(kind) && out.getSpanFlags(all[i]) == Spannable.SPAN_INCLUSIVE_EXCLUSIVE) return all[i];
      return null;
    }
    private void apply(Mark mark, Object... spans) {
      int from = out.getSpanStart(mark);
      out.removeSpan(mark);
      if (from != out.length()) for (Object span : spans) out.setSpan(span, from, out.length(), Spannable.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
    private void finish(String kind, Object span) {
      Mark mark = last(kind);
      if (mark != null) apply(mark, span);
    }

    private void newlines(int wanted) {
      int have = 0, n = out.length();
      if (n == 0) return;
      while (have < n && out.charAt(n - 1 - have) == '\n') have++;
      for (; have < wanted; have++) out.append("\n");
    }
    private void startBlock(int flag, Map<String, String> a) {
      int margin = (flags & flag) != 0 ? 1 : 2;
      newlines(margin);
      mark("newline", null, margin);
      String align = style(a, "text-align");
      if (align == null) return;
      if (align.equalsIgnoreCase("start")) mark("align", null, 0);
      else if (align.equalsIgnoreCase("center")) mark("align", null, 1);
      else if (align.equalsIgnoreCase("end")) mark("align", null, 2);
    }
    private void endBlock() {
      Mark mark = last("newline");
      if (mark != null) { newlines(mark.number); out.removeSpan(mark); }
      Mark align = last("align");
      if (align != null) apply(align, new AlignmentSpan.Standard(align.number == 0 ? Layout.Alignment.ALIGN_NORMAL
          : align.number == 1 ? Layout.Alignment.ALIGN_CENTER : Layout.Alignment.ALIGN_OPPOSITE));
    }

    private static String style(Map<String, String> a, String property) {
      String style = a.get("style");
      if (style == null) return null;
      Matcher m = Pattern.compile("(?:\\s+|\\A)" + property + "\\s*:\\s*(\\S*)\\b").matcher(style);
      return m.find() ? m.group(1) : null;
    }
    private void startCss(Map<String, String> a) {
      if (a.get("style") == null) return;
      int color = color(style(a, "color"));
      if (color != -1) mark("color", null, color | 0xff000000);
      color = color(style(a, "background(?:-color)?"));
      if (color != -1) mark("background", null, color | 0xff000000);
      if ("line-through".equalsIgnoreCase(style(a, "text-decoration"))) mark("strike", null, 0);
    }
    private void endCss() {
      finish("strike", new StrikethroughSpan());
      Mark back = last("background");
      if (back != null) apply(back, new BackgroundColorSpan(back.number));
      Mark color = last("color");
      if (color != null) apply(color, new ForegroundColorSpan(color.number));
    }
    private int color(String text) {
      if (text == null) return -1;
      text = text.toLowerCase(Locale.ROOT);
      if ((flags & FROM_HTML_OPTION_USE_CSS_COLORS) != 0) {
        switch (text) {
          case "darkgray": case "darkgrey": return 0xffa9a9a9;
          case "gray": case "grey": return 0xff808080;
          case "lightgray": case "lightgrey": return 0xffd3d3d3;
          case "green": return 0xff008000;
          default:
        }
      }
      try { if (!text.startsWith("#")) return Color.parseColor(text); } catch (IllegalArgumentException e) { /* a number, then */ }
      try {
        boolean minus = text.startsWith("-");
        String digits = minus ? text.substring(1) : text;
        int radix = digits.startsWith("0x") || digits.startsWith("#") ? 16 : digits.length() > 1 && digits.startsWith("0") ? 8 : 10;
        digits = digits.substring(digits.startsWith("0x") ? 2 : radix == 16 || radix == 8 ? 1 : 0);
        return (int) (Long.parseLong(digits, radix) * (minus ? -1 : 1));
      } catch (NumberFormatException e) { return -1; }
    }

    private static int heading(String name) { return name.length() == 2 && name.charAt(0) == 'h' && name.charAt(1) >= '1' && name.charAt(1) <= '6' ? name.charAt(1) - '1' : -1; }

    private void start(Element e) {
      Map<String, String> a = e.attributes;
      switch (e.name) {
        case "br": break; // its end tag breaks the line
        case "p": startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_PARAGRAPH, a); startCss(a); break;
        case "ul": startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_LIST, a); break;
        case "li": startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_LIST_ITEM, a); mark("bullet", null, 0); startCss(a); break;
        case "div": startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_DIV, a); break;
        case "span": startCss(a); break;
        case "strong": case "b": mark("bold", null, 0); break;
        case "em": case "cite": case "dfn": case "i": mark("italic", null, 0); break;
        case "big": mark("big", null, 0); break;
        case "small": mark("small", null, 0); break;
        case "font": {
          int color = color(a.get("color"));
          if (color != -1) mark("color", null, color | 0xff000000);
          if (!TextUtils.isEmpty(a.get("face"))) mark("font", a.get("face"), 0);
          break;
        }
        case "blockquote": startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_BLOCKQUOTE, a); mark("quote", null, 0); break;
        case "tt": mark("mono", null, 0); break;
        case "a": mark("link", a.get("href"), 0); break;
        case "u": mark("underline", null, 0); break;
        case "del": case "s": case "strike": mark("strike", null, 0); break;
        case "sup": mark("super", null, 0); break;
        case "sub": mark("sub", null, 0); break;
        case "img": image(a.get("src")); break;
        default:
          int level = heading(e.name);
          if (level >= 0) { startBlock(FROM_HTML_SEPARATOR_LINE_BREAK_HEADING, a); mark("heading", null, level); }
          else if (tags != null) tags.handleTag(true, e.name, out, NONE);
      }
    }

    private void end(String name) {
      switch (name) {
        case "br": out.append('\n'); break;
        case "p": endCss(); endBlock(); break;
        case "ul": case "div": endBlock(); break;
        case "li": endCss(); endBlock(); finish("bullet", new BulletSpan()); break;
        case "span": endCss(); break;
        case "strong": case "b": finish("bold", new StyleSpan(Typeface.BOLD)); break;
        case "em": case "cite": case "dfn": case "i": finish("italic", new StyleSpan(Typeface.ITALIC)); break;
        case "big": finish("big", new RelativeSizeSpan(1.25f)); break;
        case "small": finish("small", new RelativeSizeSpan(0.8f)); break;
        case "font": {
          Mark font = last("font"), color = last("color");
          if (font != null) apply(font, new TypefaceSpan(font.text));
          if (color != null) apply(color, new ForegroundColorSpan(color.number));
          break;
        }
        case "blockquote": endBlock(); finish("quote", new QuoteSpan()); break;
        case "tt": finish("mono", new TypefaceSpan("monospace")); break;
        case "a": {
          Mark link = last("link");
          if (link != null && link.text != null) apply(link, new URLSpan(link.text));
          break;
        }
        case "u": finish("underline", new UnderlineSpan()); break;
        case "del": case "s": case "strike": finish("strike", new StrikethroughSpan()); break;
        case "sup": finish("super", new SuperscriptSpan()); break;
        case "sub": finish("sub", new SubscriptSpan()); break;
        case "img": break;
        default:
          if (heading(name) >= 0) {
            Mark h = last("heading");
            if (h != null) apply(h, new RelativeSizeSpan(SIZES[h.number]), new StyleSpan(Typeface.BOLD));
            endBlock();
          } else if (tags != null) tags.handleTag(false, name, out, NONE);
      }
    }

    private void image(String source) {
      Drawable d = images == null ? null : images.getDrawable(source);
      if (d == null) {
        d = Resources.getSystem().getDrawable(android.R.drawable.ic_menu_report_image);
        d.setBounds(0, 0, d.getIntrinsicWidth(), d.getIntrinsicHeight());
      }
      int at = out.length();
      out.append("\uFFFC");
      out.setSpan(new ImageSpan(d, source), at, out.length(), Spannable.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
  }

  /** The parser as a tag handler sees it. It has no features or properties to set. */
  private static final XMLReader NONE = new org.xml.sax.helpers.XMLFilterImpl();

  private static final Map<String, Integer> ENTITIES = new HashMap<>();
  static {
    // ISO 8859-1 from 160 on, in order, then the others of HTML 4.
    String latin = "nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo "
        + "frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute "
        + "Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml "
        + "igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml";
    int code = 160;
    for (String name : latin.split(" ")) ENTITIES.put(name, code++);
    code = 0x391;
    for (String name : "Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi Omicron Pi Rho - Sigma Tau Upsilon Phi Chi Psi Omega".split(" ")) {
      ENTITIES.put(name, code);
      ENTITIES.put(name.toLowerCase(Locale.ROOT), code++ + 32);
    }
    ENTITIES.put("sigmaf", 0x3c2);
    String others = "lt 3c gt 3e amp 26 quot 22 apos 27 OElig 152 oelig 153 Scaron 160 scaron 161 Yuml 178 fnof 192 circ 2c6 tilde 2dc ensp 2002 emsp 2003 thinsp 2009 zwnj 200c "
        + "zwj 200d lrm 200e rlm 200f ndash 2013 mdash 2014 lsquo 2018 rsquo 2019 sbquo 201a ldquo 201c rdquo 201d bdquo 201e dagger 2020 Dagger 2021 bull 2022 hellip 2026 "
        + "permil 2030 prime 2032 Prime 2033 lsaquo 2039 rsaquo 203a oline 203e frasl 2044 euro 20ac image 2111 weierp 2118 real 211c trade 2122 alefsym 2135 larr 2190 "
        + "uarr 2191 rarr 2192 darr 2193 harr 2194 crarr 21b5 lArr 21d0 uArr 21d1 rArr 21d2 dArr 21d3 hArr 21d4 forall 2200 part 2202 exist 2203 empty 2205 nabla 2207 "
        + "isin 2208 notin 2209 ni 220b prod 220f sum 2211 minus 2212 lowast 2217 radic 221a prop 221d infin 221e ang 2220 and 2227 or 2228 cap 2229 cup 222a int 222b "
        + "there4 2234 sim 223c cong 2245 asymp 2248 ne 2260 equiv 2261 le 2264 ge 2265 sub 2282 sup 2283 nsub 2284 sube 2286 supe 2287 oplus 2295 otimes 2297 perp 22a5 "
        + "sdot 22c5 loz 25ca spades 2660 clubs 2663 hearts 2665 diams 2666";
    String[] pairs = others.split(" ");
    for (int i = 0; i < pairs.length; i += 2) ENTITIES.put(pairs[i], Integer.parseInt(pairs[i + 1], 16));
  }

  private static String decode(String s) {
    if (s.indexOf('&') < 0) return s;
    StringBuilder to = new StringBuilder();
    for (int i = 0; i < s.length(); ) {
      char c = s.charAt(i);
      if (c != '&') { to.append(c); i++; continue; }
      int end = i + 1;
      if (end < s.length() && s.charAt(end) == '#') end++;
      while (end < s.length() && Character.isLetterOrDigit(s.charAt(end))) end++;
      String name = s.substring(i + 1, end);
      int value = -1;
      try {
        if (name.startsWith("#x") || name.startsWith("#X")) value = Integer.parseInt(name.substring(2), 16);
        else if (name.startsWith("#")) value = Integer.parseInt(name.substring(1));
        else if (ENTITIES.containsKey(name)) value = ENTITIES.get(name);
      } catch (NumberFormatException e) { /* text that only looks like one */ }
      if (value <= 0 || !Character.isValidCodePoint(value)) { to.append(c); i++; continue; }
      to.appendCodePoint(value);
      i = end < s.length() && s.charAt(end) == ';' ? end + 1 : end;
    }
    return to.toString();
  }

  // ---- To HTML ----

  public static String toHtml(Spanned text) { return toHtml(text, TO_HTML_PARAGRAPH_LINES_CONSECUTIVE); }
  public static String toHtml(Spanned text, int option) {
    StringBuilder to = new StringBuilder();
    if ((option & 1) == TO_HTML_PARAGRAPH_LINES_INDIVIDUAL) { quotes(to, text, 0, text.length(), option); return to.toString(); }
    for (int i = 0, next; i < text.length(); i = next) {
      next = text.nextSpanTransition(i, text.length(), ParagraphStyle.class);
      String align = null;
      for (ParagraphStyle span : text.getSpans(i, next, ParagraphStyle.class))
        if (span instanceof AlignmentSpan) {
          Layout.Alignment a = ((AlignmentSpan) span).getAlignment();
          align = a == Layout.Alignment.ALIGN_CENTER ? "center" : a == Layout.Alignment.ALIGN_OPPOSITE ? "right" : "left";
        }
      if (align != null) to.append("<div align=\"").append(align).append("\" >");
      quotes(to, text, i, next, option);
      if (align != null) to.append("</div>");
    }
    return to.toString();
  }
  public static String escapeHtml(CharSequence text) {
    StringBuilder to = new StringBuilder();
    escape(to, text, 0, text.length());
    return to.toString();
  }

  private static void quotes(StringBuilder to, Spanned text, int start, int end, int option) {
    for (int i = start, next; i < end; i = next) {
      next = text.nextSpanTransition(i, end, QuoteSpan.class);
      int quotes = text.getSpans(i, next, QuoteSpan.class).length;
      for (int q = 0; q < quotes; q++) to.append("<blockquote>");
      if ((option & 1) == TO_HTML_PARAGRAPH_LINES_CONSECUTIVE) consecutive(to, text, i, next);
      else individual(to, text, i, next);
      for (int q = 0; q < quotes; q++) to.append("</blockquote>\n");
    }
  }
  private static String direction(Spanned text, int start, int end) {
    return TextDirectionHeuristics.FIRSTSTRONG_LTR.isRtl(text, start, end - start) ? " dir=\"rtl\"" : " dir=\"ltr\"";
  }
  private static void consecutive(StringBuilder to, Spanned text, int start, int end) {
    to.append("<p").append(direction(text, start, end)).append('>');
    for (int i = start, next; i < end; i = next) {
      next = TextUtils.indexOf(text, '\n', i, end);
      if (next < 0) next = end;
      int breaks = 0;
      while (next < end && text.charAt(next) == '\n') { breaks++; next++; }
      runs(to, text, i, next - breaks);
      if (breaks == 1) { to.append("<br>\n"); continue; }
      for (int b = 2; b < breaks; b++) to.append("<br>");
      if (next != end) to.append("</p>\n").append("<p").append(direction(text, start, end)).append('>');
    }
    to.append("</p>\n");
  }
  private static String styles(Spanned text, int start, int end, boolean margins, boolean align) {
    String css = margins ? "margin-top:0; margin-bottom:0;" : "";
    if (align) for (AlignmentSpan span : text.getSpans(start, end, AlignmentSpan.class)) {
      if ((text.getSpanFlags(span) & Spanned.SPAN_PARAGRAPH) != Spanned.SPAN_PARAGRAPH) continue;
      Layout.Alignment a = span.getAlignment();
      css += (css.isEmpty() ? "" : " ") + "text-align:" + (a == Layout.Alignment.ALIGN_CENTER ? "center" : a == Layout.Alignment.ALIGN_OPPOSITE ? "end" : "start") + ";";
      break;
    }
    return css.isEmpty() ? "" : " style=\"" + css + "\"";
  }
  private static void individual(StringBuilder to, Spanned text, int start, int end) {
    boolean list = false;
    for (int i = start, next; i <= end; i = next + 1) {
      next = TextUtils.indexOf(text, '\n', i, end);
      if (next < 0) next = end;
      if (next == i) {
        if (list) { list = false; to.append("</ul>\n"); }
        to.append("<br>\n");
        continue;
      }
      boolean item = false;
      for (ParagraphStyle span : text.getSpans(i, next, ParagraphStyle.class))
        if ((text.getSpanFlags(span) & Spanned.SPAN_PARAGRAPH) == Spanned.SPAN_PARAGRAPH && span instanceof BulletSpan) item = true;
      if (item && !list) to.append("<ul").append(styles(text, i, next, true, false)).append(">\n");
      if (!item && list) to.append("</ul>\n");
      list = item;
      String tag = item ? "li" : "p";
      to.append('<').append(tag).append(direction(text, i, next)).append(styles(text, i, next, !item, true)).append('>');
      runs(to, text, i, next);
      to.append("</").append(tag).append(">\n");
      if (next == end && list) { list = false; to.append("</ul>\n"); }
    }
  }

  private static void runs(StringBuilder to, Spanned text, int start, int end) {
    for (int i = start, next; i < end; i = next) {
      next = text.nextSpanTransition(i, end, CharacterStyle.class);
      int from = i;
      List<String> after = new ArrayList<>();
      for (CharacterStyle span : text.getSpans(i, next, CharacterStyle.class)) {
        String tag = null, open = null;
        if (span instanceof StyleSpan) {
          int style = ((StyleSpan) span).getStyle();
          if ((style & Typeface.BOLD) != 0) { to.append("<b>"); after.add("</b>"); }
          if ((style & Typeface.ITALIC) != 0) { to.append("<i>"); after.add("</i>"); }
        }
        if (span instanceof TypefaceSpan && "monospace".equals(((TypefaceSpan) span).getFamily())) tag = "tt";
        if (span instanceof SuperscriptSpan) tag = "sup";
        if (span instanceof SubscriptSpan) tag = "sub";
        if (span instanceof UnderlineSpan) tag = "u";
        if (span instanceof StrikethroughSpan) open = "span style=\"text-decoration:line-through;\"";
        if (span instanceof URLSpan) { open = "a href=\"" + ((URLSpan) span).getURL() + "\""; tag = "a"; }
        if (span instanceof ImageSpan) { to.append("<img src=\"").append(((ImageSpan) span).getSource()).append("\">"); from = next; } // in place of its character
        if (span instanceof AbsoluteSizeSpan) {
          AbsoluteSizeSpan size = (AbsoluteSizeSpan) span;
          float dp = size.getSize();
          if (!size.getDip()) dp /= Resources.getSystem().getDisplayMetrics().density;
          open = String.format(Locale.US, "span style=\"font-size:%.0fpx\";", dp);
        }
        if (span instanceof RelativeSizeSpan) open = String.format(Locale.US, "span style=\"font-size:%.2fem;\"", ((RelativeSizeSpan) span).getSizeChange());
        if (span instanceof ForegroundColorSpan) open = String.format(Locale.US, "span style=\"color:#%06X;\"", 0xffffff & ((ForegroundColorSpan) span).getForegroundColor());
        if (span instanceof BackgroundColorSpan) open = String.format(Locale.US, "span style=\"background-color:#%06X;\"", 0xffffff & ((BackgroundColorSpan) span).getBackgroundColor());
        if (tag == null && open == null) continue;
        to.append('<').append(open == null ? tag : open).append('>');
        after.add("</" + (tag == null ? "span" : tag) + ">");
      }
      escape(to, text, from, next);
      for (int k = after.size() - 1; k >= 0; k--) to.append(after.get(k));
    }
  }

  private static void escape(StringBuilder to, CharSequence text, int start, int end) {
    for (int i = start; i < end; i++) {
      char c = text.charAt(i);
      if (c == '<') to.append("&lt;");
      else if (c == '>') to.append("&gt;");
      else if (c == '&') to.append("&amp;");
      else if (c >= 0xd800 && c <= 0xdfff) {
        if (c < 0xdc00 && i + 1 < end && Character.isLowSurrogate(text.charAt(i + 1))) to.append("&#").append(Character.toCodePoint(c, text.charAt(++i))).append(';');
      } else if (c > 0x7e || c < ' ') to.append("&#").append((int) c).append(';');
      else if (c == ' ') {
        while (i + 1 < end && text.charAt(i + 1) == ' ') { to.append("&nbsp;"); i++; }
        to.append(' ');
      } else to.append(c);
    }
  }
}
