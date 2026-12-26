package dev.apksim.tilehost;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.os.IBinder;
import android.os.RemoteException;
import android.text.TextUtils;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.widget.TextView;
import androidx.compose.remote.core.CoreDocument;
import androidx.compose.remote.core.Operation;
import androidx.compose.remote.core.RemoteClock;
import androidx.compose.remote.core.RemoteComposeBuffer;
import androidx.compose.remote.core.operations.DataListFloat;
import androidx.compose.remote.core.operations.FloatConstant;
import androidx.compose.remote.core.operations.layout.ActionOperation;
import androidx.compose.remote.core.operations.layout.Container;
import androidx.compose.remote.core.operations.layout.ContainerEnd;
import androidx.compose.remote.core.types.IntegerConstant;
import androidx.compose.remote.player.core.RemoteDocument;
import androidx.compose.remote.player.view.RemoteComposePlayer;
import androidx.glance.wear.core.ActiveWearWidgetHandle;
import androidx.glance.wear.core.ContainerInfo;
import androidx.glance.wear.core.RendererVersion;
import androidx.glance.wear.core.WearWidgetParams;
import androidx.glance.wear.core.WearWidgetProviderInfo;
import androidx.glance.wear.core.WearWidgetRawContent;
import androidx.glance.wear.core.WearWidgetUpdateRequest;
import androidx.glance.wear.core.WidgetInstanceId;
import androidx.glance.wear.parcel.ActiveWearWidgetHandleParcel;
import androidx.glance.wear.parcel.IExecutionCallback;
import androidx.glance.wear.parcel.IWearWidgetCallback;
import androidx.glance.wear.parcel.IWearWidgetProvider;
import androidx.glance.wear.parcel.IWearWidgetUpdateRequester;
import androidx.glance.wear.parcel.WearWidgetRawContentParcel;
import androidx.glance.wear.parcel.WearWidgetUpdateRequestParcel;
import java.io.ByteArrayInputStream;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.function.Consumer;

/**
 * One Wear widget, as a watch shows it: binds the app's {@code GlanceWearWidgetService}, asks for a document the size of
 * its container over the {@code IWearWidgetProvider} AIDL, and plays the answer with Remote Compose's player.
 */
@SuppressLint("ViewConstructor")
public final class WidgetView extends ServiceView {
  /** The host action a click runs, and where the content's extras have the intents, by the action's value (WearWidgetCapture). */
  private static final String SEND_PENDING_INTENT = "SendPendingIntent";
  private static final String PENDING_INTENTS = "pending_intents";
  /** All around a container, and the radius of its corners, both of which the document draws. */
  private static final float PADDING_DP = 8, CORNER_DP = 26;
  /** What is left below a widget in a tile's place, of the screen. */
  private static final float BELOW = 0.1736f;
  /**
   * The Remote Compose operations of a watch, by their codes: those that the renderer 1.6.1 of Wear OS 7.1's emulator image takes
   * in a document of Glance Wear's profile. The player does not know that profile. By itself it would refuse seven of these, and
   * draw two that a watch does not.
   */
  private static final Set<Integer> WATCH_OPERATIONS = Set.of(
      0, 2, 4, 14, 16, 38, 39, 40, 42, 43, 44, 45, 46, 47, 48, 51, 52, 53, 54, 55, 56, 57, 58, 59, 63, 64, 65, 66, 67, 80, 81,
      101, 102, 103, 107, 108, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 143, 144,
      145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 163, 164, 165, 166, 167, 168, 170, 171,
      172, 173, 174, 176, 177, 178, 179, 180, 185, 186, 187, 188, 190, 193, 200, 201, 202, 203, 204, 205, 207,
      208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 225, 226, 227, 228, 229, 230, 231, 232, 233,
      234, 235, 236, 237, 239, 250);
  /** What the player says of an operation it was not given, before its code. */
  private static final String UNKNOWN_OPERATION = "Unknown operation encountered ";
  /** The one on the screen, for the content the app sends by itself, from a thread of its own. */
  private static volatile WidgetView shown;

  private final Context renderer;
  private final int container;
  /** What is wrong with the metadata that names the container it prefers, or null. */
  private final String fault;
  private IWearWidgetProvider provider;

  /** CONTAINER is a type of {@link ContainerInfo}, or -1 for the one the widget prefers. */
  public WidgetView(Context activity, Context renderer, ComponentName widget, int id, Consumer<String> failed, int container) {
    super(activity, widget, WearWidgetProviderInfo.ACTION_BIND_WIDGET_PROVIDER, id, failed);
    this.renderer = renderer;
    int preferred = container;
    String wrong = null;
    try {
      if (container < 0) preferred = preferred(activity, widget);
    } catch (Exception e) {
      preferred = ContainerInfo.CONTAINER_TYPE_LARGE;
      wrong = noContainer(e);
    }
    this.container = preferred;
    fault = wrong;
    shown = this;
  }

