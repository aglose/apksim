package dev.apksim;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import java.lang.ref.WeakReference;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.function.BiConsumer;
import java.util.function.BiFunction;
import java.util.function.IntSupplier;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.util.ReflectionHelpers;

/**
 * One task slot per desktop window (static per-package slots 0..N-1 plus dynamic multi-task slots >= N).
 * Only the opt-in desktop plugin installs these callbacks. The primary deque stays the one Host and
 * DeviceControls already hold.
 */
final class DesktopTasks {
  static final class TaskSlot {
    final int slotId;
    int taskId;
    final boolean dynamic;
    final String ownerPackage;
    String affinity;
    boolean isDocument;
    Intent baseIntent;
    String basePackage;
    String baseClass;
    boolean excludedFromRecents;
    final ArrayDeque<ActivityController<? extends Activity>> stack;

    TaskSlot(int slotId, int taskId, boolean dynamic, String ownerPackage, String affinity, boolean isDocument,
        Intent baseIntent, String basePackage, String baseClass,
        ArrayDeque<ActivityController<? extends Activity>> stack) {
      this.slotId = slotId;
      this.taskId = taskId;
      this.dynamic = dynamic;
      this.ownerPackage = ownerPackage;
      this.affinity = affinity;
      this.isDocument = isDocument;
      this.baseIntent = baseIntent == null ? null : new Intent(baseIntent);
      this.basePackage = basePackage;
      this.baseClass = baseClass;
      this.excludedFromRecents = baseIntent != null
          && (baseIntent.getFlags() & Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS) != 0;
      this.stack = stack;
    }

    void setBase(Intent intent, String pkg, String cls, String affinity, boolean isDocument) {
      this.baseIntent = intent == null ? null : new Intent(intent);
      this.basePackage = pkg;
      this.baseClass = cls;
      this.affinity = affinity;
      this.isDocument = isDocument;
    }
  }

  record Caller(TaskSlot slot, ArrayDeque<ActivityController<? extends Activity>> stack,
      ActivityController<? extends Activity> record) {}

  final LinkedHashMap<Integer, TaskSlot> slots = new LinkedHashMap<>();
  final Map<String, TaskSlot> staticByPkg = new HashMap<>();
  List<Integer> lastOrder = List.of();
  final BiFunction<String, Intent, ActivityInfo> resolve;
  final BiFunction<ActivityInfo, Intent, ActivityController<?>> create;
  private final BiConsumer<Map<Integer, Activity>, Integer> update;
  private final IntSupplier focus;
  private final Runnable reset;
  /** Who asked for a queued start. The package outlives a short-lived Context. */
  record Asker(String pkg, WeakReference<Context> context) {}

  /**
   * Static: the plugin makes the guests, whose onCreate may start another activity and finish (a splash), before it
   * installs the desktop that handles those starts. Weak keys: an ordinary launch with a plugin asks for none back.
   */
  private static final Map<Intent, ArrayDeque<Asker>> CALLERS = new WeakHashMap<>();
  private int nextSlotId;
  private String lastTasksLine;
  boolean changed;
  private int raiseSlot = -1;

