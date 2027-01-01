package android.content;

import android.database.ContentObserver;
import android.os.Handler;
import java.io.FileDescriptor;
import java.io.PrintWriter;

/** Loads data for an activity and keeps watching it: the states that LoaderManager moves a loader through. */
public class Loader<D> {
  public interface OnLoadCompleteListener<D> { void onLoadComplete(Loader<D> loader, D data); }
  public interface OnLoadCanceledListener<D> { void onLoadCanceled(Loader<D> loader); }

  /** Loads again when the content behind a cursor changes. */
  public final class ForceLoadContentObserver extends ContentObserver {
    public ForceLoadContentObserver() { super(new Handler()); }
    @Override public boolean deliverSelfNotifications() { return true; }
    @Override public void onChange(boolean selfChange) { onContentChanged(); }
  }

  private final Context context;
  private int id;
  private OnLoadCompleteListener<D> listener;
  private OnLoadCanceledListener<D> cancelListener;
  private boolean started, abandoned, reset = true, changed, processing;

  public Loader(Context context) { this.context = context.getApplicationContext(); }

  public void deliverResult(D data) { if (listener != null) listener.onLoadComplete(this, data); }
  public void deliverCancellation() { if (cancelListener != null) cancelListener.onLoadCanceled(this); }
  public Context getContext() { return context; }
  public int getId() { return id; }

  public void registerListener(int id, OnLoadCompleteListener<D> l) {
    if (listener != null) throw new IllegalStateException("There is already a listener registered");
    listener = l;
    this.id = id;
  }
  public void unregisterListener(OnLoadCompleteListener<D> l) {
    if (listener == null) throw new IllegalStateException("No listener register");
    if (listener != l) throw new IllegalArgumentException("Attempting to unregister the wrong listener");
    listener = null;
  }
  public void registerOnLoadCanceledListener(OnLoadCanceledListener<D> l) {
    if (cancelListener != null) throw new IllegalStateException("There is already a listener registered");
    cancelListener = l;
  }
  public void unregisterOnLoadCanceledListener(OnLoadCanceledListener<D> l) {
    if (cancelListener == null) throw new IllegalStateException("No listener register");
    if (cancelListener != l) throw new IllegalArgumentException("Attempting to unregister the wrong listener");
    cancelListener = null;
  }

  public boolean isStarted() { return started; }
  public boolean isAbandoned() { return abandoned; }
  public boolean isReset() { return reset; }

  public final void startLoading() {
    started = true;
    reset = abandoned = false;
    onStartLoading();
  }
  protected void onStartLoading() {}
  public boolean cancelLoad() { return onCancelLoad(); }
  protected boolean onCancelLoad() { return false; }
  public void forceLoad() { onForceLoad(); }
  protected void onForceLoad() {}
  public void stopLoading() {
    started = false;
    onStopLoading();
  }
  protected void onStopLoading() {}
  public void abandon() {
    abandoned = true;
    onAbandon();
  }
  protected void onAbandon() {}
  public void reset() {
    onReset();
    reset = true;
    started = abandoned = changed = processing = false;
  }
  protected void onReset() {}

  public boolean takeContentChanged() {
    boolean was = changed;
    changed = false;
    processing |= was;
    return was;
  }
  public void commitContentChanged() { processing = false; }
  public void rollbackContentChanged() { if (processing) onContentChanged(); }
  public void onContentChanged() {
    if (started) forceLoad();
    else changed = true;
  }

  public String dataToString(D data) { return data == null ? "null" : data.getClass().getSimpleName() + "{" + Integer.toHexString(System.identityHashCode(data)) + "}"; }
  @Override public String toString() { return getClass().getSimpleName() + "{" + Integer.toHexString(System.identityHashCode(this)) + " id=" + id + "}"; }

  public void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {
    out.println(prefix + "mId=" + id + " mListener=" + listener);
    if (started || changed || processing) out.println(prefix + "mStarted=" + started + " mContentChanged=" + changed + " mProcessingChange=" + processing);
    if (abandoned || reset) out.println(prefix + "mAbandoned=" + abandoned + " mReset=" + reset);
  }
}
