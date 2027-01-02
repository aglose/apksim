package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.text.Bidi;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;

/**
 * Layout, StaticLayout, BoringLayout and DynamicLayout: line breaking, spans, ellipsis, alignment and direction.
 * Text runs are drawn through the Canvas methods, since an app may pass a Canvas subclass of its own.
 */
final class TextLayouts {
  static final String LAYOUT = "Landroid/text/Layout;";
  static final String STATIC = "Landroid/text/StaticLayout;";
  static final String BORING = "Landroid/text/BoringLayout;";
  static final String DYNAMIC = "Landroid/text/DynamicLayout;";
  static final String BUILDER = "Landroid/text/StaticLayout$Builder;";
  static final String BORING_METRICS = "Landroid/text/BoringLayout$Metrics;";
  static final String PAINT = "Landroid/text/TextPaint;";
  static final String DIRECTIONS = "Landroid/text/TextDirectionHeuristics;";
  static final String DIRECTION = "Landroid/text/TextDirectionHeuristic;";
  static final String BREAKS = "Landroid/graphics/text/LineBreakConfig;";
  static final String BREAKS_BUILDER = "Landroid/graphics/text/LineBreakConfig$Builder;";
  private static final String SEQUENCE = "Ljava/lang/CharSequence;", ALIGN = "Landroid/text/Layout$Alignment;";
  private static final String CUT = "Landroid/text/TextUtils$TruncateAt;";
  private static final String PARAGRAPH = "Landroid/text/style/ParagraphStyle;";
  private static final String HEIGHT = "Landroid/text/style/LineHeightSpan;";
  private static final String LINE = "Landroid/text/style/LineBackgroundSpan;";
  private static final String MARGIN = "Landroid/text/style/LeadingMarginSpan;";
  private static final String METRICS_INT = "Landroid/graphics/Paint$FontMetricsInt;";

  static boolean handles(String owner, Obj self) {
    if (owner.equals(LAYOUT) && self != null && self.data instanceof View) return false;
    return owner.equals(LAYOUT) || owner.equals(STATIC) || owner.equals(BORING) || owner.equals(DYNAMIC) || owner.equals(BUILDER)
        || owner.equals(DIRECTION) || owner.equals(DIRECTIONS) || owner.equals(BREAKS) || owner.equals(BREAKS_BUILDER);
  }

  /** What a layout is made from. StaticLayout.Builder fills one in. */
  static final class Spec {
    Object source;
    String text;
    Obj paint;
    int from, to, width, ellipsizedWidth = -1, maxLines = Integer.MAX_VALUE;
    String align = "ALIGN_NORMAL", cut, direction = "FIRSTSTRONG_LTR";
    Obj alignment;
    float multiply = 1, add;
    boolean pad = true, fallback, single;
    int[] indents, rightIndents;
    int justify, strategy; // Layout.JUSTIFICATION_MODE_* and BREAK_STRATEGY_*
    boolean divide; // whether words may be hyphenated

    void text(Object source, int from, int to) {
      this.source = source;
      this.from = from;
      this.to = to;
      text = source.toString();
    }
  }

  private record Line(int start, int end, int top, int baseline, int bottom, int descent, float full, float trimmed,
                      int cutStart, int cutCount, float cutWidth, boolean rtl, int margin, int indent, int rightIndent, String align,
                      float hyphen, float stretch, int spaces) {
    /** The width without the spaces at the end, with justified spaces. */
    float extent() { return trimmed + stretch * spaces; }
  }
  private record Run(int start, int end, boolean rtl) {}
  /** Work state of one stretch of text with the same measuring spans. */
  private record Piece(int start, int end, int[] metrics) {}

  private final Vm vm;
  final Spec spec;
  private final List<Line> lines = new ArrayList<>();
  private float[] advances;
  private Bidi bidi;
  private int topPadding, bottomPadding;

  private TextLayouts(Vm vm, Spec spec) {
    this.vm = vm;
    this.spec = spec;
    if (spec.ellipsizedWidth < 0) spec.ellipsizedWidth = spec.width;
    build();
  }

  static Obj paint(Obj source) {
    Obj copy = new Obj(PAINT);
    copy.data = new Ink((Ink) source.data);
    copyFields(source, copy);
    return copy;
  }

  /** The public fields of a TextPaint. */
  static void copyFields(Obj source, Obj target) {
    if (source.fields == null && target.fields == null) return;
    for (String key : new String[]{"baselineShift", "bgColor", "linkColor", "density", "drawableState"}) {
      Object value = source.fields == null ? null : source.fields.get(key);
      if (value != null) SpanTypes.put(target, key, value);
      else if (target.fields != null) target.fields.remove(key);
    }
  }

  static int[] metricsInt(Ink ink) {
    float[] m = Typefaces.metrics(ink);
    return new int[]{Math.round(m[0]), Math.round(m[1]), (int) Math.floor(m[2]), (int) Math.ceil(m[3]), Math.round(m[4])};
  }

  /** The metrics with those of the fonts that stand in for characters the paint's own font lacks. */
  static int[] metricsInt(Ink ink, String text, int start, int end) {
    int[] m = metricsInt(ink);
    float[] more = Shaping.fallbackMetrics(text, start, end, ink);
    if (more != null) {
      m[0] = Math.min(m[0], Math.round(more[0]));
      m[1] = Math.max(m[1], Math.round(more[1]));
      m[2] = Math.min(m[2], (int) Math.floor(more[0]));
      m[3] = Math.max(m[3], (int) Math.ceil(more[1]));
    }
    return m;
  }

  private static int field(Obj o, String key) { return o.fields == null ? 0 : (int) o.fields.getOrDefault(key, 0); }

  private static Obj metricsObject(int[] m) {
    Obj o = new Obj(METRICS_INT);
    fill(o, m);
    return o;
  }

  static void fill(Obj o, int[] m) {
    if (o.fields == null) o.fields = new HashMap<>();
    String[] keys = {"ascent", "descent", "top", "bottom", "leading"};
    for (int i = 0; i < keys.length; i++) o.fields.put(keys[i], m[i]);
  }

  private static int[] read(Obj o) {
    return new int[]{field(o, "ascent"), field(o, "descent"), field(o, "top"), field(o, "bottom"), field(o, "leading")};
  }

  // ---- Measuring ----

