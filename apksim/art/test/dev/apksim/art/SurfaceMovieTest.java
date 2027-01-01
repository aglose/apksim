package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.awt.image.BufferedImage;
import java.lang.ref.WeakReference;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** Surface producers can post between traversals. Replaying a movie must leave their notices alone. */
public final class SurfaceMovieTest {
  private static final int RED = 0xffff0000, GREEN = 0xff00ff00, BLUE = 0xff0000ff;

  private static void check(boolean ok, String message) {
    if (!ok) throw new AssertionError(message);
  }

  private static void pixel(BufferedImage frame, int x, int y, int color) {
    check(frame != null, "missing frame");
    int actual = frame.getRGB(x, y);
    check(actual == color, x + "," + y + " got " + Integer.toHexString(actual) + " expected " + Integer.toHexString(color));
  }

  /** A non-square decoder frame, even on hosts without a video codec. */
  private static void video(Vm vm) {
    int[] frame = {RED, GREEN, BLUE, BLUE, RED, GREEN};
    BufferedImage[] shown = new BufferedImage[1];
    GuestSurface display = new GuestSurface(vm, 2, 3, image -> shown[0] = image, true);
    display.video(frame, 3, 2, -90, 1);
    pixel(shown[0], 0, 0, BLUE);
    pixel(shown[0], 1, 2, BLUE);
    pixel(shown[0], 1, 0, GREEN);
    display.video(frame, 3, 2, 45, 2); // only whole quarter turns count
    pixel(shown[0], 0, 0, RED);

    String type = "Landroid/media/ImageReader;";
    Object reader = vm.callStatic(type, "newInstance", "(IIII)" + type, 1, 1, 35, 2);
    Obj surface = (Obj) vm.call(reader, "getSurface", "()" + GuestSurface.SURFACE);
    ((GuestSurface) surface.data).video(frame, 3, 2, 90, 2345);
    Object image = vm.call(reader, "acquireNextImage", "()Landroid/media/Image;");
    check((int) vm.call(reader, "getWidth", "()I") == 1, "reader default changed");
    check((int) vm.call(image, "getWidth", "()I") == 3 && (int) vm.call(image, "getHeight", "()I") == 2, "decoded size");
    check((long) vm.call(image, "getTimestamp", "()J") == 2345, "decoded timestamp");
    Object[] planes = (Object[]) vm.call(image, "getPlanes", "()[Landroid/media/Image$Plane;");
    java.nio.ByteBuffer y = (java.nio.ByteBuffer) vm.call(planes[0], "getBuffer", "()Ljava/nio/ByteBuffer;");
    check(y.remaining() == 6 && y.get(0) == 82 && y.get(2) == 41, "unrotated red and blue luma");
    check((int) vm.call(planes[1], "getRowStride", "()I") == 4, "odd chroma stride");
    vm.call(image, "close", "()V");
    vm.call(reader, "close", "()V");
  }

  private static void renderer(Vm vm) {
    List<String> events = new ArrayList<>();
    GuestSurface target = new GuestSurface(vm, 4, 3, image -> events.add("post"));
    String type = "Landroid/graphics/HardwareRenderer;";
    Obj renderer = vm.construct(type);
    vm.call(renderer, "setSurface", "(" + GuestSurface.SURFACE + ")V", target.surface);
    Object request = vm.call(renderer, "createRenderRequest", "()" + SurfaceRenderer.REQUEST);
    vm.call(request, "setFrameCommitCallback", "(Ljava/util/concurrent/Executor;Ljava/lang/Runnable;)" + SurfaceRenderer.REQUEST,
        (java.util.concurrent.Executor) Runnable::run, (Runnable) () -> events.add("commit"));
    vm.call(renderer, "stop", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 4 && events.isEmpty(), "stopped renderer drew");
    vm.call(renderer, "start", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 0, "render failed");
    check(events.equals(List.of("post", "commit")), "commit order " + events);
    vm.call(renderer, "destroy", "()V");
    check((int) vm.call(request, "syncAndDraw", "()I") == 2 && target.valid(), "destroy lost the app's Surface");
  }

