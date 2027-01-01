package android.database;

/** Observers of a data set. The newest hears first, so that one may leave while it is told. */
public class DataSetObservable extends Observable<DataSetObserver> {
  public void notifyChanged() {
    synchronized (mObservers) { for (int i = mObservers.size() - 1; i >= 0; i--) mObservers.get(i).onChanged(); }
  }
  public void notifyInvalidated() {
    synchronized (mObservers) { for (int i = mObservers.size() - 1; i >= 0; i--) mObservers.get(i).onInvalidated(); }
  }
}