  /** Measures [start, end) into widths (indexed from base) and lists the pieces with their font metrics. */
  private static void measure(Vm vm, Object source, String text, Obj paint, int start, int end, boolean rtl, boolean fallback,
                              float[] widths, int base, List<Piece> pieces) {
    GuestText spanned = GuestText.of(source);
    for (int at = start; at < end || at == start; ) {
      int next = spanned == null ? end : spanned.next(vm, at, end, SpanTypes.METRICS);
      Obj work = paint(paint);
      Object replacement = null;
      if (spanned != null) for (var span : spanned.spans(vm, at, next, SpanTypes.METRICS)) {
        if (vm.isInstance(span.what(), SpanTypes.REPLACEMENT)) replacement = span.what();
        else vm.call(span.what(), "updateMeasureState", "(Landroid/text/TextPaint;)V", work);
      }
      Ink ink = (Ink) work.data;
      int[] metrics = fallback ? metricsInt(ink, text, at, next) : metricsInt(ink);
      if (replacement != null && at < next) {
        Obj out = metricsObject(metrics);
        widths[at - base] = (int) vm.call(replacement, "getSize",
            "(Landroid/graphics/Paint;Ljava/lang/CharSequence;IILandroid/graphics/Paint$FontMetricsInt;)I", work, source, at, next, out);
        metrics = read(out);
      } else {
        float[] part = Shaping.spread(text, at, Shaping.advances(text, at, next, ink, rtl, 0));
        for (int i = 0; i < part.length; i++) {
          char ch = text.charAt(at + i);
          widths[at + i - base] = ch == '\n' ? 0 : ch == '\t' ? 40 : part[i];
        }
        int shift = field(work, "baselineShift");
        if (shift != 0) for (int i = 0; i < 4; i++) metrics[i] += shift;
      }
      pieces.add(new Piece(at, next, metrics));
      if (next == at) break;
      at = next;
    }
  }

  static float desiredWidth(Vm vm, Object source, int from, int to, Obj paint) {
    String text = source.toString();
    float[] widths = new float[to - from];
    measure(vm, source, text, paint, from, to, false, false, widths, from, new ArrayList<>());
    float max = 0, line = 0;
    for (int i = from; i < to; i++) {
      if (text.charAt(i) == '\n') line = 0;
      else max = Math.max(max, line += widths[i - from]);
    }
    return max;
  }

  /** The width at each char of a whole text with its spans. */
  static float[] widths(Vm vm, Object source, Obj paint) {
    String text = source.toString();
    float[] widths = new float[text.length()];
    if (widths.length > 0) measure(vm, source, text, paint, 0, widths.length, false, false, widths, 0, new ArrayList<>());
    return widths;
  }

  private static boolean strongRtl(String text, int start, int end, String rule) {
    if (rule.equals("RTL")) return true;
    if (rule.equals("LTR")) return false;
    if (rule.equals("LOCALE")) return !java.awt.ComponentOrientation.getOrientation(Locale.getDefault()).isLeftToRight();
    boolean any = rule.equals("ANYRTL_LTR");
    for (int i = start; i < end; ) {
      int cp = text.codePointAt(i);
      byte d = Character.getDirectionality(cp);
      if (d == Character.DIRECTIONALITY_RIGHT_TO_LEFT || d == Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC) return true;
      if (d == Character.DIRECTIONALITY_LEFT_TO_RIGHT && !any) return false;
      i += Character.charCount(cp);
    }
    return rule.equals("FIRSTSTRONG_RTL");
  }

  private int indent(int[] table, int line) {
    return table == null || table.length == 0 ? 0 : table[Math.min(line, table.length - 1)];
  }

  private void build() {
    String text = spec.text;
    int from = spec.from, to = spec.to;
    advances = new float[to - from];
    if (spec.cut != null && spec.maxLines == Integer.MAX_VALUE && spec.single) spec.maxLines = 1;
    int top = 0;
    int start = from;
    do {
      int end = spec.single ? -1 : text.indexOf('\n', start);
      end = end < 0 || end >= to ? to : end + 1;
      top = paragraph(start, end, top);
      start = end;
    } while (start < to && lines.size() < spec.maxLines);
    if (to > from && text.charAt(to - 1) == '\n' && !spec.single && lines.size() < spec.maxLines && start == to) paragraph(to, to, top);
  }

