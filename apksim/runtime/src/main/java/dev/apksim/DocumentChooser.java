package dev.apksim;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Dialog;
import android.content.Context;
import android.content.res.Configuration;
import android.provider.DocumentsContract;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;
import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * Where ACTION_OPEN_DOCUMENT_TREE and ACTION_CREATE_DOCUMENT are answered by hand: a dialog over the activity that asked,
 * with the folders of the device's storage. Drawn by the app's own framework, so it is there in the Mac's window, a
 * browser tab, `nodes` and a screenshot alike, and needs nothing of the Mac's (a file panel there could only refuse
 * every folder but the ones inside this instance's data). `pick` answers it too (ActivityResults).
 */
final class DocumentChooser {
  /** What becomes of the choice. */
  interface Answer {
    /** The folder at a DeviceDocuments.relative path, and for a file the name typed. Null, or why that cannot be. */
    String choose(String folder, String name);

    void cancel();
  }

  private static final String UP = "..";

  private final Activity over;
  private final String type;  // of the file to save, or null for a folder
  private final Answer answer;
  private final AlertDialog dialog;
  private final EditText name;
  private final TextView path;
  private final TextView note;
  private final ArrayAdapter<String> folders;
  private AlertDialog asking;  // a new folder's name, or whether to replace a file
  private String folder;

  /** Shows it. {@code type} is the MIME type of the file to save, null to choose a folder; {@code folder} is where it starts. */
  static DocumentChooser show(Activity over, String type, String name, String folder, Answer answer) {
    return new DocumentChooser(over, type, name, folder, answer);
  }

