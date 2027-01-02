package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.math.BigDecimal;
import java.math.MathContext;
import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.BitSet;

/** The C formats of printf and scanf. */
final class ArmFormat {
  private ArmFormat() {}

  private static boolean digit(int c) { return c >= '0' && c <= '9'; }
  static boolean space(int c) { return c == ' ' || c >= 9 && c <= 13; }

  private static final class Pattern {
    final ArmMemory mem;
    final int step;
    long p;

    Pattern(ArmMemory mem, long p, boolean wide) {
      this.mem = mem;
      this.p = p;
      step = wide ? 4 : 1;
    }
    int peek() { return (int) mem.read(p, step); }
    int next() { int c = peek(); p += step; return c; }
  }

  static byte[] print(ArmMemory mem, long format, ArmArgs args, int errno) {
    return print(mem, format, args, errno, false);
  }

  static byte[] print(ArmMemory mem, long format, ArmArgs args, int errno, boolean wide) {
    Pattern pattern = new Pattern(mem, format, wide);
    int extra = 0; // UTF-8 bytes beyond the wchar_t count
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (;;) {
      int c = pattern.next();
      if (c == 0) return out.toByteArray();
      if (c != '%') {
        if (out.size() > 64 << 20) throw new IllegalArgumentException("ARM64 printf limit");
        if (wide && ArmStrings.invalidScalar(c)) return null;
        if (wide && c >= 128) {
          out.writeBytes(Character.toString(c).getBytes(StandardCharsets.UTF_8));
          extra += ArmStrings.utf8Bytes(c) - 1;
        } else out.write(c);
        continue;
      }
      boolean left = false, plus = false, blank = false, alternate = false, zero = false;
      for (;; ) {
        c = pattern.next();
        if (c == '-') left = true;
        else if (c == '+') plus = true;
        else if (c == ' ') blank = true;
        else if (c == '#') alternate = true;
        else if (c == '0') zero = true;
        else if (c != '\'') break;
      }
      int width = 0, precision = -1;
      if (c == '*') {
        width = (int) args.next();
        if (width < 0) { left = true; width = -width; }
        c = pattern.next();
      } else for (; digit(c); c = pattern.next()) width = Math.min(width * 10 + c - '0', 1 << 24);
      if (c == '.') {
        c = pattern.next();
        if (c == '*') { precision = Math.max(-1, (int) args.next()); c = pattern.next(); }
        else for (precision = 0; digit(c); c = pattern.next()) precision = Math.min(precision * 10 + c - '0', 1 << 24);
      }
      if (width > 1 << 23 || precision > 1 << 23) throw new IllegalArgumentException("ARM64 printf width");
      int size = 4;
      for (;; c = pattern.next()) {
        if (c == 'l' || c == 'j' || c == 'z' || c == 't' || c == 'q') size = 8;
        else if (c == 'L') size = 16;
        else if (c == 'h') size = size == 2 ? 1 : 2;
        else break;
      }
      byte[] body;
      int count = -1;
      String sign = "";
      switch (c) {
        case '%' -> { out.write('%'); continue; }
        case 'd', 'i', 'D', 'u', 'U', 'x', 'X', 'o', 'O', 'p' -> {
          long value = args.next();
          boolean signed = c == 'd' || c == 'i' || c == 'D';
          if (c == 'p') { size = 8; alternate = true; }
          if (size < 8) value = signed ? ArmCpu.signed(value, 8 * size) : value & ArmCpu.mask(8 * size);
          if (signed) { sign = value < 0 ? "-" : plus ? "+" : blank ? " " : ""; if (value < 0) value = -value; }
          String text = c == 'x' || c == 'X' || c == 'p' ? Long.toHexString(value)
              : c == 'o' || c == 'O' ? Long.toOctalString(value) : Long.toUnsignedString(value);
          if (c == 'X') text = text.toUpperCase(java.util.Locale.ROOT);
          if (value == 0 && precision == 0) text = "";
          if (precision > text.length()) text = "0".repeat(precision - text.length()) + text;
          if (alternate && c == 'o' && !text.startsWith("0")) text = "0" + text;
          if (alternate && (value != 0 || c == 'p')) sign = c == 'X' ? "0X" : c == 'x' || c == 'p' ? "0x" : sign;
          if (precision >= 0) zero = false;
          body = text.getBytes(StandardCharsets.ISO_8859_1);
        }
        case 'c', 'C' -> {
          int value = (int) args.next();
          if (wide) {
            if (size == 8 || c == 'C' ? ArmStrings.invalidScalar(value) : (value & 255) >= 128) return null;
            count = 1;
          }
          body = size == 8 || c == 'C' ? Character.toString(value).getBytes(StandardCharsets.UTF_8) : new byte[]{(byte) value};
          zero = false;
        }
        case 's', 'S' -> {
          long at = args.next();
          zero = false;
          if (at == 0) body = "(null)".getBytes(StandardCharsets.UTF_8);
          else if (size == 8 || c == 'S') {
            StringBuilder text = new StringBuilder();
            int used = 0;
            while (precision < 0 || used < precision) {
              int cp = (int) mem.read(at, 4);
              if (cp == 0) break;
              if (used > 64 << 20) throw new IllegalArgumentException("ARM64 printf limit");
              if (wide && ArmStrings.invalidScalar(cp)) return null;
              int units = wide ? 1 : ArmStrings.utf8Bytes(cp);
              if (precision >= 0 && used + units > precision) break;
              text.appendCodePoint(cp);
              used += units;
              at += 4;
            }
            if (wide) count = used;
            body = text.toString().getBytes(StandardCharsets.UTF_8);
          } else if (wide) {
            // A narrow string can end at the precision, with no terminator to read.
            long end = at;
            for (count = 0; precision < 0 || count < precision; count++) {
              if (end - at > 64 << 20) throw new IllegalArgumentException("ARM64 printf limit");
              int first = (int) mem.read(end, 1);
              if (first == 0) break;
              int n = ArmStrings.utf8Length(first);
              if (ArmStrings.utf8Scalar(mem, end, first, n) < 0) return null;
              end += n;
            }
            body = mem.get(at, ArmLibc.size(end - at));
          } else body = mem.get(at, ArmLibc.size(mem.find(at, 0, precision < 0 ? 64L << 20 : precision)));
          if (at == 0 && precision >= 0 && body.length > precision) body = Arrays.copyOf(body, precision);
          if (wide && count < 0) count = characters(body);
        }
        case 'm' -> body = ArmLibc.errorText(errno).getBytes(StandardCharsets.UTF_8);
        case 'e', 'E', 'f', 'F', 'g', 'G', 'a', 'A' -> {
          double value = size == 16 ? args.quad() : args.real();
          if (Double.doubleToRawLongBits(value) < 0 && !Double.isNaN(value)) sign = "-"; else sign = plus ? "+" : blank ? " " : "";
          value = Math.abs(value);
          String text;
          if (Double.isNaN(value) || Double.isInfinite(value)) {
            text = Double.isNaN(value) ? "nan" : "inf";
            zero = false;
          } else text = real(value, c | 32, precision, alternate);
          if (c < 'a') text = text.toUpperCase(java.util.Locale.ROOT);
          if (text.startsWith("0x") || text.startsWith("0X")) { sign += text.substring(0, 2); text = text.substring(2); }
          body = text.getBytes(StandardCharsets.ISO_8859_1);
        }
        case 'n' -> { mem.write(args.next(), Math.min(size, 8), out.size() - extra); continue; }
        default -> throw new UnsupportedOperationException("ARM64 printf %" + (char) c);
      }
      if (count < 0) count = body.length;
      extra += body.length - count;
      int pad = width - sign.length() - count;
      if (!left && !zero) for (; pad > 0; pad--) out.write(' ');
      out.writeBytes(sign.getBytes(StandardCharsets.ISO_8859_1));
      if (!left) for (; pad > 0; pad--) out.write('0');
      out.writeBytes(body);
      for (; pad > 0; pad--) out.write(' ');
      if (out.size() > 64 << 20) throw new IllegalArgumentException("ARM64 printf limit");
    }
  }