  private int paragraph(int start, int end, int top) {
    String text = spec.text;
    int from = spec.from;
    boolean rtl = strongRtl(text, start, end, spec.direction);
    List<Piece> pieces = new ArrayList<>();
    measure(vm, spec.source, text, spec.paint, start, end, rtl, spec.fallback, advances, from, pieces);
    char[] chars = text.substring(start, end).toCharArray();
    if (rtl || Bidi.requiresBidi(chars, 0, chars.length)) {
      if (bidi == null) bidi = new Bidi(text.substring(from, spec.to), rtl ? Bidi.DIRECTION_RIGHT_TO_LEFT : Bidi.DIRECTION_LEFT_TO_RIGHT);
      // Shaping depends on the direction, so measure the right-to-left stretches as such.
      Bidi own = new Bidi(chars, 0, null, 0, chars.length, rtl ? Bidi.DIRECTION_RIGHT_TO_LEFT : Bidi.DIRECTION_LEFT_TO_RIGHT);
      if (!rtl) for (int i = 0; i < own.getRunCount(); i++) if ((own.getRunLevel(i) & 1) == 1)
        measure(vm, spec.source, text, spec.paint, start + own.getRunStart(i), start + own.getRunLimit(i), true, false, advances, from, new ArrayList<>());
    }

    GuestText spanned = GuestText.of(spec.source);
    List<GuestText.Span> paragraphSpans = spanned == null ? List.of() : spanned.spans(vm, start, end, PARAGRAPH);
    List<GuestText.Span> heights = new ArrayList<>();
    String align = spec.align;
    boolean aligned = false;
    int firstMargin = 0, restMargin = 0;
    for (var span : paragraphSpans) {
      if (vm.isInstance(span.what(), HEIGHT)) heights.add(span);
      if (vm.isInstance(span.what(), MARGIN)) {
        // The first-line margin applies to the paragraph's first line only when the span starts there.
        firstMargin += (int) vm.call(span.what(), "getLeadingMargin", "(Z)I", 1);
        restMargin += (int) vm.call(span.what(), "getLeadingMargin", "(Z)I", 0);
      }
      if (vm.isInstance(span.what(), "Landroid/text/style/AlignmentSpan;"))
        aligned = true;
    }
    int[] tabs = text.indexOf('\t', start) >= 0 && text.indexOf('\t', start) < end ? tabs(paragraphSpans) : null;
    int[] spanTops = new int[heights.size()];
    for (int i = 0; i < spanTops.length; i++) {
      int begin = heights.get(i).start();
      spanTops[i] = top;
      if (begin < start) for (Line line : lines) if (begin >= line.start && begin < line.end) spanTops[i] = line.top;
    }

    int content = end > start && text.charAt(end - 1) == '\n' && !spec.single ? end - 1 : end;
    boolean[] may = spec.single ? null : LineBreaks.places(text.substring(start, content), spec.divide);
    int before = lines.size(), firsts = firstMargin, rests = restMargin;
    int[] ends = spec.strategy == 0 || spec.single || tabs != null || content == start ? null
        : LineBreaks.weigh(text, start, content, may, advances, from, line -> room(before + line, line == 0 ? firsts : rests), spec.strategy == 2,
            ((Ink) spec.paint.data).textSize * ((Ink) spec.paint.data).scaleX);
    int at = start;
    boolean first = true;
    do {
      int index = lines.size();
      int margin = first ? firstMargin : restMargin;
      int indent = indent(spec.indents, index), rightIndent = indent(spec.rightIndents, index);
      float room = spec.single ? Float.MAX_VALUE : room(index, margin), hyphen = 0;
      boolean last = index + 1 >= spec.maxLines;
      int stop = content;
      if (ends != null) stop = ends[index - before];
      else if (!spec.single) {
        float sum = 0;
        int good = at;
        for (int i = at; i < content; i++) {
          if (tabs != null && text.charAt(i) == '\t') advances[i - from] = tab(tabs, sum) - sum;
          if (i > at && may[i - start] && (text.charAt(i - 1) != '\u00ad' || sum + hyphen() <= room + .001f)) good = i;
          float width = advances[i - from];
          if (sum + width > room + .001f && i > at && !LineBreaks.hangs(text.charAt(i))) {
            stop = good;
            int link = LineBreaks.link(text, stop);
            if (link > at) stop = link; // an address starts a line rather than break
            if (stop <= at) {
              // One word is wider than the line, so break it between the characters a reader sees.
              stop = i;
              while (stop > at + 1 && advances[stop - from] == 0) stop--;
            }
            break;
          }
          sum += width;
        }
      }
      if (stop < content && text.charAt(stop - 1) == '\u00ad') hyphen = hyphen();
      int cutStart = 0, cutCount = 0;
      float cutWidth = 0;
      if (last && spec.cut != null) {
        if (stop < content || spec.single) stop = content;
        float total = 0;
        for (int i = at; i < stop; i++) total += advances[i - from];
        hyphen = 0;
        float trimmed = total;
        for (int i = stop - 1; i >= at && text.charAt(i) == ' '; i--) trimmed -= advances[i - from];
        float available = spec.ellipsizedWidth - margin - indent - rightIndent;
        // Text of later paragraphs is hidden too, and the ellipsis stands for it.
        boolean more = content < end && end < spec.to || content == end && end < spec.to;
        if (trimmed > available + .001f || more) {
          int[] range = ellipsis(at, stop, available, total);
          cutStart = range[0] - at;
          cutCount = range[1] - range[0];
          cutWidth = Shaping.width("\u2026", 0, 1, (Ink) spec.paint.data);
          if (pieces.size() == 1) { // shaped together with the letters beside it
            String shown = text.substring(at, range[0]) + "\u2026" + text.substring(range[1], stop);
            cutWidth = Shaping.width(shown, 0, shown.length(), (Ink) spec.paint.data);
            for (int i = at; i < stop; i++) if (i < range[0] || i >= range[1]) cutWidth -= advances[i - from];
          }
        }
      }
      int limit = stop == content ? end : stop;
      top = line(at, limit, stop, top, pieces, heights, spanTops,
          limit == end && end == spec.to && (spec.single || content == end) || last, stop < content, room, rtl, margin, indent, rightIndent, aligned ? align(paragraphSpans, at, limit) : align, cutStart, cutCount, cutWidth, hyphen);
      at = limit;
      first = false;
    } while (at < end && lines.size() < spec.maxLines);
    return top;
  }

  private float room(int line, int margin) { return Math.max(0, spec.width - margin - indent(spec.indents, line) - indent(spec.rightIndents, line)); }
  private float hyphen() {
    Ink ink = (Ink) spec.paint.data;
    return Shaping.width(PaintText.hyphen(ink), 0, 1, ink);
  }

  /** The last alignment span over any of a line's text decides. */
  private String align(List<GuestText.Span> spans, int start, int end) {
    String align = spec.align;
    for (var s : spans) if (s.start() < end && s.end() > start && vm.isInstance(s.what(), "Landroid/text/style/AlignmentSpan;"))
      align = (String) data(vm.call(s.what(), "getAlignment", "()Landroid/text/Layout$Alignment;"));
    return align;
  }
  private int[] tabs(List<GuestText.Span> spans) {
    return spans.stream().filter(s -> vm.isInstance(s.what(), "Landroid/text/style/TabStopSpan;"))
        .mapToInt(s -> (int) vm.call(s.what(), "getTabStop", "()I")).sorted().toArray();
  }
  /** The next tab stop after a position: the paragraph's own first, then every 20 pixels. */
  private static float tab(int[] stops, float at) {
    for (int stop : stops) if (stop > at) return stop;
    return ((int) ((at + 20) / 20)) * 20;
  }

  private int[] ellipsis(int start, int end, float available, float total) {
    float room = available - Shaping.width("\u2026", 0, 1, (Ink) spec.paint.data);
    int from = spec.from;
    if (spec.cut.equals("START")) {
      float sum = 0;
      int i = end;
      while (i > start && sum + advances[i - 1 - from] <= room) sum += advances[--i - from];
      return new int[]{start, i};
    }
    if (spec.cut.equals("MIDDLE")) {
      float left = 0, right = 0;
      int l = start, r = end;
      while (r > l && right + advances[r - 1 - from] <= room / 2) right += advances[--r - from];
      while (l < r && left + right + advances[l - from] <= room) left += advances[l++ - from];
      return new int[]{l, r};
    }
    float sum = 0;
    int i = start;
    while (i < end && sum + advances[i - from] <= room) sum += advances[i++ - from];
    return new int[]{i, end};
  }

