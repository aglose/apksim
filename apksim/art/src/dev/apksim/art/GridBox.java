package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** android.widget.GridLayout. Tracks take the size of their widest cell, and weights share what is left. */
final class GridBox extends Group {
  static final String SPEC = "Landroid/widget/GridLayout$Spec;", ALIGN = "Landroid/widget/GridLayout$Alignment;";
  static final int UNDEFINED = Integer.MIN_VALUE;
  private int orientation, columns = UNDEFINED, rows = UNDEFINED, alignMode = 1;
  private boolean defaultMargins, rowOrder = true, columnOrder = true;
  private int[] across = {}, down = {};

  GridBox(Vm vm, Obj peer) { super(vm, peer); }

  /** A cell's place on one axis. Alignment is one of the names of GridLayout's constants, or null for the default. */
  static final class Spec implements Hosts.Attached {
    private final Obj peer;
    int start = UNDEFINED, size = 1;
    float weight;
    String align;
    Spec(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
  }
  static Spec spec(Vm vm, int start, int size, Obj align, float weight) {
    Obj peer = vm.allocate(SPEC);
    Spec s = new Spec(vm, peer);
    peer.data = s;
    s.start = start;
    s.size = size;
    s.align = align == null ? null : (String) align.data;
    s.weight = weight;
    return s;
  }
  static Spec spec(Vm vm, int start) { return spec(vm, start, 1, null, 0); }
  static Spec spec(Vm vm, int start, int size) { return spec(vm, start, size, null, 0); }
  static Spec spec(Vm vm, int start, float weight) { return spec(vm, start, 1, null, weight); }
  static Spec spec(Vm vm, int start, int size, float weight) { return spec(vm, start, size, null, weight); }
  static Spec spec(Vm vm, int start, Obj align) { return spec(vm, start, 1, align, 0); }
  static Spec spec(Vm vm, int start, Obj align, float weight) { return spec(vm, start, 1, align, weight); }
  static Spec spec(Vm vm, int start, int size, Obj align) { return spec(vm, start, size, align, 0); }

  static final class Params extends Lp.Margin {
    public Spec rowSpec, columnSpec;
    int gravity = -1;
    Params(Vm vm, Obj peer) { super(vm, peer); width = height = WRAP; }
    @Override void init() { width = height = WRAP; specs(); setMargins(UNDEFINED, UNDEFINED, UNDEFINED, UNDEFINED); }
    /** (Spec, Spec) or (Context, AttributeSet). */
    @Override void init(Obj row, Obj column) {
      if (!row.type.equals(SPEC)) { super.init(row, column); return; }
      init();
      rowSpec = (Spec) row.data;
      columnSpec = (Spec) column.data;
    }
    void init(Params src) { init((Margin) src); rowSpec = src.rowSpec; columnSpec = src.columnSpec; }
    @Override void init(Lp src) { super.init(src); setMargins(0, 0, 0, 0); specs(); }
    @Override void init(Margin src) { super.init(src); specs(); }
    private void specs() { if (rowSpec == null) rowSpec = spec(vm, UNDEFINED); if (columnSpec == null) columnSpec = spec(vm, UNDEFINED); }
    @Override void read(Attrs a, boolean required) {
      super.read(a, false);
      if (!a.has(A.layout_margin) && !a.has(A.layout_marginHorizontal)) { if (!a.has(A.layout_marginLeft) && !a.has(A.layout_marginStart)) leftMargin = UNDEFINED; if (!a.has(A.layout_marginRight) && !a.has(A.layout_marginEnd)) rightMargin = UNDEFINED; }
      if (!a.has(A.layout_margin) && !a.has(A.layout_marginVertical)) { if (!a.has(A.layout_marginTop)) topMargin = UNDEFINED; if (!a.has(A.layout_marginBottom)) bottomMargin = UNDEFINED; }
      width = a.size(A.layout_width, WRAP);
      height = a.size(A.layout_height, WRAP);
      setGravity(a.i(A.layout_gravity, 0));
      columnSpec.start = a.i(A.layout_column, UNDEFINED);
      columnSpec.size = a.i(A.layout_columnSpan, 1);
      columnSpec.weight = a.f(A.layout_columnWeight, 0);
      rowSpec.start = a.i(A.layout_row, UNDEFINED);
      rowSpec.size = a.i(A.layout_rowSpan, 1);
      rowSpec.weight = a.f(A.layout_rowWeight, 0);
    }
    void setGravity(int g) {
      specs();
      Spec c = spec(vm, columnSpec.start, columnSpec.size, null, columnSpec.weight), r = spec(vm, rowSpec.start, rowSpec.size, null, rowSpec.weight);
      // Only the absolute side counts here: "end" is the right in a right-to-left layout too.
      c.align = switch (g & 7) { case 3 -> "LEFT"; case 5 -> "RIGHT"; case 7 -> "FILL"; case 1 -> "CENTER"; default -> null; };
      r.align = switch (g & 0x70) { case 0x30 -> "TOP"; case 0x50 -> "BOTTOM"; case 0x10 -> "CENTER"; case 0x70 -> "FILL"; default -> null; };
      columnSpec = c;
      rowSpec = r;
    }
  }

