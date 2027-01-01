package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** string.h, ctype.h, wchar.h, regex.h and the conversions of stdlib.h. Text is UTF-8 and wchar_t a code point. */
final class ArmStrings {
  private final ArmMemory mem;
  private final ArmLibc libc;
  private final java.util.Map<Long, Pattern> patterns = new java.util.concurrent.ConcurrentHashMap<>();

  ArmStrings(ArmLibc libc, ArmMemory mem) {
    this.libc = libc;
    this.mem = mem;
  }

  private int at(long p) { return (int) mem.read(p, 1); }
  private int wide(long p) { return (int) mem.read(p, 4); }
  private static int lower(int c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }
  private static int upper(int c) { return c >= 'a' && c <= 'z' ? c - 32 : c; }

  private int compare(long a, long b, long max, boolean fold) {
    for (long i = 0; i < max; i++) {
      int x = at(a + i), y = at(b + i);
      if (fold) { x = lower(x); y = lower(y); }
      if (x != y || x == 0) return x - y;
    }
    return 0;
  }

  private int compareWide(long a, long b, long max, boolean stop, boolean fold) {
    for (long i = 0; Long.compareUnsigned(i, max) < 0; i++, a += 4, b += 4) {
      int x = wide(a), y = wide(b);
      if (fold) { x = Character.toLowerCase(x); y = Character.toLowerCase(y); }
      if (x != y) return x < y ? -1 : 1;
      if (x == 0 && stop) return 0;
    }
    return 0;
  }

  long length(long p) { return mem.find(p, 0, Long.MAX_VALUE); }
  private long wideLength(long p) {
    long n = 0;
    while (wide(p + 4 * n) != 0) n++;
    return n;
  }

  // Bionic uses code-point widths, not the font's advances. Common fullwidth, East Asian
  // and emoji blocks are two columns. The JDK has no complete East_Asian_Width table.
  private static int width(int c) {
    if (c == 0) return 0;
    if (!is("print", c) || Character.getType(c) == Character.SURROGATE) return -1;
    switch (Character.getType(c)) {
      case Character.NON_SPACING_MARK, Character.ENCLOSING_MARK, Character.FORMAT: return 0;
    }
    return c >= 0x1100 && (c <= 0x115f || c == 0x2329 || c == 0x232a
        || c >= 0x2e80 && c <= 0xa4cf && c != 0x303f || c >= 0xac00 && c <= 0xd7a3
        || c >= 0xf900 && c <= 0xfaff || c >= 0xfe10 && c <= 0xfe19 || c >= 0xfe30 && c <= 0xfe6f
        || c >= 0xff01 && c <= 0xff60 || c >= 0xffe0 && c <= 0xffe6 || c >= 0x1f300 && c <= 0x1faff
        || c >= 0x20000 && c <= 0x3fffd) ? 2 : 1;
  }

  private long transform(long out, long src, long capacity, int unit) {
    long n = unit == 1 ? length(src) : wideLength(src);
    if (capacity != 0) {
      long copied = capacity < 0 ? n : Math.min(n, capacity - 1);
      mem.copy(out, src, copied * unit);
      mem.write(out + copied * unit, unit, 0);
    }
    return n;
  }

  private long search(long hay, long size, long needle, long length) {
    if (length == 0) return hay;
    int first = at(needle);
    byte[] rest = length > 1 ? mem.get(needle, ArmLibc.size(length)) : null;
    for (long end = hay + size - length, p = hay; p <= end; p++) {
      long skip = mem.find(p, first, end - p + 1);
      p += skip;
      if (p > end) return 0;
      if (rest == null || mem.compare(p, needle, length) == 0) return p;
    }
    return 0;
  }

  private boolean[] set(long p) {
    boolean[] set = new boolean[256];
    for (int c; (c = at(p++)) != 0;) set[c] = true;
    return set;
  }

  private static void overflow(boolean bad, String name) {
    if (bad) throw new IllegalArgumentException("ARM64 FORTIFY: " + name + " would write past its buffer");
  }

  private void copyBounded(long to, long from, long max) { // strncpy
    long n = mem.find(from, 0, max);
    mem.copy(to, from, n);
    mem.fill(to + n, max - n, 0);
  }

