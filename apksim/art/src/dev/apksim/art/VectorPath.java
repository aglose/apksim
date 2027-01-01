package dev.apksim.art;

import java.awt.geom.Path2D;
import java.util.regex.*;

/** Parse VectorDrawable pathData, whose command syntax follows SVG. */
final class VectorPath {
  private static final Pattern NUMBER = Pattern.compile("[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?");
  private final String data;
  private final Matcher number;
  private int pos;

  private VectorPath(String data) {
    this.data = data;
    number = NUMBER.matcher(data);
  }

  private boolean more() {
    while (pos < data.length() && (data.charAt(pos) == ',' || Character.isWhitespace(data.charAt(pos)))) pos++;
    return pos < data.length();
  }

  private double next() {
    if (!more() || !number.region(pos, data.length()).lookingAt()) throw new IllegalArgumentException("bad vector coordinate");
    pos = number.end();
    double n = Double.parseDouble(number.group());
    if (!Double.isFinite(n)) throw new IllegalArgumentException("invalid vector coordinate");
    return n;
  }

  // SVG endpoint-to-center conversion in the unit ellipse's coordinate system.
  private static void arc(Path2D out, double x, double y, double rx, double ry, double angle,
                          boolean large, boolean sweep, double endX, double endY) {
    if (x == endX && y == endY) return;
    if (rx == 0 || ry == 0) { out.lineTo(endX, endY); return; }
    rx = Math.abs(rx);
    ry = Math.abs(ry);
    double theta = Math.toRadians(angle % 360), cos = Math.cos(theta), sin = Math.sin(theta);
    double dx = (x - endX) / 2, dy = (y - endY) / 2;
    double u = (cos * dx + sin * dy) / rx, v = (-sin * dx + cos * dy) / ry;
    double scale = Math.max(1, Math.hypot(u, v));
    rx *= scale;
    ry *= scale;
    u /= scale;
    v /= scale;
    double k = (large == sweep ? -1 : 1) * Math.sqrt(Math.max(0, 1 / (u*u + v*v) - 1));
    double ox = k * v, oy = -k * u;
    double cx = (x + endX) / 2 + cos * rx * ox - sin * ry * oy;
    double cy = (y + endY) / 2 + sin * rx * ox + cos * ry * oy;
    double start = Math.atan2(v - oy, u - ox);
    double delta = Math.atan2(-v - oy, -u - ox) - start;
    if (sweep && delta < 0) delta += 2 * Math.PI;
    if (!sweep && delta > 0) delta -= 2 * Math.PI;
    var transform = java.awt.geom.AffineTransform.getTranslateInstance(cx, cy);
    transform.rotate(theta);
    transform.scale(rx, ry);
    var ellipse = new java.awt.geom.Arc2D.Double(-1, -1, 2, 2, -Math.toDegrees(start), -Math.toDegrees(delta),
        java.awt.geom.Arc2D.OPEN);
    out.append(ellipse.getPathIterator(transform), true);
  }

  /** One command letter with all the coordinates written after it. */
  record Node(char command, double[] args) {}

  static java.util.List<Node> nodes(String data) {
    VectorPath p = new VectorPath(data);
    java.util.List<Node> out = new java.util.ArrayList<>();
    while (p.more()) {
      char command = data.charAt(p.pos);
      if ("MmLlHhVvCcSsQqTtAaZz".indexOf(command) < 0) throw new UnsupportedOperationException("vector path command " + command);
      p.pos++;
      double[] args = new double[8];
      int n = 0;
      while (p.more() && !Character.isLetter(data.charAt(p.pos))) {
        if (n == args.length) args = java.util.Arrays.copyOf(args, 2 * n);
        args[n++] = p.next();
      }
      if (n > 1 << 18 || out.size() > 65536) throw new IllegalArgumentException("vector path too large");
      out.add(new Node(command, java.util.Arrays.copyOf(args, n)));
    }
    return out;
  }

  static boolean alike(java.util.List<Node> a, java.util.List<Node> b) {
    if (a.size() != b.size()) return false;
    for (int i = 0; i < a.size(); i++)
      if (a.get(i).command != b.get(i).command || a.get(i).args.length != b.get(i).args.length) return false;
    return true;
  }

  /** A shape between two that are {@link #alike}. */
  static java.util.List<Node> between(java.util.List<Node> a, java.util.List<Node> b, double t) {
    java.util.List<Node> out = new java.util.ArrayList<>(a.size());
    for (int i = 0; i < a.size(); i++) {
      double[] from = a.get(i).args, to = b.get(i).args, mid = new double[from.length];
      for (int j = 0; j < mid.length; j++) mid[j] = from[j] + (to[j] - from[j]) * t;
      out.add(new Node(a.get(i).command, mid));
    }
    return out;
  }

  static Path2D parse(String data) { return build(nodes(data)); }

  private static final String COUNTED = "MLHVCSQTAZ";
  private static final int[] COUNTS = {2, 2, 1, 1, 6, 4, 4, 2, 7, 0};

  static Path2D build(java.util.List<Node> nodes) {
    Path2D.Double result = new Path2D.Double();
    char prev = 0;
    double x = 0, y = 0, startX = 0, startY = 0, cx = 0, cy = 0;
    for (Node node : nodes) {
      char command = node.command;
      double[] a = node.args;
      int count = COUNTS[COUNTED.indexOf(Character.toUpperCase(command))];
      if (count > 0 && a.length == 0) continue; // a command without numbers draws nothing
      if (count > 0 && a.length % count != 0) throw new IllegalArgumentException("bad vector coordinates after " + command);
      for (int i = 0; i == 0 || i < a.length; i += Math.max(1, count)) {
        boolean relative = Character.isLowerCase(command);
        double dx = relative ? x : 0, dy = relative ? y : 0;
        char current = Character.toUpperCase(command);
        if (result.getCurrentPoint() == null && current != 'M') result.moveTo(x, y);
        switch (current) {
          case 'M' -> {
            result.moveTo(startX = x = dx + a[i], startY = y = dy + a[i + 1]);
            command = relative ? 'l' : 'L';
          }
          case 'A' -> {
            double endX = dx + a[i + 5], endY = dy + a[i + 6];
            arc(result, x, y, a[i], a[i + 1], a[i + 2], a[i + 3] != 0, a[i + 4] != 0, endX, endY);
            x = endX;
            y = endY;
          }
          case 'L' -> result.lineTo(x = dx + a[i], y = dy + a[i + 1]);
          case 'H' -> result.lineTo(x = dx + a[i], y);
          case 'V' -> result.lineTo(x, y = dy + a[i]);
          case 'Z' -> { result.closePath(); x = startX; y = startY; }
          case 'C', 'S' -> {
            boolean reflect = prev == 'C' || prev == 'S';
            int k = current == 'C' ? i + 2 : i;
            double ax = current == 'C' ? dx + a[i] : reflect ? 2 * x - cx : x;
            double ay = current == 'C' ? dy + a[i + 1] : reflect ? 2 * y - cy : y;
            result.curveTo(ax, ay, cx = dx + a[k], cy = dy + a[k + 1], x = dx + a[k + 2], y = dy + a[k + 3]);
          }
          default -> {
            boolean reflect = prev == 'Q' || prev == 'T';
            int k = current == 'Q' ? i + 2 : i;
            cx = current == 'Q' ? dx + a[i] : reflect ? 2 * x - cx : x;
            cy = current == 'Q' ? dy + a[i + 1] : reflect ? 2 * y - cy : y;
            result.quadTo(cx, cy, x = dx + a[k], y = dy + a[k + 1]);
          }
        }
        prev = current;
      }
    }
    return result;
  }
}
