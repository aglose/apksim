package com.android.documentsui;

import com.android.externalstorage.ExternalStorageProvider;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Environment;
import android.provider.DocumentsContract;
import android.provider.MediaStore;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;

/**
 * One request for a file, a folder, a place to save a file or a photo of the camera, from the screen it puts up to its
 * answer. The engine's Pickers makes it, passes on what `pick` says and gives the answer to who asked. Main thread.
 */
final class Request {
  private static final String WAITS = " (still waiting, `pick cancel` cancels)";
  /** The list has at most this many files, newest first. */
  private static final int MOST = 30;

  private final Intent intent;
  private Activity over;
  private FolderDialog folders;
  private FilesDialog files;
  private AlertDialog camera;
  private boolean answered;

  Request(Activity over, Intent intent) {
    this.over = over;
    this.intent = intent;
  }

  /** Hands the answer to the engine. */
  private native void answer(int code, Intent data);
  /** The camera's picture now, null when there is none. */
  private static native Bitmap photo();

  private boolean wantsFolder() { return Intent.ACTION_OPEN_DOCUMENT_TREE.equals(intent.getAction()); }
  private boolean wantsPlace() { return wantsFolder() || Intent.ACTION_CREATE_DOCUMENT.equals(intent.getAction()); }
  private boolean wantsPhoto() { return MediaStore.ACTION_IMAGE_CAPTURE.equals(intent.getAction()); }
  private int limit() {
    if (MediaStore.ACTION_PICK_IMAGES.equals(intent.getAction()))
      return Math.max(1, Math.min(MediaStore.getPickImagesMaxLimit(), intent.getIntExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, 1)));
    return intent.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false) ? Integer.MAX_VALUE : 1;
  }
  private String type() { return intent.getType() == null ? "*/*" : intent.getType(); }
  private String title() {
    String title = intent.getStringExtra(Intent.EXTRA_TITLE);
    return title == null || title.isBlank() ? "Untitled" : title;
  }

  /** The types it picks from, comma-separated. EXTRA_MIME_TYPES replace the intent's own type, as on a device. */
  private String types() {
    String[] extra = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES);
    if (extra != null && extra.length > 0) return String.join(",", extra);
    if (intent.getType() != null) return intent.getType().replaceFirst("^vnd\\.android\\.cursor\\.dir/(image|video)$", "$1/*");
    if ("android.provider.action.PICK_IMAGES".equals(intent.getAction())) return "image/*,video/*";
    List<String> path = intent.getData() == null || !"media".equals(intent.getData().getAuthority()) ? List.of() : intent.getData().getPathSegments();
    if (path.size() < 2) return "*/*";
    return switch (path.get(1)) { // content://media/VOLUME/images/media
      case "images" -> "image/*";
      case "video" -> "video/*";
      case "audio" -> "audio/*";
      default -> "*/*";
    };
  }

  /** What the engine's log says of it, and for files the types and whether it takes several: a Mac's file panel can answer that. */
  String[] about() {
    if (wantsPhoto()) return new String[] {"camera capture waiting: choose on the screen, or answer with `pick`, `pick FILE`, or `pick cancel`"};
    if (wantsFolder()) return new String[] {"a folder is asked for: choose it on the screen, or `pick /sdcard/FOLDER` or `pick cancel`"};
    if (wantsPlace()) return new String[] {"a place to save \"" + title() + "\" (" + type() + ") is asked for: choose it on the screen, or `pick`, "
        + "`pick /sdcard/FOLDER/`, `pick /sdcard/FOLDER/NAME` or `pick cancel`"};
    return new String[] {"file picker waiting (" + types() + "): tap a file, or answer with `pick FILE...` or `pick cancel`", types(), limit() > 1 ? "multiple" : ""};
  }

  /** Puts up its screen. One that cannot be (the activity has no window) is an answer too. */
  void show() {
    try {
      if (wantsPhoto()) showCamera();
      else if (wantsPlace()) folders = FolderDialog.show(over, wantsFolder() ? null : type(), title(), startingFolder(), new FolderDialog.Answer() {
        @Override public String choose(String folder, String name) { return place(folder, name, new Uri[1]); }
        @Override public void cancel() { Request.this.cancel(); }
      });
      else {
        String types = types();
        files = new FilesDialog(over, types.matches("((image|video)/[^,]*,?)+"), matching(types),
            f -> found(List.of(ExternalStorageProvider.document(ExternalStorageProvider.relative(f.getPath())))), this::cancel);
        files.show();
      }
    } catch (RuntimeException e) {
      android.util.Log.w("apksim", "the picker could not be shown, cancelled: " + e);
      cancel();
    }
  }

  /** The activity that asked was made again: its screen goes over the new one. */
  void moveTo(Activity to) {
    over = to;
    if (answered) return;
    if (folders != null) folders = folders.movedTo(to);
    if (files != null) files.moveTo(to);
    if (camera != null) { FolderDialog.close(camera); showCamera(); }
  }

  /** Takes the screen down, with nobody left to answer. */
  void close() {
    answered = true;
    if (folders != null) folders.dismiss();
    if (files != null) files.close();
    FolderDialog.close(camera);
    folders = null;
    files = null;
    camera = null;
  }

  private void done(int code, Intent data) {
    if (answered) return;
    close();
    answer(code, data);
  }
  private void cancel() { done(Activity.RESULT_CANCELED, null); }

  private void showCamera() {
    camera = FolderDialog.builder(over).setTitle("Camera").setMessage("Take a photo with the simulated camera?")
        .setPositiveButton("Take photo", (d, w) -> {
          String said = capture(photo());
          if (said.startsWith("error:")) android.util.Log.w("apksim", said);
        })
        .setNegativeButton("Cancel", (d, w) -> cancel()).setOnCancelListener(d -> cancel()).create();
    FolderDialog.open(camera);
  }

  /** Where the chooser opens: the folder the app names, else Download for a file and all of it for a folder. */
  private String startingFolder() {
    Uri at = intent.getParcelableExtra(DocumentsContract.EXTRA_INITIAL_URI);
    if (at != null && ExternalStorageProvider.AUTHORITY.equals(at.getAuthority())) {
      try {
        String id = DocumentsContract.isTreeUri(at) && at.getPathSegments().size() == 2 ? DocumentsContract.getTreeDocumentId(at) : DocumentsContract.getDocumentId(at);
        String folder = ExternalStorageProvider.relativeOfId(id);
        if (folder != null && !ExternalStorageProvider.at(folder).isDirectory()) folder = FolderDialog.parent(folder);
        if (folder != null && !ExternalStorageProvider.hidden(folder) && ExternalStorageProvider.at(folder).isDirectory()) return folder;
      } catch (IllegalArgumentException e) {
        // no document's URI: as if none was given
      }
    }
    return wantsFolder() ? "" : Environment.DIRECTORY_DOWNLOADS;
  }

  private static boolean matches(String name, String types) {
    if (types.contains("*/*")) return true;
    String type = ExternalStorageProvider.typeOf(name);
    if (type != null) for (String each : types.split(",")) {
      String w = each.strip();
      if (w.equals(type) || w.endsWith("/*") && type.startsWith(w.substring(0, w.length() - 1))) return true;
    }
    return false;
  }
  private static void collect(File folder, String types, List<File> into) {
    File[] in = folder.listFiles();
    if (in != null) for (File f : in) {
      if (f.getName().startsWith(".")) continue;
      if (f.isDirectory()) collect(f, types, into);
      else if (matches(f.getName(), types)) into.add(f);
    }
  }
  private static List<File> matching(String types) {
    List<File> found = new ArrayList<>();
    for (String folder : List.of(Environment.DIRECTORY_PICTURES, Environment.DIRECTORY_DCIM, Environment.DIRECTORY_DOWNLOADS, Environment.DIRECTORY_DOCUMENTS))
      collect(ExternalStorageProvider.at(folder), types, found);
    found.sort((a, b) -> Long.compare(b.lastModified(), a.lastModified()));
    return found.size() > MOST ? found.subList(0, MOST) : found;
  }

  private String found(List<Uri> uris) {
    Intent data = new Intent().setData(uris.get(0)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    if (MediaStore.ACTION_PICK_IMAGES.equals(intent.getAction())) data.addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
    if (Intent.ACTION_OPEN_DOCUMENT.equals(intent.getAction())) {
      data.addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
      boolean device = false; // a file of the Mac is only read, which PickedFiles sees to
      for (Uri each : uris) device |= ExternalStorageProvider.AUTHORITY.equals(each.getAuthority());
      if (device) data.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    }
    if (limit() > 1) {
      ClipData clip = ClipData.newRawUri("picked", uris.get(0));
      for (Uri each : uris.subList(1, uris.size())) clip.addItem(new ClipData.Item(each));
      data.setClipData(clip);
    }
    done(Activity.RESULT_OK, data);
    return "picked " + uris;
  }

  /** The command's answer to a request for files. The engine has put the Mac's at these paths. */
  String pickFiles(String[] paths) {
    if (paths.length == 0) {
      cancel();
      return "cancelled";
    }
    List<Uri> uris = new ArrayList<>();
    for (String path : paths) {
      String here = ExternalStorageProvider.relative(path);
      uris.add(here != null ? ExternalStorageProvider.document(here) : PickedFiles.add(new File(path)));
      if (uris.size() == limit()) break;
    }
    return found(uris);
  }

  /** `pick [PATH]` for anything but files. */
  String pick(String path) {
    if (path.equals("cancel")) {
      cancel();
      return "cancelled";
    }
    if (wantsPhoto()) return capture(path.isEmpty() ? photo() : BitmapFactory.decodeFile(path));
    if (path.isEmpty() && wantsFolder()) return "error: pick /sdcard/FOLDER, the app asks for a folder" + WAITS;
    String at = path.isEmpty() ? Environment.DIRECTORY_DOWNLOADS : ExternalStorageProvider.relative(path);
    if (at == null) return "error: " + path + " is not on the device's storage: name a path under /sdcard" + WAITS;
    String name = null;
    if (!wantsFolder() && !path.isEmpty() && !path.endsWith("/") && !ExternalStorageProvider.at(at).isDirectory()) {
      name = at.substring(at.lastIndexOf('/') + 1);
      at = FolderDialog.parent(at);
    }
    Uri[] made = new Uri[1];
    String no = place(at, name, made);
    return no != null ? "error: " + no + WAITS : "picked " + List.of(made[0]);
  }

  /** Answers with a folder, or a file in it: the one of this name, or without a name the suggested one, numbered if it is taken. */
  private String place(String folder, String name, Uri[] made) {
    String shown = folder.isEmpty() ? "/sdcard" : "/sdcard/" + folder;
    if (wantsFolder() ? ExternalStorageProvider.blocks(over, folder) : ExternalStorageProvider.hidden(folder))
      return "Android gives no app " + shown + (wantsFolder() ? " as a whole" : "");
    File dir = ExternalStorageProvider.at(folder);
    if (!dir.isDirectory() && !dir.mkdirs()) return shown + " is not a folder and could not be made one";
    int flags = Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION;
    Uri uri;
    if (wantsFolder()) {
      flags |= Intent.FLAG_GRANT_PREFIX_URI_PERMISSION;
      uri = DocumentsContract.buildTreeDocumentUri(ExternalStorageProvider.AUTHORITY, ExternalStorageProvider.id(folder));
    } else {
      File there = name == null ? null : ExternalStorageProvider.target(folder, type(), name);
      try {
        uri = there != null && there.isFile() ? ExternalStorageProvider.document(FolderDialog.child(folder, there.getName()))
            : DocumentsContract.createDocument(over.getContentResolver(), ExternalStorageProvider.document(folder), type(), name == null ? title() : name);
      } catch (FileNotFoundException | RuntimeException e) {
        return "the file could not be made in " + shown + ": " + e.getMessage();
      }
      if (uri == null) return "the file could not be made in " + shown;
    }
    made[0] = uri;
    done(Activity.RESULT_OK, new Intent().setData(uri).addFlags(flags));
    return null;
  }

  /** The photo goes to EXTRA_OUTPUT, or as a small one with the answer. */
  private String capture(Bitmap frame) {
    if (frame == null) return "error: no picture" + WAITS;
    Uri out = intent.getParcelableExtra(MediaStore.EXTRA_OUTPUT);
    if (out == null) {
      float scale = Math.min(1f, 160f / Math.max(frame.getWidth(), frame.getHeight()));
      Bitmap small = Bitmap.createScaledBitmap(frame, Math.max(1, Math.round(frame.getWidth() * scale)), Math.max(1, Math.round(frame.getHeight() * scale)), true);
      done(Activity.RESULT_OK, new Intent().putExtra("data", small));
      return "captured thumbnail";
    }
    String error = null;
    try (OutputStream to = over.getContentResolver().openOutputStream(out)) {
      if (to == null || !frame.compress(Bitmap.CompressFormat.JPEG, 90, to)) error = "";
    } catch (IOException | RuntimeException e) {
      error = ": " + e.getMessage();
    }
    frame.recycle();
    if (error != null) {
      cancel();
      return "error: could not write EXTRA_OUTPUT " + out + error;
    }
    done(Activity.RESULT_OK, new Intent());
    return "captured " + out;
  }
}