  private int line(int start, int end, int stop, int top, List<Piece> pieces, List<GuestText.Span> heights, int[] spanTops,
                   boolean last, boolean wrapped, float room, boolean rtl, int margin, int indent, int rightIndent, String align, int cutStart, int cutCount,
                   float cutWidth, float hyphen) {
    int[] m = null;
    for (Piece piece : pieces) {
      if (piece.end <= start && !(piece.start == piece.end && piece.start == start) || piece.start >= Math.max(stop, start + 1)) continue;
      if (m == null) m = piece.metrics.clone();
      else {
        m[0] = Math.min(m[0], piece.metrics[0]);
        m[1] = Math.max(m[1], piece.metrics[1]);
        m[2] = Math.min(m[2], piece.metrics[2]);
        m[3] = Math.max(m[3], piece.metrics[3]);
      }
    }
    if (m == null) m = metricsInt((Ink) spec.paint.data);
    if (!heights.isEmpty()) {
      Obj out = metricsObject(m);
      for (int i = 0; i < heights.size(); i++) {
        Object span = heights.get(i).what();
        if (vm.isInstance(span, "Landroid/text/style/LineHeightSpan$WithDensity;"))
          vm.call(span, "chooseHeight", "(Ljava/lang/CharSequence;IIIILandroid/graphics/Paint$FontMetricsInt;Landroid/text/TextPaint;)V",
              spec.source, start, end, spanTops[i], top, out, spec.paint);
        else vm.call(span, "chooseHeight", "(Ljava/lang/CharSequence;IIIILandroid/graphics/Paint$FontMetricsInt;)V",
            spec.source, start, end, spanTops[i], top, out);
      }
      m = read(out);
    }
    int above = m[0], below = m[1];
    if (lines.isEmpty()) {
      topPadding = m[2] - above;
      if (spec.pad) above = m[2];
    }
    if (last) {
      bottomPadding = m[3] - below;
      if (spec.pad) below = m[3];
    }
    int extra = 0;
    if (!last && (spec.multiply != 1 || spec.add != 0)) {
      double more = (below - above) * (spec.multiply - 1) + spec.add;
      extra = more >= 0 ? (int) (more + .5) : -(int) (-more + .5);
    }
    float full = 0, trimmed = 0;
    for (int i = start; i < end; i++) {
      if (cutCount > 0 && i - start >= cutStart && i - start < cutStart + cutCount) {
        if (i - start == cutStart) full += cutWidth;
        trimmed = full;
        continue;
      }
      full += advances[i - spec.from];
      if (!LineBreaks.hangs(spec.text.charAt(i))) trimmed = full;
    }
    if (last) trimmed = full; // the last line keeps its spaces
    full += hyphen;
    trimmed += hyphen;
    if (end > start && spec.text.charAt(end - 1) == '\n' && !spec.single) full += Math.round(((Ink) spec.paint.data).textSize / 3); // a phone counts the line break as a character
    // Letter spacing is left out at both edges of a line.
    Ink ink = (Ink) spec.paint.data;
    float spacing = trimmed > 0 ? ink.letterSpacing * ink.textSize * ink.scaleX : 0;
    full -= spacing;
    trimmed -= spacing;
    int spaces = 0;
    if (spec.justify != 0 && wrapped && !last) {
      int until = stop;
      while (until > start && LineBreaks.hangs(spec.text.charAt(until - 1))) until--;
      for (int i = start; i < until; i++) if (spec.text.charAt(i) == ' ') spaces++;
    }
    int height = below - above + extra;
    capped.add(top + (spec.pad ? m[3] : m[1]) - above);
    lines.add(new Line(start, end, top, top - above, top + height, below + extra, full, trimmed,
        cutStart, cutCount, cutWidth, rtl, margin, indent, rightIndent, align, hyphen, spaces == 0 ? 0 : Math.max(0, room - trimmed) / spaces, spaces));
    return top + height;
  }

  // ---- Geometry ----

  private Line at(int index) {
    if (index < 0 || index >= lines.size()) throw new Vm.Thrown(new ArrayIndexOutOfBoundsException(index));
    return lines.get(index);
  }

  int height() { return lines.get(lines.size() - 1).bottom; }
  /** The height of the first lines alone, the last of them with the padding a last line has. */
  int height(int count) { return count >= lines.size() ? height() : count <= 0 ? 0 : capped.get(count - 1); }
  private final List<Integer> capped = new ArrayList<>();

  /** The side a line is set to: -1 left, 0 middle, 1 right. */
  int side(int line) { return side(at(line)); }
  private static int side(Line line) {
    return switch (line.align) {
      case "ALIGN_CENTER" -> 0;
      case "ALIGN_LEFT" -> -1;
      case "ALIGN_RIGHT" -> 1;
      case "ALIGN_OPPOSITE" -> line.rtl ? -1 : 1;
      default -> line.rtl ? 1 : -1;
    };
  }

  /** What getLineLeft answers. It differs from where the text is drawn by the margin, as on a phone. */
  private float left(Line line) {
    int side = side(line);
    float width = line.extent() + leading(line);
    return side < 0 ? 0 : side > 0 ? spec.width - width : (float) Math.floor(margin(line, true) + (spec.width - width) / 2);
  }
  private float right(Line line) {
    int side = side(line);
    float width = line.extent() + leading(line);
    return side < 0 ? width : side > 0 ? spec.width : (float) Math.ceil(margin(line, false) - (spec.width - width) / 2);
  }
  /** The left or right edge of a line's paragraph. */
  private int margin(Line line, boolean left) { return left ? line.rtl ? 0 : leading(line) : spec.width - (line.rtl ? leading(line) : 0); }

  /**
   * The margin of a line as the layout answers it: of the spans over its start only, where line breaking counts every
   * one of the paragraph.
   */
  private int leading(Line line) {
    if (line.margin == 0) return 0;
    GuestText spanned = GuestText.of(spec.source);
    if (spanned == null) return 0;
    boolean first = line.start == 0 || spec.text.charAt(line.start - 1) == '\n';
    int sum = 0;
    for (var span : spanned.spans(vm, line.start, line.start, MARGIN))
      if (span.start() <= line.start && (span.end() > line.start || span.end() == span.start())) sum += (int) vm.call(span.what(), "getLeadingMargin", "(Z)I", first ? 1 : 0);
    return sum;
  }

  /** Where a line's text starts: its left end, or its right end when it is right to left. */
  private float origin(Line line) {
    int left = margin(line, true), right = margin(line, false), side = side(line), width = (int) line.extent();
    if (side == 0) {
      return (left + right - ((line.rtl ? -width : width) & ~1) >> 1) + (line.indent - line.rightIndent >> 1);
    }
    if (line.rtl) return side > 0 ? right - line.rightIndent : left + width + line.indent;
    return side < 0 ? left + line.indent : right - width - line.rightIndent;
  }
  /** Where the leftmost run is drawn. With right-to-left text the spaces at the end hang out on the left. */
  private float begin(Line line) { return line.rtl ? origin(line) - width(line, line.start, line.end) - line.hyphen - line.stretch * line.spaces : origin(line); }

