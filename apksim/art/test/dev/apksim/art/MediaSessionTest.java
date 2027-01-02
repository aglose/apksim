package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** A media session seen by a controller, and AsyncTask's order of calls. */
public final class MediaSessionTest {
  private static final String S = "Ljava/lang/String;", O = "Ljava/lang/Object;";

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj listener(String type, List<String> seen) {
    Obj made = new Obj(type);
    made.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("on"); }
      public Object call(Vm vm, String key, Object[] words) { seen.add(key.substring(0, key.indexOf('('))); return null; }
    };
    return made;
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Obj session = vm.construct(MediaSessions.SESSION, "(Landroid/content/Context;" + S + ")V", vm.framework.stack.peek().activity, "music");
    List<String> commands = new ArrayList<>(), changes = new ArrayList<>();
    vm.call(session, "setCallback", "(" + MediaSessions.CALLBACK + ")V", listener(MediaSessions.CALLBACK, commands));
    Obj controller = vm.construct(MediaSessions.CONTROLLER, "(Landroid/content/Context;" + MediaSessions.TOKEN + ")V",
        vm.framework.stack.peek().activity, vm.call(session, "getSessionToken", "()" + MediaSessions.TOKEN));
    vm.call(controller, "registerCallback", "(" + MediaSessions.WATCHER + ")V", listener(MediaSessions.WATCHER, changes));
    Obj song = vm.construct(MediaSessions.METADATA_BUILDER);
    vm.call(song, "putString", "(" + S + S + ")" + MediaSessions.METADATA_BUILDER, "android.media.metadata.TITLE", "Song");
    vm.call(session, "setMetadata", "(" + MediaSessions.METADATA + ")V", vm.call(song, "build", "()" + MediaSessions.METADATA));
    Object controls = vm.call(controller, "getTransportControls", "()" + MediaSessions.CONTROLS);
    vm.call(controls, "play", "()V");
    vm.call(controls, "seekTo", "(J)V", 5L);
    vm.call(session, "release", "()V");
    vm.framework.tick();
    expect(List.of("onMetadataChanged", "onSessionDestroyed"), changes);
    expect(List.of(), commands); // a released session hears nothing more
    Object known = vm.call(controller, "getMetadata", "()" + MediaSessions.METADATA);
    expect("Song", vm.call(known, "getString", "(" + S + ")" + S, "android.media.metadata.TITLE"));
    expect("Song", vm.call(vm.call(known, "getDescription", "()Landroid/media/MediaDescription;"), "getTitle", "()Ljava/lang/CharSequence;"));

    List<String> order = new ArrayList<>();
    vm.call(session, "<init>", "(Landroid/content/Context;" + S + ")V", vm.framework.stack.peek().activity, "again");
    vm.call(session, "setCallback", "(" + MediaSessions.CALLBACK + ")V", listener(MediaSessions.CALLBACK, order));
    Object again = vm.call(session, "getController", "()" + MediaSessions.CONTROLLER);
    vm.call(vm.call(again, "getTransportControls", "()" + MediaSessions.CONTROLS), "skipToNext", "()V");
    vm.framework.tick();
    expect(List.of("onSkipToNext"), order);

    Object pool = AsyncTasks.field(vm, "SERIAL_EXECUTOR");
    List<Integer> ran = java.util.Collections.synchronizedList(new ArrayList<>());
    var done = new java.util.concurrent.CountDownLatch(20);
    for (int i = 0; i < 20; i++) {
      int n = i;
      vm.call(pool, "execute", "(Ljava/lang/Runnable;)V", Tasks.of(() -> { ran.add(n); done.countDown(); }));
    }
    if (!done.await(10, java.util.concurrent.TimeUnit.SECONDS)) throw new AssertionError("serial tasks: " + ran);
    expect(java.util.stream.IntStream.range(0, 20).boxed().toList(), ran);
    if (AsyncTasks.field(vm, "THREAD_POOL_EXECUTOR") == pool) throw new AssertionError("one executor for both");
    vm.threads.close();
    System.out.println("media session and async task checks passed");
  }
}
