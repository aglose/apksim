package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.res.Resources;
import android.view.ContextThemeWrapper;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.TextView;

/** Which context, and so which theme, an inflater gives its views when an app wrote the wrapper around its activity. */
final class WrapperFacts {
  /** A theme of its own over another context's, as AppCompat has one: not the platform's ContextThemeWrapper. */
  private static final class Themed extends ContextWrapper {
    private Resources.Theme theme;
    private LayoutInflater inflater;
    int asked;
    Themed(Context base) { super(base); }
    @Override public Resources.Theme getTheme() {
      if (theme == null) {
        theme = getResources().newTheme();
        theme.setTo(getBaseContext().getTheme());
        theme.applyStyle(android.R.style.Theme_Material, true);
      }
      return theme;
    }
    @Override public Object getSystemService(String name) {
      if (!LAYOUT_INFLATER_SERVICE.equals(name)) return super.getSystemService(name);
      asked++;
      if (inflater == null) inflater = LayoutInflater.from(getBaseContext()).cloneInContext(this);
      return inflater;
    }
  }

  static void run(Context c) {
    Themed own = new Themed(c);
    say("wrapper.from", () -> made(LayoutInflater.from(own), own) + " " + own.asked);
    say("wrapper.service", () -> made((LayoutInflater) own.getSystemService(Context.LAYOUT_INFLATER_SERVICE), own) + " " + made(own.getSystemService(LayoutInflater.class), own) + " " + own.asked);
    say("wrapper.inflate", () -> { View v = View.inflate(own, android.R.layout.simple_list_item_1, null); return (v.getContext() == own) + " " + color(v); });
    say("wrapper.plain", () -> { ContextWrapper plain = new ContextWrapper(own); return (LayoutInflater.from(plain) == LayoutInflater.from(own)) + " " + made(LayoutInflater.from(plain), own); });
    say("wrapper.themed", () -> {
      ContextThemeWrapper light = new ContextThemeWrapper(own, android.R.style.Theme_Material_Light);
      return made(LayoutInflater.from(light), light) + " " + made(light.getSystemService(LayoutInflater.class), light);
    });
  }

  private static String made(LayoutInflater inflater, Context want) {
    View v = inflater.inflate(android.R.layout.simple_list_item_1, null);
    return (inflater.getContext() == want) + " " + (v.getContext() == want) + " " + color(v);
  }

  private static String color(View v) { return Integer.toHexString(((TextView) v).getCurrentTextColor()); }
}
