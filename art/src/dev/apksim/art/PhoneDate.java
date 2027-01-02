package dev.apksim.art;

import java.text.*;
import java.time.DayOfWeek;
import java.time.Month;
import java.time.format.TextStyle;
import java.util.*;

/**
 * Android's SimpleDateFormat: the JDK's, and what Android's adds to it. Five letters give the narrow name of a day or a
 * month, c is a day of the week by itself, S is a fraction of a second of any length, and b and B say nothing.
 */
final class PhoneDate extends SimpleDateFormat {
  private static final long serialVersionUID = 1;
  private record Part(char letter, int count, SimpleDateFormat plain) {}
  private String pattern;
  private transient List<Part> parts; // null where the JDK's own format does
  private final Locale locale;

  PhoneDate(String pattern, Locale locale) {
    super(known(pattern), locale);
    this.locale = locale;
    this.pattern = pattern;
    split();
  }

  static void hooks(HostHooks.Table t) {
    String type = "Ljava/text/SimpleDateFormat;", string = "Ljava/lang/String;";
    t.on(type, "<init>(" + string + ")V", (vm, self, a) -> make(vm, self, a[0], vm.system.locale()));
    t.on(type, "<init>(" + string + "Ljava/util/Locale;)V", (vm, self, a) -> make(vm, self, a[0], a[1]));
    t.on(type, "<init>(" + string + "Ljava/text/DateFormatSymbols;)V", (vm, self, a) -> {
      make(vm, self, a[0], vm.system.locale());
      ((SimpleDateFormat) ((Vm.Obj) self).data).setDateFormatSymbols((DateFormatSymbols) vm.bridge.toHost(Objects.requireNonNull(a[1]), DateFormatSymbols.class));
      return null;
    });
    Core.Op apply = Core.library(SimpleDateFormat.class, type, "applyPattern", "(" + string + ")V");
    t.on(type, "applyPattern(" + string + ")V", (vm, self, a) ->
        apply.call(vm, self, self instanceof Vm.Obj made && made.data instanceof PhoneDate || a[0] == null ? a : new Object[]{known((String) a[0])}));
  }
  private static Object make(Vm vm, Object self, Object pattern, Object locale) throws Throwable {
    Vm.Obj made = (Vm.Obj) self;
    Objects.requireNonNull(pattern);
    Objects.requireNonNull(locale);
    // The app's own subclass has the JDK's class under it, which its overrides are called from.
    made.data = HostApi.boot(made.type) ? new PhoneDate((String) pattern, (Locale) locale)
        : vm.bridge.construct(made, "(Ljava/lang/String;Ljava/util/Locale;)V", new Object[]{known((String) pattern), locale});
    return null;
  }

  /** The nearest pattern the JDK knows, which also reads dates. */
  private static String known(String pattern) {
    StringBuilder out = new StringBuilder();
    boolean quoted = false;
    for (char c : pattern.toCharArray()) {
      if (c == '\'') quoted = !quoted;
      if (quoted || c != 'b' && c != 'B') out.append(!quoted && c == 'c' ? 'E' : c);
    }
    return out.toString();
  }
  private void split() {
    parts = new ArrayList<>();
    StringBuilder plain = new StringBuilder();
    boolean quoted = false, own = false;
    for (int i = 0; i < pattern.length();) {
      char c = pattern.charAt(i);
      if (c == '\'') quoted = !quoted;
      int j = i + 1;
      while (j < pattern.length() && c != '\'' && pattern.charAt(j) == c) j++;
      int n = j - i;
      if (!quoted && ("cbB".indexOf(c) >= 0 || c == 'S' && n != 3 || "EML".indexOf(c) >= 0 && n == 5)) {
        own = true;
        flush(plain);
        parts.add(new Part(c, n, null));
      } else plain.append(pattern, i, j);
      i = j;
    }
    if (own) flush(plain); else parts = null;
  }
  private void flush(StringBuilder plain) {
    if (plain.length() == 0) return;
    parts.add(new Part(' ', 0, new SimpleDateFormat(plain.toString(), locale)));
    plain.setLength(0);
  }

  @Override public StringBuffer format(Date date, StringBuffer out, FieldPosition at) {
    if (parts == null) return super.format(date, out, at);
    calendar.setTime(date);
    int day = calendar.get(Calendar.DAY_OF_WEEK), month = calendar.get(Calendar.MONTH), milli = calendar.get(Calendar.MILLISECOND);
    for (Part p : parts) {
      if (p.plain != null) {
        FieldPosition here = at.getFieldAttribute() != null ? new FieldPosition(at.getFieldAttribute(), at.getField()) : new FieldPosition(at.getField());
        p.plain.setCalendar((Calendar) calendar.clone());
        p.plain.setDateFormatSymbols(getDateFormatSymbols());
        p.plain.format(date, out, here);
        if (at.getEndIndex() == 0 && here.getEndIndex() > 0) { at.setBeginIndex(here.getBeginIndex()); at.setEndIndex(here.getEndIndex()); }
        continue;
      }
      switch (p.letter) {
        case 'E', 'c' -> {
          DayOfWeek d = DayOfWeek.of(day == Calendar.SUNDAY ? 7 : day - 1);
          boolean alone = p.letter == 'c';
          if (p.count == 5) out.append(d.getDisplayName(alone ? TextStyle.NARROW_STANDALONE : TextStyle.NARROW, locale));
          else out.append(d.getDisplayName(p.count == 4 ? alone ? TextStyle.FULL_STANDALONE : TextStyle.FULL : alone ? TextStyle.SHORT_STANDALONE : TextStyle.SHORT, locale));
        }
        case 'M', 'L' -> out.append(Month.of(month + 1).getDisplayName(p.letter == 'L' ? TextStyle.NARROW_STANDALONE : TextStyle.NARROW, locale));
        case 'S' -> {
          String s = String.format(Locale.ROOT, "%03d", milli);
          out.append(p.count <= 3 ? s.substring(0, p.count) : s + "0".repeat(p.count - 3));
        }
        default -> {} // b and B: Android's writes nothing for the part of the day either
      }
    }
    return out;
  }
  @Override public void applyPattern(String p) { super.applyPattern(known(p)); pattern = p; split(); }
  @Override public String toPattern() { return pattern == null ? super.toPattern() : pattern; }
  @Override public Object clone() { PhoneDate d = (PhoneDate) super.clone(); d.split(); return d; }
  @Override public boolean equals(Object o) { return super.equals(o) && toPattern().equals(((SimpleDateFormat) o).toPattern()); }
  @Override public int hashCode() { return toPattern().hashCode(); }
}
