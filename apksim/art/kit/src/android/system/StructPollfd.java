package android.system;

import java.io.FileDescriptor;

/** One descriptor to wait for. */
public final class StructPollfd {
  public FileDescriptor fd;
  public short events, revents;
  public Object userData;
  @Override public String toString() { return "StructPollfd[fd=" + fd + ",events=" + events + ",revents=" + revents + "]"; }
}