  private List<Run> runs(Line line) {
    int end = line.end;
    while (end > line.start && spec.text.charAt(end - 1) == '\n') end--;
    if (bidi == null) return List.of(new Run(line.start, end, false));
    if (line.start >= end) return List.of(new Run(line.start, end, line.rtl));
    char[] chars = spec.text.substring(line.start, end).toCharArray();
    Bidi own = new Bidi(chars, 0, null, 0, chars.length, line.rtl ? Bidi.DIRECTION_RIGHT_TO_LEFT : Bidi.DIRECTION_LEFT_TO_RIGHT);
    int count = own.getRunCount();
    byte[] levels = new byte[count];
    Run[] result = new Run[count];
    for (int i = 0; i < count; i++) {
      levels[i] = (byte) own.getRunLevel(i);
      result[i] = new Run(line.start + own.getRunStart(i), line.start + own.getRunLimit(i), (levels[i] & 1) == 1);
    }
    Bidi.reorderVisually(levels, 0, result, 0, count);
    return List.of(result);
  }

  private float width(Line line, int start, int end) {
    float sum = 0;
    int cut = line.start + line.cutStart, cutEnd = cut + line.cutCount;
    for (int i = start; i < end; i++) {
      if (line.cutCount > 0 && i >= cut && i < cutEnd) { if (i == cut) sum += line.cutWidth; }
      else sum += advances[i - spec.from];
    }
    return sum;
  }

  private float horizontal(Line line, int offset, boolean secondary) {
    offset = Math.max(line.start, Math.min(offset, line.end));
    float x = line.rtl ? origin(line) - width(line, line.start, line.end) : origin(line);
    List<Run> runs = runs(line);
    Run chosen = null;
    float begin = x, found = x;
    for (Run run : runs) {
      boolean inside = offset >= run.start && offset < run.end;
      boolean touches = offset == run.end && (offset == line.end || offset >= runs.stream().mapToInt(Run::end).max().orElse(0));
      if (inside || touches && chosen == null || secondary && offset == run.end) { chosen = run; found = begin; }
      begin += width(line, run.start, run.end);
    }
    if (chosen == null) return line.rtl ? x : begin;
    return found + (chosen.rtl ? width(line, Math.min(offset, chosen.end), chosen.end) : width(line, chosen.start, Math.min(offset, chosen.end)));
  }

  private int lineFor(int offset) {
    int low = 0, high = lines.size() - 1;
    while (low < high) {
      int mid = (low + high + 1) >>> 1;
      if (lines.get(mid).start <= offset) low = mid;
      else high = mid - 1;
    }
    return low;
  }

  private int lineAt(int y) {
    for (int i = 0; i < lines.size(); i++) if (y < lines.get(i).bottom) return i;
    return lines.size() - 1;
  }

  private int offsetAt(int index, float x) {
    Line line = at(index);
    int end = index == lines.size() - 1 ? line.end : line.end - 1; // The caret after a wrapped line belongs to the next one.
    if (end > line.start && spec.text.charAt(end - 1) == '\n') end--;
    if (index < lines.size() - 1 && line.end > line.start && spec.text.charAt(line.end - 1) == '\n') end = line.end - 1;
    int best = line.start;
    float distance = Float.MAX_VALUE;
    for (int i = line.start; i <= end; i++) {
      if (i > line.start && i < spec.to && i < line.end && advances[i - spec.from] == 0 && !Character.isWhitespace(spec.text.charAt(i))) continue;
      float d = Math.abs(horizontal(line, i, false) - x);
      if (d < distance) { distance = d; best = i; }
    }
    return best;
  }

  // ---- Drawing ----

  void draw(Obj canvas) {
    GuestText spanned = GuestText.of(spec.source);
    if (spanned != null && !spanned.spans(vm, spec.from, spec.to, LINE).isEmpty()) for (int index = 0; index < lines.size(); index++) {
      Line line = lines.get(index);
      for (var span : spanned.spans(vm, line.start, line.end, LINE))
        vm.call(span.what(), "drawBackground", "(Landroid/graphics/Canvas;Landroid/graphics/Paint;IIIIILjava/lang/CharSequence;III)V", canvas, spec.paint,
            0, spec.width, line.top, line.baseline, line.bottom, spec.source, line.start, line.end, index);
    }
    for (int index = 0; index < lines.size(); index++) {
      Line line = lines.get(index);
      if (spanned != null) for (var span : spanned.spans(vm, line.start, line.end, MARGIN)) {
        boolean first = line.start == 0 || spec.text.charAt(line.start - 1) == '\n';
        vm.call(span.what(), "drawLeadingMargin", "(Landroid/graphics/Canvas;Landroid/graphics/Paint;IIIIILjava/lang/CharSequence;IIZLandroid/text/Layout;)V",
            canvas, spec.paint, line.rtl ? spec.width : 0, line.rtl ? -1 : 1, line.top, line.baseline, line.bottom, spec.source, line.start, line.end, first ? 1 : 0, null);
      }
      float x = begin(line);
      // The paint's letter spacing is halved around each letter, and nothing of it is left at the edges of the line.
      Ink plain = (Ink) spec.paint.data;
      float half = plain.letterSpacing * plain.textSize * plain.scaleX / 2;
      int visible = line.end;
      while (visible > line.start && LineBreaks.hangs(spec.text.charAt(visible - 1))) visible--;
      int cut = line.start + line.cutStart, cutEnd = cut + line.cutCount;
      for (Run run : runs(line)) {
        float from = x;
        if (run.rtl) x += width(line, run.start, run.end) + stretched(line, run, visible);
        for (int at = run.start; at < run.end; ) {
          int next = run.end;
          boolean hidden = line.cutCount > 0 && at >= cut && at < cutEnd;
          if (line.cutCount > 0) next = at < cut ? Math.min(next, cut) : at < cutEnd ? Math.min(next, cutEnd) : next;
          if (spanned != null && !hidden) next = spanned.next(vm, at, next, SpanTypes.CHARACTER);
          if (!hidden) {
            int tab = spec.text.indexOf('\t', at);
            if (tab >= 0 && tab < next) next = tab == at ? at + 1 : tab;
          }
          float width = width(line, at, next);
          if (line.stretch != 0 && !hidden) for (int i = at; i < Math.min(next, visible); i++) if (spec.text.charAt(i) == ' ') width += line.stretch;
          int edges = half == 0 ? 0 : (at == line.start ? run.rtl ? Shaping.RIGHT : Shaping.LEFT : 0) | (next >= visible && at < visible ? run.rtl ? Shaping.LEFT : Shaping.RIGHT : 0);
          width -= half * Integer.bitCount(edges);
          if (run.rtl) x -= width;
          if (!hidden) piece(canvas, spanned, line, at, next, x, width, run.rtl, edges, line.hyphen != 0 && next == line.end);
          else if (at == cut) {
            Obj paint = styled(spanned, Math.max(line.start, cut - 1), cut);
            vm.call(canvas, "drawTextRun", "(Ljava/lang/CharSequence;IIIIFFZLandroid/graphics/Paint;)V", "\u2026", 0, 1, 0, 1,
                Float.floatToIntBits(x), Float.floatToIntBits(line.baseline), 0, paint);
          }
          if (!run.rtl) x += width;
          at = next;
        }
        if (run.rtl) x = from + width(line, run.start, run.end) + stretched(line, run, visible);
      }
    }
  }