  private static Obj parceled(Vm vm, Obj surface, int flags) {
    Obj copy = vm.allocate(GuestSurface.SURFACE);
    Object parcel = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    vm.call(surface, "writeToParcel", "(" + Parcels.TYPE + "I)V", parcel, flags);
    vm.call(parcel, "setDataPosition", "(I)V", 0);
    vm.call(copy, "readFromParcel", "(" + Parcels.TYPE + ")V", parcel);
    vm.call(parcel, "recycle", "()V");
    return copy;
  }

  private static void refused(Class<?> type, Runnable call, String what) {
    try { call.run(); }
    catch (Vm.Thrown t) {
      check(t.value.toString().startsWith(type.getName()), what + " threw " + t.value);
      return;
    }
    throw new AssertionError(what + " went through");
  }

  private static final String LOCK = "(Landroid/graphics/Rect;)Landroid/graphics/Canvas;", UNLOCK = "(Landroid/graphics/Canvas;)V";

  /** A Surface that lets go of a producer leaves it unlocked for the others. */
  private static void locked(Vm vm) {
    int[] posts = {0};
    GuestSurface shared = new GuestSurface(vm, 4, 3, image -> posts[0]++);
    for (int how = 0; how < 4; how++) {
      boolean returned = how == 3;
      Obj goes = returned ? shared.surface : parceled(vm, shared.surface, 0);
      Obj stays = returned ? parceled(vm, shared.surface, 0) : shared.surface;
      Object canvas = how == 1 ? vm.call(goes, "lockHardwareCanvas", "()Landroid/graphics/Canvas;") : vm.call(goes, "lockCanvas", LOCK, (Object) null);
      refused(IllegalArgumentException.class, () -> vm.call(stays, "lockCanvas", LOCK, (Object) null), "a second lock");
      GuestSurface other = new GuestSurface(vm, 1, 1, image -> {});
      if (returned) parceled(vm, goes, 1);
      else if (how == 2) { // reading into it lets go as well
        Object parcel = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
        vm.call(other.surface, "writeToParcel", "(" + Parcels.TYPE + "I)V", parcel, 0);
        vm.call(parcel, "setDataPosition", "(I)V", 0);
        vm.call(goes, "readFromParcel", "(" + Parcels.TYPE + ")V", parcel);
      } else vm.call(goes, "release", "()V");
      refused(how == 2 ? IllegalArgumentException.class : IllegalStateException.class,
          () -> vm.call(goes, "unlockCanvasAndPost", UNLOCK, canvas), "the unlock of a Surface that let go");
      check(posts[0] == how, "the dropped canvas was posted");
      vm.call(stays, "unlockCanvasAndPost", UNLOCK, vm.call(stays, "lockCanvas", LOCK, (Object) null));
      check(posts[0] == how + 1, "the other Surface did not post");
    }
    // One that lets go while another holds the canvas leaves that one alone.
    Obj copy = shared.wrapper(), holds = shared.wrapper();
    Object canvas = vm.call(holds, "lockCanvas", LOCK, (Object) null);
    vm.call(copy, "release", "()V");
    vm.call(holds, "unlockCanvasAndPost", UNLOCK, canvas);
    check(posts[0] == 5, "another Surface's release ended the canvas");
  }

