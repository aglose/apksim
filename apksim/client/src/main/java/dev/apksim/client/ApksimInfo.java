package dev.apksim.client;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * The device an app runs on and what it shows, as they are now: a rotation, a fold or a setting changes them.
 *
 * @param device the device's name, such as {@code phone}
 * @param kind phone, foldable, tablet, desktop, tv, watch or auto
 * @param width the display's width in pixels, as it is turned now
 * @param height its height in pixels
 * @param density pixels in a dp: 2 is 320 dpi
 * @param rotation 0, 90, 180 or 270 degrees from the device's natural orientation
 * @param round whether the screen is round
 * @param night whether the dark theme is on
 * @param fontScale the user's font size, 1 by default
 * @param locales language tags, the first choice first
 * @param apiLevel the Android version's API level
 * @param packageName the app's package
 * @param activity the class of the activity on top, empty when there is none
 * @param behind {@code home} or {@code lock} while that screen is in front of the app, else empty
 */
public record ApksimInfo(String device, String kind, int width, int height, float density, int rotation, boolean round,
    boolean night, float fontScale, List<String> locales, int apiLevel, String packageName, Optional<String> activity,
    Optional<String> behind) {

  /** Of the {@code info} command's answer: KEY=VALUE words, the last being the name, which may have spaces. */
  static ApksimInfo parse(String answer) {
    int name = answer.indexOf(" name=");
    if (name < 0) throw new IllegalArgumentException(answer);
    Map<String, String> values = new HashMap<>();
    for (String word : answer.substring(0, name).split(" ")) {
      int equals = word.indexOf('=');
      if (equals > 0) values.put(word.substring(0, equals), word.substring(equals + 1));
    }
    return new ApksimInfo(answer.substring(name + 6), value(values, "kind"), Integer.parseInt(value(values, "width")),
        Integer.parseInt(value(values, "height")), Float.parseFloat(value(values, "density")), Integer.parseInt(value(values, "rotation")),
        value(values, "round").equals("true"), value(values, "night").equals("true"), Float.parseFloat(value(values, "fontScale")),
        List.of(value(values, "locales").split(",")), Integer.parseInt(value(values, "api")), value(values, "package"),
        Optional.of(value(values, "activity")).filter(v -> !v.equals("none")), Optional.of(value(values, "behind")).filter(v -> !v.equals("none")));
  }

  private static String value(Map<String, String> values, String key) {
    String v = values.get(key);
    if (v == null) throw new IllegalArgumentException("no " + key + " in the answer");
    return v;
  }
}
