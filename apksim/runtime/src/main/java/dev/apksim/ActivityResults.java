package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.shadows.ShadowActivity;

/**
 * Results of activities started for one (startActivityForResult, ActivityResult APIs). The framework leaves
 * delivering them to the system, so without this a requester waits forever. In the app: the started activity's
 * setResult goes back when it finishes. Leaving the app: document and photo pickers open a Mac file panel and return
 * the file as a content:// URI (PickedFiles); a folder and a new file are chosen on the device's own storage
 * (DocumentChooser, DeviceDocuments); sharing and links go to the Mac, and anything else nowhere: both are cancelled,
 * as if the user pressed Back.
 */
final class ActivityResults {
  /** {@code record}: the activity that asks, which may be recreated before the answer: then the new instance gets it. */
  record Request(ActivityController<? extends Activity> record, Intent intent, int code, String target) {
    Request(ActivityController<? extends Activity> record, ShadowActivity.IntentForResult start) {
      this(record, start.intent, start.requestCode, org.robolectric.shadows.ApksimResults.target(start.intent));
    }

    Activity requester() {
      return record.get();
    }

    /** Whether it asks for a place on the device's storage: a folder, or where to save a file. */
    boolean wantsPlace() {
      return wantsFolder() || Intent.ACTION_CREATE_DOCUMENT.equals(intent.getAction());
    }

    boolean wantsFolder() {
      return Intent.ACTION_OPEN_DOCUMENT_TREE.equals(intent.getAction());
    }

    boolean isCapture() {
      return android.provider.MediaStore.ACTION_IMAGE_CAPTURE.equals(intent.getAction());
    }