  DesktopTasks(ArrayDeque<ActivityController<? extends Activity>> primary, List<ActivityController<?>> guests,
      BiFunction<String, Intent, ActivityInfo> resolve, BiFunction<ActivityInfo, Intent, ActivityController<?>> create,
      BiConsumer<Map<Integer, Activity>, Integer> update, IntSupplier focus, Runnable reset) {
    this.resolve = resolve;
    this.create = create;
    this.update = update;
    this.focus = focus;
    this.reset = reset;

    ActivityController<? extends Activity> primaryRoot = primary.peekLast();
    Activity pAct = primaryRoot == null ? null : primaryRoot.get();
    int primaryTaskId = pAct != null ? AppTasks.of(pAct) : AppTasks.id();
    String primaryPkg = pAct != null ? pAct.getPackageName() : RuntimeEnvironment.getApplication().getPackageName();
    ActivityInfo primaryInfo = pAct == null ? null : ReflectionHelpers.getField(pAct, "mActivityInfo");
    String primaryAffinity = primaryInfo != null ? primaryInfo.taskAffinity : primaryPkg;
    Intent primaryIntent = pAct == null ? null : pAct.getIntent();
    String primaryClass = pAct == null ? null : pAct.getClass().getName();
    TaskSlot slot0 = new TaskSlot(0, primaryTaskId, false, primaryPkg, primaryAffinity, false,
        primaryIntent, primaryPkg, primaryClass, primary);
    slots.put(0, slot0);
    staticByPkg.put(primaryPkg, slot0);
    Set<Integer> usedTaskIds = new HashSet<>();
    usedTaskIds.add(primaryTaskId);
    nextSlotId = 1;

    for (ActivityController<?> guest : guests) {
      int slotId = nextSlotId++;
      Activity gAct = guest.get();
      int existing = AppTasks.of(gAct);
      int taskId;
      if (existing > 0 && !usedTaskIds.contains(existing)) {
        taskId = existing;
      } else {
        taskId = AppTasks.nextTaskId();
        AppTasks.assignTask(guest, taskId);
      }
      usedTaskIds.add(taskId);
      ArrayDeque<ActivityController<? extends Activity>> stack = new ArrayDeque<>();
      stack.push(guest);
      String gPkg = gAct.getPackageName();
      ActivityInfo gInfo = ReflectionHelpers.getField(gAct, "mActivityInfo");
      String gAffinity = gInfo != null ? gInfo.taskAffinity : gPkg;
      TaskSlot slot = new TaskSlot(slotId, taskId, false, gPkg, gAffinity, false,
          gAct.getIntent(), gPkg, gAct.getClass().getName(), stack);
      slots.put(slotId, slot);
      staticByPkg.put(gPkg, slot);
    }
  }

  // The process-wide start queue records the request code but not the requesting activity.
  // A timer in an unfocused pane can start an activity, even while another pane takes input.
  static synchronized void requested(Intent intent, Context who) {
    // One per start: an app may send the same Intent object twice before either is handled.
    CALLERS.computeIfAbsent(intent, k -> new ArrayDeque<>())
        .add(new Asker(who == null ? null : who.getPackageName(), new WeakReference<>(who)));
  }

  static synchronized Asker caller(Intent intent) {
    ArrayDeque<Asker> askers = CALLERS.get(intent);
    if (askers == null) return null;
    Asker first = askers.poll();
    if (askers.isEmpty()) CALLERS.remove(intent);
    return first;
  }

  static Activity activityOf(Context c) {
    for (int i = 0; i < 32 && c instanceof ContextWrapper w; i++) {
      if (c instanceof Activity a) return a;
      c = w.getBaseContext();
    }
    return c instanceof Activity a ? a : null;
  }

  TaskSlot createDynamicSlot(String ownerPkg, String affinity, boolean isDocument, Intent base, String baseClass) {
    int slotId = nextSlotId++;
    int taskId = AppTasks.nextTaskId();
    TaskSlot slot = new TaskSlot(slotId, taskId, true, ownerPkg, affinity, isDocument,
        base, ownerPkg, baseClass, new ArrayDeque<>());
    slots.put(slotId, slot);
    changed = true;
    return slot;
  }

  void removeSlot(int slotId) {
    TaskSlot removed = slots.remove(slotId);
    if (removed != null) {
      if (raiseSlot == slotId) raiseSlot = -1;
      changed = true;
    }
  }

  TaskSlot slotByTaskId(int taskId) {
    for (TaskSlot slot : slots.values()) {
      if (slot.taskId == taskId && !slot.stack.isEmpty()) return slot;
    }
    return null;
  }

  TaskSlot slotContaining(Activity a) {
    if (a == null) return null;
    for (TaskSlot slot : slots.values()) {
      for (var record : slot.stack) {
        if (record.get() == a) return slot;
      }
    }
    return null;
  }