  private float stretched(Line line, Run run, int visible) {
    float sum = 0;
    if (line.stretch != 0) for (int i = run.start; i < Math.min(run.end, visible); i++) if (spec.text.charAt(i) == ' ') sum += line.stretch;
    return sum;
  }

  private Obj styled(GuestText spanned, int start, int end) {
    if (spanned == null) return spec.paint;
    Obj paint = paint(spec.paint);
    for (var span : spanned.spans(vm, start, end, SpanTypes.CHARACTER))
      if (!vm.isInstance(span.what(), SpanTypes.REPLACEMENT)) vm.call(span.what(), "updateDrawState", "(Landroid/text/TextPaint;)V", paint);
    return paint;
  }

  private void piece(Obj canvas, GuestText spanned, Line line, int start, int end, float x, float width, boolean rtl, int edges, boolean hyphen) {
    Obj paint = styled(spanned, start, end);
    if (edges != 0 || line.stretch != 0 || hyphen) {
      if (paint == spec.paint) paint = paint(paint);
      Ink ink = (Ink) paint.data;
      ink.edges = edges;
      ink.wordSpacing += line.stretch;
      if (hyphen) ink.endHyphen = 2;
    }
    int background = field(paint, "bgColor");
    if (background != 0) {
      Obj fill = new Obj("Landroid/graphics/Paint;");
      Ink ink = new Ink();
      ink.color = background;
      fill.data = ink;
      vm.call(canvas, "drawRect", "(FFFFLandroid/graphics/Paint;)V", Float.floatToIntBits(x), Float.floatToIntBits(line.top),
          Float.floatToIntBits(x + width), Float.floatToIntBits(line.bottom), fill);
    }
    if (spanned != null) for (var span : spanned.spans(vm, start, end, SpanTypes.REPLACEMENT)) {
      vm.call(span.what(), "draw", "(Landroid/graphics/Canvas;Ljava/lang/CharSequence;IIFIIILandroid/graphics/Paint;)V", canvas,
          spec.source, start, end, Float.floatToIntBits(x), line.top, line.baseline, line.bottom, paint);
      return;
    }
    vm.call(canvas, "drawTextRun", "(Ljava/lang/CharSequence;IIIIFFZLandroid/graphics/Paint;)V", spec.source, start, end, line.start, line.end,
        Float.floatToIntBits(x), Float.floatToIntBits(line.baseline + field(paint, "baselineShift")), rtl ? 1 : 0, paint);
  }

  // ---- Guest calls ----

  private static String name(Object constant) {
    Object value = data(constant);
    return value instanceof String s ? s : null;
  }

  static Obj attach(Vm vm, String type, Spec spec) {
    Obj result = vm.allocate(type);
    result.data = new TextLayouts(vm, spec);
    return result;
  }

  private static boolean isRtl(Vm vm, Obj rule, String text, int start, int count) {
    if (!Kit.code(vm.type(rule))) return strongRtl(text, start, start + count, (String) rule.data);
    return (int) vm.call(rule, "isRtl", "(Ljava/lang/CharSequence;II)Z", text, start, count) != 0;
  }

  static Object invoke(Vm vm, String owner, Obj self, String method, Object[] a) {
    switch (owner) {
      case DIRECTION, DIRECTIONS -> {
        if (method.equals("isRtl(Ljava/lang/CharSequence;II)Z")) return isRtl(vm, self, a[0].toString(), (int) a[1], (int) a[2]) ? 1 : 0;
        throw new UnsupportedOperationException(owner + "." + method);
      }
      case BREAKS_BUILDER, BREAKS -> {
        if (method.equals("<init>()V")) self.data = new int[2];
        else if (method.startsWith("setLineBreakStyle(I)")) ((int[]) self.data)[0] = (int) a[0];
        else if (method.startsWith("setLineBreakWordStyle(I)")) ((int[]) self.data)[1] = (int) a[0];
        else if (method.equals("getLineBreakStyle()I")) return ((int[]) self.data)[0];
        else if (method.equals("getLineBreakWordStyle()I")) return ((int[]) self.data)[1];
        else if (method.equals("build()" + BREAKS)) {
          Obj config = vm.allocate(BREAKS);
          config.data = ((int[]) self.data).clone();
          return config;
        } else throw new UnsupportedOperationException(owner + "." + method);
        return self;
      }
      case BUILDER -> { return builder(vm, self, method, a); }
      default -> {}
    }
    if (method.startsWith("<init>(")) {
      self.data = new TextLayouts(vm, constructor(vm, owner, method, a));
      return null;
    }
    switch (method) {
      case "getDesiredWidth(Ljava/lang/CharSequence;IILandroid/text/TextPaint;)F" -> {
        return Float.floatToIntBits(desiredWidth(vm, a[0], (int) a[1], (int) a[2], (Obj) a[3]));
      }
      case "getDesiredWidth(Ljava/lang/CharSequence;Landroid/text/TextPaint;)F" -> {
        return Float.floatToIntBits(desiredWidth(vm, a[0], 0, a[0].toString().length(), (Obj) a[1]));
      }
      case "isBoring(Ljava/lang/CharSequence;Landroid/text/TextPaint;)" + BORING_METRICS -> { return boring(vm, a[0], (Obj) a[1], null, false, null); }
      case "isBoring(Ljava/lang/CharSequence;Landroid/text/TextPaint;" + BORING_METRICS + ")" + BORING_METRICS -> { return boring(vm, a[0], (Obj) a[1], null, false, (Obj) a[2]); }
      case "isBoring(Ljava/lang/CharSequence;Landroid/text/TextPaint;" + DIRECTION + "Z" + BORING_METRICS + ")" + BORING_METRICS -> {
        return boring(vm, a[0], (Obj) a[1], (Obj) a[2], (int) a[3] != 0, (Obj) a[4]);
      }
      case "make(" + SEQUENCE + PAINT + "I" + ALIGN + "FF" + BORING_METRICS + "Z)" + BORING,
           "make(" + SEQUENCE + PAINT + "I" + ALIGN + "FF" + BORING_METRICS + "Z" + CUT + "I)" + BORING -> {
        return attach(vm, BORING, constructor(vm, owner, method, a));
      }
    }
    return ((TextLayouts) self.data).layout(self, method, a);
  }

