package android.database;

import java.util.Iterator;

/** Walks two cursors, sorted alike by the same key columns, side by side. */
public final class CursorJoiner implements Iterator<CursorJoiner.Result>, Iterable<CursorJoiner.Result> {
  public enum Result { RIGHT, LEFT, BOTH }

  private final Cursor left, right;
  private final int[] leftKeys, rightKeys;
  private Result result;

  public CursorJoiner(Cursor cursorLeft, String[] columnNamesLeft, Cursor cursorRight, String[] columnNamesRight) {
    if (columnNamesLeft.length != columnNamesRight.length)
      throw new IllegalArgumentException("you must have the same number of columns on the left and right, " + columnNamesLeft.length + " != " + columnNamesRight.length);
    left = cursorLeft;
    right = cursorRight;
    left.moveToFirst();
    right.moveToFirst();
    leftKeys = columns(left, columnNamesLeft);
    rightKeys = columns(right, columnNamesRight);
  }

  private static int[] columns(Cursor c, String[] names) {
    int[] out = new int[names.length];
    for (int i = 0; i < names.length; i++) out[i] = c.getColumnIndexOrThrow(names[i]);
    return out;
  }

  @Override public Iterator<Result> iterator() { return this; }

  private void advance() {
    if (result == Result.LEFT || result == Result.BOTH) left.moveToNext();
    if (result == Result.RIGHT || result == Result.BOTH) right.moveToNext();
    result = null;
  }

  @Override public boolean hasNext() {
    boolean moreLeft = result == Result.LEFT || result == Result.BOTH ? !left.isLast() && !left.isAfterLast() : !left.isAfterLast();
    boolean moreRight = result == Result.RIGHT || result == Result.BOTH ? !right.isLast() && !right.isAfterLast() : !right.isAfterLast();
    return moreLeft || moreRight;
  }

  @Override public Result next() {
    if (!hasNext()) throw new IllegalStateException("you must only call next() when hasNext() is true");
    advance();
    boolean hasLeft = !left.isAfterLast(), hasRight = !right.isAfterLast();
    if (hasLeft && hasRight) {
      int order = 0;
      for (int i = 0; i < leftKeys.length && order == 0; i++) {
        String a = left.getString(leftKeys[i]), b = right.getString(rightKeys[i]);
        order = a == null ? b == null ? 0 : -1 : b == null ? 1 : a.compareTo(b);
      }
      return result = order < 0 ? Result.LEFT : order > 0 ? Result.RIGHT : Result.BOTH;
    }
    return result = hasLeft ? Result.LEFT : Result.RIGHT;
  }

  @Override public void remove() { throw new UnsupportedOperationException("not implemented"); }
}
