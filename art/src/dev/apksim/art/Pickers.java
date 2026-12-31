package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.EventQueue;
import java.awt.FileDialog;
import java.awt.Frame;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Requests for a file, a folder, a place to save a file or a photo of the simulated camera. The kit's documentsui.Request
 * has the screens and makes the answer. Here is which activity asked and hears it, the Mac's file panel, and `pick`.
 * One at a time, as the screen is the device's. Main thread.
 */
final class Pickers {
  static final String REQUEST = "Lcom/android/documentsui/Request;";
  private static final String ACTIVITY = "Landroid/app/Activity;", S = "Ljava/lang/String;";

  static final String CAMERA = "android.permission.CAMERA";

  private final Vm vm;
  /** With a window: the frame its file panel belongs to. */
  Frame window;

  private Obj request;
  /** Its screen is over this one, and the answer goes to the activity that asked, if it asked for one. */
  private Screen over, from;
  private int code;
  /** The one of these that is on: what was posted for an earlier one finds another here. */
  private Framework.Start asked;
  private FileDialog panel;

  private Pickers(Vm vm) { this.vm = vm; }
  static Pickers of(Vm vm) { return vm.state(Pickers.class, Pickers::new); }

  /** An app that declares CAMERA and does not hold it may not ask for a photo either. */
  static boolean denied(Vm vm, Intents i) {
    AndroidContext context = vm.framework.context;
    return "android.media.action.IMAGE_CAPTURE".equals(i.action) && context.declared(CAMERA) && context.permission(CAMERA) != 0;
  }

  /** The front activity goes to the picker, which is a screen of the system's. */
  void ask(Framework.Start start) {
    Framework fw = vm.framework;
    Screen asks = start.from() == null ? fw.stack.element() : start.from();
    if (asked != null && (asks == from || over == null || over == fw.stack.peek())) { // one is up, or about to be
      System.err.println("[apksim] a picker is up already: the second one is cancelled");
      if (start.from() != null && start.request() >= 0) fw.answer(start.from(), new Framework.Result(start.request(), 0, null));
      return;
    }
    if (asked != null) { // it is under an activity started since, where nobody can answer it
      System.err.println("[apksim] another activity asks: the picker under it is cancelled");
      Obj hidden = request;
      if (hidden != null) vm.call(hidden, "close", "()V");
      answered(hidden, 0, null);
    }
    asked = start;
    from = asks;
    code = start.request();
    leave(start);
  }
  private void leave(Framework.Start start) {
    vm.framework.prompts.leave(screen -> open(screen, start), () -> {
      if (asked != start) return;
      if (vm.framework.stack.peek() == from && !from.finishing) leave(start); // made again before the picker was up
      else answered(null, 0, null);
    });
  }

  private void open(Screen screen, Framework.Start start) {
    if (asked != start) { vm.framework.prompts.returned(screen); return; }
    over = screen;
    if (screen != vm.framework.stack.peek() || screen.finishing) { answered(null, 0, null); return; }
    Obj mine = request = vm.construct(REQUEST, "(" + ACTIVITY + Intents.TYPE + ")V", screen.activity, start.intent());
    Object[] about = (Object[]) vm.call(mine, "about", "()[" + S);
    System.err.println("[apksim] " + about[0]);
    if (about.length > 1 && inbox() != null)
      System.err.println("[apksim] the sandbox keeps the Mac's files from the app: copy one to " + inbox() + " to `pick` it there");
    // In the sandbox the Mac's panel would list folders that nothing here can read.
    if (window != null && about.length > 1 && inbox() == null) panel(mine, (String) about[1], !((String) about[2]).isEmpty());
    else vm.call(mine, "show", "()V");
  }

  /** The Mac's own file panel. It waits on a thread of its own, and the answer comes back to the main one. */
  private void panel(Obj mine, String types, boolean multiple) {
    FileDialog dialog = panel = new FileDialog(window, "", FileDialog.LOAD);
    dialog.setMultipleMode(multiple);
    dialog.setFilenameFilter((folder, name) -> matches(name, types));
    Thread t = new Thread(() -> {
      dialog.setVisible(true);
      File[] chosen = dialog.getFiles();
      dialog.dispose();
      List<String> paths = new ArrayList<>();
      for (File f : chosen) paths.add(f.getPath());
      vm.framework.loopers.postMain(() -> { if (request == mine) System.err.println("[apksim] " + files(paths)); });
    }, "apksim-file-panel");
    t.setDaemon(true);
    t.start();
  }

  private static boolean matches(String name, String types) {
    if (types.contains("*/*")) return true;
    int dot = name.lastIndexOf('.');
    String type = dot < 0 ? null : Mimes.type(name.substring(dot + 1).toLowerCase(Locale.ROOT));
    if (type != null) for (String each : types.split(",")) {
      String w = each.strip();
      if (w.equals(type) || w.endsWith("/*") && type.startsWith(w.substring(0, w.length() - 1))) return true;
    }
    return false;
  }

  private void closePanel() {
    FileDialog open = panel;
    panel = null;
    if (open != null) EventQueue.invokeLater(open::dispose);
  }

