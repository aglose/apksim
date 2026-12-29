package android.widget;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;

/** Service that backs a widget's collection view with a RemoteViewsFactory. */
public abstract class RemoteViewsService extends Service {
  public interface RemoteViewsFactory {
    void onCreate();
    void onDataSetChanged();
    void onDestroy();
    int getCount();
    RemoteViews getViewAt(int position);
    RemoteViews getLoadingView();
    int getViewTypeCount();
    long getItemId(int position);
    boolean hasStableIds();
  }

  static final class Local extends Binder {
    final RemoteViewsFactory factory;
    Local(RemoteViewsFactory factory) { this.factory = factory; }
  }

  @Override
  public IBinder onBind(Intent intent) {
    return new Local(onGetViewFactory(intent));
  }

  public abstract RemoteViewsFactory onGetViewFactory(Intent intent);
}
