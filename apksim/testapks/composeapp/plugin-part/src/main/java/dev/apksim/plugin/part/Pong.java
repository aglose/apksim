package dev.apksim.plugin.part;

import dev.apksim.plugin.Ping;

/** Calls {@link Ping}, which calls this: two classes in two DEX files of one path. */
public final class Pong {
  private Pong() {}

  public static String pong(int more) {
    return more == 0 ? "pong" : Ping.ping(more - 1) + ">pong";
  }
}
