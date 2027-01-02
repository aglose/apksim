package dev.apksim.processes;

import dev.apksim.processes.IEcho;

interface IRemote {
  /** One of this process's facts, or what one of its own calls answers: see RemoteService. */
  String ask(String what);
  int touch(in android.os.Bundle values);
  void echo(IEcho back, String text);
}