  /** What draws into a Surface has the producer for itself: the app may release its own, or return it, meanwhile. */
  private static void consumers(Vm vm) {
    String reader = "Landroid/media/ImageReader;", writer = "Landroid/media/ImageWriter;", image = "Landroid/media/Image;",
        renderer = "Landroid/graphics/HardwareRenderer;", player = "Landroid/media/MediaPlayer;", sync = "Landroid/media/MediaSync;",
        surface = GuestSurface.SURFACE, valid = "()Z", none = "()V";
    Object from = vm.callStatic(reader, "newInstance", "(IIII)" + reader, 4, 3, 1, 4);
    Obj own = (Obj) vm.call(from, "getSurface", "()" + surface);
    Object write = vm.callStatic(writer, "newInstance", "(" + surface + "I)" + writer, own, 2);
    Obj render = vm.construct(renderer), play = vm.construct(player), synced = vm.construct(sync);
    vm.call(render, "setSurface", "(" + surface + ")V", own);
    vm.call(play, "setSurface", "(" + surface + ")V", own);
    vm.call(synced, "setSurface", "(" + surface + ")V", own);
    Obj copy = parceled(vm, own, 1);
    check((int) vm.call(own, "isValid", valid) == 0 && (int) vm.call(copy, "isValid", valid) == 1, "the Surface was not returned");
    vm.call(write, "queueInputImage", "(" + image + ")V", vm.call(write, "dequeueInputImage", "()" + image));
    check(vm.call(from, "acquireNextImage", "()" + image) != null, "the writer lost its producer");
    Object request = vm.call(render, "createRenderRequest", "()" + SurfaceRenderer.REQUEST);
    check((int) vm.call(request, "syncAndDraw", "()I") == 0, "the renderer lost its producer");
    check(vm.call(from, "acquireNextImage", "()" + image) != null, "the renderer's frame is lost");
    check(vm.call(play, "activeSurface", "()" + surface) != null, "the player lost its producer");
    check((int) vm.call(vm.call(synced, "createInputSurface", "()" + surface), "isValid", valid) == 1, "the sync lost its producer");

    // Nothing new starts with a Surface that has let go.
    refused(IllegalArgumentException.class, () -> vm.callStatic(writer, "newInstance", "(" + surface + "I)" + writer, own, 2), "a writer of it");
    refused(IllegalArgumentException.class, () -> vm.call(render, "setSurface", "(" + surface + ")V", own), "a renderer of it");
    Obj bitmap = Bitmaps.peer(vm, GuestCanvas.buffer(4, 3)), handler = vm.construct("Landroid/os/Handler;");
    String listener = "Landroid/view/PixelCopy$OnPixelCopyFinishedListener;";
    refused(IllegalArgumentException.class, () -> vm.callStatic(PixelCopies.TYPE, "request",
        "(" + surface + "Landroid/graphics/Bitmap;" + listener + "Landroid/os/Handler;)V", own, bitmap, new Obj(listener), handler), "a PixelCopy of it");

    // A closed reader takes nothing more.
    vm.call(from, "close", none);
    vm.call(write, "queueInputImage", "(" + image + ")V", vm.call(write, "dequeueInputImage", "()" + image));
  }

  /** The ways an app lets go of a Surface. */
  private static void letGo(Vm vm, Obj surface, boolean parcel) {
    if (parcel) parceled(vm, surface, 1);
    else vm.call(surface, "release", "()V");
    check((int) vm.call(surface, "isValid", "()Z") == 0, "the Surface is not released");
    refused(IllegalStateException.class, () -> vm.call(surface, "lockCanvas", LOCK, (Object) null), "a canvas of a released Surface");
  }

