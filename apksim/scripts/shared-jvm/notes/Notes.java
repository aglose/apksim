package dev.apksim.notesfixture;

import android.app.Activity;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** An editable list for testing key routing between Android windows. Session state only. */
public final class Notes extends Activity {
  private static final int INK = 0xff153f38;
  private static final int PAPER = 0xfff4f7ed;
  private LinearLayout list;
  private TextView progress;

  private GradientDrawable rounded(int color) {
    GradientDrawable bg = new GradientDrawable();
    bg.setColor(color);
    bg.setCornerRadius(18);
    return bg;
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout page = new LinearLayout(this);
    page.setOrientation(LinearLayout.VERTICAL);
    page.setPadding(22, 28, 22, 0);
    page.setBackgroundColor(PAPER);
    TextView title = new TextView(this);
    title.setText("Trip notes");
    title.setTextColor(INK);
    title.setTextSize(32);
    page.addView(title);

    progress = new TextView(this);
    progress.setTextColor(INK);
    progress.setPadding(0, 8, 0, 26);
    page.addView(progress);

    LinearLayout row = new LinearLayout(this);
    row.setBackground(rounded(0xffffffff));
    row.setGravity(Gravity.CENTER_VERTICAL);
    row.setPadding(16, 6, 6, 6);
    EditText note = new EditText(this);
    note.setSingleLine(true);
    note.setHint("Add a task");
    note.setTextColor(INK);
    note.setBackground(null);
    row.addView(note, new LinearLayout.LayoutParams(0, 48, 1));
    Button add = new Button(this);
    add.setText("Add");
    add.setAllCaps(false);
    add.setTextColor(0xffffffff);
    add.setBackground(rounded(INK));
    add.setOnClickListener(v -> {
      String text = note.getText().toString().trim();
      if (text.isEmpty()) return;
      insert(text);
      note.setText("");
    });
    row.addView(add, 74, 46);
    page.addView(row);
    ScrollView scroll = new ScrollView(this);
    list = new LinearLayout(this);
    list.setOrientation(LinearLayout.VERTICAL);
    scroll.addView(list);
    page.addView(scroll);
    insert("Pack a day bag");
    insert("Book train tickets");
    setContentView(page);
  }

  private void insert(String text) {
    CheckBox item = new CheckBox(this);
    item.setText(text);
    item.setTextSize(18);
    item.setTextColor(INK);
    item.setPadding(10, 20, 10, 20);
    item.setOnCheckedChangeListener((v, checked) -> update());
    list.addView(item, 0);
    update();
  }

  private void update() {
    int done = 0;
    for (int i = 0; i < list.getChildCount(); i++) {
      if (((CheckBox) list.getChildAt(i)).isChecked()) done++;
    }
    progress.setText(done + " of " + list.getChildCount() + " completed");
  }
}
