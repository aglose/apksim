package dev.apksim.tilehost;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.res.Resources;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.TextView;
import androidx.wear.protolayout.DeviceParametersBuilders;
import androidx.wear.protolayout.DeviceParametersBuilders.DeviceParameters;
import androidx.wear.protolayout.expression.AppDataKey;
import androidx.wear.protolayout.expression.VersionBuilders.VersionInfo;
import androidx.wear.protolayout.expression.pipeline.StateStore;
import androidx.wear.protolayout.expression.proto.DynamicDataProto;
import androidx.wear.protolayout.proto.DeviceParametersProto;
import androidx.wear.protolayout.proto.LayoutElementProto.Layout;
import androidx.wear.protolayout.proto.StateProto.State;
import androidx.wear.protolayout.proto.TimelineProto.TimeInterval;
import androidx.wear.protolayout.proto.TimelineProto.TimelineEntry;
import androidx.wear.protolayout.renderer.common.RenderingArtifact;
import androidx.wear.protolayout.renderer.impl.ProtoLayoutViewInstance;
import androidx.wear.protolayout.renderer.inflater.StandardResourceResolvers;
import androidx.wear.tiles.ResourcesCallback;
import androidx.wear.tiles.ResourcesData;
import androidx.wear.tiles.ResourcesRequestData;
import androidx.wear.tiles.TileAddEventData;
import androidx.wear.tiles.TileCallback;
import androidx.wear.tiles.TileData;
import androidx.wear.tiles.TileEnterEventData;
import androidx.wear.tiles.TileLeaveEventData;
import androidx.wear.tiles.TileProvider;
import androidx.wear.tiles.TileRemoveEventData;
import androidx.wear.tiles.TileRequestData;
import androidx.wear.tiles.proto.EventProto;
import androidx.wear.tiles.proto.RequestProto;
import androidx.wear.tiles.proto.TileProto.Tile;
import com.google.common.util.concurrent.ListenableFuture;
import com.google.common.util.concurrent.MoreExecutors;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * One tile, as a watch's system UI shows it: binds the app's {@code TileService}, asks for the tile and its resources
 * over the {@code TileProvider} AIDL, and draws the answer with protolayout's renderer.
 *
 * <p>This is its own APK in its own class loader, with its own copy of the tiles library, as the system UI is on a watch.
 * Only parcels cross between the two, so the app's copy may be another version, or shrunk and renamed.
 *
 * <p>Everything runs on the main thread. The runtime makes one by reflection and calls the public methods.
 */
@SuppressLint("ViewConstructor")
public final class TileView extends FrameLayout {
  /** How long an app has to answer a request. A failed future is no answer: the library only logs it. */
  private static final long ANSWER_MS = 10_000;
  private static final long UPDATE_GAP_MS = 1000;
  private static final int PROTOBUF = 1;  // ProtoParcelable's version

  private final Context activity;
  private final Resources rendererResources;
  private final ComponentName tile;
  private final int id;
  private final Consumer<String> failed;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final Runnable freshen = () -> guard(this::refresh);
  private final Runnable nextEntry = () -> guard(() -> render(false));

  private final ServiceConnection connection = new ServiceConnection() {
    @Override
    public void onServiceConnected(ComponentName name, IBinder binder) {
      guard(() -> {
        provider = TileProvider.Stub.asInterface(binder);
        if (removing) {
          remove();
          return;
        }
        if (added) {
          added = false;  // once: this is called again when the service comes back
          send(() -> provider.onTileAddEvent(new TileAddEventData(
              EventProto.TileAddEvent.newBuilder().setTileId(id).build().toByteArray(), PROTOBUF)));
        }
        if (entered) sendEnter();
        refresh();
      });
    }

    @Override
    public void onServiceDisconnected(ComponentName name) {
      provider = null;
    }

    @Override
    public void onNullBinding(ComponentName name) {
      fail("its onBind returned null");
    }
  };

  /**
   * The values a layout's bindings read. Without one the renderer has no pipeline for them, nor for the time or an animation,
   * and draws the static value each has for older renderers.
   */
  private final StateStore store = new StateStore(new HashMap<>());
  private TileProvider provider;
  private ProtoLayoutViewInstance renderer;
  private boolean bound;
  private boolean added;
  private boolean removing;
  private boolean entered;
  private Tile current;
  private Bundle pendingIntents;
  private androidx.wear.protolayout.proto.ResourceProto.Resources resources;
  private String resourcesVersion;
  /** The state the last click sent, or the tile's own. */
  private State state;
  private final Runnable updateLater = () -> guard(this::update);
  private long lastUpdate = -UPDATE_GAP_MS;
  private int requests;
  private int renders;
  /** The request being answered: an answer to an earlier one is dropped. */
  private int asked;
  private Runnable timeout;
  private String error;