  /** The class of a wide character by wctype(3)'s name for it. */
  static boolean is(String type, int c) {
    if (c < 0 || c > Character.MAX_CODE_POINT) return false;
    if (c < 128) return switch (type) {
      case "alnum" -> c >= '0' && c <= '9' || lower(c) >= 'a' && lower(c) <= 'z';
      case "alpha" -> lower(c) >= 'a' && lower(c) <= 'z';
      case "blank" -> c == ' ' || c == '\t';
      case "cntrl" -> c < 32 || c == 127;
      case "digit" -> c >= '0' && c <= '9';
      case "graph" -> c > 32 && c < 127;
      case "lower" -> c >= 'a' && c <= 'z';
      case "print" -> c >= 32 && c < 127;
      case "punct" -> c > 32 && c < 127 && !Character.isLetterOrDigit(c);
      case "space" -> ArmFormat.space(c);
      case "upper" -> c >= 'A' && c <= 'Z';
      case "xdigit" -> Character.digit(c, 16) >= 0;
      default -> false;
    };
    return switch (type) {
      case "alnum" -> Character.isLetterOrDigit(c);
      case "alpha" -> Character.isLetter(c);
      case "blank" -> Character.getType(c) == Character.SPACE_SEPARATOR;
      case "cntrl" -> Character.isISOControl(c);
      case "graph" -> Character.isDefined(c) && !Character.isISOControl(c) && !Character.isWhitespace(c);
      case "lower" -> Character.isLowerCase(c);
      case "print" -> Character.isDefined(c) && !Character.isISOControl(c);
      case "punct" -> Character.isDefined(c) && !Character.isLetterOrDigit(c) && !Character.isWhitespace(c) && !Character.isISOControl(c);
      case "space" -> Character.isWhitespace(c);
      case "upper" -> Character.isUpperCase(c);
      default -> false;
    };
  }

  private static final String[] CLASSES = {"alnum", "alpha", "blank", "cntrl", "digit", "graph", "lower", "print", "punct",
      "space", "upper", "xdigit"};

  /** Bionic's _ctype_ points one before the class bits of the bytes 0 to 255, for EOF. */
  long classes() {
    byte[] table = new byte[257];
    for (int c = 0; c < 128; c++) table[c + 1] = (byte) ((is("upper", c) ? 1 : 0) | (is("lower", c) ? 2 : 0)
        | (is("digit", c) ? 4 : 0) | (is("space", c) ? 8 : 0) | (is("punct", c) ? 16 : 0) | (is("cntrl", c) ? 32 : 0)
        | (is("xdigit", c) && !is("digit", c) ? 64 : 0) | (c == ' ' ? 128 : 0));
    long p = mem.allocate(table.length);
    mem.put(p, table);
    return p;
  }

  private long integer(ArmCpu cpu, long start, long end, int base, boolean unsigned, boolean wide) {
    if (end != 0) mem.write(end, 8, start);
    if (base != 0 && (base < 2 || base > 36)) {
      libc.errno(cpu, 22);
      return 0;
    }
    int step = wide ? 4 : 1;
    long ptr = start;
    int c;
    while (ArmFormat.space(c = (int) mem.read(ptr, step))) ptr += step;
    boolean negative = c == '-';
    if (negative || c == '+') c = (int) mem.read(ptr += step, step);
    if (c == '0' && (base == 0 || base == 16) && (mem.read(ptr + step, step) | 32) == 'x'
        && Character.digit((int) mem.read(ptr + 2 * step, step), 16) >= 0) {
      ptr += 2 * step;
      base = 16;
    } else if (base == 0) base = c == '0' ? 8 : 10;
    long digits = ptr, value = 0, limit = unsigned ? -1 : negative ? Long.MIN_VALUE : Long.MAX_VALUE;
    long cutoff = Long.divideUnsigned(limit, base), last = Long.remainderUnsigned(limit, base);
    boolean overflow = false;
    for (;; ptr += step) {
      c = (int) mem.read(ptr, step);
      int digit = c < 128 ? Character.digit(c, base) : -1;
      if (digit < 0) break;
      if (Long.compareUnsigned(value, cutoff) > 0 || value == cutoff && digit > last) overflow = true;
      value = value * base + digit;
    }
    if (end != 0 && ptr != digits) mem.write(end, 8, ptr);
    if (overflow) {
      libc.errno(cpu, 34);
      return limit;
    }
    return negative ? -value : value;
  }

  private double real(ArmCpu cpu, long start, long end, boolean wide) {
    int step = wide ? 4 : 1;
    long p = start;
    while (ArmFormat.space((int) mem.read(p, step))) p += step;
    StringBuilder text = new StringBuilder();
    for (long q = p; text.length() < 4096; q += step) {
      int c = (int) mem.read(q, step);
      if (c >= 128 || !(Character.isLetterOrDigit(c) || c == '.' || c == '+' || c == '-' || c == '(' || c == ')' || c == '_')) break;
      text.append((char) c);
    }
    int n = ArmFormat.realLength(text.toString());
    if (end != 0) mem.write(end, 8, n == 0 ? start : p + (long) n * step);
    if (n == 0) return 0;
    double value = ArmFormat.parse(text.substring(0, n));
    if (Double.isInfinite(value) && text.indexOf("n") < 0 && text.indexOf("N") < 0) libc.errno(cpu, 34);
    return value;
  }

  private static long quad(ArmCpu cpu, double value) {
    cpu.v[0] = ArmArgs.toQuadLow(value);
    cpu.hi[0] = ArmArgs.toQuadHigh(value);
    return cpu.x[0];
  }

  static int utf8Length(int first) {
    return first < 128 ? 1 : first < 0xc2 ? 0 : first < 0xe0 ? 2 : first < 0xf0 ? 3 : first < 0xf5 ? 4 : 0;
  }

  static int utf8Bytes(int cp) { return cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4; }

