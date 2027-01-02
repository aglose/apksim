package example.guest;

import android.content.Context;
import android.widget.TextView;

/** A view that a client makes through a context of this package, as Google's Maps client does. */
public final class Label extends TextView {
  public Label(Context context) {
    super(context);
    setText("a plugin's view");
  }
}
