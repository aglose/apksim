package dev.apksim;

import android.app.Activity;
import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.function.Consumer;

/**
 * The on-screen file picker of a headless run (`-Dapksim.picker=screen`): a full-screen dialog over the requester with
 * the files its request matches, as a device's picker shows them. A tap picks that file; Back or a dismissal cancels.
 * Each ends the screen once: {@link #close} takes it down without a callback.
 */
final class PickerScreen {
  private static final int COLUMNS = 3;
  /**
   * Thumbnails decode at a power-of-two sample size: the longer side is at least THUMB_PX and under twice that, or the
   * image's own size when it is smaller.
   */
  private static final int THUMB_PX = 256;

  private Activity activity;
  private Dialog dialog;
  private final Consumer<Path> picked;
  private final Runnable cancelled;
  private Locale locale;
  private final List<Path> files;
  private boolean done;
  /** The thumbnails the open dialog shows, recycled when it goes down. */
  private final List<Bitmap> thumbs = new ArrayList<>();

  PickerScreen(Activity activity, List<Path> files, Consumer<Path> picked, Runnable cancelled) {
    this.files = files;
    this.picked = picked;
    this.cancelled = cancelled;
    open(activity);
  }

  /** Builds the dialog over {@code over}; the dialog's dismissal cancels only while it is the current one. */
  private void open(Activity over) {
    activity = over;
    locale = activity.getResources().getConfiguration().getLocales().get(0);
    Dialog d = new Dialog(activity, android.R.style.Theme_Material_Light_NoActionBar);
    d.setContentView(content());
    d.setOnDismissListener(x -> {
      if (done || dialog != x) return;
      done = true;
      release();  // Back dismisses the dialog itself: its thumbnails go as on a pick or a cancel
      cancelled.run();
    });
    dialog = d;
  }

  /** Shows the screen full size. The caller checks the requester is still alive first (ActivityResults.showScreen). */
  void show() {
    Window w = dialog.getWindow();
    if (w != null) w.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    dialog.show();
  }

  /**
   * Moves the open screen to an activity the app recreated over the requester (a rotation, a locale change), so the
   * request stays answerable: the old dialog goes down without a cancel, and the new one shows in its place.
   */
  void moveTo(Activity to) {
    if (done || to == activity) return;
    Dialog old = dialog;
    dialog = null;
    take(old);
    open(to);
    show();
  }

  /** Takes the screen down without answering: a pick, a cancel or a clear has already answered the request. */
  void close() {
    if (done) return;
    done = true;
    take(dialog);
  }

  private void pick(Path file) {
    if (done) return;
    done = true;
    take(dialog);
    picked.accept(file);
  }

  /**
   * Dismisses a dialog and recycles its thumbnails. A dialog whose window went with its activity (a restart, a process
   * death, a requester that finished) throws on dismiss: it is already down, so that is not an error here.
   */
  private void take(Dialog d) {
    DocumentChooser.close(d);
    release();
  }

  /** Recycles the thumbnails the dialog showed, and notes the release (a `picker` event). Main thread. */
  private void release() {
    AgentEvents.note("picker", "thumbnails released: " + thumbs.size());
    for (Bitmap b : thumbs) b.recycle();
    thumbs.clear();
  }

  private boolean pt() {
    return locale.getLanguage().equals("pt");
  }

  private View content() {
    LinearLayout root = new LinearLayout(activity);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setBackgroundColor(Color.WHITE);
    TextView title = new TextView(activity);
    title.setText(pt() ? "Fotos" : "Photos");
    title.setTextSize(20);
    title.setTextColor(Color.BLACK);
    title.setPadding(dp(16), dp(16), dp(16), dp(12));
    root.addView(title);
    if (files.isEmpty()) {
      TextView empty = new TextView(activity);
      empty.setText("No photos or videos");
      empty.setTextColor(Color.DKGRAY);
      empty.setGravity(Gravity.CENTER);
      empty.setPadding(dp(16), dp(32), dp(16), dp(32));
      root.addView(empty, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
      return root;
    }
    LinearLayout grid = new LinearLayout(activity);
    grid.setOrientation(LinearLayout.VERTICAL);
    int cell = activity.getResources().getDisplayMetrics().widthPixels / COLUMNS;
    for (int i = 0; i < files.size(); i += COLUMNS) {
      LinearLayout row = new LinearLayout(activity);
      row.setOrientation(LinearLayout.HORIZONTAL);
      for (int j = 0; j < COLUMNS; j++) {
        View v = i + j < files.size() ? cell(files.get(i + j)) : new View(activity);  // the last row keeps its widths
        row.addView(v, new LinearLayout.LayoutParams(0, cell, 1f));
      }
      grid.addView(row);
    }
    ScrollView scroll = new ScrollView(activity);
    scroll.addView(grid);
    root.addView(scroll, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));
    return root;
  }

  /** An image's thumbnail cell, or a text cell with the file name (other types, or an image that does not decode). */
  private View cell(Path file) {
    String name = file.getFileName().toString();
    Bitmap thumb = isImage(name) ? thumbnail(file) : null;
    View v;
    if (thumb != null) {
      ImageView image = new ImageView(activity);
      image.setScaleType(ImageView.ScaleType.CENTER_CROP);
      image.setImageBitmap(thumb);
      thumbs.add(thumb);
      image.setContentDescription(photoDescription(file));
      v = image;
    } else {
      TextView text = new TextView(activity);
      text.setText(name);
      text.setGravity(Gravity.CENTER);
      text.setTextColor(Color.BLACK);
      text.setPadding(dp(4), dp(4), dp(4), dp(4));
      text.setContentDescription(name);
      v = text;
    }
    v.setClickable(true);
    v.setFocusable(true);
    v.setOnClickListener(x -> pick(file));
    return v;
  }

  private String photoDescription(Path file) {
    String when = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, locale).format(new Date(modified(file)));
    return switch (locale.getLanguage()) {
      case "pt" -> "Foto tirada em " + when;
      case "es" -> "Foto tomada el " + when;
      default -> "Photo taken on " + when;
    };
  }

  private static long modified(Path file) {
    try {
      return Files.getLastModifiedTime(file).toMillis();
    } catch (IOException e) {
      return 0L;
    }
  }

  private static boolean isImage(String name) {
    String type = ActivityResults.mimeOf(name);
    return type != null && type.startsWith("image/");
  }

  private static Bitmap thumbnail(Path file) {
    BitmapFactory.Options bounds = new BitmapFactory.Options();
    bounds.inJustDecodeBounds = true;
    BitmapFactory.decodeFile(file.toString(), bounds);
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null;
    BitmapFactory.Options opts = new BitmapFactory.Options();
    opts.inSampleSize = 1;
    while (Math.max(bounds.outWidth, bounds.outHeight) / (opts.inSampleSize * 2) >= THUMB_PX) opts.inSampleSize *= 2;
    return BitmapFactory.decodeFile(file.toString(), opts);
  }

  private int dp(int value) {
    return Math.round(value * activity.getResources().getDisplayMetrics().density);
  }
}
