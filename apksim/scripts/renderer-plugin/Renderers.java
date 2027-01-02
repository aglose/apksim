package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.graphics.Color;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import android.view.Gravity;
import android.view.View;
import android.widget.TextView;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.TileRenderer;
import java.util.function.BooleanSupplier;

/** Draws some of the fixture's tiles and a widget as text, fails for one and leaves the rest to apksim (scripts/renderer-plugin-check.sh). */
public final class Renderers implements ApksimPlugin {
  private static final String TILE = "androidx.wear.tiles.action.BIND_TILE_PROVIDER";
  private static final String WIDGET = "androidx.glance.wear.action.BIND_WIDGET_PROVIDER";
  private static final String WIDGET_UPDATES = "androidx.glance.wear.action.BIND_UPDATE_REQUESTER";

  @Override public void onInstall(PluginContext context) {
    context.addTileRenderer(request -> switch (request.service().getShortClassName()) {
      case ".ClockTile", ".CounterWidgetService", ".DeepTile", ".EagerTile", ".LateWidgetService", ".RefusedWidgetService" -> new Text(request);
      case ".BrokenTile" -> throw new AssertionError("no such luck");
      default -> null;
    });
    // Asked only for what the first one leaves.
    context.addTileRenderer(request -> {
      System.err.println("second renderer: " + request.service().getShortClassName());
      return null;
    });
  }

  private static final class Text implements TileRenderer.Tile, ServiceConnection {
    private final TileRenderer.Request request;
    private final TextView view;
    private final StringBuilder calls = new StringBuilder();
    private BooleanSupplier added;
    private boolean bound;

    Text(TileRenderer.Request request) {
      this.request = request;
      view = new TextView(request.context());
      view.setText("Drawn by a plugin");
      view.setTextColor(Color.WHITE);
      view.setGravity(Gravity.CENTER);
      call("id=" + request.id() + " container=" + request.container() + " ");
    }

    private void call(String name) {
      calls.append(name);
      System.err.println("renderer: " + calls);
    }

    @Override public View view() { return view; }
    @Override public int container() {
      if (request.service().getShortClassName().equals(".LateWidgetService")) throw new IllegalStateException("no container");
      return request.container() < 0 ? 1 : request.container();
    }

    @Override public void bind(BooleanSupplier added) {
      this.added = added;
      bound = true;
      request.context().bindService(new Intent(request.widget() ? WIDGET : TILE).setComponent(request.service()), this, Context.BIND_AUTO_CREATE);
    }

    /** Where a renderer asks for the content. */
    @Override public void onServiceConnected(ComponentName name, IBinder service) { call(added.getAsBoolean() ? "a" : "b"); }
    @Override public void onServiceDisconnected(ComponentName name) {}

    @Override public void enter() { call("e"); }
    @Override public void leave() { call("l"); }
    @Override public void refresh() {
      call("r");
      if (request.service().getShortClassName().equals(".DeepTile")) throw new IllegalStateException("not again");
      if (!request.widget()) return;
      // As a tap in the widget would: the app has new content. Its library asks for an update, as nobody asked it for content before.
      request.context().sendBroadcast(new Intent().setClassName(request.context(), "dev.apksim.wearapp.CounterWidgetReceiver"));
      // And once it was asked, it would bind this and send the content. Here the plugin does that part itself.
      request.context().bindService(new Intent(WIDGET_UPDATES).setPackage("com.google.android.wearable.app"), new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          Parcel data = Parcel.obtain();
          try {
            service.transact(IBinder.FIRST_CALL_TRANSACTION, data, null, IBinder.FLAG_ONEWAY);
          } catch (RemoteException e) {
            throw new AssertionError(e);
          } finally {
            data.recycle();
            request.context().unbindService(this);
          }
        }

        @Override public void onServiceDisconnected(ComponentName name) {}
      }, Context.BIND_AUTO_CREATE);
    }

    @Override public void update() { call("p"); }

    @Override public void remove() {
      call("x");
      if (request.service().getShortClassName().equals(".RefusedWidgetService")) throw new IllegalStateException("not removed");
      if (bound) request.context().unbindService(this);
    }

    @Override public void close() {
      call("c");
      if (request.service().getShortClassName().equals(".EagerTile")) throw new IllegalStateException("not closed");
      if (bound) request.context().unbindService(this);
    }

    @Override public String status() { return "shown " + calls; }

    /** Says that something came. A real one reads the library's parcel. */
    @Override public IBinder widgetUpdates() {
      return new Binder() {
        @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) {
          view.post(() -> call("u"));
          return true;
        }
      };
    }
  }
}
