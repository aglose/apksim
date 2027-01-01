package dev.apksim.plugin;

import android.content.ComponentName;
import android.content.Context;
import android.os.IBinder;
import android.view.View;
import java.util.function.BooleanSupplier;

/**
 * Draws the app's tiles and Wear widgets in place of apksim's own renderer ({@link PluginContext#addTileRenderer}).
 *
 * <p>On a watch the system UI does this part: it binds the app's service, asks it for its content, draws that and asks again when
 * it is out of date. All of that is the renderer's, as renderers differ in it. apksim keeps the rest: which tile is shown and where, the
 * {@code tile} command, input, screenshots and the update requests of a tile.
 */
@FunctionalInterface
public interface TileRenderer {
  /**
   * The tile or widget to put on the screen, or null to leave it to the renderer registered next, and in the end to apksim's own.
   * Called on the main thread each time one is shown. What is thrown here, or by a method of {@link Tile}, is on the
   * screen and in the answer to {@code tile} in the tile's place; the app's run goes on.
   */
  Tile open(Request request) throws Exception;

  /** What is to be shown. */
  interface Request {
    /**
     * The screen's context, with the app's resources: the tile's activity, or the watch's home screen, whose package name is the launcher's.
     * The app's package is {@link #service}'s. For a tile that is not on the screen, of which only {@link Tile#remove} is called, it is the application.
     */
    Context context();

    /** The app's TileService, or its widget's service. */
    ComponentName service();

    /** The number the system knows the tile by. It keeps it until the user removes the tile. */
    int id();

    /** Whether the service is a Wear widget's (Glance Wear), whose content is a Remote Compose document. */
    boolean widget();

    /** For a widget: the container asked for, 0 in a tile's place, 1 large, 2 small, or -1 for the one its metadata prefers. */
    int container();
  }

  /**
   * One tile or widget. All calls are on the main thread. An exception in the renderer's own callbacks (a service connection, an answer, a
   * draw) is not caught by apksim, and ends the app as its own would: catch it there, and say it with {@link #status} and the view.
   */
  interface Tile {
    /** What is put on the screen, always the same one. It fills the screen. */
    View view();

    /** For a widget: the container it is in, as {@link Request#container} has them but -1. */
    default int container() {
      return 0;
    }

    /**
     * It is on the screen: bind the service and ask for the content. Ask {@code added} once the service is there. If it says true, the
     * user has just added the tile and the service has not heard of it: tell it, before the request.
     */
    void bind(BooleanSupplier added) throws Exception;

    /** It is in front. May be called again without a {@link #leave}, and before the service is there. */
    void enter() throws Exception;

    /** Another screen is in front of it, or it is about to go: comes before {@link #remove} and {@link #close} if it was in front. */
    void leave() throws Exception;

    /** Ask for the content again, now. */
    void refresh() throws Exception;

    /**
     * The app says that a tile's content has changed. An app may say so while it answers a request, each time: a renderer that asks again
     * at once never ends. apksim's own waits for the answer, and a second between two.
     */
    default void update() throws Exception {
      refresh();
    }

    /**
     * For a widget: the service that its app binds to send new content (Glance Wear's {@code IWearWidgetUpdateRequester}). Asked for once,
     * before {@link #bind}, and not for a tile. The app gets it until another widget is shown, so it must live on after {@link #close}
     * and may be sent what nobody sees. With null the app gets the one of the widget before, and if there is none its bind is refused,
     * at which Glance Wear throws in the app.
     */
    IBinder widgetUpdates() throws Exception;

    /**
     * The user took it away: tell the service, then release everything. {@link #close} does not follow. Of a tile that is not on the
     * screen it is the only call, without {@link #bind}: bind the service only to tell it that.
     */
    void remove() throws Exception;

    /** It is not on the screen any more, though the user still has it: unbind and release everything. */
    void close() throws Exception;

    /** For the {@code tile} command, in one line: {@code loading}, {@code shown ...} or {@code error: WHY}. */
    String status() throws Exception;
  }
}