  private static Spec constructor(Vm vm, String owner, String method, Object[] a) {
    Spec spec = new Spec();
    int i = 1;
    if (method.contains("(" + SEQUENCE + "II" + PAINT)) {
      spec.text(a[0], (int) a[1], (int) a[2]);
      i = 3;
    } else spec.text(a[0], 0, a[0].toString().length());
    // DynamicLayout also takes the text to show, with a transformation applied.
    if (owner.equals(DYNAMIC) && method.contains("(" + SEQUENCE + SEQUENCE)) { spec.text(a[1], 0, a[1].toString().length()); i = 2; }
    spec.paint = (Obj) a[i++];
    spec.width = (int) a[i++];
    spec.alignment = (Obj) a[i++];
    spec.align = name(spec.alignment);
    if (a[i] instanceof Obj direction && direction.type.equals(DIRECTION)) { spec.direction = (String) direction.data; i++; }
    spec.multiply = f(a[i++]);
    spec.add = f(a[i++]);
    if (owner.equals(BORING)) { i++; spec.single = true; } // The metrics are those measured here.
    spec.pad = (int) a[i++] != 0;
    if (i < a.length) {
      spec.cut = name(a[i++]);
      if (i < a.length) spec.ellipsizedWidth = (int) a[i++];
    }
    if (spec.single) { spec.maxLines = 1; spec.fallback = i < a.length && (int) a[i] != 0; }
    return spec;
  }

  private static Obj boring(Vm vm, Object source, Obj paint, Obj direction, boolean fallback, Obj out) {
    String text = source.toString();
    if (text.indexOf('\n') >= 0 || text.indexOf('\t') >= 0) return null;
    char[] chars = text.toCharArray();
    if (Bidi.requiresBidi(chars, 0, chars.length) || direction != null && isRtl(vm, direction, text, 0, chars.length)) return null;
    GuestText spanned = GuestText.of(source);
    if (spanned != null && !spanned.spans(vm, 0, chars.length, PARAGRAPH).isEmpty()) return null;
    float[] widths = new float[chars.length];
    List<Piece> pieces = new ArrayList<>();
    measure(vm, source, text, paint, 0, chars.length, false, fallback, widths, 0, pieces);
    int[] m = null;
    for (Piece piece : pieces) {
      if (m == null) m = piece.metrics.clone();
      else for (int i = 0; i < 4; i++) m[i] = (i & 1) == 0 ? Math.min(m[i], piece.metrics[i]) : Math.max(m[i], piece.metrics[i]);
    }
    float sum = 0;
    for (float width : widths) sum += width;
    if (out == null) out = vm.allocate(BORING_METRICS);
    fill(out, m);
    out.fields.put("width", (int) Math.ceil(sum));
    return out;
  }

  private static Object builder(Vm vm, Obj self, String method, Object[] a) {
    if (method.startsWith("obtain(")) {
      Spec spec = new Spec();
      spec.text(a[0], (int) a[1], (int) a[2]);
      spec.paint = (Obj) a[3];
      spec.width = (int) a[4];
      spec.alignment = (Obj) vm.framework.graphics.constant(ALIGN, "ALIGN_NORMAL");
      Obj result = vm.allocate(BUILDER);
      result.data = spec;
      return result;
    }
    Spec spec = (Spec) self.data;
    switch (method.substring(0, method.indexOf('('))) {
      case "build" -> { return attach(vm, STATIC, spec); }
      case "setAlignment" -> { spec.alignment = (Obj) a[0]; spec.align = name(a[0]); }
      case "setEllipsize" -> spec.cut = name(a[0]);
      case "setEllipsizedWidth" -> spec.ellipsizedWidth = (int) a[0];
      case "setIncludePad" -> spec.pad = (int) a[0] != 0;
      case "setIndents" -> { spec.indents = (int[]) a[0]; spec.rightIndents = (int[]) a[1]; }
      case "setLineSpacing" -> { spec.add = f(a[0]); spec.multiply = f(a[1]); }
      case "setMaxLines" -> spec.maxLines = Math.max(1, (int) a[0]);
      case "setText" -> spec.text(a[0], a.length == 3 ? (int) a[1] : 0, a.length == 3 ? (int) a[2] : a[0].toString().length());
      case "setTextDirection" -> {
        Obj rule = (Obj) a[0];
        spec.direction = !Kit.code(rule.type) ? (String) rule.data
            : isRtl(vm, rule, spec.text, spec.from, spec.to - spec.from) ? "RTL" : "LTR";
      }
      case "setUseLineSpacingFromFallbacks" -> spec.fallback = (int) a[0] != 0;
      case "setJustificationMode" -> spec.justify = (int) a[0];
      case "setBreakStrategy" -> spec.strategy = (int) a[0];
      // Words are divided only at the hyphens they have, soft ones included: the engine has no dictionary of syllables.
      case "setHyphenationFrequency" -> spec.divide = (int) a[0] != 0;
      // They choose between valid break points for some languages, or make room for letters that lean out of a line.
      case "setLineBreakConfig", "setUseBoundsForWidth",
           "setMinimumFontMetrics", "setShiftDrawingOffsetForStartOverhang" -> {}
      default -> throw new UnsupportedOperationException(BUILDER + "." + method);
    }
    return self;
  }

