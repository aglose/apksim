package com.android.internal;

import android.graphics.Path;

/** A path from the text of a pathData attribute. */
public final class PathText {
  private final String s;
  private int at;
  private PathText(String s) { this.s = s; }

  public static Path read(String text) {
    Path p = new Path();
    PathText r = new PathText(text);
    char c = 0;
    float x = 0, y = 0, sx = 0, sy = 0, cx = 0, cy = 0;
    char last = 0;
    while (r.more()) {
      if (Character.isLetter(r.s.charAt(r.at))) c = r.s.charAt(r.at++);
      else if (c == 0) throw new IllegalArgumentException(text);
      boolean rel = Character.isLowerCase(c);
      float ox = rel ? x : 0, oy = rel ? y : 0;
      switch (Character.toUpperCase(c)) {
        case 'M': x = ox + r.n(); y = oy + r.n(); p.moveTo(x, y); sx = x; sy = y; c = rel ? 'l' : 'L'; last = 0; continue;
        case 'L': x = ox + r.n(); y = oy + r.n(); p.lineTo(x, y); break;
        case 'H': x = ox + r.n(); p.lineTo(x, y); break;
        case 'V': y = oy + r.n(); p.lineTo(x, y); break;
        case 'C': case 'S': {
          boolean smooth = Character.toUpperCase(c) == 'S';
          float ax = smooth ? last == 'C' ? 2 * x - cx : x : ox + r.n(), ay = smooth ? last == 'C' ? 2 * y - cy : y : oy + r.n();
          cx = ox + r.n(); cy = oy + r.n(); x = ox + r.n(); y = oy + r.n();
          p.cubicTo(ax, ay, cx, cy, x, y);
          last = 'C';
          continue;
        }
        case 'Q': case 'T': {
          boolean smooth = Character.toUpperCase(c) == 'T';
          float ax = smooth ? last == 'Q' ? 2 * x - cx : x : ox + r.n(), ay = smooth ? last == 'Q' ? 2 * y - cy : y : oy + r.n();
          cx = ax; cy = ay; x = ox + r.n(); y = oy + r.n();
          p.quadTo(ax, ay, x, y);
          last = 'Q';
          continue;
        }
        case 'Z': p.close(); x = sx; y = sy; break;
        default: throw new UnsupportedOperationException("path command " + c);
      }
      last = 0;
    }
    return p;
  }
  private boolean more() { while (at < s.length() && (s.charAt(at) == ',' || Character.isWhitespace(s.charAt(at)))) at++; return at < s.length(); }
  private float n() {
    if (!more()) throw new IllegalArgumentException(s);
    int from = at;
    boolean dot = false;
    for (; at < s.length(); at++) {
      char c = s.charAt(at);
      boolean e = at > from && (s.charAt(at - 1) == 'e' || s.charAt(at - 1) == 'E');
      if (Character.isDigit(c) || c == 'e' || c == 'E' || (c == '-' || c == '+') && (at == from || e)) continue;
      if (c == '.' && !dot) { dot = true; continue; }
      break;
    }
    return Float.parseFloat(s.substring(from, at));
  }
}
