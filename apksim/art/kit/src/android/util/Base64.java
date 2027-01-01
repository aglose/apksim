package android.util;

import java.nio.charset.StandardCharsets;

public class Base64 {
  public static final int DEFAULT = 0, NO_PADDING = 1, NO_WRAP = 2, CRLF = 4, URL_SAFE = 8, NO_CLOSE = 16;
  private static final int LINE = 57; // bytes in a line of 76 characters

  private Base64() {}

  public static String encodeToString(byte[] input, int flags) { return new String(encode(input, flags), StandardCharsets.US_ASCII); }
  public static String encodeToString(byte[] input, int offset, int length, int flags) {
    return new String(encode(input, offset, length, flags), StandardCharsets.US_ASCII);
  }
  public static byte[] encode(byte[] input, int flags) { return encode(input, 0, input.length, flags); }

  public static byte[] encode(byte[] input, int offset, int length, int flags) {
    java.util.Base64.Encoder encoder = (flags & URL_SAFE) != 0 ? java.util.Base64.getUrlEncoder() : java.util.Base64.getEncoder();
    if ((flags & NO_PADDING) != 0) encoder = encoder.withoutPadding();
    byte[] plain = offset == 0 && length == input.length ? input : java.util.Arrays.copyOfRange(input, offset, offset + length);
    byte[] all = encoder.encode(plain);
    if ((flags & NO_WRAP) != 0 || length == 0) return all;
    // Unlike java.util's MIME encoder, every line ends with a break, the last one too.
    byte[] end = (flags & CRLF) != 0 ? new byte[]{'\r', '\n'} : new byte[]{'\n'};
    int width = LINE / 3 * 4, lines = (all.length + width - 1) / width, at = 0;
    byte[] out = new byte[all.length + lines * end.length];
    for (int from = 0; from < all.length; from += width) {
      int n = Math.min(width, all.length - from);
      System.arraycopy(all, from, out, at, n);
      System.arraycopy(end, 0, out, at + n, end.length);
      at += n + end.length;
    }
    return out;
  }

  public static byte[] decode(String text, int flags) { return decode(text.getBytes(StandardCharsets.UTF_8), flags); }
  public static byte[] decode(byte[] input, int flags) { return decode(input, 0, input.length, flags); }

  /** Skips characters outside the alphabet. Padding may be missing, but not wrong. */
  public static byte[] decode(byte[] input, int offset, int length, int flags) {
    boolean url = (flags & URL_SAFE) != 0;
    byte[] clean = new byte[length];
    int n = 0, padding = 0;
    for (int i = offset; i < offset + length; i++) {
      int c = input[i];
      boolean letter = c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || (url ? c == '-' || c == '_' : c == '+' || c == '/');
      if (c == '=') padding++;
      else if (letter) {
        if (padding > 0) throw new IllegalArgumentException("bad base-64");
        clean[n++] = (byte) c;
      }
    }
    int rest = n % 4;
    if (rest == 1 || padding > 0 && padding != (4 - rest) % 4) throw new IllegalArgumentException("bad base-64");
    byte[] exact = java.util.Arrays.copyOf(clean, n);
    int bits = rest == 0 ? 0 : value(exact[n - 1], url) & (rest == 2 ? 15 : 3);
    if (bits != 0) exact[n - 1] = letter(value(exact[n - 1], url) & ~(rest == 2 ? 15 : 3), url); // unused bits are ignored
    return (url ? java.util.Base64.getUrlDecoder() : java.util.Base64.getDecoder()).decode(exact);
  }
  private static final String LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
  private static int value(byte c, boolean url) { return (LETTERS + (url ? "-_" : "+/")).indexOf(c); }
  private static byte letter(int value, boolean url) { return (byte) (LETTERS + (url ? "-_" : "+/")).charAt(value); }
}
