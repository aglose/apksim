package android.database;

/** Makes a cursor able to fill windows. */
public class CrossProcessCursorWrapper extends CursorWrapper implements CrossProcessCursor {
  public CrossProcessCursorWrapper(Cursor cursor) { super(cursor); }

  @Override public void fillWindow(int position, CursorWindow window) {
    if (getWrappedCursor() instanceof CrossProcessCursor) ((CrossProcessCursor) getWrappedCursor()).fillWindow(position, window);
    else DatabaseUtils.fill(getWrappedCursor(), position, window);
  }
  @Override public CursorWindow getWindow() { return getWrappedCursor() instanceof CrossProcessCursor ? ((CrossProcessCursor) getWrappedCursor()).getWindow() : null; }
  @Override public boolean onMove(int from, int to) { return !(getWrappedCursor() instanceof CrossProcessCursor) || ((CrossProcessCursor) getWrappedCursor()).onMove(from, to); }
}