  Object layout(Obj self, String method, Object[] a) {
    switch (method) {
      case "getLineCount()I" -> { return lines.size(); }
      case "getText()Ljava/lang/CharSequence;" -> { return spec.source; }
      case "getPaint()Landroid/text/TextPaint;" -> { return spec.paint; }
      case "getWidth()I" -> { return spec.width; }
      case "getEllipsizedWidth()I" -> { return spec.ellipsizedWidth; }
      case "getHeight()I", "getHeight(Z)I" -> { return height(); }
      case "increaseWidthTo(I)V" -> spec.width = Math.max(spec.width, (int) a[0]);
      case "getAlignment()Landroid/text/Layout$Alignment;" -> { return spec.alignment; }
      case "getSpacingMultiplier()F" -> { return Float.floatToIntBits(spec.multiply); }
      case "getSpacingAdd()F" -> { return Float.floatToIntBits(spec.add); }
      case "getTopPadding()I" -> { return topPadding; }
      case "getBottomPadding()I" -> { return bottomPadding; }
      case "isFallbackLineSpacingEnabled()Z" -> { return spec.fallback ? 1 : 0; }
      case "getLineTop(I)I" -> { return (int) a[0] == lines.size() ? height() : at((int) a[0]).top; }
      case "getLineBottom(I)I", "getLineBottom(IZ)I" -> { return at((int) a[0]).bottom; }
      case "getLineBaseline(I)I" -> { return at((int) a[0]).baseline; }
      case "getLineAscent(I)I" -> { return at((int) a[0]).top - at((int) a[0]).baseline; }
      case "getLineDescent(I)I" -> { return at((int) a[0]).descent; }
      case "getLineStart(I)I" -> { return (int) a[0] == lines.size() ? lines.get(lines.size() - 1).end : at((int) a[0]).start; }
      case "getLineEnd(I)I" -> { return at((int) a[0]).end; }
      case "getLineVisibleEnd(I)I" -> {
        Line line = at((int) a[0]);
        int end = line.end;
        if ((int) a[0] == lines.size() - 1) return end;
        while (end > line.start && LineBreaks.hangs(spec.text.charAt(end - 1))) end--;
        return end;
      }
      case "getLineForOffset(I)I" -> { return lineFor((int) a[0]); }
      case "getLineForVertical(I)I" -> { return lineAt((int) a[0]); }
      case "getLineLeft(I)F" -> { return Float.floatToIntBits(left(at((int) a[0]))); }
      case "getLineRight(I)F" -> {
        Line line = at((int) a[0]);
        return Float.floatToIntBits(right(line));
      }
      case "getLineWidth(I)F" -> {
        Line line = at((int) a[0]);
        return Float.floatToIntBits(line.full + line.stretch * line.spaces + leading(line));
      }
      case "getLineMax(I)F" -> {
        Line line = at((int) a[0]);
        return Float.floatToIntBits(line.extent() + leading(line));
      }
      case "getEllipsisCount(I)I" -> { return at((int) a[0]).cutCount; }
      case "getEllipsisStart(I)I" -> { return at((int) a[0]).cutStart; }
      case "getParagraphDirection(I)I" -> { return at((int) a[0]).rtl ? -1 : 1; }
      case "getLineContainsTab(I)Z" -> {
        Line line = at((int) a[0]);
        return spec.text.substring(line.start, line.end).indexOf('\t') >= 0 ? 1 : 0;
      }
      case "getParagraphAlignment(I)Landroid/text/Layout$Alignment;" -> { return vm.framework.graphics.constant(ALIGN, at((int) a[0]).align); }
      case "getParagraphLeft(I)I" -> { return at((int) a[0]).rtl ? 0 : leading(at((int) a[0])); }
      case "getParagraphRight(I)I" -> { return spec.width - (at((int) a[0]).rtl ? leading(at((int) a[0])) : 0); }
      case "isRtlCharAt(I)Z" -> {
        int offset = (int) a[0];
        Line line = lines.get(lineFor(offset));
        for (Run run : runs(line)) if (offset >= run.start && offset < run.end) return run.rtl ? 1 : 0;
        return line.rtl ? 1 : 0;
      }
      case "getPrimaryHorizontal(I)F" -> { return Float.floatToIntBits(horizontal(lines.get(lineFor((int) a[0])), (int) a[0], false)); }
      case "getSecondaryHorizontal(I)F" -> { return Float.floatToIntBits(horizontal(lines.get(lineFor((int) a[0])), (int) a[0], true)); }
      case "getOffsetForHorizontal(IF)I" -> { return offsetAt((int) a[0], f(a[1])); }
      case "getOffsetToLeftOf(I)I", "getOffsetToRightOf(I)I" -> {
        int offset = (int) a[0];
        boolean forward = method.startsWith("getOffsetToRight") != at(lineFor(offset)).rtl;
        if (forward) return offset >= spec.text.length() ? offset : Shaping.cluster(spec.text, offset, spec.text.length());
        int before = Math.max(0, spec.text.lastIndexOf('\n', offset - 2));
        for (int i = before; i < offset; i = Shaping.cluster(spec.text, i, spec.text.length())) before = i;
        return offset <= 0 ? 0 : before;
      }
      case "getLineBounds(ILandroid/graphics/Rect;)I" -> {
        Line line = at((int) a[0]);
        if (a[1] != null) vm.call(a[1], "set", "(IIII)V", 0, line.top, spec.width, line.bottom);
        return line.baseline;
      }
      case "getSelectionPath(IILandroid/graphics/Path;)V" -> selection((int) a[0], (int) a[1], (Obj) a[2]);
      case "draw(Landroid/graphics/Canvas;)V" -> draw((Obj) a[0]);
      case "draw(Landroid/graphics/Canvas;Landroid/graphics/Path;Landroid/graphics/Paint;I)V" -> {
        if (a[1] != null && a[2] != null) {
          vm.call(a[0], "translate", "(FF)V", 0, Float.floatToIntBits((int) a[3]));
          vm.call(a[0], "drawPath", "(Landroid/graphics/Path;Landroid/graphics/Paint;)V", a[1], a[2]);
          vm.call(a[0], "translate", "(FF)V", 0, Float.floatToIntBits(-(int) a[3]));
        }
        draw((Obj) a[0]);
      }
      default -> throw new UnsupportedOperationException(self.type + "." + method);
    }
    return null;
  }

  private void selection(int start, int end, Obj path) {
    vm.call(path, "reset", "()V");
    if (start == end) return;
    int from = Math.min(start, end), to = Math.max(start, end);
    Obj direction = (Obj) vm.framework.graphics.constant("Landroid/graphics/Path$Direction;", "CW");
    for (int i = lineFor(from); i <= lineFor(to); i++) {
      Line line = lines.get(i);
      int first = Math.max(from, line.start), last = Math.min(to, line.end);
      float x = line.rtl ? origin(line) - width(line, line.start, line.end) : origin(line);
      for (Run run : runs(line)) {
        float width = width(line, run.start, run.end);
        int l = Math.max(first, run.start), r = Math.min(last, run.end);
        if (l < r) {
          float begin = x + (run.rtl ? width(line, r, run.end) : width(line, run.start, l));
          rectangle(path, begin, line.top, begin + width(line, l, r), line.bottom, direction);
        }
        x += width;
      }
      // A selection that goes on past this line reaches the edge of the layout.
      if (to > line.end || last == line.end && to == line.end && i < lineFor(to)) {
        if (line.rtl) rectangle(path, 0, line.top, origin(line) - line.trimmed, line.bottom, direction);
        else rectangle(path, x, line.top, spec.width, line.bottom, direction);
      }
    }
  }

  private void rectangle(Obj path, float l, float t, float r, float b, Obj direction) {
    if (r > l) vm.call(path, "addRect", "(FFFFLandroid/graphics/Path$Direction;)V", Float.floatToIntBits(l), Float.floatToIntBits(t),
        Float.floatToIntBits(r), Float.floatToIntBits(b), direction);
  }
}
