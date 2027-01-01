package android.content;

import android.os.AsyncTask;
import android.os.Handler;
import android.os.OperationCanceledException;
import android.os.SystemClock;

/** A loader whose work runs in an AsyncTask. A second load waits for a cancelled one to end. */
public abstract class AsyncTaskLoader<D> extends Loader<D> {
  private final class Task extends AsyncTask<Void, Void, D> implements Runnable {
    boolean waiting;
    @Override protected D doInBackground(Void... none) {
      try {
        return onLoadInBackground();
      } catch (OperationCanceledException e) {
        if (!isCancelled()) throw e; // only a cancelled load may end this way
        return null;
      }
    }
    @Override protected void onPostExecute(D data) { finished(this, data); }
    @Override protected void onCancelled(D data) { cancelled(this, data); }
    @Override public void run() {
      waiting = false;
      execute();
    }
  }

  private Task task, cancelling;
  private long throttle, last = -10000;
  private Handler handler;

  public AsyncTaskLoader(Context context) { super(context); }

  public void setUpdateThrottle(long delay) {
    throttle = delay;
    if (delay != 0) handler = new Handler();
  }

  @Override protected void onForceLoad() {
    super.onForceLoad();
    cancelLoad();
    task = new Task();
    execute();
  }

  @Override protected boolean onCancelLoad() {
    if (task == null) return false;
    if (!isStarted()) onContentChangedLater();
    Task now = task;
    if (cancelling != null || now.waiting) { // it has not begun
      if (now.waiting) {
        now.waiting = false;
        handler.removeCallbacks(now);
      }
      task = null;
      return false;
    }
    boolean cancelled = now.cancel(false);
    if (cancelled) {
      cancelling = now;
      cancelLoadInBackground();
    }
    task = null;
    return cancelled;
  }
  private void onContentChangedLater() { onContentChanged(); } // a stopped loader remembers that it has to load again

  private void execute() {
    if (cancelling != null || task == null) return;
    if (task.waiting) {
      task.waiting = false;
      handler.removeCallbacks(task);
    }
    if (throttle > 0 && SystemClock.uptimeMillis() < last + throttle) {
      task.waiting = true;
      handler.postAtTime(task, last + throttle);
    } else task.executeOnExecutor(AsyncTask.THREAD_POOL_EXECUTOR, (Void[]) null);
  }

  private void cancelled(Task t, D data) {
    onCanceled(data);
    if (cancelling != t) return;
    rollbackContentChanged();
    last = SystemClock.uptimeMillis();
    cancelling = null;
    deliverCancellation();
    execute();
  }

  private void finished(Task t, D data) {
    if (task != t) cancelled(t, data);
    else if (isAbandoned()) onCanceled(data);
    else {
      commitContentChanged();
      last = SystemClock.uptimeMillis();
      task = null;
      deliverResult(data);
    }
  }

  public void onCanceled(D data) {}
  public abstract D loadInBackground();
  protected D onLoadInBackground() { return loadInBackground(); }
  public void cancelLoadInBackground() {}
  public boolean isLoadInBackgroundCanceled() { return cancelling != null; }
}
