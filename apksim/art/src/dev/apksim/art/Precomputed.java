package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Objects;

/** android.text.PrecomputedText: spanned text with the parameters and the measures it was prepared with. */
final class Precomputed {
  static final String TYPE = "Landroid/text/PrecomputedText;", PARAMS = "Landroid/text/PrecomputedText$Params;",
      BUILDER = "Landroid/text/PrecomputedText$Params$Builder;";
  private static final String HEURISTICS = "Landroid/text/TextDirectionHeuristic;";

  private static final class Params {
    Obj paint;
    Object direction, breaking;
    int strategy = 1, hyphenation;
    Params copy() {
      Params p = new Params();
      p.paint = paint;
      p.direction = direction;
      p.breaking = breaking;
      p.strategy = strategy;
      p.hyphenation = hyphenation;
      return p;
    }
    /** Same line breaks: what matters of the paint is its text size and shape, not its color. */
    boolean same(Params p) {
      var a = (GuestCanvas.Ink) paint.data;
      var b = (GuestCanvas.Ink) p.paint.data;
      return direction == p.direction && strategy == p.strategy && hyphenation == p.hyphenation && a.textSize == b.textSize
          && a.scaleX == b.scaleX && a.skewX == b.skewX && a.letterSpacing == b.letterSpacing && a.flags() == b.flags()
          && Objects.equals(a.features, b.features) && Objects.equals(a.variations, b.variations) && Typefaces.face(a.typeface).equals(Typefaces.face(b.typeface));
    }
  }

  static Object invoke(Vm vm, String owner, Obj self, String name, String method, Object[] a) {
    if (owner.equals(TYPE)) return text(vm, self, name, method, a);
    if (name.equals("<init>")) {
      Params p = a.length == 1 && a[0] instanceof Obj from && from.data instanceof Params old ? old.copy() : new Params();
      if (p.paint == null) p.paint = TextLayouts.paint((Obj) a[0]);
      if (p.direction == null) p.direction = vm.framework.graphics.constant(HEURISTICS, "FIRSTSTRONG_LTR");
      self.data = p;
      return null;
    }
    Params p = (Params) self.data;
    switch (name) {
      case "setTextDirection" -> p.direction = a[0];
      case "setBreakStrategy" -> p.strategy = (int) a[0];
      case "setHyphenationFrequency" -> p.hyphenation = (int) a[0];
      case "setLineBreakConfig" -> p.breaking = a[0];
      case "build" -> {
        Obj out = vm.allocate(PARAMS);
        out.data = p.copy();
        return out;
      }
      case "getTextPaint" -> { return p.paint; }
      case "getTextDirection" -> { return p.direction; }
      case "getBreakStrategy" -> { return p.strategy; }
      case "getHyphenationFrequency" -> { return p.hyphenation; }
      case "getLineBreakConfig" -> { return p.breaking == null ? Platform.MISSING : p.breaking; }
      case "equals" -> { return a[0] instanceof Obj o && o.data instanceof Params other && p.same(other) ? 1 : 0; }
      case "hashCode" -> { return Objects.hash(((GuestCanvas.Ink) p.paint.data).textSize, p.strategy, p.hyphenation); }
      default -> { return Platform.MISSING; }
    }
    return self;
  }

  private static Object text(Vm vm, Obj self, String name, String method, Object[] a) {
    if (name.equals("create")) {
      if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException());
      Obj made = vm.allocate(TYPE);
      GuestText.invoke(vm, GuestText.SPANNABLE, made, "<init>(Ljava/lang/CharSequence;)V", new Object[]{a[0]});
      made.fields = new HashMap<>();
      made.fields.put("@params", a[1]);
      return made;
    }
    String all = self.data.toString();
    switch (name) {
      case "getParams" -> { return self.fields.get("@params"); }
      case "getParagraphCount" -> { return ends(all).size(); }
      case "getParagraphStart", "getParagraphEnd" -> {
        List<Integer> ends = ends(all);
        int i = (int) a[0];
        if (i < 0 || i >= ends.size()) throw new Vm.Thrown(new IllegalArgumentException("paraIndex must be in [0, " + (ends.size() - 1) + "]"));
        return name.endsWith("End") ? ends.get(i) : i == 0 ? 0 : ends.get(i - 1);
      }
      case "getWidth" -> {
        range(all, a);
        return Gfx.bits(TextLayouts.desiredWidth(vm, self, (int) a[0], (int) a[1], paint(self)));
      }
      case "getBounds" -> {
        range(all, a);
        vm.call(paint(self), "getTextBounds", "(Ljava/lang/CharSequence;IILandroid/graphics/Rect;)V", self, a[0], a[1], a[2]);
        return null;
      }
      case "getFontMetricsInt" -> {
        range(all, a);
        TextLayouts.fill((Obj) a[2], TextLayouts.metricsInt((GuestCanvas.Ink) paint(self).data));
        return null;
      }
      case "setSpan", "removeSpan" -> {
        // Its widths are fixed, so a span that would change them is refused.
        Object span = a[0];
        if (vm.isInstance(span, SpanTypes.METRICS)) throw new Vm.Thrown(new IllegalArgumentException("MetricAffectingSpan can not be "
            + (name.equals("setSpan") ? "set to" : "removed from") + " PrecomputedText."));
      }
      default -> {}
    }
    return GuestText.invoke(vm, GuestText.SPANNABLE, self, method, a);
  }

  private static Obj paint(Obj self) { return ((Params) ((Obj) self.fields.get("@params")).data).paint; }

  private static void range(String text, Object[] a) {
    int from = (int) a[0], to = (int) a[1];
    if (from < 0 || from > to || to > text.length()) throw new Vm.Thrown(new IllegalArgumentException("invalid range (" + from + ", " + to + ")"));
  }

  private static List<Integer> ends(String text) {
    List<Integer> out = new ArrayList<>();
    for (int at = 0; at < text.length(); ) {
      int next = text.indexOf('\n', at);
      out.add(at = next < 0 ? text.length() : next + 1);
    }
    if (out.isEmpty()) out.add(0);
    return out;
  }
}
