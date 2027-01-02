package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.StringJoiner;

/**
 * Control commands about the app's own state, answered in the default engine's words (Host.runCommand, DeviceControls,
 * A11yAudit): its clipboard, windows, task and alarms, the field in focus, and what a scanner says of the screen.
 * Main thread.
 */
final class AppCommands {
  private static final String CLIPBOARD = "Landroid/content/ClipboardManager;", CLIP = "Landroid/content/ClipData;", C = "Ljava/lang/CharSequence;";
  private AppCommands() {}

  private static Obj clipboard(Vm vm) {
    return (Obj) vm.call(vm.framework.app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
  }

  /** The app's clipboard as text, or null if there is nothing on it. */
  static String clipboardText(Vm vm) {
    Obj clip = (Obj) vm.call(clipboard(vm), "getPrimaryClip", "()" + CLIP);
    if (clip == null || (int) vm.call(clip, "getItemCount", "()I") == 0) return null;
    Object item = vm.call(clip, "getItemAt", "(I)Landroid/content/ClipData$Item;", 0);
    return Framework.text(vm.call(item, "coerceToText", "(Landroid/content/Context;)" + C, vm.framework.app));
  }

  /** clipboard [set TEXT] */
  static String clipboard(Vm vm, String arg) {
    if (arg.startsWith("set ")) {
      vm.call(clipboard(vm), "setPrimaryClip", "(" + CLIP + ")V", vm.callStatic(CLIP, "newPlainText", "(" + C + C + ")" + CLIP, "apksim", arg.substring(4)));
      return "ok";
    }
    if (!arg.isBlank()) return "error: usage: clipboard [set TEXT]";
    String text = clipboardText(vm);
    return text == null ? "(empty)" : text.replace('\n', ' ').replace('\r', ' ');
  }

  /** memory [moderate|low|critical]: what the system sends when the device runs short. */
  static String memory(Framework fw, String arg) {
    int level = switch (arg.strip()) {
      case "moderate" -> 5;
      case "low" -> 10;
      case "", "critical" -> 15;
      default -> 0;
    };
    if (level == 0) return "error: usage: memory [moderate|low|critical]";
    for (Object to : fw.trimmed()) if (fw.vm.hasMethod(to, "onTrimMemory", "(I)V")) fw.vm.call(to, "onTrimMemory", "(I)V", level);
    if (level == 15) for (Object to : fw.trimmed()) if (fw.vm.hasMethod(to, "onLowMemory", "()V")) fw.vm.call(to, "onLowMemory", "()V");
    return "ok";
  }

  static String windows(Framework fw) {
    StringBuilder b = new StringBuilder();
    for (Win w : fw.windows.all) if (!w.removed) b.append(ViewTree.window(w)).append("; ");
    return b.length() == 0 ? "(no windows)" : b.toString();
  }

  /** tasks [PACKAGE]: one app has one task. */
  static String tasks(Framework fw, String arg) {
    String pkg = fw.context.pkg;
    AppTask task = AppTask.current(fw);
    if (task == null || !arg.isBlank() && !arg.strip().equals(pkg)) return "none";
    return "id=" + task.id + " slot=0 pkg=" + pkg + " dynamic=0 focused=1 excluded=0 count=" + fw.stack.size() + " affinity=" + pkg
        + " bounds=0,0," + fw.width + "," + fw.height + " base=" + fw.stack.peekLast().name() + " top=" + fw.stack.peek().name()
        + " label=" + pkg;
  }

  private static Obj empty(Vm vm) {
    Obj args = vm.construct("Landroid/os/Bundle;", "()V");
    vm.call(args, "putCharSequence", "(Ljava/lang/String;" + C + ")V", "ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE", "");
    return args;
  }

  /** Empties the one text field that has the focus, as a screen reader would. */
  static String clearText(Framework fw) {
    Win w = fw.windows.active == null ? fw.windows.top() : fw.windows.active;
    List<AccessNodes.Node> fields = new ArrayList<>();
    if (w != null) for (AccessNodes.Node n : Nodes.read(w.root)) if (n.focused() && n.editable() && n.enabled() && n.visible()) fields.add(n);
    boolean done = fields.size() == 1 && (fields.get(0).provider() != null ? fields.get(0).perform(fw.vm, AccessNodes.SET_TEXT, empty(fw.vm))
        : fields.get(0).view().data instanceof Widget field && Nodes.perform(field, AccessNodes.SET_TEXT, null));
    return done ? "ok" : "error: cannot clear the focused editor";
  }

  /** a11y: what an accessibility scanner says first. Controls without a name, small touch targets, images without a description. */
  static String audit(Framework fw) {
    List<AccessNodes.Node> all = new ArrayList<>();
    Set<Integer> labelled = new HashSet<>();
    for (Widget v : fw.windows.views()) if (v.labelFor > 0) labelled.add(v.labelFor);
    Rectangle screen = new Rectangle(0, 0, fw.width, fw.height);
    for (Win w : fw.windows.read()) for (AccessNodes.Node n : Nodes.read(w.root)) if (n.visible() && n.bounds().intersects(screen)) all.add(n);
    float density = fw.dpi / 160f;
    int min = Math.round(48 * density);
    List<String> issues = new ArrayList<>();
    for (AccessNodes.Node n : all) {
      Rectangle r = n.bounds();
      String where = "[" + r.x + "," + r.y + "," + (r.x + r.width) + "," + (r.y + r.height) + "]";
      boolean actionable = actionable(n);
      Widget view = n.provider() == null && n.view().data instanceof Widget w ? w : null;
      // A screen reader merges a control's children: a label inside it names it.
      boolean named = named(n) || view != null && labelled.contains(view.id) || all.stream().anyMatch(o -> o != n && named(o) && !actionable(o) && r.contains(o.bounds()));
      if (actionable && !named) issues.add(where + " control with no label (" + n.type() + ")");
      if (actionable && r.width > 0 && (r.width < min || r.height < min))
        issues.add(where + " touch target " + Math.round(r.width / density) + "x" + Math.round(r.height / density) + " dp, under 48 dp: " + label(n));
      if (view != null && view.focusable && !named && n.type().endsWith("ImageView")) issues.add(where + " focusable image with no description");
    }
    return issues.isEmpty() ? "no issues in " + all.size() + " nodes" : issues.size() + " issue(s) in " + all.size() + " nodes: " + String.join(" ; ", issues);
  }
  private static boolean actionable(AccessNodes.Node n) { return n.clickable() || n.holds() || n.checkable(); }
  private static boolean named(AccessNodes.Node n) { return !n.text().isEmpty() || !n.description().isEmpty(); }
  private static String label(AccessNodes.Node n) {
    String said = !n.text().isEmpty() ? n.password() ? "•••" : n.text() : n.description();
    return said.isEmpty() ? n.type() : "\"" + said.replace('\n', ' ').replace('\r', ' ').replace('\t', ' ') + "\"";
  }

  /** Work of this process and then of the app's others, each of theirs as "[NAME] ..." */
  static String work(Vm vm, String what, String own) {
    StringJoiner all = new StringJoiner(" ; ").setEmptyValue("none");
    if (!own.isEmpty()) all.add(own);
    if (vm.processes != null) for (var e : vm.processes.queryWork(new String[] {what}).entrySet())
      if (e.getValue() != null && !e.getValue().isEmpty()) all.add("[" + e.getKey() + "] " + e.getValue().replace(" ; ", " ; [" + e.getKey() + "] "));
    return all.toString();
  }
}
