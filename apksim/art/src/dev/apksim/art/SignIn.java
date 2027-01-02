package dev.apksim.art;

import dev.apksim.art.AccessNodes.Node;
import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * `autofill fill FIELDS`: a sign-in that its sender hands over (a page's saved account), as the default engine's
 * Autofill does it. The fields are found by the text a person would read for them, filled once they have sat unchanged
 * for a moment, looked at again, and only then is the button pressed. What it says names fields, never their values.
 */
final class SignIn {
  private static final long LOOK_NS = 500_000_000L, STEADY_NS = 1_500_000_000L, GIVE_UP_NS = 10_000_000_000L;
  private final Map<String, String> fields = new LinkedHashMap<>();
  private String submit, outcome, texts;
  private Map<String, Node> filled = Map.of();
  private Node button;
  private int fills;
  private long next, since, until;
  private final Vm vm;

  private SignIn(Vm vm) { this.vm = vm; }

  /** What the app was told to fill, one at a time. */
  private static final class Slot { SignIn now; }
  private static Slot slot(Vm vm) { return vm.state(Slot.class, v -> new Slot()); }

  static String command(Vm vm, String arg) {
    String[] a = arg.trim().split("\\s+");
    Slot slot = slot(vm);
    if (a[0].equals("fill")) {
      SignIn given = a.length == 2 ? given(vm, a[1]) : null;
      if (given == null) return "error: autofill fill FIELDS (URL-encoded: Label=value&...&submit=Button)";
      slot.now = given;
      System.err.println("[apksim] autofill given: " + given.names());
      return given.state();
    }
    if (a.length > 1 || !Set.of("", "on", "off").contains(a[0])) return "error: autofill [on|off|fill FIELDS]";
    if (slot.now == null) return "none: no sign-in was given";
    if (a[0].equals("on")) slot.now.arm();
    if (a[0].equals("off") && slot.now.outcome == null && slot.now.fills == 0) slot.now.outcome = "disarmed";
    return slot.now.state();
  }

  /** From the main loop. Returns how long it may wait at most. */
  static long tick(Vm vm, long wait) {
    SignIn s = slot(vm).now;
    if (s == null || s.outcome != null) return wait;
    long now = System.nanoTime();
    if (now - s.next >= 0) {
      s.next = now + LOOK_NS;
      s.look(now);
    }
    return s.outcome != null ? wait : Math.max(0, Math.min(wait, s.next - now));
  }

  private static SignIn given(Vm vm, String fields) {
    SignIn s = new SignIn(vm);
    for (String pair : fields.split("&")) {
      int eq = pair.indexOf('=');
      if (eq <= 0) return null;
      String key, value;
      try {
        key = URLDecoder.decode(pair.substring(0, eq), StandardCharsets.UTF_8);
        value = URLDecoder.decode(pair.substring(eq + 1), StandardCharsets.UTF_8);
      } catch (IllegalArgumentException bad) { return null; }
      if (key.equals("submit")) s.submit = value.isBlank() ? null : value;
      else if (key.isBlank()) return null; // would be any field without a label
      else s.fields.put(key, value);
    }
    s.arm();
    return s.fields.isEmpty() ? null : s;
  }

  private void arm() {
    outcome = texts = null;
    filled = Map.of();
    button = null;
    fills = 0;
    since = 0;
    next = System.nanoTime();
    until = next + GIVE_UP_NS;
  }

  private String names() { return String.join(", ", fields.keySet()) + (submit == null ? "" : ", then " + submit); }

  private String state() {
    if (outcome == null) return fills > 0 ? "filling" : "waiting";
    return outcome.startsWith("filled") ? "done: " + outcome : outcome;
  }

  private void end(String how) {
    outcome = how;
    System.err.println("[apksim] autofill: " + how);
  }

  private void look(long now) {
    Framework fw = vm.framework;
    if (fw.behind.away || fw.stack.isEmpty()) return;
    List<Node> all = new ArrayList<>();
    // A page can copy the app's labels. It must supply neither fields nor labels nor the button.
    for (Win w : fw.windows.read()) for (Node n : Nodes.read(w.root)) if (!(n.view().data instanceof Web)) all.add(n);
    if (fills > 0) { check(all); return; }
    if (since == 0 && now - until > 0) { outcome = "idle: no form within " + GIVE_UP_NS / 1_000_000_000L + " s"; return; }
    Map<String, Node> found = new LinkedHashMap<>();
    StringBuilder read = new StringBuilder();
    for (String key : fields.keySet()) {
      Node field = field(key, all);
      if (field == null || found.containsValue(field)) { since = 0; return; } // not this screen, or not yet
      found.put(key, field);
      read.append(field.text()).append('\0');
    }
    Node press = submit == null ? null : button(all);
    if (submit != null && press == null) return;
    if (since == 0 || !read.toString().equals(texts)) { // apps fill in what they remember a moment after the form shows
      since = now;
      texts = read.toString();
      return;
    }
    if (now - since < STEADY_NS) return;
    filled = found;
    button = press;
    fill();
  }

  private void fill() {
    fills++;
    filled.forEach((key, node) -> {
      Obj args = vm.construct("Landroid/os/Bundle;", "()V");
      vm.call(args, "putCharSequence", "(Ljava/lang/String;Ljava/lang/CharSequence;)V", "ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE", fields.get(key));
      act(node, AccessNodes.SET_TEXT, args);
    });
  }

  private boolean act(Node n, int action, Obj args) {
    return n.provider() != null ? n.perform(vm, action, args)
        : (int) vm.call(n.view(), "performAccessibilityAction", "(ILandroid/os/Bundle;)Z", action, args) != 0;
  }

  /** Did it stick? A password field need not say, so only the others are asked. */
  private void check(List<Node> all) {
    for (var e : filled.entrySet()) {
      Node was = e.getValue(), now = all.stream().filter(n -> n.view() == was.view() && n.id() == was.id()).findFirst().orElse(null);
      if (now == null) { end("gave up: the form went away before it could be checked"); return; }
      String want = fields.get(e.getKey());
      // An empty field reads as its hint.
      if (now.password() || now.text().equals(want) || want.isEmpty() && now.text().equals(now.hint())) continue;
      if (fills == 3) end("gave up: the app kept replacing the values");
      else fill();
      return;
    }
    String pressed = button == null ? "" : act(button, AccessNodes.CLICK, null) ? "; pressed " + submit : "; could not press " + submit;
    end("filled " + String.join(", ", filled.keySet()) + pressed);
  }

  private static String norm(String s) { return s == null ? "" : s.trim().toLowerCase(Locale.ROOT); }
  private static boolean says(Node n, String key) {
    String k = norm(key);
    return norm(n.text()).equals(k) || norm(n.hint()).equals(k) || norm(n.description()).equals(k);
  }
  private boolean onScreen(Node n) {
    return n.visible() && n.bounds().intersects(0, 0, vm.framework.width, vm.framework.height);
  }

  /** An editable node that says it, holds a placeholder that does, or sits just below a label that does. One that says
   * it out of sight is the last choice. */
  private Node field(String key, List<Node> all) {
    Node hidden = null, best = null;
    for (Node f : all) {
      if (!f.editable()) continue;
      if (!onScreen(f)) { if (hidden == null && says(f, key)) hidden = f; continue; }
      if (says(f, key)) return f;
      for (Node t : all) if (!t.editable() && says(t, key) && onScreen(t) && f.bounds().contains(t.bounds())) return f;
    }
    int nearest = 120;
    for (Node label : all) {
      if (label.editable() || !says(label, key) || !onScreen(label)) continue;
      Rectangle at = label.bounds();
      for (Node f : all) {
        if (!f.editable() || !onScreen(f)) continue;
        Rectangle b = f.bounds();
        int gap = b.y - at.y - at.height;
        if (gap >= -4 && gap < nearest && b.x < at.x + at.width && b.x + b.width > at.x) { best = f; nearest = gap; }
      }
    }
    return best != null ? best : hidden;
  }

  private Node button(List<Node> all) {
    Node hidden = null;
    for (Node c : all) {
      if (!c.clickable() || c.editable()) continue;
      if (!onScreen(c)) { if (hidden == null && says(c, submit)) hidden = c; continue; }
      if (says(c, submit)) return c;
      for (Node t : all) if (t != c && says(t, submit) && onScreen(t) && c.bounds().contains(t.bounds())) return c;
    }
    return hidden;
  }
}