  /** A player draws on after the app's Surface is released, until its consumer goes. Returns the producers, for which only garbage is left. */
  private static List<WeakReference<GuestSurface>> players(Vm vm, boolean parcel) throws InterruptedException {
    String surface = GuestSurface.SURFACE, player = "Landroid/media/MediaPlayer;", none = "()V";
    Obj texture = vm.construct(Textures.TYPE, "(Z)V", 0);
    vm.call(texture, "setDefaultBufferSize", "(II)V", 4, 3);
    Obj play = vm.construct(player), synced = vm.construct("Landroid/media/MediaSync;"), held = vm.construct(player);
    var producers = new ArrayList<WeakReference<GuestSurface>>();
    for (Obj to : List.of(synced, held, play)) {
      Obj own = vm.construct(surface, "(" + Textures.TYPE + ")V", texture);
      producers.add(new WeakReference<>((GuestSurface) own.data));
      if (to == held) { // by a SurfaceHolder of the app's
        Obj holder = new Obj(GuestSurface.HOLDER);
        holder.data = new Dynamic.Target() {
          public boolean matches(String key) { return key.startsWith("getSurface("); }
          public Object call(Vm guest, String key, Object[] words) { return own; }
        };
        vm.call(to, "setDisplay", "(" + GuestSurface.HOLDER + ")V", holder);
      } else vm.call(to, "setSurface", "(" + surface + ")V", own);
      letGo(vm, own, parcel);
    }
    drawn(vm, texture, play, synced, held);
    vm.call(texture, "setDefaultBufferSize", "(II)V", 6, 5); // the texture still knows who draws into it
    check(producers.get(2).get().width() == 6, "the player's buffers have the old size");
    vm.call(synced, "release", none);
    vm.call(held, "release", none);
    gone(producers.subList(0, 2), "a released player keeps its producer");
    vm.call(texture, "release", none);
    check(vm.call(play, "activeSurface", "()" + surface) == null, "the player draws into a released texture");
    return producers;
  }

  private static void released(Vm vm) throws InterruptedException {
    String surface = GuestSurface.SURFACE;
    for (boolean parcel : new boolean[] {false, true}) gone(players(vm, parcel), "the producer of a player that is garbage stays");

    // A closed reader ends its producer, whoever has let go or still has it.
    String reader = "Landroid/media/ImageReader;";
    Object from = vm.callStatic(reader, "newInstance", "(IIII)" + reader, 4, 3, 1, 4);
    Obj own = (Obj) vm.call(from, "getSurface", "()" + surface), play = vm.construct("Landroid/media/MediaPlayer;");
    vm.call(play, "setSurface", "(" + surface + ")V", own);
    letGo(vm, own, false);
    check(vm.call(play, "activeSurface", "()" + surface) != null, "the player lost the reader");
    vm.call(from, "close", "()V");
    check(vm.call(play, "activeSurface", "()" + surface) == null, "the player draws into a closed reader");
  }

  /** The frame that each draws with a canvas, as a player does, reaches the texture. */
  private static void drawn(Vm vm, Obj texture, Obj play, Obj synced, Obj held) {
    String surface = "()" + GuestSurface.SURFACE;
    long shown = 0;
    for (Obj on : List.of((Obj) vm.call(play, "activeSurface", surface), (Obj) vm.call(synced, "createInputSurface", surface),
        (Obj) vm.call(held, "activeSurface", surface))) {
      vm.call(on, "unlockCanvasAndPost", UNLOCK, vm.call(on, "lockCanvas", LOCK, (Object) null));
      vm.call(texture, "updateTexImage", "()V");
      long time = (long) vm.call(texture, "getTimestamp", "()J");
      check(time > shown, "no frame for the texture after the release");
      shown = time;
    }
  }

  private static void gone(List<WeakReference<GuestSurface>> producers, String what) throws InterruptedException {
    for (int i = 0; i < 100 && producers.stream().anyMatch(p -> p.get() != null); i++) { System.gc(); Thread.sleep(20); }
    check(producers.stream().allMatch(p -> p.get() == null), what);
  }

  /** A canvas that is locked when its Surface is released is drawn on still, and its unlock throws and leaves no lock behind. */
  private static void releasedWhileLocked(Vm vm) {
    Obj texture = vm.construct(Textures.TYPE, "(Z)V", 0), play = vm.construct("Landroid/media/MediaPlayer;");
    vm.call(texture, "setDefaultBufferSize", "(II)V", 4, 3);
    for (String lock : List.of("lockCanvas", "lockHardwareCanvas")) {
      Obj own = vm.construct(GuestSurface.SURFACE, "(" + Textures.TYPE + ")V", texture);
      vm.call(play, "setSurface", "(" + GuestSurface.SURFACE + ")V", own);
      Object canvas = lock.equals("lockCanvas") ? vm.call(own, lock, LOCK, (Object) null) : vm.call(own, lock, "()Landroid/graphics/Canvas;");
      vm.call(own, "release", "()V");
      vm.call(canvas, "drawColor", "(I)V", -1);
      refused(IllegalStateException.class, () -> vm.call(own, "unlockCanvasAndPost", UNLOCK, canvas), lock + " posted after the release");
      Obj on = (Obj) vm.call(play, "activeSurface", "()" + GuestSurface.SURFACE);
      vm.call(on, "unlockCanvasAndPost", UNLOCK, vm.call(on, "lockCanvas", LOCK, (Object) null));
    }
  }

