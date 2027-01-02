package dev.apksim.processes;

public class LocalProvider extends App.Facts {
  static volatile String remoteAtCreate = "not asked";

  /** Asks the other process, whose own provider calls back into this process as it is made. */
  @Override
  public boolean onCreate() {
    try (var out = getContext().openFileOutput("first.txt", 0)) {
      out.write("kept".getBytes());
    } catch (java.io.IOException e) {
      return false;
    }
    remoteAtCreate = App.ask(getContext(), "remote", "process");
    return true;
  }
}