  // Decode a contiguous character, stopping at an invalid continuation (including a terminator).
  static int utf8Scalar(ArmMemory mem, long at, int first, int length) {
    if (length == 1) return first;
    int cp = first & (0x7f >> length);
    for (int i = 1; i < length; i++) {
      int next = (int) mem.read(at + i, 1);
      if ((next & 0xc0) != 0x80) return -1;
      cp = cp << 6 | next & 63;
    }
    return utf8Bytes(cp) != length || invalidScalar(cp) ? -1 : cp;
  }

  static boolean invalidScalar(int cp) {
    return cp < 0 || cp > 0x10ffff || cp >= 0xd800 && cp <= 0xdfff;
  }

  private byte[] encode(int cp) {
    if (invalidScalar(cp)) return null;
    return Character.toString(cp).getBytes(StandardCharsets.UTF_8);
  }

  // Android's eight-byte mbstate_t holds a count and up to three unfinished UTF-8 bytes,
  // or a marker and one half of a UTF-16 pair. A null state uses thread-local storage.
  private static final int SURROGATE = 255;

  private long illegal(ArmCpu cpu, long state) {
    if (state != 0) mem.write(state, 8, 0);
    libc.errno(cpu, 84); // EILSEQ
    return -1;
  }

  private long mbrtowc(ArmCpu cpu, long dst, long src, long size, long state) {
    return decode(cpu, dst, src, size, state, false);
  }

  private long decode(ArmCpu cpu, long dst, long src, long size, long state, boolean utf16) {
    int have = state == 0 ? 0 : at(state);
    if (utf16 && have == SURROGATE) {
      if (dst != 0) mem.write(dst, 2, mem.read(state + 2, 2));
      mem.write(state, 8, 0);
      return -3; // no input consumed
    }
    if (src == 0) return have == 0 ? 0 : illegal(cpu, state);
    if (size == 0) return -2;
    if (have > 3) return illegal(cpu, state);
    int first = at(have == 0 ? src : state + 1);
    int n = utf8Length(first);
    if (n <= have) return illegal(cpu, state);
    int cp = n == 1 ? first : first & (0x7f >> n);
    for (int i = 1; i < n; i++) {
      if (i >= have && i - have == size) {
        if (state != 0) {
          mem.copy(state + 1 + have, src, size);
          mem.write(state, 1, i);
        }
        return -2;
      }
      int next = at(i < have ? state + 1 + i : src + i - have);
      if ((next & 0xc0) != 0x80) return illegal(cpu, state);
      cp = cp << 6 | next & 63;
    }
    if (utf8Bytes(cp) != n || invalidScalar(cp)) return illegal(cpu, state);
    if (have != 0) mem.write(state, 8, 0);
    if (utf16 && cp >= 0x10000) {
      mem.write(state, 1, SURROGATE);
      mem.write(state + 2, 2, Character.lowSurrogate(cp));
      cp = Character.highSurrogate(cp);
    }
    if (dst != 0) mem.write(dst, utf16 ? 2 : 4, cp);
    return cp == 0 ? 0 : n - have;
  }

  private long c16rtomb(ArmCpu cpu, long dst, char unit, long state) {
    int cp = unit;
    if (dst == 0) { mem.write(state, 8, 0); return 1; }
    if (at(state) == SURROGATE) {
      char high = (char) mem.read(state + 2, 2);
      if (!Character.isSurrogatePair(high, unit)) return illegal(cpu, state);
      mem.write(state, 8, 0);
      cp = Character.toCodePoint(high, unit);
    } else if (Character.isHighSurrogate(unit)) {
      mem.write(state, 1, SURROGATE);
      mem.write(state + 2, 2, unit);
      return 0;
    }
    return wcrtomb(cpu, dst, cp);
  }

  private long wcrtomb(ArmCpu cpu, long dst, int cp) {
    if (dst == 0) return 1;
    byte[] bytes = encode(cp);
    if (bytes == null) return illegal(cpu, 0);
    mem.put(dst, bytes);
    return bytes.length;
  }

  private long toWide(ArmCpu cpu, long dst, long source, long bytes, long limit, long state) { // mbsnrtowcs
    long p = mem.read(source, 8), end = bytes < 0 ? Long.MAX_VALUE : p + bytes, n = 0;
    for (; dst == 0 || n < limit; n++) {
      if (p >= end) break;
      long cell = dst == 0 ? 0 : dst + 4 * n;
      long used = mbrtowc(cpu, cell, p, Math.min(end - p, 4), state);
      if (used == -1) { if (dst != 0) mem.write(source, 8, p); return -1; }
      if (used == -2) { p = end; break; }
      if (used == 0) { if (dst != 0) mem.write(source, 8, 0); return n; }
      p += used;
    }
    if (dst != 0) mem.write(source, 8, p);
    return n;
  }