  List<TaskSlot> slotsForOwner(String pkg) {
    List<TaskSlot> out = new ArrayList<>();
    if (pkg == null) return out;
    for (TaskSlot slot : new ArrayList<>(slots.values())) {
      if (pkg.equals(slot.ownerPackage) && !slot.stack.isEmpty()) out.add(slot);
    }
    return out;
  }

  /** Finds the exact slot, stack and controller hosting {@code activity} across all mixed-package stacks. */
  Caller findActivity(Activity activity) {
    for (TaskSlot slot : slots.values()) {
      for (var record : slot.stack) {
        if (record.get() == activity) return new Caller(slot, slot.stack, record);
      }
    }
    return null;
  }

  void raise(TaskSlot slot) {
    if (slot != null && slots.containsKey(slot.slotId)) {
      raiseSlot = slot.slotId;
      changed = true;
    }
  }

  void raise(ArrayDeque<ActivityController<? extends Activity>> task) {
    for (TaskSlot slot : slots.values()) {
      if (slot.stack == task) {
        raise(slot);
        return;
      }
    }
  }

  TaskSlot focusedSlot() {
    int id = focus.getAsInt();
    TaskSlot s = slots.get(id);
    if (s != null && !s.stack.isEmpty()) return s;
    for (int i = lastOrder.size() - 1; i >= 0; i--) {
      TaskSlot o = slots.get(lastOrder.get(i));
      if (o != null && !o.stack.isEmpty()) return o;
    }
    for (TaskSlot o : slots.values()) {
      if (!o.stack.isEmpty()) return o;
    }
    return slots.get(0);
  }

  ArrayDeque<ActivityController<? extends Activity>> focused() {
    TaskSlot s = focusedSlot();
    return s != null ? s.stack : slots.get(0).stack;
  }

  boolean isDynamic(ArrayDeque<?> stack) {
    for (TaskSlot slot : slots.values()) {
      if (slot.stack == stack) return slot.dynamic;
    }
    return false;
  }

  boolean hasLiveActivity() {
    for (TaskSlot slot : slots.values()) {
      for (var record : slot.stack) {
        Activity a = record.get();
        if (a != null && !a.isFinishing() && !a.isDestroyed()) return true;
      }
    }
    return false;
  }

  /** Live (non-empty) slots ordered bottom-to-top using {@link #lastOrder} (focused task last). */
  List<TaskSlot> orderedLiveSlots() {
    List<TaskSlot> out = new ArrayList<>();
    for (TaskSlot slot : slots.values()) {
      if (!slot.stack.isEmpty() && !lastOrder.contains(slot.slotId)) out.add(slot);
    }
    for (int slotId : lastOrder) {
      TaskSlot slot = slots.get(slotId);
      if (slot != null && !slot.stack.isEmpty() && !out.contains(slot)) out.add(slot);
    }
    return out;
  }

  TaskSlot findDocumentSlot(String pkg, String targetClass, Intent opened) {
    List<TaskSlot> live = orderedLiveSlots();
    for (int i = live.size() - 1; i >= 0; i--) {
      TaskSlot slot = live.get(i);
      if (sameDocument(slot, pkg, targetClass, opened)) return slot;
    }
    return null;
  }

  static boolean sameDocument(TaskSlot slot, String targetPkg, String targetClass, Intent opened) {
    if (!slot.isDocument || slot.baseIntent == null) return false;
    if (!targetPkg.equals(slot.basePackage) || !targetClass.equals(slot.baseClass)) return false;
    Intent same = new Intent(opened).setComponent(slot.baseIntent.getComponent());
    if (same.getSelector() == null) same.setPackage(slot.baseIntent.getPackage());
    return same.filterEquals(slot.baseIntent);
  }

  TaskSlot findAffinitySlot(String affinity) {
    if (affinity == null || affinity.isEmpty()) return null;
    List<TaskSlot> live = orderedLiveSlots();
    for (int i = live.size() - 1; i >= 0; i--) {
      TaskSlot slot = live.get(i);
      if (!slot.isDocument && affinity.equals(slot.affinity)) return slot;
    }
    return null;
  }

