package dev.apksim.plugin.patch;

import java.util.concurrent.Callable;

/**
 * A class only the plugin has, which DexLoadingTest reaches through the app's own class loader once it has put the
 * plugin's files on that loader's path by reflection. Nothing in this package names a class outside it, and no test
 * loads it another way: a class the app's loader has loaded stays in it for the rest of the process.
 */
public final class Added implements Callable<String> {
  @Override
  public String call() {
    Helper helper = new Helper();
    return helper.join(() -> "added");
  }
}