  static Object call(Vm vm, String key, Object[] a) {
    if (key.startsWith("photo(")) return Camera.enabled(vm) ? Camera.of(vm).still() : null;
    of(vm).answered((Obj) a[0], (int) a[1], (Obj) a[2]);
    return null;
  }

  private void answered(Obj mine, int result, Obj data) {
    if (request != mine) return;
    Screen screen = over, to = from;
    int number = code;
    forget();
    if (data != null) Providers.of(vm).grant(Intents.of(data));
    if (screen != null) vm.framework.prompts.returned(screen);
    if (number >= 0) vm.framework.answer(to, new Framework.Result(number, result, data));
  }
  private void forget() {
    request = null;
    asked = null;
    over = from = null;
    closePanel();
  }

  /** An activity was made again. The picker's window went with the old one. */
  boolean replace(Screen old, Screen next) {
    if (from == old) from = next;
    if (request == null || over != old) return false;
    over = next;
    Obj mine = request;
    if (panel == null) vm.framework.loopers.postMain(() -> { if (request == mine && over == next) vm.call(mine, "moveTo", "(" + ACTIVITY + ")V", next.activity); });
    return true;
  }

  /** An activity is gone for good. */
  void finished(Screen screen) {
    if (request == null && screen == from) forget();
    if (request == null || screen != over && screen != from) return;
    System.err.println("[apksim] the activity that opened the picker is gone: closed");
    Obj mine = request;
    Screen front = over;
    forget();
    vm.call(mine, "close", "()V");
    if (front != screen) vm.framework.prompts.returned(front);
  }

  /** pick [FILE...|/sdcard/PATH|cancel]. deviceOnly: from adb, which may not have the app read a file of the Mac. */
  String command(String arg, boolean deviceOnly) {
    if (deviceOnly && !arg.isBlank() && !arg.strip().equals("cancel") && !device(arg.strip())) return DEVICE_ONLY;
    if (request == null) return "error: no picker is waiting";
    Object[] about = (Object[]) vm.call(request, "about", "()[" + S);
    boolean files = about.length > 1;
    String path = arg.strip();
    if (files) {
      if (path.equals("cancel")) return files(List.of());
      List<String> all = List.of(path.split("\\s+"));
      if (deviceOnly && !path.isEmpty() && !all.stream().allMatch(Pickers::device)) return DEVICE_ONLY; // each of them, as split here
      return path.isEmpty() ? "error: " + files(List.of()) : files(all);
    }
    if (!path.isEmpty() && !path.equals("cancel") && photo()) {
      path = guest(path);
      if (path == null) return unreadable(arg.strip());
    }
    return (String) vm.call(request, "pick", "(" + S + ")" + S, path);
  }
  private static final String DEVICE_ONLY = "error: over adb, pick takes only /sdcard paths";
  private static boolean device(String path) { return path.startsWith("/sdcard/") && !path.contains(".."); }
  private boolean photo() { return (int) vm.call(request, "wantsPhoto", "()Z") != 0; }

  private String files(List<String> chosen) {
    List<String> paths = new ArrayList<>();
    String refused = null;
    int limit = (int) vm.call(request, "limit", "()I");
    for (String each : chosen) {
      if (paths.size() == limit) break; // do not lend a host file that the answer will leave out
      String at = guest(each);
      if (at != null) paths.add(at);
      else System.err.println("[apksim] " + (refused = unreadable(each)).substring("error: ".length()));
    }
    if (paths.isEmpty() && refused != null) return refused;
    return (String) vm.call(request, "pickFiles", "([" + S + ")" + S, (Object) paths.toArray(new String[0]));
  }

  private static String unreadable(String path) {
    String to = path.startsWith("/sdcard/") || !Files.isRegularFile(Standby.path(path)) ? null : inbox();
    return "error: cannot read " + (path.startsWith("/sdcard/") ? path : Standby.path(path))
        + (to == null ? "" : ", which the sandbox keeps from the app: copy it to " + to + " and pick it there")
        + " (still waiting, `pick cancel` cancels)";
  }

  /** The sandbox reads no file of the Mac but those in this launch's own folder. Null without a sandbox. */
  private static String inbox() {
    if (!Boolean.getBoolean("apksim.sandbox")) return null;
    File folder = new File(System.getProperty("java.io.tmpdir"), "pick");
    if (folder.mkdir()) {
      folder.deleteOnExit(); // after the hook, which empties it
      Runtime.getRuntime().addShutdownHook(new Thread(() -> {
        File[] left = folder.listFiles();
        if (left != null) for (File f : left) f.delete();
      }, "apksim-pick-folder"));
    }
    return folder.getPath();
  }

  /** Where the app reads a file: of the device's storage by its own path, of the Mac at one of our making. Null if nothing does. */
  private String guest(String path) {
    if (path.matches("/(sdcard|storage|mnt/sdcard)/.*")) return vm.storage.stamp(path) == null ? null : path;
    Path file = Standby.path(path);
    if (!Files.isRegularFile(file) || !Files.isReadable(file)) return null;
    return vm.storage.lend(file);
  }
}