  /** Per-slot check matching {@link AppTasks#bringsToFront} for re-launching a task's base intent with NEW_TASK. */
  static boolean bringsToFront(TaskSlot slot, Intent original, String className, ActivityInfo info) {
    if (info.launchMode > ActivityInfo.LAUNCH_SINGLE_TOP) return false;
    if (info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_INTO_EXISTING
        || info.documentLaunchMode == ActivityInfo.DOCUMENT_LAUNCH_ALWAYS) return false;
    int other = Intent.FLAG_ACTIVITY_MULTIPLE_TASK | Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_CLEAR_TASK
        | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT;
    if ((original.getFlags() & (Intent.FLAG_ACTIVITY_NEW_TASK | other)) != Intent.FLAG_ACTIVITY_NEW_TASK) return false;
    if (slot.baseIntent == null || !info.packageName.equals(slot.basePackage)
        || !className.equals(slot.baseClass)) return false;
    Intent same = new Intent(original).setComponent(slot.baseIntent.getComponent());
    if (same.getSelector() == null) same.setPackage(slot.baseIntent.getPackage());
    return same.filterEquals(slot.baseIntent);
  }

  void publish() {
    changed = false;
    int raise = raiseSlot;
    raiseSlot = -1;
    Map<Integer, Activity> tops = new LinkedHashMap<>();
    for (TaskSlot slot : slots.values()) {
      tops.put(slot.slotId, slot.stack.isEmpty() ? null : slot.stack.peek().get());
    }
    if (raise >= 0 && tops.get(raise) == null) raise = -1;
    update.accept(tops, raise);
  }

  void arrange(boolean away) {
    for (TaskSlot slot : new ArrayList<>(slots.values())) {
      Host.arrange(new ArrayList<>(slot.stack), away);
    }
    if (!away) publish();  // restore the desktop's z-order after the individual focus changes
    else notifyShellTasks();  // sync latest bounds/labels before entering Home/Recents
  }

  /** Emits {@code [apksim] system: tasks ...} for the native shell's per-task Recents (deduplicated). */
  void notifyShellTasks() {
    List<TaskSlot> live = orderedLiveSlots();
    String line;
    if (live.isEmpty()) {
      line = "tasks none";
    } else {
      StringBuilder b = new StringBuilder("tasks ");
      for (int i = 0; i < live.size(); i++) {
        if (i > 0) b.append(';');
        TaskSlot slot = live.get(i);
        int[] bounds = boundsOf(slot);
        String label = labelOf(slot);
        String b64 = Base64.getEncoder().encodeToString(label.getBytes(StandardCharsets.UTF_8));
        b.append(slot.taskId).append('|')
            .append(slot.ownerPackage).append('|')
            .append(slot.dynamic ? 1 : 0).append('|')
            .append(slot.excludedFromRecents ? 1 : 0).append('|')
            .append(bounds[0]).append(',').append(bounds[1]).append(',').append(bounds[2]).append(',').append(bounds[3])
            .append('|').append(b64);
      }
      line = b.toString();
    }
    if (!line.equals(lastTasksLine)) {
      lastTasksLine = line;
      SystemLink.send(line);
    }
  }

  /** Formats live tasks for the {@code tasks [PKG]} control command (bottom-to-top, focused last). */
  String describeTasks(String filterPkg) {
    List<TaskSlot> live = orderedLiveSlots();
    TaskSlot focused = focusedSlot();
    List<String> entries = new ArrayList<>();
    for (TaskSlot slot : live) {
      if (filterPkg != null && !filterPkg.equals(slot.ownerPackage)) continue;
      int[] b = boundsOf(slot);
      Activity baseAct = slot.stack.peekLast().get();
      Activity topAct = slot.stack.peek().get();
      String aff = slot.affinity == null || slot.affinity.isEmpty() ? "-" : slot.affinity;
      String baseCls = slot.baseClass != null ? slot.baseClass : baseAct.getClass().getName();
      entries.add("id=" + slot.taskId
          + " slot=" + slot.slotId
          + " pkg=" + slot.ownerPackage
          + " dynamic=" + (slot.dynamic ? 1 : 0)
          + " focused=" + (slot == focused ? 1 : 0)
          + " excluded=" + (slot.excludedFromRecents ? 1 : 0)
          + " count=" + slot.stack.size()
          + " affinity=" + aff
          + " bounds=" + b[0] + "," + b[1] + "," + b[2] + "," + b[3]
          + " base=" + baseCls
          + " top=" + topAct.getClass().getName()
          + " label=" + encodeLabel(labelOf(slot)));
    }
    return entries.isEmpty() ? "none" : String.join("; ", entries);
  }