  static int characters(byte[] utf8) {
    int count = 0;
    for (byte b : utf8) if ((b & 0xc0) != 0x80) count++;
    return count;
  }

  private static String exponent(BigDecimal value, int precision, boolean point) {
    BigDecimal r = value.round(new MathContext(precision + 1, RoundingMode.HALF_EVEN));
    String digits = r.unscaledValue().toString();
    int exp = value.signum() == 0 ? 0 : digits.length() - 1 - r.scale();
    digits = digits.length() > precision ? digits.substring(0, precision + 1) : digits + "0".repeat(precision + 1 - digits.length());
    return digits.charAt(0) + (precision > 0 || point ? "." : "") + digits.substring(1)
        + (exp < 0 ? "e-" : "e+") + (Math.abs(exp) < 10 ? "0" : "") + Math.abs(exp);
  }

  private static String real(double value, int kind, int precision, boolean alternate) {
    if (kind == 'a') {
      String text = Double.toHexString(value); // 0x1.8p1, with a sign on the exponent in C
      int p = text.indexOf('p');
      String digits = text.substring(4, p), exp = text.substring(p + 1);
      if (digits.equals("0")) digits = "";
      if (precision >= 0 && digits.length() > precision) {
        long bits = Double.doubleToRawLongBits(value), drop = 52 - 4L * precision;
        double rounded = Double.longBitsToDouble(bits + (1L << drop - 1) & -(1L << drop));
        return real(rounded, kind, precision, alternate);
      }
      if (precision > digits.length()) digits += "0".repeat(precision - digits.length());
      return text.substring(0, 3) + (digits.isEmpty() && !alternate ? "" : ".") + digits + "p" + (exp.startsWith("-") ? "" : "+") + exp;
    }
    if (precision < 0) precision = 6;
    BigDecimal exact = new BigDecimal(value);
    if (kind == 'e') return exponent(exact, precision, alternate);
    if (kind == 'f') return exact.setScale(precision, RoundingMode.HALF_EVEN).toPlainString() + (alternate && precision == 0 ? "." : "");
    if (precision == 0) precision = 1;
    String e = exponent(exact, precision - 1, alternate);
    int exp = Integer.parseInt(e.substring(e.indexOf('e') + 1).replace("+", ""));
    String text = exp < -4 || exp >= precision ? e.substring(0, e.indexOf('e'))
        : exact.setScale(precision - 1 - exp, RoundingMode.HALF_EVEN).toPlainString();
    if (!alternate && text.contains(".")) text = text.replaceAll("\\.?0+$", "");
    return exp < -4 || exp >= precision ? text + e.substring(e.indexOf('e')) : text;
  }

