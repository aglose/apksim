package dev.apksim.art;

import java.util.Map;
import java.util.WeakHashMap;
import java.util.Collections;
import java.util.regex.Pattern;

/**
 * Android's regular expressions are ICU's: \w, \d, \s, \b and the POSIX classes cover all of Unicode, and so does
 * ignoring case. The JDK's do so only when asked, so it is asked, and the app sees the flags it gave.
 */
final class GuestRegex {
  private static final String PATTERN = "Ljava/util/regex/Pattern;", STRING = "Ljava/lang/String;", CHARS = "Ljava/lang/CharSequence;";
  private static final int KNOWN = Pattern.CASE_INSENSITIVE | Pattern.COMMENTS | Pattern.DOTALL | Pattern.LITERAL | Pattern.MULTILINE
      | Pattern.UNICODE_CASE | Pattern.UNIX_LINES | Pattern.UNICODE_CHARACTER_CLASS | Pattern.CANON_EQ;
  private static final Map<Pattern, Integer> FLAGS = Collections.synchronizedMap(new WeakHashMap<>());

  private static boolean classes(String regex) {
    for (int i = regex.indexOf('\\'); i >= 0 && i + 1 < regex.length(); i = regex.indexOf('\\', i + 2))
      if ("wWdDsSbBpP".indexOf(regex.charAt(i + 1)) >= 0) return true;
    return false;
  }

  static Pattern compile(String regex, int flags) {
    if ((flags & Pattern.CANON_EQ) != 0) throw new UnsupportedOperationException("CANON_EQ flag not supported");
    if ((flags & ~KNOWN) != 0) throw new IllegalArgumentException("Unsupported flags: " + (flags & ~KNOWN));
    int more = flags;
    if ((flags & Pattern.LITERAL) == 0 && classes(regex)) more |= Pattern.UNICODE_CHARACTER_CLASS;
    if ((flags & Pattern.CASE_INSENSITIVE) != 0 || regex.contains("(?")) more |= Pattern.UNICODE_CASE;
    Pattern p = Pattern.compile(regex, more);
    if (more != flags) FLAGS.put(p, flags);
    return p;
  }

  static void install(HostHooks.Table t) {
    t.on(PATTERN, "compile(" + STRING + ")" + PATTERN, (vm, self, a) -> compile((String) a[0], 0));
    t.on(PATTERN, "compile(" + STRING + "I)" + PATTERN, (vm, self, a) -> compile((String) a[0], (int) a[1]));
    t.on(PATTERN, "matches(" + STRING + CHARS + ")Z", (vm, self, a) -> compile((String) a[0], 0).matcher(chars(vm, a[1])).matches() ? 1 : 0);
    Core.Op flags = Core.library(Pattern.class, PATTERN, "flags", "()I");
    t.on(PATTERN, "flags()I", (vm, self, a) -> {
      Integer own = FLAGS.get(Interpreter.identity(self));
      return own != null ? own : flags.call(vm, self, a);
    });
    t.on(STRING, "matches(" + STRING + ")Z", (vm, self, a) -> compile((String) a[0], 0).matcher(text(self)).matches() ? 1 : 0);
    t.on(STRING, "replaceAll(" + STRING + STRING + ")" + STRING, (vm, self, a) -> compile((String) a[0], 0).matcher(text(self)).replaceAll((String) a[1]));
    t.on(STRING, "replaceFirst(" + STRING + STRING + ")" + STRING, (vm, self, a) -> compile((String) a[0], 0).matcher(text(self)).replaceFirst((String) a[1]));
    // String.split has a path of its own for separators without a pattern.
    t.on(STRING, "split(" + STRING + ")[" + STRING, (vm, self, a) -> split(text(self), (String) a[0], 0));
    t.on(STRING, "split(" + STRING + "I)[" + STRING, (vm, self, a) -> split(text(self), (String) a[0], (int) a[1]));
  }

  private static String[] split(String text, String regex, int limit) { return classes(regex) ? compile(regex, 0).split(text, limit) : text.split(regex, limit); }
  private static String text(Object self) { return (String) Interpreter.identity(self); }
  private static CharSequence chars(Vm vm, Object o) { return (CharSequence) vm.bridge.toHost(java.util.Objects.requireNonNull(o), CharSequence.class); }

  private GuestRegex() {}
}