  /** RENDERER is a context with this APK's resources; FAILED hears why a tile could not be shown. */
  public TileView(Context activity, Context renderer, ComponentName tile, int id, Consumer<String> failed) {
    super(activity);
    this.activity = activity;
    this.rendererResources = renderer.getResources();
    this.tile = tile;
    this.id = id;
    this.failed = failed;
    setBackgroundColor(Color.BLACK);
    this.renderer = new ProtoLayoutViewInstance(
        new ProtoLayoutViewInstance.Config.Builder(renderer, MoreExecutors.newDirectExecutorService(),
                MoreExecutors.newDirectExecutorService(), "androidx.wear.tiles.extra.CLICKABLE_ID")
            .setRendererResources(rendererResources)
            // Images by resource id are the app's, not this APK's.
            .setResourceResolverProvider((context, res, executor, animated) -> StandardResourceResolvers
                .forRemoteService(res, tile.getPackageName(), activity.getResources(), activity, executor, animated).build())
            .setLoadActionListener(clicked -> {
              state = clicked;
              refresh();
              // The click is in this request only: sent again with a later one, the app would do its work again.
              state = clicked.toBuilder().clearLastClickableId().build();
            })
            .setPendingIntentActionListener((view, clickable) -> sendPendingIntent(clickable))
            .setStateStore(store)
            .setAnimationEnabled(true)
            .setUpdatesEnabled(true)
            .build());
  }

  /** As {@link #bind}, for a tile the user has just added: the service hears of that first. */
  public void add() {
    added = true;
    bind();
  }

  /** Binds the service; the tile is asked for when it answers. */
  public void bind() {
    Intent intent = new Intent("androidx.wear.tiles.action.BIND_TILE_PROVIDER").setComponent(tile);
    bound = activity.getApplicationContext().bindService(intent, connection, Context.BIND_AUTO_CREATE);
    if (bound) expectAnswer("bind");
    else fail("it could not be bound");
  }

  /** The tile is in front of the user. */
  public void enter() {
    if (entered) return;
    entered = true;
    sendEnter();
    renderer.setLayoutVisibility(0);  // ProtoLayoutVisibilityState: fully visible
  }

  public void leave() {
    if (!entered) return;
    entered = false;
    renderer.setLayoutVisibility(2);  // invisible
    send(() -> provider.onTileLeaveEvent(new TileLeaveEventData(
        EventProto.TileLeaveEvent.newBuilder().setTileId(id).build().toByteArray(), PROTOBUF)));
  }

  /** As {@link #close}, for a tile the user took away: the service hears of that. */
  public void remove() {
    leave();
    send(() -> provider.onTileRemoveEvent(new TileRemoveEventData(
        EventProto.TileRemoveEvent.newBuilder().setTileId(id).build().toByteArray(), PROTOBUF)));
    close();
  }

  /** As {@link #remove}, for a tile that is not on the screen: its service is bound to hear of it, and asked for nothing. */
  public void removeUnseen() {
    removing = true;
    bind();
  }

  /** Unbinds: the tile is not on the screen any more, though the user still has it. */
  public void close() {
    leave();
    main.removeCallbacksAndMessages(null);
    asked++;
    provider = null;
    if (bound) activity.getApplicationContext().unbindService(connection);
    bound = false;
    try {
      renderer.close();
    } catch (Exception e) {
      android.util.Log.w("TileView", "closing the renderer", e);
    }
  }

  /** Asks for the tile again. */
  public void refresh() {
    if (provider == null) return;  // asked for once the service is bound
    main.removeCallbacks(freshen);
    int request = expectAnswer("tile request");
    requests++;
    RequestProto.TileRequest.Builder b =
        RequestProto.TileRequest.newBuilder().setTileId(id).setDeviceConfiguration(device());
    if (state != null) b.setCurrentState(state);
    if (resourcesVersion != null) b.setLastResourcesVersion(resourcesVersion);
    call(() -> provider.onTileRequest(id, new TileRequestData(b.build().toByteArray(), PROTOBUF), new TileCallback.Stub() {
      @Override
      public void updateTileData(TileData data) {
        main.post(() -> {
          if (request == asked) guard(() -> answered(data));
        });
      }
    }));
  }

