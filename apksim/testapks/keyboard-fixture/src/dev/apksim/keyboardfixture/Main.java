package dev.apksim.keyboardfixture;

import android.app.Activity;
import android.os.Bundle;
import android.view.View;
import android.view.WindowInsets;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

public class Main extends Activity {
  private TextView status;

  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    EditText note = new EditText(this);
    note.setHint("Note");
    status = new TextView(this);
    status.setText("ime: not checked");
    root.addView(note);
    root.addView(status);
    root.addView(button("Check keyboard", v -> status.setText("ime: visible=" + visible())));
    root.addView(button("Hide keyboard", v -> hide()));
    setContentView(root);
    note.requestFocus();
  }

  private boolean visible() {
    WindowInsets insets = getWindow().getDecorView().getRootWindowInsets();
    return insets != null && insets.isVisible(WindowInsets.Type.ime());
  }

  /** Both APIs an app has to hide the keyboard, then the insets as they are 700 ms later. */
  private void hide() {
    View decor = getWindow().getDecorView();
    getSystemService(InputMethodManager.class).hideSoftInputFromWindow(decor.getWindowToken(), 0);
    decor.getWindowInsetsController().hide(WindowInsets.Type.ime());
    decor.postDelayed(() -> status.setText("ime: visible=" + visible()), 700);
  }

  private Button button(String text, View.OnClickListener onClick) {
    Button b = new Button(this);
    b.setText(text);
    b.setOnClickListener(onClick);
    return b;
  }
}