  static String encodeLabel(String label) {
    return URLEncoder.encode(label, StandardCharsets.UTF_8).replace("+", "%20");
  }

  static int[] boundsOf(TaskSlot slot) {
    if (slot.stack.isEmpty()) return new int[] {0, 0, 0, 0};
    Activity top = slot.stack.peek().get();
    if (top == null) return new int[] {0, 0, 0, 0};
    Window w = top.getWindow();
    if (w != null) {
      WindowManager.LayoutParams lp = w.getAttributes();
      if (lp != null && lp.width > 0 && lp.height > 0) {
        return new int[] {lp.x, lp.y, lp.width, lp.height};
      }
      View decor = w.peekDecorView();
      if (decor != null && decor.getWidth() > 0 && decor.getHeight() > 0) {
        int[] at = Host.screenPosition(decor);
        return new int[] {at[0], at[1], decor.getWidth(), decor.getHeight()};
      }
    }
    return new int[] {0, 0, 0, 0};
  }

  static String labelOf(TaskSlot slot) {
    if (slot.stack.isEmpty()) return slot.ownerPackage;
    Activity top = slot.stack.peek().get();
    if (top != null) {
      ActivityManager.TaskDescription td = ReflectionHelpers.getField(top, "mTaskDescription");
      if (td != null && td.getLabel() != null && !td.getLabel().isBlank()) {
        return sanitizeLabel(td.getLabel());
      }
      ActivityInfo ai = ReflectionHelpers.getField(top, "mActivityInfo");
      String actLabel = loadLabel(top, ai == null ? null : ai.nonLocalizedLabel, ai == null ? 0 : ai.labelRes);
      if (actLabel != null) return actLabel;
      ApplicationInfo appInfo = top.getApplicationInfo();
      String appLabel = loadLabel(top, appInfo == null ? null : appInfo.nonLocalizedLabel, appInfo == null ? 0 : appInfo.labelRes);
      if (appLabel != null) return appLabel;
    }
    return slot.ownerPackage;
  }

  private static String loadLabel(Activity a, CharSequence nonLocalized, int resId) {
    CharSequence label = nonLocalized;
    if (resId != 0) {
      try {
        label = a.getText(resId);
      } catch (RuntimeException ignored) {}
    }
    if (label == null) return null;
    String s = sanitizeLabel(label.toString());
    return s.isEmpty() ? null : s;
  }

  private static String sanitizeLabel(String s) {
    return s.replaceAll("\\s+", " ").trim();
  }

  void destroyGuests() {
    List<TaskSlot> all = new ArrayList<>(slots.values());
    for (int i = all.size() - 1; i >= 0; i--) {
      TaskSlot slot = all.get(i);
      if (slot.slotId == 0) continue;  // Host.restart destroys slot 0 (primary stack) next
      while (!slot.stack.isEmpty()) {
        var done = slot.stack.pop();
        Activity a = done.get();
        String pkg = a == null ? null : a.getPackageName();
        Runnable tear = () -> {
          Host.moveTo(done, 0);
          Host.destroyActivity(done);
        };
        if (DesktopIpc.active && pkg != null) DesktopIpc.withPackage(pkg, tear);
        else tear.run();
      }
      slots.remove(slot.slotId);
    }
    staticByPkg.clear();
    lastOrder = List.of();
    lastTasksLine = null;
    // The guests' Applications live on, as the primary's does: so do the receivers, jobs and services they own.
    reset.run();
  }
}