  /**
   * The app says the tile has changed. A request already out is answered first, and updates come {@link #UPDATE_GAP_MS}
   * apart: an app may ask for one while it answers a request, and would else never be drawn, or without a pause.
   */
  public void update() {
    main.removeCallbacks(updateLater);
    long early = lastUpdate + UPDATE_GAP_MS - SystemClock.uptimeMillis();
    if (timeout != null || early > 0) {
      main.postDelayed(updateLater, timeout != null ? UPDATE_GAP_MS : early);
      return;
    }
    lastUpdate = SystemClock.uptimeMillis();
    refresh();
  }

  /** What it shows, for the control command: "loading", "shown requests=N renders=N" or "error: WHY". */
  public String status() {
    if (error != null) return "error: " + error;
    if (timeout != null || renders == 0) return "loading";
    return "shown requests=" + requests + " renders=" + renders;
  }

  private void answered(TileData data) throws Exception {
    Tile t = Tile.parseFrom(data.getContents());
    if (t.getTileTimeline().getTimelineEntriesCount() == 0) {
      fail("its timeline has no entries");
      return;
    }
    current = t;
    main.removeCallbacks(nextEntry);  // the entry of the tile before, which must not draw this one without its resources
    Bundle extras = data.getExtras();
    pendingIntents = extras == null ? null : extras.getParcelable("pending_intents", Bundle.class);
    if (t.hasState()) state = t.getState();
    if (t.getFreshnessIntervalMillis() > 0) main.postDelayed(freshen, t.getFreshnessIntervalMillis());
    if (t.hasResources()) {  // sent with the tile (ProtoLayoutScope)
      resources = t.getResources();
      resourcesVersion = t.getResourcesVersion();
    } else if (resources == null || !t.getResourcesVersion().equals(resourcesVersion)) {
      requestResources(t);
      return;
    }
    render(true);
  }

  private void requestResources(Tile t) {
    int request = expectAnswer("resources request");
    RequestProto.ResourcesRequest ask = RequestProto.ResourcesRequest.newBuilder().setTileId(id)
        .setVersion(t.getResourcesVersion()).setDeviceConfiguration(device()).build();
    call(() -> provider.onResourcesRequest(id, new ResourcesRequestData(ask.toByteArray(), PROTOBUF), new ResourcesCallback.Stub() {
      @Override
      public void updateResources(ResourcesData data) {
        main.post(() -> {
          if (request != asked) return;
          guard(() -> {
            resources = androidx.wear.protolayout.proto.ResourceProto.Resources.parseFrom(data.getContents());
            resourcesVersion = t.getResourcesVersion();
            render(true);
          });
        });
      }
    }));
  }

  /** Draws the entry for this moment. ANSWERED ends the wait for the request: a timeline's next entry does not. */
  private void render(boolean answered) {
    main.removeCallbacks(nextEntry);
    Layout layout = entryNow(current.getTileTimeline().getTimelineEntriesList()).getLayout();
    Map<AppDataKey<?>, DynamicDataProto.DynamicDataValue> values = new HashMap<>();
    if (state != null) state.getIdToValueMap().forEach((key, value) -> values.put(new AppDataKey<>(key), value));
    store.setAppStateEntryValuesProto(values);
    // Not renderAndAttach, whose future succeeds when the layout could not be drawn.
    ListenableFuture<RenderingArtifact> done = renderer.renderLayoutAndAttach(layout, resources, this);
    int request = asked;
    done.addListener(() -> {
      if (request != asked) return;
      guard(() -> {
        done.get();
        if (answered) answer();
        renders++;
      });
    }, MoreExecutors.directExecutor());
  }