  @Override void styled(Attrs a) {
    super.styled(a);
    rows = a.i(A.rowCount, UNDEFINED);
    columns = a.i(A.columnCount, UNDEFINED);
    orientation = a.i(A.orientation, 0);
    defaultMargins = a.b(A.useDefaultMargins, false);
    alignMode = a.i(A.alignmentMode, 1);
    rowOrder = a.b(A.rowOrderPreserved, true);
    columnOrder = a.b(A.columnOrderPreserved, true);
  }
  @Override Object getAccessibilityClassName() { return "android.widget.GridLayout"; }
  int getOrientation() { return orientation; }
  void setOrientation(int v) { orientation = v; vRequestLayout(); }
  int getRowCount() { if (rows != UNDEFINED) return rows; cells(); return down.length; }
  void setRowCount(int v) { rows = v; vRequestLayout(); }
  int getColumnCount() { if (columns != UNDEFINED) return columns; cells(); return across.length; }
  void setColumnCount(int v) { columns = v; vRequestLayout(); }
  boolean getUseDefaultMargins() { return defaultMargins; }
  void setUseDefaultMargins(boolean v) { defaultMargins = v; vRequestLayout(); }
  int getAlignmentMode() { return alignMode; }
  void setAlignmentMode(int v) { alignMode = v; vRequestLayout(); }
  boolean isRowOrderPreserved() { return rowOrder; }
  void setRowOrderPreserved(boolean v) { rowOrder = v; }
  boolean isColumnOrderPreserved() { return columnOrder; }
  void setColumnOrderPreserved(boolean v) { columnOrder = v; }
  @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Params; }
  @Override Params make() { Params p = Lp.make(vm, "Landroid/widget/GridLayout$LayoutParams;", Params.class); p.init(); return p; }
  @Override Lp generateDefaultLayoutParams() { return make(); }
  @Override Lp copy(Lp src) { Params p = make(); if (src instanceof Params g) p.init(g); else p.convert(src); return p; }

  /** One child with the cell it was given. */
  private record Cell(Widget view, Params lp, int row, int column, int rowSpan, int columnSpan) {}

  private List<Cell> cells() {
    List<Cell> out = new ArrayList<>();
    boolean wide = orientation == 0;
    int limit = wide ? columns : rows, major = 0, minor = 0;
    if (limit == UNDEFINED) {
      limit = 0;
      for (Widget w : widgets()) if (w.visibility != GONE) {
        Spec s = wide ? ((Params) w.lp).columnSpec : ((Params) w.lp).rowSpec;
        limit = Math.max(limit, s.start == UNDEFINED ? s.size : s.start + s.size);
      }
      boolean placed = false;
      for (Widget w : widgets()) placed |= (wide ? ((Params) w.lp).columnSpec : ((Params) w.lp).rowSpec).start != UNDEFINED;
      if (!placed) limit = Integer.MAX_VALUE; // a single line
    }
    int[] taken = new int[limit == Integer.MAX_VALUE ? 0 : limit];
    int rowCount = 0, columnCount = 0;
    for (Widget w : widgets()) {
      if (w.visibility == GONE) continue;
      Params lp = (Params) w.lp;
      Spec a = wide ? lp.rowSpec : lp.columnSpec, b = wide ? lp.columnSpec : lp.rowSpec;
      int size = Math.min(b.size, limit);
      if (a.start != UNDEFINED) major = a.start;
      if (limit == Integer.MAX_VALUE) { if (b.start != UNDEFINED) minor = b.start; }
      else {
        if (a.start == UNDEFINED || b.start == UNDEFINED) {
          if (b.start != UNDEFINED) { if (a.start == UNDEFINED && b.start < minor) major++; minor = Math.min(b.start, limit - size); }
          while (!free(taken, major, minor, size)) {
            if (b.start != UNDEFINED) major++;
            else if (minor + size < limit) minor++;
            else { minor = 0; major++; }
          }
        } else minor = Math.min(b.start, limit - size);
        for (int i = minor; i < Math.min(limit, minor + size); i++) taken[i] = major + a.size;
      }
      Cell cell = wide ? new Cell(w, lp, major, minor, a.size, size) : new Cell(w, lp, minor, major, size, a.size);
      out.add(cell);
      rowCount = Math.max(rowCount, cell.row + cell.rowSpan);
      columnCount = Math.max(columnCount, cell.column + cell.columnSpan);
      minor += size;
    }
    int r = Math.max(rowCount, rows == UNDEFINED ? 0 : rows), c = Math.max(columnCount, columns == UNDEFINED ? 0 : columns);
    if (down.length != r) down = new int[r];
    if (across.length != c) across = new int[c];
    return out;
  }
  private static boolean free(int[] taken, int major, int minor, int size) {
    if (minor + size > taken.length) return false;
    for (int i = minor; i < minor + size; i++) if (taken[i] > major) return false;
    return true;
  }