  static int preferred(Context activity, ComponentName widget) throws Exception {
    return WearWidgetProviderInfo.parseFromService(activity, widget).getPreferredContainerType();
  }

  static String noContainer(Exception why) {
    return "its metadata names no container (one can be given: large, small or tile): " + why;
  }

  public int container() {
    return container;
  }

  @Override
  public void bind() {
    if (fault == null) super.bind();
    else fail(fault);
  }

  @Override
  void connected(IBinder binder, boolean added) {
    provider = IWearWidgetProvider.Stub.asInterface(binder);
    if (added) event(true, () -> added(provider, handle(service, id, container)));
  }

  @Override
  void disconnected() {
    provider = null;
  }

  @Override
  void discard() {}

  @Override
  public void enter() {
    shown = this;
  }

  @Override
  public void leave() {}

  /** Unbound once the app is done with it: what a service's own scope still runs ends when it is destroyed. */
  @Override
  public void remove() {
    shown = null;
    if (provider == null) {
      close();
      return;
    }
    main.postDelayed(this::close, ANSWER_MS);
    event(true, () -> removed(provider, handle(service, id, container), () -> main.post(this::close)));
  }

  @Override
  public void close() {
    super.close();
    removeAllViews();
    if (shown == this) shown = null;
  }

  @Override
  public void refresh() {
    if (provider == null) return;  // asked for once the service is bound
    int request = expectAnswer("widget request");
    requests++;
    float[] size = size();
    WearWidgetParams params = new WearWidgetParams(instance(), container, size[0], size[1], PADDING_DP, PADDING_DP, CORNER_DP,
        RendererVersion.Companion.getSAFE_FALLBACK_VERSION());
    call(() -> provider.onWidgetRequest(params.toParcel(), new IWearWidgetCallback.Stub() {
      @Override
      public void updateWidgetContent(WearWidgetRawContentParcel content) {
        main.post(() -> {
          if (request == asked) guard(() -> play(content));
        });
      }

      @Override
      public int getInterfaceVersion() {
        return VERSION;
      }
    }));
  }

  /**
   * What a container is asked for in dp, without its padding, as a watch's renderer does on round screens of 180 to 240 dp. In a
   * tile's place it is what the name above it and the edge of the screen leave.
   */
  private float[] size() {
    float screen = screen();
    if (container == ContainerInfo.CONTAINER_TYPE_TILE_COMPAT) {
      return new float[] {screen * 0.8f - 2 * PADDING_DP, screen * (1 - BELOW) - (large() ? 57.5f : 53.5f) - 2 * PADDING_DP};
    }
    return new float[] {screen * 0.896f - 2 * PADDING_DP, container == ContainerInfo.CONTAINER_TYPE_SMALL ? 72 : large() ? 112 : 96};
  }

  private float screen() {
    DisplayMetrics m = activity.getResources().getDisplayMetrics();
    return m.widthPixels / m.density;
  }

  /** Where Wear's larger screens begin. */
  private boolean large() {
    return screen() >= 225;
  }

  /** The document draws all of the container, its background and round corners too. */
  private void play(WearWidgetRawContentParcel parcel) throws PackageManager.NameNotFoundException {
    WearWidgetRawContent content = WearWidgetRawContent.Companion.fromParcel(parcel);
    Bundle intents = content.getExtras().getBundle(PENDING_INTENTS);
    RemoteDocument document = new RemoteDocument(read(content.getRcDocument()));
    document.getDocument().addActionCallback(new CoreDocument.ActionCallback() {
      @Override
      public void onAction(String name, Object value) {
        PendingIntent intent = intents == null || !name.equals(SEND_PENDING_INTENT) ? null
            : intents.getParcelable(String.valueOf(value), PendingIntent.class);
        if (intent != null) send(intent);
      }
    });
    RemoteComposePlayer player = new RemoteComposePlayer(renderer);
    player.setDocument(document);
    // It only logs what goes wrong with one.
    if (player.getDocument() != document) throw new IllegalStateException("its document could not be played (logcat, tag RemoteComposePlayer)");
    float density = activity.getResources().getDisplayMetrics().density;
    float[] size = size();
    boolean tile = container == ContainerInfo.CONTAINER_TYPE_TILE_COMPAT;
    LayoutParams at = new LayoutParams(Math.round((size[0] + 2 * PADDING_DP) * density),
        Math.round((size[1] + 2 * PADDING_DP) * density), tile ? Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL : Gravity.CENTER);
    if (tile) at.bottomMargin = Math.round(screen() * BELOW * density);
    removeAllViews();
    if (tile) addView(title(), titleAt(density));
    addView(player, at);
    answer();
    renders++;
  }

  /** What a watch has above a widget in a tile's place: its label, as the renderer does not read a title that comes with the content. */
  private TextView title() throws PackageManager.NameNotFoundException {
    PackageManager packages = activity.getPackageManager();
    TextView view = new TextView(activity);
    view.setText(packages.getServiceInfo(service, 0).loadLabel(packages));
    view.setTextColor(Color.WHITE);
    view.setTextSize(14);
    view.setTypeface(Typeface.create(Typeface.DEFAULT, 500, false));
    view.setLetterSpacing(0.014f);
    view.setMaxLines(1);
    view.setEllipsize(TextUtils.TruncateAt.END);
    view.setMaxWidth(Math.round(getResources().getDisplayMetrics().widthPixels * 0.7125f));
    return view;
  }