  private DocumentChooser(Activity over, String type, String suggested, String start, Answer answer) {
    this.over = over;
    this.type = type;
    this.answer = answer;
    AlertDialog.Builder b = builder(over).setTitle(type == null ? "Choose a folder" : "Save a file");
    Context c = b.getContext();
    LinearLayout view = column(c);
    name = type == null ? null : field(c, "File name", suggested);
    if (name != null) view.addView(name);
    path = new TextView(c);
    view.addView(path);
    note = new TextView(c);
    view.addView(note);
    folders = new ArrayAdapter<>(c, android.R.layout.simple_list_item_1);
    ListView list = new ListView(c);
    list.setAdapter(folders);
    list.setOnItemClickListener((p, v, at, id) -> {
      String to = folders.getItem(at);
      go(to.equals(UP) ? parent(folder) : child(folder, to));
    });
    view.addView(list, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1));
    dialog = b.setView(view)
        .setPositiveButton(type == null ? "Use this folder" : "Save", null)
        .setNegativeButton("Cancel", (d, w) -> answer.cancel())
        .setNeutralButton("New folder", null)
        .setOnCancelListener(d -> answer.cancel())
        .create();
    open(dialog);
    // Set here, not in the builder, whose listeners close the dialog whatever came of the press.
    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> choose(false));
    dialog.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v -> newFolder());
    go(start);
  }

  /** The same one over another activity, after the one that asked was recreated. */
  DocumentChooser movedTo(Activity to) {
    dismiss();
    return new DocumentChooser(to, type, name == null ? null : name.getText().toString(), folder, answer);
  }

  Activity over() {
    return over;
  }

  void dismiss() {
    close(asking);
    close(dialog);
  }

  /**
   * Takes a dialog down, leaving none of its windows on screen. A dismiss that throws (its window went with the
   * activity's, a restart or a process death) is no error: the dialog is down already. Nor is isShowing() false a sign that
   * its window is gone: the framework can clear it when the activity stops (`home`) and leave the window attached, which
   * came back on top at `resume`. Such a window is removed here.
   */
  static void close(Dialog d) {
    if (d == null) return;
    try {
      if (d.isShowing()) d.dismiss();
    } catch (IllegalArgumentException e) {
      // its window went with the activity's (process-death, restart)
    }
    View decor = d.getWindow() == null ? null : d.getWindow().peekDecorView();
    if (decor == null || !decor.isAttachedToWindow()) return;
    try {
      d.getContext().getSystemService(WindowManager.class).removeViewImmediate(decor);
    } catch (IllegalArgumentException e) {
      // already removed
    }
  }

  private void choose(boolean replace) {
    String as = name == null ? null : name.getText().toString().strip();
    if (as != null && as.isEmpty()) {
      say("Type a name for the file.");
      return;
    }
    if (as != null && !replace && DeviceDocuments.target(folder, type, as).isFile()) {
      asking = builder(over).setTitle("Replace " + DeviceDocuments.target(folder, type, as).getName() + "?")
          .setMessage("There is a file with this name in the folder.")
          .setPositiveButton("Replace", (d, w) -> choose(true))
          .setNegativeButton("Keep it", null)
          .create();
      open(asking);
      return;
    }
    say(answer.choose(folder, as));
  }

  private void newFolder() {
    AlertDialog.Builder b = builder(over).setTitle("New folder");
    EditText called = field(b.getContext(), "Folder name", "");
    LinearLayout view = column(b.getContext());
    view.addView(called);
    asking = b.setView(view).setNegativeButton("Cancel", null).setPositiveButton("Create", (d, w) -> {
      String as = called.getText().toString().strip();
      if (as.isEmpty()) return;
      try {
        android.net.Uri made = DocumentsContract.createDocument(over.getContentResolver(),
            DocumentsContract.buildDocumentUri(DeviceDocuments.AUTHORITY, DeviceDocuments.id(folder)), DocumentsContract.Document.MIME_TYPE_DIR, as);
        go(DeviceDocuments.relativeOfId(DocumentsContract.getDocumentId(made)));
      } catch (java.io.FileNotFoundException | RuntimeException e) {
        say("The folder could not be made: " + e.getMessage());
      }
    }).create();
    open(asking);
    called.requestFocus();
  }

  /** Lists the folder [to]. */
  private void go(String to) {
    folder = to;
    path.setText(to.isEmpty() ? "/sdcard" : "/sdcard/" + to);
    List<String> names = new ArrayList<>();
    File[] in = DeviceDocuments.at(to).listFiles(File::isDirectory);
    if (in != null) {
      for (File f : in) if (!f.getName().startsWith(".") && !DeviceDocuments.hidden(child(to, f.getName()))) names.add(f.getName());
    }
    names.sort(String.CASE_INSENSITIVE_ORDER);
    if (!to.isEmpty()) names.add(0, UP);
    folders.clear();
    folders.addAll(names);
    boolean refused = type == null && DeviceDocuments.blocks(over, to);
    Button use = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
    use.setEnabled(!refused);
    say(refused ? "Android gives no app this folder as a whole. Open another one, or make one." : null);
  }

  private void say(String what) {
    note.setText(what);
    note.setVisibility(what == null ? View.GONE : View.VISIBLE);
  }

  static String child(String folder, String name) {
    return folder.isEmpty() ? name : folder + "/" + name;
  }

  static String parent(String folder) {
    return folder.contains("/") ? folder.substring(0, folder.lastIndexOf('/')) : "";
  }

  static AlertDialog.Builder builder(Activity over) {
    boolean night = (over.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
    return new AlertDialog.Builder(over, night ? android.R.style.Theme_Material_Dialog_Alert : android.R.style.Theme_Material_Light_Dialog_Alert);
  }

  /** No keyboard until a field is tapped, no animation in a screenshot, and a tap beside it is no answer. */
  static void open(AlertDialog d) {
    d.setCanceledOnTouchOutside(false);
    d.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN);
    d.getWindow().setWindowAnimations(0);
    d.show();
  }

  private static LinearLayout column(Context c) {
    LinearLayout view = new LinearLayout(c);
    view.setOrientation(LinearLayout.VERTICAL);
    float dp = c.getResources().getDisplayMetrics().density;
    view.setPadding(Math.round(24 * dp), Math.round(8 * dp), Math.round(24 * dp), 0);
    return view;
  }

  private static EditText field(Context c, String hint, String text) {
    EditText e = new EditText(c);
    e.setHint(hint);
    e.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    e.setText(text);
    e.setSelection(e.length());
    return e;
  }
}