  /** What has a view's Surface draws on when the app releases it, and stops when the view has none. */
  private static void releasedByTheApp(Vm vm, Windows windows, Surfaces.Surface view) {
    Obj own = view.surface.surface, holder = view.getHolder(), play = vm.construct("Landroid/media/MediaPlayer;");
    String lock = "()Landroid/graphics/Canvas;", active = "()" + GuestSurface.SURFACE;
    vm.call(play, "setDisplay", "(" + GuestSurface.HOLDER + ")V", holder);
    Object canvas = vm.call(holder, "lockCanvas", lock);
    letGo(vm, own, false);
    refused(IllegalStateException.class, () -> vm.call(holder, "unlockCanvasAndPost", UNLOCK, canvas), "the holder's unlock of a released Surface");
    check(vm.call(holder, "lockCanvas", lock) == null, "the holder of a released Surface has a canvas");
    windows.frame();
    Obj on = (Obj) vm.call(play, "activeSurface", active);
    check(on != null, "the player lost the view");
    vm.call(on, "unlockCanvasAndPost", UNLOCK, vm.call(on, "lockCanvas", LOCK, (Object) null));
    view.setVisibility(4);
    windows.frame();
    check(vm.call(play, "activeSurface", active) == null, "the player draws into a view that is hidden");
    view.setVisibility(0);
    windows.frame();
    check((int) vm.call(own, "isValid", "()Z") == 1, "the view has no Surface when it is back");
    check(vm.call(play, "activeSurface", active) == null, "the old player draws into the recreated Surface");
  }

  /** A SurfaceView that hides or leaves its window and comes back gets a fresh producer: old producers cannot draw into the new one. */
  private static void recreated(Vm vm, Windows windows, Group panel, Surfaces.Surface view, Win win) throws InterruptedException {
    String surface = GuestSurface.SURFACE, valid = "()Z", active = "()" + surface,
        writer = "Landroid/media/ImageWriter;", image = "Landroid/media/Image;", none = "()V";
    Obj holder = view.getHolder(), own = (Obj) vm.call(holder, "getSurface", active);
    int x = win.x + 8, y = win.y + 8;

    // Resizing while visible keeps the same producer so existing players/syncs draw on.
    GuestSurface beforeResize = (GuestSurface) own.data;
    Obj keptPlayer = vm.construct("Landroid/media/MediaPlayer;");
    vm.call(keptPlayer, "setSurface", "(" + surface + ")V", own);
    vm.call(holder, "setFixedSize", "(II)V", 3, 3);
    windows.frame();
    check(own.data == beforeResize && vm.call(keptPlayer, "activeSurface", active) != null, "resize replaced a live SurfaceView producer");
    vm.call(keptPlayer, "release", none);
    beforeResize = null;

    // Test all three ways a SurfaceView loses and regains its surface: visibility, detach/reattach, and window hide/show.
    List<WeakReference<GuestSurface>> retired = new ArrayList<>();
    for (int how = 0; how < 3; how++) retired.add(recreatedOnce(vm, windows, panel, view, win, how));
    gone(retired, "retired SurfaceView GuestSurface stays reachable");
  }