  private long fromWide(ArmCpu cpu, long dst, long source, long chars, long limit) { // wcsnrtombs
    long p = mem.read(source, 8), n = 0;
    for (long left = chars < 0 ? Long.MAX_VALUE : chars; left > 0; left--, p += 4) {
      int c = wide(p);
      byte[] b = encode(c);
      if (b == null) { libc.errno(cpu, 84); if (dst != 0) mem.write(source, 8, p); return -1; }
      if (dst != 0) {
        if (n + b.length > limit) break;
        mem.put(dst + n, b);
      }
      if (c == 0) { if (dst != 0) mem.write(source, 8, 0); return n; }
      n += b.length;
    }
    if (dst != 0) mem.write(source, 8, p);
    return n;
  }

  // -- Regular expressions, whose POSIX syntax maps onto Java's

  private static String posix(String p, boolean extended) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < p.length(); i++) {
      char c = p.charAt(i);
      if (c == '[') {
        int end = i + 1;
        out.append('[');
        if (end < p.length() && p.charAt(end) == '^') { out.append('^'); end++; }
        for (boolean first = true; end < p.length() && (first || p.charAt(end) != ']'); first = false) {
          if (p.startsWith("[:", end)) {
            int close = p.indexOf(":]", end);
            out.append("\\p{").append(switch (p.substring(end + 2, close)) {
              case "alnum" -> "Alnum"; case "alpha" -> "Alpha"; case "blank" -> "Blank"; case "cntrl" -> "Cntrl";
              case "digit" -> "Digit"; case "graph" -> "Graph"; case "lower" -> "Lower"; case "print" -> "Print";
              case "punct" -> "Punct"; case "space" -> "Space"; case "upper" -> "Upper"; default -> "XDigit";
            }).append('}');
            end = close + 2;
          } else {
            char d = p.charAt(end++);
            if ("[]\\&^".indexOf(d) >= 0) out.append('\\');
            out.append(d);
          }
        }
        if (end == p.length()) throw new PatternSyntaxException("Unclosed character class", p, i);
        out.append(']');
        i = end;
      } else if (c == '\\' && i + 1 < p.length()) {
        char d = p.charAt(++i);
        if (!extended && "(){}|+?".indexOf(d) >= 0) out.append(d);
        else out.append('\\').append(d);
      } else if (!extended && "(){}|+?".indexOf(c) >= 0) out.append('\\').append(c);
      else out.append(c);
    }
    return out.toString();
  }

  private long regcomp(long reg, long text, int flags) {
    try {
      Pattern p = Pattern.compile(posix(mem.string(text, 65536), (flags & 1) != 0),
          Pattern.UNIX_LINES | ((flags & 2) != 0 ? Pattern.CASE_INSENSITIVE : 0) | ((flags & 8) != 0 ? Pattern.MULTILINE : Pattern.DOTALL));
      mem.put(reg, new byte[32]);
      mem.write(reg + 8, 8, p.matcher("").groupCount()); // re_nsub
      patterns.put(reg, p);
      return 0;
    } catch (PatternSyntaxException e) {
      return switch (e.getDescription()) {
        case "Unclosed character class" -> 7; // REG_EBRACK
        case "Unclosed group", "Unmatched closing ')'" -> 8; // REG_EPAREN
        case "Illegal character range" -> 11; // REG_ERANGE
        default -> 2; // REG_BADPAT
      };
    } catch (IndexOutOfBoundsException e) { return 2; }
  }

  private long regexec(long reg, long text, long count, long match, int flags) {
    Pattern p = patterns.get(reg);
    if (p == null) return 2;
    byte[] bytes = mem.get(text, ArmLibc.size(length(text)));
    var m = p.matcher(new String(bytes, StandardCharsets.ISO_8859_1)); // offsets are in bytes
    m.useAnchoringBounds((flags & 1) == 0);
    if (!m.find()) return 1;
    for (int i = 0; i < count; i++) {
      boolean has = i <= m.groupCount() && m.start(i) >= 0;
      mem.write(match + 16L * i, 8, has ? m.start(i) : -1);
      mem.write(match + 16L * i + 8, 8, has ? m.end(i) : -1);
    }
    return 0;
  }

  static boolean matches(String pattern, String name, boolean noEscape) {
    return glob(pattern, 0, name, 0, noEscape ? 1 : 0);
  }

  private static boolean glob(String p, int i, String s, int k, int flags) { // fnmatch
    for (; i < p.length(); i++, k++) {
      char c = p.charAt(i);
      if (c == '*') {
        while (i < p.length() && p.charAt(i) == '*') i++;
        for (int j = k; j <= s.length(); j++) {
          if (glob(p, i, s, j, flags)) return true;
          if (j < s.length() && s.charAt(j) == '/' && (flags & 2) != 0) return false;
        }
        return false;
      }
      if (k >= s.length()) return false;
      char d = s.charAt(k);
      if (c == '?') { if (d == '/' && (flags & 2) != 0) return false; continue; }
      if (c == '[' && i + 1 < p.length()
          && p.indexOf(']', i + (p.charAt(i + 1) == '!' || p.charAt(i + 1) == '^' ? 3 : 2)) > 0) {
        int j = i + 1;
        boolean not = p.charAt(j) == '!' || p.charAt(j) == '^', hit = false;
        if (not) j++;
        for (boolean first = true; first || p.charAt(j) != ']'; first = false, j++) {
          if (j + 2 < p.length() && p.charAt(j + 1) == '-' && p.charAt(j + 2) != ']') {
            hit |= d >= p.charAt(j) && d <= p.charAt(j + 2);
            j += 2;
          } else hit |= p.charAt(j) == d;
        }
        if (hit == not) return false;
        i = j;
        continue;
      }
      if (c == '\\' && (flags & 1) == 0 && i + 1 < p.length()) c = p.charAt(++i);
      if ((flags & 16) != 0 ? Character.toLowerCase(c) != Character.toLowerCase(d) : c != d) return false;
    }
    return k == s.length() || (flags & 8) != 0 && s.charAt(k) == '/';
  }

  ArmImport bind(String name) {
    ArmMemory m = mem;
    // isalpha(int), isalpha_l(int, locale_t), iswalpha(wint_t) and iswalpha_l
    String type = name.endsWith("_l") ? name.substring(0, name.length() - 2) : name;
    if (type.startsWith("is")) {
      boolean w = type.startsWith("isw");
      String kind = type.substring(w ? 3 : 2);
      if (Arrays.asList(CLASSES).contains(kind))
        return (cpu, s) -> { int c = (int) cpu.x[0]; return (w || c < 128) && is(kind, c) ? 1 : 0; };
    }
    return switch (type) {
      case "isascii" -> (cpu, s) -> (cpu.x[0] & 0xffffff80L) == 0 ? 1 : 0;
      case "tolower" -> (cpu, s) -> lower((int) cpu.x[0]);
      case "toupper" -> (cpu, s) -> upper((int) cpu.x[0]);
      case "towlower" -> (cpu, s) -> Character.toLowerCase((int) cpu.x[0]);
      case "towupper" -> (cpu, s) -> Character.toUpperCase((int) cpu.x[0]);
      case "wctype" -> (cpu, s) -> Arrays.asList(CLASSES).indexOf(m.string(cpu.x[0], 32)) + 1;
      case "iswctype" -> (cpu, s) -> cpu.x[1] > 0 && cpu.x[1] <= CLASSES.length && is(CLASSES[(int) cpu.x[1] - 1], (int) cpu.x[0]) ? 1 : 0;
      case "wctrans" -> (cpu, s) -> switch (m.string(cpu.x[0], 32)) {
        case "tolower" -> 1;
        case "toupper" -> 2;
        default -> 0;
      };
      case "towctrans" -> (cpu, s) -> switch ((int) cpu.x[1]) {
        case 1 -> Character.toLowerCase((int) cpu.x[0]);
        case 2 -> Character.toUpperCase((int) cpu.x[0]);
        default -> cpu.x[0];
      };
      case "wcwidth" -> (cpu, s) -> width((int) cpu.x[0]);
      case "wcswidth" -> (cpu, s) -> {
        int total = 0;
        for (long i = 0; Long.compareUnsigned(i, cpu.x[1]) < 0; i++) {
          int c = wide(cpu.x[0] + 4 * i);
          if (c == 0) break;
          int columns = width(c);
          if (columns < 0) return -1;
          total += columns;
        }
        return total;
      };

      case "memcpy", "memmove" -> (cpu, s) -> { m.copy(cpu.x[0], cpu.x[1], cpu.x[2]); return cpu.x[0]; };
      case "__memcpy_chk", "__memmove_chk" -> (cpu, s) -> {
        overflow(Long.compareUnsigned(cpu.x[2], cpu.x[3]) > 0, name);
        m.copy(cpu.x[0], cpu.x[1], cpu.x[2]);
        return cpu.x[0];
      };
      case "mempcpy" -> (cpu, s) -> { m.copy(cpu.x[0], cpu.x[1], cpu.x[2]); return cpu.x[0] + cpu.x[2]; };
      case "memset" -> (cpu, s) -> { m.fill(cpu.x[0], cpu.x[2], (int) cpu.x[1]); return cpu.x[0]; };
      case "__memset_chk" -> (cpu, s) -> {
        overflow(Long.compareUnsigned(cpu.x[2], cpu.x[3]) > 0, name);
        m.fill(cpu.x[0], cpu.x[2], (int) cpu.x[1]);
        return cpu.x[0];
      };
      case "bzero" -> (cpu, s) -> { m.fill(cpu.x[0], cpu.x[1], 0); return 0; };
      case "memcmp", "bcmp" -> (cpu, s) -> m.compare(cpu.x[0], cpu.x[1], cpu.x[2]);
      case "memchr" -> (cpu, s) -> {
        long max = cpu.x[2] < 0 ? Long.MAX_VALUE : cpu.x[2], at = m.find(cpu.x[0], (int) cpu.x[1], max);
        return at == max ? 0 : cpu.x[0] + at;
      };
      case "memrchr" -> (cpu, s) -> {
        for (long p = cpu.x[0] + cpu.x[2]; p-- > cpu.x[0];) if (at(p) == (cpu.x[1] & 255)) return p;
        return 0;
      };
      case "memmem" -> (cpu, s) -> search(cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3]);
      case "strlen", "__strlen_chk" -> (cpu, s) -> length(cpu.x[0]);
      case "strnlen" -> (cpu, s) -> m.find(cpu.x[0], 0, cpu.x[1] < 0 ? Long.MAX_VALUE : cpu.x[1]);
      case "strcmp", "strcoll" -> (cpu, s) -> compare(cpu.x[0], cpu.x[1], Long.MAX_VALUE, false);
      case "strncmp" -> (cpu, s) -> compare(cpu.x[0], cpu.x[1], cpu.x[2] < 0 ? Long.MAX_VALUE : cpu.x[2], false);
      case "strcasecmp" -> (cpu, s) -> compare(cpu.x[0], cpu.x[1], Long.MAX_VALUE, true);
      case "strncasecmp" -> (cpu, s) -> compare(cpu.x[0], cpu.x[1], cpu.x[2] < 0 ? Long.MAX_VALUE : cpu.x[2], true);
      case "strcpy", "__strcpy_chk", "stpcpy" -> (cpu, s) -> {
        long n = length(cpu.x[1]);
        overflow(name.startsWith("__") && Long.compareUnsigned(n + 1, cpu.x[2]) > 0, name);
        m.copy(cpu.x[0], cpu.x[1], n + 1);
        return name.equals("stpcpy") ? cpu.x[0] + n : cpu.x[0];
      };
      case "strncpy", "__strncpy_chk", "__strncpy_chk2" -> (cpu, s) -> {
        overflow(name.startsWith("__") && Long.compareUnsigned(cpu.x[2], cpu.x[3]) > 0, name);
        copyBounded(cpu.x[0], cpu.x[1], cpu.x[2]);
        return cpu.x[0];
      };
      case "strlcpy", "__strlcpy_chk" -> (cpu, s) -> {
        long n = length(cpu.x[1]);
        if (cpu.x[2] != 0) {
          long k = Math.min(n, cpu.x[2] - 1);
          m.copy(cpu.x[0], cpu.x[1], k);
          m.write(cpu.x[0] + k, 1, 0);
        }
        return n;
      };
      case "strcat", "__strcat_chk" -> (cpu, s) -> {
        long to = length(cpu.x[0]), n = length(cpu.x[1]);
        overflow(name.startsWith("__") && Long.compareUnsigned(to + n + 1, cpu.x[2]) > 0, name);
        m.copy(cpu.x[0] + to, cpu.x[1], n + 1);
        return cpu.x[0];
      };
      case "strncat", "__strncat_chk" -> (cpu, s) -> {
        long to = length(cpu.x[0]), n = m.find(cpu.x[1], 0, cpu.x[2] < 0 ? Long.MAX_VALUE : cpu.x[2]);
        overflow(name.startsWith("__") && Long.compareUnsigned(to + n + 1, cpu.x[3]) > 0, name);
        m.copy(cpu.x[0] + to, cpu.x[1], n);
        m.write(cpu.x[0] + to + n, 1, 0);
        return cpu.x[0];
      };
      case "strlcat" -> (cpu, s) -> {
        long to = m.find(cpu.x[0], 0, cpu.x[2]), n = length(cpu.x[1]);
        if (to < cpu.x[2]) {
          long k = Math.min(n, cpu.x[2] - to - 1);
          m.copy(cpu.x[0] + to, cpu.x[1], k);
          m.write(cpu.x[0] + to + k, 1, 0);
        }
        return to + n;
      };
      case "strdup" -> (cpu, s) -> {
        long n = length(cpu.x[0]) + 1, copy = m.allocate(n);
        m.copy(copy, cpu.x[0], n);
        return copy;
      };
      case "strndup" -> (cpu, s) -> {
        long n = m.find(cpu.x[0], 0, cpu.x[1] < 0 ? Long.MAX_VALUE : cpu.x[1]), copy = m.allocate(n + 1);
        m.copy(copy, cpu.x[0], n);
        return copy;
      };
      case "strchr", "__strchr_chk", "index", "strchrnul" -> (cpu, s) -> {
        int c = (int) cpu.x[1] & 255;
        for (long p = cpu.x[0]; ; p++) {
          int k = at(p);
          if (k == c) return p;
          if (k == 0) return name.equals("strchrnul") ? p : 0;
        }
      };
      case "strrchr", "__strrchr_chk", "rindex" -> (cpu, s) -> {
        for (long p = cpu.x[0] + length(cpu.x[0]); p >= cpu.x[0]; p--) if (at(p) == (cpu.x[1] & 255)) return p;
        return 0;
      };
      case "strstr" -> (cpu, s) -> search(cpu.x[0], length(cpu.x[0]), cpu.x[1], length(cpu.x[1]));
      case "strcasestr" -> (cpu, s) -> {
        long n = length(cpu.x[1]), end = cpu.x[0] + length(cpu.x[0]) - n;
        for (long p = cpu.x[0]; p <= end; p++) if (compare(p, cpu.x[1], n, true) == 0) return p;
        return 0;
      };
      case "strspn", "strcspn", "strpbrk" -> (cpu, s) -> {
        boolean[] set = set(cpu.x[1]);
        boolean accept = name.equals("strspn");
        long p = cpu.x[0];
        for (int c; (c = at(p)) != 0 && set[c] == accept;) p++;
        return !name.equals("strpbrk") ? p - cpu.x[0] : at(p) == 0 ? 0 : p;
      };
      case "strtok", "strtok_r" -> (cpu, s) -> {
        long save = name.equals("strtok_r") ? cpu.x[2] : s.strtok();
        long p = cpu.x[0] == 0 ? m.read(save, 8) : cpu.x[0];
        if (p == 0) return 0;
        boolean[] delimiter = set(cpu.x[1]);
        while (delimiter[at(p)]) p++;
        long start = p;
        int c;
        while ((c = at(p)) != 0 && !delimiter[c]) p++;
        if (c != 0) m.write(p++, 1, 0);
        m.write(save, 8, p);
        return start == p ? 0 : start;
      };
      case "strsep" -> (cpu, s) -> {
        long start = m.read(cpu.x[0], 8), p = start;
        if (start == 0) return 0;
        boolean[] delimiter = set(cpu.x[1]);
        int c;
        while ((c = at(p)) != 0 && !delimiter[c]) p++;
        if (c != 0) m.write(p, 1, 0);
        m.write(cpu.x[0], 8, c == 0 ? 0 : p + 1);
        return start;
      };
      case "strxfrm" -> (cpu, s) -> transform(cpu.x[0], cpu.x[1], cpu.x[2], 1);
      case "strerror" -> (cpu, s) -> libc.literal(ArmLibc.errorText((int) cpu.x[0]));
      case "strerror_r", "__gnu_strerror_r" -> (cpu, s) -> {
        boolean gnu = type.equals("__gnu_strerror_r");
        long c = cpu.x[2];
        if (gnu && (cpu.x[1] == 0 || c == 0)) return libc.literal("");
        if (c == 0) return 34;
        byte[] msg = ArmLibc.errorText((int) cpu.x[0]).getBytes(StandardCharsets.UTF_8);
        int n = c < 0 ? msg.length : (int) Math.min(msg.length, c - 1);
        m.put(cpu.x[1], msg, 0, n);
        m.write(cpu.x[1] + n, 1, 0);
        if (gnu) return cpu.x[1];
        return n == msg.length ? 0 : 34;
      };

      case "atoi" -> (cpu, s) -> (int) integer(cpu, cpu.x[0], 0, 10, false, false);
      case "atol", "atoll" -> (cpu, s) -> integer(cpu, cpu.x[0], 0, 10, false, false);
      case "strtol", "strtoll", "strtoimax" -> (cpu, s) -> integer(cpu, cpu.x[0], cpu.x[1], (int) cpu.x[2], false, false);
      case "strtoul", "strtoull", "strtoumax" -> (cpu, s) -> integer(cpu, cpu.x[0], cpu.x[1], (int) cpu.x[2], true, false);
      case "wcstol", "wcstoll" -> (cpu, s) -> integer(cpu, cpu.x[0], cpu.x[1], (int) cpu.x[2], false, true);
      case "wcstoul", "wcstoull" -> (cpu, s) -> integer(cpu, cpu.x[0], cpu.x[1], (int) cpu.x[2], true, true);
      case "atof" -> (cpu, s) -> ArmMath.result(cpu, real(cpu, cpu.x[0], 0, false), false);
      case "strtod", "wcstod" -> (cpu, s) -> ArmMath.result(cpu, real(cpu, cpu.x[0], cpu.x[1], name.startsWith("w")), false);
      case "strtof", "wcstof" -> (cpu, s) -> ArmMath.result(cpu, real(cpu, cpu.x[0], cpu.x[1], name.startsWith("w")), true);
      case "strtold", "wcstold" -> (cpu, s) -> quad(cpu, real(cpu, cpu.x[0], cpu.x[1], name.startsWith("w")));

      case "wcslen" -> (cpu, s) -> wideLength(cpu.x[0]);
      case "wcscmp", "wcscoll", "wcscasecmp" -> (cpu, s) -> compareWide(cpu.x[0], cpu.x[1], Long.MAX_VALUE, true, type.equals("wcscasecmp"));
      case "wcsncmp", "wcsncasecmp" -> (cpu, s) -> compareWide(cpu.x[0], cpu.x[1], cpu.x[2], true, type.equals("wcsncasecmp"));
      case "wmemcmp" -> (cpu, s) -> compareWide(cpu.x[0], cpu.x[1], cpu.x[2], false, false);
      case "wmemcpy", "wmemmove" -> (cpu, s) -> { m.copy(cpu.x[0], cpu.x[1], 4 * cpu.x[2]); return cpu.x[0]; };
      case "wmemset" -> (cpu, s) -> { for (long i = 0; i < cpu.x[2]; i++) m.write(cpu.x[0] + 4 * i, 4, cpu.x[1]); return cpu.x[0]; };
      case "wcscpy" -> (cpu, s) -> { m.copy(cpu.x[0], cpu.x[1], 4 * wideLength(cpu.x[1]) + 4); return cpu.x[0]; };
      case "wmemchr" -> (cpu, s) -> {
        for (long i = 0; i < cpu.x[2]; i++) if (wide(cpu.x[0] + 4 * i) == (int) cpu.x[1]) return cpu.x[0] + 4 * i;
        return 0;
      };
      case "wcschr" -> (cpu, s) -> {
        for (long p = cpu.x[0]; ; p += 4) {
          int c = wide(p);
          if (c == (int) cpu.x[1]) return p;
          if (c == 0) return 0;
        }
      };
      case "wcsxfrm" -> (cpu, s) -> transform(cpu.x[0], cpu.x[1], cpu.x[2], 4);
      case "btowc" -> (cpu, s) -> (int) cpu.x[0] >= 0 && (int) cpu.x[0] < 128 ? cpu.x[0] : -1;
      case "wctob" -> (cpu, s) -> (int) cpu.x[0] >= 0 && (int) cpu.x[0] < 128 ? cpu.x[0] : -1;
      case "mbtowc" -> (cpu, s) -> {
        if (cpu.x[1] == 0) return 0;
        long n = mbrtowc(cpu, cpu.x[0], cpu.x[1], cpu.x[2], 0);
        if (n == -2) libc.errno(cpu, 84);
        return n < 0 ? -1 : n;
      };
      case "mblen" -> (cpu, s) -> cpu.x[0] == 0 ? 0 : Math.max(-1, mbrtowc(cpu, 0, cpu.x[0], cpu.x[1], 0));
      // Independent default states after the thread's struct tm (TLS + 160 through 215).
      case "mbrtowc", "mbrtoc32" -> (cpu, s) -> mbrtowc(cpu, cpu.x[0], cpu.x[1], cpu.x[2],
          cpu.x[3] != 0 ? cpu.x[3] : cpu.tls + (type.equals("mbrtowc") ? 216 : 224));
      case "mbrtoc16" -> (cpu, s) -> decode(cpu, cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3] == 0 ? cpu.tls + 232 : cpu.x[3], true);
      case "c16rtomb" -> (cpu, s) -> c16rtomb(cpu, cpu.x[0], (char) cpu.x[1], cpu.x[2] == 0 ? cpu.tls + 240 : cpu.x[2]);
      case "mbrlen" -> (cpu, s) -> mbrtowc(cpu, 0, cpu.x[0], cpu.x[1], cpu.x[2] == 0 ? cpu.tls + 248 : cpu.x[2]);
      case "mbsinit" -> (cpu, s) -> cpu.x[0] == 0 || at(cpu.x[0]) == 0 ? 1 : 0;
      case "mbsrtowcs" -> (cpu, s) -> toWide(cpu, cpu.x[0], cpu.x[1], -1, cpu.x[2], cpu.x[3]);
      case "mbsnrtowcs" -> (cpu, s) -> toWide(cpu, cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3], cpu.x[4]);
      case "wcsrtombs" -> (cpu, s) -> fromWide(cpu, cpu.x[0], cpu.x[1], -1, cpu.x[2]);
      case "wcsnrtombs" -> (cpu, s) -> fromWide(cpu, cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3]);
      case "wcrtomb", "c32rtomb", "wctomb" -> (cpu, s) ->
          cpu.x[0] == 0 && type.equals("wctomb") ? 0 : wcrtomb(cpu, cpu.x[0], (int) cpu.x[1]);

      case "regcomp" -> (cpu, s) -> regcomp(cpu.x[0], cpu.x[1], (int) cpu.x[2]);
      case "regexec" -> (cpu, s) -> regexec(cpu.x[0], cpu.x[1], cpu.x[2], cpu.x[3], (int) cpu.x[4]);
      case "regfree" -> (cpu, s) -> { patterns.remove(cpu.x[0]); return 0; };
      case "regerror" -> (cpu, s) -> {
        String message = switch ((int) cpu.x[0]) {
          case 1 -> "No match";
          case 7 -> "Unbalanced brackets";
          case 8 -> "Unbalanced parentheses";
          case 11 -> "Invalid character range";
          default -> "Invalid regular expression";
        };
        byte[] text = message.getBytes(StandardCharsets.UTF_8);
        if (cpu.x[3] > 0) { m.put(cpu.x[2], Arrays.copyOf(text, (int) Math.min(text.length, cpu.x[3] - 1))); m.write(cpu.x[2] + Math.min(text.length, cpu.x[3] - 1), 1, 0); }
        return text.length + 1;
      };
      case "fnmatch" -> (cpu, s) -> glob(m.string(cpu.x[0], 65536), 0, m.string(cpu.x[1], 65536), 0, (int) cpu.x[2]) ? 0 : 1;
      default -> null;
    };
  }
}
