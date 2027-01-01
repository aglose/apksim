package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** The android.text.method classes, input filters, Linkify and date patterns that text views use. */
final class TextMethods {
  private static final String M = "Landroid/text/method/", CHARS = Text.CHARS;
  private static final String FILTER = "Landroid/text/InputFilter$";

  private TextMethods() {}

  static void hosts() {
    Hosts.host(M + "PasswordTransformationMethod;", Transform.class);
    Hosts.host(M + "SingleLineTransformationMethod;", Transform.class);
    Hosts.host(M + "HideReturnsTransformationMethod;", Transform.class);
    Hosts.host(M + "AllCapsTransformationMethod;", Transform.class);
    Hosts.host(M + "ReplacementTransformationMethod;", Transform.class);
    Hosts.host(M + "BaseMovementMethod;", Movement.class);
    Hosts.host(M + "ScrollingMovementMethod;", Movement.class);
    Hosts.host(M + "LinkMovementMethod;", Movement.class);
    Hosts.host(M + "ArrowKeyMovementMethod;", Movement.class);
    Hosts.host(M + "MetaKeyKeyListener;", Listener.class);
    Hosts.host(M + "BaseKeyListener;", Listener.class);
    Hosts.host(M + "NumberKeyListener;", Listener.class);
    Hosts.host(M + "TextKeyListener;", Listener.class);
    Hosts.host(M + "QwertyKeyListener;", Listener.class);
    Hosts.host(M + "DigitsKeyListener;", Listener.class);
    Hosts.host(M + "DialerKeyListener;", Listener.class);
    Hosts.host(M + "DateKeyListener;", Listener.class);
    Hosts.host(M + "TimeKeyListener;", Listener.class);
    Hosts.host(M + "DateTimeKeyListener;", Listener.class);
    Hosts.host(FILTER + "LengthFilter;", Limit.class);
    Hosts.host(FILTER + "AllCaps;", Upper.class);
    Hosts.host("Landroid/text/util/Linkify;", Links.class);
    Hosts.host("Landroid/text/format/DateFormat;", Dates.class);
  }