  // -- Input

  interface Input {
    int peek(); // -1 at the end
    void advance();
  }

  /** Bytes consumed by a number at the start of {@code text}, which may be 0. It has no leading space. */
  static int realLength(String s) {
    int i = 0, n = s.length();
    if (i < n && (s.charAt(i) == '+' || s.charAt(i) == '-')) i++;
    String rest = s.substring(i).toLowerCase(java.util.Locale.ROOT);
    if (rest.startsWith("infinity")) return i + 8;
    if (rest.startsWith("inf")) return i + 3;
    if (rest.startsWith("nan")) {
      int close = rest.startsWith("nan(") ? rest.indexOf(')') : -1;
      return close > 0 && rest.substring(4, close).matches("[a-z0-9_]*") ? i + close + 1 : i + 3;
    }
    boolean hex = rest.startsWith("0x") && rest.length() > 2
        && (Character.digit(rest.charAt(2), 16) >= 0 || rest.charAt(2) == '.' && rest.length() > 3 && Character.digit(rest.charAt(3), 16) >= 0);
    if (hex) i += 2;
    int digits = 0;
    boolean point = false;
    for (; i < n; i++) {
      char c = s.charAt(i);
      if (c == '.' && !point) point = true;
      else if (c < 128 && Character.digit(c, hex ? 16 : 10) >= 0) digits++;
      else break;
    }
    if (digits == 0) return 0;
    int end = i;
    if (i < n && (s.charAt(i) | 32) == (hex ? 'p' : 'e')) {
      i++;
      if (i < n && (s.charAt(i) == '+' || s.charAt(i) == '-')) i++;
      int start = i;
      while (i < n && digit(s.charAt(i))) i++;
      if (i > start) end = i;
    }
    return end;
  }