  /**
   * The timeline's entry for this moment, and a render at the next moment it may be another. Of several valid ones it is
   * the one valid for the shortest time; one with no validity is the default. With neither, the closest in time.
   */
  private TimelineEntry entryNow(List<TimelineEntry> entries) {
    long now = System.currentTimeMillis(), next = Long.MAX_VALUE, shortest = Long.MAX_VALUE, nearest = Long.MAX_VALUE;
    TimelineEntry best = null, closest = null;
    for (TimelineEntry e : entries) {
      if (!e.hasValidity()) {
        if (best == null) best = e;
        continue;
      }
      TimeInterval v = e.getValidity();
      long end = v.getEndMillis();
      long away = v.getStartMillis() > now ? v.getStartMillis() - now : now - end;
      if (away < nearest) {
        nearest = away;
        closest = e;
      }
      if (v.getStartMillis() > now) next = Math.min(next, v.getStartMillis());
      else if (end > now) {
        next = Math.min(next, end);
        long length = end - v.getStartMillis();
        if (length < shortest) {
          shortest = length;
          best = e;
        }
      }
    }
    if (next != Long.MAX_VALUE) main.postDelayed(nextEntry, next - now);
    return best != null ? best : closest;
  }

  private void sendPendingIntent(String clickable) {
    PendingIntent intent = pendingIntents == null ? null : pendingIntents.getParcelable(clickable, PendingIntent.class);
    if (intent == null) return;
    try {
      intent.send();
    } catch (PendingIntent.CanceledException e) {
      android.util.Log.w("TileView", "the tile's intent for " + clickable + " was cancelled");
    }
  }

  private DeviceParametersProto.DeviceParameters device() {
    DisplayMetrics m = activity.getResources().getDisplayMetrics();
    return new DeviceParameters.Builder()
        .setScreenWidthDp(Math.round(m.widthPixels / m.density))
        .setScreenHeightDp(Math.round(m.heightPixels / m.density))
        .setScreenDensity(m.density)
        .setFontScale(activity.getResources().getConfiguration().fontScale)
        .setScreenShape(activity.getResources().getConfiguration().isScreenRound()
            ? DeviceParametersBuilders.SCREEN_SHAPE_ROUND : DeviceParametersBuilders.SCREEN_SHAPE_RECT)
        .setDevicePlatform(DeviceParametersBuilders.DEVICE_PLATFORM_WEAR_OS)
        .setRendererSchemaVersion(VersionInfo.CURRENT)
        .build().toProto();
  }

  private void sendEnter() {
    send(() -> provider.onTileEnterEvent(new TileEnterEventData(
        EventProto.TileEnterEvent.newBuilder().setTileId(id).build().toByteArray(), PROTOBUF)));
  }

  private interface Call {
    void run() throws Exception;
  }

  /** A one-way event: nothing to do about one that does not arrive. */
  private void send(Call event) {
    if (provider == null) return;
    try {
      event.run();
    } catch (Exception | LinkageError e) {
      android.util.Log.w("TileView", "an event for " + tile.flattenToShortString(), e);
    }
  }

  private void call(Call request) {
    try {
      request.run();
    } catch (Exception | LinkageError e) {
      fail(e.toString());
    }
  }

  private void guard(Call step) {
    try {
      step.run();
    } catch (Exception | LinkageError e) {
      Throwable t = e instanceof java.util.concurrent.ExecutionException && e.getCause() != null ? e.getCause() : e;
      android.util.Log.e("TileView", tile.flattenToShortString(), t);
      fail(t.toString());
    }
  }

  private int expectAnswer(String to) {
    answer();
    error = null;
    timeout = () -> {
      timeout = null;
      fail("no answer to the " + to + " in " + ANSWER_MS / 1000 + " s (a failed future is in logcat, tag TileService)");
    };
    main.postDelayed(timeout, ANSWER_MS);
    return ++asked;
  }

  private void answer() {
    if (timeout != null) main.removeCallbacks(timeout);
    timeout = null;
  }

  private void fail(String reason) {
    String why = reason.replaceAll("\\R", " ");  // `tile` answers in one line
    answer();
    asked++;
    main.removeCallbacks(nextEntry);  // the tile before it would be drawn over the reason
    error = why;
    if (removing) {  // nobody sees it
      failed.accept("it did not hear that it was removed: " + why);
      close();
      return;
    }
    // In place of the tile, so a screenshot or a wait on its text ends with the reason rather than with nothing.
    removeAllViews();
    renderer.invalidateCache();
    TextView message = new TextView(activity);
    message.setText("Tile error: " + why);
    message.setTextColor(Color.WHITE);
    message.setTextSize(10);
    message.setGravity(Gravity.CENTER);
    int inset = getResources().getDisplayMetrics().widthPixels / 7;
    message.setPadding(inset, inset, inset, inset);
    addView(message, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
    failed.accept(why);
  }
}
