package android.content;

import android.database.Cursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.OperationCanceledException;

/** Queries a content provider in the background, and again when its data changes. */
public class CursorLoader extends AsyncTaskLoader<Cursor> {
  private final ForceLoadContentObserver observer = new ForceLoadContentObserver();
  private Uri uri;
  private String[] projection, args;
  private String selection, order;
  private Cursor cursor;
  private CancellationSignal signal;

  public CursorLoader(Context context) { super(context); }
  public CursorLoader(Context context, Uri uri, String[] projection, String selection, String[] args, String order) {
    super(context);
    this.uri = uri;
    this.projection = projection;
    this.selection = selection;
    this.args = args;
    this.order = order;
  }

  @Override public Cursor loadInBackground() {
    synchronized (this) {
      if (isLoadInBackgroundCanceled()) throw new OperationCanceledException();
      signal = new CancellationSignal();
    }
    try {
      Cursor c = getContext().getContentResolver().query(uri, projection, selection, args, order, signal);
      if (c != null) {
        try {
          c.getCount(); // fills the window here and not on the main thread
          c.registerContentObserver(observer);
        } catch (RuntimeException e) {
          c.close();
          throw e;
        }
      }
      return c;
    } finally {
      synchronized (this) { signal = null; }
    }
  }
  @Override public void cancelLoadInBackground() { synchronized (this) { if (signal != null) signal.cancel(); } }

  @Override public void deliverResult(Cursor c) {
    if (isReset()) {
      close(c);
      return;
    }
    Cursor old = cursor;
    cursor = c;
    if (isStarted()) super.deliverResult(c);
    if (old != c) close(old);
  }
  private static void close(Cursor c) { if (c != null && !c.isClosed()) c.close(); }

  @Override protected void onStartLoading() {
    if (cursor != null) deliverResult(cursor);
    if (takeContentChanged() || cursor == null) forceLoad();
  }
  @Override protected void onStopLoading() { cancelLoad(); }
  @Override public void onCanceled(Cursor c) { close(c); }
  @Override protected void onReset() {
    super.onReset();
    onStopLoading();
    close(cursor);
    cursor = null;
  }

  public Uri getUri() { return uri; }
  public void setUri(Uri uri) { this.uri = uri; }
  public String[] getProjection() { return projection; }
  public void setProjection(String[] projection) { this.projection = projection; }
  public String getSelection() { return selection; }
  public void setSelection(String selection) { this.selection = selection; }
  public String[] getSelectionArgs() { return args; }
  public void setSelectionArgs(String[] args) { this.args = args; }
  public String getSortOrder() { return order; }
  public void setSortOrder(String order) { this.order = order; }
}