  private static WeakReference<GuestSurface> recreatedOnce(Vm vm, Windows windows, Group panel, Surfaces.Surface view, Win win, int how) {
    String surface = GuestSurface.SURFACE, valid = "()Z", active = "()" + surface,
        writer = "Landroid/media/ImageWriter;", image = "Landroid/media/Image;", none = "()V";
    Obj holder = view.getHolder(), own = (Obj) vm.call(holder, "getSurface", active);
    int x = win.x + 8, y = win.y + 8;

    GuestSurface old = (GuestSurface) own.data;
    check(old != null && old.valid(), "expected live SurfaceView producer");
    WeakReference<GuestSurface> ref = new WeakReference<>(old);

    Obj playDisplay = vm.construct("Landroid/media/MediaPlayer;");
    Obj playSurface = vm.construct("Landroid/media/MediaPlayer;");
    Obj sync = vm.construct("Landroid/media/MediaSync;");
    Obj renderer = vm.construct("Landroid/graphics/HardwareRenderer;");
    vm.call(playDisplay, "setDisplay", "(" + GuestSurface.HOLDER + ")V", holder);
    vm.call(playSurface, "setSurface", "(" + surface + ")V", own);
    vm.call(sync, "setSurface", "(" + surface + ")V", own);
    Obj syncInput = (Obj) vm.call(sync, "createInputSurface", active);
    vm.call(renderer, "setSurface", "(" + surface + ")V", own);
    Object req = vm.call(renderer, "createRenderRequest", "()" + SurfaceRenderer.REQUEST);
    Object iw = vm.callStatic(writer, "newInstance", "(" + surface + "I)" + writer, own, 2);
    Obj codecSurface = old.wrapper();
    Obj copy = parceled(vm, own, 0);

    // A canvas locked on the holder across detach must unlock cleanly without drawing into the next surface.
    Object heldCanvas = how == 0 ? vm.call(holder, "lockCanvas", "()Landroid/graphics/Canvas;") : null;
    if (heldCanvas != null) vm.call(heldCanvas, "drawColor", "(I)V", RED);

    if (how == 0) {
      view.setVisibility(4);
      windows.frame();
    } else if (how == 1) {
      panel.removeView(view);
      windows.frame();
    } else {
      win.show(false);
    }
    check((int) vm.call(own, "isValid", valid) == 0 && !old.valid(), "view Surface still valid while gone (" + how + ")");

    // Producers given an invalid SurfaceView surface while it is gone must not latch onto the next one.
    Obj lateDisplay = vm.construct("Landroid/media/MediaPlayer;");
    Obj lateSurface = vm.construct("Landroid/media/MediaPlayer;");
    Obj lateSync = vm.construct("Landroid/media/MediaSync;");
    vm.call(lateDisplay, "setDisplay", "(" + GuestSurface.HOLDER + ")V", holder);
    vm.call(lateSurface, "setSurface", "(" + surface + ")V", own);
    vm.call(lateSync, "setSurface", "(" + surface + ")V", own);
    Obj lateSyncInput = (Obj) vm.call(lateSync, "createInputSurface", active);

    if (how == 0) {
      view.setVisibility(0);
      windows.frame();
    } else if (how == 1) {
      panel.addView(view, Views.frame(vm, 16, 16));
      windows.frame();
    } else {
      win.show(true);
      windows.frame();
    }

    if (heldCanvas != null) vm.call(holder, "unlockCanvasAndPost", UNLOCK, heldCanvas);

    check(vm.call(holder, "getSurface", active) == own, "SurfaceView changed its Surface object");
    check((int) vm.call(own, "isValid", valid) == 1, "recreated Surface is not valid");
    check(own.data instanceof GuestSurface next && next != old && next.valid(), "SurfaceView reused the old GuestSurface (" + how + ")");

    // None of the old producers (or those attached while gone) may draw into the new surface.
    check(vm.call(playDisplay, "activeSurface", active) == null, "old setDisplay player active after return");
    check(vm.call(playSurface, "activeSurface", active) == null, "old setSurface player active after return");
    check(vm.call(lateDisplay, "activeSurface", active) == null, "late setDisplay player active after return");
    check(vm.call(lateSurface, "activeSurface", active) == null, "late setSurface player active after return");
    check((int) vm.call(syncInput, "isValid", valid) == 0, "old MediaSync input valid after return");
    check((int) vm.call(lateSyncInput, "isValid", valid) == 0, "late MediaSync input valid after return");
    check((int) vm.call(copy, "isValid", valid) == 0, "old parceled Surface valid after return");
    refused(IllegalStateException.class, () -> vm.call(copy, "lockCanvas", LOCK, (Object) null), "lock on old parceled Surface");
    check((int) vm.call(req, "syncAndDraw", "()I") == 2, "old HardwareRenderer drew into recreated Surface");
    check((int) MediaCodecPeer.call(vm, "renderFrame(Landroid/view/Surface;[IIIIJ)Z",
        new Object[]{codecSurface, new int[]{RED, RED, RED, RED, RED, RED, RED, RED, RED}, 3, 3, 0, 1L}) == 0,
        "old MediaCodec surface drew into recreated Surface");
    vm.call(iw, "queueInputImage", "(" + image + ")V", vm.call(iw, "dequeueInputImage", "()" + image));
    old.post(new int[]{RED, RED, RED, RED, RED, RED, RED, RED, RED}, 3, 3, 3);
    check(!((GuestSurface) own.data).painted(), "old producer painted into recreated Surface (" + how + ")");
    pixel(windows.movieFrame(), x, y, BLUE);

    // A new draw on the returned view's holder shows up normally.
    Object freshCanvas = vm.call(holder, "lockCanvas", "()Landroid/graphics/Canvas;");
    check(freshCanvas != null, "fresh holder.lockCanvas returned null");
    vm.call(freshCanvas, "drawColor", "(I)V", GREEN);
    vm.call(holder, "unlockCanvasAndPost", UNLOCK, freshCanvas);
    pixel(windows.movieFrame(), x, y, GREEN);

    vm.call(playDisplay, "release", none);
    vm.call(playSurface, "release", none);
    vm.call(lateDisplay, "release", none);
    vm.call(lateSurface, "release", none);
    vm.call(sync, "release", none);
    vm.call(lateSync, "release", none);
    vm.call(renderer, "destroy", none);
    vm.call(iw, "close", none);
    vm.call(copy, "release", none);
    return ref;
  }