    int limit() {
      if (MediaStore.ACTION_PICK_IMAGES.equals(intent.getAction()))
        return Math.max(1, Math.min(MediaStore.getPickImagesMaxLimit(), intent.getIntExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, 1)));
      return intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false) ? Integer.MAX_VALUE : 1;
    }

    /** The type of the file to save. */
    String type() {
      return intent.getType() == null ? "*/*" : intent.getType();
    }

    /** The name the app suggests for it. */
    String title() {
      String title = intent.getStringExtra(Intent.EXTRA_TITLE);
      return title == null || title.isBlank() ? "Untitled" : title;
    }
  }

  // By the activity asked, as its controller: a recreated one answers too.
  private final Map<ActivityController<? extends Activity>, Request> inApp = new IdentityHashMap<>();
  // Across apps (SystemLink): this app's requests waiting on another app's activity, by id; and this app's activities
  // the system started for another app's request, with the token their result goes back under.
  private final Map<Integer, Request> elsewhere = new java.util.HashMap<>();
  // (Another process's ending takes from it on any thread; a controller has no equals of its own.)
  private final Map<ActivityController<? extends Activity>, Integer> forOther = new java.util.concurrent.ConcurrentHashMap<>();
  /** The tokens of those whose activity handed the request on to a plugin's stand-in (ServicePlugins.forward). */
  private final java.util.Set<Integer> handedOn = java.util.concurrent.ConcurrentHashMap.newKeySet();
  /** Answers to activities that are not in front, the first one first: each hears its own between onStart and onResume. */
  private final List<Held> held = new ArrayList<>();
  private record Held(Request request, int code, Intent data) {}
  private int nextId = 1;
  private Request picking;
  private int pickTicket = -1;
  private DocumentChooser chooser;
  private android.app.AlertDialog captureDialog;
  private Activity captureOver;
  /** The on-screen picker of a headless run (-Dapksim.picker=screen), open while {@link #picking} waits on it. */
  private PickerScreen screen;

  /** An in-app activity started for a result: its result goes to the requester when it finishes. */
  void started(ActivityController<? extends Activity> c, Request request) {
    inApp.put(c, request);
  }

  /** Transfers an in-app pending request away from {@code child} (FLAG_ACTIVITY_FORWARD_RESULT), or null if none. */
  Request takePending(ActivityController<?> child) {
    return child == null ? null : inApp.remove(child);
  }

  /** Answers {@code r} with RESULT_CANCELED (refused target or for-result across tasks), once who asked is in front. */
  void cancel(Request r) {
    if (r != null) answer(r, Activity.RESULT_CANCELED, null);
  }

  /** C hears that its request CODE for INTENT was cancelled, before the next intent or as it resumes. */
  void answerCancelled(ActivityController<? extends Activity> c, Intent intent, int code) {
    if (c != null) held.add(new Held(new Request(c, intent, code, null), Activity.RESULT_CANCELED, null));
  }

  /** Cancels any pending result where {@code done} was the callee (e.g. crashed activity), notifying surviving requester once it is in front. */
  void cancelCallee(ActivityController<? extends Activity> done) {
    if (done == null) return;
    Integer token = forOther.remove(done);
    if (token != null && !answerHome(token, Activity.RESULT_CANCELED)) SystemLink.result(token, Activity.RESULT_CANCELED, null);
    Request r = inApp.remove(done);
    if (r != null) answer(r, Activity.RESULT_CANCELED, null);
  }

  /** Drops any pending requests whose requester is {@code gone} (e.g. crashed activity), closing any open picker it owned. */
  void cancelRequester(ActivityController<? extends Activity> gone) {
    if (gone == null) return;
    inApp.values().removeIf(r -> r.record() == gone);
    elsewhere.values().removeIf(r -> r.record() == gone);
    held.removeIf(h -> h.request.record() == gone);
    if (picking != null && picking.record() == gone) {
      closePicker();
      picking = null;
    }
  }

  /** {@code was} was relaunched as another record: it still owes, and is owed, the same results. */
  void rebuilt(ActivityController<? extends Activity> was, ActivityController<? extends Activity> now) {
    Integer token = forOther.remove(was);
    if (token != null) forOther.put(now, token);
    restored(was, now);
    if (picking != null) picking = rebuilt(picking, was, now);
  }

  /** The same after a process death, which a picker does not outlive here, and whose other apps' requests are cancelled. */
  void restored(ActivityController<? extends Activity> was, ActivityController<? extends Activity> now) {
    Request owed = inApp.remove(was);
    if (owed != null) inApp.put(now, owed);
    inApp.replaceAll((c, r) -> rebuilt(r, was, now));
    elsewhere.replaceAll((id, r) -> rebuilt(r, was, now));
    held.replaceAll(h -> new Held(rebuilt(h.request, was, now), h.code, h.data));
  }

  private static Request rebuilt(Request r, ActivityController<?> was, ActivityController<? extends Activity> now) {
    return r.record() != was ? r : new Request(now, r.intent(), r.code(), r.target());
  }

  /** A for-result intent the system starts in another app: the id its result comes back under. */
  int elsewhere(Request request) {
    int id = nextId++;
    elsewhere.put(id, request);
    return id;
  }

  /** `system result ID CODE DATA`: another app's answer to request ID, which comes after those that wait already. */
  String fromElsewhere(int id, int code, Intent data) {
    Request r = elsewhere.remove(id);
    if (r == null) return Answers.failed("no request " + id);
    answer(r, code, data);
    return "ok";
  }

  /** In another process: the answer to request ID, now, as the stand-in in the default one had it wait if it had to. */
  void fromStandIn(int id, int code, Intent data) {
    Request r = elsewhere.remove(id);
    if (r != null) deliver(r, code, data);
  }

  /** Answers other apps' requests RESULT_CANCELED, as when the activities they started go away (restart, rebuild). */
  void cancelForOthers() {
    for (ActivityController<? extends Activity> c : forOther.keySet()) {
      Integer token = forOther.remove(c);
      if (token != null) answerOther(token, Activity.RESULT_CANCELED, null);
    }
    for (int token : handedOn) answerHandedOn(token, Activity.RESULT_CANCELED, null);
  }

  /** The token of another app's request that CHILD forwards (FLAG_ACTIVITY_FORWARD_RESULT) and no longer answers, or null. */
  Integer handOn(ActivityController<?> child) {
    boolean home = fromHome(child);
    Integer token = forOther.remove(child);
    if (token != null) handedOn.add(token);
    if (home) forOther.put(child, forHome(code -> {}));  // its end still leads there
    return token;
  }

  /** The answer to a request handed on, unless it was cancelled meanwhile. */
  void answerHandedOn(int token, int code, Intent data) {
    if (handedOn.remove(token)) answerOther(token, code, data);
  }

  /** To the system, or in another process of the app to the stand-in in its default one. */
  private static void answerOther(int token, int code, Intent data) {
    if (answerHome(token, code)) return;
    if (AppProcesses.other()) AwayActivities.finished(token, code, data);
    else SystemLink.result(token, code, data);
  }

  /** Who hears the result of an activity that the phone's home screen started (--launcher), by its token, which is below 0. Main thread. */
  private static final Map<Integer, java.util.function.IntConsumer> FOR_HOME = new java.util.HashMap<>();
  private static int lastForHome;

  /** A token for an intent of the home screen's: HEARD gets the result code. */
  static int forHome(java.util.function.IntConsumer heard) {
    FOR_HOME.put(--lastForHome, heard);
    return lastForHome;
  }

  /** Whether the home screen started C for a result, so that the user is back there when it finishes. */
  boolean fromHome(ActivityController<? extends Activity> c) {
    Integer token = forOther.get(c);
    return token != null && FOR_HOME.containsKey(token);
  }

  /**
   * DONE, which the home screen started, has finished under another. One that is left of its task leads home in its place. STACK
   * is top first, without DONE; ABOVE of them were over it.
   */
  void homeUnder(List<ActivityController<? extends Activity>> stack, int above) {
    for (int i = above - 1; i >= 0; i--) {
      ActivityController<? extends Activity> c = stack.get(i);
      if (AppTasks.ownTask(c.get())) return;
      if (c.get().isFinishing()) continue;
      forOther.putIfAbsent(c, forHome(code -> {}));
      return;
    }
  }

  /**
   * The user goes home. What the home screen started, and what that opened in its task, the launcher's own, is left. STACK is
   * top first. Another task's screens over it stay, and so does what those opened. What has not started yet does not.
   */
  void cancelForHome(Collection<ActivityController<? extends Activity>> stack) {
    if (FOR_HOME.isEmpty()) return;
    List<ActivityController<? extends Activity>> over = new ArrayList<>();
    for (ActivityController<? extends Activity> c : stack) {
      over.add(c);
      Integer token = forOther.get(c);
      if (token == null || token > 0) {
        if (AppTasks.ownTask(c.get())) over.clear();
        continue;
      }
      // Its answer is heard now: they are home already, and where they go next is not for its end to change.
      forOther.remove(c);
      answerHome(token, c.get().isFinishing() ? shadowOf((Activity) c.get()).getResultCode() : Activity.RESULT_CANCELED);
      Host.dropStarts(over);
      for (ActivityController<? extends Activity> gone : over) gone.get().finish();
      over.clear();
    }
    for (int token : List.copyOf(FOR_HOME.keySet())) if (!forOther.containsValue(token)) answerHome(token, Activity.RESULT_CANCELED);
  }

  /** Whether the start with TOKEN was for the home screen, which has been left since. */
  static boolean cancelled(int token) {
    return token < 0 && !FOR_HOME.containsKey(token);
  }

  /** False: TOKEN is no request of the home screen's. */
  private static boolean answerHome(int token, int code) {
    if (token > 0) return false;
    java.util.function.IntConsumer heard = FOR_HOME.remove(token);
    if (heard != null) heard.accept(code);
    return true;
  }

  /** An activity started here for another app's request: its result goes back to the system under {@code token}. */
  void startedFor(ActivityController<? extends Activity> c, int token) {
    forOther.put(c, token);
  }

  /** What A started for the result CODE, on whichever stack. */
  List<Activity> startedBy(Activity a, int code) {
    List<Activity> out = new ArrayList<>();
    inApp.forEach((c, r) -> {
      if (r.requester() == a && r.code() == code) out.add(c.get());
    });
    return out;
  }

  /** A direct return to a live requester, rather than a task clear or an activity finishing under another. */
  boolean returnsTo(ActivityController<? extends Activity> done, Activity caller) {
    Request r = inApp.get(done);
    return r != null && r.requester() == caller && !caller.isFinishing() && !caller.isDestroyed();
  }

  void finished(ActivityController<? extends Activity> done) {
    finished(done, false);
  }

  /** As {@link #finished}, for a DONE with another activity over who asked: the answer waits until that one resumes, as on a device. */
  void finishedAway(ActivityController<? extends Activity> done) {
    finished(done, true);
  }

  /** What came for C while it was not in front. */
  void deliverHeld(ActivityController<?> c) {
    if (held.isEmpty()) return;
    List<Held> its = held.stream().filter(h -> h.request.record() == c).toList();
    held.removeAll(its);
    for (Held h : its) deliver(h.request, h.code, h.data);
  }

  private void finished(ActivityController<? extends Activity> done, boolean away) {
    held.removeIf(h -> h.request.record() == done);
    answerOther(done);
    Request r = inApp.remove(done);
    if (r == null || r.requester().isFinishing()) return;  // one that ends, too, hears of no result
    ShadowActivity s = shadowOf((Activity) done.get());
    Intent data = s.getResultIntent();
    String from = done.get().getPackageName(), to = r.requester().getPackageName();
    if (data != null && !from.equals(to)) {
      if (DesktopIpc.active) DesktopProviders.grantForIntent(from, to, data);
      data = DesktopBinders.copyIntent(data, from, to);
    }
    if (away) answer(r, s.getResultCode(), data);
    else deliver(r, s.getResultCode(), data);
  }

  /** Delivers it now to an activity in front, else as it resumes. */
  private void answer(Request r, int code, Intent data) {
    Activity asked = r.requester();
    if (asked != null && !asked.isResumed() && !asked.isFinishing()) held.add(new Held(r, code, data));
    else deliver(r, code, data);
  }

  /** Answers for all that are finishing, also one off the stack whose onPause ends the process. Any thread. */
  void answerFinishing() {
    for (ActivityController<? extends Activity> c : forOther.keySet()) if (c.get().isFinishing()) answerOther(c);
  }

  /** What DONE answers another app, or a stand-in in the app's default process, if one of those started it. Once; any thread. */
  void answerOther(ActivityController<? extends Activity> done) {
    Integer token = forOther.remove(done);
    if (token != null) {
      ShadowActivity s = shadowOf((Activity) done.get());
      answerOther(token, s.getResultCode(), s.getResultIntent());
    }
  }

  /** The types [intent] picks from: its own, or what the photo picker or the MediaStore collection it names has. */
  private static String picks(Intent intent) {
    if (intent.getType() != null) return intent.getType().replaceFirst("^vnd\\.android\\.cursor\\.dir/(image|video)$", "$1/*");
    if ("android.provider.action.PICK_IMAGES".equals(intent.getAction())) return "image/*,video/*";
    android.net.Uri from = intent.getData();
    List<String> path = from == null || !"media".equals(from.getAuthority()) ? List.of() : from.getPathSegments();
    if (path.size() < 2) return "*/*";
    return switch (path.get(1)) {  // content://media/VOLUME/images/media
      case "images" -> "image/*";
      case "video" -> "video/*";
      case "audio" -> "audio/*";
      default -> "*/*";
    };
  }

  /**
   * The types a picker offers. EXTRA_MIME_TYPES, when the app gives some, replace the intent's own type, as a device's
   * picker does: a request for every type with image/heic and video/x-matroska offers those two, and nothing else.
   * Otherwise {@code own}, the type of the intent (see {@link #picks}).
   */
  static String offered(String own, String[] extra) {
    return extra != null && extra.length > 0 ? String.join(",", extra) : own;
  }

  /** The picker screen lists at most this many files, newest first. */
  private static final int PICKER_MAX = 30;

  /** A file the picker lists, with its time for the order. */
  private record Found(Path path, FileTime time) {}

  /**
   * The regular files under the device's Pictures, DCIM and Download folders (recursively, hidden names skipped) whose
   * type matches {@code types}, comma-separated MIME types with wildcards: newest first, at most PICKER_MAX. Each folder
   * is walked once and closed; only a matching file is read for its time.
   */
  private static List<Path> matchingFiles(String types) {
    List<String> wanted = java.util.Arrays.stream(types.split(",")).map(String::trim).toList();
    Path root = Environment.getExternalStorageDirectory().toPath();
    List<Found> found = new ArrayList<>();
    for (String folder : List.of(Environment.DIRECTORY_PICTURES, Environment.DIRECTORY_DCIM, Environment.DIRECTORY_DOWNLOADS)) {
      Path dir = root.resolve(folder);
      if (!Files.isDirectory(dir)) continue;
      try (Stream<Path> walk = Files.walk(dir)) {
        for (Iterator<Path> it = walk.iterator(); it.hasNext(); ) {
          Path p = it.next();
          if (hidden(dir, p) || !typeMatches(p.getFileName().toString(), wanted) || !Files.isRegularFile(p)) continue;
          found.add(new Found(p, Files.getLastModifiedTime(p)));
        }
      } catch (IOException | UncheckedIOException e) {
        // an unreadable folder: the others still count
      }
    }
    found.sort(Comparator.comparing(Found::time).reversed());
    return found.stream().limit(PICKER_MAX).map(Found::path).toList();
  }

  private static boolean hidden(Path dir, Path p) {
    for (Path part : dir.relativize(p)) {
      if (part.toString().startsWith(".")) return true;
    }
    return false;
  }

  /** The MIME type of a file name by its extension, as Android's MimeTypeMap has it (null when unknown). */
  static String mimeOf(String name) {
    int dot = name.lastIndexOf('.');
    if (dot < 0) return null;
    return android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substring(dot + 1).toLowerCase(java.util.Locale.ROOT));
  }

  private static boolean typeMatches(String name, List<String> wanted) {
    if (wanted.contains("*/*")) return true;
    String type = mimeOf(name);
    if (type == null) return false;
    for (String w : wanted) {
      if (w.equals(type) || (w.endsWith("/*") && type.startsWith(w.substring(0, w.length() - 1)))) return true;
    }
    return false;
  }

  /** A chooser over a picker or the camera asks nothing, as there is one of each to choose from: what it holds. */
  private static Request unwrapped(Request r) {
    if (!Intent.ACTION_CHOOSER.equals(r.intent().getAction())) return r;
    Intent inner = r.intent().getParcelableExtra(Intent.EXTRA_INTENT, Intent.class);
    if (inner == null || inner.getComponent() != null || inner.getAction() == null) return r;
    boolean known = List.of(Intent.ACTION_OPEN_DOCUMENT, Intent.ACTION_GET_CONTENT, Intent.ACTION_PICK, "android.provider.action.PICK_IMAGES",
        Intent.ACTION_OPEN_DOCUMENT_TREE, Intent.ACTION_CREATE_DOCUMENT, android.provider.MediaStore.ACTION_IMAGE_CAPTURE).contains(inner.getAction());
    if (!known) return r;
    try {
      Cameras.checkCapturePermission(r.requester(), inner);
    } catch (SecurityException denied) {
      // The app has already started the chooser. Its denied capture leaves the chooser to answer RESULT_CANCELED.
      return r;
    }
    return new Request(r.record(), inner, r.code(), r.target());
  }

  /** A for-result intent no activity here handles: a picker, something the Mac opens, or cancelled. */
  void outside(Request request) {
    Request r = unwrapped(request);
    Intent intent = r.intent();
    String action = String.valueOf(intent.getAction());
    if (action.equals("android.content.pm.action.REQUEST_PERMISSIONS")) return;  // Permissions answers these
    boolean picker = action.equals(Intent.ACTION_OPEN_DOCUMENT) || action.equals(Intent.ACTION_GET_CONTENT)
        || action.equals(Intent.ACTION_PICK) || action.equals("android.provider.action.PICK_IMAGES");
    boolean capture = Cameras.fake() && android.provider.MediaStore.ACTION_IMAGE_CAPTURE.equals(action);
    String mime = picker ? picks(intent) : null;
    if (capture && picking == null) {
      picking = r;
      System.err.println("[apksim] camera capture waiting: choose in the app's window, or answer with `pick`, `pick FILE`, or `pick cancel`");
      showCapture(r.requester(), r);
      return;
    }
    if (r.wantsPlace() && picking == null) {
      picking = r;
      System.err.println("[apksim] " + (r.wantsFolder() ? "a folder is asked for: choose it in the app's window, or `pick /sdcard/FOLDER`"
          : "a place to save \"" + r.title() + "\" (" + r.type() + ") is asked for: choose it in the app's window, or `pick`, `pick /sdcard/FOLDER/`, `pick /sdcard/FOLDER/NAME`")
          + " or `pick cancel`");
      show(() -> DocumentChooser.show(r.requester(), r.wantsFolder() ? null : r.type(), r.title(), startingFolder(r), new DocumentChooser.Answer() {
        @Override
        public String choose(String folder, String name) {
          return place(folder, name);
        }

        @Override
        public void cancel() {
          if (picking == r) answerPick(List.of());
        }
      }));
      return;
    }
    if (picker && !SimWindow.isHeadless() && picking == null) {
      picking = r;
      pickTicket = SimWindow.pickFiles(offered(mime, intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES)), r.limit() > 1);
      System.err.println("[apksim] file picker for " + action + " (" + mime + "); or answer with `pick FILE...` / `pick cancel`");
      return;
    }
    if (picker && SimWindow.isHeadless() && picking == null) {
      picking = r;
      String[] extra = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES);
      if ("screen".equals(System.getProperty("apksim.picker"))) {
        String types = offered(mime, extra);
        // Posted: the requester's startActivityForResult returns before the picker shows, as on a device.
        new Handler(Looper.getMainLooper()).post(() -> {
          if (picking == r) showScreen(r, matchingFiles(types));
        });
        System.err.println("[apksim] file picker on screen (" + mime + "): tap a file, or Back to cancel");
        return;
      }
      System.err.println("[apksim] file picker waiting (" + mime + "): answer with `pick FILE...` or `pick cancel`");
      return;
    }
    // Sharing and links go to the Mac here too: libraries start a chooser for its result (expo-sharing). The answer is
    // the one a device's chooser gives, which does not tell what was done with it.
    if (!DeviceControls.openOnHost(intent)) System.err.println("[apksim] no activity for " + intent + ": answered RESULT_CANCELED");
    answer(r, Activity.RESULT_CANCELED, null);
  }

  /** Puts up the chooser of the waiting request. One that cannot be (the activity has no window) is an answer too. */
  private void show(java.util.function.Supplier<DocumentChooser> up) {
    try {
      chooser = up.get();
    } catch (RuntimeException e) {
      System.err.println("[apksim] the chooser could not be shown, cancelled: " + e);
      answerPick(List.of());
    }
  }

  /** Where the chooser opens: the folder the app names (EXTRA_INITIAL_URI), else Download for a file and all of it for a folder. */
  private static String startingFolder(Request r) {
    Uri at = r.intent().getParcelableExtra(android.provider.DocumentsContract.EXTRA_INITIAL_URI, Uri.class);
    if (at != null && DeviceDocuments.AUTHORITY.equals(at.getAuthority())) {
      try {
        String id = android.provider.DocumentsContract.isTreeUri(at) && at.getPathSegments().size() == 2
            ? android.provider.DocumentsContract.getTreeDocumentId(at) : android.provider.DocumentsContract.getDocumentId(at);
        String rel = DeviceDocuments.relativeOfId(id);
        if (rel != null && !DeviceDocuments.at(rel).isDirectory()) rel = DocumentChooser.parent(rel);
        if (rel != null && !DeviceDocuments.hidden(rel) && DeviceDocuments.at(rel).isDirectory()) return rel;
      } catch (IllegalArgumentException e) {
        // no document's URI: as if none was given
      }
    }
    return r.wantsFolder() ? "" : android.os.Environment.DIRECTORY_DOWNLOADS;
  }

  /**
   * Forgets every pending request without answering it, and closes a file panel still open: `restart` destroyed the
   * activities that asked, and the next screen's requests must not queue behind theirs.
   */
  void clear() {
    inApp.clear();
    elsewhere.clear();
    held.clear();
    cancelForOthers();
    closePicker();
    picking = null;
  }

  private void showCapture(Activity over, Request r) {
    try {
      android.app.AlertDialog d = DocumentChooser.builder(over)
          .setTitle("Camera")
          .setMessage("Take a photo with the simulated camera?")
          .setPositiveButton("Take photo", (dlg, which) -> {
            if (picking == r) {
              String reply = pickCapture("");
              if (Answers.isFailed(reply)) System.err.println("[apksim] " + reply);
            }
          })
          .setNegativeButton("Cancel", (dlg, which) -> {
            if (picking == r) answerPick(List.of());
          })
          .setOnCancelListener(dlg -> {
            if (picking == r) answerPick(List.of());
          })
          .create();
      DocumentChooser.open(d);
      captureDialog = d;
      captureOver = over;
    } catch (RuntimeException e) {
      System.err.println("[apksim] the camera dialog could not be shown, cancelled: " + e);
      if (picking == r) answerPick(List.of());
    }
  }

  private void closeCapture() {
    DocumentChooser.close(captureDialog);
    captureDialog = null;
    captureOver = null;
  }

  private void closePicker() {
    if (pickTicket >= 0) SimWindow.dismissPick();
    pickTicket = -1;
    if (chooser != null) chooser.dismiss();
    chooser = null;
    closeCapture();
    if (screen != null) {
      PickerScreen s = screen;
      screen = null;
      s.close();
    }
  }

  /** Polled each loop turn: the Mac panel's answer. */
  boolean isPending() {
    return picking != null && pickTicket >= 0;
  }

  void tick() {
    if (picking == null) return;
    Activity asks = picking.requester();
    if (asks.isDestroyed()) {
      // Gone for good, not recreated: nobody is left to answer, and the next request must not find this one waiting.
      System.err.println("[apksim] the activity that opened the picker is gone: closed");
      closePicker();
      picking = null;
      return;
    }
    if (chooser != null && chooser.over() != asks) show(() -> chooser.movedTo(asks));
    if (screen != null) screen.moveTo(asks);
    if (captureDialog != null && captureOver != asks) {
      closeCapture();
      showCapture(asks, picking);
    }
    if (pickTicket < 0) return;
    String paths = SimWindow.pickResult(pickTicket);
    if (paths == null) return;
    pickTicket = -1;  // the panel closed itself
    answerPick(paths.isEmpty() ? List.of() : List.of(paths.split("\n")));
  }

  /**
   * pick FILE... | pick cancel: answers a waiting picker from the control channel. For a folder or a file to save: one
   * path under /sdcard, with its spaces (two in a row come as one: Control splits the line).
   */
  String pick(String[] a) {
    if (picking == null) return Answers.failed("no picker is waiting");
    if (picking.isCapture()) return pickCapture(String.join(" ", java.util.Arrays.copyOfRange(a, 1, a.length)));
    if (picking.wantsPlace()) return pickPlace(String.join(" ", java.util.Arrays.copyOfRange(a, 1, a.length)));
    List<String> files = new ArrayList<>();
    for (int i = 1; i < a.length; i++) if (!a[i].equals("cancel")) files.add(Storage.absolute(a[i]).toString());
    // No file is a request cancelled: what `pick cancel` asks for, and a `pick` with nothing after it does not.
    boolean asked = !files.isEmpty() || a.length > 1 && a[1].equals("cancel");
    return asked ? answerPick(files) : Answers.failed(answerPick(files));
  }

  /**
   * Answers a waiting {@code MediaStore.ACTION_IMAGE_CAPTURE} request: {@code pick} uses the current fake camera frame
   * (or still image), {@code pick FILE} uses that image, and {@code pick cancel} returns {@code RESULT_CANCELED}.
   */
  private String pickCapture(String arg) {
    arg = arg.trim();
    if (arg.equals("cancel")) return answerPick(List.of());
    Request r = picking;
    android.graphics.Bitmap frame;
    if (arg.isEmpty()) {
      frame = dev.apksim.camera.FakeCamera.captureFrame();
    } else {
      Path file = Storage.absolute(arg);
      if (!Files.isReadable(file)) {
        return Answers.failed("error: cannot read " + file + " (still waiting, `pick cancel` cancels)");
      }
      frame = android.graphics.BitmapFactory.decodeFile(file.toString());
      if (frame == null) {
        return Answers.failed("error: cannot decode image " + file + " (still waiting, `pick cancel` cancels)");
      }
    }
    closePicker();
    picking = null;
    Uri out;
    try {
      out = r.intent().getParcelableExtra(android.provider.MediaStore.EXTRA_OUTPUT, Uri.class);
    } catch (RuntimeException e) {
      frame.recycle();
      deliver(r, Activity.RESULT_CANCELED, null);
      return Answers.failed("error: could not read EXTRA_OUTPUT: " + e.getMessage());
    }
    if (out != null) {
      String error = null;
      try (java.io.OutputStream os = r.requester().getContentResolver().openOutputStream(out)) {
        if (os == null || !frame.compress(android.graphics.Bitmap.CompressFormat.JPEG, 90, os)) {
          error = "could not write EXTRA_OUTPUT " + out;
        }
      } catch (java.io.IOException | RuntimeException e) {
        error = "could not write EXTRA_OUTPUT " + out + ": " + e.getMessage();
      } finally {
        frame.recycle();
      }
      if (error != null) {
        deliver(r, Activity.RESULT_CANCELED, null);
        return Answers.failed("error: " + error);
      }
      deliver(r, Activity.RESULT_OK, new Intent());
      return "captured " + out;
    }
    int maxSide = 160;
    float scale = Math.min(1f, (float) maxSide / Math.max(frame.getWidth(), frame.getHeight()));
    int tw = Math.max(1, Math.round(frame.getWidth() * scale));
    int th = Math.max(1, Math.round(frame.getHeight() * scale));
    android.graphics.Bitmap thumb =
        tw == frame.getWidth() && th == frame.getHeight()
            ? frame
            : android.graphics.Bitmap.createScaledBitmap(frame, tw, th, true);
    if (thumb != frame) frame.recycle();
    deliver(r, Activity.RESULT_OK, new Intent().putExtra("data", thumb));
    return "captured thumbnail";
  }

  /**
   * pick for a request that wants a place. A folder: `pick /sdcard/Trips`, made if it is not there. A file: `pick` saves
   * the suggested name in Download, `pick /sdcard/Documents/` in that folder, `pick /sdcard/Documents/a.pdf` as that
   * file. An answer that cannot be is an error, and the request goes on waiting.
   */
  private String pickPlace(String path) {
    if (path.equals("cancel")) return answerPick(List.of());
    boolean folder = picking.wantsFolder();
    String waits = " (still waiting, `pick cancel` cancels)";
    if (path.isEmpty() && folder) return Answers.failed("error: pick /sdcard/FOLDER, the app asks for a folder" + waits);
    String at = path.isEmpty() ? android.os.Environment.DIRECTORY_DOWNLOADS : DeviceDocuments.relative(path);
    if (at == null) return Answers.failed("error: " + path + " is not on the device's storage: name a path under /sdcard" + waits);
    String name = null;
    if (!folder && !path.isEmpty() && !path.endsWith("/") && !DeviceDocuments.at(at).isDirectory()) {
      name = at.substring(at.lastIndexOf('/') + 1);
      at = DocumentChooser.parent(at);
    }
    Uri[] made = new Uri[1];
    String no = place(at, name, made);
    return no != null ? Answers.failed("error: " + no + waits) : "picked " + List.of(made[0]);
  }

  private String place(String folder, String name) {
    return place(folder, name, new Uri[1]);
  }

  /**
   * Answers the waiting request with a folder of the device's storage, or a file in it: {@code name}, the file of that
   * name if there is one; null is the suggested name, numbered if it is taken. Null when done, else why it cannot be.
   */
  private String place(String folder, String name, Uri[] made) {
    Request r = picking;
    if (r == null) return "no picker is waiting";
    Activity app = r.requester();
    String shown = folder.isEmpty() ? "/sdcard" : "/sdcard/" + folder;
    if (r.wantsFolder() ? DeviceDocuments.blocks(app, folder) : DeviceDocuments.hidden(folder)) {
      return "Android gives no app " + shown + (r.wantsFolder() ? " as a whole" : "");
    }
    java.io.File dir = DeviceDocuments.at(folder);
    if (!dir.isDirectory() && !dir.mkdirs()) return shown + " is not a folder and could not be made one";
    int flags = Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION;
    Uri uri;
    if (r.wantsFolder()) {
      flags |= Intent.FLAG_GRANT_PREFIX_URI_PERMISSION;
      uri = android.provider.DocumentsContract.buildTreeDocumentUri(DeviceDocuments.AUTHORITY, DeviceDocuments.id(folder));
    } else {
      java.io.File there = name == null ? null : DeviceDocuments.target(folder, r.type(), name);
      try {
        uri = there != null && there.isFile()
            ? android.provider.DocumentsContract.buildDocumentUri(DeviceDocuments.AUTHORITY, DeviceDocuments.id(DocumentChooser.child(folder, there.getName())))
            : android.provider.DocumentsContract.createDocument(app.getContentResolver(),
                android.provider.DocumentsContract.buildDocumentUri(DeviceDocuments.AUTHORITY, DeviceDocuments.id(folder)), r.type(), name == null ? r.title() : name);
      } catch (java.io.FileNotFoundException | RuntimeException e) {
        return "the file could not be made in " + shown + ": " + e.getMessage();
      }
    }
    made[0] = uri;
    closePicker();
    picking = null;
    deliver(r, Activity.RESULT_OK, new Intent().setData(uri).addFlags(flags));
    return null;
  }

  /** Opens the on-screen picker over the requester; the requester is gone, it is cancelled. */
  private void showScreen(Request r, List<Path> files) {
    if (r.requester().isFinishing() || r.requester().isDestroyed()) {
      answerPick(List.of());
      return;
    }
    screen = new PickerScreen(r.requester(), files,
        file -> {
          if (picking == r) answerPick(List.of(file.toString()));
        },
        () -> {
          if (picking == r) answerPick(List.of());
        });
    screen.show();
  }

  private String answerPick(List<String> paths) {
    Request r = picking;
    closePicker();
    picking = null;
    if (paths.isEmpty()) {
      deliver(r, Activity.RESULT_CANCELED, null);
      return "cancelled";
    }
    List<Uri> uris = new ArrayList<>();
    int limit = r.limit();
    for (String p : paths) {
      Path file = Path.of(p);
      if (!Files.isReadable(file)) {
        // The launcher's macOS sandbox keeps the app out of ~/Documents and ~/Desktop, file panel or not.
        System.err.println("[apksim] cannot read " + p + " (the sandbox blocks ~/Documents and ~/Desktop; use Downloads)");
        continue;
      }
      uris.add(PickedFiles.add(file));
      if (uris.size() == limit) break;
    }
    if (uris.isEmpty()) {
      deliver(r, Activity.RESULT_CANCELED, null);
      return Answers.failed("nothing readable picked: cancelled");
    }
    Intent data = new Intent().setData(uris.get(0)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    if (MediaStore.ACTION_PICK_IMAGES.equals(r.intent().getAction())) data.addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
    if (limit > 1) {
      ClipData clip = ClipData.newRawUri("picked", uris.get(0));
      for (int i = 1; i < uris.size(); i++) clip.addItem(new ClipData.Item(uris.get(i)));
      data.setClipData(clip);
    }
    deliver(r, Activity.RESULT_OK, data);
    return "picked " + uris;
  }

  private static void deliver(Request r, int code, Intent data) {
    Activity requester = r.requester();
    if (requester == null || requester.isDestroyed()) return;
    if (data != null) data.setExtrasClassLoader(requester.getClassLoader());
    // receiveResult looks up the code by Intent.FilterComparison, which ignores extras.
    Runnable dispatch = () -> shadowOf(requester).internalCallDispatchActivityResult(r.target(), r.code(), code, data);
    if (DesktopIpc.active) DesktopIpc.withPackage(requester.getPackageName(), dispatch);
    else dispatch.run();
  }
}