  private static Obj make(Vm vm, String type) { return vm.construct(type); }
  private static final java.util.Map<Vm, java.util.Map<String, Obj>> SHARED = java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());
  private static Obj shared(Vm vm, String type) {
    return SHARED.computeIfAbsent(vm, key -> new java.util.concurrent.ConcurrentHashMap<>()).computeIfAbsent(type, key -> make(vm, type));
  }
  static Object password(Vm vm) { return make(vm, M + "PasswordTransformationMethod;"); }
  static Object single(Vm vm) { return make(vm, M + "SingleLineTransformationMethod;"); }
  static Object caps(Vm vm) { return make(vm, M + "AllCapsTransformationMethod;"); }
  static Object links(Vm vm) { return make(vm, M + "LinkMovementMethod;"); }
  static Object arrows(Vm vm) { return make(vm, M + "ArrowKeyMovementMethod;"); }
  static Object empty(Vm vm) { return GuestText.spannable(vm, "", GuestText.SPANNED); }
  private static boolean kind(Object o, String name) { return o instanceof Obj p && p.data instanceof Transform t && t.type.contains(name); }
  static boolean isPassword(Object o) { return kind(o, "Password"); }
  static boolean isSingle(Object o) { return kind(o, "SingleLine"); }
  static boolean isCaps(Object o) { return kind(o, "AllCaps"); }
  static boolean isLinks(Object o) { return o instanceof Obj p && p.data instanceof Movement m && m.links; }
  static Object listener(Vm vm, int type) {
    int kind = type & 15, extra = type & 0xfff0;
    Obj out = make(vm, M + (kind == 2 ? "DigitsKeyListener;" : kind == 3 ? "DialerKeyListener;" : kind == 4 ? "DateTimeKeyListener;" : "TextKeyListener;"));
    Listener l = (Listener) out.data;
    l.inputType = type;
    l.sign = kind == 2 && (extra & 0x1000) != 0;
    l.decimal = kind == 2 && (extra & 0x2000) != 0;
    return out;
  }
  static Object digits(Vm vm, String accepted) {
    Obj out = make(vm, M + "DigitsKeyListener;");
    ((Listener) out.data).accepted = accepted;
    ((Listener) out.data).inputType = 1;
    return out;
  }
  static Object length(Vm vm, int max) {
    Obj out = vm.allocate(FILTER + "LengthFilter;");
    vm.call(out, "<init>", "(I)V", max);
    return out;
  }
  static Obj font(Vm vm, int id) {
    Resources.Value v = vm.resources.resolve(id, 0);
    if (v == null || v.type() != 3) throw vm.resources.missing(id);
    String path = vm.resources.string(v.data());
    if (path.endsWith(".xml")) return family(vm, id, v.data(), path);
    return FONTS.computeIfAbsent(vm, key -> new java.util.concurrent.ConcurrentHashMap<>()).computeIfAbsent(v.data(), key -> { // its string names the APK too
      try (InputStream in = vm.resources.file(id)) {
        if (in == null) throw vm.resources.missing(id);
        return Typefaces.load(vm, in.readAllBytes());
      } catch (IOException e) { throw vm.resources.missing(id); }
    });
  }
  /** A family lists its files by weight and slant: the typeface starts at the regular one and can become the others. */
  private static Obj family(Vm vm, int id, int key, String path) {
    var known = FONTS.computeIfAbsent(vm, k -> new java.util.concurrent.ConcurrentHashMap<>());
    Obj had = known.get(key);
    if (had != null) return had;
    java.util.List<Typefaces.Face> faces = new java.util.ArrayList<>();
    for (Layouts.Tag font : Layouts.read(vm, id).children()) {
      int file = font.attrs().ref("font", 0);
      if (file == 0) continue;
      var weight = font.attrs().byName("fontWeight");
      var style = font.attrs().byName("fontStyle");
      var ttc = font.attrs().byName("ttcIndex");
      var axes = font.attrs().byName("fontVariationSettings");
      Typefaces.Face read;
      try (InputStream in = vm.resources.file(file)) {
        read = in == null ? null : Typefaces.read(in.readAllBytes(), ttc == null ? 0 : ttc.value().data());
      } catch (IOException e) { read = null; }
      if (read == null) throw vm.resources.missing("Font resource", id);
      if (axes != null && axes.literal() != null)
        read = Typefaces.vary(read, (Object[]) vm.callStatic(Typefaces.AXIS, "fromFontVariationSettings", "(Ljava/lang/String;)[" + Typefaces.AXIS, axes.literal()));
      faces.add(new Typefaces.Face(read.name(), weight == null ? read.weight() : weight.value().data(),
          style == null ? read.italic() : style.value().data() != 0, read.file(), read.fileWeight()));
    }
    if (faces.isEmpty()) throw new UnsupportedOperationException("downloadable font " + path);
    Obj made = Typefaces.typeface(vm, Typefaces.pick(java.util.List.copyOf(faces), java.util.List.of(), 400, false));
    Obj raced = known.putIfAbsent(key, made);
    return raced != null ? raced : made;
  }
  private static final java.util.Map<Vm, java.util.Map<Integer, Obj>> FONTS = java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());

  /** What a key listener lets through of newly typed text. Null accepts it as it is. */
  static Object accept(Vm vm, Object keys, Object with, Obj into, int from, int to) {
    if (!(keys instanceof Obj o) || !vm.isInstance(keys, "Landroid/text/InputFilter;")) return null;
    return vm.call(keys, "filter", "(" + CHARS + "IILandroid/text/Spanned;II)" + CHARS, with, 0, with.toString().length(), into, from, to);
  }

  static class Transform implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    final String type;
    Transform(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; type = Widget.platformType(vm, peer.type); }
    @Override public Obj peer() { return peer; }
    static Obj getInstance(Vm vm, Hosts.Owner owner) { return shared(vm, owner.type()); }
    void init() {}
    void init(Obj context) {}
    Object getTransformation(Object source, View view) {
      if (source == null) return null;
      if (type.contains("Password")) return "\u2022".repeat(source.toString().length());
      if (type.contains("AllCaps")) return caps(vm, source);
      char[] from = type.contains("SingleLine") ? new char[]{'\n', '\r'} : type.contains("HideReturns") ? new char[]{'\r'} : (char[]) vm.call(peer, "getOriginal", "()[C");
      char[] to = type.contains("SingleLine") ? new char[]{' ', '\ufeff'} : type.contains("HideReturns") ? new char[]{'\ufeff'} : (char[]) vm.call(peer, "getReplacement", "()[C");
      String s = source.toString(), out = s;
      for (int i = 0; i < from.length; i++) out = out.replace(from[i], to[i]);
      return out.equals(s) ? source : respan(vm, source, out);
    }
    void onFocusChanged(View v, Object text, boolean on, int direction, Obj rect) {}
    void beforeTextChanged(Object s, int a, int b, int c) {}
    void onTextChanged(Object s, int a, int b, int c) {}
    void afterTextChanged(Object s) {}
  }

  static Object caps(Vm vm, Object source) {
    String s = source.toString();
    StringBuilder out = new StringBuilder(s.length());
    // Letters that grow in capitals would move the spans, so they only grow in plain text.
    if (!GuestText.spanned(source)) return s.toUpperCase(vm.resources.locale());
    for (int i = 0; i < s.length(); i++) out.append(Character.toUpperCase(s.charAt(i)));
    return respan(vm, source, out.toString());
  }
  /** The same spans over different text of the same length. */
  private static Object respan(Vm vm, Object source, String text) {
    GuestText t = GuestText.of(source);
    if (t == null) return text;
    Obj out = GuestText.spannable(vm, text, GuestText.SPANNABLE);
    for (GuestText.Span span : t.spans(vm, 0, t.length(), "Ljava/lang/Object;"))
      vm.call(out, "setSpan", "(Ljava/lang/Object;III)V", span.what(), span.start(), span.end(), span.flags());
    return out;
  }

  static final class Movement implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    final boolean links, scrolls;
    Movement(Vm vm, Obj peer) {
      this.vm = vm;
      this.peer = peer;
      String type = Widget.platformType(vm, peer.type);
      links = type.contains("Link");
      scrolls = links || type.contains("Scrolling");
    }
    @Override public Obj peer() { return peer; }
    static Obj getInstance(Vm vm, Hosts.Owner owner) { return shared(vm, owner.type()); }
    void init() {}
    @Hosts.Sig("(Landroid/widget/TextView;Landroid/text/Spannable;)") void initialize(View v, Object text) {
      if (vm.framework == null || text == null || scrolls) return;
      vm.callStatic(GuestText.SELECTION, "setSelection", "(Landroid/text/Spannable;I)V", text, 0);
    }
    boolean onKeyDown(View v, Object text, int code, Keys e) { return scrollKey((Text) v, code); }
    boolean onKeyUp(View v, Object text, int code, Keys e) { return false; }
    boolean onKeyOther(View v, Object text, Keys e) { return false; }
    void onTakeFocus(View v, Object text, int direction) {}
    boolean onTrackballEvent(View v, Object text, Motion e) { return false; }
    boolean onGenericMotionEvent(View v, Object text, Motion e) { return false; }
    boolean canSelectArbitrarily() { return !scrolls; }
    private boolean scrollKey(Text v, int code) {
      if (!scrolls || code != 19 && code != 20) return false;
      return scroll(v, code == 19 ? -v.getLineHeight() : v.getLineHeight());
    }
    private float last;
    private static boolean scroll(Text v, int by) {
      int max = Math.max(0, v.computeVerticalScrollRange() - v.computeVerticalScrollExtent());
      int next = Math.max(0, Math.min(max, v.scrollY + by));
      if (next == v.scrollY) return false;
      v.vScrollTo(v.scrollX, next);
      return true;
    }
    boolean onTouchEvent(View view, Object text, Motion e) {
      Text v = (Text) view;
      if (links && (e.masked() == 0 || e.masked() == 1)) {
        Object link = v.linkAt(e.x(), e.y());
        if (link != null) {
          if (e.masked() == 1) vm.call(link, "onClick", "(Landroid/view/View;)V", v.peer);
          return true;
        }
      }
      if (!scrolls) return false;
      float y = e.y();
      if (e.masked() == 0) { last = y; return true; }
      if (e.masked() == 2) {
        int by = Math.round(last - y);
        if (by != 0) { scroll(v, by); last = y; }
        return true;
      }
      return false;
    }
  }

  static final class Listener implements Hosts.Attached {
    final Vm vm;
    final Obj peer;
    String accepted;
    boolean sign, decimal;
    int inputType = 1;
    private final String type;
    Listener(Vm vm, Obj peer) {
      this.vm = vm;
      this.peer = peer;
      type = Widget.platformType(vm, peer.type);
      if (type.contains("Digits")) inputType = 2;
      if (type.contains("Dialer")) inputType = 3;
      if (type.contains("/Date") || type.contains("/Time")) inputType = 4;
    }
    @Override public Obj peer() { return peer; }
    static Obj getInstance(Vm vm, Hosts.Owner owner) { return shared(vm, owner.type()); }
    @Hosts.Sig("(Ljava/util/Locale;)") static Obj getInstance(Vm vm, Hosts.Owner owner, Object locale) { return shared(vm, owner.type()); }
    @Hosts.Sig("(Ljava/lang/String;)") static Object getInstance(Vm vm, String accepted) { return digits(vm, accepted); }
    static Object getInstance(Vm vm, Hosts.Owner owner, boolean sign, boolean decimal) {
      Obj out = make(vm, owner.type());
      ((Listener) out.data).set(sign, decimal);
      return out;
    }
    static Object getInstance(Vm vm, Object locale, boolean sign, boolean decimal) {
      Obj out = make(vm, M + "DigitsKeyListener;");
      ((Listener) out.data).set(sign, decimal);
      return out;
    }
    static Obj getInstanceForFullKeyboard(Vm vm) {
      return vm.state(Full.class, v -> {
        Obj out = make(v, M + "QwertyKeyListener;");
        ((Listener) out.data).inputType = 1;
        return new Full(out);
      }).listener;
    }
    private record Full(Obj listener) {}
    static Object getInstance(Vm vm, Hosts.Owner owner, boolean auto, Obj capitalize) {
      Obj out = make(vm, owner.type());
      ((Listener) out.data).capital(capitalize, auto);
      return out;
    }
    void init() {}
    void init(Object locale) {}
    void init(boolean sign, boolean decimal) { set(sign, decimal); }
    void init(Object locale, boolean sign, boolean decimal) { set(sign, decimal); }
    void init(Obj capitalize, boolean auto) { capital(capitalize, auto); }
    private void capital(Obj c, boolean auto) {
      inputType = 1 | (auto ? 0x8000 : 0x80000) | switch (String.valueOf(c.data)) { case "SENTENCES" -> 0x4000; case "WORDS" -> 0x2000; case "CHARACTERS" -> 0x1000; default -> 0; };
    }
    private void set(boolean sign, boolean decimal) {
      this.sign = sign;
      this.decimal = decimal;
      inputType = 2 | (sign ? 0x1000 : 0) | (decimal ? 0x2000 : 0);
    }
    int getInputType() { return inputType; }
    char[] getAcceptedChars() { return allowed().toCharArray(); }
    private String allowed() {
      if (accepted != null) return accepted;
      if (type.contains("Dialer")) return "0123456789#*+-(),/N. ;";
      if (type.contains("DateTime")) return "0123456789ampM:/- ";
      if (type.contains("/Date")) return "0123456789/-.";
      if (type.contains("/Time")) return "0123456789ampM:";
      return "0123456789" + (sign ? "+-" : "") + (decimal ? "." : "");
    }
    boolean onKeyDown(View v, Object content, int code, Keys e) { return false; }
    boolean onKeyUp(View v, Object content, int code, Keys e) { return false; }
    boolean onKeyOther(View v, Object content, Keys e) { return false; }
    void clearMetaKeyState(View v, Object content, int states) {}
    boolean backspace(View v, Object content, int code, Keys e) { return false; }
    boolean forwardDelete(View v, Object content, int code, Keys e) { return false; }
    Object filter(Object source, int start, int end, Object dest, int from, int to) {
      if (type.contains("TextKey") || type.contains("Qwerty")) return null;
      String ok = vm.hasMethod(peer, "getAcceptedChars", "()[C") && !peer.type.startsWith("Landroid/") ? new String((char[]) vm.call(peer, "getAcceptedChars", "()[C")) : allowed();
      String s = source.toString(), before = dest.toString();
      StringBuilder out = new StringBuilder();
      boolean dot = decimal && (before.substring(0, from) + before.substring(to)).indexOf('.') >= 0;
      for (int i = start; i < end; i++) {
        char c = s.charAt(i);
        if (ok.indexOf(c) < 0) continue;
        if (accepted == null && inputType >> 12 != 0) {
          if ((c == '-' || c == '+') && (from + out.length() != 0)) continue;
          if (c == '.') { if (dot) continue; dot = true; }
        }
        out.append(c);
      }
      return out.length() == end - start ? null : out.toString();
    }
  }

  static final class Limit implements Hosts.Peer {
    private int max;
    Limit(Vm vm, Obj peer) {}
    void init(int max) { this.max = max; }
    int getMax() { return max; }
    Object filter(Object source, int start, int end, Object dest, int from, int to) {
      int keep = max - (dest.toString().length() - (to - from));
      if (keep <= 0) return "";
      if (keep >= end - start) return null;
      String s = source.toString();
      keep += start;
      if (Character.isHighSurrogate(s.charAt(keep - 1)) && --keep == start) return "";
      return s.substring(start, keep);
    }
  }

  static final class Upper implements Hosts.Peer {
    private final Vm vm;
    Upper(Vm vm, Obj peer) { this.vm = vm; }
    void init() {}
    void init(Object locale) {}
    Object filter(Object source, int start, int end, Object dest, int from, int to) {
      String s = source.toString().substring(start, end), up = s.toUpperCase(vm.resources.locale());
      return up.equals(s) ? null : up;
    }
  }

  // ---------------------------------------------------------------- links

  private static final Pattern WEB = Pattern.compile("(?:(?i:https?|rtsp)://[^\\s<>\"]+|(?<![\\w@.])(?:[\\w-]+\\.)+(?:com|org|net|edu|gov|io|dev|app|info|biz|[a-z]{2})(?::\\d+)?(?:/[^\\s<>\"]*)?(?![\\w@]))");
  private static final Pattern MAIL = Pattern.compile("[a-zA-Z0-9+._%-]{1,256}@[a-zA-Z0-9][a-zA-Z0-9-]{0,64}(?:\\.[a-zA-Z0-9][a-zA-Z0-9-]{0,25})+");
  private static final Pattern PHONE = Pattern.compile("(?:\\+[0-9]+[- .]*)?(?:\\([0-9]+\\)[- .]*)?[0-9][0-9- .]+[0-9]");

  private static List<Object[]> find(String s, int mask) {
    List<Object[]> out = new ArrayList<>();
    if ((mask & 2) != 0) collect(out, MAIL.matcher(s), "mailto:");
    if ((mask & 1) != 0) collect(out, WEB.matcher(s), "http://");
    if ((mask & 4) != 0) for (Matcher m = PHONE.matcher(s); m.find();) {
      String digits = m.group().replaceAll("[^0-9+]", "");
      if (digits.length() >= 7) add(out, m.start(), m.end(), "tel:" + digits);
    }
    out.sort(java.util.Comparator.comparingInt(o -> (int) o[0]));
    return out;
  }
  private static void collect(List<Object[]> out, Matcher m, String scheme) {
    while (m.find()) {
      int end = m.end();
      while (end > m.start() && ".,;:!?)'".indexOf(m.group().charAt(end - m.start() - 1)) >= 0) end--;
      String url = m.group().substring(0, end - m.start());
      add(out, m.start(), end, url.contains("://") ? url : scheme + url);
    }
  }
  private static void add(List<Object[]> out, int from, int to, String url) {
    for (Object[] o : out) if ((int) o[0] < to && from < (int) o[1]) return;
    out.add(new Object[]{from, to, url});
  }

  /** The text with its web, mail and phone links as URLSpans, or null when it has none. */
  static Object link(Vm vm, Object text, int mask) {
    var found = find(text.toString(), mask);
    if (found.isEmpty()) return null;
    Obj out = text instanceof Obj o && !o.type.equals(GuestText.SPANNED) ? o : GuestText.spannable(vm, text, GuestText.SPANNABLE);
    for (Object[] f : found) span(vm, out, f);
    return out;
  }
  private static void span(Vm vm, Obj text, Object[] f) { span(vm, text, f, null); }
  private static void span(Vm vm, Obj text, Object[] f, Object factory) {
    Object url = factory == null ? vm.construct("Landroid/text/style/URLSpan;", "(Ljava/lang/String;)V", f[2])
        : vm.call(factory, "apply", "(Ljava/lang/Object;)Ljava/lang/Object;", f[2]);
    vm.call(text, "setSpan", "(Ljava/lang/Object;III)V", url, f[0], f[1], 33);
  }

  /** Editable.Factory and Spannable.Factory, which an app may replace to choose the text object of a field. */
  static final class Editables implements Hosts.Peer {
    private final Vm vm;
    Editables(Vm vm, Obj peer) { this.vm = vm; }
    static Object getInstance(Vm vm) { return vm.construct("Landroid/text/Editable$Factory;"); }
    Obj newEditable(Object text) { return vm.construct(GuestText.BUILDER, "(" + CHARS + ")V", text); }
  }
  static final class Spannables implements Hosts.Peer {
    private final Vm vm;
    Spannables(Vm vm, Obj peer) { this.vm = vm; }
    static Object getInstance(Vm vm) { return vm.construct("Landroid/text/Spannable$Factory;"); }
    Obj newSpannable(Object text) { return vm.construct("Landroid/text/SpannableString;", "(" + CHARS + ")V", text); }
  }

  static final class Links implements Hosts.Peer {
    private Links() {}
    @Hosts.Sig("(Landroid/text/Spannable;I)") static boolean addLinks(Vm vm, Obj text, int mask) {
      var found = find(text.toString(), mask);
      if (GuestText.of(text) != null) found = find(GuestText.of(text).toString(), mask);
      for (Object[] f : found) span(vm, text, f);
      return !found.isEmpty();
    }
    @Hosts.Sig("(Landroid/widget/TextView;I)") static boolean addLinks(Vm vm, View view, int mask) {
      Text v = (Text) view;
      Object out = link(vm, v.buf, mask);
      if (out == null) return false;
      if (out != v.buf) v.setText(out);
      if (!isLinks(v.movement) && v.linksClickable) v.setMovementMethod(links(vm));
      return true;
    }
    @Hosts.Sig("(Landroid/text/Spannable;Ljava/util/regex/Pattern;Ljava/lang/String;)Z") static boolean addLinks(Vm vm, Obj text, Object pattern, String scheme) {
      return addLinks(vm, text, pattern, scheme, null, null);
    }
    private static final String SPANNED = "(Landroid/text/Spannable;Ljava/util/regex/Pattern;Ljava/lang/String;", VIEW = "(Landroid/widget/TextView;Ljava/util/regex/Pattern;Ljava/lang/String;",
        FILTERS = "Landroid/text/util/Linkify$MatchFilter;Landroid/text/util/Linkify$TransformFilter;", FACTORY = "Ljava/util/function/Function;)Z";
    @Hosts.Sig("(Landroid/text/Spannable;ILjava/util/function/Function;)Z") static boolean addLinks(Vm vm, Obj text, int mask, Object factory) {
      var found = find((GuestText.of(text) == null ? text : GuestText.of(text)).toString(), mask);
      for (Object[] f : found) span(vm, text, f, factory);
      return !found.isEmpty();
    }
    @Hosts.Sig(SPANNED + FILTERS + ")Z")
    static boolean addLinks(Vm vm, Obj text, Object pattern, String scheme, Object match, Object transform) { return addLinks(vm, text, pattern, scheme, null, match, transform, null); }
    @Hosts.Sig(SPANNED + "[Ljava/lang/String;" + FILTERS + ")Z")
    static boolean addLinks(Vm vm, Obj text, Object pattern, String scheme, Object[] schemes, Object match, Object transform) { return addLinks(vm, text, pattern, scheme, schemes, match, transform, null); }
    /** A link that starts with one of the schemes keeps it, in the scheme's own case. Any other gets the default one. */
    @Hosts.Sig(SPANNED + "[Ljava/lang/String;" + FILTERS + FACTORY)
    static boolean addLinks(Vm vm, Obj text, Object pattern, String scheme, Object[] schemes, Object match, Object transform, Object factory) {
      List<String> starts = new ArrayList<>();
      starts.add(scheme == null ? "" : scheme.toLowerCase(java.util.Locale.ROOT));
      if (schemes != null) for (Object s : schemes) starts.add(s == null ? "" : ((String) s).toLowerCase(java.util.Locale.ROOT));
      Matcher m = ((Pattern) pattern).matcher(GuestText.of(text).toString());
      boolean any = false;
      while (m.find()) {
        if (match != null && (int) vm.call(match, "acceptMatch", "(" + CHARS + "II)Z", text, m.start(), m.end()) == 0) continue;
        String url = m.group();
        if (transform != null) url = (String) vm.call(transform, "transformUrl", "(Ljava/util/regex/Matcher;Ljava/lang/String;)Ljava/lang/String;", m, url);
        String has = null;
        for (String s : starts) if (has == null && url.regionMatches(true, 0, s, 0, s.length())) has = s;
        span(vm, text, new Object[]{m.start(), m.end(), has == null ? starts.get(0) + url : has + url.substring(has.length())}, factory);
        any = true;
      }
      return any;
    }
    @Hosts.Sig(VIEW + ")V") static void addLinks(Vm vm, View view, Object pattern, String scheme) { addLinks(vm, view, pattern, scheme, null, null, null); }
    @Hosts.Sig(VIEW + FILTERS + ")V") static void addLinks(Vm vm, View view, Object pattern, String scheme, Object match, Object transform) { addLinks(vm, view, pattern, scheme, null, match, transform); }
    @Hosts.Sig(VIEW + "[Ljava/lang/String;" + FILTERS + ")V") static void addLinks(Vm vm, View view, Object pattern, String scheme, Object[] schemes, Object match, Object transform) {
      Text v = (Text) view;
      Obj text = GuestText.spannable(vm, v.buf, GuestText.SPANNABLE);
      if (!addLinks(vm, text, pattern, scheme, schemes, match, transform, null)) return;
      v.setText(text);
      if (!isLinks(v.movement) && v.linksClickable) v.setMovementMethod(links(vm));
    }
  }

  // ---------------------------------------------------------------- dates

  static final class Dates implements Hosts.Peer {
    private Dates() {}
    static boolean is24HourFormat(Vm vm, Obj context) {
      return java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT, vm.resources.locale()) instanceof java.text.SimpleDateFormat f
          && f.toPattern().matches(".*[Hk].*");
    }
    private static Object format(int style, Vm vm) { return java.text.DateFormat.getDateInstance(style, vm.resources.locale()); }
    static Object getDateFormat(Vm vm, Obj context) { return format(java.text.DateFormat.SHORT, vm); }
    static Object getMediumDateFormat(Vm vm, Obj context) { return format(java.text.DateFormat.MEDIUM, vm); }
    static Object getLongDateFormat(Vm vm, Obj context) { return format(java.text.DateFormat.LONG, vm); }
    static Object getTimeFormat(Vm vm, Obj context) { return java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT, vm.resources.locale()); }
    static char[] getDateFormatOrder(Vm vm, Obj context) {
      String p = ((java.text.SimpleDateFormat) format(java.text.DateFormat.SHORT, vm)).toPattern(), out = "";
      for (char c : p.toCharArray()) { char k = c == 'L' ? 'M' : c; if ("dMy".indexOf(k) >= 0 && out.indexOf(k) < 0) out += k; }
      return out.toCharArray();
    }
    static String getBestDateTimePattern(Vm vm, Object locale, String skeleton) { return pattern((java.util.Locale) locale, skeleton); }
    @Hosts.Sig("(Ljava/lang/CharSequence;J)") static Object format(Vm vm, Object pattern, long when) {
      String p = pattern.toString().replace("A", "a").replace("kk", "HH").replaceAll("a+", "a");
      return new PhoneDate(p, vm.resources.locale()).format(new java.util.Date(when));
    }
    @Hosts.Sig("(Ljava/lang/CharSequence;Ljava/util/Date;)") static Object format(Vm vm, Object pattern, Object date) { return format(vm, pattern, ((java.util.Date) date).getTime()); }
    @Hosts.Sig("(Ljava/lang/CharSequence;Ljava/util/Calendar;)") static Object format(Vm vm, Object pattern, java.util.Calendar c) { return format(vm, pattern, c.getTimeInMillis()); }
  }

  /** A locale's pattern for the fields of a skeleton: the locale's own order and separators, with only the wanted fields. */
  static String pattern(java.util.Locale locale, String skeleton) {
    String date = "", time = "";
    StringBuilder run = new StringBuilder();
    for (int i = 0; i < skeleton.length();) {
      int j = i;
      while (j < skeleton.length() && skeleton.charAt(j) == skeleton.charAt(i)) j++;
      String field = skeleton.substring(i, j);
      if ("hHjJkKmsaS".indexOf(field.charAt(0)) >= 0) time += field; else date += field;
      i = j;
    }
    if (!date.isEmpty()) {
      boolean words = date.contains("MMM") || date.contains("LLL");
      var full = (java.text.SimpleDateFormat) java.text.DateFormat.getDateInstance(words ? java.text.DateFormat.LONG : java.text.DateFormat.SHORT, locale);
      String base = full.toPattern();
      List<String> parts = new ArrayList<>();
      Matcher m = Pattern.compile("'[^']*'|[a-zA-Z]+|[^a-zA-Z']+").matcher(base);
      while (m.find()) parts.add(m.group());
      String last = null;
      boolean gone = false;
      for (int i = 0; i < parts.size(); i++) {
        String part = parts.get(i);
        char c = part.charAt(0) == 'L' ? 'M' : part.charAt(0);
        if (!Character.isLetter(c)) { if (!gone || last == null || last.isEmpty()) last = last == null ? part : last + part; continue; }
        String want = "";
        for (char k : date.toCharArray()) if ((k == 'L' ? 'M' : k) == c) want += c;
        if (want.isEmpty()) { gone = true; continue; } // and what follows it: "MMMM d, y" without the day is "MMMM y"
        gone = false;
        if (run.length() > 0) run.append(last == null ? words ? " " : "/" : last);
        run.append(want.equals("y") ? "y" : want);
        last = "";
      }
      if (gone && !words && last != null && last.trim().equals(".")) run.append('.'); // German "29.2."
      String day = "";
      for (char k : date.toCharArray()) if (k == 'E' || k == 'c') day += 'E';
      if (day.length() < 3 && !day.isEmpty()) day = "EEE";
      if (!day.isEmpty()) run.insert(0, day + (run.length() > 0 ? ", " : ""));
    }
    if (!time.isEmpty()) {
      boolean h24 = time.matches(".*[HkK].*") || time.matches(".*[jJ].*")
          && ((java.text.SimpleDateFormat) java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT, locale)).toPattern().matches(".*[Hk].*");
      List<String> units = new ArrayList<>();
      if (time.matches(".*[hHjJkK].*")) units.add(h24 ? "HH" : "h");
      if (time.contains("m")) units.add("mm");
      if (time.contains("s")) units.add("ss");
      if (run.length() > 0) run.append(", ");
      run.append(String.join(":", units));
      if (!h24 && time.matches(".*[hjJ].*")) run.append(" a");
    }
    return run.toString();
  }
}