  /** A view's Surface returned through a Parcel is released, and is the view's again at its next size. */
  private static void parcel(Vm vm, Windows windows, Surfaces.Surface view) {
    Obj own = view.surface.surface, copy = parceled(vm, own, 1); // PARCELABLE_WRITE_RETURN_VALUE
    check((int) vm.call(own, "isValid", "()Z") == 0, "the Surface that was returned is not released");
    check((int) vm.call(copy, "isValid", "()Z") == 1, "the copy is not valid");
    windows.frame();
    check((int) vm.call(own, "isValid", "()Z") == 0, "a frame of the same size made the view a Surface");
    vm.call(view.getHolder(), "setFixedSize", "(II)V", 2, 2);
    windows.frame();
    check((int) vm.call(own, "isValid", "()Z") == 1, "the view has no Surface at its next size");
    vm.call(copy, "release", "()V");
    check((int) vm.call(copy, "isValid", "()Z") == 0, "the copy is not released");
    check((int) vm.call(own, "isValid", "()Z") == 1, "the copy's release ended the view's Surface");
  }

  public static void main(String[] args) throws InterruptedException {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    video(vm);
    renderer(vm);
    locked(vm);
    consumers(vm);
    released(vm);
    releasedWhileLocked(vm);
    Windows windows = vm.framework.windows;
    vm.framework.launch(Framework.ACTIVITY);
    Screen screen = vm.framework.stack.element();
    Group panel = Views.make(vm, Framework.FRAME, screen.activity, Group.class);
    panel.setBackgroundColor(BLUE);
    Surfaces.Surface surface = Views.make(vm, GuestSurface.VIEW, screen.activity, Surfaces.Surface.class);
    Surfaces.Texture texture = Views.make(vm, "Landroid/view/TextureView;", screen.activity, Surfaces.Texture.class);
    panel.addView(surface, Views.frame(vm, 16, 16));
    panel.addView(texture, Views.frame(vm, 16, 16));
    texture.setTranslationX(20);
    Obj matrix = new Obj("Landroid/graphics/Matrix;");
    matrix.data = AffineTransform.getTranslateInstance(4, 0);
    texture.setTransform(matrix);
    vm.call(surface.getHolder(), "setFixedSize", "(II)V", 1, 1);
    Lp.Window params = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    params.init(48, 24, 20, 500, 1000, 8, -3);
    Win win = windows.add(panel, params, screen);
    vm.movies = new TestMovies(new TestMovies.Config(Path.of("."), false, 48, 24, 10), "Fixture", "surfaces");
    windows.frame(); // Both views are clean before their first post.
    int x = win.x, y = win.y + 8;
    BufferedImage empty = windows.movieFrame();
    pixel(empty, x + 8, y, BLUE);
    pixel(empty, x + 28, y, BLUE);

    List<String> notices = new ArrayList<>();
    Obj listener = new Obj("Landroid/view/TextureView$SurfaceTextureListener;");
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onSurfaceTexture"); }
      public Object call(Vm vm, String key, Object[] words) { notices.add(key.substring(0, key.indexOf('('))); return null; }
    };
    texture.setSurfaceTextureListener(listener);
    GuestSurface producer = texture.eglWindow(texture.getSurfaceTexture());
    surface.surface.active().post(new int[]{RED}, 1, 1, 1);
    producer.post(new int[]{GREEN & 0xffffff}, 1, 1, 1); // opaque texture ignores producer alpha
    BufferedImage first = windows.movieFrame();
    pixel(first, x + 8, y, RED);
    pixel(first, x + 22, y, BLUE);
    pixel(first, x + 28, y, GREEN);
    pixel(first, x + 38, y, BLUE);
    surface.surface.active().post(new int[]{GREEN}, 1, 1, 1);
    producer.post(new int[]{RED}, 1, 1, 1);
    BufferedImage next = windows.movieFrame();
    pixel(next, x + 8, y, GREEN);
    pixel(next, x + 28, y, RED);
    pixel(first, x + 28, y, GREEN);
    check(notices.isEmpty(), "capture delivered " + notices);
    windows.frame();
    pixel(windows.movieFrame(), x + 28, y, RED);
    windows.frame();
    check(notices.equals(List.of("onSurfaceTextureUpdated")), "expected one update, got " + notices);
    // Child bounding insets crop only the SurfaceView. The ordinary texture still draws.
    Object control = vm.call(surface.peer, "getRootSurfaceControl", "()Landroid/view/AttachedSurfaceControl;");
    String rect = "(Landroid/graphics/Rect;)V";
    try {
      vm.call(control, "setChildBoundingInsets", rect, Rects.make(vm, -1, 0, 0, 0));
      throw new AssertionError("negative crop inset accepted");
    } catch (Vm.Thrown t) {
      if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t;
    }
    Obj crop = Rects.make(vm, 8, 0, 24, 0);
    vm.call(control, "setChildBoundingInsets", rect, crop);
    Rects.set(crop, 0, 0, 0, 0);
    windows.frame();
    BufferedImage cropped = windows.movieFrame();
    pixel(cropped, x + 7, y, BLUE);
    pixel(cropped, x + 8, y, GREEN);
    pixel(cropped, x + 28, y, RED);
    vm.call(control, "setChildBoundingInsets", rect, crop);
    windows.frame();
    pixel(windows.movieFrame(), x + 7, y, GREEN);
    parcel(vm, windows, surface);
    releasedByTheApp(vm, windows, surface);
    recreated(vm, windows, panel, surface, win);
    vm.movies.finish(false);
    System.out.println("surface movie pixels and texture updates passed");
  }
}
