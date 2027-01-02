package dev.apksim.tasks;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Shared DEX packaged as Alpha and Beta to exercise multiple Android tasks per package and per-task Recents. */
public class TasksApp extends Activity {
  private static final String ALPHA = "dev.apksim.tasksalpha";
  private static final String BETA = "dev.apksim.tasksbeta";

  private String me;
  private TextView status;
  private int alwaysSeq, multiSeq;

  private static String shortName(String pkg) {
    if (ALPHA.equals(pkg)) return "alpha";
    if (BETA.equals(pkg)) return "beta";
    return pkg.substring(pkg.lastIndexOf('.') + 1);
  }

  private static Button compactButton(Activity a, String text, View.OnClickListener action) {
    Button b = new Button(a);
    b.setAllCaps(false);
    b.setText(text);
    b.setTextSize(11f);
    b.setMinHeight(0);
    b.setMinimumHeight(0);
    b.setPadding(6, 6, 6, 6);
    b.setOnClickListener(action);
    return b;
  }

  private static void addRow(Activity a, LinearLayout parent, String leftLabel, View.OnClickListener leftAction,
      String rightLabel, View.OnClickListener rightAction) {
    LinearLayout row = new LinearLayout(a);
    row.setOrientation(LinearLayout.HORIZONTAL);
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
    row.addView(compactButton(a, leftLabel, leftAction), lp);
    if (rightLabel != null) row.addView(compactButton(a, rightLabel, rightAction), lp);
    parent.addView(row);
  }

  private static ActivityManager.AppTask findTask(Activity a, int taskId) {
    ActivityManager am = (ActivityManager) a.getSystemService(ACTIVITY_SERVICE);
    for (ActivityManager.AppTask t : am.getAppTasks()) {
      ActivityManager.RecentTaskInfo info = t.getTaskInfo();
      if (info != null && info.taskId == taskId) return t;
    }
    return null;
  }

  private void refresh(String note) {
    ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
    List<ActivityManager.AppTask> tasks = am.getAppTasks();
    List<Integer> ids = new ArrayList<>();
    for (ActivityManager.AppTask t : tasks) {
      ActivityManager.RecentTaskInfo info = t.getTaskInfo();
      if (info != null) ids.add(info.taskId);
    }
    Collections.sort(ids);
    StringBuilder csv = new StringBuilder();
    for (int i = 0; i < ids.size(); i++) {
      if (i > 0) csv.append(',');
      csv.append(ids.get(i));
    }
    status.setText(me + " root tid=" + getTaskId() + " appTasks=" + tasks.size()
        + " ids=" + csv + (note == null ? "" : " " + note));
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    me = shortName(getPackageName());

    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    layout.setPadding(6, 4, 6, 4);

    status = new TextView(this);
    status.setTextSize(11f);
    layout.addView(status);

    addRow(this, layout,
        me + " Doc1", v -> startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("doc://1"))
            .setClass(this, DocExisting.class).putExtra("tag", me + "-doc1")),
        me + " Doc2", v -> startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("doc://2"))
            .setClass(this, DocExisting.class).putExtra("tag", me + "-doc2")));

    addRow(this, layout,
        me + " DocAlways", v -> startActivity(new Intent(this, DocAlways.class)
            .putExtra("tag", me + "-alw" + (++alwaysSeq))),
        me + " MultiTask", v -> startActivity(new Intent(this, MultiPage.class)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
            .putExtra("tag", me + "-mul" + (++multiSeq))));

    addRow(this, layout,
        me + " Tools", v -> startActivity(new Intent(this, ToolsPage.class)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra("tag", me + "-tools")),
        me + " FrontDoc1", v -> {
          ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
          boolean moved = false;
          for (ActivityManager.AppTask t : am.getAppTasks()) {
            ActivityManager.RecentTaskInfo info = t.getTaskInfo();
            if (info != null && info.baseIntent != null
                && Uri.parse("doc://1").equals(info.baseIntent.getData())) {
              t.moveToFront();
              moved = true;
              break;
            }
          }
          refresh("frontDoc1=" + moved);
        });

    addRow(this, layout, me + " Refresh", v -> refresh("refreshed"), null, null);
    setContentView(layout);
    refresh("ready");
  }

  @Override protected void onResume() {
    super.onResume();
    refresh(null);
  }

  static class TaskPage extends Activity {
    private String tag;
    private int newIntents;
    private boolean excluded;
    private TextView info;

    @SuppressWarnings("deprecation")
    @Override protected void onCreate(Bundle saved) {
      super.onCreate(saved);
      tag = getIntent().getStringExtra("tag");
      if (tag == null) tag = shortName(getPackageName()) + "-task";
      setTaskDescription(new ActivityManager.TaskDescription(tag));

      LinearLayout layout = new LinearLayout(this);
      layout.setOrientation(LinearLayout.VERTICAL);
      layout.setPadding(6, 4, 6, 4);

      info = new TextView(this);
      info.setTextSize(11f);
      layout.addView(info);
      refresh();

      addRow(this, layout,
          tag + " Exclude", v -> {
            ActivityManager.AppTask t = findTask(this, getTaskId());
            if (t != null) {
              t.setExcludeFromRecents(true);
              excluded = true;
            }
            refresh();
          },
          tag + " Remove", v -> {
            ActivityManager.AppTask t = findTask(this, getTaskId());
            if (t != null) t.finishAndRemoveTask();
          });

      addRow(this, layout, tag + " Finish", v -> finish(), null, null);
      setContentView(layout);
    }

    @Override protected void onNewIntent(Intent intent) {
      super.onNewIntent(intent);
      setIntent(intent);
      newIntents++;
      refresh();
    }

    private void refresh() {
      info.setText(tag + " tid=" + getTaskId() + " new=" + newIntents + " excl=" + (excluded ? 1 : 0));
    }
  }

  public static final class DocExisting extends TaskPage {}
  public static final class DocAlways extends TaskPage {}
  public static final class MultiPage extends TaskPage {}
  public static final class ToolsPage extends TaskPage {}
}
