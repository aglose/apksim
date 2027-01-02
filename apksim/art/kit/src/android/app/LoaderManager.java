package android.app;

import android.content.Loader;
import android.os.Bundle;
import android.util.SparseArray;
import java.io.FileDescriptor;
import java.io.PrintWriter;

/** An activity's or fragment's loaders. They start and stop with it and outlive a configuration change. */
public abstract class LoaderManager {
  public interface LoaderCallbacks<D> {
    Loader<D> onCreateLoader(int id, Bundle args);
    void onLoadFinished(Loader<D> loader, D data);
    void onLoaderReset(Loader<D> loader);
  }

  public abstract <D> Loader<D> initLoader(int id, Bundle args, LoaderCallbacks<D> callback);
  public abstract <D> Loader<D> restartLoader(int id, Bundle args, LoaderCallbacks<D> callback);
  public abstract void destroyLoader(int id);
  public abstract <D> Loader<D> getLoader(int id);
  public abstract void dump(String prefix, FileDescriptor fd, PrintWriter writer, String[] args);
  public static void enableDebugLogging(boolean enabled) {}

  /** The one kind there is. The owner's lifecycle calls start, stop, retain and destroy. */
  static final class Owned extends LoaderManager {
    private final SparseArray<Entry> loaders = new SparseArray<>(), replaced = new SparseArray<>();
    private boolean started, creating;

    private final class Entry implements Loader.OnLoadCompleteListener<Object> {
      final int id;
      final Bundle args;
      LoaderCallbacks<Object> callbacks;
      Loader<Object> loader;
      Object data;
      boolean have, running, delivered, gone;

      Entry(int id, Bundle args, LoaderCallbacks<Object> callbacks) {
        this.id = id;
        this.args = args;
        this.callbacks = callbacks;
      }
      void start() {
        if (running || loader == null) return;
        running = true;
        loader.registerListener(id, this);
        loader.startLoading();
      }
      void stop() {
        if (!running) return;
        running = false;
        loader.unregisterListener(this);
        loader.stopLoading();
      }
      void deliver() {
        delivered = true;
        callbacks.onLoadFinished(loader, data);
      }
      void destroy() {
        gone = true;
        if (delivered && callbacks != null) callbacks.onLoaderReset(loader);
        delivered = have = false;
        data = null;
        if (loader == null) return;
        if (running) loader.unregisterListener(this);
        running = false;
        loader.reset();
      }
      @Override public void onLoadComplete(Loader<Object> from, Object value) {
        if (gone || loaders.get(id) != this) return;
        if (!have || data != value) {
          have = true;
          data = value;
          if (started) deliver();
        }
        Entry old = replaced.get(id);
        if (old != null && old != this) {
          replaced.remove(id);
          old.destroy();
        }
      }
    }

    @SuppressWarnings("unchecked") private Entry make(int id, Bundle args, LoaderCallbacks<?> callbacks) {
      creating = true;
      try {
        Entry e = new Entry(id, args, (LoaderCallbacks<Object>) callbacks);
        e.loader = e.callbacks.onCreateLoader(id, args);
        if (e.loader != null && e.loader.getClass().isMemberClass() && !java.lang.reflect.Modifier.isStatic(e.loader.getClass().getModifiers()))
          throw new IllegalArgumentException("Object returned from onCreateLoader must not be a non-static inner member class: " + e.loader);
        loaders.put(id, e);
        return e;
      } finally {
        creating = false;
      }
    }
    private void idle() { if (creating) throw new IllegalStateException("Called while creating a loader"); }

    @SuppressWarnings("unchecked") @Override public <D> Loader<D> initLoader(int id, Bundle args, LoaderCallbacks<D> callbacks) {
      idle();
      Entry e = loaders.get(id);
      if (e == null) {
        e = make(id, args, callbacks);
        if (started) e.start();
      } else {
        e.callbacks = (LoaderCallbacks<Object>) callbacks;
        if (e.have && started) e.deliver();
      }
      return (Loader<D>) e.loader;
    }

    @SuppressWarnings("unchecked") @Override public <D> Loader<D> restartLoader(int id, Bundle args, LoaderCallbacks<D> callbacks) {
      idle();
      Entry e = loaders.get(id);
      if (e != null) {
        if (e.have && e.loader != null) { // its data stays until the new loader has some
          e.delivered = false; // and it goes without a reset
          e.loader.abandon();
          Entry older = replaced.get(id);
          if (older != null) older.destroy();
          replaced.put(id, e);
        } else e.destroy();
      }
      e = make(id, args, callbacks);
      if (started) e.start();
      return (Loader<D>) e.loader;
    }

    @Override public void destroyLoader(int id) {
      idle();
      for (SparseArray<Entry> all : new SparseArray[]{loaders, replaced}) {
        Entry e = all.get(id);
        if (e == null) continue;
        all.remove(id);
        e.destroy();
      }
    }

    @SuppressWarnings("unchecked") @Override public <D> Loader<D> getLoader(int id) {
      idle();
      Entry e = loaders.get(id);
      return e == null ? null : (Loader<D>) e.loader;
    }

    void start() {
      if (started) return;
      started = true;
      for (int i = loaders.size() - 1; i >= 0; i--) {
        Entry e = loaders.valueAt(i);
        if (e.running) { if (e.have && e.callbacks != null) e.deliver(); } // kept over a configuration change
        else e.start();
      }
    }
    void stop() {
      if (!started) return;
      started = false;
      for (int i = loaders.size() - 1; i >= 0; i--) loaders.valueAt(i).stop();
    }
    /** The owner is about to be made anew: loading goes on, and the next owner's callbacks get the data. */
    void retain() {
      started = false;
      for (int i = loaders.size() - 1; i >= 0; i--) loaders.valueAt(i).callbacks = null;
    }
    void destroy() {
      started = false;
      for (SparseArray<Entry> all : new SparseArray[]{loaders, replaced}) {
        for (int i = all.size() - 1; i >= 0; i--) all.valueAt(i).destroy();
        all.clear();
      }
    }

    @Override public void dump(String prefix, FileDescriptor fd, PrintWriter out, String[] args) {
      for (int i = 0; i < loaders.size(); i++) out.println(prefix + "#" + loaders.keyAt(i) + ": " + loaders.valueAt(i).loader);
    }
  }
}
