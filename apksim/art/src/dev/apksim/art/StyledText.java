package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Styled strings from the resource table: the inline tags become the spans getText gives them on Android. */
final class StyledText {
  private static final String STYLE = "Landroid/text/style/";
  private StyledText() {}

  static Object styled(Vm vm, String text, List<Object[]> runs) {
    Obj out = GuestText.spannable(vm, text, GuestText.SPANNED);
    GuestText t = GuestText.of(out);
    for (Object[] run : runs) {
      String[] parts = ((String) run[0]).split(";");
      Map<String, String> a = new HashMap<>();
      for (int i = 1; i < parts.length; i++) { int eq = parts[i].indexOf('='); if (eq > 0) a.put(parts[i].substring(0, eq), parts[i].substring(eq + 1)); }
      int from = (int) run[1], to = (int) run[2] + 1;
      switch (parts[0]) {
        case "b" -> put(vm, t, from, to, "StyleSpan", "(I)V", 1);
        case "i" -> put(vm, t, from, to, "StyleSpan", "(I)V", 2);
        case "u" -> put(vm, t, from, to, "UnderlineSpan", "()V");
        case "strike" -> put(vm, t, from, to, "StrikethroughSpan", "()V");
        case "tt" -> put(vm, t, from, to, "TypefaceSpan", "(Ljava/lang/String;)V", "monospace");
        case "big" -> put(vm, t, from, to, "RelativeSizeSpan", "(F)V", Float.floatToRawIntBits(1.25f));
        case "small" -> put(vm, t, from, to, "RelativeSizeSpan", "(F)V", Float.floatToRawIntBits(.8f));
        case "sub" -> put(vm, t, from, to, "SubscriptSpan", "()V");
        case "sup" -> put(vm, t, from, to, "SuperscriptSpan", "()V");
        case "li" -> put(vm, t, from, to, "BulletSpan", "(I)V", 10);
        case "a" -> { if (a.containsKey("href")) put(vm, t, from, to, "URLSpan", "(Ljava/lang/String;)V", a.get("href")); }
        case "font" -> {
          String size = a.get("size"), color = a.getOrDefault("color", a.get("fgcolor")), back = a.get("bgcolor"), face = a.get("face");
          if (size != null) put(vm, t, from, to, "AbsoluteSizeSpan", "(IZ)V", Integer.parseInt(size), 1);
          if (color != null) put(vm, t, from, to, "ForegroundColorSpan", "(I)V", color(color));
          if (back != null) put(vm, t, from, to, "BackgroundColorSpan", "(I)V", color(back));
          if (face != null) put(vm, t, from, to, "TypefaceSpan", "(Ljava/lang/String;)V", face);
        }
        case "annotation" -> a.forEach((key, value) -> t.add(vm.construct("Landroid/text/Annotation;", "(Ljava/lang/String;Ljava/lang/String;)V", key, value), from, to));
        default -> {} // Android drops tags it does not know
      }
    }
    return out;
  }
  private static void put(Vm vm, GuestText t, int from, int to, String type, String desc, Object... args) {
    t.add(vm.construct(STYLE + type + ";", desc, args), from, to);
  }
  private static int color(String v) {
    if (!v.startsWith("#")) throw new UnsupportedOperationException("color name " + v + " in a styled string");
    long c = Long.parseLong(v.substring(1), 16);
    return (int) (v.length() <= 7 ? c | 0xff000000L : c);
  }
}