  private int margin(Cell c, int side) {
    int own = switch (side) { case 0 -> c.lp.leftMargin; case 1 -> c.lp.topMargin; case 2 -> c.lp.rightMargin; default -> c.lp.bottomMargin; };
    if (own != UNDEFINED) return own;
    if (!defaultMargins || c.view.role.equals("Space")) return 0;
    boolean edge = switch (side) { case 0 -> c.column == 0; case 1 -> c.row == 0; case 2 -> c.column + c.columnSpan == across.length; default -> c.row + c.rowSpan == down.length; };
    return edge && alignMode == 1 && false ? 0 : 8;
  }
  private void measureCell(Cell c, int w, int h, boolean fillW, boolean fillH) {
    int mx = margin(c, 0) + margin(c, 2), my = margin(c, 1) + margin(c, 3);
    c.view.vMeasureTo(fillW ? spec(Math.max(0, w), EXACTLY) : getChildMeasureSpec(w, padLeft + padRight + mx, c.lp.width),
        fillH ? spec(Math.max(0, h), EXACTLY) : getChildMeasureSpec(h, padTop + padBottom + my, c.lp.height));
  }
  private static boolean flexible(Spec s) { return s.align != null || s.weight > 0; }

  private int solve(List<Cell> cells, boolean wide, int spec, int[] sizes) {
    Arrays.fill(sizes, 0);
    float[] weights = new float[sizes.length];
    List<Cell> order = new ArrayList<>(cells);
    order.sort(java.util.Comparator.comparingInt(c -> wide ? c.columnSpan : c.rowSpan));
    int[][] base = new int[sizes.length][2];
    for (Cell c : order) {
      Spec s = wide ? c.lp.columnSpec : c.lp.rowSpec;
      int at = wide ? c.column : c.row, span = wide ? c.columnSpan : c.rowSpan;
      int need = wide ? c.view.measuredWidth + margin(c, 0) + margin(c, 2) : c.view.measuredHeight + margin(c, 1) + margin(c, 3);
      if (s.weight > 0) for (int i = at; i < at + span; i++) weights[i] = Math.max(weights[i], s.weight / span);
      if (s.weight > 0 && (wide ? c.lp.width : c.lp.height) == 0) need = margin(c, wide ? 0 : 1) + margin(c, wide ? 2 : 3);
      if (!wide && span == 1 && baseline(c)) {
        int b = c.view.vBaseline();
        base[at][0] = Math.max(base[at][0], b + margin(c, 1));
        base[at][1] = Math.max(base[at][1], c.view.measuredHeight - b + margin(c, 3));
        need = base[at][0] + base[at][1];
      }
      int have = 0;
      for (int i = at; i < at + span; i++) have += sizes[i];
      // What a spanning cell still needs goes to its last track.
      if (need > have) sizes[at + span - 1] += need - have;
    }
    int total = Arrays.stream(sizes).sum(), limit = size(spec) - (wide ? padLeft + padRight : padTop + padBottom);
    float sum = 0;
    for (float w : weights) sum += w;
    if (sum > 0 && mode(spec) != 0 && (mode(spec) == EXACTLY || total > limit)) {
      int left = limit - total;
      for (int i = 0; i < sizes.length && sum > 0; i++) if (weights[i] > 0) {
        int share = Math.round(left * weights[i] / sum);
        sizes[i] = Math.max(0, sizes[i] + share);
        left -= share;
        sum -= weights[i];
      }
    }
    return Arrays.stream(sizes).sum();
  }
  private boolean baseline(Cell c) { String a = c.lp.rowSpec.align; return (a == null || a.equals("BASELINE")) && c.lp.height != Lp.MATCH && c.view.vBaseline() != -1 && (a != null || orientation == 0); }
  private static int sum(int[] v, int from, int n) { int out = 0; for (int i = from; i < Math.min(v.length, from + n); i++) out += v[i]; return out; }