  private LayoutParams titleAt(float density) {
    LayoutParams at = new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
    at.topMargin = Math.round((large() ? 31 : 29) * density);
    return at;
  }

  /** The document, if a watch could read it, with the numbers its clicks send loaded. */
  private static CoreDocument read(byte[] bytes) {
    CoreDocument document = new CoreDocument(RemoteClock.SYSTEM);
    try {
      document.initFromBuffer(buffer(bytes));
    } catch (RuntimeException e) {
      String why = String.valueOf(e.getMessage());
      if (!why.startsWith(UNKNOWN_OPERATION)) throw e;
      throw new IllegalStateException("its document has Remote Compose operation " + why.substring(UNKNOWN_OPERATION.length())
          + ", which a watch cannot draw", e);
    }
    document.getOperations().addAll(clickNumbers(bytes));
    return document;
  }

  private static RemoteComposeBuffer buffer(byte[] bytes) {
    RemoteComposeBuffer buffer = RemoteComposeBuffer.fromInputStream(new ByteArrayInputStream(bytes));
    buffer.setVersion(CoreDocument.DOCUMENT_API_LEVEL, 0, WATCH_OPERATIONS);  // the document's own level replaces this one
    return buffer;
  }

  /**
   * The numbers that the document declares inside a click's own actions. A watch loads them; the player loads only the texts
   * there, so each click would send 0, and with it the first intent. Among the document's own operations it loads them too.
   */
  private static List<Operation> clickNumbers(byte[] bytes) {
    ArrayList<Operation> operations = new ArrayList<>();
    buffer(bytes).inflateFromBuffer(operations);  // as written: a container's follow it, up to its end
    List<Operation> numbers = new ArrayList<>();
    ArrayDeque<List<Operation>> open = new ArrayDeque<>(List.of(new ArrayList<>()));
    for (Operation o : operations) {
      if (o instanceof ContainerEnd && open.size() > 1) {
        List<Operation> closed = open.pop();
        if (closed.stream().noneMatch(ActionOperation.class::isInstance)) continue;
        for (Operation n : closed) if (n instanceof IntegerConstant || n instanceof FloatConstant || n instanceof DataListFloat) numbers.add(n);
      } else {
        open.peek().add(o);
        if (o instanceof Container) open.push(new ArrayList<>());
      }
    }
    return numbers;
  }

  /** The service {@code triggerUpdate} binds to send a widget's new content without being asked. */
  public static IBinder updates() {
    return new IWearWidgetUpdateRequester.Stub() {
      @Override
      public int getApiVersion() {
        return API_VERSION;
      }

      @Override
      public void requestUpdate(WearWidgetUpdateRequestParcel request, WearWidgetRawContentParcel content, IExecutionCallback done)
          throws RemoteException {
        WidgetInstanceId instance = WearWidgetUpdateRequest.Companion.fromParcel(request).getInstanceId();
        WidgetView at = shown;
        // Any other has nothing to do: showing a widget asks for it.
        if (at != null && at.instance().equals(instance)) at.main.post(() -> {
          at.answer();
          at.asked++;  // newer than the answer to a request still out
          at.guard(() -> at.play(content));
        });
        done.onSuccess();
      }

      @Override
      public int getInterfaceVersion() {
        return VERSION;
      }
    };
  }

  private WidgetInstanceId instance() {
    return instance(id);
  }

  private static WidgetInstanceId instance(int id) {
    return new WidgetInstanceId(WidgetInstanceId.WIDGET_CAROUSEL_NAMESPACE, id);
  }

  static ActiveWearWidgetHandleParcel handle(ComponentName widget, int id, int container) {
    return new ActiveWearWidgetHandle(widget, instance(id), container).toParcel();
  }

  static void added(IWearWidgetProvider provider, ActiveWearWidgetHandleParcel widget) throws RemoteException {
    provider.onAdded(widget, new Heard(() -> {}));
  }

  /** THEN runs once the app is done with it, from a thread of its own. */
  static void removed(IWearWidgetProvider provider, ActiveWearWidgetHandleParcel widget, Runnable then) throws RemoteException {
    provider.onRemoved(widget, new Heard(then));
  }

  private static final class Heard extends IExecutionCallback.Stub {
    private final Runnable then;

    Heard(Runnable then) {
      this.then = then;
    }

    @Override
    public void onSuccess() {
      then.run();
    }

    @Override
    public void onError(int code, String message) {
      android.util.Log.w("TileView", "a widget's event failed (" + code + "): " + message);
      then.run();
    }

    @Override
    public int getInterfaceVersion() {
      return VERSION;
    }
  }
}