  static double parse(String s) {
    String t = s.toLowerCase(java.util.Locale.ROOT);
    boolean negative = t.startsWith("-");
    if (negative || t.startsWith("+")) t = t.substring(1);
    double value = t.startsWith("inf") ? Double.POSITIVE_INFINITY : t.startsWith("nan") ? Double.NaN
        : Double.parseDouble(t.startsWith("0x") && !t.contains("p") ? t + "p0" : t);
    return negative ? -value : value;
  }

  private static boolean space(int c, boolean wide) { return wide ? ArmStrings.is("space", c) : space(c); }

  static int scan(ArmMemory mem, Input in, long format, ArmArgs args) {
    return scan(mem, in, format, args, false);
  }

  static int scan(ArmMemory mem, Input in, long format, ArmArgs args, boolean wide) {
    Pattern pattern = new Pattern(mem, format, wide);
    int assigned = 0, consumed = 0;
    for (;;) {
      int c = pattern.next();
      if (c == 0) return assigned;
      if (space(c, wide)) { while (space(in.peek(), wide)) { in.advance(); consumed++; } continue; }
      if (c != '%') {
        if (in.peek() != c) return in.peek() < 0 && assigned == 0 ? -1 : assigned;
        in.advance();
        consumed++;
        continue;
      }
      c = pattern.next();
      boolean skip = c == '*';
      if (skip) c = pattern.next();
      int width = 0, size = 4;
      for (; digit(c); c = pattern.next()) width = Math.min(1 << 24, width * 10 + c - '0');
      if (width == 0) width = Integer.MAX_VALUE;
      for (;; c = pattern.next()) {
        if (c == 'l' || c == 'j' || c == 'z' || c == 't' || c == 'q') size = 8;
        else if (c == 'L') size = 16;
        else if (c == 'h') size = size == 2 ? 1 : 2;
        else break;
      }
      if (c == 'C' || c == 'S') { size = 8; c |= 32; }
      if (c == 'c' && width == Integer.MAX_VALUE) width = 1;
      if (c == 'n') { if (!skip) mem.write(args.next(), Math.min(8, size), consumed); continue; }
      if (c != 'c' && c != '[') while (space(in.peek(), wide)) { in.advance(); consumed++; }
      if (in.peek() < 0) return assigned == 0 ? -1 : assigned;
      if (c == '%') {
        if (in.peek() != '%') return assigned;
        in.advance();
        consumed++;
        continue;
      }
      BitSet set = null;
      if (c == '[') {
        c = pattern.next();
        boolean negate = c == '^';
        if (negate) c = pattern.next();
        set = new BitSet();
        for (boolean first = true; first || c != ']'; first = false) {
          if (c == 0 || !Character.isValidCodePoint(c)) return assigned;
          int next = pattern.next();
          if (next == '-' && pattern.peek() != ']') {
            int high = pattern.next();
            if (!Character.isValidCodePoint(high) || high < c) return assigned;
            set.set(c, high + 1);
            next = pattern.next();
          } else set.set(c);
          c = next;
        }
        if (negate) set.flip(0, wide ? Character.MAX_CODE_POINT + 1 : 256);
        c = '[';
      }
      if (c == 's' || c == 'c' || c == '[') {
        long to = skip ? 0 : args.next();
        int n = 0, unit = size == 8 ? 4 : 1;
        for (int k; n < width && (k = in.peek()) >= 0 && (c == 'c' || (c == 's' ? !space(k, wide) : set.get(k))); n++) {
          in.advance();
          consumed++;
          if (!wide && unit == 4 && k >= 128) {
            int more = ArmStrings.utf8Length(k) - 1;
            if (more < 0) return assigned;
            k &= 0x3f >> more;
            for (int j = 0; j < more; j++) {
              int next = in.peek();
              if ((next & 0xc0) != 0x80) return assigned;
              k = k << 6 | next & 63;
              in.advance();
              consumed++;
            }
            if (ArmStrings.utf8Bytes(k) != more + 1 || ArmStrings.invalidScalar(k)) return assigned;
          }
          if (skip) continue;
          if (wide && unit == 1 && k >= 128) {
            byte[] encoded = Character.toString(k).getBytes(StandardCharsets.UTF_8);
            mem.put(to, encoded);
            to += encoded.length;
          } else {
            mem.write(to, unit, k);
            to += unit;
          }
        }
        if (n == 0 || c == 'c' && n < width) return assigned;
        if (!skip && c != 'c') mem.write(to, unit, 0);
      } else if ("diuxXop".indexOf(c) >= 0) {
        int base = c == 'i' ? 0 : c == 'x' || c == 'X' || c == 'p' ? 16 : c == 'o' ? 8 : 10, digits = 0, n = 0;
        boolean negative = in.peek() == '-';
        if (negative || in.peek() == '+') { in.advance(); n++; }
        long value = 0;
        if (in.peek() == '0' && n < width) {
          in.advance(); n++; digits++;
          if ((base == 0 || base == 16) && (in.peek() | 32) == 'x' && n < width) { in.advance(); n++; base = 16; digits = 0; }
          else if (base == 0) base = 8;
        } else if (base == 0) base = 10;
        for (int d; n < width && in.peek() >= 0 && (d = Character.digit(in.peek(), base)) >= 0; n++, digits++) {
          value = value * base + d;
          in.advance();
        }
        consumed += n;
        if (digits == 0) return assigned;
        if (!skip) mem.write(args.next(), c == 'p' ? 8 : Math.min(8, size), negative ? -value : value);
      } else if ("aAeEfFgG".indexOf(c) >= 0) {
        StringBuilder text = new StringBuilder();
        while (text.length() < width && in.peek() >= 0) { // the longest prefix of a number
          int k = in.peek();
          if (!(Character.isLetterOrDigit(k) || k == '.' || k == '+' || k == '-')) break;
          if ((k == '+' || k == '-') && text.length() > 0 && "eEpP".indexOf(text.charAt(text.length() - 1)) < 0) break;
          if (k == '.' && text.indexOf(".") >= 0) break;
          text.append((char) k);
          if (realLength(text.toString()) < text.length() && realLength(text + "0") < text.length() + 1
              && !"infinity".startsWith(text.toString().toLowerCase(java.util.Locale.ROOT).replaceFirst("^[+-]", ""))
              && !"nan".startsWith(text.toString().toLowerCase(java.util.Locale.ROOT).replaceFirst("^[+-]", ""))
              && !text.toString().matches("[+-]?0[xX]")) {
            text.setLength(text.length() - 1);
            break;
          }
          in.advance();
        }
        consumed += text.length();
        int n = realLength(text.toString());
        if (n == 0) return assigned;
        double value = parse(text.substring(0, n));
        if (!skip) {
          long to = args.next();
          if (size == 4) mem.write(to, 4, Float.floatToRawIntBits((float) value));
          else if (size == 8) mem.write(to, 8, Double.doubleToRawLongBits(value));
          else { mem.write(to, 8, ArmArgs.toQuadLow(value)); mem.write(to + 8, 8, ArmArgs.toQuadHigh(value)); }
        }
      } else throw new UnsupportedOperationException("ARM64 scanf %" + (char) c);
      if (!skip) assigned++;
    }
  }
}
