package dev.apksim.tilehost;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.graphics.Color;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.TextView;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;

/**
 * What {@link TileView} and {@link WidgetView} share: binding the app's service, waiting for its answers, spacing the
 * updates it asks for, and showing a failure in place of the content.
 *
 * <p>Everything here runs on the main thread. The runtime makes one by reflection and calls the public methods.
 */
@SuppressLint("ViewConstructor")
public abstract class ServiceView extends FrameLayout {
  /** How long an app has to answer a request. A failed future is no answer: the library only logs it. */
  static final long ANSWER_MS = 10_000;
  private static final long UPDATE_GAP_MS = 1000;

  final Context activity;
  final ComponentName service;
  final int id;
  final Handler main = new Handler(Looper.getMainLooper());
  private final String action;
  private final Consumer<String> failed;
  private final Runnable updateLater = () -> guard(this::update);

  private final ServiceConnection connection = new ServiceConnection() {
    @Override
    public void onServiceConnected(ComponentName name, IBinder binder) {
      guard(() -> {
        boolean first = added != null && added.getAsBoolean();
        added = null;  // once: this is called again when the service comes back
        connected(binder, first);
        if (removing) {
          answer();  // of the bind
          remove();
          return;
        }
        refresh();
      });
    }

    @Override
    public void onServiceDisconnected(ComponentName name) {
      disconnected();
    }

    @Override
    public void onNullBinding(ComponentName name) {
      fail("its onBind returned null");
    }
  };

  private boolean bound;
  private BooleanSupplier added;
  /** Not on the screen: bound only to hear that the user took it away. */
  boolean removing;
  boolean entered;
  private long lastUpdate = -UPDATE_GAP_MS;
  int requests;
  int renders;
  /** The request being answered: an answer to an earlier one is dropped. */
  int asked;
  private Runnable timeout;
  private String error;

  /** ACTION is what the service is bound by; FAILED hears why its content could not be shown. */
  ServiceView(Context activity, ComponentName service, String action, int id, Consumer<String> failed) {
    super(activity);
    this.activity = activity;
    this.service = service;
    this.action = action;
    this.id = id;
    this.failed = failed;
    setBackgroundColor(Color.BLACK);
  }

  /** The service is there. ADDED: it is to hear that the user has just added this. The request follows. */
  abstract void connected(IBinder binder, boolean added);

  abstract void disconnected();

  /** Asks for the content again. */
  public abstract void refresh();

  /** The failure takes the content's place: nothing may draw it over the reason. */
  abstract void discard();

  public abstract void enter();

  public abstract void leave();

  /** As {@link #close}, for one the user took away: the service hears of that. */
  public abstract void remove();

  /** As {@link #remove}, for one that is not on the screen: its service is bound to hear of it, and asked for nothing. */
  public void removeUnseen() {
    removing = true;
    bind();
  }

  /**
   * As {@link #bind}, for one the user has just added: the service hears of that first. ADDED is asked once the service is there,
   * and until then the user has not added it: whether it is still to hear of it.
   */
  public void add(BooleanSupplier added) {
    this.added = added;
    bind();
  }

  /** Binds the service; the content is asked for when it answers. */
  public void bind() {
    Intent intent = new Intent(action).setComponent(service);
    bound = activity.getApplicationContext().bindService(intent, connection, Context.BIND_AUTO_CREATE);
    if (bound) expectAnswer("bind");
    else fail("it could not be bound");
  }

  /** Unbinds: it is not on the screen any more, though the user still has it. */
  public void close() {
    leave();
    main.removeCallbacksAndMessages(null);
    asked++;
    disconnected();
    if (bound) activity.getApplicationContext().unbindService(connection);
    bound = false;
  }

  /**
   * The app says its content has changed. A request already out is answered first, and updates come {@link #UPDATE_GAP_MS}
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

  final void send(PendingIntent intent) {
    try {
      intent.send();
    } catch (PendingIntent.CanceledException e) {
      android.util.Log.w("TileView", service.flattenToShortString() + ": the intent of a click was cancelled");
    }
  }

  interface Call {
    void run() throws Exception;
  }

  /** A one-way event: nothing to do about one that does not arrive. */
  final void event(boolean there, Call event) {
    if (!there) return;
    try {
      event.run();
    } catch (Exception | LinkageError e) {
      android.util.Log.w("TileView", "an event for " + service.flattenToShortString(), e);
    }
  }

  final void call(Call request) {
    try {
      request.run();
    } catch (Exception | LinkageError e) {
      fail(e.toString());
    }
  }

  final void guard(Call step) {
    try {
      step.run();
    } catch (Exception | LinkageError e) {
      Throwable t = e instanceof java.util.concurrent.ExecutionException && e.getCause() != null ? e.getCause() : e;
      android.util.Log.e("TileView", service.flattenToShortString(), t);
      fail(t.toString());
    }
  }

  final int expectAnswer(String to) {
    answer();
    timeout = () -> {
      timeout = null;
      fail("no answer to the " + to + " in " + ANSWER_MS / 1000 + " s (logcat may say why, tag TileService or WearWidgetProviderImpl)");
    };
    main.postDelayed(timeout, ANSWER_MS);
    return ++asked;
  }

  final void answer() {
    if (timeout != null) main.removeCallbacks(timeout);
    timeout = null;
    error = null;
  }

  final void fail(String reason) {
    String why = reason.replaceAll("\\R", " ");  // `tile` answers in one line
    answer();
    asked++;
    error = why;
    if (removing) {  // nobody sees it
      failed.accept("it did not hear that it was removed: " + why);
      close();
      return;
    }
    // In place of the content, so a screenshot or a wait on its text ends with the reason rather than with nothing.
    removeAllViews();
    discard();
    TextView message = new TextView(activity);
    message.setText("Tile error: " + why);
    message.setTextColor(Color.WHITE);
    message.setTextSize(10);
    message.setGravity(Gravity.CENTER);
    int inset = getResources().getDisplayMetrics().widthPixels / 7;
    message.setPadding(inset, inset, inset, inset);
    addView(message, fill());
    failed.accept(why);
  }

  static LayoutParams fill() {
    return new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
  }
}
