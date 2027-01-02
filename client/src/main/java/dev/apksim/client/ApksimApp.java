package dev.apksim.client;

import java.util.ArrayList;
import java.util.List;

/**
 * An app of a device with several ({@link ApksimLaunch#beside}).
 *
 * @param name what the device's commands call it: its APK's file name without {@code .apk}, made unique
 * @param state what it does now
 * @param front whether it is the app on the screen, or starting to be. None is while the device shows its home screen.
 */
public record ApksimApp(String name, State state, boolean front) {
  /** What an app of the device does. */
  public enum State {
    /** It does not run: not opened yet, closed, or ended by itself. */
    STOPPED,
    STARTING,
    RUNNING,
    /** It runs, and another app or the home screen is on the screen. */
    BACKGROUND
  }

  /** Of a {@code state} line: {@code mode=app front=NAME apps=NAME:STATE:PORT:0,... shade=closed}. */
  static List<ApksimApp> parse(String line) {
    String front = null;
    String list = null;
    for (String word : line.split(" ")) {
      if (word.startsWith("front=")) front = word.substring(6);
      if (word.startsWith("apps=")) list = word.substring(5);
    }
    if (front == null || list == null) throw new IllegalArgumentException("not the state of a device's apps: " + line);
    List<ApksimApp> apps = new ArrayList<>();
    for (String app : list.split(",")) {
      String[] parts = app.split(":");
      if (parts.length < 2) throw new IllegalArgumentException("not the state of a device's apps: " + line);
      State state = switch (parts[1]) {
        case "stopped" -> State.STOPPED;
        case "starting" -> State.STARTING;
        case "background" -> State.BACKGROUND;
        default -> State.RUNNING;
      };
      apps.add(new ApksimApp(parts[0], state, parts[0].equals(front)));
    }
    return List.copyOf(apps);
  }
}
