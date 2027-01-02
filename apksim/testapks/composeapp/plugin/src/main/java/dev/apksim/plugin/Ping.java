package dev.apksim.plugin;

import dev.apksim.plugin.part.Pong;

/** Calls {@link Pong}, which calls this: two classes in two DEX files of one path. */
public final class Ping {
  private Ping() {}

  public static String ping(int more) {
    return more == 0 ? "ping" : Pong.pong(more - 1) + ">ping";
  }
}