  @Override void onMeasure(int ws, int hs) {
    List<Cell> cells = cells();
    for (Cell c : cells) measureCell(c, size(ws) == 0 && mode(ws) == 0 ? 0 : spec(size(ws), mode(ws) == 0 ? 0 : AT_MOST), size(hs) == 0 && mode(hs) == 0 ? 0 : spec(size(hs), mode(hs) == 0 ? 0 : AT_MOST), false, false);
    int w = solve(cells, true, ws, across);
    for (Cell c : cells) if (c.lp.width == Lp.MATCH || "FILL".equals(c.lp.columnSpec.align) || c.lp.columnSpec.weight > 0)
      measureCell(c, sum(across, c.column, c.columnSpan) - margin(c, 0) - margin(c, 2), hs, true, false);
    int h = solve(cells, false, hs, down);
    setMeasuredDimension(resolveSizeAndState(Math.max(w + padLeft + padRight, suggestedWidth()), ws, 0),
        resolveSizeAndState(Math.max(h + padTop + padBottom, suggestedHeight()), hs, 0));
  }
  @Override void onLayout(boolean changed, int l, int t, int r, int b) {
    List<Cell> cells = cells();
    if (Arrays.stream(across).sum() == 0 && !cells.isEmpty()) solve(cells, true, spec(r - l, EXACTLY), across);
    int[] base = new int[down.length];
    for (Cell c : cells) if (c.rowSpan == 1 && baseline(c)) base[c.row] = Math.max(base[c.row], c.view.vBaseline() + margin(c, 1));
    for (Cell c : cells) {
      int x = padLeft + sum(across, 0, c.column), y = padTop + sum(down, 0, c.row);
      int cw = sum(across, c.column, c.columnSpan), ch = sum(down, c.row, c.rowSpan);
      if (rtl()) x = r - l - padRight - sum(across, 0, c.column) - cw;
      int ml = margin(c, 0), mt = margin(c, 1), mr = margin(c, 2), mb = margin(c, 3);
      int w = c.view.measuredWidth, h = c.view.measuredHeight;
      boolean fillW = c.lp.width == Lp.MATCH || "FILL".equals(c.lp.columnSpec.align) || c.lp.columnSpec.weight > 0;
      boolean fillH = c.lp.height == Lp.MATCH || "FILL".equals(c.lp.rowSpec.align) || c.lp.rowSpec.weight > 0;
      if (fillW) w = cw - ml - mr;
      if (fillH) h = ch - mt - mb;
      if (w != c.view.measuredWidth || h != c.view.measuredHeight) c.view.vMeasureTo(spec(Math.max(0, w), EXACTLY), spec(Math.max(0, h), EXACTLY));
      String ax = c.lp.columnSpec.align == null ? "START" : c.lp.columnSpec.align, ay = c.lp.rowSpec.align;
      boolean end = ax.equals("RIGHT") || ax.equals(rtl() ? "START" : "END") || ax.equals("TRAILING") && !rtl();
      int dx = ax.equals("CENTER") ? (cw - w - ml - mr) / 2 : end ? cw - w - ml - mr : 0;
      int dy = "CENTER".equals(ay) ? (ch - h - mt - mb) / 2 : "BOTTOM".equals(ay) || "TRAILING".equals(ay) ? ch - h - mt - mb : 0;
      if (c.rowSpan == 1 && baseline(c)) dy = base[c.row] - c.view.vBaseline() - mt;
      c.view.vLayoutTo(x + ml + dx, y + mt + dy, x + ml + dx + w, y + mt + dy + h);
    }
  }
}
